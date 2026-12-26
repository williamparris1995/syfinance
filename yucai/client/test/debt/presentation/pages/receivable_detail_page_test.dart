// Task 8 — TDD widget tests for ReceivableDetailPage
// (Hero + StatCards + 收款计划 表/卡 + 确认收款 + 筛选 + 三端)。
//
// 对齐 debt_detail_page_test 的 harness：mocktail DebtRepository → 真实 DebtBloc，
// 注入 DebtDetailLoaded。私有 widget 通过公开 ReceivableDetailPage 驱动。
//
// 验证（收款语义，非 还款）：
//   - Hero：counterparty + 剩余应收(大字) + progress bar(progressRatio)
//   - StatRow：借出本金 / 利率 / 到期 / 摊还 / 已收期数
//   - 收款计划：每期(日期/收回本金/利息收入/合计/状态/确认收款)
//   - 筛选：全部/待收/已收/逾期 (segmented)
//   - 确认收款：点待收期「确认收款」→ 弹 收款账户 选择 → RecordPaymentRequested
//   - 三端：desktop 表 / mobile 卡列表
//   - 负向断言：还款/记账/剩余本金/还款计划 等 debt_detail 语义 label 不出现
import 'package:dartz/dartz.dart' as dartz;
import 'package:design_kit/design_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:yucai_client/core/data_refresh.dart';
import 'package:yucai_client/core/error/failures.dart';
import 'package:yucai_client/core/shell_detail_title.dart';
import 'package:mocktail/mocktail.dart';

import 'package:yucai_client/account/domain/entities/account_entity.dart';
import 'package:yucai_client/account/domain/repositories/account_repository.dart';
import 'package:yucai_client/account/domain/value_objects.dart';
import 'package:yucai_client/currency/presentation/bloc/currency_bloc.dart';
import 'package:yucai_client/currency/presentation/bloc/currency_state.dart';
import 'package:yucai_client/debt/domain/entities/debt_entity.dart';
import 'package:yucai_client/debt/domain/interest_rule.dart';
import 'package:yucai_client/debt/domain/repositories/debt_repository.dart';
import 'package:yucai_client/debt/domain/value_objects.dart';
import 'package:yucai_client/debt/presentation/bloc/debt_bloc.dart';
import 'package:yucai_client/debt/presentation/bloc/debt_event.dart';
import 'package:yucai_client/debt/presentation/pages/receivable_detail_page.dart';
import 'package:yucai_client/debt/presentation/widgets/early_settlement_dialog.dart';
import '../../../core/selection/selection_test_support.dart';

class _MockDebtRepo extends Mock implements DebtRepository {}
class _MockAccountRepo extends Mock implements AccountRepository {}

class _FakeCurrencyBloc extends Fake implements CurrencyBloc {
  _FakeCurrencyBloc(this._state);
  final CurrencyState _state;
  @override
  CurrencyState get state => _state;
  @override
  Stream<CurrencyState> get stream => Stream.value(_state);
}

Debt _receivable({
  String id = 'r1',
  String counterparty = '李四 · 商业借款',
  double interestRate = 0.08,
  AmortizationMethod amortization = AmortizationMethod.equalPrincipalInterest,
  DateTime? dueDate,
  int totalPrincipalCents = 10000000, // 10 万
  int remainingPrincipalCents = 7574200, // 剩 75,742 → 已收约 24.3%
  String contact = '138****6677',
  String contractRef = 'BO-2026-0215.pdf',
  String? collectionAccountId = 'acct-1',
  int remainingTrendCents = -869900, // 负 = 较上月减少(收回,绿)
  String subtype = '',
  InterestRule interestRule = InterestRule.period,
  // F77(9/10):结清交易标记(没结清过为 null)。
  String? settlementTransactionId,
}) =>
    Debt(
      id: id,
      accountId: 'a1',
      counterparty: counterparty,
      interestRate: interestRate,
      amortization: amortization,
      startDate: DateTime(2026, 2, 15),
      dueDate: dueDate ?? DateTime(2027, 2, 15),
      totalPrincipalCents: totalPrincipalCents,
      remainingPrincipalCents: remainingPrincipalCents,
      version: 1,
      createdAt: DateTime(2026, 2, 15),
      updatedAt: DateTime(2026, 6, 1),
      contact: contact,
      contractRef: contractRef,
      collectionAccountId: collectionAccountId,
      remainingTrendCents: remainingTrendCents,
      subtype: subtype,
      interestRule: interestRule,
      settlementTransactionId: settlementTransactionId,
    );

PaymentEntry _entry({
  required String id,
  required DateTime paymentDate,
  required int principalCents,
  required int interestCents,
  required bool paid,
}) =>
    PaymentEntry(
      id: id,
      paymentDate: paymentDate,
      principalCents: principalCents,
      interestCents: interestCents,
      totalCents: principalCents + interestCents,
      paid: paid,
      paidCents: paid ? principalCents + interestCents : 0,
      transactionId: paid ? 'tx-$id' : '',
    );

