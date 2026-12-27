// F76 按日计息规则 · 全链路集成测试。
//
// 与分层测试不同:这里表单页、状态层、仓库、数据源、数据库全部是交付的真实
// 实现,一层都不替换(只有远端数据源与账户仓库用替身 —— 前者在游客路由下不该
// 被碰到,每个用例结尾都验证零调用;后者只是转给真实数据源)。要钉的是几层
// 拼起来才成立的行为(spec FR-9 预览与保存一致):
//   1. 新建按日计息的贷款:预览前 5 期与保存后的期表逐位相同,合计也相同。
//   2. 编辑库里那笔微粒贷:还款日填 10、选按日计息,预览与保存后的期表相同,
//      结果就是验收数字。
//   3. 新建按日计息的借出款:预览与保存一致。
//
// 写法照 repayment_day_chain_test:凡碰真实数据库的步骤都放进 runAsync(走真实
// 时钟),状态层也在真实时钟里创建;界面的渲染与断言照常在假时钟里拨表。
//
// 预览卡只展示前 5 期,所以「预览与落库一致」比的是前 5 期;验收数字按 spec
// FR-1、FR-3、FR-10 手写(单位:分),不经被测代码推导。
import 'dart:io';

import 'package:dartz/dartz.dart' as dartz;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';

import 'package:yucai_client/account/data/account_local_ds.dart';
import 'package:yucai_client/account/domain/entities/account_entity.dart';
import 'package:yucai_client/account/domain/repositories/account_repository.dart';
import 'package:yucai_client/account/domain/value_objects.dart';
import 'package:yucai_client/core/data_refresh.dart';
import 'package:yucai_client/core/localdb/app_database.dart' as db;
import 'package:yucai_client/core/session_mode/session_mode_tracker.dart';
import 'package:yucai_client/core/widgets/amortization_preview.dart';
import 'package:yucai_client/currency/presentation/bloc/currency_bloc.dart';
import 'package:yucai_client/currency/presentation/bloc/currency_state.dart';
import 'package:yucai_client/debt/data/debt_local_ds.dart';
import 'package:yucai_client/debt/data/debt_remote_ds.dart';
import 'package:yucai_client/debt/data/debt_repository_impl.dart';
import 'package:yucai_client/debt/domain/entities/debt_entity.dart';
import 'package:yucai_client/debt/domain/interest_rule.dart';
import 'package:yucai_client/debt/domain/value_objects.dart';
import 'package:yucai_client/debt/presentation/bloc/debt_bloc.dart';
import 'package:yucai_client/debt/presentation/pages/debt_form_page.dart';
import 'package:yucai_client/debt/presentation/pages/receivable_form_page.dart';
import 'package:yucai_client/transaction/data/balance_updater.dart';
import 'package:yucai_client/transaction/data/transaction_local_ds.dart';

class _MockRemote extends Mock implements DebtRemoteDataSource {}

class _MockAccountRepo extends Mock implements AccountRepository {}

class _FakeCurrencyBloc extends Fake implements CurrencyBloc {
  @override
  CurrencyState get state => const CurrencyState();
  @override
  Stream<CurrencyState> get stream => Stream.value(const CurrencyState());
}

/// 一期的(本金, 利息, 应还),单位分。
typedef Amounts = (int principal, int interest, int total);

Amounts amounts(PaymentEntry e) =>
    (e.principalCents, e.interestCents, e.totalCents);

String iso(PaymentEntry e) =>
    e.paymentDate.toIso8601String().substring(0, 10);

/// 元 → 分。
int cents(double yuan) => (yuan * 100).round();

/// 真实数据库上的读写:放进 runAsync,走真实时钟。
Future<T> io<T>(WidgetTester t, Future<T> Function() body) async {
  final result = await t.runAsync(body);
  return result as T;
}

/// 一套真实实现:文件库 → 数据源 → 仓库。只有远端数据源是替身。
class Rig {
  Rig(this.file) {
    open();
  }

  final File file;
  late db.AppDatabase database;
  late DebtLocalDataSource debts;
  late final _MockRemote _remote;
  late DebtRepositoryImpl repo;

  /// 远端数据源替身(给用例结尾的零调用验证用)。
  Mock get remote => _remote;

  void open() {
    database = db.AppDatabase(NativeDatabase(file));
    debts = DebtLocalDataSource(database,
        TransactionLocalDataSource(database, BalanceLocalUpdater(database)));
    _remote = _MockRemote();
    // 游客模式(数据走本地),与用户日常使用的模式一致。
    repo =
        DebtRepositoryImpl(_remote, debts, SessionModeTracker()..isGuest = true);
  }

