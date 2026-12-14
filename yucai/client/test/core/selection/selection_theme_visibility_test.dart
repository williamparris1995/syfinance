// FR-17:选中的文字在深色、浅色两个主题下都与未选中的一眼能分辨。
//
// 量法:交易记录页上同一段文字,不选中、拖选中各截一张图,比较这段文字所在矩形的
// 平均颜色——两张图每个通道取差、取绝对值、三个通道再平均,至少 6。对照:同一行
// 里没被选中的金额,两张图在它的矩形里颜色不变(差不到 1)。
//
// 截图默认不落盘。要给用户看图,跑的时候带上
// --dart-define=YUCAI_SELECTION_SHOTS_DIR=<仓库外的目录>:选中前、选中后各存一张
// (浅色、深色各一组)。
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:yucai_client/core/theme/app_theme.dart';
import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/domain/value_objects.dart';

import '../../transaction/presentation/pages/transactions_page_test_support.dart';
import 'selection_test_support.dart';

/// 带了 --dart-define=YUCAI_SELECTION_SHOTS_DIR=<目录> 才把截图存进去。
const String kShotsDir = String.fromEnvironment('YUCAI_SELECTION_SHOTS_DIR');

/// 三个通道的平均颜色(0 到 255)。
class MeanColor {
  const MeanColor(this.red, this.green, this.blue);

  final double red;
  final double green;
  final double blue;

  /// 与 [other] 每个通道取差、取绝对值,三个通道再平均。
  double meanDifferenceFrom(MeanColor other) => ((red - other.red).abs() +
          (green - other.green).abs() +
          (blue - other.blue).abs()) /
      3;
}

/// 一张整窗截图:像素(每像素 RGBA 四个字节)和同样的内容的 PNG。
class Shot {
  const Shot(this.width, this.height, this.rgba, this.png);

  final int width;
  final int height;
  final Uint8List rgba;
  final Uint8List png;

  /// [rect] 这一块的平均颜色。
  MeanColor meanColorOf(Rect rect) {
    int red = 0;
    int green = 0;
    int blue = 0;
    int count = 0;
    for (int y = rect.top.ceil(); y < rect.bottom.floor(); y++) {
      for (int x = rect.left.ceil(); x < rect.right.floor(); x++) {
        final int i = (y * width + x) * 4;
        red += rgba[i];
        green += rgba[i + 1];
        blue += rgba[i + 2];
        count++;
      }
    }
    expect(count, greaterThan(0), reason: '夹具前提:矩形里至少有一个像素');
    return MeanColor(red / count, green / count, blue / count);
  }
}

/// 整个窗口截一张图。读像素要等引擎回话,得在真实的时间线里做(runAsync)。
Future<Shot?> _capture(WidgetTester t) => t.runAsync(() async {
      final RenderView view = t.binding.renderViews.first;
      final ui.Image image =
          await (view.debugLayer! as OffsetLayer).toImage(view.paintBounds);
      final Uint8List rgba = (await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!
          .buffer
          .asUint8List();
      final Uint8List png = (await image.toByteData(
        format: ui.ImageByteFormat.png,
      ))!
          .buffer
          .asUint8List();
      final Shot shot = Shot(image.width, image.height, rgba, png);
      image.dispose();
      return shot;
    });

/// 矩形往里收几像素:选区底色盖着文字的行框,取样只取行框里面。
Rect _inset(Rect rect) => Rect.fromLTRB(
      rect.left + 1,
      rect.top + 3,
      rect.right - 1,
      rect.bottom - 3,
    );

void _save(Shot shot, String name) {
  if (kShotsDir.isEmpty) return;
  File('$kShotsDir/$name.png')
    ..createSync(recursive: true)
    ..writeAsBytesSync(shot.png);
}

Future<void> _expectSelectionStandsOut(
  WidgetTester t, {
  required String themeName,
  required String fileStem,
  required ThemeData theme,
}) async {
  await pumpTransactionsPage(t,
      rows: <Transaction>[lunchTxn()],
      totals: sampleTotals,
      window: const Size(1200, 600),
      theme: theme);
  final Finder description = find.text('午餐');
  final Finder amount = find.text('¥35.00');
  final Rect textRect = _inset(t.getRect(description));
  final Rect amountRect = _inset(t.getRect(amount));

  final Shot before = (await _capture(t))!;
  await dragSelectText(t, description);
  expect(selectedTexts(pageControllerOf(t)), '午餐', reason: '夹具前提:选中的是这段文字');
  final Shot after = (await _capture(t))!;
  _save(before, 'selection_${fileStem}_unselected');
  _save(after, 'selection_${fileStem}_selected');

  final double change =
      before.meanColorOf(textRect).meanDifferenceFrom(after.meanColorOf(textRect));
  debugPrint('FR-17 $themeName theme: selected text colour changes by $change (per channel mean)');
  expect(change, greaterThanOrEqualTo(6),
      reason: '$themeName主题:选中的文字要有清楚的底色,与未选中的一眼能分开');

  expect(before.meanColorOf(amountRect).meanDifferenceFrom(after.meanColorOf(amountRect)),
      lessThan(1),
      reason: '对照:同一行里没被选中的金额,两张图里颜色不变');
}

void main() {
  setUpAll(() async {
    registerFallbackValue(const ListTransactionsParams());
    await loadAppFont();
  });

  testWidgets('浅色主题:选中的文字有清楚的底色,与未选中的一眼能分开(FR-17)',
      (t) async {
    await _expectSelectionStandsOut(t,
        themeName: '浅色', fileStem: 'light', theme: AppTheme.light());
  });

  testWidgets('深色主题:同上(FR-17)', (t) async {
    await _expectSelectionStandsOut(t,
        themeName: '深色', fileStem: 'dark', theme: AppTheme.dark());
  });
}
