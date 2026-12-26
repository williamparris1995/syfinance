// schema v17→v18 迁移测试(F77 提前结清):Debts 加 settlement_txn_id(可空
// text,空 = 没有做过提前结清,存量行为空不回填)。机制照 schema_v17_migration_test
// 先例:v18 建库并埋行,剥离 v18 增量(DROP 新列)+ 版本回拨 17 得忠实 v17 旧库,
// 重开触发 onUpgrade(17→18)断言;同时钉「重复启动无副作用」。
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:yucai_client/core/localdb/app_database.dart';

void main() {
  late Directory dir;
  late File file;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('yucai_v18_migration');
    file = File('${dir.path}/mig.db');
  });

  tearDown(() => dir.deleteSync(recursive: true));

  /// v17 旧库(带一行债务、两行期次)→ 重开迁移到 v18。
  Future<AppDatabase> migrateV17ToV18() async {
    // 1) 当前结构建库 + 埋存量数据(迁移零丢断言素材)。
    {
      final db = AppDatabase(NativeDatabase(file));
      await db.debtDao.insertDebt(DebtsCompanion.insert(
        id: 'd1',
        accountId: 'a1',
        counterparty: '银行',
        interestRate: 0.144,
        amortizationMethod: 1,
        startDate: DateTime.utc(2026, 12, 5),
        dueDate: DateTime.utc(2028, 12, 5),
        totalPrincipalCents: 1000000,
        debtType: 1,
        subtype: 'credit_loan',
        contact: '',
        contractRef: '',
        version: 1,
        createdAt: DateTime.utc(2026, 12, 5),
        updatedAt: DateTime.utc(2026, 12, 5),
      ));
      for (var i = 1; i <= 2; i++) {
        await db.debtDao.insertScheduleEntry(PaymentScheduleEntriesCompanion.insert(
          id: 's$i',
          debtId: 'd1',
          paymentDate: DateTime.utc(2027, i, 5),
          principalCents: 36202,
          interestCents: 12000,
          totalCents: 48202,
          paidCents: 0,
          paid: false,
        ));
      }
      await db.close();
    }
    // 2) 伪造 v17 旧库:剥离 v18 增量列 + 版本回拨 17。
    {
      final db = AppDatabase(NativeDatabase(file));
      await db
          .customStatement('ALTER TABLE debts DROP COLUMN settlement_txn_id');
      await db.customStatement('PRAGMA user_version = 17');
      await db.close();
    }
    // 3) 重开:onUpgrade(17→18) 补列(可空,存量行 = 空)。
    final db = AppDatabase(NativeDatabase(file));
    addTearDown(() => db.close());
    await db.customSelect('SELECT 1').get();
    return db;
  }

  Future<int> userVersion(AppDatabase db) async =>
      (await db.customSelect('PRAGMA user_version').getSingle())
          .read<int>('user_version');

  test('v17→v18 迁移:debts 多出 settlement_txn_id 列,存量行是空,期表零丢失',
      () async {
    final db = await migrateV17ToV18();
    expect(await userVersion(db), 18);
    final row = (await db.debtDao.getDebtById('d1'))!;
    expect(row.settlementTxnId, isNull);
    expect(row.counterparty, '银行');
    // 期表零丢失:两行期次逐字段不变。
    final schedule = await db.debtDao.getScheduleByDebt('d1');
    expect(schedule, hasLength(2));
    for (var i = 0; i < 2; i++) {
      final s = schedule[i];
      expect(s.id, 's${i + 1}');
      expect(s.debtId, 'd1');
      expect(s.paymentDate, DateTime.utc(2027, i + 1, 5));
      expect(s.principalCents, 36202);
      expect(s.interestCents, 12000);
      expect(s.totalCents, 48202);
      expect(s.discountCents, 0);
      expect(s.paidCents, 0);
      expect(s.paid, isFalse);
      expect(s.transactionId, isNull);
    }
  });

  test('迁移幂等:重复启动无副作用', () async {
    final first = await migrateV17ToV18();
    expect(await userVersion(first), 18);
    await first.close();
    // 再开两次:版本不动、数据不丢不重。
    for (var i = 0; i < 2; i++) {
      final again = AppDatabase(NativeDatabase(file));
      await again.customSelect('SELECT 1').get();
      expect(await userVersion(again), 18);
      expect((await again.debtDao.getDebtById('d1'))!.settlementTxnId, isNull);
      expect(await again.debtDao.getScheduleByDebt('d1'), hasLength(2));
      await again.close();
    }
  });
}
