// Task 9 — widget tests for BudgetDetailPage(对齐 OD 原型后:ConicProgressRing hero
//  + per-item 表格 + 超支 tag)。
//
// 驱动真实 BudgetBloc(mocktail BudgetRepository),seed BudgetDetailLoaded。
// 验证(对齐原型 + goal 对齐范式):
//   - 头部 hero:Name + Month + ConicProgressRing(UsagePct%)+ TotalActual/TotalAmount/Remaining。
//   - per-item 列表:每行 account 名 + Planned/Actual + mini 进度条 + 占比% + 超支 tag。
//   - 2 items:一个 ~50% 正常(金),一个 ~120% 超支(红 + 超 tag)。
//     排序按 actual 降序(brief:超支项 actual 大,排在前)。
//   - loading → CircularProgressIndicator;error → message。
//   - 编辑(lucide pencil)tap → push '/budgets/:id/edit'。
//   - 删除(lucide trash2)→ confirm dialog → 确认 → dispatch DeleteBudgetRequested +
//     pop 回列表。
//
// 复用 budget_list_page_test 的 harness 范式(plain MaterialApp + mock repo)。
import 'dart:async';

import 'package:dartz/dartz.dart' as dartz;
import 'package:design_kit/design_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';

import 'package:yucai_client/budget/domain/entities/budget_entity.dart';
import 'package:yucai_client/budget/domain/repositories/budget_repository.dart';
import 'package:yucai_client/budget/presentation/bloc/budget_bloc.dart';
import 'package:yucai_client/core/theme/app_design.dart';
import 'package:yucai_client/budget/presentation/bloc/budget_event.dart';
import 'package:yucai_client/budget/presentation/pages/budget_detail_page.dart';
import 'package:yucai_client/core/error/failures.dart';
import 'package:yucai_client/core/shell_detail_title.dart';
import 'package:yucai_client/core/widgets/conic_progress_ring.dart';

import '../../../core/selection/selection_test_support.dart';

class _MockRepo extends Mock implements BudgetRepository {}

BudgetItemView _item({
  required String id,
  required String accountId,
  String? accountName,
  required int planned,
  required int actual,
}) =>
    BudgetItemView(
      id: id,
      accountId: accountId,
      accountName: accountName,
      plannedAmountCents: planned,
      actualAmountCents: actual,
    );

BudgetView _budget({
  required String id,
  required String name,
  required String month,
  required int totalAmount,
  required int totalActual,
  required double usagePct,
  List<BudgetItemView> items = const [],
  String currency = 'CNY',
}) =>
    BudgetView(
      id: id,
      name: name,
      month: month,
      currencyCode: currency,
      totalAmountCents: totalAmount,
      totalActualCents: totalActual,
      usagePct: usagePct,
      items: items,
    );

/// harness:注入 BudgetBloc(mock repo)。getBudget([id]) 固定返回 [budget];
/// deleteBudget 由测试内 stub 控制(默认 Right(void))。
Widget _harness({
  required _MockRepo repo,
  required BudgetView budget,
}) {
  return MaterialApp(
    home: BlocProvider<BudgetBloc>(
      create: (_) => BudgetBloc(repo),
      child: BudgetDetailPage(id: budget.id),
    ),
  );
}

void _stubDetail(_MockRepo repo, BudgetView budget) {
  when(() => repo.getBudget(any())).thenAnswer((_) async => dartz.Right(budget));
}

