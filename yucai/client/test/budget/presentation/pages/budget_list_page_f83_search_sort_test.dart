// F83 任务 7 — 预算页搜索与排序的页面测试(FR-1、FR-2、FR-3、FR-4、FR-6):新加的
// 搜索行(搜索框 + 右端的排序控件);选了排序之后整列平铺,没有「超支 / 正常」组
// 标题;搜索只看预算名,和月份、状态筛选、排序一起用,筛选条的计数不随搜索变;
// 排序、搜索都是页面自己的状态,页面重新建立时回到默认。
//
// harness、替身照 budget_list_page_test.dart 抄,页面部件多一个 key 参数:同一个
// harness 再 pumpWidget 一次 State 会留着,换 key 才是「页面重新建立」。
// 搜索框、排序控件、名称比较是 F9 和任务 1、2 的产物,这里只经页面间接用到。
import 'package:dartz/dartz.dart' as dartz;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:yucai_client/budget/domain/entities/budget_entity.dart';
import 'package:yucai_client/budget/domain/repositories/budget_repository.dart';
import 'package:yucai_client/budget/presentation/bloc/budget_bloc.dart';
import 'package:yucai_client/budget/presentation/bloc/budget_event.dart';
import 'package:yucai_client/budget/presentation/pages/budget_list_page.dart';
import 'package:yucai_client/core/widgets/search_field.dart';

class _MockRepo extends Mock implements BudgetRepository {}

BudgetView _budget({
  required String id,
  required String name,
  required String month,
  required int totalAmountCents,
  required int totalActualCents,
  required double usagePct,
  String currencyCode = 'CNY',
}) => BudgetView(
  id: id,
  name: name,
  month: month,
  currencyCode: currencyCode,
  totalAmountCents: totalAmountCents,
  totalActualCents: totalActualCents,
  usagePct: usagePct,
);

String _currentMonth() {
  final t = DateTime.now();
  return '${t.year}-${t.month.toString().padLeft(2, '0')}';
}

/// plain MaterialApp harness(无 GoRouter;用于非导航断言)。
Widget _harness(List<BudgetView> budgets, {Key? key}) {
  final repo = _MockRepo();
  registerFallbackValue(const LoadListRequested());
  when(
    () => repo.listBudgets(activeOnly: any(named: 'activeOnly')),
  ).thenAnswer((_) async => dartz.Right(budgets));
  return MaterialApp(
    home: BlocProvider<BudgetBloc>(
      create: (_) => BudgetBloc(repo),
      child: BudgetListPage(key: key),
    ),
  );
}

/// 每个名字在屏幕上的位置(先上后左)排出阅读顺序;列表和网格都适用。
List<String> visualOrder(WidgetTester t, List<String> names) {
  final at = [for (final n in names) (n, t.getTopLeft(find.text(n)))];
  at.sort((p, q) {
    final row = p.$2.dy.compareTo(q.$2.dy);
    return row != 0 ? row : p.$2.dx.compareTo(q.$2.dx);
  });
  return [for (final e in at) e.$1];
}

/// 打开排序菜单选一项。先把控件滚进视口(页面可能停在下面);菜单开着的项排在按钮面之后,所以取最后一个。
Future<void> pickSort(WidgetTester t, String label) async {
  await t.ensureVisible(find.byKey(const ValueKey('sortControl')));
  await t.pumpAndSettle();
  await t.tap(find.byKey(const ValueKey('sortControl')));
  await t.pumpAndSettle();
  await t.tap(find.text(label).last);
  await t.pumpAndSettle();
}

