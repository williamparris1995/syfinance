// F81 范围钮与它的三段面板(spec FR-11、FR-17;design ADR-9):钮面写着当前
// 范围,点开是「快捷范围 / 选择月份 / 自定义起止」三段;面板里的选择一经
// 上报就收起;起止选反按对调后的区间上报。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:yucai_client/core/theme/app_design.dart';
import 'package:yucai_client/transaction/domain/txn_range.dart';
import 'package:yucai_client/transaction/presentation/widgets/txn_range_button.dart';

/// 「现在」固定在 2026-12-12。
final _now = DateTime(2026, 12, 12);

Finder _key(String name) => find.byKey(ValueKey(name));

Future<void> _pump(
    WidgetTester t, TxnRange initial, ValueChanged<TxnRange> onChanged) async {
  await t.pumpWidget(MaterialApp(
    home: Scaffold(
      body: Align(
        // 触发器放在左上:面板在它下方展开,窗口里放得下。
        alignment: Alignment.topLeft,
        child: Padding(
          padding: const EdgeInsets.only(left: 40, top: 40),
          child: SizedBox(
            width: 220,
            child: TxnRangeButton(
              value: initial,
              now: () => _now,
              onChanged: onChanged,
            ),
          ),
        ),
      ),
    ),
  ));
  await t.pumpAndSettle();
}

Future<void> _open(WidgetTester t) async {
  await t.tap(find.byTooltip('范围'));
  await t.pumpAndSettle();
}

/// 点一个日期框,在弹出的日期选择器里选某一天并确定。
Future<void> _pickDate(WidgetTester t, String boxKey, String day) async {
  await t.tap(_key(boxKey));
  await t.pumpAndSettle();
  expect(find.byType(DatePickerDialog), findsOneWidget);
  await t.tap(find.text(day));
  await t.pumpAndSettle();
  await t.tap(find.text('OK'));
  await t.pumpAndSettle();
  expect(find.byType(DatePickerDialog), findsNothing);
}

/// 某个月份格的描边。
BorderSide _monthBorder(WidgetTester t, int month) {
  final decoration =
      t.widget<DecoratedBox>(_key('txn-range-month-$month')).decoration
          as BoxDecoration;
  return (decoration.border as Border).top;
}

/// 某一枚快捷项胶囊的整个装饰。
BoxDecoration _pillDecoration(WidgetTester t, String name) => t
    .widget<Container>(
        find.descendant(of: _key(name), matching: find.byType(Container)))
    .decoration as BoxDecoration;

/// 某一枚快捷项胶囊的描边色。
Color _pillBorder(WidgetTester t, String name) =>
    (_pillDecoration(t, name).border as Border).top.color;

