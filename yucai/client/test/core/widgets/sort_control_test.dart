// TDD RED → GREEN:F83 任务 2 通用排序控件 SortControl 的 widget 单测。
//
// F83 FR-1 / FR-2 / ADR-2:账户、持仓、证券、预算、目标五张表共用一个排序
// 控件,样子逐项照债务页的 DebtSortControl;菜单第一项恒为「默认顺序」(回传
// null,页面走现在的默认序),其后按给定顺序。
//
// 覆盖:
//   - 默认态:按钮面写「默认顺序」。
//   - 菜单:第一项是「默认顺序」,之后按给定顺序;当前项加粗、用强调色。
//   - 选一项:回调一次拿到值,按钮面回显;再开菜单高亮跟着走。
//   - 选回「默认顺序」:回调拿到 null。
//   - ADR-2 写明的三条:提示「排序」、菜单开在按钮下方、最小宽 128;Esc 取消不回调。
//   - 样子同债务页的排序控件:同样四个字,尺寸相同。
//
// 宿主用裸 MaterialApp(context.yucai 缺失时回落亮色,见 app_design.dart)。
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:yucai_client/core/theme/app_design.dart';
import 'package:yucai_client/core/widgets/debt_list_widgets.dart';
import 'package:yucai_client/core/widgets/sort_control.dart';
import 'package:yucai_client/debt/domain/debt_query.dart';

/// 打开排序菜单选一项。先把控件滚进视口(页面可能停在下面);菜单开着的项排在按钮面之后,所以取最后一个。
Future<void> pickSort(WidgetTester t, String label) async {
  await t.ensureVisible(find.byKey(const ValueKey('sortControl')));
  await t.pumpAndSettle();
  await t.tap(find.byKey(const ValueKey('sortControl')));
  await t.pumpAndSettle();
  await t.tap(find.text(label).last);
  await t.pumpAndSettle();
}

/// 菜单开着时它的各项(只有菜单开着才找得到)。
final menuItems = find.byWidgetPredicate((w) => w is PopupMenuItem<dynamic>);

/// 受控宿主:记下每次回调拿到的值;[initial] 是一开始就选中的排序。
class _Host extends StatefulWidget {
  const _Host({this.debtToo = false, this.label = '甲项', this.initial});
  final bool debtToo;
  final String label;
  final int? initial;
  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  late int? value = widget.initial;
  final picked = <int?>[];
  @override
  Widget build(BuildContext context) => MaterialApp(
    home: Scaffold(
      body: Row(
        children: [
          if (widget.debtToo) ...[
            DebtSortControl(
              key: const ValueKey('debt'),
              sortKey: DebtSortKey.amount,
              sortDir: DebtSortDir.desc,
              onChanged: (_, __) {},
            ),
            const SizedBox(width: 20),
          ],
          SortControl<int>(
            options: [
              SortOption(value: 1, label: widget.label),
              const SortOption(value: 2, label: '乙项'),
            ],
            value: value,
            onChanged: (v) => setState(() {
              picked.add(v);
              value = v;
            }),
          ),
        ],
      ),
    ),
  );
}

void main() {
  Future<_HostState> pump(WidgetTester t, {_Host host = const _Host()}) async {
    await t.pumpWidget(host);
    await t.pumpAndSettle();
    return t.state<_HostState>(find.byType(_Host));
  }

  TextStyle styleOf(WidgetTester t, String label) =>
      t.widget<Text>(find.text(label).last).style!;

  testWidgets('默认:按钮面写「默认顺序」', (t) async {
    await pump(t);
    expect(find.text('默认顺序'), findsOneWidget);
  });
  testWidgets('菜单:第一项是「默认顺序」,之后按给定顺序;当前项加粗、用强调色', (t) async {
    await pump(t);
    await t.tap(find.byKey(const ValueKey('sortControl')));
    await t.pumpAndSettle();
    expect(
      t.getTopLeft(find.text('默认顺序').last).dy,
      lessThan(t.getTopLeft(find.text('甲项').last).dy),
    );
    expect(
      t.getTopLeft(find.text('甲项').last).dy,
      lessThan(t.getTopLeft(find.text('乙项').last).dy),
    );
    // 当前项的颜色就是强调色令牌(从控件自己的 context 取)。
    final accent = t
        .element(find.byKey(const ValueKey('sortControl')))
        .yucai
        .accent;
    expect(styleOf(t, '默认顺序').fontWeight, FontWeight.w600);
    expect(styleOf(t, '默认顺序').color, accent);
    expect(styleOf(t, '甲项').color, isNot(accent));
    expect(styleOf(t, '甲项').fontWeight, FontWeight.w400);
  });
  testWidgets('选一项:回调一次拿到值,按钮面回显;再开菜单高亮跟着走', (t) async {
    final s = await pump(t);
    await pickSort(t, '甲项');
    expect(s.picked, [1]);
    expect(find.text('甲项'), findsOneWidget);
    expect(find.text('默认顺序'), findsNothing);
    await t.tap(find.byKey(const ValueKey('sortControl')));
    await t.pumpAndSettle();
    expect(styleOf(t, '甲项').fontWeight, FontWeight.w600);
    expect(styleOf(t, '默认顺序').fontWeight, FontWeight.w400);
  });
  testWidgets('选回「默认顺序」:回调拿到 null', (t) async {
    final s = await pump(t);
    await pickSort(t, '甲项');
    await pickSort(t, '默认顺序');
    expect(s.picked, [1, null]);
    expect(find.text('默认顺序'), findsOneWidget);
  });
  testWidgets('ADR-2 的三条:提示「排序」、菜单开在按钮下方、最小宽 128;Esc 取消不回调', (t) async {
    final s = await pump(t);
    final button = t.widget<PopupMenuButton<dynamic>>(
      find.byKey(const ValueKey('sortControl')),
    );
    expect(button.tooltip, '排序');
    expect(button.position, PopupMenuPosition.under);
    expect(button.constraints?.minWidth, 128);
    // 菜单开在按钮下面:第一项的上沿不低于按钮的下沿。
    await t.tap(find.byKey(const ValueKey('sortControl')));
    await t.pumpAndSettle();
    expect(menuItems, findsNWidgets(3));
    expect(
      t.getTopLeft(menuItems.first).dy,
      greaterThanOrEqualTo(
        t.getBottomLeft(find.byKey(const ValueKey('sortControl'))).dy,
      ),
    );
    // Esc 取消:菜单关掉,回调一次也没来。
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(menuItems, findsNothing);
    expect(s.picked, isEmpty);
    expect(find.text('默认顺序'), findsOneWidget);
  });
  testWidgets('样子同债务页的排序控件:同样四个字,尺寸相同', (t) async {
    // 一开始就选着甲项,面上真的显示「余额降序」—— 和债务页的「金额降序」一样
    // 四个字,比尺寸才有意义。
    await pump(t, host: const _Host(debtToo: true, label: '余额降序', initial: 1));
    expect(find.text('余额降序'), findsOneWidget);
    expect(find.text('金额降序'), findsOneWidget);
    expect(
      t.getSize(find.byKey(const ValueKey('sortControl'))),
      t.getSize(find.byKey(const ValueKey('debt'))),
    );
  });
}