  Future<int> interestRuleInDb(String id) async =>
      (await database.debtDao.getDebtById(id))!.interestRule;
}

/// 四个账户:应收户、借出来源户、贷款户、现金户。
typedef Accounts = ({Account recv, Account src, Account loan, Account cash});

Future<Accounts> seedAccounts(Rig rig) async {
  final accounts = AccountLocalDataSource(rig.database);
  Future<Account> add(
          String name, AccountType type, AccountCategory cat,
          {int balance = 0}) async =>
      accounts.create(CreateAccountParams(
        name: name,
        accountType: type,
        category: cat,
        currencyCode: 'CNY',
        initialBalanceCents: balance,
        ownership: Ownership.personal,
      ));
  return (
    recv: await add('应收账款', AccountType.asset, AccountCategory.otherAsset),
    src: await add('储蓄卡', AccountType.asset, AccountCategory.savings,
        balance: 1000000),
    loan: await add('贷款户', AccountType.liability, AccountCategory.loan),
    cash: await add('现金', AccountType.asset, AccountCategory.savings,
        balance: 1000000),
  );
}

/// 账户仓库替身:列表转给真实数据源(表单的账户下拉用)。
AccountRepository accountRepoOf(Rig rig) {
  final repo = _MockAccountRepo();
  final ds = AccountLocalDataSource(rig.database);
  when(() => repo.list())
      .thenAnswer((_) async => dartz.Right(await ds.list()));
  return repo;
}

/// 库里那笔按期建的微粒贷:起始 2026-12-05、到期 2028-12-05、¥10,000、24 期、
/// 等额本息、年利率 14.4%(与用户真实的那笔同形)。
Future<Debt> seedWeidai(Rig rig, Account loan) => rig.debts.create(
      accountId: loan.id,
      counterparty: '微粒贷',
      interestRate: 0.144,
      amortizationIndex: 0,
      startDate: DateTime.utc(2026, 12, 5),
      dueDate: DateTime.utc(2028, 12, 5),
      totalPrincipalCents: 1000000,
      type: DebtType.borrowedIn,
      subtype: DebtSubtypes.creditLoan,
      restructureOnly: true,
    );

const desktop = Size(1400, 900);
final dayField = find.byKey(const ValueKey('repaymentDayField'));
final dailyCard = find.byKey(const ValueKey('interestRule-daily'));
final submit = find.byKey(const ValueKey('submitButton'));

Future<void> typeDay(WidgetTester t, String text) async {
  await t.enterText(dayField, text);
  await t.pumpAndSettle();
}

/// 预览卡当前的数据(单位:元)。
AmortizationPreviewData previewOf(WidgetTester t) => t
    .widget<AmortizationPreview>(find.byType(AmortizationPreview))
    .preview!;

/// 预览卡里展示的各行(本金、利息、应还),单位分。
List<Amounts> previewRows(WidgetTester t) => [
      for (final r in previewOf(t).rows)
        (cents(r.principal), cents(r.interest),
            cents(r.principal) + cents(r.interest)),
    ];

/// 滚动目标到视口中部(借款表单:SingleChildScrollView,直接位移 scroll position)。
Future<void> scrollTo(WidgetTester t, Finder f) async {
  if (FocusManager.instance.primaryFocus != null) {
    FocusManager.instance.primaryFocus!.unfocus();
    await t.pumpAndSettle();
  }
  final render = t.renderObject<RenderBox>(f);
  final vp = t.view.physicalSize / t.view.devicePixelRatio;
  final top = render.localToGlobal(Offset.zero).dy;
  final bottom = top + render.size.height;
  if (top >= 0 && bottom <= vp.height) return;
  final delta = (top + bottom) / 2 - vp.height / 2;
  if (delta.abs() < 1) return;
  final state = t.state<ScrollableState>(find.byType(Scrollable).first);
  final pos = state.position;
  await pos.moveTo(
      (pos.pixels + delta).clamp(pos.minScrollExtent, pos.maxScrollExtent));
  await t.pumpAndSettle();
}

/// 展开借款表单的段③高级(默认折叠;幂等)。
Future<void> openAdvanced(WidgetTester t) async {
  if (find.byKey(const ValueKey('advancedHintOpen')).evaluate().isNotEmpty) {
    return;
  }
  await scrollTo(t, find.byKey(const ValueKey('advancedFoldToggle')));
  await t.tap(find.byKey(const ValueKey('advancedFoldToggle')));
  await t.pumpAndSettle();
}

