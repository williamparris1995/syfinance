// F81 范围钮与它的三段面板(spec FR-11、FR-17;design ADR-9):钮面写着当前
// 范围,点开是「快捷范围 / 选择月份 / 自定义起止」三段;面板里的选择一经
// 上报就收起;起止选反按对调后的区间上报。
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:yucai_client/core/theme/app_design.dart';
import 'package:yucai_client/transaction/domain/txn_range.dart';
import 'package:yucai_client/transaction/presentation/widgets/txn_range_button.dart';

/// 「现在」固定在 2026-12-12。
final _now = DateTime(2026, 12, 12);

Finder _key(String name) => find.byKey(ValueKey(name));

Future<void> _pump(
    WidgetTester t, TxnRange initial, ValueChanged<TxnRange> onChanged,
    {Size win = const Size(800, 600), double top = 40}) async {
  t.view.physicalSize = win;
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  await t.pumpWidget(MaterialApp(
    home: Scaffold(
      body: Align(
        // 触发器放在左上:面板在它下方展开,窗口里放得下。
        alignment: Alignment.topLeft,
        child: Padding(
          padding: EdgeInsets.only(left: 40, top: top),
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

/// 某个月份格的整个装饰(底色与描边;没选中的格子没有描边)。
BoxDecoration _monthDecoration(WidgetTester t, int month) => t
    .widget<Ink>(find.descendant(
        of: _key('txn-range-month-$month'), matching: find.byType(Ink)))
    .decoration as BoxDecoration;

/// 某个月份格的描边(只对选中的格子有意义)。
BorderSide _monthBorder(WidgetTester t, int month) =>
    (_monthDecoration(t, month).border as Border).top;

/// 某个月份格的文字。
Text _monthText(WidgetTester t, int month) => t.widget<Text>(find.descendant(
    of: _key('txn-range-month-$month'), matching: find.byType(Text)));

/// 十二个月份格排成几列、几行(左沿归一类是列,上沿归一类是行)。
({int columns, int rows}) _monthGrid(WidgetTester t) {
  final lefts = <double>{}, tops = <double>{};
  for (var m = 1; m <= 12; m++) {
    final r = t.getRect(_key('txn-range-month-$m'));
    lefts.add(r.left);
    tops.add(r.top);
  }
  return (columns: lefts.length, rows: tops.length);
}

/// 某一枚快捷项胶囊的整个装饰。底色与描边画在 Ink 上(InkWell 的悬停、
/// 按压、焦点高亮画在它上面,不被不透明底色盖住;整功能评审 G2-St-1)。
BoxDecoration _pillDecoration(WidgetTester t, String name) => t
    .widget<Ink>(find.descendant(of: _key(name), matching: find.byType(Ink)))
    .decoration as BoxDecoration;

/// 范围钮钮面的装饰。
BoxDecoration _faceDecoration(WidgetTester t) => t
    .widget<Ink>(
        find.descendant(of: find.byTooltip('范围'), matching: find.byType(Ink)))
    .decoration as BoxDecoration;

BorderSide _borderSide(BoxDecoration d) => (d.border as Border).top;

/// 范围钮钮面上那枚 InkWell 的焦点节点([faceLabel] 是钮面上的文字)。
FocusNode _triggerFocus(WidgetTester t, String faceLabel) => Focus.of(t.element(
    find.descendant(of: find.byTooltip('范围'), matching: find.text(faceLabel))));

/// 面板所在的作用域(「快捷范围」标题的最近作用域)。
FocusScopeNode _panelScope(WidgetTester t) =>
    FocusScope.of(t.element(find.text('快捷范围')));

/// 面板本体(那一块 Material)的矩形。
Rect _panelRect(WidgetTester t) => t.getRect(find
    .ancestor(of: find.text('快捷范围'), matching: find.byType(Material))
    .first);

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

  // ───────── 整功能评审 E-Sp-1:面板不出窗 ─────────
  testWidgets('上下都放不下时(缺省窗口高度、范围钮在页面中段):面板不出窗',
      (t) async {
    // 窗高 576(缺省窗口 1024×576),范围钮顶边在 250:下方约 268、上方
    // 232,面板三百多高,上下都放不下。原先一律向上弹,顶边伸到窗外。
    await _pump(t, TxnRange.allTime, (_) {},
        win: const Size(1024, 576), top: 250);
    await _open(t);

    final panel = _panelRect(t);
    expect(panel.top, greaterThanOrEqualTo(12 - 0.5), reason: '顶边不出窗');
    expect(panel.bottom, lessThanOrEqualTo(576 - 12 + 0.5),
        reason: '底边不出窗');
  });

  // ───────── 整功能评审 E-Sp-2、G2-St-1:键盘走得了范围面板 ─────────
  testWidgets('键盘:回车打开面板,Esc 收起,焦点回到范围钮', (t) async {
    await _pump(t, TxnRange.allTime, (_) {});
    final trigger = _triggerFocus(t, '全部时间');
    trigger.requestFocus();
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(find.text('快捷范围'), findsOneWidget, reason: '回车打开面板');

    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();

    expect(find.text('快捷范围'), findsNothing, reason: 'Esc 收起面板');
    expect(trigger.hasPrimaryFocus, isTrue, reason: '焦点回到范围钮');
  });

  testWidgets('键盘:打开后焦点在面板里;Tab 把面板里的控件走一圈回到第一个,不落到面板外',
      (t) async {
    await _pump(t, TxnRange.allTime, (_) {});
    _triggerFocus(t, '全部时间').requestFocus();
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();

    final scope = _panelScope(t);
    final first = FocusManager.instance.primaryFocus!;
    expect(first.nearestScope, same(scope), reason: '焦点进了面板');
    expect(first, isNot(same(scope)), reason: '落在面板里的控件上');
    expect(_pillBorder(t, 'txn-range-preset-thisMonth'),
        YucaiTheme.light().accent,
        reason: '聚焦的第一枚胶囊(本月)描边是强调色,看得出焦点在哪');

    // 面板里能聚焦的:5 枚胶囊、2 个年切换钮、12 个月份格、2 个日期框、「应用」。
    final seen = <FocusNode>{};
    for (var i = 0; i < 22; i++) {
      final f = FocusManager.instance.primaryFocus!;
      expect(f.nearestScope, same(scope),
          reason: '第 $i 次 Tab 之后焦点还在面板里');
      seen.add(f);
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pump();
    }
    expect(seen, hasLength(22), reason: '22 个控件各到一次');
    expect(FocusManager.instance.primaryFocus, same(first),
        reason: '回到第一个');
  });

  testWidgets('键盘:聚焦时范围钮的描边换成强调色(看得出焦点在哪)', (t) async {
    await _pump(t, TxnRange.allTime, (_) {});
    final theme = YucaiTheme.light();
    expect(_borderSide(_faceDecoration(t)).color, theme.border,
        reason: '没聚焦');

    final trigger = _triggerFocus(t, '全部时间');
    trigger.requestFocus();
    // InkWell 盯焦点状态晚一帧,等它落定。
    await t.pumpAndSettle();
    expect(_borderSide(_faceDecoration(t)).color, theme.accent,
        reason: '聚焦');

    trigger.unfocus();
    await t.pumpAndSettle();
    expect(_borderSide(_faceDecoration(t)).color, theme.border,
        reason: '焦点移开之后换回来');
  });

  // ───────── 整功能评审 G2-Sp-1:日期框的标签 ─────────
  testWidgets('自定义起止的两个日期框各带「开始」「结束」标签:看得见,读屏也念得出',
      (t) async {
    final semantics = t.ensureSemantics();
    await _pump(t, TxnRange.allTime, (_) {});
    await _open(t);

    final start = find.text('开始');
    final end = find.text('结束');
    expect(start, findsOneWidget);
    expect(end, findsOneWidget);
    // 标签在日期框上方(照原型:小标在上、值框在下)。
    expect(t.getBottomLeft(start).dy,
        lessThanOrEqualTo(t.getTopLeft(_key('txn-range-start')).dy));
    expect(t.getBottomLeft(end).dy,
        lessThanOrEqualTo(t.getTopLeft(_key('txn-range-end')).dy));

    // 标签挂在日期框自己身上:读屏念的是「开始, 2026-12-01, 按钮」。
    final startData =
        t.getSemantics(_key('txn-range-start')).getSemanticsData();
    expect(startData.label, '开始');
    expect(startData.value, '2026-12-01');
    expect(startData.flagsCollection.isButton, isTrue);
    expect(startData.hasAction(SemanticsAction.tap), isTrue);
    final endData =
        t.getSemantics(_key('txn-range-end')).getSemanticsData();
    expect(endData.label, '结束');
    expect(endData.value, '2026-12-31');
    semantics.dispose();
  });

  testWidgets('范围是某年某月时:年切换停在那一年,该月描边', (t) async {
    await _pump(t, const TxnRange.month(2025, 3), (_) {});
    expect(find.text('2025 年 3 月'), findsOneWidget, reason: '钮面');

    await _open(t);

    expect(find.text('2025'), findsOneWidget);
    final accent = YucaiTheme.light().accent;
    expect(_monthBorder(t, 3).color, accent);
    // 没选中的格子没有描边(次级底色、无描边,见下面的月份格样式用例)。
    expect(_monthDecoration(t, 4).border, isNull);
  });

  // F81 收尾裁定⑥(2026-12-23):月份格照原型 v26——没选中是次级底色、无描边、
  // 次要文字色;选中的那个月是强调色淡底、强调色描边、强调色文字(与快捷项
  // 胶囊同一套);范围是「本月」「上月」时,对应那个月的格子也高亮(原先只有
  // 点过月份格才描边,选着「本月」时十二个格子都是白板)。
  testWidgets('范围是「本月」时:当前月的格子高亮,其余是次级底色、无描边、灰字',
      (t) async {
    await _pump(t, const TxnRange.preset(TxnRangePreset.thisMonth), (_) {});
    await _open(t);
    final theme = YucaiTheme.light();

    expect(_monthDecoration(t, 12).color, theme.accentSoft);
    expect(_monthBorder(t, 12).color, theme.accent);
    expect(_monthText(t, 12).style?.color, theme.accentDeep);

    for (final m in [1, 5, 11]) {
      expect(_monthDecoration(t, m).color, theme.surfaceAlt, reason: '$m 月:次级底色');
      expect(_monthDecoration(t, m).border, isNull, reason: '$m 月:无描边');
      expect(_monthText(t, m).style?.color, theme.muted, reason: '$m 月:灰字');
    }
  });

  testWidgets('范围是「上月」时:上个月的格子高亮;「今年」「全部时间」没有格子高亮',
      (t) async {
    await _pump(t, const TxnRange.preset(TxnRangePreset.lastMonth), (_) {});
    await _open(t);
    expect(_monthBorder(t, 11).color, YucaiTheme.light().accent);
    expect(_monthDecoration(t, 12).border, isNull);

    for (final range in [
      const TxnRange.preset(TxnRangePreset.thisYear),
      TxnRange.allTime,
    ]) {
      // 先丢掉上一棵树:面板开着的时候换范围,面板里的内容不会重建(真机上
      // 选了就收起,不存在这种状态)。
      await t.pumpWidget(const SizedBox());
      await _pump(t, range, (_) {});
      await _open(t);
      for (var m = 1; m <= 12; m++) {
        expect(_monthDecoration(t, m).border, isNull, reason: '$range:$m 月不高亮');
      }
    }
  });

  testWidgets('一月里选「上月」:高亮的是上一年的 12 月,年份停在那一年', (t) async {
    t.view.physicalSize = const Size(390, 900);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: TxnRangeSections(
          value: const TxnRange.preset(TxnRangePreset.lastMonth),
          now: () => DateTime(2027, 1, 15),
          onChanged: (_) {},
        ),
      ),
    ));
    await t.pumpAndSettle();

    expect(find.text('2026'), findsOneWidget, reason: '年份停在高亮那个月所在的一年');
    expect(_monthBorder(t, 12).color, YucaiTheme.light().accent);
    expect(_monthDecoration(t, 1).border, isNull);
  });

  testWidgets('选中的月份格:强调色淡底、强调色描边、强调色文字', (t) async {
    await _pump(t, const TxnRange.month(2025, 3), (_) {});
    await _open(t);
    final theme = YucaiTheme.light();

    expect(_monthDecoration(t, 3).color, theme.accentSoft);
    expect(_monthBorder(t, 3).color, theme.accent);
    expect(_monthBorder(t, 3).width, 1.5);
    expect(_monthText(t, 3).style?.color, theme.accentDeep);
  });

  testWidgets('范围从别的月份换成「本月」时:年份跟到当前月,那个格子高亮', (t) async {
    t.view.physicalSize = const Size(390, 900);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    var value = const TxnRange.month(2025, 3);
    late StateSetter rebuild;
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, setState) {
            rebuild = setState;
            return TxnRangeSections(
              value: value,
              now: () => _now,
              onChanged: (_) {},
            );
          },
        ),
      ),
    ));
    await t.pumpAndSettle();
    expect(find.text('2025'), findsOneWidget);

    rebuild(() => value = const TxnRange.preset(TxnRangePreset.thisMonth));
    await t.pumpAndSettle();

    expect(find.text('2026'), findsOneWidget, reason: '年份跟到高亮那个月所在的年');
    expect(_monthBorder(t, 12).color, YucaiTheme.light().accent);
    expect(_monthDecoration(t, 3).border, isNull, reason: '原来的 2025 年 3 月不再高亮');
  });

  // F81 收尾裁定⑤(2026-12-23):原型 v26 的月份格在桌面的范围面板里是
  // 6 列 × 2 行,在手机的筛选抽屉里是 4 列 × 3 行。面板照旧 6 列;抽屉自己
  // 传 monthColumns: 4(页面层的用例在 transactions_page_test.dart)。
  testWidgets('面板里的月份格:6 列 × 2 行(原型桌面稿)', (t) async {
    await _pump(t, const TxnRange.preset(TxnRangePreset.thisMonth), (_) {});
    await _open(t);

    expect(_monthGrid(t), (columns: 6, rows: 2));
    expect(
      t.getRect(_key('txn-range-month-7')).top,
      greaterThan(t.getRect(_key('txn-range-month-1')).top),
      reason: '7 月换到第二行',
    );
  });

  testWidgets('TxnRangeSections 传 monthColumns: 4:月份格 4 列 × 3 行,一行四个月',
      (t) async {
    t.view.physicalSize = const Size(390, 900);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: TxnRangeSections(
          value: const TxnRange.preset(TxnRangePreset.thisMonth),
          now: () => _now,
          monthColumns: 4,
          onChanged: (_) {},
        ),
      ),
    ));
    await t.pumpAndSettle();

    expect(_monthGrid(t), (columns: 4, rows: 3));
    Rect cell(int month) => t.getRect(_key('txn-range-month-$month'));
    expect(cell(4).top, cell(1).top, reason: '1 到 4 月在同一行');
    expect(cell(4).left, greaterThan(cell(1).left), reason: '从左往右排');
    expect(cell(5).left, cell(1).left, reason: '5 月换行,回到第一列');
    expect(cell(5).top, greaterThan(cell(1).top), reason: '5 月在第二行');
    expect(cell(12).left, cell(4).left, reason: '12 月在第四列');
    expect(cell(12).top, greaterThan(cell(8).top), reason: '12 月在第三行');
  });

  // F81 收尾裁定⑨(2026-12-23):手机的筛选抽屉照原型不画「应用」钮——每选一个
  // 日期,就带着两个框里的这段起止上报(抽屉拿它改自己的草稿,底部的「应用筛选」
  // 统一应用;页面层的用例在 transactions_page_test.dart)。桌面的范围面板不传
  // 这个开关:面板里点任何一项面板就关,要等两个日期选齐,所以留着「应用」钮
  // (上面的「自定义:点日期框弹出日期选择器,选完面板还在;点「应用」上报」)。
  testWidgets('TxnRangeSections 传 applyOnPick:不画「应用」钮,每选一个日期就上报',
      (t) async {
    final changed = <TxnRange>[];
    t.view.physicalSize = const Size(390, 900);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: TxnRangeSections(
          value: const TxnRange.preset(TxnRangePreset.thisMonth),
          now: () => _now,
          applyOnPick: true,
          onChanged: changed.add,
        ),
      ),
    ));
    await t.pumpAndSettle();

    expect(_key('txn-range-apply'), findsNothing, reason: '没有「应用」钮');
    expect(find.text('应用'), findsNothing);
    // 两个日期框撑满整行:结束框的右边与月份格那一行的右边齐平,行尾不留
    // 这枚钮的空位。
    expect(t.getRect(_key('txn-range-end')).right,
        t.getRect(_key('txn-range-month-6')).right);

    // 结束改成 12-20:开始还是框里的 12-01。
    await _pickDate(t, 'txn-range-end', '20');
    expect(changed,
        [TxnRange.custom(DateTime(2026, 12, 1), DateTime(2026, 12, 20))]);
    expect(find.text('自定义起止'), findsOneWidget, reason: '选完部件还在');

    // 开始改成 12-25,比结束晚:按对调后的区间上报(FR-17)。
    await _pickDate(t, 'txn-range-start', '25');
    expect(changed, [
      TxnRange.custom(DateTime(2026, 12, 1), DateTime(2026, 12, 20)),
      TxnRange.custom(DateTime(2026, 12, 20), DateTime(2026, 12, 25)),
    ]);
  });
}
