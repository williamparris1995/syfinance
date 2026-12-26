// Task 6 — TDD widget tests for DebtsPage (列表 + 三端响应式 + progress bar)。
//
// _OverviewCard + _DebtCard 私有，故测试通过公开 DebtsPage 驱动：用 mocktail
// 的 DebtRepository 构造真实 DebtBloc，注入 DebtsLoaded 状态。验证：
//   - 总债务概览：总负债 / 总剩余本金 / 整体还清进度 progress bar
//   - 债务卡：counterparty / 类型 badge / 剩余本金 / progress bar / 利率 / 到期
//   - 三端 viewport：mobile 单列 Column / tablet 2 列 / desktop ≥3 列 GridView
import 'package:dartz/dartz.dart' as dartz;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';

import 'package:yucai_client/account/domain/entities/account_entity.dart';
import 'package:yucai_client/account/domain/repositories/account_repository.dart';
import 'package:yucai_client/account/domain/value_objects.dart';
import 'package:yucai_client/core/data_refresh.dart';
import 'package:yucai_client/core/di/injection.dart';
import 'package:yucai_client/core/selection/page_text_selection.dart';
import 'package:yucai_client/core/theme/app_design.dart';
import 'package:yucai_client/currency/presentation/bloc/currency_bloc.dart';
import 'package:yucai_client/currency/presentation/bloc/currency_state.dart';
import 'package:yucai_client/debt/domain/entities/debt_entity.dart';
import 'package:yucai_client/debt/domain/repositories/debt_repository.dart';
import 'package:yucai_client/debt/domain/value_objects.dart';
import 'package:yucai_client/debt/presentation/bloc/debt_bloc.dart';
import 'package:yucai_client/debt/presentation/bloc/debt_event.dart';
import 'package:yucai_client/debt/presentation/pages/debts_page.dart';

import '../../../core/selection/selection_test_support.dart';

class _MockRepo extends Mock implements DebtRepository {}
class _MockAccountRepo extends Mock implements AccountRepository {}

/// Fake CurrencyBloc (与 accounts_page_test 同模式)。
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
    );

Widget _harness(List<Debt> debts) {
  final repo = _MockRepo();
  registerFallbackValue(const CreateDebtParams(
    accountId: '',
    counterparty: '',
    interestRate: 0,
    amortizationIndex: 0,
    startDateOption: null,
    dueDateOption: null,
    totalPrincipalCents: 0,
  ));
  when(() => repo.list(typeFilter: any(named: 'typeFilter')))
      .thenAnswer((_) async => dartz.Right(debts));
  return MaterialApp(
    home: MultiBlocProvider(
      providers: [
        BlocProvider<DebtBloc>(create: (_) => DebtBloc(repo)),
        BlocProvider<CurrencyBloc>.value(
            value: _FakeCurrencyBloc(const CurrencyState())),
      ],
      child: const DebtsPage(),
    ),
  );
}

