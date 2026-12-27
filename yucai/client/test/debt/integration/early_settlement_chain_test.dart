// F77 提前结清 · 全链路集成测试(任务 10)。
//
// 与分层测试不同:详情页(点圆钮、对话框)、状态层、仓库、数据源、数据库
// 文件全部是交付的真实实现,一层都不替换(只有远端数据源与账户仓库用替身
// —— 前者在游客路由下不该被碰到,每个用例结尾验证零调用;后者只是转给
// 真实数据源)。要钉的是几层拼起来才成立的行为:
//   1. 微粒贷还了一期后从详情页结清(U-1):对话框数字 → 提示与结清后的
//      页面 → 关库重开仍在 → 用真的交易仓库删除结清交易撤销(U-7)→
//      再关库重开 → 重摆页面回到结清前(期次快照逐位相同)。
//   2. 借出款提前收回(U-6):同一对话框在收款语义下的数字、收款侧用词
//      (「比原计划少收」)与两个账户的本息合记。
//   3. 本机备份往返(FR-13):结清之后的库导出 → 空库导入,债务(含结清
//      交易 id)、结清交易(含分录)、每个期次的已还金额和交易关联逐位
//      相同;导入后按结清交易 id 反查得到那笔债务。
//
// 写法说明(照 repayment_day_chain_test.dart):组件测试跑在假时钟上,而
// 数据层写库走数据库事务,事务收尾会排一个零延迟定时器去刷新表监听 ——
// 假时钟下不拨表就永远不触发。所以凡碰真实数据库的步骤都放进 runAsync
// (走真实时钟),状态层也在真实时钟里创建(它的事件处理跟着创建时的时钟
// 走);界面的渲染与断言照常在假时钟里拨表。「今天」经两个详情页构造
// 函数的 clock 参数注入(2027-02-05 / 2027-01-10),对话框里的数字固定,
// 不随运行当天变化。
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
import 'package:yucai_client/backup/data/archive_importer.dart';
import 'package:yucai_client/backup/data/local_snapshot_exporter.dart';
import 'package:yucai_client/core/data_refresh.dart';
import 'package:yucai_client/core/error/failures.dart';
import 'package:yucai_client/core/localdb/app_database.dart' as db;
import 'package:yucai_client/core/session_mode/session_mode_tracker.dart';
import 'package:yucai_client/currency/presentation/bloc/currency_bloc.dart';
import 'package:yucai_client/currency/presentation/bloc/currency_state.dart';
import 'package:yucai_client/debt/data/debt_local_ds.dart';
import 'package:yucai_client/debt/data/debt_remote_ds.dart';
import 'package:yucai_client/debt/data/debt_repository_impl.dart';
import 'package:yucai_client/debt/data/settlement_revoker.dart';
import 'package:yucai_client/debt/domain/early_settlement.dart';
import 'package:yucai_client/debt/domain/entities/debt_entity.dart';
import 'package:yucai_client/debt/domain/interest_rule.dart';
import 'package:yucai_client/debt/domain/value_objects.dart';
import 'package:yucai_client/debt/presentation/bloc/debt_bloc.dart';
import 'package:yucai_client/debt/presentation/pages/debt_detail_page.dart';
import 'package:yucai_client/debt/presentation/pages/receivable_detail_page.dart';
import 'package:yucai_client/transaction/data/balance_updater.dart';
import 'package:yucai_client/transaction/data/transaction_local_ds.dart';
import 'package:yucai_client/transaction/data/transaction_remote_ds.dart';
import 'package:yucai_client/transaction/data/transaction_repository_impl.dart';

class _MockRemote extends Mock implements DebtRemoteDataSource {}

class _MockTxnRemote extends Mock implements TransactionRemoteDataSource {}

class _MockAccountRepo extends Mock implements AccountRepository {}

