// F81 本机查询测试的共用夹具:内存 drift 库 + 种子账户 / 种子交易。
// 既有测试各自带着局部夹具,不动;F81 新增的三个本机查询测试文件共用这一份。
import 'package:drift/native.dart';

import 'package:yucai_client/account/domain/value_objects.dart';
import 'package:yucai_client/binding/data/mirror_mappers.dart';
import 'package:yucai_client/core/localdb/app_database.dart' as db;
import 'package:yucai_client/core/localdb/daos/account_dao.dart';
import 'package:yucai_client/transaction/data/balance_updater.dart';
import 'package:yucai_client/transaction/data/transaction_local_ds.dart';
import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_repository.dart';

db.AppDatabase newMemoryDb() => db.AppDatabase(NativeDatabase.memory());

TransactionLocalDataSource newDs(db.AppDatabase database) =>
    TransactionLocalDataSource(database, BalanceLocalUpdater(database));

/// 种子账户。账户类型按备份契约存「枚举下标 + 1」(1 资产、2 负债、
/// 3 权益、4 收入、5 支出),与 account_local_ds 的写入口径相同;id 是
/// `acc-<名字>`。
Future<String> seedAccount(
    AccountDao accounts, String name, AccountType type) async {
  final id = 'acc-$name';
  await accounts.insertAccount(db.AccountsCompanion.insert(
    id: id,
    name: name,
    accountType: type.index + 1,
    category: AccountCategory.savings.index + 1,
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
    createdAt: DateTime.utc(2026, 1, 1),
    updatedAt: DateTime.utc(2026, 1, 1),
  ));
  return id;
}

/// 种子交易:走数据层真实的写入路径,借方 / 贷方分录显式给定。
///
/// 借贷方向照应用真实的写入口径:支出 = 借支出账户 / 贷资产
/// (recordExpense),收入 = 借资产 / 贷收入账户(recordIncome)。合计只认
/// 支出账户的借方与收入账户的贷方——方向写反,这笔数据就不是它名字所说
/// 的那类交易。
Future<Transaction> seedTxn(TransactionLocalDataSource ds, DateTime date,
    String description, List<(String accountId, int debit, int credit)> legs) {
  return ds.recordTransaction(RecordTransactionParams(
    transactionDate: date,
    description: description,
    entries: [
      for (final (accountId, debit, credit) in legs)
        TransactionEntry(
            accountId: accountId, debitCents: debit, creditCents: credit),
    ],
  ));
}

/// 照镜像重建的写法落一笔交易(`mirrorTransactionToRow` / `mirrorEntryToRow`):
/// 日期存成 UTC 瞬间,同步状态是已同步。用来验证「镜像写入的 UTC 零点」
/// 这种存储形态。
Future<void> seedMirrorTxn(db.AppDatabase database, Transaction t) async {
  await database.transactionDao.insertTransaction(mirrorTransactionToRow(t));
  for (final e in t.entries) {
    await database.transactionDao.insertEntry(mirrorEntryToRow(t.id, e));
  }
}