void registerAccountRepo(AccountRepository accountRepo) {
  if (GetIt.instance.isRegistered<AccountRepository>()) {
    GetIt.instance.unregister<AccountRepository>();
  }
  GetIt.instance.registerSingleton<AccountRepository>(accountRepo);
}

/// 起一张借款表单:新建时预置起始 2026-12-05、到期 2028-12-05、贷款户与到账卡;
/// 传入 [existing] 即编辑态。
Future<void> pumpDebtForm(WidgetTester t, DebtBloc bloc,
    AccountRepository accountRepo, Accounts ac,
    {Debt? existing}) async {
  t.view.physicalSize = desktop;
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.resetPhysicalSize);
  registerAccountRepo(accountRepo);
  await t.pumpWidget(MaterialApp(
    key: UniqueKey(),
    home: MultiBlocProvider(
      providers: [
        BlocProvider<DebtBloc>.value(value: bloc),
        BlocProvider<CurrencyBloc>.value(value: _FakeCurrencyBloc()),
      ],
      child: DebtFormPage(
        existing: existing,
        initialStartDate: DateTime(2026, 12, 5),
        initialDueDate: DateTime(2028, 12, 5),
        initialAccountId: ac.loan.id,
        initialDisbursementAccountId: ac.cash.id,
      ),
    ),
  ));
  await t.pumpAndSettle();
}

/// 起一张借出款表单:新建时预置借出日 2026-12-05、到期日 2028-12-05、应收户与
/// 来源户。
Future<void> pumpReceivable(WidgetTester t, DebtBloc bloc,
    AccountRepository accountRepo, Accounts ac) async {
  t.view.physicalSize = desktop;
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.resetPhysicalSize);
  registerAccountRepo(accountRepo);
  await t.pumpWidget(MaterialApp(
    key: UniqueKey(),
    home: MultiBlocProvider(
      providers: [
        BlocProvider<DebtBloc>.value(value: bloc),
        BlocProvider<CurrencyBloc>.value(value: _FakeCurrencyBloc()),
      ],
      child: ReceivableFormPage(
        initialStartDate: DateTime(2026, 12, 5),
        initialDueDate: DateTime(2028, 12, 5),
        initialAccountId: ac.recv.id,
        initialSourceAccountId: ac.src.id,
      ),
    ),
  ));
  await t.pumpAndSettle();
}

/// 填全新建表单的其余必填项:债权方 / 债务人、本金 10000、年利率 14.4。
Future<void> fillBasics(WidgetTester t, String counterparty) async {
  await t.enterText(
      find.byKey(const ValueKey('counterpartyField')), counterparty);
  await t.enterText(find.byKey(const ValueKey('principalField')), '10000');
  await t.enterText(find.byKey(const ValueKey('rateField')), '14.4');
  await t.pumpAndSettle();
}

/// 保存:调用保存按钮的回调(与点按同一个入口),等状态层与数据层在真实时钟里
/// 跑完,再拨表让界面跟上。
Future<void> submitForm(WidgetTester t) async {
  await t.ensureVisible(submit);
  await t.pumpAndSettle();
  final onPressed = t.widget<FilledButton>(submit).onPressed;
  expect(onPressed, isNotNull, reason: '保存按钮应当可用');
  await t.runAsync(() async {
    onPressed!();
    await Future<void>.delayed(const Duration(milliseconds: 600));
  });
  await t.pumpAndSettle();
}

/// 保存后库里那笔指定方向的债务(新建用例里库里只有这一笔该方向的)。
Future<DebtDetail> savedDebt(
        WidgetTester t, Rig rig, DebtType type) =>
    io(t, () async {
      final created =
          (await rig.debts.list()).singleWhere((d) => d.type == type);
      return rig.debts.get(created.id);
    });

/// 预览里展示的前几行与落库期表的前几期逐位相同(FR-9)。
void expectPreviewMatchesSchedule(List<Amounts> preview, DebtDetail saved) {
  expect(preview, isNotEmpty);
  for (var i = 0; i < preview.length; i++) {
    expect(preview[i], amounts(saved.schedule[i]),
        reason: '第 ${i + 1} 期:预览与保存后的期表应当相同');
  }
}

