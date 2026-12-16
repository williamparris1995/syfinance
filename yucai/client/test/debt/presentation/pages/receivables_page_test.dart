// Task 9 — widget tests for ReceivablesPage(债权列表 OD 对齐 L1-L4)。
//
// _OverviewCard / _StatStrip / _ReceivableCard 私有,故测试通过公开 ReceivablesPage
// 驱动:用 mocktail DebtRepository 构造真实 DebtBloc + getIt 注册 mock
// ReceivablesSummaryRepository(返回固定 summary),注入 DebtsLoaded 状态。
// 验(L1-L4 OD 对齐):
//   - L1: avatar tile 渲染(债务人首字)
//   - L2: stat strip 4 卡(笔数 / 已收本息 / 待收利息 / 逾期应收)
//   - L3: 横向 row foot callout(下次收款 · 第 N 期 + 收款 CTA)
//   - L4: overview trend(较上月)+ 含待收利息 breakdown + 下次收款 callout
//   - L4: 筛选 4-seg(全部/进行中/已结清/逾期)
//   - 三端 viewport 仍:mobile 单列 Column / tablet 2 列 / desktop ≥3 列 GridView
import 'package:dartz/dartz.dart' as dartz;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';

import 'package:yucai_client/core/data_refresh.dart';
import 'package:yucai_client/core/error/failures.dart';
import 'package:yucai_client/core/theme/app_design.dart';
import 'package:yucai_client/core/widgets/data_card.dart';
import 'package:yucai_client/currency/presentation/bloc/currency_bloc.dart';
import 'package:yucai_client/currency/presentation/bloc/currency_state.dart';
import 'package:yucai_client/debt/domain/entities/debt_entity.dart';
import 'package:yucai_client/debt/domain/entities/receivables_summary.dart';
import 'package:yucai_client/debt/domain/repositories/debt_repository.dart';
import 'package:yucai_client/debt/domain/repositories/receivables_summary_repository.dart';
import 'package:yucai_client/debt/domain/value_objects.dart';
import 'package:yucai_client/debt/presentation/bloc/debt_bloc.dart';
import 'package:yucai_client/debt/presentation/bloc/debt_event.dart';
import 'package:yucai_client/debt/presentation/pages/receivables_page.dart';

import '../../../core/selection/selection_test_support.dart';

class _MockRepo extends Mock implements DebtRepository {}

class _MockSummaryRepo extends Mock implements ReceivablesSummaryRepository {}

/// Fake CurrencyBloc(与 debts_page_test 同模式)。
class _FakeCurrencyBloc extends Fake implements CurrencyBloc {
  _FakeCurrencyBloc(this._state);
  final CurrencyState _state;
  @override
  CurrencyState get state => _state;
  @override
  Stream<CurrencyState> get stream => Stream.value(_state);
}

Debt _debt({
  required String id,
  required String counterparty,
  required double interestRate,
  required AmortizationMethod amortization,
  required DateTime dueDate,
  required int totalPrincipalCents,
  required int remainingPrincipalCents,
  DateTime? nextPaymentDate,
  int nextPaymentAmountCents = 0,
  int nextPaymentPeriodNo = 0,
}) =>
    Debt(
      id: id,
      accountId: 'a-$id',
      counterparty: counterparty,
      interestRate: interestRate,
      amortization: amortization,
      startDate: DateTime(2026, 1, 1),
      dueDate: dueDate,
      totalPrincipalCents: totalPrincipalCents,
      remainingPrincipalCents: remainingPrincipalCents,
      version: 1,
      createdAt: DateTime(2026, 1, 1),
      updatedAt: DateTime(2026, 1, 1),
      // 债权页按 borrowedOut 切片(2026-09 混淆缺陷定案:全量状态 + 表现层
      // 切片),夹具显式声明方向。
      type: DebtType.borrowedOut,
      nextPaymentDate: nextPaymentDate,
      nextPaymentAmountCents: nextPaymentAmountCents,
      nextPaymentPeriodNo: nextPaymentPeriodNo,
    );

