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
//   - 样子同债务页的排序控件:同样四个字,尺寸相同。
//
// 宿主用裸 MaterialApp(context.yucai 缺失时回落亮色,见 app_design.dart)。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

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

/// 受控宿主:记下每次回调拿到的值。
class _Host extends StatefulWidget {
  const _Host({this.debtToo = false, this.label = '甲项'});
  final bool debtToo;
  final String label;
  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  int? value;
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
    expect(styleOf(t, '默认顺序').fontWeight, FontWeight.w600);
    expect(styleOf(t, '默认顺序').color, isNot(styleOf(t, '甲项').color));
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
  testWidgets('样子同债务页的排序控件:同样四个字,尺寸相同', (t) async {
    await pump(t, host: const _Host(debtToo: true, label: '余额降序'));
    expect(
      t.getSize(find.byKey(const ValueKey('sortControl'))),
      t.getSize(find.byKey(const ValueKey('debt'))),
    );
  });
}
