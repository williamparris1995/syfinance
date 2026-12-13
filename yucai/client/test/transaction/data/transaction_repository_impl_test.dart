import 'package:dartz/dartz.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grpc/grpc.dart';
import 'package:mocktail/mocktail.dart';

import 'package:yucai_client/account/domain/value_objects.dart';
import 'package:yucai_client/core/error/failures.dart';
import 'package:drift/native.dart';
import 'package:yucai_client/core/localdb/app_database.dart'
    hide Transaction, TransactionEntry;
import 'package:yucai_client/core/session_mode/session_mode_tracker.dart';
import 'package:yucai_client/transaction/data/balance_updater.dart';
import 'package:yucai_client/transaction/data/transaction_local_ds.dart' show TransactionLocalDataSource;
import 'package:yucai_client/transaction/data/transaction_remote_ds.dart';
import 'package:yucai_client/transaction/data/transaction_repository_impl.dart';
import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_repository.dart';
import 'package:yucai_client/transaction/domain/value_objects.dart';

import 'txn_ds_test_support.dart';

class _MockRemote extends Mock implements TransactionRemoteDataSource {}

void main() {
  late _MockRemote remote;
  late AppDatabase db;
  late SessionModeTracker tracker;
  late TransactionLocalDataSource local;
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

  /// 两个账户(支出、现金)落进本机库,账户 id 与 [sample] 的分录对得上。
  Future<void> seedAccounts() async {
    await seedAccount(db.accountDao, 'expense', AccountType.expense);
    await seedAccount(db.accountDao, 'cash', AccountType.asset);
  }

  /// 三种使用模式:(名字, 是否游客, 是否在线)。
  const routes = [
    ('游客', true, true),
    ('绑定离线', false, false),
    ('绑定在线', false, true),
  ];

  void driveRoute({required bool isGuest, required bool online}) {
    tracker
      ..isGuest = isGuest
      ..online = online;
  }

  setUp(() {
    remote = _MockRemote();
    db = AppDatabase(NativeDatabase.memory());
    tracker = SessionModeTracker()..isGuest = false;
    local = TransactionLocalDataSource(db, BalanceLocalUpdater(db));
    repo = TransactionRepositoryImpl(remote, local, tracker);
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

  group('list 与 getById 一律读本机(F81 FR-1)', () {
    for (final (label, isGuest, online) in routes) {
      test('$label:list 与 getById 都读本机,远端零调用', () async {
        await seedAccounts();
        driveRoute(isGuest: isGuest, online: online);
        await local.recordExpense(RecordExpenseParams(
          transactionDate: sampleDate,
          description: '午餐',
          expenseAccountId: 'acc-expense',
          assetAccountId: 'acc-cash',
          amountCents: 5000,
        ));

        final page =
            (await repo.list(const ListTransactionsParams())).toIterable().single;
        expect(page.transactions.single.description, '午餐');
        expect(page.transactions.single.entries, hasLength(2));
        final one = (await repo.getById(page.transactions.single.id))
            .toIterable()
            .single;
        expect(one.description, '午餐');
        expect(one.entries, hasLength(2));
        verifyZeroInteractions(remote);
      });
    }

    // F81 FR-1(整功能评审 G1-Sp-9):搜索词与排序要原样交给本机查询,三种
    // 模式走的是同一条路由。夹具三笔:两笔带「筛」,金额序与日期序相反;
    // 第三笔不带「筛」。
    test('搜索词与排序原样交给本机查询:三种模式下结果相同', () async {
      await seedAccounts();
      Future<void> record(String desc, DateTime day, int cents) =>
          local.recordExpense(RecordExpenseParams(
            transactionDate: day,
            description: desc,
            expenseAccountId: 'acc-expense',
            assetAccountId: 'acc-cash',
            amountCents: cents,
          ));
      await record('筛甲', DateTime(2026, 6, 20), 1000); // 日期晚、金额小
      await record('筛乙', DateTime(2026, 6, 10), 9000); // 日期早、金额大
      await record('别的', DateTime(2026, 6, 15), 5000);
      const params = ListTransactionsParams(
        searchText: '筛',
        sortKey: TxnSortKey.amount,
        sortDir: TxnSortDir.desc,
      );

      for (final (label, isGuest, online) in routes) {
        driveRoute(isGuest: isGuest, online: online);
        final page = (await repo.list(params)).toIterable().single;
        expect(page.transactions.map((t) => t.description), ['筛乙', '筛甲'],
            reason: '$label:只剩带「筛」的两笔,按金额降序');
      }
      verifyZeroInteractions(remote);
    });

    test('待上传的行也在本机查询结果里(FR-1)', () async {
      await seedAccounts();
      driveRoute(isGuest: false, online: true);
      await local.recordExpense(
        RecordExpenseParams(
          transactionDate: sampleDate,
          description: '离线记的',
          expenseAccountId: 'acc-expense',
          assetAccountId: 'acc-cash',
          amountCents: 3000,
        ),
        markPending: true,
      );

      final page =
          (await repo.list(const ListTransactionsParams())).toIterable().single;
      expect(page.transactions.map((t) => t.description), ['离线记的']);
      verifyZeroInteractions(remote);
    });

    test('本机没有这一行:getById 返回 ServerFailure', () async {
      driveRoute(isGuest: false, online: true);
      final result = await repo.getById('nope');
      expect(result.fold((l) => l, (_) => null), isA<ServerFailure>());
      verifyZeroInteractions(remote);
    });
  });

  group('listFromServer', () {
    test('一律走远端:游客下也是', () async {
      driveRoute(isGuest: true, online: true);
      when(() => remote.list(any())).thenAnswer((_) async =>
          ListTransactionsResult(transactions: [sample], nextPageToken: ''));
      final result = await repo.listFromServer(const ListTransactionsParams());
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
      verify(() => remote.list(any())).called(1);
    });

    test('远端不可用 → NetworkFailure', () async {
      driveRoute(isGuest: false, online: true);
      when(() => remote.list(any()))
          .thenThrow(const GrpcError.unavailable('down'));
      final result = await repo.listFromServer(const ListTransactionsParams());
      expect(result.fold((l) => l, (_) => null), isA<NetworkFailure>());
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