class _FakeCurrencyBloc extends Fake implements CurrencyBloc {
  @override
  CurrencyState get state => const CurrencyState();
  @override
  Stream<CurrencyState> get stream => Stream.value(const CurrencyState());
}

/// 真实数据库上的读写:放进 runAsync,走真实时钟。
Future<T> io<T>(WidgetTester t, Future<T> Function() body) async {
  final result = await t.runAsync(body);
  return result as T;
}

/// 解包仓库的 Either:失败即抛(带失败类型),拿到右值。
T unwrap<T>(dartz.Either<Failure, T> r) =>
    r.fold((f) => throw StateError('仓库调用失败: ${f.runtimeType}'), (v) => v);

/// 一套真实实现:文件库 → 数据源 → 仓库。只有两个远端数据源是替身(游客
/// 路由下不该被碰到,用例结尾验证零调用)。结清事务不靠回看,但「关库重开
/// 后删除结清交易」靠它:债务与交易两个数据源都带上
/// SettlementRemovalListener;交易仓库再带上 SettlementLinkLookup(登录
/// 在线撤销的回看口,本文件只做游客路由)。
class Rig {
  Rig(this.file) {
    _remote = _MockRemote();
    _txnRemote = _MockTxnRemote();
    open();
  }

  final File file;
  late db.AppDatabase database;
  late DebtLocalDataSource debts;
  late final _MockRemote _remote;
  late final _MockTxnRemote _txnRemote;

  /// 债务远端数据源替身(给用例结尾的零调用验证用)。
  Mock get remote => _remote;

  /// 交易远端数据源替身(同上)。
  Mock get txnRemote => _txnRemote;
  late DebtRepositoryImpl repo;
  late TransactionRepositoryImpl txnRepo;

  void open() {
    database = db.AppDatabase(NativeDatabase(file));
    final txns = TransactionLocalDataSource(
      database,
      BalanceLocalUpdater(database),
      removalListener: SettlementRemovalListener(database),
    );
    debts = DebtLocalDataSource(database, txns);
    // 游客模式(数据走本地),与用户日常使用的模式一致。
    repo = DebtRepositoryImpl(
      _remote,
      debts,
      SessionModeTracker()..isGuest = true,
    );
    txnRepo = TransactionRepositoryImpl(
      _txnRemote,
      TransactionLocalDataSource(
        database,
        BalanceLocalUpdater(database),
        removalListener: SettlementRemovalListener(database),
      ),
      SessionModeTracker()..isGuest = true,
      null,
      SettlementLinkLookup(database),
    );
  }

  /// 关库再开:模拟关闭应用后重新打开(替身保持同一个,零调用验证贯穿
  /// 整个用例)。
  void reopenSync() => open();

  Future<int> balance(String accountId) async =>
      (await database.accountDao.getAccountById(
        accountId,
      ))!.currentBalanceCents;
}

/// 四个账户:储蓄卡(还款账户)、应收账款(借出款户)、贷款户(负债)、
/// 收款卡(借出款结清的收款账户)。储蓄卡初始 1048376 与收款卡初始
/// 10500000 照 debt_early_settlement_test 的夹具(规格 FR-5 / FR-6 的
/// 场景前提倒推)。
typedef Accounts = ({
  Account cash,
  Account lent,
  Account loan,
  Account recvCard,
});

Future<Accounts> seedAccounts(Rig rig) async {
  final accounts = AccountLocalDataSource(rig.database);
  Future<Account> add(
    String name,
    AccountType type,
    AccountCategory cat, {
    int balance = 0,
  }) async => accounts.create(
    CreateAccountParams(
      name: name,
      accountType: type,
      category: cat,
      currencyCode: 'CNY',
      initialBalanceCents: balance,
      ownership: Ownership.personal,
    ),
  );
  return (
    cash: await add(
      '储蓄卡',
      AccountType.asset,
      AccountCategory.savings,
      balance: 1048376,
    ),
    lent: await add('应收账款', AccountType.asset, AccountCategory.otherAsset),
    loan: await add(
      '贷款户',
      AccountType.liability,
      AccountCategory.otherLiability,
    ),
    recvCard: await add(
      '收款卡',
      AccountType.asset,
      AccountCategory.savings,
      balance: 10500000,
    ),
  );
}