/// 期次状态(待收/逾期)由“日期 vs now”判定:固定日期会随时间腐烂
/// (e4 2026-07-15 写作“待收”,8 月后已真实逾期 → 此前 drift 主因)。
/// 未来期次一律用相对 now 的日期,保证确定性。
final _e4Date = DateTime.now().add(const Duration(days: 30));
final _e5Date = DateTime.now().add(const Duration(days: 60));
String _ymd(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

DebtDetail _detail({
  Debt? debt,
  List<PaymentEntry>? schedule,
}) {
  schedule ??= [
    _entry(
        id: 'e1',
        paymentDate: DateTime(2026, 3, 15),
        principalCents: 803200,
        interestCents: 66600,
        paid: true),
    _entry(
        id: 'e2',
        paymentDate: DateTime(2026, 4, 15),
        principalCents: 808500,
        interestCents: 61300,
        paid: true),
    // 逾期：日期早于 now 且未收。
    _entry(
        id: 'e3',
        paymentDate: DateTime(2026, 6, 15),
        principalCents: 819400,
        interestCents: 50500,
        paid: false),
    // 待收：日期晚于 now(相对日期,防时间腐烂)。
    _entry(
        id: 'e4',
        paymentDate: _e4Date,
        principalCents: 824800,
        interestCents: 45000,
        paid: false),
    _entry(
        id: 'e5',
        paymentDate: _e5Date,
        principalCents: 830300,
        interestCents: 39500,
        paid: false),
  ];
  return DebtDetail(debt: debt ?? _receivable(), schedule: schedule);
}

Account _assetAccount({
  String id = 'acct-1',
  String name = '招商银行储蓄卡',
  int balance = 8642000,
}) =>
    Account(
      id: id,
      name: name,
      accountType: AccountType.asset,
      category: AccountCategory.savings,
      currencyCode: 'CNY',
      initialBalanceCents: 0,
      currentBalanceCents: balance,
      ownership: Ownership.personal,
      status: AccountStatus.active,
    );

Widget _harness({
  required DebtDetail detail,
  List<Account> accounts = const [],
  DebtDetail? detailAfterReload,
  // F77(9/10):时钟注入(结清对话框「今天」的确定性)与外部仓库替身
  //(settleDebt 打桩 / verify 归测试所有)。
  DateTime Function()? clock,
  _MockDebtRepo? repo,
}) {
  final debtRepo = repo ?? _MockDebtRepo();
  final accountRepo = _MockAccountRepo();
  // 详情页 initState 走 getIt<AccountRepository>().list() 拉 收款账户 列表。
  GetIt.instance.registerSingleton<AccountRepository>(accountRepo);
  registerFallbackValue(const RecordPaymentRequested(
      debtId: '', scheduleEntryId: '', fromAccountId: ''));
  // F33 镜像:detailAfterReload 非空时,get 第 2 次起返回重拉后的详情。
  var getCalls = 0;
  when(() => debtRepo.get(any())).thenAnswer((_) async {
    getCalls += 1;
    return dartz.Right(
        (detailAfterReload != null && getCalls > 1) ? detailAfterReload : detail);
  });
  when(() => debtRepo.recordPayment(
          debtId: any(named: 'debtId'),
          scheduleEntryId: any(named: 'scheduleEntryId'),
          fromAccountId: any(named: 'fromAccountId'),
          subsidyCents: any(named: 'subsidyCents'),
          subsidyAccountId: any(named: 'subsidyAccountId')))
      .thenAnswer((_) async => dartz.Right(detail.schedule.first));
  when(() => accountRepo.list())
      .thenAnswer((_) async => dartz.Right(accounts));
  return MaterialApp(
    home: MultiBlocProvider(
      providers: [
        BlocProvider<DebtBloc>(create: (_) => DebtBloc(debtRepo)),
        BlocProvider<CurrencyBloc>.value(
            value: _FakeCurrencyBloc(const CurrencyState())),
      ],
      child: ReceivableDetailPage(id: detail.debt.id, clock: clock),
    ),
  );
}

void main() {
  GetIt.instance.registerLazySingleton<DataRefreshNotifier>(DataRefreshNotifier.new);

  // 详情页 initState 走 getIt<AccountRepository>；每个测试结束重置避免重复注册。
  tearDown(() {
    GetIt.instance.reset();
  });

  // D3 双列后页面含多个 Scrollable(ListView + 可能的 dropdown);scrollUntilVisible
  // 默认用 find.byType(Scrollable).single 会抛 "Too many elements"。
  // 本 helper 显式锁定 ReceivableDetailPage 下第一个 Scrollable(页面根 ListView)。
  Finder pageScrollable() => find
      .descendant(
        of: find.byType(ReceivableDetailPage),
        matching: find.byType(Scrollable),
      )
      .first;

  const desktop = Size(1400, 900);
  const tablet = Size(900, 1200);
  const mobile = Size(390, 844);

  group('Hero', () {
    testWidgets('renders avatar + counterparty + 剩余应收 + delta + progress',
        (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      await t.pumpWidget(_harness(detail: _detail()));
      await t.pumpAndSettle();
      // counterparty（hero-name + side panel 债务人 value)
      expect(find.textContaining('李四'), findsWidgets);
      // D1: avatar tile(首字) 存在
      expect(find.byKey(const ValueKey('heroAvatar')), findsOneWidget);
      // 剩余应收 标签 + 值（7,574,200 cents = ¥75,742.00）
      //   多处:heroRemaining + hero-prog-meta "剩余本金 ¥75,742.00" + 待收合计 sub
      expect(find.textContaining('剩余应收'), findsWidgets);
      expect(find.textContaining('¥75,742.00'), findsWidgets);
      // D1: delta pill(remainingTrendCents=-869900 → ¥8,699.00 减少)
      expect(find.byKey(const ValueKey('heroDelta')), findsOneWidget);
      expect(find.textContaining('¥8,699.00'), findsWidgets);
      expect(find.textContaining('较上月减少'), findsOneWidget);
      // D1: hero-side 4-tile 存在
      expect(find.byKey(const ValueKey('heroSide')), findsOneWidget);
      expect(find.text('年利率'), findsOneWidget);
      expect(find.text('月供'), findsOneWidget);
      expect(find.text('到期日'), findsOneWidget);
      expect(find.text('已收期数'), findsOneWidget);
      // 8.00% 利率 + 2/5 已收期数
      //   (hero-side 已收期数 tile + delta pill "已收回 2 / 5 期" → 多处)
      expect(find.textContaining('8.00%'), findsWidgets);
      expect(find.textContaining('2 / 5'), findsWidgets);
      // Hero progress bar 存在（LinearProgressIndicator）
      expect(find.byType(LinearProgressIndicator), findsWidgets);
    });

    testWidgets('progress bar uses progressRatio (24.3%)', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      await t.pumpWidget(_harness(detail: _detail()));
      await t.pumpAndSettle();
      // progressRatio = (100000-75742)/100000 ≈ 0.2426 → 24.3%
      expect(find.textContaining('24.3%'), findsWidgets);
    });
  });

  group('StatRow (D2 金额维度)', () {
    testWidgets(
        'renders 5 amount-dimension StatCards: 借出本金/已收合计/待收合计/累计利息/逾期',
        (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      await t.pumpWidget(_harness(detail: _detail()));
      await t.pumpAndSettle();
      // 借出本金 = ¥100,000.00
      expect(find.textContaining('借出本金'), findsOneWidget);
      expect(find.textContaining('¥100,000.00'), findsWidgets);
      // 已收合计 = (803200+66600)+(808500+61300) = 1,739,600 → ¥17,396.00
      expect(find.textContaining('已收合计'), findsOneWidget);
      expect(find.textContaining('¥17,396.00'), findsOneWidget);
      // 待收合计 = e3+e4+e5 本息合计 → 卡值;金额与 schedule 未收合计等
      // 他处重值,scoped 到 statsRow 断言。
      expect(find.textContaining('待收合计'), findsOneWidget);
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('statsRow')),
              matching: find.textContaining('¥26,095.00')),
          findsOneWidget);
      // 累计利息收入 = 66600+61300 = 127,900 → ¥1,279.00
      //   (stat value + 已收合计 sub "利息 ¥1,279.00" → 多处)
      expect(find.textContaining('累计利息收入'), findsOneWidget);
      expect(find.textContaining('¥1,279.00'), findsWidgets);
      // 逾期应收 = e3 = 869,900 → ¥8,699.00,1 期
      expect(find.textContaining('逾期应收'), findsOneWidget);
      expect(find.textContaining('¥8,699.00'), findsWidgets);
      expect(find.textContaining('1 期'), findsWidgets);
    });
  });

  group('收款计划 schedule', () {
    testWidgets('desktop renders table with each entry row', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      await t.pumpWidget(_harness(detail: _detail()));
      await t.pumpAndSettle();
      // D3 desktop 双列:schedule 在左侧 ListView 内,首屏下方(offstage)。
      // 用 skipOffstage:false 让 finder 覆盖视口外的 widget。
      expect(find.text('期次 / 收款日', skipOffstage: false), findsOneWidget);
      expect(find.text('收回本金', skipOffstage: false), findsWidgets);
      expect(find.text('利息收入', skipOffstage: false), findsWidgets);
      expect(find.text('合计', skipOffstage: false), findsWidgets);
      // 5 期日期均渲染
      for (final d in [
        '2026-03-15',
        '2026-04-15',
        '2026-06-15',
        _ymd(_e4Date),
        _ymd(_e5Date),
      ]) {
        expect(find.textContaining(d, skipOffstage: false), findsWidgets);
      }
      // 状态 badges：已收 / 待收 / 逾期
      expect(find.textContaining('已收', skipOffstage: false), findsWidgets);
      expect(find.text('待收', skipOffstage: false), findsWidgets);
      expect(find.text('逾期', skipOffstage: false), findsWidgets);
    });

    testWidgets('待收/逾期 entries show 确认收款 button, 已收 shows 已确认',
        (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      await t.pumpWidget(_harness(detail: _detail()));
      await t.pumpAndSettle();
      // 1 逾期 + 2 待收 = 3 个未收 entry → 3 个「确认收款」按钮；
      // 2 个已收 → 2 个「已确认」。(schedule offstage,skipOffstage:false)
      expect(
          find.textContaining('确认收款', skipOffstage: false), findsNWidgets(3));
      expect(find.text('已确认', skipOffstage: false), findsNWidgets(2));
    });

    testWidgets('mobile renders card list (no DataTable)', (t) async {
      t.view.physicalSize = mobile;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      await t.pumpWidget(_harness(detail: _detail()));
      await t.pumpAndSettle();
      // mobile 不渲染表头
      expect(find.text('期次 / 收款日'), findsNothing);
      // 卡列表在 ListView 下方,滚动到「收款计划」构建 schedule。
      await t.scrollUntilVisible(
        find.text('收款计划'),
        200,
        scrollable: pageScrollable(),
      );
      expect(find.textContaining('2026-03-15'), findsOneWidget);
      expect(find.textContaining(_ymd(_e4Date)), findsWidgets);
    });
  });

  // 用户要 schedule tabs(之前移除过,现恢复 _filterSegmented + 4 段 全部/待收/已收/逾期)。
  group('筛选 (segmented)', () {
    testWidgets('renders 4 filter segments 全部/待收/已收/逾期', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      await t.pumpWidget(_harness(detail: _detail()));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('filterSegment-全部'), skipOffstage: false),
          findsOneWidget);
      expect(find.byKey(const ValueKey('filterSegment-待收'), skipOffstage: false),
          findsOneWidget);
      expect(find.byKey(const ValueKey('filterSegment-已收'), skipOffstage: false),
          findsOneWidget);
      expect(find.byKey(const ValueKey('filterSegment-逾期'), skipOffstage: false),
          findsOneWidget);
    });

    testWidgets('tap 已收 → 仅显示 2 已收期次', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      await t.pumpWidget(_harness(detail: _detail()));
      await t.pumpAndSettle();
      // 滚到 schedule 区(segmented 在表上方)。固定滚动量之后筛选段可能落在视口
      // 外(页面高度随信息栏行数变),点按前先把它滚进来。
      final scrollable = pageScrollable();
      await t.drag(scrollable, const Offset(0, -600));
      await t.pumpAndSettle();
      final segment = find.byKey(const ValueKey('filterSegment-已收'));
      await t.ensureVisible(segment);
      await t.pumpAndSettle();
      await t.tap(segment);
      await t.pumpAndSettle();
      // 已收 = e1/e2(2026-03-15/2026-04-15)2 期;待收/逾期期次日期不出现。
      expect(find.textContaining('2026-03-15', skipOffstage: false), findsWidgets);
      expect(find.textContaining('2026-04-15', skipOffstage: false), findsWidgets);
      expect(find.textContaining('2026-06-15', skipOffstage: false), findsNothing);
      expect(find.textContaining(_ymd(_e4Date), skipOffstage: false), findsNothing);
      expect(find.textContaining(_ymd(_e5Date), skipOffstage: false), findsNothing);
    });

    testWidgets('tap 逾期 → 仅显示 1 逾期期次', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      await t.pumpWidget(_harness(detail: _detail()));
      await t.pumpAndSettle();
      final scrollable = pageScrollable();
      await t.drag(scrollable, const Offset(0, -600));
      await t.pumpAndSettle();
      final segment = find.byKey(const ValueKey('filterSegment-逾期'));
      await t.ensureVisible(segment);
      await t.pumpAndSettle();
      await t.tap(segment);
      await t.pumpAndSettle();
      // 逾期 = e3(2026-06-15)1 期;其他期次日期不出现。
      expect(find.textContaining('2026-06-15', skipOffstage: false), findsWidgets);
      expect(find.textContaining('2026-03-15', skipOffstage: false), findsNothing);
      expect(find.textContaining(_ymd(_e4Date), skipOffstage: false), findsNothing);
      expect(find.textContaining(_ymd(_e5Date), skipOffstage: false), findsNothing);
    });
  });

  group('确认收款 (RecordPayment) — D4 行内', () {
    testWidgets(
        'collection 已配置 → tap 确认收款 直接 dispatch RecordPayment (无 dialog)',
        (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      registerFallbackValue(const RecordPaymentRequested(
          debtId: '', scheduleEntryId: '', fromAccountId: ''));
      final detail = _detail(); // collection = 'acct-1'
      when(() => debtRepo.get(any()))
          .thenAnswer((_) async => dartz.Right(detail));
      var recordedFrom = '';
      var recordedEntry = '';
      when(() => debtRepo.recordPayment(
              debtId: any(named: 'debtId'),
              scheduleEntryId: any(named: 'scheduleEntryId'),
              fromAccountId: any(named: 'fromAccountId'),
              subsidyCents: any(named: 'subsidyCents'),
              subsidyAccountId: any(named: 'subsidyAccountId')))
          .thenAnswer((inv) {
        recordedFrom =
            inv.namedArguments[#fromAccountId] as String;
        recordedEntry =
            inv.namedArguments[#scheduleEntryId] as String;
        return Future.value(dartz.Right(detail.schedule.first));
      });
      when(() => accountRepo.list()).thenAnswer(
          (_) async => dartz.Right([_assetAccount(id: 'acct-1')]));
      GetIt.instance.registerSingleton<AccountRepository>(accountRepo);

      await t.pumpWidget(MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<DebtBloc>(create: (_) => DebtBloc(debtRepo)),
            BlocProvider<CurrencyBloc>.value(
                value: _FakeCurrencyBloc(const CurrencyState())),
          ],
          child: ReceivableDetailPage(id: detail.debt.id),
        ),
      ));
      await t.pumpAndSettle();
      // D3 双列:schedule 在 ListView 下方,drag 页面根 ListView 上滑露出「确认收款」。
      // scrollUntilVisible 在此布局下对齐略偏下,改用 drag + ensureVisible。
      final scrollable = pageScrollable();
      await t.drag(scrollable, const Offset(0, -600));
      await t.pumpAndSettle();
      await t.ensureVisible(find.textContaining('确认收款').first);
      await t.pumpAndSettle();
      // 点第一行的「确认收款」(D4 行内,collection 已配置)
      await t.tap(find.textContaining('确认收款').first);
      // 推进微任务链到 bloc.recordPayment。
      for (var i = 0; i < 10 && recordedFrom.isEmpty; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
      // 直接 dispatch,from = collectionAccountId('acct-1'),无 dialog
      expect(recordedFrom, 'acct-1');
      expect(recordedEntry, isNotEmpty);
      // 无 dialog(收款至账户 选择器不出现)
      expect(find.textContaining('收款至账户'), findsNothing);
      // AppToast Timer 推进避免 teardown 报 timersPending。
      await t.pump(const Duration(seconds: 4));
      await t.pumpAndSettle();
    });

    testWidgets(
        'collection 为空 (legacy) → tap 确认收款 弹 dialog 选收款账户',
        (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      // legacy:collectionAccountId = null → fallback dialog。
      final detail = _detail(
          debt: _receivable(collectionAccountId: null));
      final accounts = [
        _assetAccount(id: 'acct-1', name: '招商银行储蓄卡'),
      ];
      await t.pumpWidget(_harness(detail: detail, accounts: accounts));
      await t.pumpAndSettle();
      // D3 双列:drag 上滑露出「确认收款」。
      final scrollable = pageScrollable();
      await t.drag(scrollable, const Offset(0, -600));
      await t.pumpAndSettle();
      await t.ensureVisible(find.textContaining('确认收款').first);
      await t.pumpAndSettle();
      // 点第一行「确认收款」 → fallback dialog
      await t.tap(find.textContaining('确认收款').first);
      await t.pumpAndSettle();
      expect(find.textContaining('收款至账户'), findsOneWidget);
      expect(find.textContaining('招商银行储蓄卡'), findsWidgets);
      await t.pump(const Duration(seconds: 4));
      await t.pumpAndSettle();
    });

    // Task 4 (ccs): RecordPayment 双写后 server 端 account 余额已变,详情页
    // 必须重新拉 account 列表(收款账户 picker 余额依赖 _accounts 的
    // currentBalanceCents)。验证:list() 在 initState 调用一次后,确认收款
    // 成功(DebtDetailLoaded)再被调用。
    testWidgets(
        '确认收款 success re-fetches account balances (double-write refresh)',
        (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      registerFallbackValue(const RecordPaymentRequested(
          debtId: '', scheduleEntryId: '', fromAccountId: ''));
      final detail = _detail();
      when(() => debtRepo.get(any()))
          .thenAnswer((_) async => dartz.Right(detail));
      when(() => debtRepo.recordPayment(
              debtId: any(named: 'debtId'),
              scheduleEntryId: any(named: 'scheduleEntryId'),
              fromAccountId: any(named: 'fromAccountId'),
              subsidyCents: any(named: 'subsidyCents'),
              subsidyAccountId: any(named: 'subsidyAccountId')))
          .thenAnswer(
              (_) async => dartz.Right(detail.schedule.first));
      var listCalls = 0;
      when(() => accountRepo.list()).thenAnswer((_) async {
        listCalls++;
        return dartz.Right([_assetAccount(id: 'acct-1')]);
      });
      GetIt.instance.registerSingleton<AccountRepository>(accountRepo);

      await t.pumpWidget(MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<DebtBloc>(create: (_) => DebtBloc(debtRepo)),
            BlocProvider<CurrencyBloc>.value(
                value: _FakeCurrencyBloc(const CurrencyState())),
          ],
          child: ReceivableDetailPage(id: detail.debt.id),
        ),
      ));
      await t.pumpAndSettle();
      expect(listCalls, 1);
      // D3 双列:drag 上滑露出「确认收款」。
      final scrollable = pageScrollable();
      await t.drag(scrollable, const Offset(0, -600));
      await t.pumpAndSettle();
      await t.ensureVisible(find.textContaining('确认收款').first);
      await t.pumpAndSettle();
      // D4 行内:点 → 直接 dispatch(无需 dialog 二次确认)。
      await t.tap(find.textContaining('确认收款').first);
      for (var i = 0; i < 20 && listCalls < 2; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
      expect(listCalls, greaterThanOrEqualTo(2));
      await t.pump(const Duration(seconds: 4));
      await t.pumpAndSettle();
    });
  });

  group('Side Panel (D3)', () {
    testWidgets('renders 收款账户卡 + 借款信息卡 (contact/contractRef)',
        (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final accounts = [
        _assetAccount(id: 'acct-1', name: '招商银行储蓄卡'),
      ];
      await t.pumpWidget(_harness(detail: _detail(), accounts: accounts));
      await t.pumpAndSettle();
      // 收款账户卡
      expect(find.byKey(const ValueKey('sideCollectionCard')), findsOneWidget);
      expect(find.text('收款至'), findsOneWidget);
      // acct-1 = 招商银行储蓄卡(collection 解析到名)
      expect(find.textContaining('招商银行储蓄卡'), findsWidgets);
      // 借款信息卡
      expect(find.byKey(const ValueKey('sideLoanCard')), findsOneWidget);
      expect(find.text('债务人'), findsOneWidget);
      expect(find.text('联系方式'), findsOneWidget);
      expect(find.textContaining('138****6677'), findsOneWidget);
      expect(find.text('合同/借据'), findsOneWidget);
      expect(find.textContaining('BO-2026-0215.pdf'), findsOneWidget);
      await t.pump(const Duration(seconds: 4));
      await t.pumpAndSettle();
    });
  });

  group('responsive layout', () {
    testWidgets('desktop: table layout', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      await t.pumpWidget(_harness(detail: _detail()));
      await t.pumpAndSettle();
      // D3 双列:schedule offstage,skipOffstage:false。
      expect(find.text('期次 / 收款日', skipOffstage: false), findsOneWidget);
    });

    testWidgets('tablet: table layout (≤900 still uses table until mobile)',
        (t) async {
      t.view.physicalSize = tablet;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      await t.pumpWidget(_harness(detail: _detail()));
      await t.pumpAndSettle();
      // tablet 仍用表（mobile 断点 720 以下才切卡）
      expect(find.textContaining('2026-03-15', skipOffstage: false), findsWidgets);
    });

    testWidgets('mobile: card list layout', (t) async {
      t.view.physicalSize = mobile;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      await t.pumpWidget(_harness(detail: _detail()));
      await t.pumpAndSettle();
      expect(find.text('期次 / 收款日'), findsNothing);
      // 卡列表在 ListView 下方,滚动到「收款计划」构建 schedule。
      await t.scrollUntilVisible(
        find.text('收款计划'),
        200,
        scrollable: pageScrollable(),
      );
      expect(find.textContaining('收回本金'), findsWidgets);
    });
  });

  // ───────────────────────── 负向断言 ─────────────────────────
  // 收款语义页面不应出现 debt_detail_page 的 还款/记账/本金/还款计划 标签。
  group('semantics: 应收/收款 (not 还款/记账)', () {
    testWidgets('no debt-detail 还款/记账/剩余本金/还款计划 labels', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      await t.pumpWidget(_harness(detail: _detail()));
      await t.pumpAndSettle();
      // 页面标题:OD detail 无 AppBar title(透明 AppBar 只 back icon)。
      // 「收款详情」「债务详情」均不应作为 AppBar title 出现。
      expect(find.text('收款详情'), findsNothing);
      expect(find.text('债务详情'), findsNothing);
      // schedule 标题(D3 双列:schedule offstage,skipOffstage:false)
      expect(find.text('收款计划', skipOffstage: false), findsOneWidget);
      expect(find.text('还款计划表', skipOffstage: false), findsNothing);
      // hero 主标签(REMAINING RECEIVABLE · 剩余应收,kicker)必须出现;
      // 「剩余本金」仅在 hero-prog-meta 行作为副本出现(D1 hero 对齐 OD),
      // 不再作为负向断言 — receivable 语义由 hero kicker + schedule 标题区分。
      expect(find.textContaining('剩余应收'), findsWidgets);
      // 操作按钮
      expect(find.textContaining('确认收款'), findsWidgets);
      // 「记账」不应出现（debt_detail 的 label）
      expect(find.text('记账'), findsNothing);
      // 「记录还款」「确认记账」对话框标题/按钮不应出现（未开 dialog 时）
      expect(find.text('记录还款'), findsNothing);
      expect(find.text('确认记账'), findsNothing);
    });
  });

  group('F33 didPopNext 详情重拉(镜像 debt 详情页)', () {
    testWidgets('编辑保存返回(didPopNext)重拉详情,counterparty 更新', (t) async {
      final detailAfterReload =
          _detail(debt: _receivable(counterparty: '王五 · 个人借款'));
      await t.pumpWidget(_harness(
        detail: _detail(debt: _receivable(counterparty: '李四 · 商业借款')),
        detailAfterReload: detailAfterReload,
      ));
      await t.pumpAndSettle();
      expect(find.textContaining('李四'), findsWidgets);
      // 模拟编辑保存返回:表单 pop 回本页触发 RouteAware.didPopNext。
      // (State 私有类静态类型无该方法,dynamic 调用之。)
      (t.state(find.byType(ReceivableDetailPage)) as dynamic).didPopNext();
      await t.pumpAndSettle();
      expect(find.textContaining('王五'), findsWidgets);
    });
  });

  // ───────────────────── F59 FR-2:删除淡显钮直达(菜单退役) ─────────────────────
  // C' 全平铺:删除为 muted 淡显常驻钮,零菜单一步直达既有二次确认弹窗,
  // 成功回列表。删除成功信号是 DebtsLoaded(bloc 删除后刷新列表态),页面需
  // go 回 /receivables —— harness 换 GoRouter(静态 /receivables 在 /:id 前)。
  group("muted 删除钮(C' 直达)", () {
    Widget routerHarness(_MockDebtRepo debtRepo) {
      final router = GoRouter(
        initialLocation: '/receivables/r1',
        routes: [
          GoRoute(
            path: '/receivables',
            builder: (_, __) => const Scaffold(
                body: Center(child: Text('RECEIVABLES_LIST'))),
          ),
          GoRoute(
            path: '/receivables/:id',
            builder: (_, __) => const ReceivableDetailPage(id: 'r1'),
          ),
        ],
      );
      return MultiBlocProvider(
        providers: [
          BlocProvider<DebtBloc>(create: (_) => DebtBloc(debtRepo)),
          BlocProvider<CurrencyBloc>.value(
              value: _FakeCurrencyBloc(const CurrencyState())),
        ],
        child: MaterialApp.router(routerConfig: router),
      );
    }

    testWidgets('muted 删除钮 → 直达确认弹窗 → 确认 → repo.delete + 返回列表页',
        (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      registerFallbackValue(DebtType.borrowedIn);
      final detail = _detail();
      when(() => debtRepo.get(any()))
          .thenAnswer((_) async => dartz.Right(detail));
      var deletedId = '';
      when(() => debtRepo.delete(any())).thenAnswer((inv) async {
        deletedId = inv.positionalArguments.single as String;
        return const dartz.Right(null);
      });
      when(() => debtRepo.list(typeFilter: any(named: 'typeFilter')))
          .thenAnswer((_) async => const dartz.Right([]));
      when(() => accountRepo.list())
          .thenAnswer((_) async => dartz.Right([_assetAccount()]));
      GetIt.instance.registerSingleton<AccountRepository>(accountRepo);

      await t.pumpWidget(routerHarness(debtRepo));
      await t.pumpAndSettle();
      // 菜单模型退役:整页零 AnchoredMenu;删除一步直达确认弹窗。
      expect(find.byType(AnchoredMenu), findsNothing);
      expect(find.byTooltip('更多'), findsNothing);
      expect(find.textContaining('待接入'), findsNothing);
      await t.tap(find.byTooltip('删除债权'));
      await t.pumpAndSettle();
      // 直达既有二次确认弹窗(收款语义文案,无中间菜单)。
      expect(find.text('删除债权'), findsOneWidget);
      expect(find.textContaining('收款计划将一并删除'), findsOneWidget);
      expect(find.textContaining('已记录的收款交易保留'), findsOneWidget);
      // 确认删除
      await t.tap(find.widgetWithText(FilledButton, '删除'));
      for (var i = 0; i < 10 && deletedId.isEmpty; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
      await t.pumpAndSettle();
      expect(deletedId, 'r1');
      // 成功回列表路由
      expect(find.text('RECEIVABLES_LIST'), findsOneWidget);
      // AppToast Timer 推进避免 teardown 报 timersPending。
      await t.pump(const Duration(seconds: 4));
      await t.pumpAndSettle();
    });

    testWidgets('确认弹窗 取消 → 不删除', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      registerFallbackValue(DebtType.borrowedIn);
      when(() => debtRepo.get(any()))
          .thenAnswer((_) async => dartz.Right(_detail()));
      when(() => accountRepo.list())
          .thenAnswer((_) async => dartz.Right([_assetAccount()]));
      GetIt.instance.registerSingleton<AccountRepository>(accountRepo);

      await t.pumpWidget(routerHarness(debtRepo));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('删除债权'));
      await t.pumpAndSettle();
      await t.tap(find.text('取消'));
      await t.pumpAndSettle();
      // 弹窗关闭、停留在详情页、未触发删除。
      expect(find.text('取消'), findsNothing);
      expect(find.byType(ReceivableDetailPage), findsOneWidget);
      verifyNever(() => debtRepo.delete(any()));
      await t.pump(const Duration(seconds: 4));
      await t.pumpAndSettle();
    });
  });

  // ───────────────── F58 T4:AppBar 退役 + 右下悬浮簇 + 标题注入 ─────────────────
  // (镜像 debt_detail_page_test 同名 group;差异 = 收款语义:primary=收款,
  // dialog=确认收款,删除债权=muted 淡显钮直达。)
  group('F58 悬浮簇 + AppBar 退役', () {
    testWidgets('FR-5 页面无 AppBar(第二层导航整条退役)', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      await t.pumpWidget(_harness(detail: _detail()));
      await t.pumpAndSettle();
      expect(find.byType(AppBar), findsNothing);
      expect(find.byType(BackButton), findsNothing);
    });

    testWidgets(
        'FR-3/FR-4 dock 常驻右下:primary=收款,secondary=[编辑],'
        'muted=[删除债权],滚动 bottom padding ≥253', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      await t.pumpWidget(_harness(detail: _detail()));
      await t.pumpAndSettle();
      expect(find.byType(FloatingActionDock), findsOneWidget);
      final pos = t.widget<Positioned>(
        find.ancestor(
            of: find.byType(FloatingActionDock),
            matching: find.byType(Positioned)),
      );
      expect(pos.right, 28);
      expect(pos.bottom, 28);
      // 操作映射(receivable 语义 C'):primary=收款;secondary=[编辑];
      // muted=[删除债权](淡显,危险项离主钮最远)。
      final dock = t.widget<FloatingActionDock>(find.byType(FloatingActionDock));
      expect(dock.primary.tooltip, '收款');
      expect(dock.primary.onTap, isNotNull, reason: '已加载且有未收期次 → 可触发');
      expect(dock.secondary.map((a) => a.tooltip).toList(), ['编辑', '提前结清'],
          reason: 'F77 增提前结清(末项排最上)');
      expect(dock.secondary.every((a) => a.onTap != null), isTrue);
      expect(dock.muted.map((a) => a.tooltip).toList(), ['删除债权']);
      expect(dock.muted.every((a) => a.onTap != null), isTrue);
      // F59 FR-2:菜单模型退役,页面零 AnchoredMenu 挂载。
      expect(find.byType(AnchoredMenu), findsNothing);
      expect(find.byTooltip('更多'), findsNothing);
      // FR-3 防遮挡:页面滚动容器底部留白 ≥ 253(C' 满配簇高 171
      // [52 主钮 + 2×44 次级 + 3×10 间距 + 分隔线 1] + 底边距 28 + 净空 54)。
      final list = t.widget<ListView>(find
          .descendant(
              of: find.byType(ReceivableDetailPage),
              matching: find.bySubtype<ListView>())
          .first);
      expect((list.padding as EdgeInsets?)?.bottom ?? 0,
          greaterThanOrEqualTo(253));
    });

    testWidgets('全部收清 → primary 禁用(无下期可收)', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final allPaid = _detail(schedule: [
        _entry(
            id: 'e1',
            paymentDate: DateTime(2026, 3, 15),
            principalCents: 803200,
            interestCents: 66600,
            paid: true),
        _entry(
            id: 'e2',
            paymentDate: DateTime(2026, 4, 15),
            principalCents: 808500,
            interestCents: 61300,
            paid: true),
      ]);
      await t.pumpWidget(_harness(detail: allPaid));
      await t.pumpAndSettle();
      final dock = t.widget<FloatingActionDock>(find.byType(FloatingActionDock));
      expect(dock.primary.onTap, isNull, reason: '无未收期次 → 主操作禁用');
      expect(dock.secondary.every((a) => a.onTap != null), isTrue);
      expect(dock.muted.every((a) => a.onTap != null), isTrue);
    });

    testWidgets('tap primary 收款 → 打开下期确认收款 dialog(复用既有逻辑)',
        (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      await t.pumpWidget(_harness(
        detail: _detail(),
        accounts: [_assetAccount(id: 'acct-1', name: '招商银行储蓄卡')],
      ));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('收款'));
      await t.pumpAndSettle();
      // 打开既有 DebtRecordDialog(receivable sem.dialogTitle=确认收款)。
      expect(find.text('确认收款'), findsWidgets);
      expect(find.textContaining('收款至账户'), findsOneWidget);
      // 下期 = 首个未收期次(e3,逾期 2026-06-15;e1/e2 已收)。
      expect(
        find.descendant(
            of: find.byType(AlertDialog),
            matching: find.textContaining('2026-06-15')),
        findsOneWidget,
      );
      await t.tap(find.widgetWithText(TextButton, '取消'));
      await t.pumpAndSettle();
    });

    testWidgets('tap 编辑 → push /receivables/:id/edit 路由', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      final detail = _detail();
      when(() => debtRepo.get(any()))
          .thenAnswer((_) async => dartz.Right(detail));
      when(() => accountRepo.list())
          .thenAnswer((_) async => const dartz.Right(<Account>[]));
      GetIt.instance.registerSingleton<AccountRepository>(accountRepo);
      final router = GoRouter(
        initialLocation: '/receivables/r1',
        routes: [
          GoRoute(
            path: '/receivables',
            builder: (_, __) => const Scaffold(
                body: Center(child: Text('RECEIVABLES_LIST'))),
          ),
          GoRoute(
            path: '/receivables/:id/edit',
            builder: (_, __) =>
                const Scaffold(body: Center(child: Text('EDIT_PAGE'))),
          ),
          GoRoute(
            path: '/receivables/:id',
            builder: (_, __) => const ReceivableDetailPage(id: 'r1'),
          ),
        ],
      );
      await t.pumpWidget(MultiBlocProvider(
        providers: [
          BlocProvider<DebtBloc>(create: (_) => DebtBloc(debtRepo)),
          BlocProvider<CurrencyBloc>.value(
              value: _FakeCurrencyBloc(const CurrencyState())),
        ],
        child: MaterialApp.router(routerConfig: router),
      ));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('编辑'));
      await t.pumpAndSettle();
      // push 断言口径:go_router 14 的 imperative push 不改
      // currentConfiguration(探针实测),以「编辑页可见 + 详情仍在栈下」钉
      // push 叠栈语义(非 go 替换)。
      expect(find.text('EDIT_PAGE'), findsOneWidget);
      expect(
          find.byType(ReceivableDetailPage, skipOffstage: false),
          findsOneWidget,
          reason: 'push 叠栈:详情页仍在编辑页之下');
    });

    testWidgets('tap muted 删除钮 → 直达既有确认弹窗(零菜单)', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      await t.pumpWidget(_harness(detail: _detail()));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('删除债权'));
      await t.pumpAndSettle();
      // 直达既有 confirmDeleteDebt 二次确认弹窗(收款语义,无中间菜单)。
      expect(find.text('删除债权'), findsOneWidget);
      expect(find.textContaining('收款计划将一并删除'), findsOneWidget);
      // 收尾:取消关闭弹窗。
      await t.tap(find.widgetWithText(TextButton, '取消'));
      await t.pumpAndSettle();
    });

    testWidgets('FR-2 标题注入:加载完成 set(counterparty);离开页面 clear',
        (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      GetIt.instance
          .registerLazySingleton<ShellDetailTitle>(ShellDetailTitle.new);
      await t.pumpWidget(_harness(detail: _detail()));
      await t.pumpAndSettle();
      expect(GetIt.instance<ShellDetailTitle>().value, '李四 · 商业借款',
          reason: '加载完成 → counterparty 注入顶栏当前级');
      await t.pumpWidget(const MaterialApp());
      await t.pump();
      expect(GetIt.instance<ShellDetailTitle>().value, isNull);
    });

    testWidgets('FR-2 加载失败不注入标题(顶栏占位「…」由 shell 兜底)', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      GetIt.instance
          .registerLazySingleton<ShellDetailTitle>(ShellDetailTitle.new);
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      when(() => debtRepo.get(any()))
          .thenAnswer((_) async => const dartz.Left(ServerFailure('加载失败')));
      when(() => accountRepo.list())
          .thenAnswer((_) async => const dartz.Right(<Account>[]));
      GetIt.instance.registerSingleton<AccountRepository>(accountRepo);
      await t.pumpWidget(MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<DebtBloc>(create: (_) => DebtBloc(debtRepo)),
            BlocProvider<CurrencyBloc>.value(
                value: _FakeCurrencyBloc(const CurrencyState())),
          ],
          child: const ReceivableDetailPage(id: 'r1'),
        ),
      ));
      await t.pumpAndSettle();
      expect(find.text('加载失败'), findsOneWidget);
      expect(GetIt.instance<ShellDetailTitle>().value, isNull);
      // FR-3(ADR-4) 恒渲染:error 态悬浮簇仍在(操作锚点恒定),全禁用。
      final dock = t.widget<FloatingActionDock>(find.byType(FloatingActionDock));
      expect(dock.primary.onTap, isNull, reason: 'error:主操作禁用');
      expect(dock.secondary.every((a) => a.onTap == null), isTrue,
          reason: 'error:次级全禁用');
      expect(dock.muted.every((a) => a.onTap == null), isTrue,
          reason: 'error:淡显组全禁用');
    });
  });

  // F76 计息规则:借出款详情页的借款信息卡同样有这一行(FR-13 的债权一侧)。
  group('F76 计息规则', () {
    testWidgets('借出款详情页同样有这一行(FR-13 的债权一侧)', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      await t.pumpWidget(_harness(detail: _detail(debt: _receivable(
          subtype: ReceivableSubtypes.business,
          interestRule: InterestRule.daily))));
      await t.pumpAndSettle();

      final loanCard = find.byKey(const ValueKey('sideLoanCard'));
      Finder inLoanCard(String text) =>
          find.descendant(of: loanCard, matching: find.text(text));
      expect(inLoanCard('计息规则'), findsOneWidget);
      expect(inLoanCard('按日计息'), findsOneWidget);
      expect(
          t.getTopLeft(inLoanCard('摊还方法')).dy,
          lessThan(t.getTopLeft(inLoanCard('计息规则')).dy),
          reason: '计息规则排在摊还方法下面');
    });
  });

  // ───────────────────── F82: 全页面文字选中与复制 ─────────────────────

  testWidgets('F82 页身能拖选并复制(FR-1)', (t) async {
    t.view.physicalSize = desktop;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(_harness(detail: _detail()));
    await t.pumpAndSettle();
    await expectPageBodySelectable(t, '年利率');
  });
  // 全选:概要、信息格、统计格、收款计划、借款信息都进选区(FR-10)。头像上的
  // 首字是装饰,不在复制出来的文字里(FR-6 的第二个场景);标题旁的徽章是这笔债务
  // 的类型,进复制结果(用户 2026-12-16 裁定:与列表页一致)。
  testWidgets('F82 全选:整页都进选区,头像字不在其中、徽章在(FR-10)', (t) async {
    t.view.physicalSize = desktop;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(_harness(detail: _detail()));
    await t.pumpAndSettle();
    expect(find.text('商业借款'), findsOneWidget,
        reason: '夹具前提:标题旁的徽章写着「商业借款」,别处没有单独的这段文字');

    installClipboardMock(t);
    resumeLifecycle(t);
    await selectAllAndCopy(t);

    final List<String> lines = (lastCopied ?? '').split('\n');
    expect(lines, containsAll(<String>[
      '年利率\t月供',
      '8.00%\t¥8,333.33',
      '借出本金\t已收合计\t待收合计\t累计利息收入\t逾期应收',
      '¥100,000.00\t¥17,396.00\t¥26,095.00\t¥1,279.00\t¥8,699.00',
      '期次 / 收款日\t收回本金\t利息收入\t合计\t状态\t操作\t应收账户\t—',
      '合同/借据\tBO-2026-0215.pdf',
    ]));
    // 期次的行:期次、日期、三个金额、状态。行尾还接了什么不写死:悬浮的操作簇压在
    // 哪一行上随平台变(按 Windows 平台跑时,「登记一笔收款」接在第一期那一行后面)。
    expect(copiedLineStartingWith('1\t2026-03-15'),
        startsWith('1\t2026-03-15\t¥8,032.00\t¥666.00\t¥8,698.00\t已收\t已确认'));
    expect(copiedLineStartingWith('5\t${_ymd(_e5Date)}'),
        startsWith('5\t${_ymd(_e5Date)}\t¥8,303.00\t¥395.00\t¥8,698.00\t待收\t确认收款'));
    expect(lines, isNot(contains('李')), reason: '头像上的首字不进复制');
    // 标题那一行以「李四 · 商业借款」开头(徽章接在它后面);徽章上的字自己是一格。
    expect(copiedLineStartingWith('李四 · 商业借款'), startsWith('李四 · 商业借款'));
    expect((lastCopied ?? '').split(RegExp(r'[\t\n]')), contains('商业借款'),
        reason: '徽章上的字自己是一格,进复制');
  });

  // 手机宽度是按需构建的列表:按全选之前,首屏下面的期次卡、借款信息卡还没建
  // 出来;全选期间全部建出来、都进选区(FR-10)。期次卡各占一行(FR-5);金额格里的
  // 标签与数值上下叠着,是一格(FR-6):「收回本金 ¥8,032.00」。
  testWidgets(
      'F82 手机宽度全选:期次卡各占一行,首屏下面的卡片也进选区(FR-5、FR-10)', (t) async {
    t.view.physicalSize = mobile;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(_harness(detail: _detail()));
    await t.pumpAndSettle();
    expect(find.text('第 1 期 · 2026-03-15'), findsNothing,
        reason: '夹具前提:期次卡还没建出来');
    expect(find.text('合同/借据'), findsNothing,
        reason: '夹具前提:借款信息卡还没建出来');

    installClipboardMock(t);
    resumeLifecycle(t);
    await selectAllAndCopy(t);

    final List<String> lines = (lastCopied ?? '').split('\n');
    expect(lines, containsAll(<String>[
      '第 1 期 · 2026-03-15\t已收\t收回本金 ¥8,032.00\t利息收入 ¥666.00\t合计 ¥8,698.00\t已确认',
      '第 3 期 · 2026-06-15\t逾期\t收回本金 ¥8,194.00\t利息收入 ¥505.00\t合计 ¥8,699.00\t确认收款',
      '第 5 期 · ${_ymd(_e5Date)}\t待收\t收回本金 ¥8,303.00\t利息收入 ¥395.00\t合计 ¥8,698.00\t确认收款',
      '摊还方法\t等额本息',
      '合同/借据\tBO-2026-0215.pdf',
    ]));
  });

  // 头像上的首字是装饰:拖过它,不出选区(FR-6 的第二个场景)。标题旁的徽章是
  // 这笔债务的类型:拖得出、复制得到(用户 2026-12-16 裁定,与列表页一致)。
  testWidgets('F82 头像上的首字拖不出选区,徽章拖得出(FR-6)', (t) async {
    t.view.physicalSize = desktop;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(_harness(detail: _detail()));
    await t.pumpAndSettle();
    final Finder badge = find.text('商业借款');
    expect(badge, findsOneWidget, reason: '夹具前提:徽章上的字是「商业借款」');
    final Finder letter = find.descendant(
        of: find.byKey(const ValueKey('heroAvatar')), matching: find.byType(Text));
    expect(letter, findsOneWidget, reason: '夹具前提:头像上有一个首字');

    installClipboardMock(t);
    resumeLifecycle(t);
    Future<void> dragAcross(Finder f) async {
      final Rect box = t.getRect(f);
      await dragSelectPoints(t, Offset(box.left + 1, box.center.dy),
          Offset(box.right - 1, box.center.dy));
    }

    await dragAcross(letter);
    expect(pageControllerOf(t).hasSelection, isFalse, reason: '头像上的首字不参与选字');
    await markClipboard();
    await dragAcross(badge);
    await pressCtrlC(t);
    expect(lastCopied, '商业借款', reason: '徽章上的字是债务的类型,拖选得到、复制得到');
  });

  // ───────────────── F77(9/10) 提前结清:详情页入口(镜像 debt) ─────────────────
  group('F77 提前结清', () {
    testWidgets('借出款详情页有同一枚钮;打开的对话框用收款侧的词', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      await t.pumpWidget(_harness(
        detail: _detail(),
        accounts: [_assetAccount(id: 'acct-1', name: '招商银行储蓄卡')],
      ));
      await t.pumpAndSettle();
      // 同一枚钮(secondary 末项,借出款侧没有分类条件)。
      final dock = t.widget<FloatingActionDock>(find.byType(FloatingActionDock));
      expect(dock.secondary.map((a) => a.tooltip).toList(), ['编辑', '提前结清']);
      await t.tap(find.byTooltip('提前结清'));
      await t.pumpAndSettle();
      // 对话框打开,用词是收款侧:收款账户 / 剩余应收(不是 还款账户 / 剩余本金)。
      final dialog = find.byType(EarlySettlementDialog);
      expect(dialog, findsOneWidget);
      expect(
          find.descendant(
              of: dialog, matching: find.textContaining('收款账户')),
          findsOneWidget);
      expect(
          find.descendant(
              of: dialog, matching: find.textContaining('剩余应收')),
          findsWidgets,
          reason: '标签行与「= 剩余应收 + 结清利息」公式句都含该词');
      expect(
          find.descendant(of: dialog, matching: find.textContaining('还款账户')),
          findsNothing);
      // 收尾:取消关闭 dialog。
      await t.tap(find.widgetWithText(TextButton, '取消'));
      await t.pumpAndSettle();
      await t.pump(const Duration(seconds: 4));
      await t.pumpAndSettle();
    });

    testWidgets('确认结清:发 EarlySettlementRequested;成功后提示并 bump(改账户余额)',
        (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      registerFallbackValue(DateTime(2000));
      final debtRepo = _MockDebtRepo();
      final detail = _detail(); // collection = acct-1(对话框默认选它)
      final settled = DebtDetail(
          debt: _receivable(
              remainingPrincipalCents: 0, settlementTransactionId: 'txn-settle'),
          schedule: [
            for (final e in detail.schedule)
              e.paid
                  ? e
                  : PaymentEntry(
                      id: e.id,
                      paymentDate: e.paymentDate,
                      principalCents: e.principalCents,
                      interestCents: e.interestCents,
                      totalCents: e.totalCents,
                      paid: true,
                      paidCents: e.totalCents,
                      transactionId: 'txn-settle',
                    ),
          ]);
      var gotDebtId = '';
      var gotAccount = '';
      DateTime? gotNow;
      when(() => debtRepo.settleDebt(
              debtId: any(named: 'debtId'),
              settlementDate: any(named: 'settlementDate'),
              counterAccountId: any(named: 'counterAccountId'),
              interestCents: any(named: 'interestCents'),
              now: any(named: 'now')))
          .thenAnswer((inv) async {
        gotDebtId = inv.namedArguments[#debtId] as String;
        gotAccount = inv.namedArguments[#counterAccountId] as String;
        gotNow = inv.namedArguments[#now] as DateTime?;
        return const dartz.Right('txn-settle');
      });
      // 前序测试的 tearDown 会 reset GetIt(main 里的 lazySingleton 注册随
      // 之消失)→ 缺注册时自愈补上,再取实例断言 bump。
      if (!GetIt.instance.isRegistered<DataRefreshNotifier>()) {
        GetIt.instance
            .registerLazySingleton<DataRefreshNotifier>(DataRefreshNotifier.new);
      }
      final refresh = GetIt.instance<DataRefreshNotifier>();
      final bumpBefore = refresh.value;
      await t.pumpWidget(_harness(
        detail: detail,
        detailAfterReload: settled,
        accounts: [_assetAccount(id: 'acct-1', name: '招商银行储蓄卡')],
        clock: () => DateTime.utc(2026, 7, 1),
        repo: debtRepo,
      ));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('提前结清'));
      await t.pumpAndSettle();
      // collection = acct-1 在账户列表里 → 对话框默认选中,直接确认。
      await t.tap(find.widgetWithText(ElevatedButton, '确认结清'));
      for (var i = 0; i < 20 && gotDebtId.isEmpty; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
      await t.pumpAndSettle();
      verify(() => debtRepo.settleDebt(
              debtId: any(named: 'debtId'),
              settlementDate: any(named: 'settlementDate'),
              counterAccountId: any(named: 'counterAccountId'),
              interestCents: any(named: 'interestCents'),
              now: any(named: 'now')))
          .called(1);
      expect(gotDebtId, 'r1');
      expect(gotAccount, 'acct-1');
      expect(gotNow, DateTime.utc(2026, 7, 1), reason: 'now 与对话框「今天」同值');
      // 重拉之后页面提示结清成功,并广播账户余额变化。
      expect(find.text('已结清。记错了,删除那笔结清交易就能撤销。'), findsOneWidget);
      expect(refresh.value, greaterThan(bumpBefore),
          reason: 'F77:借出款侧结清成功也要 bump(改账户余额)');
      await t.pump(const Duration(seconds: 4));
      await t.pumpAndSettle();
    });
  });
}
