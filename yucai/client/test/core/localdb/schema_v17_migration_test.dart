// schema v16→v17 迁移测试(F76 按日计息规则):Debts 加 interest_rule(INTEGER
// NOT NULL DEFAULT 0 = 按期,存量行行为零变化)。机制照 schema_v13_migration_test
// 先例:v17 建库并埋行,剥离 v17 增量(DROP 新列)+ 版本回拨 16 得忠实 v16 旧库,
// 重开触发 onUpgrade(16→17)断言;同时钉「重复启动无副作用」与「新写入的值往返」。
import 'dart:io';

import 'package:drift/drift.dart' hide Column, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:yucai_client/core/localdb/app_database.dart';

void main() {
  late Directory dir;
  late File file;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('yucai_v17_migration');
    file = File('${dir.path}/mig.db');
  });

  tearDown(() => dir.deleteSync(recursive: true));

  /// v16 旧库(带一行债务、两行期次)→ 重开迁移到 v17。
  Future<AppDatabase> migrateV16ToV17() async {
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
    // 2) 伪造 v16 旧库:剥离 v17 增量列 + 版本回拨 16。
    {
      final db = AppDatabase(NativeDatabase(file));
      await db
          .customStatement('ALTER TABLE debts DROP COLUMN interest_rule');
      await db.customStatement('PRAGMA user_version = 16');
      await db.close();
    }
    // 3) 重开:onUpgrade(16→17) 补列(DEFAULT 0 = 按期)。
    final db = AppDatabase(NativeDatabase(file));
    addTearDown(() => db.close());
    await db.customSelect('SELECT 1').get();
    return db;
  }

  Future<int> userVersion(AppDatabase db) async =>
      (await db.customSelect('PRAGMA user_version').getSingle())
          .read<int>('user_version');

  test('v16→v17 迁移:debts 多出 interest_rule 列,存量行是 0,期表零丢失', () async {
    final db = await migrateV16ToV17();
    expect(await userVersion(db), greaterThanOrEqualTo(17),
        reason: 'schemaVersion 必须 ≥ 17 才会触发本步迁移(F77 起库版本更高)');
    final row = (await db.debtDao.getDebtById('d1'))!;
    expect(row.interestRule, 0);
    expect(row.counterparty, '银行');
    final schedule = await db.debtDao.getScheduleByDebt('d1');
    expect(schedule, hasLength(2));
    expect(schedule.first.interestCents, 12000);
  });

  test('迁移幂等:重复启动无副作用', () async {
    final first = await migrateV16ToV17();
    expect(await userVersion(first), greaterThanOrEqualTo(17),
        reason: 'schemaVersion 必须 ≥ 17 才会触发本步迁移(F77 起库版本更高)');
    await first.close();
    // 再开两次:版本不动、数据不丢不重。
    for (var i = 0; i < 2; i++) {
      final again = AppDatabase(NativeDatabase(file));
      await again.customSelect('SELECT 1').get();
      expect(await userVersion(again), greaterThanOrEqualTo(17));
      expect((await again.debtDao.getDebtById('d1'))!.interestRule, 0);
      expect(await again.debtDao.getScheduleByDebt('d1'), hasLength(2));
      await again.close();
    }
  });

  test('新写入的行往返(按期 / 按日计息);缺省是按期', () async {
    final db = await migrateV16ToV17();
    Future<void> insert(String id, Value<int> rule) =>
        db.debtDao.insertDebt(DebtsCompanion.insert(
          id: id,
          accountId: 'a1',
          counterparty: '银行$id',
          interestRate: 0.144,
          amortizationMethod: 1,
          startDate: DateTime.utc(2026, 12, 5),
          dueDate: DateTime.utc(2028, 12, 5),
          totalPrincipalCents: 1000000,
          debtType: 1,
          subtype: 'credit_loan',
          contact: '',
          contractRef: '',
          interestRule: rule,
          version: 1,
          createdAt: DateTime.utc(2026, 12, 6),
          updatedAt: DateTime.utc(2026, 12, 6),
        ));
    await insert('d2', const Value(0));
    await insert('d3', const Value(1));
    await insert('d4', const Value.absent());
    expect((await db.debtDao.getDebtById('d2'))!.interestRule, 0);
    expect((await db.debtDao.getDebtById('d3'))!.interestRule, 1);
    expect((await db.debtDao.getDebtById('d4'))!.interestRule, 0);
  });
}