/// 菜单从上到下的顺序(F83 design ADR-3):打开控件,各项的 dy 严格递增;再按 Esc
/// 关掉。菜单开着时它的项排在按钮面之后,所以每一项取最后一个。
Future<void> expectMenuOrder(WidgetTester t, List<String> labels) async {
  await t.ensureVisible(find.byKey(const ValueKey('sortControl')));
  await t.pumpAndSettle();
  await t.tap(find.byKey(const ValueKey('sortControl')));
  await t.pumpAndSettle();
  final dys = [for (final l in labels) t.getTopLeft(find.text(l).last).dy];
  for (var i = 1; i < dys.length; i++) {
    expect(
      dys[i],
      greaterThan(dys[i - 1]),
      reason: '「${labels[i]}」应排在「${labels[i - 1]}」下面',
    );
  }
  await t.sendKeyEvent(LogicalKeyboardKey.escape);
  await t.pumpAndSettle();
}

/// 往页面唯一的搜索框里输入并提交(回车)。
Future<void> search(WidgetTester t, String text) async {
  await t.enterText(find.byType(TextField), text);
  await t.testTextInput.receiveAction(TextInputAction.search);
  await t.pumpAndSettle();
}

void main() {
  // 桌面视口(1 逻辑像素 = 1 物理像素)。
  const size = Size(1400, 900);

  /// 每条用例的开头:设好视口,挂上 [budgets],等数据到位。
  Future<void> openPage(WidgetTester t, List<BudgetView> budgets) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(_harness(budgets));
    await t.pumpAndSettle();
  }

  final month = _currentMonth();
  // 本月六张,照 spec FR-1:超支两张(伙食费、学习基金),正常四张。
  final six = [
    _budget(
      id: 'b1',
      name: '伙食费',
      month: month,
      totalAmountCents: 300000,
      totalActualCents: 360000,
      usagePct: 120.0,
    ),
    _budget(
      id: 'b2',
      name: '学习基金',
      month: month,
      totalAmountCents: 80000,
      totalActualCents: 90000,
      usagePct: 113.0,
    ),
    _budget(
      id: 'b3',
      name: '房租',
      month: month,
      totalAmountCents: 450000,
      totalActualCents: 450000,
      usagePct: 100.0,
    ),
    _budget(
      id: 'b4',
      name: '交通费',
      month: month,
      totalAmountCents: 50000,
      totalActualCents: 32000,
      usagePct: 64.0,
    ),
    _budget(
      id: 'b5',
      name: '娱乐开销',
      month: month,
      totalAmountCents: 60000,
      totalActualCents: 15000,
      usagePct: 25.0,
    ),
    _budget(
      id: 'b6',
      name: '本月预算',
      month: month,
      totalAmountCents: 300000,
      totalActualCents: 5000,
      usagePct: 2.0,
    ),
  ];
  final sixNames = [for (final b in six) b.name];
  const byName = ['本月预算', '房租', '伙食费', '交通费', '学习基金', '娱乐开销'];

  /// [of] 里的名称按拼音升序(从 [byName] 里照原顺序挑出来)。
  List<String> pinyinAsc(Iterable<String> of) => [
    for (final n in byName)
      if (of.contains(n)) n,
  ];

  testWidgets('默认:先「超支」组后「正常」组,带组标题;搜索框和控件在(F83 FR-1、FR-4)', (t) async {
    await openPage(t, six);
    expect(find.text('搜索预算名…'), findsOneWidget);
    expect(find.text('默认顺序'), findsOneWidget);
    expect(find.text('超支'), findsNWidgets(2)); // 筛选片 + 组标题
    expect(find.text('正常'), findsNWidgets(2));
    expect(visualOrder(t, sixNames), [
      '伙食费',
      '学习基金',
      '房租',
      '交通费',
      '娱乐开销',
      '本月预算',
    ]);
  });

  testWidgets('菜单顺序:「默认顺序」在最前,其后已用比例、预算金额、名称各先降后升(F83 design ADR-3)', (
    t,
  ) async {
    await openPage(t, six);
    await expectMenuOrder(t, [
      '默认顺序',
      '已用比例降序',
      '已用比例升序',
      '预算金额降序',
      '预算金额升序',
      '名称降序',
      '名称升序',
    ]);
    // Esc 只是关掉菜单:没选东西,面上还是「默认顺序」。
    expect(find.text('默认顺序'), findsOneWidget);
  });

  testWidgets('名称升序:平铺,卡片自带的标记都在(F83 FR-1、FR-3)', (t) async {
    await openPage(t, six);
    await pickSort(t, '名称升序');
    expect(visualOrder(t, sixNames), byName);
    expect(find.text('超支'), findsOneWidget);
    expect(find.text('正常'), findsOneWidget);
    expect(find.text('120%'), findsWidgets);
    expect(find.text('113%'), findsWidgets);
    expect(find.text('超支 ¥600.00'), findsWidgets);
    expect(find.text('超支 ¥100.00'), findsWidgets);
  });

  testWidgets('已用比例、预算金额、名称各项;值相同的按名称(F83 FR-2、FR-3)', (t) async {
    await openPage(t, six);
    await pickSort(t, '已用比例升序');
    expect(visualOrder(t, sixNames), [
      '本月预算',
      '娱乐开销',
      '交通费',
      '房租',
      '学习基金',
      '伙食费',
    ]);
    await pickSort(t, '预算金额降序');
    expect(visualOrder(t, sixNames), [
      '房租',
      '本月预算',
      '伙食费',
      '学习基金',
      '娱乐开销',
      '交通费',
    ]);
    await pickSort(t, '已用比例降序');
    expect(visualOrder(t, sixNames), [
      '伙食费',
      '学习基金',
      '房租',
      '交通费',
      '娱乐开销',
      '本月预算',
    ]);
    // 平铺只剩筛选片;这个顺序和默认的分组顺序相同,靠这一句区分。
    expect(find.text('超支'), findsOneWidget);
    await pickSort(t, '预算金额升序');
    expect(visualOrder(t, sixNames), [
      '交通费',
      '娱乐开销',
      '学习基金',
      '本月预算',
      '伙食费',
      '房租',
    ]);
    await pickSort(t, '名称降序');
    expect(visualOrder(t, sixNames), [
      '娱乐开销',
      '学习基金',
      '交通费',
      '伙食费',
      '房租',
      '本月预算',
    ]);
  });

  testWidgets('搜名称,清除恢复;和状态筛选、排序一起用(F83 FR-4)', (t) async {
    await openPage(t, six);
    await pickSort(t, '名称升序');
    // 控件面回显当前排序。
    expect(find.text('名称升序'), findsOneWidget);
    await search(t, '费');
    const fei = ['伙食费', '交通费'];
    expect(visualOrder(t, fei), pinyinAsc(fei));
    expect(find.text('房租'), findsNothing);
    // 搜索词有效时换排序,搜索词留着(F83 FR-6):还是只剩这两张「费」,只是顺序
    // 反过来;搜索框里的词也还在。
    await pickSort(t, '名称降序');
    expect(visualOrder(t, fei), pinyinAsc(fei).reversed.toList());
    for (final n in sixNames.where((n) => !fei.contains(n))) {
      expect(find.text(n), findsNothing, reason: '换排序不该动搜索词:$n');
    }
    expect(find.text('费'), findsOneWidget);
    expect(find.text('名称降序'), findsOneWidget);
    // 换回「名称升序」,下面照旧。
    await pickSort(t, '名称升序');
    expect(visualOrder(t, fei), pinyinAsc(fei));
    // 任意位置:取名称中间的字(F83 FR-4)。
    await search(t, '食');
    expect(find.text('伙食费'), findsOneWidget);
    expect(find.text('交通费'), findsNothing);
    await t.tap(find.byTooltip('清除搜索'));
    await t.pumpAndSettle();
    expect(visualOrder(t, sixNames), byName);
    await t.tap(find.text('正常'));
    await t.pumpAndSettle();
    // 「全部」片的计数是单独一个 Text,还是本月的全部 6 条:计数不随状态筛选变。
    expect(find.text('6'), findsOneWidget);
    // 「名称升序」还选着(FR-6:排序是页面的状态,换筛选不丢):四张正常预算平铺,
    // 按拼音 ben < fang < jiao < yu。
    expect(visualOrder(t, ['本月预算', '交通费', '房租', '娱乐开销']), [
      '本月预算',
      '房租',
      '交通费',
      '娱乐开销',
    ]);
    // 选回「默认顺序」:分组回来(筛选片 + 组标题),组内是原来的顺序。
    await pickSort(t, '默认顺序');
    expect(find.text('正常'), findsNWidgets(2)); // 筛选片 + 组标题
    expect(visualOrder(t, ['本月预算', '交通费', '房租', '娱乐开销']), [
      '房租',
      '交通费',
      '娱乐开销',
      '本月预算',
    ]);
    // 选回默认不动状态筛选:超支的伙食费仍不在列表里。
    expect(find.text('伙食费'), findsNothing);
  });

  testWidgets('搜索没有结果:「未找到匹配的预算」,搜索框和筛选条还在;筛选条计数不变', (t) async {
    await openPage(t, six);
    await search(t, 'zzz');
    expect(find.text('未找到匹配的预算'), findsOneWidget);
    expect(find.text('该状态本月无预算'), findsNothing);
    expect(find.text('搜索预算名…'), findsOneWidget);
    expect(
      find.text('6'),
      findsOneWidget,
      reason: '「全部」片的计数是单独一个 Text,仍按本月全部算',
    );
    await t.tap(find.byTooltip('清除搜索'));
    await t.pumpAndSettle();
    expect(find.text('未找到匹配的预算'), findsNothing);
    expect(visualOrder(t, sixNames), [
      '伙食费',
      '学习基金',
      '房租',
      '交通费',
      '娱乐开销',
      '本月预算',
    ]);
  });

  testWidgets('空状态的两句话随搜索词切换;排序选着、筛选后为空不崩', (t) async {
    // 只有正常预算的月份:选「超支」一片都没有。
    await openPage(t, [six[2], six[3], six[4], six[5]]);
    await pickSort(t, '名称升序');
    await t.tap(find.text('超支'));
    await t.pumpAndSettle();
    expect(find.text('该状态本月无预算'), findsOneWidget);
    expect(find.text('未找到匹配的预算'), findsNothing);
    await search(t, 'zzz');
    expect(find.text('未找到匹配的预算'), findsOneWidget);
    await t.tap(find.byTooltip('清除搜索'));
    await t.pumpAndSettle();
    expect(find.text('该状态本月无预算'), findsOneWidget);
  });

  testWidgets('页面重新建立回到默认(F83 FR-6)', (t) async {
    await openPage(t, six);
    await pickSort(t, '名称升序');
    await t.pumpWidget(_harness(six, key: const ValueKey('reborn')));
    await t.pumpAndSettle();
    expect(find.text('默认顺序'), findsOneWidget);
    expect(find.text('超支'), findsNWidgets(2));
  });

  testWidgets('窄窗口:搜索行放得下,有搜索词、选了最长的排序项也放得下', (t) async {
    await openPage(t, six);
    t.view.physicalSize = const Size(390, 844);
    await t.pumpAndSettle(); // 设完尺寸要出一帧,才按新宽度重排
    expect(t.takeException(), isNull);
    expect(find.byType(SearchField), findsOneWidget);
    expect(find.byKey(const ValueKey('sortControl')), findsOneWidget);
    // 搜索框里有词、控件面是六个字的「已用比例降序」(最长的一项):行里不溢出。
    await search(t, '费');
    await pickSort(t, '已用比例降序');
    expect(t.takeException(), isNull);
    expect(find.byKey(const ValueKey('sortControl')), findsOneWidget);
  });
}