/// 账户仓库替身:列表转给真实数据源(详情页的账户下拉用)。
AccountRepository accountRepoOf(Rig rig) {
  final repo = _MockAccountRepo();
  final ds = AccountLocalDataSource(rig.database);
  when(() => repo.list()).thenAnswer((_) async => dartz.Right(await ds.list()));
  return repo;
}

/// 期次行快照:id、日期、三项金额、已还标记、已还金额、交易关联
/// (撤销后要与结清前逐位相同)。
List<(String, String, int, int, int, bool, int, String)> rowsOf(
  DebtDetail detail,
) => [
  for (final e in detail.schedule)
    (
      e.id,
      e.paymentDate.toIso8601String(),
      e.principalCents,
      e.interestCents,
      e.totalCents,
      e.paid,
      e.paidCents,
      e.transactionId,
    ),
].toList();

/// 宽视口(> 720 走表布局;窄屏卡片布局另由页面测试覆盖)。
const desktop = Size(1400, 900);

/// 起借款详情页:真 bloc + 真仓库,bloc 在真实时钟里创建(事件处理跟着
/// 创建时的时钟走);页面加载要读真库,先在真实时钟里等读完成再拨表。
Future<DebtBloc> pumpDebtDetail(
  WidgetTester t,
  Rig rig,
  String id,
  DateTime Function() clock,
) async {
  final bloc = await io(t, () async => DebtBloc(rig.repo));
  t.view.physicalSize = desktop;
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.resetPhysicalSize);
  if (GetIt.instance.isRegistered<AccountRepository>()) {
    GetIt.instance.unregister<AccountRepository>();
  }
  GetIt.instance.registerSingleton<AccountRepository>(accountRepoOf(rig));
  await t.pumpWidget(
    MaterialApp(
      key: UniqueKey(),
      home: MultiBlocProvider(
        providers: [
          BlocProvider<DebtBloc>.value(value: bloc),
          BlocProvider<CurrencyBloc>.value(value: _FakeCurrencyBloc()),
        ],
        child: DebtDetailPage(id: id, clock: clock),
      ),
    ),
  );
  await io(t, () => Future<void>.delayed(const Duration(milliseconds: 400)));
  await t.pumpAndSettle();
  return bloc;
}

/// 起借出款详情页(同上)。
Future<DebtBloc> pumpReceivableDetail(
  WidgetTester t,
  Rig rig,
  String id,
  DateTime Function() clock,
) async {
  final bloc = await io(t, () async => DebtBloc(rig.repo));
  t.view.physicalSize = desktop;
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.resetPhysicalSize);
  if (GetIt.instance.isRegistered<AccountRepository>()) {
    GetIt.instance.unregister<AccountRepository>();
  }
  GetIt.instance.registerSingleton<AccountRepository>(accountRepoOf(rig));
  await t.pumpWidget(
    MaterialApp(
      key: UniqueKey(),
      home: MultiBlocProvider(
        providers: [
          BlocProvider<DebtBloc>.value(value: bloc),
          BlocProvider<CurrencyBloc>.value(value: _FakeCurrencyBloc()),
        ],
        child: ReceivableDetailPage(id: id, clock: clock),
      ),
    ),
  );
  await io(t, () => Future<void>.delayed(const Duration(milliseconds: 400)));
  await t.pumpAndSettle();
  return bloc;
}

/// 界面动作触发真实写库后:在真实时钟里等状态层与数据层跑完,再拨表让
/// 界面跟上(照 repayment_day_chain_test 的 submitForm 写法)。
Future<void> settleRealClock(WidgetTester t) async {
  await io(t, () => Future<void>.delayed(const Duration(milliseconds: 600)));
  await t.pumpAndSettle();
}