void main() {
  setUp(() {
    // 日期选择器要是被面板或面板的屏障挡住,点上去会没打中——让这种没打中
    // 直接判失败。
    WidgetController.hitTestWarningShouldBeFatal = true;
    addTearDown(() => WidgetController.hitTestWarningShouldBeFatal = false);
  });

  testWidgets('钮面写着当前范围;点开是三段', (t) async {
    await _pump(t, const TxnRange.preset(TxnRangePreset.thisMonth), (_) {});

    expect(find.text('本月'), findsOneWidget, reason: '钮面');
    expect(find.text('快捷范围'), findsNothing);

    await _open(t);

    expect(find.text('快捷范围'), findsOneWidget);
    expect(find.text('选择月份'), findsOneWidget);
    expect(find.text('自定义起止'), findsOneWidget);
    // 钮面一枚 + 面板里的胶囊一枚。
    expect(find.text('本月'), findsNWidgets(2));
    for (final label in ['上月', '近 3 个月', '今年', '全部时间']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    for (var m = 1; m <= 12; m++) {
      expect(find.text('$m 月'), findsOneWidget, reason: '$m 月');
    }
  });

  testWidgets('快捷项是描边胶囊;当前项强调色淡底加强调色描边(样式照原型)', (t) async {
    await _pump(t, const TxnRange.preset(TxnRangePreset.thisMonth), (_) {});
    await _open(t);

    final theme = YucaiTheme.light();
    final current = _pillDecoration(t, 'txn-range-preset-thisMonth');
    expect(current.color, theme.accentSoft);
    expect(_pillBorder(t, 'txn-range-preset-thisMonth'), theme.accent);
    expect(current.borderRadius, BorderRadius.circular(999));
    for (final name in ['lastMonth', 'last3Months', 'thisYear', 'allTime']) {
      final key = 'txn-range-preset-$name';
      // 没选中的也是一枚看得出边界的胶囊,不是一行纯文字。
      expect(_pillDecoration(t, key).color, theme.surfaceAlt, reason: name);
      expect(_pillBorder(t, key), theme.border, reason: name);
      expect(_pillDecoration(t, key).borderRadius, BorderRadius.circular(999),
          reason: name);
    }
  });

  testWidgets('「应用」是与日期框同高的主按钮(样式照原型)', (t) async {
    await _pump(t, TxnRange.allTime, (_) {});
    await _open(t);

    expect(t.widget(_key('txn-range-apply')), isA<FilledButton>());
    expect(t.getSize(_key('txn-range-apply')).height,
        t.getSize(_key('txn-range-start')).height);
  });

  testWidgets('点快捷项:上报并收起', (t) async {
    final changed = <TxnRange>[];
    await _pump(t, const TxnRange.preset(TxnRangePreset.thisMonth), changed.add);
    await _open(t);

    await t.tap(_key('txn-range-preset-lastMonth'));
    await t.pumpAndSettle();

    expect(changed, [const TxnRange.preset(TxnRangePreset.lastMonth)]);
    expect(find.text('快捷范围'), findsNothing);
  });

  testWidgets('点月份格:上报该年该月并收起;年份可以前后翻', (t) async {
    final changed = <TxnRange>[];
    await _pump(t, TxnRange.allTime, changed.add);
    await _open(t);
    // 当前范围不是某年某月:年份停在「现在」那一年。
    expect(find.text('2026'), findsOneWidget);

    await t.tap(_key('txn-range-prev-year'));
    await t.pumpAndSettle();
    expect(find.text('2025'), findsOneWidget);
    await t.tap(_key('txn-range-next-year'));
    await t.pumpAndSettle();
    expect(find.text('2026'), findsOneWidget);

    await t.tap(_key('txn-range-month-10'));
    await t.pumpAndSettle();

    expect(changed, [const TxnRange.month(2026, 10)]);
    expect(find.text('选择月份'), findsNothing);
  });

  testWidgets('自定义:点日期框弹出日期选择器,选完面板还在;点「应用」上报',
      (t) async {
    final changed = <TxnRange>[];
    await _pump(
        t, TxnRange.custom(DateTime(2026, 11, 1), DateTime(2026, 11, 30)), changed.add);
    await _open(t);
    // 两个日期框的初值是当前范围的起止。
    expect(find.text('2026-11-01'), findsOneWidget);
    expect(find.text('2026-11-30'), findsOneWidget);

    await _pickDate(t, 'txn-range-start', '10');
    expect(find.text('自定义起止'), findsOneWidget, reason: '面板还在');
    expect(find.text('2026-11-10'), findsOneWidget);
    expect(changed, isEmpty, reason: '选完日期还没上报');

    await _pickDate(t, 'txn-range-end', '20');
    expect(find.text('2026-11-20'), findsOneWidget);

    await t.tap(_key('txn-range-apply'));
    await t.pumpAndSettle();

    expect(changed.single,
        TxnRange.custom(DateTime(2026, 11, 10), DateTime(2026, 11, 20)));
    expect(find.text('自定义起止'), findsNothing);
  });

  testWidgets('起止选反:按对调后的区间上报(FR-17)', (t) async {
    final changed = <TxnRange>[];
    await _pump(
        t, TxnRange.custom(DateTime(2026, 11, 1), DateTime(2026, 11, 30)), changed.add);
    await _open(t);

    // 先把结束改成 11-10,再把开始改成 11-20:开始比结束晚。
    await _pickDate(t, 'txn-range-end', '10');
    await _pickDate(t, 'txn-range-start', '20');
    await t.tap(_key('txn-range-apply'));
    await t.pumpAndSettle();

    final custom = changed.single.asCustom!;
    expect((custom.from.year, custom.from.month, custom.from.day), (2026, 11, 10));
    expect((custom.to.year, custom.to.month, custom.to.day), (2026, 11, 20));
  });

  testWidgets('范围是全部时间时:日期框的初值取本月', (t) async {
    await _pump(t, TxnRange.allTime, (_) {});
    await _open(t);

    expect(find.text('2026-12-01'), findsOneWidget);
    expect(find.text('2026-12-31'), findsOneWidget);
  });

  testWidgets('范围是某年某月时:年切换停在那一年,该月描边', (t) async {
    await _pump(t, const TxnRange.month(2025, 3), (_) {});
    expect(find.text('2025 年 3 月'), findsOneWidget, reason: '钮面');

    await _open(t);

    expect(find.text('2025'), findsOneWidget);
    final accent = YucaiTheme.light().accent;
    expect(_monthBorder(t, 3).color, accent);
    expect(_monthBorder(t, 3).width, greaterThan(_monthBorder(t, 4).width));
    expect(_monthBorder(t, 4).color, YucaiTheme.light().border);
  });
}
