import 'package:dartz/dartz.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grpc/grpc.dart';
import 'package:mocktail/mocktail.dart';

import 'package:yucai_client/core/error/failures.dart';
import 'package:drift/native.dart';
import 'package:yucai_client/core/localdb/app_database.dart'
    hide Transaction, TransactionEntry;
import 'package:yucai_client/core/localdb/sync_state.dart';
import 'package:yucai_client/core/session_mode/session_mode_tracker.dart';
import 'package:yucai_client/debt/data/debt_local_ds.dart';
import 'package:yucai_client/debt/data/settlement_revoker.dart';
import 'package:yucai_client/debt/domain/interest_rule.dart';
import 'package:yucai_client/debt/domain/value_objects.dart';
import 'package:yucai_client/transaction/data/balance_updater.dart';
import 'package:yucai_client/transaction/data/transaction_local_ds.dart' show TransactionLocalDataSource;
import 'package:yucai_client/transaction/data/transaction_remote_ds.dart';
import 'package:yucai_client/transaction/data/transaction_repository_impl.dart';
import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_repository.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_removal_listener.dart';
import 'package:yucai_client/transaction/domain/value_objects.dart';

class _MockRemote extends Mock implements TransactionRemoteDataSource {}

/// F77 整体评审修复:回看端口的替身 —— settlementLinkFor 直接抛
/// (模拟 getDebtBySettlementTxnId 的 getSingleOrNull 在两笔债务指向
/// 同一结清交易 id 时抛的 StateError,以及数据库级故障)。
class _ThrowingSettlementLookup implements SettlementTransactionLookup {
  _ThrowingSettlementLookup(this.error);

  final Object error;

  @override
  Future<SettlementLink?> settlementLinkFor(String transactionId) async {
    throw error;
  }
}

