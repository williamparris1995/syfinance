// F10 T1(2026-09-03):debt repo 三态写路由轻测(路由分支各 1 条)。
// guest / boundOfflineLocal → 本地零远端;boundRemote + NetworkFailure →
// FR-1b 降级落本地(本 repo 由 F10 补 unavailable → NetworkFailure 分类)。
// 深测范式见 transaction/tag offline_write_routing_test。
import 'package:flutter_test/flutter_test.dart';
import 'package:grpc/grpc.dart';
import 'package:mocktail/mocktail.dart';

import 'package:drift/native.dart';
import 'package:yucai_client/core/error/failures.dart';
import 'package:yucai_client/core/localdb/app_database.dart' hide Debt;
import 'package:yucai_client/core/localdb/sync_state.dart';
import 'package:yucai_client/core/session_mode/session_mode_tracker.dart';
import 'package:yucai_client/debt/data/debt_local_ds.dart';
import 'package:yucai_client/debt/data/debt_remote_ds.dart';
import 'package:yucai_client/debt/data/debt_repository_impl.dart';
import 'package:yucai_client/debt/domain/entities/debt_entity.dart';
import 'package:yucai_client/debt/domain/interest_rule.dart';
import 'package:yucai_client/debt/domain/value_objects.dart';
import 'package:yucai_client/transaction/data/balance_updater.dart';
import 'package:yucai_client/transaction/data/transaction_local_ds.dart';

class _MockRemote extends Mock implements DebtRemoteDataSource {}

