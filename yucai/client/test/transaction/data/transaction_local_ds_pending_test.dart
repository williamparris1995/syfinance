// F81 这一行在本机是不是待上传(spec FR-1,design ADR-4):待上传的改动与
// 删除留在本机、不再发往远端——写路由靠这个判断。本机没有这一行时是
// false(删一笔远端有、本机没有的交易,仍走远端)。
import 'package:flutter_test/flutter_test.dart';

import 'package:yucai_client/account/domain/value_objects.dart';
import 'package:yucai_client/core/localdb/app_database.dart' as db;
import 'package:yucai_client/transaction/data/transaction_local_ds.dart';
import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_repository.dart';

import 'txn_ds_test_support.dart';

void main() {
  late db.AppDatabase database;
  late TransactionLocalDataSource ds;
  late String cash;
  late String food;

  setUp(() async {
    database = newMemoryDb();
    ds = newDs(database);
    final accounts = database.accountDao;
    cash = await seedAccount(accounts, 'cash', AccountType.asset);
    food = await seedAccount(accounts, 'food', AccountType.expense);
  });

  tearDown(() => database.close());

  group('是不是待上传(F81 / FR-1)', () {
    test('离线记下的是 true;游客记下的与镜像重建的是 false;本机没有的是 false',
        () async {
      final pending = await ds.recordTransaction(
        RecordTransactionParams(
          transactionDate: DateTime.utc(2026, 12, 10),
          description: '离线记的',
          entries: [
            TransactionEntry(accountId: cash, debitCents: 1000, creditCents: 0),
            TransactionEntry(accountId: food, debitCents: 0, creditCents: 1000),
          ],
        ),
        markPending: true,
      );
      final guest = await seedTxn(ds, DateTime.utc(2026, 12, 10), '游客记的', [
        (cash, 2000, 0),
        (food, 0, 2000),
      ]);
      await seedMirrorTxn(
        database,
        Transaction(
          id: 'mirror-1',
          transactionDate: DateTime.utc(2026, 12, 10),
          description: '镜像重建的',
          entries: [
            TransactionEntry(
                id: 'mirror-1-out',
                accountId: cash,
                debitCents: 3000,
                creditCents: 0),
            TransactionEntry(
                id: 'mirror-1-in',
                accountId: food,
                debitCents: 0,
                creditCents: 3000),
          ],
        ),
      );

      expect(await ds.isPending(pending.id), isTrue);
      expect(await ds.isPending(guest.id), isFalse);
      expect(await ds.isPending('mirror-1'), isFalse);
      expect(await ds.isPending('no-such-transaction'), isFalse);
    });

    test('上行成功回写之后是 false', () async {
      final pending = await ds.recordTransaction(
        RecordTransactionParams(
          transactionDate: DateTime.utc(2026, 12, 10),
          description: '离线记的',
          entries: [
            TransactionEntry(accountId: cash, debitCents: 1000, creditCents: 0),
            TransactionEntry(accountId: food, debitCents: 0, creditCents: 1000),
          ],
        ),
        markPending: true,
      );
      expect(await ds.isPending(pending.id), isTrue);

      await database.transactionDao
          .markTransactionsSynced({pending.id: pending.version});

      expect(await ds.isPending(pending.id), isFalse);
    });
  });
}