void main() {
  late _MockRemote remote;
  late AppDatabase db;
  late SessionModeTracker tracker;
  late TransactionRepositoryImpl repo;

  final sampleDate = DateTime(2026, 6, 19);
  final sample = Transaction(
    id: 't1',
    transactionDate: sampleDate,
    description: '午餐',
    entries: const <TransactionEntry>[
      TransactionEntry(
        id: 'e1',
        accountId: 'acc-expense',
        debitCents: 5000,
        creditCents: 0,
        note: '食堂',
      ),
      TransactionEntry(
        id: 'e2',
        accountId: 'acc-cash',
        debitCents: 0,
        creditCents: 5000,
        note: '',
      ),
    ],
    version: 1,
  );

  setUp(() {
    remote = _MockRemote();
    db = AppDatabase(NativeDatabase.memory());
    tracker = SessionModeTracker()..isGuest = false;
    repo = TransactionRepositoryImpl(remote, TransactionLocalDataSource(db, BalanceLocalUpdater(db)), tracker);
    registerFallbackValue(RecordExpenseParams(
      transactionDate: sampleDate,
      expenseAccountId: '',
      assetAccountId: '',
      amountCents: 0,
    ));
    registerFallbackValue(RecordIncomeParams(
      transactionDate: sampleDate,
      assetAccountId: '',
      incomeAccountId: '',
      amountCents: 0,
    ));
    // Task 9: `any(named: 'scope')` requires a SummaryScope fallback value.
    registerFallbackValue(SummaryScope.month);
    registerFallbackValue(RecordTransferParams(
      transactionDate: sampleDate,
      fromAccountId: '',
      toAccountId: '',
      amountCents: 0,
    ));
    registerFallbackValue(RecordTransactionParams(
      transactionDate: sampleDate,
      description: '',
      entries: const <TransactionEntry>[],
    ));
    registerFallbackValue(const UpdateTransactionParams(
      id: '',
      version: 0,
      entries: <TransactionEntry>[],
    ));
    registerFallbackValue(const ListTransactionsParams());
  });

  group('recordExpense', () {
    test('success returns Right with created transaction', () async {
      final params = RecordExpenseParams(
        transactionDate: sampleDate,
        description: '午餐',
        expenseAccountId: 'acc-expense',
        assetAccountId: 'acc-cash',
        amountCents: 5000,
        note: '食堂',
      );
      when(() => remote.recordExpense(any()))
          .thenAnswer((_) async => sample);

      final result = await repo.recordExpense(params);

      expect(result, Right<Failure, Transaction>(sample));
      final captured = verify(() => remote.recordExpense(captureAny()))
          .captured
          .single as RecordExpenseParams;
      expect(captured.amountCents, 5000);
      expect(captured.expenseAccountId, 'acc-expense');
    });

    test('invalidArgument maps to ValidationFailure', () async {
      when(() => remote.recordExpense(any()))
          .thenThrow(const GrpcError.invalidArgument('bad amount'));
      final result = await repo.recordExpense(RecordExpenseParams(
        transactionDate: sampleDate,
        description: '',
        expenseAccountId: 'x',
        assetAccountId: 'y',
        amountCents: 0,
      ));
      expect(result.fold((l) => l, (_) => null), isA<ValidationFailure>());
    });
  });

  group('recordIncome', () {
    test('success forwards params and returns Right', () async {
      final params = RecordIncomeParams(
        transactionDate: sampleDate,
        description: '工资',
        assetAccountId: 'acc-cash',
        incomeAccountId: 'acc-income',
        amountCents: 100000,
      );
      when(() => remote.recordIncome(any())).thenAnswer((_) async => sample);
      final result = await repo.recordIncome(params);
      expect(result.isRight(), isTrue);
    });
  });

  group('recordTransfer', () {
    test('success forwards params and returns Right', () async {
      final params = RecordTransferParams(
        transactionDate: sampleDate,
        description: '转账',
        fromAccountId: 'acc-cash',
        toAccountId: 'acc-bank',
        amountCents: 30000,
      );
      when(() => remote.recordTransfer(any()))
          .thenAnswer((_) async => sample);
      final result = await repo.recordTransfer(params);
      expect(result.isRight(), isTrue);
    });
  });

  group('recordTransaction (full double-entry)', () {
    test('success returns Right with created transaction', () async {
      final params = RecordTransactionParams(
        transactionDate: sampleDate,
        description: '复式',
        entries: sample.entries,
      );
      when(() => remote.recordTransaction(any()))
          .thenAnswer((_) async => sample);
      final result = await repo.recordTransaction(params);
      expect(result, Right<Failure, Transaction>(sample));
    });
  });

  group('list', () {
    test('success returns Right with transaction list', () async {
      when(() => remote.list(any())).thenAnswer((_) async =>
          ListTransactionsResult(transactions: [sample], nextPageToken: ''));
      final result = await repo.list(const ListTransactionsParams());
      expect(result.isRight(), isTrue);
      result.fold(
        (_) => fail('expected Right'),
        (page) {
          expect(page.transactions.length, 1);
          expect(page.transactions.first.id, 't1');
          expect(page.transactions.first.entries.length, 2);
          expect(page.hasMore, isFalse);
        },
      );
    });

    test('unavailable maps to NetworkFailure', () async {
      when(() => remote.list(any()))
          .thenThrow(const GrpcError.unavailable('down'));
      final result = await repo.list(const ListTransactionsParams());
      expect(result.fold((l) => l, (_) => null), isA<NetworkFailure>());
    });
  });

  group('getById', () {
    test('success returns the transaction', () async {
      when(() => remote.getById('t1')).thenAnswer((_) async => sample);
      final result = await repo.getById('t1');
      expect(result, Right<Failure, Transaction>(sample));
    });

    test('notFound maps to ServerFailure', () async {
      when(() => remote.getById(any()))
          .thenThrow(const GrpcError.notFound('gone'));
      final result = await repo.getById('x');
      expect(result.fold((l) => l, (_) => null), isA<ServerFailure>());
    });
  });

  group('update', () {
    test('success returns the updated transaction', () async {
      final params = UpdateTransactionParams(
        id: 't1',
        version: 1,
        description: '午餐（改）',
        entries: sample.entries,
      );
      when(() => remote.update(any())).thenAnswer((_) async => sample);
      final result = await repo.update(params);
      expect(result.isRight(), isTrue);
    });
  });

  group('delete', () {
    test('success returns Right(null)', () async {
      when(() => remote.delete('t1')).thenAnswer((_) async {});
      final result = await repo.delete('t1');
      expect(result.isRight(), isTrue);
    });
  });

  group('delete × F77 结清交易(第 5 参 settlementLookup)', () {
    /// F77 夹具(照 debt_early_settlement_test 的账户与贷款):储蓄卡 +
    /// 贷款户,微粒贷形状(2026-12-05 起、年利率 0.144、还款日 10、按日计息),
    /// 结清日 2027-02-05、利息 24042(第 1 期已到期的 140.00 + 尾段 100.42)。
    /// 返回 (债务 id, 结清交易 id)。
    Future<(String, String)> settleALoan() async {
      // 同一测试可能结清两笔(游客 + 登录离线各删一笔),账户只种一次。
      Future<void> seedAccount(
          String id, String name, int type, int category) async {
        if (await db.accountDao.getAccountById(id) != null) return;
        await db.accountDao.insertAccount(AccountsCompanion.insert(
          id: id,
          name: name,
          accountType: type,
          category: category,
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
      }

      await seedAccount('acc-cash', '储蓄卡', 1, 1);
      await seedAccount('acc-loan', '贷款户', 2, 9);
      final debts = DebtLocalDataSource(
          db, TransactionLocalDataSource(db, BalanceLocalUpdater(db)));
      final loan = await debts.create(
        accountId: 'acc-loan',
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
      final txnId = await debts.settleDebt(
        debtId: loan.id,
        settlementDate: DateTime.utc(2027, 2, 5),
        counterAccountId: 'acc-cash',
        interestCents: 24042,
        now: DateTime(2027, 2, 5),
      );
      return (loan.id, txnId);
    }

    /// 带结清回看的仓库(第 5 参注入;本机数据源挂真的回看实现)。
    TransactionRepositoryImpl settledRepo() => TransactionRepositoryImpl(
        remote,
        TransactionLocalDataSource(db, BalanceLocalUpdater(db),
            removalListener: SettlementRemovalListener(db)),
        tracker,
        null,
        SettlementLinkLookup(db));

    test('登录在线删除结清交易 → 失败「登录在线模式下暂不支持撤销提前结清」,交易和期次都没动',
        () async {
      final (debtId, txnId) = await settleALoan();
      final rowsBefore = await db.debtDao.getScheduleByDebt(debtId);

      final result = await settledRepo().delete(txnId);

      final failure = result.fold((l) => l, (_) => null);
      expect(failure, isA<ServerFailure>());
      expect((failure as ServerFailure).message, '登录在线模式下暂不支持撤销提前结清');
      verifyNever(() => remote.delete(txnId));
      expect(await db.transactionDao.getTransactionById(txnId), isNotNull,
          reason: '交易还在');
      expect(await db.debtDao.getScheduleByDebt(debtId), rowsBefore,
          reason: '期次没动');
      expect((await db.debtDao.getDebtById(debtId))!.settlementTxnId, txnId,
          reason: '结清标记没动');
    });

    test('游客、登录离线删除结清交易 → 撤销生效', () async {
      final (debtId1, txnId1) = await settleALoan();
      final (debtId2, txnId2) = await settleALoan();

      // 游客:撤销生效(交易没了、期次退回未还、标记清空)。
      tracker.isGuest = true;
      final guest = await settledRepo().delete(txnId1);
      expect(guest.isRight(), isTrue);
      expect(await db.transactionDao.getTransactionById(txnId1), isNull);
      expect((await db.debtDao.getDebtById(debtId1))!.settlementTxnId, isNull);
      for (final e in await db.debtDao.getScheduleByDebt(debtId1)) {
        expect(e.paid, isFalse, reason: e.id);
        expect(e.paidCents, 0, reason: e.id);
        expect(e.transactionId, isNull, reason: e.id);
      }

      // 登录离线:撤销生效,债务行标成待同步(回看 markPending 跟随路由)。
      tracker
        ..isGuest = false
        ..online = false;
      final offline = await settledRepo().delete(txnId2);
      expect(offline.isRight(), isTrue);
      expect(await db.transactionDao.getTransactionById(txnId2), isNull);
      final debt2 = await db.debtDao.getDebtById(debtId2);
      expect(debt2!.settlementTxnId, isNull);
      expect(debt2.syncState, SyncState.pending);
      verifyNoMoreInteractions(remote);
    });

    test('登录在线删除普通交易 → 照旧走远端(既有行为的钉子)', () async {
      when(() => remote.delete('t1')).thenAnswer((_) async {});

      final result = await settledRepo().delete('t1');

      expect(result.isRight(), isTrue);
      verify(() => remote.delete('t1')).called(1);
      verifyNoMoreInteractions(remote);
    });

    test('登录在线删除时回看查询抛错 → 按失败返回,不碰远端也不碰本机', () async {
      // StateError:两笔债务指向同一结清交易 id 时 getSingleOrNull 会抛
      // 的那个 —— 修复前它会以原始异常从 delete 逃出去。
      final (debtId, txnId) = await settleALoan();
      final rowsBefore = await db.debtDao.getScheduleByDebt(debtId);
      final repoWithThrowingLookup = TransactionRepositoryImpl(
          remote,
          TransactionLocalDataSource(db, BalanceLocalUpdater(db),
              removalListener: SettlementRemovalListener(db)),
          tracker,
          null,
          _ThrowingSettlementLookup(StateError('Bad state: Too many elements')));

      final result = await repoWithThrowingLookup.delete(txnId);

      // StateError 不是 Failure → 按 _guard 口径转 UnexpectedFailure。
      final failure = result.fold((l) => l, (_) => null);
      expect(failure, isA<UnexpectedFailure>());
      // 远端零调用、本机零调用:交易还在、期次没动、结清标记没动。
      verifyZeroInteractions(remote);
      expect(await db.transactionDao.getTransactionById(txnId), isNotNull,
          reason: '本地交易没被删');
      expect(await db.debtDao.getScheduleByDebt(debtId), rowsBefore,
          reason: '期次没动');
      expect((await db.debtDao.getDebtById(debtId))!.settlementTxnId, txnId,
          reason: '结清标记没动');
    });
  });

  group('summary (Task 5.2 — wired to TransactionSummary RPC)', () {
    const sampleSummary = MonthlySummary(
      year: 2026,
      month: 6,
      incomeCents: 1200000,
      expenseCents: 800000,
      netCents: 400000,
      dailyAvgCents: 13333,
    );

    test('forwards (year, month, accountId) and returns Right', () async {
      when(() => remote.summary(2026, 6,
              accountId: any(named: 'accountId'),
              scope: any(named: 'scope'),
              day: any(named: 'day')))
          .thenAnswer((_) async => sampleSummary);
      final result = await repo.summary(2026, 6, accountId: 'acc-1');
      expect(result, const Right<Failure, MonthlySummary>(sampleSummary));
      verify(() => remote.summary(2026, 6,
              accountId: 'acc-1',
              scope: SummaryScope.month,
              day: null))
          .called(1);
    });

    test('null accountId forwarded as null', () async {
      when(() => remote.summary(any(), any(),
              accountId: any(named: 'accountId'),
              scope: any(named: 'scope'),
              day: any(named: 'day')))
          .thenAnswer((_) async => sampleSummary);
      await repo.summary(2026, 6);
      verify(() => remote.summary(2026, 6,
              accountId: null, scope: SummaryScope.month, day: null))
          .called(1);
    });

    test('forwards scope + day when provided (Task 9)', () async {
      when(() => remote.summary(any(), any(),
              accountId: any(named: 'accountId'),
              scope: any(named: 'scope'),
              day: any(named: 'day')))
          .thenAnswer((_) async => sampleSummary);
      await repo.summary(2026, 6, scope: SummaryScope.year, day: 15);
      verify(() => remote.summary(2026, 6,
              accountId: null, scope: SummaryScope.year, day: 15))
          .called(1);
    });

    test('unavailable maps to NetworkFailure', () async {
      when(() => remote.summary(any(), any(),
              accountId: any(named: 'accountId'),
              scope: any(named: 'scope'),
              day: any(named: 'day')))
          .thenThrow(const GrpcError.unavailable('down'));
      final result = await repo.summary(2026, 6);
      expect(result.fold((l) => l, (_) => null), isA<NetworkFailure>());
    });
  });

  group('DTO ↔ entity round-trip (sanity)', () {
    test('Transaction equality holds for reconstructed entries', () {
      final t1 = sample;
      final t2 = Transaction(
        id: 't1',
        transactionDate: sampleDate,
        description: '午餐',
        entries: const <TransactionEntry>[
          TransactionEntry(
            id: 'e1',
            accountId: 'acc-expense',
            debitCents: 5000,
            creditCents: 0,
            note: '食堂',
          ),
          TransactionEntry(
            id: 'e2',
            accountId: 'acc-cash',
            debitCents: 0,
            creditCents: 5000,
            note: '',
          ),
        ],
        version: 1,
      );
      expect(t1, t2);
      expect(t1.entries.first.entrySide, EntrySide.debit);
      expect(t1.entries.last.entrySide, EntrySide.credit);
    });
  });
}