void main() {
  late _MockRemote remote;
  late AppDatabase database;
  late SessionModeTracker tracker;
  late DebtLocalDataSource local;
  late DebtRepositoryImpl repo;

  setUp(() async {
    remote = _MockRemote();
    database = AppDatabase(NativeDatabase.memory());
    // F36 T1:create(无到账)不再跳过双写 —— 必入账(借 权益结转/贷 债务户),
    // 债务账户须真实存在,否则 BalanceLocalUpdater 设计内回滚。补种 acc-debt。
    await database.accountDao.insertAccount(AccountsCompanion.insert(
      id: 'acc-debt',
      name: 'loan',
      accountType: 2, // liability
      category: 9, // otherLiability
      currencyCode: 'CNY',
      initialBalanceCents: 0,
      currentBalanceCents: 0,
      ownership: 1,
      icon: '',
      color: '',
      chartCode: '',
      isSystem: false,
      sortOrder: 0,
      institution: '',
      cardNumberTail: '',
      notes: '',
      goldProductType: '',
      status: 1,
      version: 1,
      createdAt: DateTime.now().toUtc(),
      updatedAt: DateTime.now().toUtc(),
    ));
    local = DebtLocalDataSource(
        database, TransactionLocalDataSource(database, BalanceLocalUpdater(database)));
    tracker = SessionModeTracker();
    repo = DebtRepositoryImpl(remote, local, tracker);
    registerFallbackValue(DateTime(2026));
    registerFallbackValue(DebtType.borrowedIn);
  });

  tearDown(() => database.close());

  // 无 sourceAccountId:F36 起入权益结转分录(setUp 已种 acc-debt 供入账)。
  Future<void> createOne() async {
    final result = await repo.create(
      accountId: 'acc-debt',
      counterparty: 'Bank',
      interestRate: 5.0,
      amortizationIndex: 0,
      startDate: DateTime(2026, 1, 1),
      dueDate: DateTime(2026, 12, 31),
      totalPrincipalCents: 100000,
      type: DebtType.borrowedIn,
    );
    expect(result.isRight(), isTrue);
  }

  test('guest → 本地写,零远端调用(R6 行为不变)', () async {
    await createOne();
    verifyNoMoreInteractions(remote);
    expect((await local.list()).map((d) => d.counterparty), contains('Bank'));
  });

  test('boundOfflineLocal(断网)→ 本地写,零远端调用', () async {
    tracker
      ..isGuest = false
      ..online = false;
    await createOne();
    verifyNoMoreInteractions(remote);
    expect((await local.list()).map((d) => d.counterparty), contains('Bank'));
  });

  test('boundRemote + NetworkFailure → 降级落本地(FR-1b)', () async {
    tracker.isGuest = false;
    when(() => remote.create(
          accountId: any(named: 'accountId'),
          counterparty: any(named: 'counterparty'),
          interestRate: any(named: 'interestRate'),
          amortizationIndex: any(named: 'amortizationIndex'),
          startDate: any(named: 'startDate'),
          dueDate: any(named: 'dueDate'),
          totalPrincipalCents: any(named: 'totalPrincipalCents'),
          type: any(named: 'type'),
          subtype: any(named: 'subtype'),
          sourceAccountId: any(named: 'sourceAccountId'),
          contact: any(named: 'contact'),
          contractRef: any(named: 'contractRef'),
          collectionAccountId: any(named: 'collectionAccountId'),
        )).thenThrow(const GrpcError.unavailable('down'));
    await createOne();
    verify(() => remote.create(
          accountId: 'acc-debt',
          counterparty: 'Bank',
          interestRate: 5.0,
          amortizationIndex: 0,
          startDate: DateTime(2026, 1, 1),
          dueDate: DateTime(2026, 12, 31),
          totalPrincipalCents: 100000,
          type: DebtType.borrowedIn,
        )).called(1);
    expect((await local.list()).map((d) => d.counterparty), contains('Bank'));
  });

  // ---- F77 任务 5:提前结清的仓库路由与恒读本机的估算 ----

  /// F77 夹具:储蓄卡(资产,余额 5000000)+ 微粒贷形状的借款(2026-12-05
  /// 起、年利率 0.144、还款日 10、按日计息、sourceAccountId 是储蓄卡;24 期
  /// 首期 2027-01-10:本金 34376 / 利息 14000)。第 1 期已到期未还时,结清日
  /// 2027-02-05 的默认利息 = 已到期的第 1 期利息 14000 + 尾段(965624 ×
  /// 14.4% ÷ 360 × 26 天 = 10042)= 24042。
  Future<Debt> makeMicroLoan() async {
    await database.accountDao.insertAccount(AccountsCompanion.insert(
      id: 'acc-cash',
      name: '储蓄卡',
      accountType: 1, // asset
      category: 1, // savings
      currencyCode: 'CNY',
      initialBalanceCents: 5000000,
      currentBalanceCents: 5000000,
      ownership: 1,
      icon: '',
      color: '',
      chartCode: '',
      isSystem: false,
      sortOrder: 0,
      institution: '',
      cardNumberTail: '',
      notes: '',
      goldProductType: '',
      status: 1,
      version: 1,
      createdAt: DateTime.now().toUtc(),
      updatedAt: DateTime.now().toUtc(),
    ));
    return local.create(
      accountId: 'acc-debt',
      counterparty: '微粒贷',
      interestRate: 0.144,
      amortizationIndex: 0,
      startDate: DateTime.utc(2026, 12, 5),
      dueDate: DateTime.utc(2028, 12, 10),
      totalPrincipalCents: 1000000,
      type: DebtType.borrowedIn,
      billingDay: 10,
      interestRule: InterestRule.daily,
      sourceAccountId: 'acc-cash',
    );
  }

  /// 库里的交易笔数(「库里没有结清」断言用)。
  Future<int> txnCount() async =>
      (await database.select(database.transactions).get()).length;

  test('结清估算三种路由下都读本机(恒读本机,不路由)', () async {
    final loan = await makeMicroLoan();
    // 游客 → 登录离线 → 登录在线:三次估算全部 Right 且数字相同,远端零调用。
    for (final (guest, online) in [(true, true), (false, false), (false, true)]) {
      tracker
        ..isGuest = guest
        ..online = online;
      final result = await repo.estimateSettlement(
        debtId: loan.id,
        settlementDate: DateTime.utc(2027, 2, 5),
        now: DateTime(2027, 2, 5),
      );
      result.fold((l) => fail('guest=$guest online=$online 应为 Right'),
          (est) {
        expect(est.defaultInterestCents, 24042,
            reason: 'guest=$guest online=$online');
      });
    }
    verifyNoMoreInteractions(remote);
  });

  test('游客结清 → 本机写,零远端调用,债务行是已同步', () async {
    final loan = await makeMicroLoan();
    final result = await repo.settleDebt(
      debtId: loan.id,
      settlementDate: DateTime.utc(2027, 2, 5),
      counterAccountId: 'acc-cash',
      interestCents: 24042,
      now: DateTime(2027, 2, 5),
    );
    expect(result.isRight(), isTrue);
    verifyNoMoreInteractions(remote);
    final row = await database.debtDao.getDebtById(loan.id);
    expect(row!.settlementTxnId, isNotNull, reason: '本机写下了结清');
    expect(row.syncState, SyncState.synced);
    // 参数透传钉(手写期望):储蓄卡 5000000 + 建贷到账 1000000 − 结清
    // (剩余本金 1000000 + 利息 24042)= 4975958;结清交易日期 = 结清日。
    expect((await database.accountDao.getAccountById('acc-cash'))!
        .currentBalanceCents, 4975958);
    final txn = await database.transactionDao
        .getTransactionById(row.settlementTxnId!);
    expect(txn!.transactionDate, DateTime.utc(2027, 2, 5));
  });

  test('登录离线结清 → 本机写,债务行待同步', () async {
    tracker
      ..isGuest = false
      ..online = false;
    final loan = await makeMicroLoan();
    final result = await repo.settleDebt(
      debtId: loan.id,
      settlementDate: DateTime.utc(2027, 2, 5),
      counterAccountId: 'acc-cash',
      interestCents: 24042,
      now: DateTime(2027, 2, 5),
    );
    expect(result.isRight(), isTrue);
    verifyNoMoreInteractions(remote);
    final row = await database.debtDao.getDebtById(loan.id);
    expect(row!.settlementTxnId, isNotNull, reason: '本机写下了结清');
    expect(row.syncState, SyncState.pending);
  });

  test('登录在线结清 → 失败「远端模式暂不支持提前结清」,零远端调用,库里没有结清',
      () async {
    tracker
      ..isGuest = false
      ..online = true;
    final loan = await makeMicroLoan();
    final txnBefore = await txnCount(); // 建贷到账一笔。
    final result = await repo.settleDebt(
      debtId: loan.id,
      settlementDate: DateTime.utc(2027, 2, 5),
      counterAccountId: 'acc-cash',
      interestCents: 24042,
      now: DateTime(2027, 2, 5),
    );
    final failure = result.fold((l) => l, (_) => null);
    expect(failure, isA<ServerFailure>());
    expect((failure as ServerFailure).message, '远端模式暂不支持提前结清');
    verifyNoMoreInteractions(remote);
    // 库里没有结清:债务行没有结清标记,也没有多出交易。
    final row = await database.debtDao.getDebtById(loan.id);
    expect(row!.settlementTxnId, isNull);
    expect(await txnCount(), txnBefore);
  });

  // F86(FR-6):登录在线收借出款的一期仍由服务端记账,客户端不自己记三腿。
  test('F86:登录在线收借出款的一期 → 仍走远端,本机不记', () async {
    tracker.isGuest = false; // 绑定且在线 → boundRemote
    when(() => remote.recordPayment(
          debtId: any(named: 'debtId'),
          scheduleEntryId: any(named: 'scheduleEntryId'),
          fromAccountId: any(named: 'fromAccountId'),
        )).thenAnswer((_) async => PaymentEntry(
            id: 'e1',
            paymentDate: DateTime(2027, 6, 30),
            principalCents: 400000,
            interestCents: 25000,
            totalCents: 425000,
            paid: true,
            paidCents: 425000,
            transactionId: 't-remote',
          ));
    final result = await repo.recordPayment(
        debtId: 'd1', scheduleEntryId: 'e1', fromAccountId: 'acc-recv');
    expect(result.isRight(), isTrue);
    verify(() => remote.recordPayment(
        debtId: 'd1', scheduleEntryId: 'e1', fromAccountId: 'acc-recv')).called(1);
    expect(await database.select(database.transactions).get(), isEmpty);
  });
}