/// AppToast 的 Timer 推进掉,避免 teardown 报 timersPending。
Future<void> drainToast(WidgetTester t) async {
  await t.pump(const Duration(seconds: 4));
  await t.pumpAndSettle();
}

void main() {
  final getIt = GetIt.instance;

  late Directory dir;
  late Rig rig;
  late Accounts ac;
  final blocs = <DebtBloc>[];

  setUp(() async {
    await getIt.reset();
    getIt.registerLazySingleton<DataRefreshNotifier>(DataRefreshNotifier.new);
    dir = await Directory.systemTemp.createTemp('yucai_f77_chain');
    rig = Rig(File('${dir.path}/yucai.db'));
    ac = await seedAccounts(rig);
  });

  tearDown(() async {
    for (final b in blocs) {
      await b.close();
    }
    blocs.clear();
    await rig.database.close();
    dir.deleteSync(recursive: true);
    await getIt.reset();
  });

  testWidgets('微粒贷还了一期后结清,再删除结清交易(U-1、U-7)', (t) async {
    DateTime today() => DateTime.utc(2027, 2, 5);

    // (a) 真库真仓库:建贷(本金到账,储蓄卡 +1000000)、还第 1 期 48376;
    // 结清前储蓄卡 2000000、贷款户 965624;记下 23 个未还期次的快照。
    final debtId = await io(t, () async {
      final created = unwrap(
        await rig.repo.create(
          accountId: ac.loan.id,
          counterparty: '微粒贷',
          interestRate: 0.144,
          amortizationIndex: 0,
          startDate: DateTime.utc(2026, 12, 5),
          dueDate: DateTime.utc(2028, 12, 10),
          totalPrincipalCents: 1000000,
          type: DebtType.borrowedIn,
          sourceAccountId: ac.cash.id,
          billingDay: 10,
          interestRule: InterestRule.daily,
        ),
      );
      final first = unwrap(await rig.repo.get(created.id)).schedule.first;
      unwrap(
        await rig.repo.recordPayment(
          debtId: created.id,
          scheduleEntryId: first.id,
          fromAccountId: ac.cash.id,
        ),
      );
      return created.id;
    });
    final before = await io(t, () async {
      expect(await rig.balance(ac.cash.id), 2000000);
      expect(await rig.balance(ac.loan.id), 965624);
      return rowsOf(unwrap(await rig.repo.get(debtId)));
    });
    expect(before, hasLength(24));
    expect(before.where((r) => !r.$6), hasLength(23));

    // (b) 摆借款详情页:没结清过,悬浮簇有「提前结清」。
    var bloc = await pumpDebtDetail(t, rig, debtId, today);
    blocs.add(bloc);
    expect(find.text('已结清 ✓'), findsNothing);
    expect(find.byTooltip('提前结清'), findsOneWidget);

    // (c) 点圆钮 → 对话框数字固定(利息 100.42、结清金额 9,756.66)→
    // 选中储蓄卡 → 确认结清 → 提示「已结清。…」,页面有「已结清 ✓」、
    // 「比原计划少付 1,369.93」、「结清」小标签,悬浮簇没有「提前结清」。
    await t.tap(find.byTooltip('提前结清'));
    await t.pumpAndSettle();
    expect(find.text('100.42'), findsOneWidget);
    expect(find.textContaining('9,756.66'), findsOneWidget);
    await t.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(DropdownButtonFormField<String>),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.textContaining('储蓄卡').last);
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(ElevatedButton, '确认结清'));
    await settleRealClock(t);
    expect(find.text('已结清。记错了,删除那笔结清交易就能撤销。'), findsOneWidget);
    await drainToast(t);
    expect(find.text('已结清 ✓'), findsOneWidget);
    expect(find.textContaining('比原计划少付 1,369.93'), findsOneWidget);
    expect(find.text('结清'), findsWidgets);
    expect(find.byTooltip('提前结清'), findsNothing);

    // (d) 关库重开再读:标记非空、24 期全已还、第 2 期实还 46444、各期
    // 实还之和 1024042、少付利息 136993、结清交易还在。
    final settled = await io(t, () async {
      await bloc.close();
      blocs.remove(bloc);
      await rig.database.close();
      rig.reopenSync();
      final detail = (await rig.repo.get(
        debtId,
      )).fold<DebtDetail?>((_) => null, (d) => d)!;
      return detail;
    });
    final txnId = settled.debt.settlementTransactionId;
    expect(txnId, isNotNull);
    expect(settled.schedule.where((e) => e.paid), hasLength(24));
    expect(settled.schedule[1].paidCents, 46444);
    expect(
      settled.schedule.fold<int>(0, (sum, e) => sum + e.paidCents),
      1024042,
    );
    expect(
      savedInterestCents(
        schedule: settled.schedule,
        settlementTransactionId: txnId,
        settled: true,
      ),
      136993,
    );
    final settleTxn = await io(
      t,
      () => TransactionLocalDataSource(
        rig.database,
        BalanceLocalUpdater(rig.database),
      ).getById(txnId!),
    );
    expect(
      (settleTxn.description, settleTxn.totalDebitCents),
      ('提前结清 微粒贷', 975666),
    );

    // (e) 用真的交易仓库删除这笔结清交易:Right、两个账户复原、债务行的
    // 结清标记为空、23 个未还期次与 (a) 记下的逐项相同。
    final deleteResult = await io(t, () => rig.txnRepo.delete(txnId!));
    expect(deleteResult.isRight(), isTrue, reason: '删除结清交易应返回 Right');
    final afterRevoke = await io(
      t,
      () async =>
          (await rig.repo.get(debtId)).fold<DebtDetail?>((_) => null, (d) => d),
    );
    expect(afterRevoke!.debt.settlementTransactionId, isNull);
    expect(rowsOf(afterRevoke), before);
    expect(await io(t, () => rig.balance(ac.cash.id)), 2000000);
    expect(await io(t, () => rig.balance(ac.loan.id)), 965624);

    // (f) 再关库重开读一次,结果不变。
    final reopened = await io(t, () async {
      await rig.database.close();
      rig.reopenSync();
      return (await rig.repo.get(
        debtId,
      )).fold<DebtDetail?>((_) => null, (d) => d);
    });
    expect(reopened!.debt.settlementTransactionId, isNull);
    expect(rowsOf(reopened), before);

    // (g) 重摆详情页:没有「已结清 ✓」、没有「结清」小标签、没有「比原
    // 计划少付」,悬浮簇又有「提前结清」。
    await t.pumpWidget(const SizedBox.shrink());
    await t.pump();
    bloc = await pumpDebtDetail(t, rig, debtId, today);
    blocs.add(bloc);
    expect(find.text('已结清 ✓'), findsNothing);
    expect(find.text('结清'), findsNothing);
    expect(find.textContaining('比原计划少付'), findsNothing);
    expect(find.byTooltip('提前结清'), findsOneWidget);

    verifyZeroInteractions(rig.remote);
    verifyZeroInteractions(rig.txnRemote);
  });

  testWidgets('借出款提前收回(U-6)', (t) async {
    DateTime today() => DateTime.utc(2027, 1, 10);

    // 真库真仓库:借出 100000(收款卡转出)、两个半年期;结清前收款卡
    // 500000、借出款户 10000000。
    final debtId = await io(t, () async {
      final created = unwrap(
        await rig.repo.create(
          accountId: ac.lent.id,
          counterparty: '王五',
          interestRate: 0.05,
          amortizationIndex: 0,
          startDate: DateTime.utc(2026, 8, 21),
          dueDate: DateTime.utc(2027, 8, 21),
          totalPrincipalCents: 10000000,
          type: DebtType.borrowedOut,
          subtype: ReceivableSubtypes.business,
          interval: 6,
          termPeriods: 2,
          billingDay: 0,
          sourceAccountId: ac.recvCard.id,
          collectionAccountId: ac.recvCard.id,
        ),
      );
      return created.id;
    });
    await io(t, () async {
      expect(await rig.balance(ac.recvCard.id), 500000);
      expect(await rig.balance(ac.lent.id), 10000000);
    });

    // 摆借出款详情页 → 结清:对话框数字(利息 1958.33、结清金额
    // 101,958.33)→ 收款卡已按债务配置预选 → 确认结清。
    var bloc = await pumpReceivableDetail(t, rig, debtId, today);
    blocs.add(bloc);
    expect(find.text('已结清 ✓'), findsNothing);
    expect(find.byTooltip('提前结清'), findsOneWidget);
    await t.tap(find.byTooltip('提前结清'));
    await t.pumpAndSettle();
    expect(find.text('1958.33'), findsOneWidget);
    expect(find.textContaining('101,958.33'), findsOneWidget);
    // 回款账户按债务配置预选(裁定 8):下拉框已显示收款卡。
    expect(
      find.descendant(
        of: find.byType(DropdownButtonFormField<String>),
        matching: find.textContaining('收款卡'),
      ),
      findsOneWidget,
    );
    await t.tap(find.widgetWithText(ElevatedButton, '确认结清'));
    await settleRealClock(t);
    expect(find.text('已结清。记错了,删除那笔结清交易就能撤销。'), findsOneWidget);
    await drainToast(t);
    // 借出侧的结清显示:hero 徽标与收款侧用词「比原计划少收」。
    expect(find.text('已结清 ✓'), findsOneWidget);
    expect(find.textContaining('比原计划少收'), findsOneWidget);
    expect(find.text('结清'), findsWidgets);
    expect(find.byTooltip('提前结清'), findsNothing);

    // 关库重开再读:两期全已还、第 1 期实还 = 本金 + 摊到的尾段利息、
    // 收款卡 10695833、借出款户只减本金 0、利息 195833 进「利息收入」
    // (F86)、结清交易三条分录合计 10195833。期表金额由等额本息引擎算
    // (手推:每期还款 5188272,第 1 期利息 250000 → 本金 4938272;末期本金
    // 5061728):结清利息 195833 按 ADR-4 全摊给第一个未到期的期次。
    final settled = await io(t, () async {
      await bloc.close();
      blocs.remove(bloc);
      await rig.database.close();
      rig.reopenSync();
      return (await rig.repo.get(
        debtId,
      )).fold<DebtDetail?>((_) => null, (d) => d);
    });
    final txnId = settled!.debt.settlementTransactionId;
    expect(txnId, isNotNull);
    expect(settled.schedule.where((e) => e.paid), hasLength(2));
    expect(settled.schedule[0].paidCents, 5134105); // 4938272 + 195833
    expect(settled.schedule[1].paidCents, 5061728);
    expect(
      settled.schedule.fold<int>(0, (sum, e) => sum + e.paidCents),
      10195833,
    );
    expect(await io(t, () => rig.balance(ac.recvCard.id)), 10695833);
    expect(await io(t, () => rig.balance(ac.lent.id)), 0);
    final interestId = (await io(
      t,
      () => rig.database.accountDao.getAllAccounts(),
    ))
        .firstWhere((a) => a.name == '利息收入')
        .id;
    expect(await io(t, () => rig.balance(interestId)), 195833);
    final settleTxn = await io(
      t,
      () => TransactionLocalDataSource(
        rig.database,
        BalanceLocalUpdater(rig.database),
      ).getById(txnId!),
    );
    expect(
      (
        settleTxn.description,
        settleTxn.entries.length,
        settleTxn.totalDebitCents,
      ),
      ('提前结清 王五', 3, 10195833),
    );

    verifyZeroInteractions(rig.remote);
    verifyZeroInteractions(rig.txnRemote);
  });

  test('本机备份往返:贷款、结清交易、各期已还金额和交易关联逐位相同(FR-13)', () async {
    // 结清之后的库:建贷 → 还第 1 期 → 2027-02-05 以默认利息结清。
    final created = unwrap(
      await rig.repo.create(
        accountId: ac.loan.id,
        counterparty: '微粒贷',
        interestRate: 0.144,
        amortizationIndex: 0,
        startDate: DateTime.utc(2026, 12, 5),
        dueDate: DateTime.utc(2028, 12, 10),
        totalPrincipalCents: 1000000,
        type: DebtType.borrowedIn,
        sourceAccountId: ac.cash.id,
        billingDay: 10,
        interestRule: InterestRule.daily,
      ),
    );
    final first = unwrap(await rig.repo.get(created.id)).schedule.first;
    unwrap(
      await rig.repo.recordPayment(
        debtId: created.id,
        scheduleEntryId: first.id,
        fromAccountId: ac.cash.id,
      ),
    );
    final txnId = unwrap(
      await rig.repo.settleDebt(
        debtId: created.id,
        settlementDate: DateTime.utc(2027, 2, 5),
        counterAccountId: ac.cash.id,
        interestCents: 10042,
        now: DateTime(2027, 2, 5),
      ),
    );

    final sourceDetail = unwrap(await rig.repo.get(created.id));
    final sourceRows = rowsOf(sourceDetail);
    expect(sourceDetail.debt.settlementTransactionId, txnId);

    // 导出 → 另一个空库导入(本机备份的往返)。
    final envelope = await LocalSnapshotExporter(rig.database).exportAll();
    final target = db.AppDatabase(NativeDatabase.memory());
    addTearDown(target.close);
    await ArchiveImporter(target).importAll(envelope);

    // 债务(含结清交易 id):导入后按结清交易 id 反查得到那笔债务 ——
    // 「备份里的交易 id 与债务上的结清交易 id 对得上」是这条的核心。
    final hit = await target.debtDao.getDebtBySettlementTxnId(txnId);
    expect(hit!.id, created.id);
    final targetRow = (await target.debtDao.getDebtById(created.id))!;
    expect(targetRow.settlementTxnId, txnId);

    // 交易(含结清交易的分录):金额、日期、每条腿的账户与借贷方向。
    final sourceTxn = await TransactionLocalDataSource(
      rig.database,
      BalanceLocalUpdater(rig.database),
    ).getById(txnId);
    final targetTxn = await TransactionLocalDataSource(
      target,
      BalanceLocalUpdater(target),
    ).getById(txnId);
    expect(
      (
        targetTxn.id,
        targetTxn.description,
        targetTxn.transactionDate,
        targetTxn.totalDebitCents,
        targetTxn.totalCreditCents,
      ),
      (
        sourceTxn.id,
        sourceTxn.description,
        sourceTxn.transactionDate,
        sourceTxn.totalDebitCents,
        sourceTxn.totalCreditCents,
      ),
    );
    expect(
      [
        for (final e in targetTxn.entries)
          (e.accountId, e.debitCents, e.creditCents, e.note),
      ],
      [
        for (final e in sourceTxn.entries)
          (e.accountId, e.debitCents, e.creditCents, e.note),
      ],
    );

    // 每个期次的已还金额和交易关联逐位相同。
    final targetDetail = await DebtLocalDataSource(
      target,
      TransactionLocalDataSource(
        target,
        BalanceLocalUpdater(target),
        removalListener: SettlementRemovalListener(target),
      ),
    ).get(created.id);
    expect(rowsOf(targetDetail), sourceRows);
  });
}