ReceivablesSummary _summary({
  int totalPrincipalCents = 15000000,
  int totalRemainingCents = 10574200,
  int totalCollectedCents = 4425800,
  int pendingInterestCents = 320000,
  int count = 2,
  int overdueCount = 0,
  int overdueAmountCents = 0,
  int principalTrendCents = 0,
  int remainingTrendCents = 0,
  DateTime? nextPaymentDate,
  int nextPaymentAmountCents = 0,
  String nextPaymentCounterparty = '',
  int nextPaymentPeriodNo = 0,
}) =>
    ReceivablesSummary(
      totalPrincipalCents: totalPrincipalCents,
      totalRemainingCents: totalRemainingCents,
      totalCollectedCents: totalCollectedCents,
      pendingInterestCents: pendingInterestCents,
      count: count,
      overdueCount: overdueCount,
      overdueAmountCents: overdueAmountCents,
      principalTrendCents: principalTrendCents,
      remainingTrendCents: remainingTrendCents,
      nextPaymentDate: nextPaymentDate,
      nextPaymentAmountCents: nextPaymentAmountCents,
      nextPaymentCounterparty: nextPaymentCounterparty,
      nextPaymentPeriodNo: nextPaymentPeriodNo,
    );

Widget _harness(List<Debt> debts, {ReceivablesSummary? summary}) {
  final repo = _MockRepo();
  final summaryRepo = _MockSummaryRepo();
  registerFallbackValue(const CreateDebtParams(
    accountId: '',
    counterparty: '',
    interestRate: 0,
    amortizationIndex: 0,
    startDateOption: null,
    dueDateOption: null,
    totalPrincipalCents: 0,
  ));
  // mock 对任意 typeFilter 返回 debts(页面会带 borrowedOut 过滤拉取)。
  when(() => repo.list(typeFilter: any(named: 'typeFilter')))
      .thenAnswer((_) async => dartz.Right(debts));
  // summary mock:default 返回固定 summary;null 传则模拟失败(Left)。
  if (summary != null) {
    when(() => summaryRepo.fetch())
        .thenAnswer((_) async => dartz.Right(summary));
  } else {
    when(() => summaryRepo.fetch())
        .thenAnswer((_) async => const dartz.Left(ServerFailure('summary load failed')));
  }
  // getIt 注册 mock summary repo(页面 initState 走 getIt<ReceivablesSummaryRepository>())。
  GetIt.instance.registerSingleton<ReceivablesSummaryRepository>(summaryRepo);
  GetIt.instance.registerLazySingleton<DataRefreshNotifier>(DataRefreshNotifier.new);
  return MaterialApp(
    home: MultiBlocProvider(
      providers: [
        BlocProvider<DebtBloc>(create: (_) => DebtBloc(repo)),
        BlocProvider<CurrencyBloc>.value(
          value: _FakeCurrencyBloc(const CurrencyState())),
      ],
      child: const ReceivablesPage(),
    ),
  );
}

