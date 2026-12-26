// F83 任务 8 — 目标页搜索与排序的页面测试(FR-1、FR-2、FR-3、FR-4、FR-6):新加的
// 搜索行(搜索框 + 右端的排序控件);选了排序之后整列平铺,没有「进行中 / 已完成」
// 组标题;搜索看名称和备注,和类型筛选、排序一起用,筛选条的计数不随搜索变;
// 排序、搜索都是页面自己的状态,页面重新建立时回到默认。
//
// harness、替身照 goal_list_page_test.dart 抄,页面部件多一个 key 参数:同一个
// harness 再 pumpWidget 一次 State 会留着,换 key 才是「页面重新建立」。
// 搜索框、排序控件、名称比较是 F9 和任务 1、2 的产物,这里只经页面间接用到。
import 'package:dartz/dartz.dart' as dartz;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:yucai_client/core/widgets/search_field.dart';
import 'package:yucai_client/goal/domain/entities/goal_entity.dart';
import 'package:yucai_client/goal/domain/repositories/goal_repository.dart';
import 'package:yucai_client/goal/presentation/bloc/goal_bloc.dart';
import 'package:yucai_client/goal/presentation/bloc/goal_event.dart';
import 'package:yucai_client/goal/presentation/pages/goal_list_page.dart';

class _MockRepo extends Mock implements GoalRepository {}

GoalView _goal({
  required String id,
  required String name,
  required GoalType type,
  required int targetAmountCents,
  int currentAmountCents = 0,
  String currencyCode = 'CNY',
  DateTime? deadline,
  bool isCompleted = false,
  String? notes,
}) => GoalView(
  id: id,
  name: name,
  type: type,
  targetAmountCents: targetAmountCents,
  currentAmountCents: currentAmountCents,
  currencyCode: currencyCode,
  deadline: deadline,
  isCompleted: isCompleted,
  notes: notes,
);