void main() {
  final getIt = GetIt.instance;

  late Directory dir;
  late Rig rig;
  late Accounts ac;
  late AccountRepository accountRepo;
  late DebtBloc bloc;

  setUp(() async {
    await getIt.reset();
    getIt.registerLazySingleton<DataRefreshNotifier>(DataRefreshNotifier.new);
    dir = await Directory.systemTemp.createTemp('yucai_f76_chain');
    rig = Rig(File('${dir.path}/yucai.db'));
    ac = await seedAccounts(rig);
    accountRepo = accountRepoOf(rig);
  });

  tearDown(() async {
    await bloc.close();
    await rig.database.close();
    dir.deleteSync(recursive: true);
    await getIt.reset();
  });

  /// 在真实时钟里建状态层(事件处理跟着创建时的时钟走)。
  Future<DebtBloc> newBloc(WidgetTester t) =>
      io(t, () async => DebtBloc(rig.repo));

  testWidgets('新建按日计息的贷款:预览前 5 期与保存后的期表逐位相同,合计也相同(FR-9)',
      (t) async {
    bloc = await newBloc(t);
    await pumpDebtForm(t, bloc, accountRepo, ac);
    await openAdvanced(t);
    await fillBasics(t, '微粒贷');
    await typeDay(t, '10');
    await scrollTo(t, dailyCard);
    await t.tap(dailyCard);
    await t.pumpAndSettle();

    final preview = previewRows(t);
    expect(preview.first, (34376, 14000, 48376));
    final previewData = previewOf(t);
    expect(cents(previewData.headlineAmount), 48376);
    expect(previewData.totalInterest, moreOrLessEquals(1610.35));
    expect(previewData.totalPayment, moreOrLessEquals(11610.35));

    await submitForm(t);

    final saved = await savedDebt(t, rig, DebtType.borrowedIn);
    expectPreviewMatchesSchedule(preview, saved);
    expect(saved.schedule, hasLength(24));
    expect(iso(saved.schedule.first), '2027-01-10');
    expect(amounts(saved.schedule.last), (47813, 574, 48387));
    expect(saved.schedule.fold(0, (a, e) => a + e.interestCents), 161035);
    expect(saved.debt.interestRule, InterestRule.daily);
    expect(await io(t, () => rig.interestRuleInDb(saved.debt.id)), 1);
    verifyZeroInteractions(rig.remote);
  });

  testWidgets('编辑库里那笔微粒贷:还款日填 10、选按日计息,预览与保存后的期表相同,结果就是验收数字',
      (t) async {
    final seeded = await io(t, () async =>
        rig.debts.get((await seedWeidai(rig, ac.loan)).id));
    expect(amounts(seeded.schedule.first), (36202, 12000, 48202),
        reason: '前置:库里这笔是按期建的');
    expect(seeded.debt.interestRule, InterestRule.period);

    bloc = await newBloc(t);
    await pumpDebtForm(t, bloc, accountRepo, ac, existing: seeded.debt);
    await typeDay(t, '10');
    await openAdvanced(t);
    await scrollTo(t, dailyCard);
    await t.tap(dailyCard);
    await t.pumpAndSettle();

    final preview = previewRows(t);
    expect(preview.first, (34376, 14000, 48376));

    await submitForm(t);

    final after = await io(t, () => rig.debts.get(seeded.debt.id));
    expectPreviewMatchesSchedule(preview, after);
    expect(after.schedule, hasLength(24));
    expect(amounts(after.schedule.first), (34376, 14000, 48376));
    expect(iso(after.schedule.last), '2028-12-10');
    expect(amounts(after.schedule.last), (47813, 574, 48387));
    expect(after.debt.interestRule, InterestRule.daily);
    expect(await io(t, () => rig.interestRuleInDb(seeded.debt.id)), 1);
    expect(await io(t, () async =>
        (await rig.database.debtDao.getDebtById(seeded.debt.id))!.billingDay), 10);
    verifyZeroInteractions(rig.remote);
  });

  testWidgets('新建按日计息的借出款(U-3):预览与保存一致', (t) async {
    bloc = await newBloc(t);
    await pumpReceivable(t, bloc, accountRepo, ac);
    await fillBasics(t, '王五');
    await typeDay(t, '10');
    await t.ensureVisible(dailyCard);
    await t.pumpAndSettle();
    await t.tap(dailyCard);
    await t.pumpAndSettle();

    final preview = previewRows(t);
    expect(preview.first, (34376, 14000, 48376));

    await submitForm(t);

    final saved = await savedDebt(t, rig, DebtType.borrowedOut);
    expectPreviewMatchesSchedule(preview, saved);
    expect(saved.schedule, hasLength(24));
    expect(amounts(saved.schedule.last), (47813, 574, 48387));
    expect(saved.debt.interestRule, InterestRule.daily);
    expect(await io(t, () => rig.interestRuleInDb(saved.debt.id)), 1);
    verifyZeroInteractions(rig.remote);
  });
}
