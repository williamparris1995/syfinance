// R6 acceptance e2e — the three success criteria as named integration groups
// (spec FR-1..FR-4). All components under test are the REAL delivered
// implementations (local data sources, blocs, mirror); only the remote side
// (repos / sync port) is mocked at the interface level. F19-T1:绑定上云组
// 改走统一合并 push 链(批次断言替代 envelope 断言;uploadBackup 不再被
// 向导调用)。
import 'dart:io';

import 'package:dartz/dartz.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:yucai_client/account/data/account_remote_ds.dart';
import 'package:yucai_client/account/data/account_repository_impl.dart';
import 'package:yucai_client/account/data/account_local_ds.dart';
import 'package:yucai_client/account/domain/entities/account_entity.dart';
import 'package:yucai_client/account/domain/repositories/account_repository.dart';
import 'package:yucai_client/binding/data/bound_mirror.dart';
import 'package:yucai_client/binding/data/pending_collector.dart';
import 'package:yucai_client/binding/domain/offline_sync_port.dart';
import 'package:yucai_client/binding/presentation/bloc/binding_bloc.dart';
import 'package:yucai_client/core/localdb/app_database.dart' as db
    hide Holding, Transaction, TransactionEntry;
import 'package:yucai_client/core/session_mode/bound_marker.dart';
import 'package:yucai_client/core/session_mode/session_mode_tracker.dart';
import 'package:yucai_client/budget/data/budget_local_ds.dart';
import 'package:yucai_client/holding/data/holding_local_ds.dart';
import 'package:yucai_client/holding/domain/entities/holding_entity.dart';
import 'package:yucai_client/holding/domain/repositories/holding_repository.dart';
import 'package:yucai_client/holding/domain/value_objects.dart';
import 'package:yucai_client/core/di/injection.dart' show getIt;
import 'package:yucai_client/tag/data/tag_repository_impl.dart' show TagLocalDataSource;
import 'package:yucai_client/tag/data/tag_repository_impl.dart';
import 'package:yucai_client/transaction/data/balance_updater.dart';
import 'package:yucai_client/transaction/data/transaction_local_ds.dart';
import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_repository.dart';
import 'package:yucai_client/transaction/domain/value_objects.dart';
import 'package:yucai_client/account/domain/value_objects.dart' as av;

class _MockAccountRepo extends Mock implements AccountRepository {}
class _MockAccountRemoteDS extends Mock implements AccountRemoteDataSource {}
class _MockTxnRepo extends Mock implements TransactionRepository {}
class _MockHoldingRepo extends Mock implements HoldingRepository {}
class _RecordingMarker extends Fake implements BoundMarker {
  bool marked = false;
  @override
  Future<bool> isBound() async => marked;
  @override
  Future<void> markBound(String tenantId) async => marked = true;
}

/// F19-T1 绑定链路 port 替身:push 全成功并记录批次;registerDevice 记录
/// deviceName(本验收链路无同步服务,注册静默无副作用)。
class _RecordingSyncPort implements OfflineSyncPort {
  final batches = <SyncBatch>[];
  final registerNames = <String>[];

  @override
  Future<SyncResult> push(SyncBatch batch) async {
    batches.add(batch);
    return const SyncResult.success();
  }

  @override
  Future<void> registerDevice(String deviceName) async {
    registerNames.add(deviceName);
  }

  @override
  Future<PullBatch> pull(int sinceVersion,
      {List<String>? entityTypes, int? pageSize}) async {
    return PullBatch(
        changes: const [], latestVersion: sinceVersion, hasMore: false);
  }

  @override
  Future<ConflictPage> listConflicts({String? pageToken}) async =>
      const ConflictPage(items: [], totalCount: 0);

  @override
  Future<void> resolveConflict(String conflictId, String resolution,
      {List<int>? mergedPayload}) async {}
}

