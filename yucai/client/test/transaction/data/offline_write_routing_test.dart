// F10 T1(2026-09-03):transaction repo 三态写路由 + FR-1b 写降级行为钉。
// - boundRemote + NetworkFailure(grpc unavailable)→ 降级落本地,数据不丢;
// - boundRemote + 其他 Failure(校验)→ 不降级,原样 Left,本地无写入;
// - guest → 本地,零远端调用(R6 行为不变);
// - boundOfflineLocal(断网)→ 本地,零远端调用;
// - boundRemote 远端成功 → 远端结果直返,并回填进本机镜像(F81 FR-2:
//   只动这一行,不重建整表);
// - F81(ADR-4):boundRemote 下改、删一笔待上传的交易 → 留在本机,远端零调用。
import 'package:dartz/dartz.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:grpc/grpc.dart';
import 'package:mocktail/mocktail.dart';

import 'package:drift/native.dart';
import 'package:yucai_client/binding/data/bound_mirror.dart';
import 'package:yucai_client/core/error/failures.dart';
import 'package:yucai_client/core/localdb/app_database.dart' as db
    hide Transaction, TransactionEntry;
import 'package:yucai_client/core/localdb/sync_state.dart';
import 'package:yucai_client/core/session_mode/session_mode_tracker.dart';
import 'package:yucai_client/transaction/data/balance_updater.dart';
import 'package:yucai_client/transaction/data/transaction_local_ds.dart';
import 'package:yucai_client/transaction/data/transaction_remote_ds.dart';
import 'package:yucai_client/transaction/data/transaction_repository_impl.dart';
import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_repository.dart';
import 'package:yucai_client/transaction/domain/value_objects.dart';

class _MockRemote extends Mock implements TransactionRemoteDataSource {}
class _MockTxnRepo extends Mock implements TransactionRepository {}

final getIt = GetIt.instance;

/// 远端的样例实体(远端替身的返回值)。
final remoteTxn = Transaction(
  id: 'remote-t1',
  transactionDate: DateTime(2026, 9, 3),
  description: '远端午餐',
  entries: const <TransactionEntry>[
    TransactionEntry(
        id: 're1', accountId: 'acc-food', debitCents: 5000, creditCents: 0),
    TransactionEntry(
        id: 're2', accountId: 'acc-cash', debitCents: 0, creditCents: 5000),
  ],
  version: 3,
);