void main() {
  const desktop = Size(1400, 900);

  // 2 items:一个 ~50% 正常(i1,餐饮,actual 100000),一个 ~120% 超支
  // (i2,accountName null → 占位「分类账户」,actual 120000)。
  // 排序按 actual 降序 → i2 在前(120000),i1 在后(100000)。
  final items = [
    _item(
      id: 'i1',
      accountId: 'a1',
      accountName: '餐饮',
      planned: 200000, // ¥2,000.00
      actual: 100000, // ¥1,000.00 → 50%
    ),
    _item(
      id: 'i2',
      accountId: 'a2',
      // accountName null → 占位 '分类账户'(brief Step 2 MVP)。
      planned: 100000, // ¥1,000.00
      actual: 120000, // ¥1,200.00 → 120% 超支
    ),
  ];
  final budget = _budget(
    id: 'b1',
    name: '日常开销',
    month: '2026-07',
    totalAmount: 300000, // ¥3,000.00
    totalActual: 220000, // ¥2,200.00 → ~73.3%
    usagePct: 73.3,
    items: items,
  );

  void setDesktop(WidgetTester t) {
    t.view.physicalSize = desktop;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
  }

  testWidgets('renders hero: name + month + conic ring + usage pct',
      (t) async {
    setDesktop(t);
    final repo = _MockRepo();
    registerFallbackValue(const LoadListRequested());
    _stubDetail(repo, budget);

    await t.pumpWidget(_harness(repo: repo, budget: budget));
    await t.pumpAndSettle();

    // Name + Month。
    expect(find.text('日常开销'), findsOneWidget);
    expect(find.text('2026-07'), findsWidgets);
    // hero ConicProgressRing(UsagePct%)。
    expect(find.byKey(const ValueKey('budgetDetailRing')), findsOneWidget);
    expect(find.byType(ConicProgressRing), findsWidgets);
    expect(find.text('73.3%'), findsOneWidget);
  });

  testWidgets('renders per-item rows: name + planned/actual + mini bar + pct',
      (t) async {
    setDesktop(t);
    final repo = _MockRepo();
    registerFallbackValue(const LoadListRequested());
    _stubDetail(repo, budget);

    await t.pumpWidget(_harness(repo: repo, budget: budget));
    await t.pumpAndSettle();

    // 2 item 行(LinearProgressIndicator 每行 1 根 mini bar)。
    expect(find.byKey(const ValueKey('budgetDetailItemBar')), findsNWidgets(2));
    // account 名:i1 '餐饮'(accountName 填)+ i2 null → '分类账户' 占位。
    expect(find.text('餐饮'), findsOneWidget);
    expect(find.text('分类账户'), findsOneWidget);
    // UsagePct%:50.0% + 120.0%。
    expect(find.text('50.0%'), findsOneWidget);
    expect(find.text('120.0%'), findsOneWidget);
    // 超支 tag(仅 i2 一项)。
    expect(find.byKey(const ValueKey('budgetDetailOverMarker')), findsOneWidget);
    // 超支 tag 文案「超 ¥200.00」(原型 .over-tag = 超 + 金额)。
    expect(find.textContaining('超'), findsWidgets);
  });

  testWidgets('over-budget item mini bar is red (#c0392b); normal is accent(v2 翡翠绿)',
      (t) async {
    setDesktop(t);
    final repo = _MockRepo();
    registerFallbackValue(const LoadListRequested());
    _stubDetail(repo, budget);

    await t.pumpWidget(_harness(repo: repo, budget: budget));
    await t.pumpAndSettle();

    final bars = t
        .widgetList<LinearProgressIndicator>(
            find.byKey(const ValueKey('budgetDetailItemBar')))
        .toList();
    expect(bars.length, 2);
    // 排序按 actual 降序:i2(120000 超支)在 idx 0,i1(100000 正常)在 idx 1。
    final overColor =
        (bars[0].valueColor as AlwaysStoppedAnimation<Color>).value;
    // F4-P2:超支红 #C0392B 令牌化 → negative(裸 MaterialApp 回落 v2 亮板)。
    expect(overColor, AppColors.negative);
    final normalColor =
        (bars[1].valueColor as AlwaysStoppedAnimation<Color>).value;
    // R8 v2:主色 御财金→翡翠绿,断言改语义色不再钉 hex。
    expect(normalColor, AppColors.accent);
  });

  testWidgets('loading state shows CircularProgressIndicator', (t) async {
    setDesktop(t);
    final repo = _MockRepo();
    registerFallbackValue(const LoadListRequested());
    // getBudget 永不完成 → 保持 BudgetLoading。
    final completer = Completer<dartz.Either<Failure, BudgetView>>();
    when(() => repo.getBudget(any())).thenAnswer((_) => completer.future);
    await t.pumpWidget(_harness(repo: repo, budget: budget));
    await t.pump(); // 触发 build + dispatch(不 settle)
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets('error state shows message', (t) async {
    setDesktop(t);
    final repo = _MockRepo();
    registerFallbackValue(const LoadListRequested());
    when(() => repo.getBudget(any())).thenAnswer(
        (_) async => const dartz.Left<Failure, BudgetView>(
            ServerFailure('读取失败')));
    await t.pumpWidget(_harness(repo: repo, budget: budget));
    await t.pumpAndSettle();
    expect(find.textContaining('读取失败'), findsOneWidget);
  });

  testWidgets('edit action pushes /budgets/:id/edit', (t) async {
    setDesktop(t);
    final repo = _MockRepo();
    registerFallbackValue(const LoadListRequested());
    _stubDetail(repo, budget);

    String? pushed;
    final router = GoRouter(
      initialLocation: '/budgets/${budget.id}',
      routes: [
        GoRoute(
          path: '/budgets/:id',
          builder: (_, state) => BlocProvider<BudgetBloc>(
            create: (_) => BudgetBloc(repo),
            child: BudgetDetailPage(id: state.pathParameters['id']!),
          ),
        ),
        GoRoute(
          path: '/budgets/:id/edit',
          builder: (_, state) {
            pushed = state.pathParameters['id'];
            return const Scaffold(body: Center(child: Text('EDIT_STUB')));
          },
        ),
      ],
    );

    await t.pumpWidget(MaterialApp.router(routerConfig: router));
    await t.pumpAndSettle();

    await t.tap(find.byTooltip('编辑'));
    await t.pumpAndSettle();

    expect(pushed, budget.id);
    expect(find.text('EDIT_STUB'), findsOneWidget);
  });

  testWidgets('delete action: confirm dialog → dispatch DeleteBudgetRequested',
      (t) async {
    setDesktop(t);
    final repo = _MockRepo();
    registerFallbackValue(const LoadListRequested());
    _stubDetail(repo, budget);
    // deleteBudget stub(返回 Right(void));bloc 删除后发 LoadListRequested,
    // 需 stub listBudgets 防 MissingDummyError。
    when(() => repo.deleteBudget(any()))
        .thenAnswer((_) async => const dartz.Right(null));
    when(() => repo.listBudgets(activeOnly: any(named: 'activeOnly')))
        .thenAnswer((_) async => const dartz.Right([]));

    // 用 GoRouter harness(非 plain MaterialApp):_confirmDelete 确认后
    // context.pop() 需 GoRouter 祖先 + 非空 pop 栈。先停在列表页,点「进入详情」
    // 把 detail route push 入栈(模拟真实导航:list → detail),这样删除后 pop 能回 list。
    final router = GoRouter(
      initialLocation: '/budgets',
      routes: [
        GoRoute(
          path: '/budgets',
          builder: (_, __) => BlocProvider<BudgetBloc>(
            create: (_) => BudgetBloc(repo),
            child: Scaffold(
              body: Center(
                child: Builder(
                  builder: (ctx) => ElevatedButton(
                    key: const ValueKey('goDetail'),
                    onPressed: () =>
                        ctx.push('/budgets/${budget.id}'),
                    child: const Text('进入详情'),
                  ),
                ),
              ),
            ),
          ),
        ),
        GoRoute(
          path: '/budgets/:id',
          builder: (_, state) => BlocProvider<BudgetBloc>(
            create: (_) => BudgetBloc(repo),
            child: BudgetDetailPage(id: state.pathParameters['id']!),
          ),
        ),
      ],
    );

    await t.pumpWidget(MaterialApp.router(routerConfig: router));
    await t.pumpAndSettle();
    // push detail route 入栈(模拟 list → detail 导航)。
    await t.tap(find.byKey(const ValueKey('goDetail')));
    await t.pumpAndSettle();

    // 点删除 → confirm dialog。
    await t.tap(find.byTooltip('删除'));
    await t.pumpAndSettle();

    // dialog 出现:标题 + 取消/删除 actions。
    expect(find.text('删除预算'), findsOneWidget);
    expect(find.text('取消'), findsOneWidget);
    expect(find.text('删除'), findsOneWidget);

    // 确认删除:点 dialog 内「删除」TextButton → dispatch + pop 回列表。
    await t.tap(find.text('删除'));
    await t.pumpAndSettle();

    // 验证 dispatch:repo.deleteBudget 被调用 1 次。
    verify(() => repo.deleteBudget(budget.id)).called(1);
    // pop 回列表:列表 stub 文案可见。
    expect(find.text('进入详情'), findsOneWidget);
  });

  testWidgets('delete cancel does not dispatch', (t) async {
    setDesktop(t);
    final repo = _MockRepo();
    registerFallbackValue(const LoadListRequested());
    _stubDetail(repo, budget);

    await t.pumpWidget(_harness(repo: repo, budget: budget));
    await t.pumpAndSettle();

    await t.tap(find.byTooltip('删除'));
    await t.pumpAndSettle();

    // 取消 → 不调用 deleteBudget(取消不 pop,plain MaterialApp 即可)。
    await t.tap(find.text('取消'));
    await t.pumpAndSettle();

    verifyNever(() => repo.deleteBudget(any()));
  });

  // ───────── F59 T3:AppBar 退役 + 悬浮簇(C')+ 标题注入 ─────────

  group('F59 T3 迁移', () {
    testWidgets('AppBar 退役;dock=编辑(primary)+[删除](muted) 常驻右下 28', (t) async {
      setDesktop(t);
      final repo = _MockRepo();
      registerFallbackValue(const LoadListRequested());
      _stubDetail(repo, budget);

      await t.pumpWidget(_harness(repo: repo, budget: budget));
      await t.pumpAndSettle();

      // 第二层导航条整条退役(回退走全局顶栏面包屑 page 级)。
      expect(find.byType(AppBar), findsNothing, reason: 'F59:AppBar 退役');
      // 悬浮簇常驻右下(Positioned 定位是页面职责;不随滚动移动)。
      expect(find.byType(FloatingActionDock), findsOneWidget);
      final pos = t.widget<Positioned>(
          find.ancestor(
              of: find.byType(FloatingActionDock),
              matching: find.byType(Positioned)).first);
      expect(pos.right, 28);
      expect(pos.bottom, 28);
      // 三段映射:编辑进金圆;删除入淡显组(低频/危险,置顶离主钮最远)。
      final dock = t.widget<FloatingActionDock>(find.byType(FloatingActionDock));
      expect(dock.primary.tooltip, '编辑');
      expect(dock.primary.onTap, isNotNull, reason: 'loaded → 可触发');
      expect(dock.secondary, isEmpty);
      expect(dock.muted.map((a) => a.tooltip).toList(), ['删除']);
      expect(dock.muted.every((a) => a.onTap != null), isTrue);
    });

    testWidgets('loading 恒渲染 dock:全动作禁用(操作锚点恒定)', (t) async {
      setDesktop(t);
      final repo = _MockRepo();
      registerFallbackValue(const LoadListRequested());
      final completer = Completer<dartz.Either<Failure, BudgetView>>();
      when(() => repo.getBudget(any())).thenAnswer((_) => completer.future);

      await t.pumpWidget(_harness(repo: repo, budget: budget));
      await t.pump(); // 不 settle(保持 BudgetLoading)。

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byType(FloatingActionDock), findsOneWidget,
          reason: 'F59 FR-3:loading 态恒渲染悬浮簇');
      final dock = t.widget<FloatingActionDock>(find.byType(FloatingActionDock));
      expect(dock.primary.onTap, isNull, reason: 'loading:主操作禁用');
      expect(dock.muted.every((a) => a.onTap == null), isTrue,
          reason: 'loading:淡显组全禁用');

      completer.complete(dartz.Right(budget));
      await t.pumpAndSettle();
    });

    testWidgets('error 恒渲染 dock:全动作禁用', (t) async {
      setDesktop(t);
      final repo = _MockRepo();
      registerFallbackValue(const LoadListRequested());
      when(() => repo.getBudget(any())).thenAnswer(
          (_) async => const dartz.Left<Failure, BudgetView>(
              ServerFailure('读取失败')));

      await t.pumpWidget(_harness(repo: repo, budget: budget));
      await t.pumpAndSettle();

      expect(find.textContaining('读取失败'), findsOneWidget);
      expect(find.byType(FloatingActionDock), findsOneWidget,
          reason: 'F59 FR-3:error 态恒渲染悬浮簇');
      final dock = t.widget<FloatingActionDock>(find.byType(FloatingActionDock));
      expect(dock.primary.onTap, isNull, reason: 'error:主操作禁用');
      expect(dock.muted.every((a) => a.onTap == null), isTrue,
          reason: 'error:淡显组全禁用');
    });

    testWidgets('标题注入:加载完成 set(预算名);离开页面 clear', (t) async {
      setDesktop(t);
      final repo = _MockRepo();
      registerFallbackValue(const LoadListRequested());
      _stubDetail(repo, budget);
      final getIt = GetIt.instance;
      if (!getIt.isRegistered<ShellDetailTitle>()) {
        getIt.registerLazySingleton<ShellDetailTitle>(ShellDetailTitle.new);
      }

      await t.pumpWidget(_harness(repo: repo, budget: budget));
      await t.pumpAndSettle();

      expect(getIt<ShellDetailTitle>().value, '日常开销',
          reason: '加载完成 → 预算名注入顶栏面包屑当前级');

      // 离开页面(unmount → dispose)→ 清理,不残留到后续页面。
      await t.pumpWidget(const MaterialApp());
      await t.pump();
      expect(getIt<ShellDetailTitle>().value, isNull);
    });

    testWidgets('加载失败不注入标题(顶栏占位由 shell 兜底)', (t) async {
      setDesktop(t);
      final repo = _MockRepo();
      registerFallbackValue(const LoadListRequested());
      when(() => repo.getBudget(any())).thenAnswer(
          (_) async => const dartz.Left<Failure, BudgetView>(
              ServerFailure('读取失败')));
      final getIt = GetIt.instance;
      if (!getIt.isRegistered<ShellDetailTitle>()) {
        getIt.registerLazySingleton<ShellDetailTitle>(ShellDetailTitle.new);
      }

      await t.pumpWidget(_harness(repo: repo, budget: budget));
      await t.pumpAndSettle();

      expect(find.textContaining('读取失败'), findsOneWidget);
      expect(getIt<ShellDetailTitle>().value, isNull);
    });
  });

  // ───────────────────── F82: 全页面文字选中与复制 ─────────────────────

  testWidgets('F82 页身能拖选并复制(FR-1)', (t) async {
    setDesktop(t);
    final repo = _MockRepo();
    registerFallbackValue(const LoadListRequested());
    _stubDetail(repo, budget);

    await t.pumpWidget(_harness(repo: repo, budget: budget));
    await t.pumpAndSettle();
    await expectPageBodySelectable(t, '日常开销');
  });

  testWidgets('F82 全选之后向下滚动:后面的行也是选中的(FR-10)', (t) async {
    t.view.physicalSize = const Size(1200, 600);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);

    final repo = _MockRepo();
    registerFallbackValue(const LoadListRequested());
    final manyItems = List.generate(
      20,
      (i) => _item(
        id: 'i$i',
        accountId: 'a$i',
        accountName: '预算项${i + 1}',
        planned: 200000,
        actual: 200000 - i * 1000,
      ),
    );
    final big = _budget(
      id: 'b-many',
      name: '年度预算',
      month: '2026-07',
      totalAmount: 4000000,
      totalActual: 3810000,
      usagePct: 95.3,
      items: manyItems,
    );
    _stubDetail(repo, big);

    await t.pumpWidget(_harness(repo: repo, budget: big));
    await t.pumpAndSettle();

    installClipboardMock(t);
    resumeLifecycle(t);
    await selectAllFromController(t);

    final ScrollPosition pos = pageScrollPosition(t);
    pos.jumpTo(pos.maxScrollExtent);
    await t.pump();

    expect(find.text('预算项20'), findsOneWidget);
    expect(selectedTexts(pageControllerOf(t)), contains('预算项20'));

    await markClipboard();
    await pressCtrlC(t);
    final String lastLine = copiedLineStartingWith('预算项20');
    expect(lastLine, contains('\t计划 ¥2,000.00\t'));
    // 概览卡的「实际 / 总额」是三段文字:复制出来连同斜杠接成一格(FR-6)。
    expect(RegExp(r'¥38,100\.00/¥40,000\.00').hasMatch(lastCopied ?? ''), isTrue,
        reason: '实际与总额连同斜杠是一格:$lastCopied');
  });
}