void main() {
  // 每个 test 后重置 getIt,避免重复注册 summaryRepo。
  tearDown(() => GetIt.instance.reset());

  const desktop = Size(1400, 900);
  const tablet = Size(900, 1200);
  const mobile = Size(390, 844);

  // 相对 now 的未来日期(期次/逾期状态由“日期 vs now”判定)。
  final _r1Date = DateTime.now().add(const Duration(days: 16));
  String _ymd(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  final receivables = [
    _debt(
      id: 'r1',
      counterparty: '张三',
      interestRate: 0.00,
      amortization: AmortizationMethod.equalPrincipal,
      dueDate: _r1Date,
      totalPrincipalCents: 5000000, // 5 万
      remainingPrincipalCents: 3000000, // 剩 3 万 → 已收 40%
      nextPaymentDate: _r1Date,
      nextPaymentAmountCents: 250000,
      nextPaymentPeriodNo: 5,
    ),
    _debt(
      id: 'r2',
      counterparty: '李四',
      interestRate: 0.08,
      amortization: AmortizationMethod.equalPrincipalInterest,
      dueDate: DateTime(2027, 2, 15),
      totalPrincipalCents: 10000000,
      remainingPrincipalCents: 7574200,
    ),
  ];

  testWidgets('overview: 总借出本金 + 剩余应收 + 本金收回进度 progress bar', (t) async {
    t.view.physicalSize = desktop;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(_harness(receivables));
    await t.pumpAndSettle();
    // OD .ov 3-col grid:cell1 总借出本金 / cell2 剩余应收（本金）/ cell3 本金收回进度。
    expect(find.textContaining('总借出本金'), findsOneWidget);
    expect(find.textContaining('剩余应收'), findsWidgets);
    expect(find.textContaining('本金收回进度'), findsWidgets);
    expect(find.byType(LinearProgressIndicator), findsWidgets);
    // cell1 大字总借出本金 = sum(total) = 500 万 + 1000 万 = 150,000.00
    // (OD .ov-amt-num 把 cur 与数字拆 span,故只匹配数字部分)。
    expect(find.textContaining('150,000.00'), findsWidgets);
    expect(find.text('总负债'), findsNothing);
    expect(find.textContaining('剩余本金'), findsNothing);
  });

  testWidgets('overview: 收回进度 ratio = totalCollected/totalPrincipal', (t) async {
    t.view.physicalSize = desktop;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(_harness(receivables));
    await t.pumpAndSettle();
    // r1: 已收 2000000;r2: 已收 2425800;sum=4425800
    // total sum=15000000 → 4425800/15000000 = 0.29505... → 29.5%
    expect(find.textContaining('29.5%'), findsWidgets);
  });

  testWidgets('L1: avatar tile 渲染债务人首字', (t) async {
    t.view.physicalSize = desktop;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(_harness(receivables));
    await t.pumpAndSettle();
    // 张三 / 李四 的 avatar 首字渲染(各 1)。
    expect(find.text('张'), findsOneWidget);
    expect(find.text('李'), findsOneWidget);
  });

  testWidgets('L2: stat strip 4 卡(笔数 / 已收本息 / 待收利息 / 逾期应收)',
      (t) async {
    t.view.physicalSize = desktop;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    final s = _summary(
      totalCollectedCents: 4425800,
      pendingInterestCents: 320000,
      overdueCount: 1,
      overdueAmountCents: 7574200,
      count: 2,
    );
    await t.pumpWidget(_harness(receivables, summary: s));
    await t.pumpAndSettle();
    // 4 个 label 渲染。
    expect(find.text('债权笔数'), findsOneWidget);
    expect(find.text('已收本息'), findsOneWidget);
    expect(find.text('待收利息'), findsOneWidget);
    expect(find.text('逾期应收'), findsOneWidget);
    // 值:count=2 / 已收 ¥44,258.00(overview 累计已收也显此值,故 ≥2)/
    // 待收利息 ¥3,200.00 / 逾期 1 笔。
    expect(find.text('2'), findsWidgets);
    expect(find.textContaining('¥44,258.00'), findsWidgets);
    expect(find.textContaining('¥3,200.00'), findsWidgets);
    expect(find.text('1 笔'), findsOneWidget);
  });

  testWidgets('L2: summary null → stat strip 显 —(loading,不阻塞列表)', (t) async {
    t.view.physicalSize = desktop;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(_harness(receivables, summary: null));
    await t.pumpAndSettle();
    // 4 卡 label 渲染 + 值显 —(loading 占位)。
    expect(find.text('已收本息'), findsOneWidget);
    expect(find.text('—'), findsNWidgets(4));
    // 列表仍渲染(张三 / 李四)。
    expect(find.text('张三'), findsOneWidget);
    expect(find.text('李四'), findsOneWidget);
  });

  testWidgets('L3: 横向 row foot callout(下次收款 · 第 N 期 + 收款 CTA)',
      (t) async {
    t.view.physicalSize = desktop;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(_harness(receivables));
    await t.pumpAndSettle();
    // r1 有 nextPayment(第 5 期 · _r1Date · ¥2,500.00)→ foot callout 渲染。
    expect(find.textContaining('下次收款'), findsWidgets);
    expect(find.textContaining('第 5 期'), findsOneWidget);
    expect(find.textContaining('¥2,500.00'), findsOneWidget);
    // 收款 CTA(列表 row foot 内,L3 重引入)。
    expect(find.text('收款'), findsWidgets);
  });

  testWidgets('L4: overview trend(较上月)+ 含待收利息 breakdown', (t) async {
    t.view.physicalSize = desktop;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    final s = _summary(
      principalTrendCents: 500000, // +¥5,000.00 较上月
      pendingInterestCents: 320000,
    );
    await t.pumpWidget(_harness(receivables, summary: s));
    await t.pumpAndSettle();
    // trend:较上月 +¥5,000.00(正绿)。
    expect(find.textContaining('较上月'), findsOneWidget);
    expect(find.textContaining('¥5,000.00'), findsOneWidget);
    // breakdown:含待收利息 ¥3,200.00
    expect(find.textContaining('含待收利息'), findsOneWidget);
  });

  testWidgets('L4: overview 下次收款 callout(对方 + 期数 + 查看收款计划 CTA)',
      (t) async {
    t.view.physicalSize = desktop;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    final s = _summary(
      nextPaymentDate: DateTime(2026, 8, 15),
      nextPaymentAmountCents: 250000,
      nextPaymentCounterparty: '张三',
      nextPaymentPeriodNo: 5,
    );
    await t.pumpWidget(_harness(receivables, summary: s));
    await t.pumpAndSettle();
    // overview foot callout:第 5 期 + 张三 + ¥2,500.00 + CTA。
    expect(find.textContaining('第 5 期'), findsWidgets);
    expect(find.text('查看收款计划'), findsOneWidget);
  });

  testWidgets('L4: 筛选 4-seg(全部/进行中/已结清/逾期)+ 逾期 tab 过滤',
      (t) async {
    t.view.physicalSize = desktop;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    final mixed = [
      ...receivables, // r1 张三 / r2 李四(到期均为未来,见 _r1Date 注释)
      _debt(
        id: 's1',
        counterparty: '赵六',
        interestRate: 0.00,
        amortization: AmortizationMethod.lumpSum,
        dueDate: DateTime(2025, 1, 1), // 过去 → 逾期
        totalPrincipalCents: 5000000,
        remainingPrincipalCents: 0, // 已结清(已结清优先,不算逾期)
      ),
      _debt(
        id: 'o1',
        counterparty: '王五',
        interestRate: 0.05,
        amortization: AmortizationMethod.lumpSum,
        dueDate: DateTime(2025, 6, 1), // 过去 + 未结清 → 逾期
        totalPrincipalCents: 8000000,
        remainingPrincipalCents: 4000000,
      ),
    ];
    await t.pumpWidget(_harness(mixed));
    await t.pumpAndSettle();
    // OD `.seg` label 与 `.cnt` pill 拆 2 个 Text(label + count)。
    // label 在 segment 内(descendant of listFilter-$label key);王五卡也含
    // 「逾期」badge,故用 descendant 限定到 segment 范围避免重复匹配。
    for (final l in const ['全部', '进行中', '已结清', '逾期']) {
      expect(
          find.descendant(
              of: find.byKey(ValueKey('listFilter-$l')),
              matching: find.text(l)),
          findsOneWidget);
    }
    // 默认进行中 → 王五(逾期但未结清)仍显示(进行中 = !settled)。
    expect(find.text('王五'), findsOneWidget);
    // 切「逾期」→ 列表只王五,张三/李四/赵六 排除。断言 scoped 到列表
    // 容器:overview 的「下次收款」callout 由 summary 驱动、按设计不随
    // 筛选变化(此前的全局 findsNothing 正是 drift 主因)。
    await t.tap(find.byKey(const ValueKey('listFilter-逾期')));
    await t.pumpAndSettle();
    final list = find.byKey(const ValueKey('debtListItems'));
    expect(find.descendant(of: list, matching: find.text('王五')), findsOneWidget);
    expect(find.descendant(of: list, matching: find.text('张三')), findsNothing);
    expect(find.descendant(of: list, matching: find.text('李四')), findsNothing);
    expect(find.descendant(of: list, matching: find.text('赵六')), findsNothing);
  });

  testWidgets('receivable card: 债务人 + 剩余应收 + 利率 + 到期', (t) async {
    t.view.physicalSize = desktop;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(_harness(receivables));
    await t.pumpAndSettle();
    expect(find.text('张三'), findsOneWidget);
    expect(find.text('李四'), findsOneWidget);
    expect(find.textContaining('¥30,000.00'), findsOneWidget);
    expect(find.textContaining('剩余应收'), findsWidgets);
    expect(find.textContaining('0.00%'), findsOneWidget);
    expect(find.textContaining('8.00%'), findsOneWidget);
    expect(find.textContaining(_ymd(_r1Date)), findsWidgets);
    expect(find.textContaining('2027-02-15'), findsOneWidget);
  });

  testWidgets('receivable card: 收回进度 progress bar 用金色 accent', (t) async {
    t.view.physicalSize = desktop;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(_harness([receivables.first]));
    await t.pumpAndSettle();
    // r1 卡片进度 = 0.4
    final bars = t.widgetList<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator));
    final cardBar = bars.firstWhere(
      (b) => (b.value ?? 0) > 0.39 && (b.value ?? 0) < 0.41,
    );
    expect((cardBar.valueColor as AlwaysStoppedAnimation<Color?>?)?.value,
        AppColors.accent);
  });

  testWidgets('已结清: 默认「全部」直接显示「已结清 ✓」badge', (t) async {
    t.view.physicalSize = desktop;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    final settled = _debt(
      id: 's1',
      counterparty: '赵六',
      interestRate: 0.00,
      amortization: AmortizationMethod.lumpSum,
      dueDate: DateTime(2025, 1, 1), // 过去(本会逾期)
      totalPrincipalCents: 5000000,
      remainingPrincipalCents: 0, // 已结清
    );
    // 2026-09-17 用户裁决:默认「全部」,已结清不再默认隐藏(否则总览总额
    // 与账户页负债口径对不上)。
    await t.pumpWidget(_harness([settled]));
    await t.pumpAndSettle();
    expect(find.text('赵六'), findsOneWidget);
    expect(find.text('已结清 ✓'), findsOneWidget);
    // 「逾期」badge 不应出现在赵六卡内(segment label「逾期」在 seg bar,
    // 不在卡内 → 用 descendant of DataCard 限定)。
    expect(
        find.descendant(
            of: find.byType(DataCard), matching: find.text('逾期')),
        findsNothing);
  });

  testWidgets('筛选 segmented: 计数 + 切换(默认「全部」,切「已结清」聚焦)', (t) async {
    t.view.physicalSize = desktop;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    final mixed = [
      ...receivables,
      _debt(
        id: 's1',
        counterparty: '赵六',
        interestRate: 0.00,
        amortization: AmortizationMethod.lumpSum,
        dueDate: DateTime(2025, 1, 1),
        totalPrincipalCents: 5000000,
        remainingPrincipalCents: 0,
      ),
    ];
    await t.pumpWidget(_harness(mixed));
    await t.pumpAndSettle();
    // OD `.seg` label + `.cnt` 拆 2 Text → label 在 segment 内(避免与卡 badge 重名)。
    for (final l in const ['全部', '进行中', '已结清', '逾期']) {
      expect(
          find.descendant(
              of: find.byKey(ValueKey('listFilter-$l')),
              matching: find.text(l)),
          findsOneWidget);
    }
    // 默认「全部」:进行中与已结清都在列。
    expect(find.text('赵六'), findsOneWidget);
    expect(find.text('张三'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('listFilter-已结清')));
    await t.pumpAndSettle();
    expect(find.text('赵六'), findsOneWidget);
    expect(find.text('张三'), findsNothing);
  });

  testWidgets('mobile: single-column Column (no GridView)', (t) async {
    t.view.physicalSize = mobile;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(_harness(receivables));
    await t.pumpAndSettle();
    expect(find.byType(GridView), findsNothing);
    expect(find.text('张三'), findsOneWidget);
    expect(find.text('李四'), findsOneWidget);
    // mobile 卡也含 avatar(L1)。
    expect(find.text('张'), findsOneWidget);
    expect(find.text('李'), findsOneWidget);
  });

  testWidgets('tablet: single-column (no GridView, OD .rcv 垂直堆叠)', (t) async {
    t.view.physicalSize = tablet;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(_harness(receivables));
    await t.pumpAndSettle();
    expect(find.byType(GridView), findsNothing);
    expect(find.text('张三'), findsOneWidget);
    expect(find.text('李四'), findsOneWidget);
  });

  testWidgets('desktop: single-column (no GridView, OD .rcv 垂直堆叠)', (t) async {
    t.view.physicalSize = desktop;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(_harness([
      ...receivables,
      _debt(
        id: 'r3',
        counterparty: '王五',
        interestRate: 0.00,
        amortization: AmortizationMethod.equalPrincipal,
        dueDate: DateTime(2026, 8, 15),
        totalPrincipalCents: 2000000,
        remainingPrincipalCents: 1000000,
      ),
    ]));
    await t.pumpAndSettle();
    // OD list 单列垂直堆叠(横向 row 卡),非网格。
    expect(find.byType(GridView), findsNothing);
    expect(find.text('张三'), findsOneWidget);
    expect(find.text('李四'), findsOneWidget);
    expect(find.text('王五'), findsOneWidget);
  });


  testWidgets('empty state when no receivables', (t) async {
    t.view.physicalSize = desktop;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(_harness(const []));
    await t.pumpAndSettle();
    expect(find.textContaining('还没有债权'), findsOneWidget);
  });

  // 全量拉取(2026-09 混淆缺陷定案):页面派发不带过滤,方向排除由
  // _debtsOf 表现层切片承担。
  testWidgets('unfiltered LoadDebtsRequested dispatched on init',
      (t) async {
    final repo = _MockRepo();
    final summaryRepo = _MockSummaryRepo();
    registerFallbackValue(const CreateDebtParams(
      accountId: '',
      counterparty: '',
      interestRate: 0,
      amortizationIndex: 0,
      startDateOption: null,
      dueDateOption: null,
      totalPrincipalCents: 0,
    ));
    final calls = <DebtType?>[];
    when(() => repo.list(typeFilter: any(named: 'typeFilter')))
        .thenAnswer((inv) async {
      calls.add(inv.namedArguments[#typeFilter] as DebtType?);
      return const dartz.Right([]);
    });
    when(() => summaryRepo.fetch())
        .thenAnswer((_) async => dartz.Right(_summary()));
    GetIt.instance.registerSingleton<ReceivablesSummaryRepository>(summaryRepo);
    GetIt.instance.registerLazySingleton<DataRefreshNotifier>(DataRefreshNotifier.new);
    await t.pumpWidget(MaterialApp(
      home: MultiBlocProvider(
        providers: [
          BlocProvider<DebtBloc>(create: (_) => DebtBloc(repo)),
          BlocProvider<CurrencyBloc>.value(
              value: _FakeCurrencyBloc(const CurrencyState())),
        ],
        child: const ReceivablesPage(),
      ),
    ));
    await t.pumpAndSettle();
    expect(calls, isNotEmpty);
    expect(calls.last, isNull); // 全量(typeFilter null)
  });

  // ───────────────── F9-T3:搜索 + 排序(共享 DebtSearchSortBar) ─────────────────

  testWidgets('F9-T3 搜索提交 → 债权列表收窄(共享 DebtSearchSortBar)', (t) async {
    t.view.physicalSize = desktop;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(_harness(receivables));
    await t.pumpAndSettle();
    // 共享控件渲染:搜索框 + 排序按钮(与 debts_page 同一 DebtSearchSortBar)。
    expect(find.byType(TextField), findsOneWidget);
    expect(find.byTooltip('排序'), findsOneWidget);
    expect(find.text('到期日升序'), findsOneWidget); // 默认态(NFR-2)
    expect(find.text('张三'), findsOneWidget);
    expect(find.text('李四'), findsOneWidget);

    // 提交「张」→ 仅张三卡。
    await t.enterText(find.byType(TextField), '张');
    await t.testTextInput.receiveAction(TextInputAction.search);
    await t.pumpAndSettle();
    expect(find.text('张三'), findsOneWidget);
    expect(find.text('李四'), findsNothing);

    // 清除 → 恢复。
    await t.tap(find.byTooltip('清除搜索'));
    await t.pumpAndSettle();
    expect(find.text('张三'), findsOneWidget);
    expect(find.text('李四'), findsOneWidget);
  });

  // ───────────────────── F82: 全页面文字选中与复制 ─────────────────────

  testWidgets('F82 页身能拖选并复制(FR-1)', (t) async {
    t.view.physicalSize = desktop;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(_harness(receivables));
    await t.pumpAndSettle();
    await expectPageBodySelectable(t, '张三');
  });

  testWidgets('F82 全选复制:每张债权卡占一行,卡片自己的内容在同一行(FR-5)', (t) async {
    t.view.physicalSize = desktop;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(_harness(receivables));
    await t.pumpAndSettle();
    installClipboardMock(t);
    resumeLifecycle(t);
    await selectAllAndCopy(t);

    // 到期日与下次收款日跟着夹具算:夹具是「今天 + 16 天」,写死日期第二天就红。
    expect(
        copiedLineStartingWith('张三'),
        '张三 私人借款 借出 ¥50,000.00 · 2026-01-01 · 等额本金\t剩余应收 ¥30,000.00\t收回进度 40.0%\t年利率 0.00%\t到期日 ${_ymd(_r1Date)}\t已收 ¥20,000.00\t下次收款 · 第 5 期 · ${_ymd(_r1Date)} · ¥2,500.00\t详情\t收款');
    expect(copiedLineStartingWith('李四'), startsWith('李四 私人借款 借出 '));
    expect(lastCopied!.split('\n').where((String l) => l.startsWith('李四')),
        hasLength(1), reason: '两张卡各占一行');
    // 总览卡的大金额:货币符与数字是两段文字,复制出来各是一格(FR-6)。
    expect(copiedLineStartingWith('¥150,000.00'), '¥150,000.00\t¥105,742.00',
        reason: '总借出本金、剩余应收各是一格,货币符不单独占一格');
  });
}