void main() {
  late _MockRemote remote;
  late db.AppDatabase database;
  late SessionModeTracker tracker;
  late TransactionLocalDataSource local;
  late TransactionRepositoryImpl repo;
  late String cash;
  late String food;

  final sampleDate = DateTime(2026, 9, 3);

  // 双分录写所需的两个账户(照 write_integrity_test 的 seedAccount 范式)。
  Future<String> seedAccount(String name, int type, {int balance = 100000}) {
    final id = 'acc-$name';
    return database.accountDao.getAccountById(id).then((existing) async {
      if (existing != null) return id;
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
    });
  }

  RecordExpenseParams params() => RecordExpenseParams(
        transactionDate: sampleDate,
        description: '午餐',
        expenseAccountId: food,
        assetAccountId: cash,
        amountCents: 5000,
      );

  setUp(() async {
    remote = _MockRemote();
    database = db.AppDatabase(NativeDatabase.memory());
    local = TransactionLocalDataSource(database, BalanceLocalUpdater(database));
    tracker = SessionModeTracker();
    // F81:远端写成功之后仓库会把结果回填进镜像(这里用真的 BoundMirror)。
    repo = TransactionRepositoryImpl(remote, local, tracker, BoundMirror(database));
    // 回填之后还有一次不等待的交易模块重建:镜像从 getIt 取交易仓库,
    // 这里登记一个替身、读服务端给失败——重建什么都不做,测试里不留
    // 后台的数据库操作。
    final mirrorSource = _MockTxnRepo();
    registerFallbackValue(const ListTransactionsParams());
    when(() => mirrorSource.listFromServer(any()))
        .thenAnswer((_) async => const Left(NetworkFailure('no server in this test')));
    getIt.registerSingleton<TransactionRepository>(mirrorSource);
    cash = await seedAccount('cash', 1);
    food = await seedAccount('food', 5);
    registerFallbackValue(params());
  });

  tearDown(() async {
    await database.close();
    await getIt.reset();
  });

  test('boundRemote + NetworkFailure → 降级落本地(数据不丢)', () async {
    tracker.isGuest = false;
    when(() => remote.recordExpense(any()))
        .thenThrow(const GrpcError.unavailable('down'));

    final result = await repo.recordExpense(params());

    expect(result.isRight(), isTrue);
    verify(() => remote.recordExpense(any())).called(1);
    // 落库断言:本地管道确实持有该笔交易。
    final page = await local.list(const ListTransactionsParams());
    expect(page.transactions, hasLength(1));
    expect(page.transactions.first.description, '午餐');
  });

  test('boundRemote + ValidationFailure → 不降级,本地无写入', () async {
    tracker.isGuest = false;
    when(() => remote.recordExpense(any()))
        .thenThrow(const GrpcError.invalidArgument('bad amount'));

    final result = await repo.recordExpense(params());

    expect(result.fold((l) => l, (_) => null), isA<ValidationFailure>());
    final page = await local.list(const ListTransactionsParams());
    expect(page.transactions, isEmpty);
  });

  test('guest → 本地写,零远端调用(R6 行为不变)', () async {
    final result = await repo.recordExpense(params());

    expect(result.isRight(), isTrue);
    verifyNoMoreInteractions(remote);
    final page = await local.list(const ListTransactionsParams());
    expect(page.transactions, hasLength(1));
  });

  test('boundOfflineLocal(connectivity 断网)→ 本地写,零远端调用', () async {
    tracker
      ..isGuest = false
      ..online = false;
    final result = await repo.recordExpense(params());

    expect(result.isRight(), isTrue);
    verifyNoMoreInteractions(remote);
    final page = await local.list(const ListTransactionsParams());
    expect(page.transactions, hasLength(1));
  });

  test('boundRemote 远端成功 → 返回远端结果;本机镜像多了这一行(已同步)',
      () async {
    tracker.isGuest = false;
    when(() => remote.recordExpense(any())).thenAnswer((_) async => remoteTxn);

    final result = await repo.recordExpense(params());

    expect(result.isRight(), isTrue);
    expect(result.toIterable().single.id, 'remote-t1');
    verify(() => remote.recordExpense(any())).called(1);
    // F81(ADR-14):远端写成功之后回填进本机镜像——只动这一行,不重建整表。
    final head = await database.transactionDao.getTransactionById('remote-t1');
    expect(head!.syncState, SyncState.synced);
    expect(head.description, '远端午餐');
    final page = await local.list(const ListTransactionsParams());
    expect(page.transactions.map((t) => t.id), ['remote-t1']);
  });

  test('boundRemote 编辑一笔待上传 → 走本机,行保持待上传,远端零调用', () async {
    tracker.isGuest = false;
    // 断网时记下的、还没上行的一笔。
    final pending = await local.recordExpense(params(), markPending: true);

    final result = await repo.update(UpdateTransactionParams(
      id: pending.id,
      version: pending.version,
      description: '午餐（改）',
      entries: pending.entries,
    ));

    expect(result.isRight(), isTrue);
    verifyNoMoreInteractions(remote);
    final head = await database.transactionDao.getTransactionById(pending.id);
    expect(head!.syncState, SyncState.pending);
    expect(head.description, '午餐（改）');
  });

  test('boundRemote 删除一笔待上传 → 本机硬删加墓碑,远端零调用', () async {
    tracker.isGuest = false;
    final pending = await local.recordExpense(params(), markPending: true);

    final result = await repo.delete(pending.id);

    expect(result.isRight(), isTrue);
    verifyNoMoreInteractions(remote);
    expect(await database.transactionDao.getTransactionById(pending.id), isNull);
    final tombstones = await database.syncTombstoneDao.getAllTombstones();
    expect(tombstones.map((t) => (t.module, t.entityId)),
        [(SyncModule.transaction, pending.id)]);
  });
}