void main() {
  late Directory tmpDir;
  late File dbFile;
  late db.AppDatabase database;
  late TransactionLocalDataSource txns;
  late HoldingLocalDataSource holdings;
  late BudgetLocalDataSource budgets;
  late TagLocalDataSource tags;

  setUp(() async {
    tmpDir = await Directory.systemTemp.createTemp('r6-e2e-');
    dbFile = File('${tmpDir.path}/acceptance.db');
    database = db.AppDatabase(NativeDatabase(dbFile));
    txns = TransactionLocalDataSource(database, BalanceLocalUpdater(database));
    holdings = HoldingLocalDataSource(database, txns);
    budgets = BudgetLocalDataSource(database);
    tags = TagLocalDataSource(database);
    registerFallbackValue(const ListTransactionsParams());
  });

  tearDown(() async {
    await database.close();
    try {
      await tmpDir.delete(recursive: true);
    } catch (_) {}
  });

  /// Close and reopen the store, rebinding every data source (they hold
  /// the old connection).
  void reopen() {
    database = db.AppDatabase(NativeDatabase(dbFile));
    txns = TransactionLocalDataSource(database, BalanceLocalUpdater(database));
    holdings = HoldingLocalDataSource(database, txns);
    budgets = BudgetLocalDataSource(database);
    tags = TagLocalDataSource(database);
  }

  Future<String> seedAccount(String id, String name, int type,
      {int balance = 1000000}) async {
    await database.accountDao.insertAccount(db.AccountsCompanion.insert(
      id: id,
      name: name,
      accountType: type,
      category: 2,
      currencyCode: 'CNY',
      initialBalanceCents: balance,
      currentBalanceCents: balance,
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
    return id;
  }

  /// The shared guest full-chain: accounts → expense (balance linkage) →
  /// holding buy (FIFO + double entry) → budget (actuals) → tag.
  Future<void> runGuestChain() async {
    final cash = await seedAccount('cash', '现金', 1, balance: 10000);
    final food = await seedAccount('food', '餐饮', 5, balance: 0);
    final inv = await seedAccount('inv', '投资', 1, balance: 0);
    final sec = await holdings.createSecurity(
        symbol: 'E2E', name: 'E2E', type: SecurityType.stock, currency: 'CNY');

    await txns.recordExpense(RecordExpenseParams(
      transactionDate: DateTime.utc(2026, 8, 23),
      expenseAccountId: food,
      assetAccountId: cash,
      amountCents: 2500,
    ));
    await holdings.buy(
      accountId: inv,
      securityId: sec.id,
      fromAccountId: cash,
      quantity: 10,
      priceCents: 200,
      tradeDate: '2026-08-23',
    );
    final b = await budgets.createBudget(
      name: 'Aug',
      month: '2026-08',
      currencyCode: 'CNY',
      items: [(accountId: food, plannedAmountCents: 5000, notes: null)],
    );
    final tag = await tags.create(name: 'e2e', color: '#000000');
    final t = (await database.transactionDao.getAllTransactions()).first;
    await tags.addTagToTransaction(tagId: tag.id, transactionId: t.id);
    expect(b.items, hasLength(1));
  }

  group('e2e-① 断网无账号全新安装全链路(重启持久)', () {
    test('full guest chain survives close + reopen', () async {
      await runGuestChain();
      final cashBefore =
          (await database.accountDao.getAccountById('cash'))!.currentBalanceCents;
      // 10000 − 2500 − 2000 = 5500 (expense + buy linkage).
      expect(cashBefore, 5500);
      final holdingsBefore =
          (await database.holdingDao.watchAllHoldings().first).single;

      reopen();

      // Every facet intact after restart.
      final cash =
          (await database.accountDao.getAccountById('cash'))!;
      expect(cash.currentBalanceCents, 5500);
      expect((await database.transactionDao.getAllTransactions()).length,
          greaterThanOrEqualTo(2)); // expense + buy
      final h =
          (await database.holdingDao.watchAllHoldings().first).single;
      expect(h.quantity, holdingsBefore.quantity);
      expect(h.avgCostCents, holdingsBefore.avgCostCents);
      expect(
          (await database.derivedDao.getLotsByHolding(h.id)), hasLength(1));
      final budget = await budgets.getBudgetByMonth('2026-08');
      expect(budget.items.single.actualAmountCents, 2500); // max-rule actuals
      expect(await database.tagDao.watchAllTags().first, hasLength(1));
      final (ok, detail) = await database.integrityCheck();
      expect(ok, isTrue, reason: detail);
    });
  });

  group('e2e-② 绑定上云', () {
    test('local data → wizard → pushed batches carry everything (F19 merge chain)',
        () async {
      await runGuestChain();

      final accounts = _MockAccountRepo();
      final txnRepo = _MockTxnRepo();
      final holdingRepo = _MockHoldingRepo();
      final marker = _RecordingMarker();

      // Guard: all three facets empty(空账号 → readyToUpload,ADR-1 内部同链)。
      when(() => accounts.list()).thenAnswer((_) async => const Right([]));

      when(() => txnRepo.listFromServer(any())).thenAnswer((_) async => const Right(
          ListTransactionsResult(transactions: [], totalCount: 0)));
      when(() => holdingRepo.listHoldings(
              accountId: any(named: 'accountId')))
          .thenAnswer((_) async => const Right(<Holding>[]));

      // F19-T1:统一合并 push 链 —— port 用记录型替身(push 全成功;注册
      // 静默无副作用),批次内容即「上传面」的断言对象。
      final port = _RecordingSyncPort();
      final bloc = BindingBloc(accounts, txnRepo, holdingRepo, database,
          marker, port, PendingCollector(database));

      bloc.add(BindingStarted());
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(bloc.state.status, BindingStatus.readyToUpload);

      bloc.add(BindingUploadConfirmed());
      await Future<void>.delayed(const Duration(milliseconds: 300));

      expect(bloc.state.status, BindingStatus.success,
          reason: bloc.state.failureMessage ?? '');
      expect(marker.marked, isTrue);
      expect(port.registerNames, hasLength(1)); // fire-and-forget 注册已发

      // The pushed batches carry the FULL local data(收集器只落非空模块桶;
      // guest 链种子覆盖 account/transaction/holding/budget/tag)。
      final batches = port.batches;
      expect(batches, isNotEmpty);
      final modules = <String>{
        for (final batch in batches) ...batch.entitiesByModule.keys,
      };
      expect(modules, containsAll([
        'account', 'transaction', 'holding', 'budget', 'tag',
      ]));
      final pushedAccounts = [
        for (final batch in batches)
          ...?batch.entitiesByModule['account'],
      ];
      expect(pushedAccounts, hasLength(3)); // cash/food/inv
      // Entity IDs match the local store.
      final localIds = (await database.accountDao.getAllAccounts())
          .map((a) => a.id)
          .toSet();
      expect(pushedAccounts.map((e) => e.entityId).toSet(), localIds);
      final pushedTxns = [
        for (final batch in batches) ...?batch.entitiesByModule['transaction'],
      ];
      expect(pushedTxns, hasLength(2)); // expense + buy
      expect([
        for (final batch in batches) ...?batch.entitiesByModule['holding'],
      ], hasLength(1));
      expect([
        for (final batch in batches) ...?batch.entitiesByModule['budget'],
      ], hasLength(1));
      expect([
        for (final batch in batches) ...?batch.entitiesByModule['tag'],
      ], hasLength(1));
      // 上行成功后本地全量已回写 synced(向导收尾态)。
      expect(
          (await database.accountDao.getAllAccounts())
              .map((a) => a.syncState),
          everyElement('synced'));
      expect(bloc.state.uploadedEntities,
          greaterThanOrEqualTo(3 + 2 + 1 + 1 + 1));
    });
  });

  group('e2e-③ 永不绑定(多次会话纯本地)', () {
    test('3 reopen rounds accumulate data intact', () async {
      await runGuestChain(); // round 1
      for (var round = 2; round <= 3; round++) {
        reopen();
        // Append one more expense each round.
        await txns.recordExpense(RecordExpenseParams(
          transactionDate: DateTime.utc(2026, 8, 23),
          expenseAccountId: 'food',
          assetAccountId: 'cash',
          amountCents: 100 + round,
        ));
      }
      // Round-3 store holds everything from all rounds.
      final txnsAll = await database.transactionDao.getAllTransactions();
      // 1 (chain expense) + 1 (buy linkage) + 2 (round appends) ≥ 4.
      expect(txnsAll.length, greaterThanOrEqualTo(4));
      // cash: 10000 − 2500 − 2000 − 102 − 103 = 5295.
      expect(
          (await database.accountDao.getAccountById('cash'))!
              .currentBalanceCents,
          5295);
      final (ok, detail) = await database.integrityCheck();
      expect(ok, isTrue, reason: detail);
    });
  });

  group('e2e-④ 绑定期记账→断网登出→全可见', () {
    test('guest data + mirrored bound-period writes all readable', () async {
      await runGuestChain(); // guest-era data

      // Capture the guest-era transactions as they were uploaded (G's
      // envelope carries them — see e2e-②).
      final guestTxns = await database.transactionDao.getAllTransactions();
      final guestEntries = await database.transactionDao.getAllEntries();
      final guestIds = guestTxns.map((t) => t.id).toSet();

      // Bound period: the remote now holds the UPLOADED guest data PLUS one
      // new bound-state write (with real entries — remote lists always
      // carry them). This is the faithful post-G remote shape.
      final boundTxn = Transaction(
        id: 'remote-1',
        transactionDate: DateTime.utc(2026, 8, 24),
        description: 'bound write',
        version: 1,
        entries: const [
          TransactionEntry(
              id: 'remote-1-e1',
              accountId: 'food',
              debitCents: 100,
              creditCents: 0),
          TransactionEntry(
              id: 'remote-1-e2',
              accountId: 'cash',
              debitCents: 0,
              creditCents: 100),
        ],
      );
      final accounts = _MockAccountRepo();
      final txnRepo = _MockTxnRepo();
      Account acc(String id, String name, av.AccountType type, int balance) =>
          Account(
              id: id,
              name: name,
              accountType: type,
              category: av.AccountCategory.savings,
              currencyCode: 'CNY',
              initialBalanceCents: balance,
              currentBalanceCents: balance,
              ownership: av.Ownership.personal,
              status: av.AccountStatus.active);
      when(() => accounts.list()).thenAnswer((_) async => Right([
            acc('cash', '现金', av.AccountType.asset, 5400),
            acc('food', '餐饮', av.AccountType.expense, 0),
            acc('inv', '投资', av.AccountType.asset, 2000),
          ]));
      // The remote list = the uploaded guest transactions (rebuilt from the
      // captured rows) + the bound-period write.
      final remoteTxns = [
        ...guestTxns.map((t) => Transaction(
              id: t.id,
              transactionDate: t.transactionDate,
              description: t.description,
              entries: guestEntries
                  .where((e) => e.transactionId == t.id)
                  .map((e) => TransactionEntry(
                        id: e.id,
                        accountId: e.accountId,
                        debitCents: e.debitCents,
                        creditCents: e.creditCents,
                        note: e.note,
                      ))
                  .toList(),
              version: t.version,
              createdAt: t.createdAt,
            )),
        boundTxn,
      ];
      when(() => txnRepo.listFromServer(any())).thenAnswer((_) async =>
          Right(ListTransactionsResult(
              transactions: remoteTxns, totalCount: remoteTxns.length)));
      registerGetItMock<AccountRepository>(accounts);
      registerGetItMock<TransactionRepository>(txnRepo);
      addTearDown(getIt.reset);

      // "Login": the tracker flips the DUAL-SOURCE SEAM to remote — verified
      // by reading THROUGH a repo (not the bare DAO).
      final tracker = SessionModeTracker()..isGuest = false;
      final remoteDs = _MockAccountRemoteDS();
      when(() => remoteDs.list()).thenAnswer((_) async => [
            acc('cash', '现金', av.AccountType.asset, 5400),
            acc('food', '餐饮', av.AccountType.expense, 0),
            acc('inv', '投资', av.AccountType.asset, 2000),
          ]);
      final accountRepo = AccountRepositoryImpl(
          remoteDs, AccountLocalDataSource(database), tracker);
      final boundList = await accountRepo.list();
      expect(
          boundList.fold((_) => fail('remote read failed'),
              (list) => list.firstWhere((a) => a.id == 'cash').currentBalanceCents),
          5400); // remote truth while bound

      final mirror = BoundMirror(database);
      await mirror.refreshAll(); // bound-state write arrives via mirror

      // Mirror check while bound: the new write IS visible locally.
      final txnsMid = await database.transactionDao.getAllTransactions();
      expect(txnsMid.map((t) => t.id), contains('remote-1'));

      // "Logout" with the network already gone: the terminal refresh throws
      // (remote unreachable) → catch-degrade → the last mirror stands.
      when(() => accounts.list())
          .thenAnswer((_) async => throw Exception('offline at logout'));
      when(() => txnRepo.listFromServer(any()))
          .thenAnswer((_) async => throw Exception('offline at logout'));
      when(() => remoteDs.list())
          .thenAnswer((_) async => throw Exception('offline at logout'));
      await mirror.refreshAll(); // must not throw (silent degrade)
      tracker.isGuest = true; // logout: seam reads local again
      final guestList = await accountRepo.list();
      expect(
          guestList.fold((_) => fail('guest read failed'),
              (list) => list.firstWhere((a) => a.id == 'cash').currentBalanceCents),
          5400); // same value via the LOCAL store — the flip is real

      // FR-4 verdict: guest-era uploads + the bound write are ALL visible
      // in guest mode (the remote list mirrors the uploaded guest data
      // plus the bound write — whole-table replace keeps both).
      final accountsNow = await database.accountDao.getAllAccounts();
      expect(accountsNow, hasLength(3));
      expect(
          accountsNow.firstWhere((a) => a.id == 'cash').currentBalanceCents,
          5400); // mirrored bound-truth balance
      final txnsNow = await database.transactionDao.getAllTransactions();
      // MERGED visibility: every guest-era transaction AND the bound write.
      expect(txnsNow.map((t) => t.id),
          containsAll([...guestIds, 'remote-1']));
      expect(txnsNow, hasLength(guestIds.length + 1));
      final entriesNow =
          (await database.transactionDao.getAllEntries())
              .where((e) => e.transactionId == 'remote-1');
      expect(entriesNow, hasLength(2)); // entries mirrored too
    });
  });
}

/// Registers a mock into the global getIt for the lazy BoundMirror getters.
void registerGetItMock<T extends Object>(T mock) {
  if (getIt.isRegistered<T>()) {
    getIt.unregister<T>();
  }
  getIt.registerSingleton<T>(mock);
}