/// plain MaterialApp harness(无 GoRouter;用于非导航断言)。
Widget _harness(List<GoalView> goals, {Key? key}) {
  final repo = _MockRepo();
  registerFallbackValue(const LoadListRequested());
  when(
    () => repo.listGoals(
      type: any(named: 'type'),
      completed: any(named: 'completed'),
    ),
  ).thenAnswer((_) async => dartz.Right(goals));
  return MaterialApp(
    home: BlocProvider<GoalBloc>(
      create: (_) => GoalBloc(repo),
      child: GoalListPage(key: key),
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

  /// 每条用例的开头:设好视口,挂上 [goals],等数据到位。
  Future<void> openPage(WidgetTester t, List<GoalView> goals) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(_harness(goals));
    await t.pumpAndSettle();
  }

  // 七张,照 spec FR-1、FR-2、FR-4:五张进行中(其中两张没填截止日)、两张已完成;
  // 日期写死。
  final seven = [
    _goal(
      id: 'g1',
      name: '旅行基金',
      type: GoalType.savings,
      targetAmountCents: 1000000,
      deadline: DateTime(2027, 1, 15),
    ),
    _goal(
      id: 'g2',
      name: '换车',
      type: GoalType.savings,
      targetAmountCents: 2000000,
      deadline: DateTime(2027, 3, 15),
      notes: '五年内换新能源',
    ),
    _goal(
      id: 'g3',
      name: '还清房贷',
      type: GoalType.debtPayoff,
      targetAmountCents: 5000000,
      deadline: DateTime(2027, 11, 15),
    ),
    _goal(
      id: 'g4',
      name: '购房首付',
      type: GoalType.savings,
      targetAmountCents: 1000000,
      currentAmountCents: 190000,
    ),
    _goal(
      id: 'g5',
      name: '应急备用金',
      type: GoalType.savings,
      targetAmountCents: 3000000,
    ),
    _goal(
      id: 'g6',
      name: '给孩子存教育金',
      type: GoalType.savings,
      targetAmountCents: 1000000,
      isCompleted: true,
    ),
    _goal(
      id: 'g7',
      name: '买台新电脑',
      type: GoalType.investment,
      targetAmountCents: 800000,
      isCompleted: true,
      deadline: DateTime(2026, 11, 15),
    ),
  ];
  final sevenNames = [for (final g in seven) g.name];
  const byName = ['给孩子存教育金', '购房首付', '换车', '还清房贷', '旅行基金', '买台新电脑', '应急备用金'];

  testWidgets('默认:先「进行中」后「已完成」,带组标题;搜索框和控件在(F83 FR-1、FR-4)', (t) async {
    await openPage(t, seven);
    expect(find.text('搜索目标名、备注…'), findsOneWidget);
    expect(find.text('默认顺序'), findsOneWidget);
    expect(find.text('进行中'), findsOneWidget);
    expect(find.text('已完成'), findsOneWidget);
    final o = visualOrder(t, sevenNames);
    // 进行中的在前(截止日近的在前),已完成的两张在后;没填截止日的两张之间不钉先后。
    expect(o.indexOf('旅行基金'), lessThan(o.indexOf('换车')));
    expect(o.indexOf('换车'), lessThan(o.indexOf('还清房贷')));
    expect(o.indexOf('还清房贷'), lessThan(o.indexOf('给孩子存教育金')));
  });

  testWidgets('菜单顺序:「默认顺序」在最前,其后截止日、进度、名称(F83 design ADR-3)', (t) async {
    await openPage(t, seven);
    await expectMenuOrder(t, [
      '默认顺序',
      '截止日升序',
      '截止日降序',
      '进度降序',
      '进度升序',
      '名称降序',
      '名称升序',
    ]);
    // Esc 只是关掉菜单:没选东西,面上还是「默认顺序」。
    expect(find.text('默认顺序'), findsOneWidget);
  });

  testWidgets('名称升序:平铺,已完成的仍带「已达成」(F83 FR-1、FR-3)', (t) async {
    await openPage(t, seven);
    await pickSort(t, '名称升序');
    expect(visualOrder(t, sevenNames), byName);
    expect(find.text('进行中'), findsNothing);
    expect(find.text('已完成'), findsNothing);
    expect(find.text('已达成'), findsWidgets);
    // 选回「默认顺序」:回到分组渲染(F83 FR-1)。
    await pickSort(t, '默认顺序');
    expect(find.text('进行中'), findsOneWidget);
    expect(find.text('已完成'), findsOneWidget);
  });

  testWidgets('截止日升序、降序:没填的在后,先后不变(F83 FR-2)', (t) async {
    await openPage(t, seven);
    await pickSort(t, '截止日升序');
    expect(visualOrder(t, sevenNames), [
      '买台新电脑',
      '旅行基金',
      '换车',
      '还清房贷',
      '给孩子存教育金',
      '购房首付',
      '应急备用金',
    ]);
    await pickSort(t, '截止日降序');
    expect(visualOrder(t, sevenNames), [
      '还清房贷',
      '换车',
      '旅行基金',
      '买台新电脑',
      '给孩子存教育金',
      '购房首付',
      '应急备用金',
    ]);
  });

  testWidgets('进度降序:购房首付在第一个,其余接着按名称(F83 FR-2)', (t) async {
    await openPage(t, seven);
    await pickSort(t, '进度降序');
    expect(visualOrder(t, sevenNames), [
      '购房首付',
      '给孩子存教育金',
      '换车',
      '还清房贷',
      '旅行基金',
      '买台新电脑',
      '应急备用金',
    ]);
    // 六个排序项都点到:进度升序(其余六张都是 0%,按名称;购房首付 19% 在最后)、名称降序。
    await pickSort(t, '进度升序');
    expect(visualOrder(t, sevenNames), [
      '给孩子存教育金',
      '换车',
      '还清房贷',
      '旅行基金',
      '买台新电脑',
      '应急备用金',
      '购房首付',
    ]);
    await pickSort(t, '名称降序');
    expect(visualOrder(t, sevenNames), [
      '应急备用金',
      '买台新电脑',
      '旅行基金',
      '还清房贷',
      '换车',
      '购房首付',
      '给孩子存教育金',
    ]);
  });

  testWidgets('搜备注(F83 FR-4)', (t) async {
    await openPage(t, seven);
    await search(t, '新能源');
    expect(find.text('换车'), findsOneWidget);
    expect(find.text('旅行基金'), findsNothing);
    expect(find.text('应急备用金'), findsNothing);
    // 任意位置:再取备注中间的字(「新能源」在备注的末尾,钉不住 contains)。
    await search(t, '内换新');
    expect(find.text('换车'), findsOneWidget);
    expect(find.text('旅行基金'), findsNothing);
  });

  testWidgets('搜索和类型筛选一起用(F83 FR-4)', (t) async {
    await openPage(t, seven);
    await t.tap(find.text('储蓄'));
    await t.pumpAndSettle();
    await search(t, '基金');
    expect(find.text('旅行基金'), findsOneWidget);
    expect(find.text('应急备用金'), findsNothing);
    expect(find.text('换车'), findsNothing);
    // 任意位置:再取名称中间的字(「基金」在名称的末尾)。
    await search(t, '行基');
    expect(find.text('旅行基金'), findsOneWidget);
    expect(find.text('应急备用金'), findsNothing);
  });

  testWidgets('搜索没有结果:「未找到匹配的目标」,筛选条和搜索框还在(F83 FR-4)', (t) async {
    await openPage(t, seven);
    await search(t, 'zzz');
    expect(find.text('未找到匹配的目标'), findsOneWidget);
    expect(find.text('该类型下无目标'), findsNothing);
    expect(find.text('全部'), findsOneWidget);
    // 「全部」片的计数是单独一个 Text,仍按全部目标算,不随搜索变(F83 FR-4)。
    expect(find.text('7'), findsOneWidget);
    expect(find.text('搜索目标名、备注…'), findsOneWidget);
    await t.tap(find.byTooltip('清除搜索'));
    await t.pumpAndSettle();
    expect(find.text('进行中'), findsOneWidget);
  });

  testWidgets('排序是页面的状态;页面重新建立回到默认(F83 FR-6)', (t) async {
    await openPage(t, seven);
    await pickSort(t, '截止日降序');
    await t.tap(find.text('储蓄'));
    await t.pumpAndSettle();
    // 筛选条的计数不随类型筛选变:「全部」7、「储蓄」5 是各片上单独的 Text。
    expect(find.text('7'), findsOneWidget);
    expect(find.text('5'), findsOneWidget);
    // 选着「储蓄」、排序也选着(平铺,没有组标题)时再换一次排序:计数不动,
    // 筛选也不丢(F83 FR-6)。
    expect(find.text('进行中'), findsNothing);
    await pickSort(t, '进度升序');
    expect(find.text('7'), findsOneWidget);
    expect(find.text('5'), findsOneWidget);
    expect(find.text('进行中'), findsNothing);
    expect(find.text('还清房贷'), findsNothing, reason: '换排序不该动类型筛选');
    await pickSort(t, '截止日降序');
    await t.tap(find.text('全部'));
    await t.pumpAndSettle();
    expect(find.text('截止日降序'), findsOneWidget);
    expect(visualOrder(t, ['还清房贷', '旅行基金']), ['还清房贷', '旅行基金']);
    await t.pumpWidget(_harness(seven, key: const ValueKey('reborn')));
    await t.pumpAndSettle();
    expect(find.text('默认顺序'), findsOneWidget);
    expect(find.text('进行中'), findsOneWidget);
    // 回到的是原来的顺序:排序没动上游的列表(已完成的两张仍是给孩子存教育金在前;
    // 按「截止日降序」排过时是买台新电脑在前)(F83 FR-1、FR-6)。
    expect(visualOrder(t, ['买台新电脑', '给孩子存教育金']), ['给孩子存教育金', '买台新电脑']);
  });

  testWidgets('空状态的两句话随搜索词切换;排序选着、筛选后为空,那句话照出(F83 FR-1、FR-4)', (t) async {
    // 七张里「投资」只有买台新电脑一张:去掉所有投资类,选「投资」一片都没有。
    // 按类型挑,不看夹具里的先后。
    await openPage(
      t,
      seven.where((g) => g.type != GoalType.investment).toList(),
    );
    await pickSort(t, '截止日升序');
    await t.tap(find.text('投资'));
    await t.pumpAndSettle();
    expect(find.text('该类型下无目标'), findsOneWidget);
    expect(find.text('未找到匹配的目标'), findsNothing);
    await search(t, 'zzz');
    expect(find.text('截止日升序'), findsOneWidget);
    expect(find.text('未找到匹配的目标'), findsOneWidget);
    await t.tap(find.byTooltip('清除搜索'));
    await t.pumpAndSettle();
    expect(find.text('该类型下无目标'), findsOneWidget);
  });

  testWidgets('窄窗口:搜索行放得下,有搜索词、选了最长的排序项也放得下', (t) async {
    await openPage(t, seven);
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpAndSettle(); // 设完尺寸要出一帧,才按新宽度重排
    expect(t.takeException(), isNull);
    expect(find.byType(SearchField), findsOneWidget);
    expect(find.byKey(const ValueKey('sortControl')), findsOneWidget);
    // 搜索框里有词、控件面是五个字的「截止日升序」(最长的一项):行里不溢出。
    await search(t, '基金');
    await pickSort(t, '截止日升序');
    expect(t.takeException(), isNull);
    expect(find.byKey(const ValueKey('sortControl')), findsOneWidget);
  });
}