void main() {
  GetIt.instance.registerLazySingleton<DataRefreshNotifier>(DataRefreshNotifier.new);

  // desktop 宽视口，确保完整布局（概览三栏 + 卡片 dc-mid）。
  const desktop = Size(1400, 900);
  const tablet = Size(900, 1200);
  const mobile = Size(390, 844);

  final debts = [
    _debt(
      id: 'd1',
      counterparty: '招商银行',
      interestRate: 0.041,
      amortization: AmortizationMethod.equalPrincipalInterest,
      dueDate: DateTime(2051, 6, 1),
      totalPrincipalCents: 280000000, // 280 万
      remainingPrincipalCents: 210000000, // 剩 210 万 → 已还 25%
    ),
    _debt(
      id: 'd2',
      counterparty: '建设银行',
      interestRate: 0.052,
      amortization: AmortizationMethod.equalPrincipal,
      dueDate: DateTime(2027, 3, 1),
      totalPrincipalCents: 15000000,
      remainingPrincipalCents: 8000000,
    ),
  ];

  // 回归(2026-09 混淆缺陷):共享 DebtBloc 的状态可能含 borrowedOut(债权),
  // 债务页必须只渲染 borrowedIn 切片 —— 否则两页互串数据。
  testWidgets('direction slicing: borrowedOut rows never render on DebtsPage',
      (t) async {
    t.view.physicalSize = desktop;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    final mixed = [
      ...debts,
      Debt(
        id: 'r1',
        accountId: 'a-r1',
        counterparty: '张三(借出)',
        interestRate: 0,
        amortization: AmortizationMethod.lumpSum,
        startDate: DateTime(2026, 1, 1),
        dueDate: DateTime(2027, 1, 1),
        totalPrincipalCents: 5000000,
        remainingPrincipalCents: 5000000,
        version: 1,
        createdAt: DateTime(2026, 1, 1),
        updatedAt: DateTime(2026, 1, 1),
        type: DebtType.borrowedOut,
      ),
    ];
    await t.pumpWidget(_harness(mixed));
    await t.pumpAndSettle();
    expect(find.text('张三(借出)'), findsNothing);
    expect(find.text('招商银行'), findsOneWidget);
    expect(find.text('建设银行'), findsOneWidget);
    // 概览总额也只按 borrowedIn 切片计(不含借出 5 万):
    expect(find.textContaining('¥2,180,000.00'), findsWidgets);
  });

  testWidgets('overview: 总借款本金 + 剩余待还 + progress bar', (t) async {
    t.view.physicalSize = desktop;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(_harness(debts));
    await t.pumpAndSettle();
    // 镜像 receivables 后,概览标签:总借款本金 / 剩余待还（本金）/ 本金还清进度。
    expect(find.textContaining('总借款本金'), findsWidgets);
    expect(find.textContaining('剩余待还'), findsWidgets);
    // 概览的 LinearProgressIndicator（本金还清进度）存在。
    expect(find.byType(LinearProgressIndicator), findsWidgets);
    // 剩余待还 = sum(remaining) = 2.1 亿 + 800 万 = ¥2,180,000.00
    expect(find.textContaining('¥2,180,000.00'), findsWidgets);
  });

  testWidgets('overview: progress ratio = sum(progress*total)/sum(total)',
      (t) async {
    t.view.physicalSize = desktop;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(_harness(debts));
    await t.pumpAndSettle();
    // d1: 0.25 * 280000000 = 70000000；d2: (15-8)/15 * 15000000 = 7000000
    // sum = 77000000；total sum = 295000000 → 77000000/295000000 = 0.261016...
    // → 26.1%
    expect(find.textContaining('26.1%'), findsWidgets);
  });

  testWidgets('debt card: counterparty + 剩余本金 + 利率 + 到期', (t) async {
    t.view.physicalSize = desktop;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(_harness(debts));
    await t.pumpAndSettle();
    expect(find.text('招商银行'), findsOneWidget);
    expect(find.text('建设银行'), findsOneWidget);
    // 剩余本金标签 + 值（d1 = ¥2,100,000.00）
    expect(find.textContaining('¥2,100,000.00'), findsOneWidget);
    expect(find.textContaining('剩余本金'), findsWidgets);
    // 利率
    expect(find.textContaining('4.10%'), findsOneWidget);
    // 5.20%:d2 卡 meta + 雪崩法 banner(取最高利率 = 建设银行 5.20%)→ findsWidgets。
    expect(find.textContaining('5.20%'), findsWidgets);
    // 到期（yyyy-MM-dd）—— 卡片 meta 行
    expect(find.textContaining('2051-06-01'), findsOneWidget);
    // 2027-03-01 出现两次：overview「下次还款」+ d2 卡「到期」
    expect(find.textContaining('2027-03-01'), findsNWidgets(2));
    // 下次还款 = min(dueDate) = 2027-03-01（d2 最早到期）—— overview 行
    expect(find.textContaining('下次还款'), findsWidgets);
  });

  testWidgets('debt card: progress bar uses gold accent + progressRatio',
      (t) async {
    t.view.physicalSize = desktop;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(_harness([debts.first]));
    await t.pumpAndSettle();
    // 找到债务卡的进度条（概览也有一个，但 d1 卡片进度 = 0.25）。
    final bars = t.widgetList<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator));
    final cardBar = bars.firstWhere(
      (b) => (b.value ?? 0) > 0.24 && (b.value ?? 0) < 0.26,
    );
    // 金色已还
    expect((cardBar.valueColor as AlwaysStoppedAnimation<Color?>?)?.value,
        AppColors.accent);
  });

  testWidgets('mobile: single-column Column (no GridView)', (t) async {
    t.view.physicalSize = mobile;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(_harness(debts));
    await t.pumpAndSettle();
    expect(find.byType(GridView), findsNothing);
    expect(find.text('招商银行'), findsOneWidget);
    expect(find.text('建设银行'), findsOneWidget);
  });

  testWidgets('tablet: single-column Column (mirror receivables, no GridView)',
      (t) async {
    t.view.physicalSize = tablet;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(_harness(debts));
    await t.pumpAndSettle();
    // 镜像 receivables:始终单列 Column(无 GridView)。
    expect(find.byType(GridView), findsNothing);
    expect(find.text('招商银行'), findsOneWidget);
    expect(find.text('建设银行'), findsOneWidget);
  });

  testWidgets('desktop: single-column (mirror receivables, no GridView)',
      (t) async {
    t.view.physicalSize = desktop;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(_harness([
      ...debts,
      _debt(
        id: 'd3',
        counterparty: '招行信用卡',
        interestRate: 18.0,
        amortization: AmortizationMethod.lumpSum,
        dueDate: DateTime(2027, 5, 1),
        totalPrincipalCents: 2000000,
        remainingPrincipalCents: 1500000,
      ),
    ]));
    await t.pumpAndSettle();
    // 镜像 receivables:始终单列 Column(无 GridView),3 张卡均渲染。
    expect(find.byType(GridView), findsNothing);
    expect(find.text('招商银行'), findsOneWidget);
    expect(find.text('建设银行'), findsOneWidget);
    expect(find.text('招行信用卡'), findsOneWidget);
  });


  testWidgets('empty state when no debts', (t) async {
    t.view.physicalSize = desktop;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(_harness(const []));
    await t.pumpAndSettle();
    // 概览不渲染（0 笔）→ 空态文案。
    expect(find.textContaining('还没有债务'), findsOneWidget);
  });

  // 回归(2026-09 混淆缺陷定案):debts_page 派发**不带过滤**的
  // LoadDebtsRequested(共享 bloc 全量状态),borrowedOut(债权/应收)的
  // 排除由本页 _debtsOf 表现层切片承担 —— 见下方切片回归与 bloc 写后
  // 全量刷新回归(debt_bloc_test)。
  testWidgets(
      'regression: dispatches unfiltered LoadDebtsRequested (slicing is view-side)',
      (t) async {
    final repo = _MockRepo();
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
    await t.pumpWidget(MaterialApp(
      home: MultiBlocProvider(
        providers: [
          BlocProvider<DebtBloc>(create: (_) => DebtBloc(repo)),
          BlocProvider<CurrencyBloc>.value(
              value: _FakeCurrencyBloc(const CurrencyState())),
        ],
        child: const DebtsPage(),
      ),
    ));
    await t.pumpAndSettle();
    expect(calls, isNotEmpty);
    // 全量拉取(typeFilter null);防泄漏由 _debtsOf 切片保证。
    expect(calls.last, isNull);
  });

  // 回归(负向断言):repo 全量返回 borrowedOut(债权)行时,debts_page 的
  // _debtsOf 切片也不将其当作债务渲染(债权方向绝不出现在债务页)。
  testWidgets(
      'regression: borrowedOut receivable does NOT appear in debts page',
      (t) async {
    final repo = _MockRepo();
    registerFallbackValue(const CreateDebtParams(
      accountId: '',
      counterparty: '',
      interestRate: 0,
      amortizationIndex: 0,
      startDateOption: null,
      dueDateOption: null,
      totalPrincipalCents: 0,
    ));
    when(() => repo.list(typeFilter: any(named: 'typeFilter')))
        .thenAnswer((_) async => dartz.Right([
              Debt(
                id: 'recv-leak',
                accountId: 'a-recv-leak',
                counterparty: '张三-不应泄漏',
                interestRate: 0.0,
                amortization: AmortizationMethod.equalPrincipal,
                startDate: DateTime(2026, 1, 15),
                dueDate: DateTime(2026, 8, 15),
                totalPrincipalCents: 5000000,
                remainingPrincipalCents: 3000000,
                version: 1,
                createdAt: DateTime(2026, 1, 1),
                updatedAt: DateTime(2026, 1, 1),
                type: DebtType.borrowedOut,
              ),
            ]));
    t.view.physicalSize = desktop;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(MaterialApp(
      home: MultiBlocProvider(
        providers: [
          BlocProvider<DebtBloc>(create: (_) => DebtBloc(repo)),
          BlocProvider<CurrencyBloc>.value(
              value: _FakeCurrencyBloc(const CurrencyState())),
        ],
        child: const DebtsPage(),
      ),
    ));
    await t.pumpAndSettle();
    // 债权方向数据绝不在债务页渲染。
    expect(find.text('张三-不应泄漏'), findsNothing);
    // 空态(borrowedIn 无数据)。
    expect(find.textContaining('还没有债务'), findsOneWidget);
  });

  // Task 9 — 列表 badge 用持久化 subtype const label(替代 _inferBadge 推断)。
  group('badge subtype label (Task 9)', () {
    Debt debtWith({
      required String id,
      required String subtype,
      String counterparty = '某机构',
    }) =>
        Debt(
          id: id,
          accountId: 'a-$id',
          counterparty: counterparty,
          interestRate: 5.0,
          amortization: AmortizationMethod.equalPrincipal,
          startDate: DateTime(2026, 1, 1),
          dueDate: DateTime(2027, 6, 1),
          totalPrincipalCents: 1000000,
          remainingPrincipalCents: 800000,
          version: 1,
          createdAt: DateTime(2026, 1, 1),
          updatedAt: DateTime(2026, 1, 1),
          type: DebtType.borrowedIn,
          subtype: subtype,
        );

    testWidgets('subtype=creditCard shows const label "信用卡"', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      // counterparty 不含「信用卡/crAgent」关键字 —— 老 _inferBadge 会猜「借款」,
      // 但持久化 subtype 应胜出,显示 const label「信用卡」。
      final cc = debtWith(
          id: 'cc', subtype: DebtSubtypes.creditCard, counterparty: '某机构');
      await t.pumpWidget(_harness([cc]));
      await t.pumpAndSettle();
      expect(find.text('信用卡'), findsWidgets);
      // 不出现 fallback 推断的「借款」badge。
      expect(find.text('借款'), findsNothing);
    });

    testWidgets('subtype=mortgage shows const label "房贷"', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final mg = debtWith(
          id: 'mg', subtype: DebtSubtypes.mortgage, counterparty: '某机构');
      await t.pumpWidget(_harness([mg]));
      await t.pumpAndSettle();
      expect(find.text('房贷'), findsWidgets);
    });

    testWidgets('subtype empty(legacy) falls back to _inferBadge', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      // subtype 空 + counterparty 含「房」→ fallback 推断「房贷」。
      final legacy = debtWith(
          id: 'lg', subtype: '', counterparty: '某房贷机构');
      await t.pumpWidget(_harness([legacy]));
      await t.pumpAndSettle();
      expect(find.text('房贷'), findsWidgets);
    });
  });

  // ───────────────── F9-T3:搜索 + 排序(共享 DebtSearchSortBar) ─────────────────

  group('F9-T3 search + sort (DebtSearchSortBar, FR-4 无分页)', () {
    /// 两卡垂直序:对手方文本的 dy 比较(小 = 靠上)。
    bool isAbove(WidgetTester t, String above, String below) =>
        t.getTopLeft(find.text(above)).dy < t.getTopLeft(find.text(below)).dy;

    testWidgets('默认态:排序控件显示「到期日升序」且列表序与现状一致(NFR-2)',
        (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      await t.pumpWidget(_harness(debts));
      await t.pumpAndSettle();
      // 默认序 = debtCompareList:未结清按到期升序 → 建设银行(2027)在上,
      // 招商银行(2051)在下(与 F9 前现状逐位一致)。
      expect(isAbove(t, '建设银行', '招商银行'), isTrue);
      // 排序控件受控显示当前态。
      expect(find.text('到期日升序'), findsOneWidget);
    });

    testWidgets('搜索提交 → 列表收窄到对手方命中;清除 → 恢复', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      await t.pumpWidget(_harness(debts));
      await t.pumpAndSettle();
      expect(find.text('招商银行'), findsOneWidget);
      expect(find.text('建设银行'), findsOneWidget);

      // 提交制:输入「招商」回车 → 仅命中卡。
      await t.enterText(find.byType(TextField), '招商');
      await t.testTextInput.receiveAction(TextInputAction.search);
      await t.pumpAndSettle();
      expect(find.text('招商银行'), findsOneWidget);
      expect(find.text('建设银行'), findsNothing);

      // 清除钮 → 提交空串 → 恢复全部。
      await t.tap(find.byTooltip('清除搜索'));
      await t.pumpAndSettle();
      expect(find.text('招商银行'), findsOneWidget);
      expect(find.text('建设银行'), findsOneWidget);
    });

    testWidgets('搜索未命中 → 空态提示;总览/统计不受影响', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      await t.pumpWidget(_harness(debts));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), '不存在的对手方');
      await t.testTextInput.receiveAction(TextInputAction.search);
      await t.pumpAndSettle();
      expect(find.text('该筛选下无债务'), findsOneWidget);
      // 总览仍按全量渲染(搜索只作用于列表,不改合计口径)。
      expect(find.textContaining('总借款本金'), findsWidgets);
    });

    testWidgets('排序切换:金额降序 → 大额本金在前', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      await t.pumpWidget(_harness(debts));
      await t.pumpAndSettle();
      // 默认:建设银行(2027 到期)在前。
      expect(isAbove(t, '建设银行', '招商银行'), isTrue);

      // 打开排序菜单 → 选「金额降序」:招商银行(280 万)应翻到建设银行(15 万)前。
      await t.tap(find.byTooltip('排序'));
      await t.pumpAndSettle();
      await t.tap(find.text('金额降序'));
      await t.pumpAndSettle();
      expect(find.text('金额降序'), findsOneWidget); // 按钮回显当前态
      expect(isAbove(t, '招商银行', '建设银行'), isTrue);

      // 切回「到期日升序」恢复默认序。
      await t.tap(find.byTooltip('排序'));
      await t.pumpAndSettle();
      await t.tap(find.text('到期日升序'));
      await t.pumpAndSettle();
      expect(isAbove(t, '建设银行', '招商银行'), isTrue);
    });
  });

  // ───── F49 FR-6 露出回归②:债务页「信用卡账单分期」分组不因载体隐藏消失 ─────
  //
  // 语境钉死:并入型卡贷的载体户已置 isSystem=true(FR-1/FR-2 产物,已被
  // userVisible 滤出账户页/选择器),债务页「信用卡账单分期」分组仍正常
  // 渲染 —— 分组数据源是 debts 流(_debtsOf 切片),分组头经全量账户名
  // 解析(collectionAccountId → 挂接卡名),与账户可见性正交。载体以
  // isSystem=true 进账户流(证明「隐藏后」语境真实成立)。
  testWidgets(
      'F49/FR-6: 载体隐藏(isSystem=true 在账户流)后,「信用卡账单分期」分组仍渲染',
      (t) async {
    final repo = _MockRepo();
    registerFallbackValue(const CreateDebtParams(
      accountId: '',
      counterparty: '',
      interestRate: 0,
      amortizationIndex: 0,
      startDateOption: null,
      dueDateOption: null,
      totalPrincipalCents: 0,
    ));
    // 并入型卡贷(v12 数值:剩余 ¥8,400),载体户承载账务、挂接平安卡。
    final cardLoan = Debt(
      id: 'cl1',
      accountId: 'carrier-1',
      counterparty: '平安银行',
      interestRate: 0.75,
      amortization: AmortizationMethod.equalPrincipalInterest,
      startDate: DateTime(2026, 5, 15),
      dueDate: DateTime(2027, 5, 15),
      totalPrincipalCents: 1044000,
      remainingPrincipalCents: 840000,
      version: 1,
      createdAt: DateTime(2026, 5, 15),
      updatedAt: DateTime(2026, 10, 1),
      subtype: DebtSubtypes.cardLoan,
      collectionAccountId: 'card-1',
    );
    when(() => repo.list(typeFilter: any(named: 'typeFilter')))
        .thenAnswer((_) async => dartz.Right([cardLoan]));

    // _loadAccountNames 经 GetIt 取全量账户:挂接卡 + 已隐藏载体
    //(isSystem=true 正向进入解析流,分组头解出挂接卡名)。
    Account cardAccount(String id, String name) => Account(
          id: id,
          name: name,
          accountType: AccountType.liability,
          category: AccountCategory.creditCard,
          currencyCode: 'CNY',
          initialBalanceCents: 0,
          currentBalanceCents: -125000,
          ownership: Ownership.personal,
          status: AccountStatus.active,
        );
    final accountRepo = _MockAccountRepo();
    when(() => accountRepo.list()).thenAnswer((_) async => dartz.Right([
          cardAccount('card-1', '平安信用卡'),
          cardAccount('carrier-1', '平安银行 · 卡贷')
              .copyWith(isSystem: true),
        ]));
    GetIt.instance.registerSingleton<AccountRepository>(accountRepo);
    addTearDown(
        () => GetIt.instance.unregister<AccountRepository>());

    t.view.physicalSize = desktop;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(MaterialApp(
      home: MultiBlocProvider(
        providers: [
          BlocProvider<DebtBloc>(create: (_) => DebtBloc(repo)),
          BlocProvider<CurrencyBloc>.value(
              value: _FakeCurrencyBloc(const CurrencyState())),
        ],
        child: const DebtsPage(),
      ),
    ));
    await t.pumpAndSettle();

    // FR-6 主断言:分组标题 + 副说明渲染。
    expect(find.text('信用卡账单分期'), findsOneWidget,
        reason: 'FR-6: 载体隐藏不吞债务页分期分组');
    expect(find.text('每期放款对应日自动入卡,随卡还款'), findsOneWidget);
    // 分组头 = 挂接卡名(经全量账户名解析;载体名只作债务行背后的账务
    // 载体,不作为分组头)。
    expect(find.text('平安信用卡'), findsOneWidget,
        reason: '分组头按 collectionAccountId 解出挂接卡名');
    expect(find.textContaining('1 笔 · 待还'), findsOneWidget);
    // 分组内债务行(正向断言):债权方 counterparty 渲染。
    expect(find.text('平安银行'), findsOneWidget,
        reason: '分期债务行(DebtListCard)仍在分组内渲染');
    // 载体户名不以独立账户行/分组头露出(它是债背后的账务载体)。
    expect(find.text('平安银行 · 卡贷'), findsNothing,
        reason: '载体以 isSystem=true 隐藏,不以账户形态露出');
  });

  // ───────────────────── F82: 全页面文字选中与复制 ─────────────────────

  testWidgets('F82 页身能拖选并复制(FR-1)', (t) async {
    t.view.physicalSize = desktop;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(_harness(debts));
    await t.pumpAndSettle();
    await expectPageBodySelectable(t, '招商银行');
  });

  testWidgets('F82 滚轮:页面照常滚动,没有产生选区(FR-14)', (t) async {
    t.view.physicalSize = desktop;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    final List<Debt> many = <Debt>[
      for (int i = 0; i < 8; i++)
        _debt(
          id: 'm$i',
          counterparty: '债权方$i',
          interestRate: 0.05,
          amortization: AmortizationMethod.equalPrincipal,
          dueDate: DateTime(2050, 1, 1),
          totalPrincipalCents: 100000000,
          remainingPrincipalCents: 50000000,
        ),
    ];
    await t.pumpWidget(_harness(many));
    await t.pumpAndSettle();
    installClipboardMock(t);
    resumeLifecycle(t);
    final PageSelectionController c = pageControllerOf(t);
    final ScrollPosition position = pageScrollPosition(t);
    expect(position.maxScrollExtent, greaterThan(200), reason: '夹具前提:页面够长,滚得动');

    final Offset at = t.getCenter(find.text('债权方0'));
    final TestPointer wheel = TestPointer(1, PointerDeviceKind.mouse);
    t.binding.handlePointerEvent(wheel.hover(at));
    // 滚轮事件:指针悬在页身上,滚轮往下滚 240。
    t.binding.handlePointerEvent(wheel.scroll(const Offset(0, 240)));
    await t.pumpAndSettle();

    expect(position.pixels, greaterThan(0), reason: '滚轮照常滚动');
    expect(c.hasSelection, isFalse, reason: '滚动没有产生选区');
  });

  testWidgets('F82 触摸拖动:页面照常滚动,没有产生选区(FR-14)', (t) async {
    t.view.physicalSize = desktop;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    final List<Debt> many = <Debt>[
      for (int i = 0; i < 8; i++)
        _debt(
          id: 'm$i',
          counterparty: '债权方$i',
          interestRate: 0.05,
          amortization: AmortizationMethod.equalPrincipal,
          dueDate: DateTime(2050, 1, 1),
          totalPrincipalCents: 100000000,
          remainingPrincipalCents: 50000000,
        ),
    ];
    await t.pumpWidget(_harness(many));
    await t.pumpAndSettle();
    installClipboardMock(t);
    resumeLifecycle(t);
    final PageSelectionController c = pageControllerOf(t);
    final ScrollPosition position = pageScrollPosition(t);
    expect(position.maxScrollExtent, greaterThan(200), reason: '夹具前提:页面够长,滚得动');

    await t.drag(find.byType(PageTextSelection), const Offset(0, -300),
        warnIfMissed: false);
    await t.pumpAndSettle();

    expect(position.pixels, greaterThan(0), reason: '触摸拖动照常滚动');
    expect(c.hasSelection, isFalse, reason: '滚动没有产生选区');
  });

  testWidgets('F82 长按卡片上的文字:选中手指下的那一个字(FR-16)', (t) async {
    t.view.physicalSize = desktop;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(_harness(debts));
    await t.pumpAndSettle();
    installClipboardMock(t);
    resumeLifecycle(t);
    final PageSelectionController c = pageControllerOf(t);

    await longPressAt(t, charPointAt(t, find.text('招商银行'), 0));

    expect(selectedTexts(c), '招');
  });

  testWidgets('F82 「更多」按钮:点了出那张卡原有的菜单(FR-12)', (t) async {
    // 桌面宽度的完整卡没有操作栏;紧凑卡(手机宽度)才有「详情」「更多」。
    t.view.physicalSize = mobile;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(_harness(debts));
    await t.pumpAndSettle();
    // 手机宽度下卡片很高,第一张卡的操作栏在首屏下面:先滚进来再点。
    await t.ensureVisible(find.text('更多').first);
    await t.pumpAndSettle();
    await t.tap(find.text('更多').first);
    await t.pumpAndSettle();

    expect(find.textContaining('删除债务'), findsOneWidget,
        reason: '卡片自己的菜单');
    expect(find.text('复制'), findsNothing, reason: '不是选区菜单');
  });

  testWidgets('F82 卡片复制成一行,头像的首字不在里面', (t) async {
    // 桌面宽度的完整卡没有操作栏;紧凑卡(手机宽度)才有「详情」「更多」。
    t.view.physicalSize = mobile;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(_harness(debts));
    await t.pumpAndSettle();
    installClipboardMock(t);
    resumeLifecycle(t);
    await markClipboard();
    await selectAllFromController(t);
    await pressCtrlC(t);

    final List<String> cardLines = lastCopied!
        .split('\n')
        .where((String l) => l.contains('招商银行'))
        .toList();
    expect(cardLines, hasLength(1), reason: '一张卡复制出来占一行');
    expect(cardLines.single, contains('4.10%'), reason: '卡片自己的内容在同一行');
    expect(cardLines.single, contains('更多'), reason: '操作栏在同一行');
    // 头像的首字是单独的一段文字:不在任何一个格里。
    final Set<String> cells = lastCopied!.split(RegExp(r'[\t\n]')).toSet();
    expect(cells, isNot(contains('招')));
    expect(cells, isNot(contains('建')));
    expect(cardLines.single, isNot(contains('建设银行')),
        reason: '另一张卡另占一行');
    // 手机宽度下总览的统计条是横向滚动条:里面各张卡的标签各自是一格。
    expect(copiedLineStartingWith('债务笔数'), startsWith('债务笔数\t'),
        reason: '统计条里的文字各是一段');
  });

  testWidgets('F82 全选复制:总览卡的两个大金额各是一格,货币符不单独占一格(FR-6)', (t) async {
    t.view.physicalSize = desktop;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(_harness(debts));
    await t.pumpAndSettle();
    installClipboardMock(t);
    resumeLifecycle(t);
    await selectAllAndCopy(t);

    // 总借款本金、剩余待还同一行:「¥」紧挨着数字,两格之间是制表符。
    expect(
        RegExp(r'^¥[\d,]+\.\d{2}\t¥[\d,]+\.\d{2}$', multiLine: true)
            .hasMatch(lastCopied ?? ''),
        isTrue,
        reason: '两个大金额各是一格:$lastCopied');
  });
}
