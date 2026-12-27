// F81 镜像测试的共用夹具:内存库、种子交易 / 标签 / 关联、登记进 getIt 的
// 仓库替身。既有测试各自带着局部夹具,不动;F81 新增的镜像测试共用这一份。
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:dartz/dartz.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';

import 'package:yucai_client/core/error/failures.dart';
import 'package:yucai_client/core/localdb/app_database.dart' as db
    hide Account, Holding, Security, Transaction;
import 'package:yucai_client/core/localdb/sync_state.dart';
import 'package:yucai_client/tag/domain/repositories/tag_repository.dart';
import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_repository.dart';
import 'package:yucai_client/transaction/domain/value_objects.dart';

final getIt = GetIt.instance;

class MockTxnRepo extends Mock implements TransactionRepository {}

class MockTagRepo extends Mock implements TagRepository {}

/// 种子行的固定时间。
final seedTime = DateTime.utc(2026, 9, 4);

db.AppDatabase newMemoryDb() => db.AppDatabase(NativeDatabase.memory());

/// 把交易、标签两个仓库的替身登记进 getIt(镜像按模块惰性取仓库)。返回
/// 交易仓库的替身,由测试自己打桩;标签仓库的替身用 [tagRepo] 取。
MockTxnRepo registerMirrorRepos() {
  registerFallbackValue(const ListTransactionsParams());
  final txns = MockTxnRepo();
  getIt.registerSingleton<TransactionRepository>(txns);
  getIt.registerSingleton<TagRepository>(MockTagRepo());
  return txns;
}

MockTagRepo tagRepo() => getIt<TagRepository>() as MockTagRepo;

Future<void> closeMirrorDb(db.AppDatabase database) async {
  await database.close();
  await getIt.reset();
}

/// 本机一笔交易:头行(描述是 `d-<id>`、版本 1)加两条平衡的分录
/// (`e-<id>-out` / `e-<id>-in`)。
Future<void> seedTxn(db.AppDatabase database, String id,
    {String state = SyncState.synced}) async {
  await database.transactionDao.insertTransaction(db.TransactionsCompanion.insert(
    id: id,
    transactionDate: seedTime,
    description: 'd-$id',
    version: 1,
    createdAt: seedTime,
    updatedAt: seedTime,
    syncState: Value(state),
  ));
  for (final (suffix, debit, credit) in const [
    ('out', 100, 0),
    ('in', 0, 100),
  ]) {
    await database.transactionDao.insertEntry(
        db.TransactionEntriesCompanion.insert(
      id: 'e-$id-$suffix',
      transactionId: id,
      accountId: 'acc',
      chartOfAccountCode: '',
      debitCents: debit,
      creditCents: credit,
      note: '',
    ));
  }
}

Future<void> seedTag(db.AppDatabase database, String id,
    {String state = SyncState.synced}) async {
  await database.tagDao.insertTag(db.TagsCompanion.insert(
    id: id,
    name: 'n-$id',
    color: '#000000',
    version: 1,
    createdAt: seedTime,
    updatedAt: seedTime,
    syncState: Value(state),
  ));
}

Future<void> linkTag(db.AppDatabase database, String txnId, String tagId) =>
    database.tagDao.insertTransactionTag(
        db.TransactionTagsCompanion.insert(transactionId: txnId, tagId: tagId));

/// 服务端返回的一笔交易:描述 `from-server`、版本 2,分录 id 是
/// `s-<id>-out` / `s-<id>-in`——与本机种子行的分录 id 不同,便于分辨。
Transaction serverTxn(String id) => Transaction(
      id: id,
      transactionDate: seedTime,
      description: 'from-server',
      version: 2,
      entries: [
        TransactionEntry(
            id: 's-$id-out', accountId: 'acc', debitCents: 100, creditCents: 0),
        TransactionEntry(
            id: 's-$id-in', accountId: 'acc', debitCents: 0, creditCents: 100),
      ],
    );

/// 服务端返回的空页。
const emptyPage = ListTransactionsResult(transactions: [], totalCount: 0);

/// 服务端返回的页,包成仓库返回的 Right。
Either<Failure, ListTransactionsResult> pageOf(
        List<Transaction> transactions) =>
    Right(ListTransactionsResult(
        transactions: transactions, totalCount: transactions.length));

/// 库里全部的头行、分录、标签关联——用来逐行比较。
Future<List<Object?>> snapshotTxns(db.AppDatabase database) async => [
      await database.transactionDao.getAllTransactions(),
      await database.transactionDao.getAllEntries(),
      await database.tagDao.getAllTransactionTags(),
    ];
