// F75 独立还款日:数据层 create/update 带上还款日(本机列 billing_day),读回
// 时映射到实体。
//
// 期望日期按 spec FR-3(新建:首期 = 起始日次月的还款日)、FR-5(编辑:已还期次
// 不动,未还期次按新还款日重排)、FR-6(关库重开不丢)、FR-7(卡贷的账单日不受
// 影响)手写,不经被测代码推导。
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:yucai_client/core/localdb/app_database.dart' as db;
import 'package:yucai_client/debt/data/debt_local_ds.dart';
import 'package:yucai_client/debt/domain/entities/debt_entity.dart';
import 'package:yucai_client/debt/domain/value_objects.dart';
import 'package:yucai_client/transaction/data/balance_updater.dart';
import 'package:yucai_client/transaction/data/transaction_local_ds.dart';

String iso(PaymentEntry e) =>
    e.paymentDate.toIso8601String().substring(0, 10);

/// 期表快照:各行的 id 与日期(重排会换 id,不重排则逐行相同)。
List<(String, String)> rowsOf(DebtDetail detail) =>
    detail.schedule.map((e) => (e.id, iso(e))).toList();

void main() {
  late db.AppDatabase database;
  late DebtLocalDataSource debts;

  Future<void> seedAccount(
      db.AppDatabase on, String id, String name, int type) {
    final dao = on.accountDao;
    return dao.insertAccount(db.AccountsCompanion.insert(
      id: id,
      name: name,
      accountType: type,
      category: type == 2 ? 9 : 1, // liability→otherLiability;asset→savings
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

  setUp(() async {
    database = db.AppDatabase(NativeDatabase.memory());
    debts = DebtLocalDataSource(
        database,
        TransactionLocalDataSource(
            database, BalanceLocalUpdater(database)));

    await seedAccount(database, 'acc-cash', '现金', 1);
    await seedAccount(database, 'acc-loan', '贷款户', 2);
  });

  tearDown(() => database.close());

  /// 一笔等额本金、利率 0 的借款:2026-12-05 起,按到期日排期。
  Future<Debt> makeLoan({
    int billingDay = 0,
    required DateTime due,
    DebtLocalDataSource? ds,
  }) =>
      (ds ?? debts).create(
        accountId: 'acc-loan',
        counterparty: '微粒贷',
        interestRate: 0,
        amortizationIndex: 1, // equalPrincipal
        startDate: DateTime.utc(2026, 12, 5),
        dueDate: due,
        totalPrincipalCents: 1000000,
        type: DebtType.borrowedIn,
        billingDay: billingDay,
      );

  /// 前 [n] 期直接落「已还」标记(照 debt_local_ds_test.dart 的做法,不走记账)。
  Future<void> payFirst(DebtDetail detail, int n) async {
    for (final e in detail.schedule.take(n)) {
      await (database.update(database.paymentScheduleEntries)
            ..where((t) => t.id.equals(e.id)))
          .write(db.PaymentScheduleEntriesCompanion(
        paid: const Value(true),
        paidCents: Value(e.totalCents),
        transactionId: const Value('txn-frozen'),
      ));
    }
  }

  /// 直接改一期的日期(模拟手工改期;标记已还由 [payFirst] 负责)。
  Future<void> moveEntry(PaymentEntry e, DateTime date) async {
    await (database.update(database.paymentScheduleEntries)
          ..where((t) => t.id.equals(e.id)))
        .write(db.PaymentScheduleEntriesCompanion(
      paymentDate: Value(date),
    ));
  }

  Future<int> billingDayInDb(String id) async =>
      (await database.debtDao.getDebtById(id))!.billingDay;

  group('F75 数据层 · 新建', () {
    test('create 带还款日 10:24 期,首期 2027-01-10,末期 2028-12-10,到期日等于末期',
        () async {
      final d = await makeLoan(
          billingDay: 10, due: DateTime.utc(2028, 12, 10));
      final detail = await debts.get(d.id);
      expect(detail.schedule, hasLength(24));
      expect(iso(detail.schedule.first), '2027-01-10');
      expect(iso(detail.schedule[22]), '2028-11-10');
      expect(iso(detail.schedule.last), '2028-12-10');
      expect(d.dueDate, DateTime.utc(2028, 12, 10));
      expect(d.billingDay, 10);
      expect(detail.debt.billingDay, 10);
      expect(await billingDayInDb(d.id), 10);
    });

    test('还款日不改变每期金额', () async {
      final a = await debts
          .get((await makeLoan(due: DateTime.utc(2028, 12, 5))).id);
      final b = await debts.get(
          (await makeLoan(billingDay: 10, due: DateTime.utc(2028, 12, 10)))
              .id);
      expect(
          b.schedule.map((e) => e.totalCents), a.schedule.map((e) => e.totalCents));
    });

    test('关闭后重新打开:还款日仍是 10', () async {
      final dir = await Directory.systemTemp.createTemp('yucai_f75_repayday');
      final file = File('${dir.path}/yucai.db');
      DebtLocalDataSource open(db.AppDatabase on) => DebtLocalDataSource(
          on, TransactionLocalDataSource(on, BalanceLocalUpdater(on)));

      // 内存库关了就没了;这条验证的是落盘之后的读回,所以换文件库。
      final first = db.AppDatabase(NativeDatabase(file));
      final String id;
      try {
        await seedAccount(first, 'acc-cash', '现金', 1);
        await seedAccount(first, 'acc-loan', '贷款户', 2);
        id = (await makeLoan(
                billingDay: 10,
                due: DateTime.utc(2028, 12, 10),
                ds: open(first)))
            .id;
      } finally {
        await first.close();
      }

      final second = db.AppDatabase(NativeDatabase(file));
      try {
        final detail = await open(second).get(id);
        expect(detail.debt.billingDay, 10);
        expect(iso(detail.schedule.first), '2027-01-10');
      } finally {
        await second.close();
        dir.deleteSync(recursive: true);
      }
    });
  });

  group('F75 数据层 · 编辑', () {
    test('update 改还款日 10 → 15:前 3 期不动,未还 21 期从 2027-04-15 起,到期 2028-12-15',
        () async {
      final d = await makeLoan(
          billingDay: 10, due: DateTime.utc(2028, 12, 10));
      await payFirst(await debts.get(d.id), 3);

      final updated = await debts.update(
          id: d.id,
          counterparty: '微粒贷',
          interestRate: 0,
          version: d.version,
          dueDate: DateTime.utc(2028, 12, 15),
          billingDay: 15);

      final detail = await debts.get(d.id);
      expect(detail.schedule.take(3).map(iso),
          ['2027-01-10', '2027-02-10', '2027-03-10']);
      expect(detail.schedule.take(3).every((e) => e.paid), isTrue);
      expect(detail.schedule.skip(3), hasLength(21));
      expect(iso(detail.schedule[3]), '2027-04-15');
      expect(iso(detail.schedule.last), '2028-12-15');
      expect(updated.dueDate, DateTime.utc(2028, 12, 15));
      expect(updated.billingDay, 15);
      expect(await billingDayInDb(d.id), 15);
      final paidPrincipal =
          detail.schedule.take(3).fold<int>(0, (a, e) => a + e.principalCents);
      expect(detail.schedule.skip(3).fold<int>(0, (a, e) => a + e.principalCents),
          1000000 - paidPrincipal);
    });

    test('update 清空还款日:第 4 期 2027-04-10,此后每月 10 日,到期 2028-12-10',
        () async {
      final d = await makeLoan(
          billingDay: 10, due: DateTime.utc(2028, 12, 10));
      await payFirst(await debts.get(d.id), 3);

      final updated = await debts.update(
          id: d.id,
          counterparty: '微粒贷',
          interestRate: 0,
          version: d.version,
          dueDate: DateTime.utc(2028, 12, 10),
          billingDay: 0);

      final detail = await debts.get(d.id);
      expect(detail.schedule, hasLength(24));
      expect(iso(detail.schedule[3]), '2027-04-10');
      expect(iso(detail.schedule[23]), '2028-12-10');
      expect(updated.billingDay, 0);
      expect(await billingDayInDb(d.id), 0);
    });

    test('update 不传 billingDay:这一列不变,期表不重排', () async {
      final d = await makeLoan(
          billingDay: 10, due: DateTime.utc(2028, 12, 10));
      final before = await debts.get(d.id);

      final updated = await debts.update(
          id: d.id,
          counterparty: '微粒贷(改备注)',
          interestRate: 0,
          version: d.version);

      expect(updated.billingDay, 10);
      expect(await billingDayInDb(d.id), 10);
      expect(rowsOf(await debts.get(d.id)), rowsOf(before));
    });

    test('update 传入与现值相同的还款日:不重排', () async {
      final d = await makeLoan(
          billingDay: 10, due: DateTime.utc(2028, 12, 10));
      final before = await debts.get(d.id);

      await debts.update(
          id: d.id,
          counterparty: '微粒贷',
          interestRate: 0,
          version: d.version,
          billingDay: 10);

      expect(rowsOf(await debts.get(d.id)), rowsOf(before));
    });

    test('最后一个已还期次被手工改过日期:从它之后一个月的还款日起排', () async {
      final d = await makeLoan(
          billingDay: 10, due: DateTime.utc(2028, 12, 10));
      final detail = await debts.get(d.id);
      await moveEntry(detail.schedule[2], DateTime.utc(2027, 4, 10));
      await payFirst(detail, 3);

      await debts.update(
          id: d.id,
          counterparty: '微粒贷',
          interestRate: 0,
          version: d.version,
          dueDate: DateTime.utc(2028, 12, 15),
          billingDay: 15);

      final after = await debts.get(d.id);
      // 已还 3 期原样;未还期次不是按期次序号(第 4 期 → 4 月 15 日),而是从
      // 最后一个已还期次(4 月 10 日)之后一个月的还款日起。
      expect(after.schedule.take(3).map(iso),
          ['2027-01-10', '2027-02-10', '2027-04-10']);
      expect(iso(after.schedule[3]), '2027-05-15');
      expect(iso(after.schedule.last), '2028-12-15');
      expect(after.schedule, hasLength(23));
    });

    test('编辑卡贷不传 billingDay:账单日仍是 5,期表不变', () async {
      final d = await debts.create(
        accountId: 'acc-loan',
        counterparty: 'e招贷',
        interestRate: 0.072,
        amortizationIndex: 0,
        startDate: DateTime.utc(2026, 9, 10),
        dueDate: DateTime.utc(2026, 9, 10), // 按期数模式由 DS 推导覆写
        totalPrincipalCents: 5000000,
        type: DebtType.borrowedIn,
        subtype: DebtSubtypes.cardLoan,
        termPeriods: 3,
        billingDay: 5,
        flatFeeCents: 30000,
      );
      final before = await debts.get(d.id);
      expect(before.debt.billingDay, 5);
      expect(before.schedule.map(iso), ['2026-10-05', '2026-11-05', '2026-12-05']);

      final updated = await debts.update(
          id: d.id,
          counterparty: 'e招贷(改备注)',
          interestRate: 0.072,
          version: d.version,
          subtype: DebtSubtypes.cardLoan);

      expect(updated.billingDay, 5);
      expect(await billingDayInDb(d.id), 5);
      expect(rowsOf(await debts.get(d.id)), rowsOf(before));
    });

    test('普通债务改成卡贷分类并传 0:还款日清掉,未还期次按普通摊销重排', () async {
      final d = await makeLoan(
          billingDay: 10, due: DateTime.utc(2028, 12, 10));

      final updated = await debts.update(
          id: d.id,
          counterparty: '微粒贷',
          interestRate: 0,
          version: d.version,
          subtype: DebtSubtypes.cardLoan,
          dueDate: DateTime.utc(2028, 12, 5),
          billingDay: 0);

      expect(await billingDayInDb(d.id), 0);
      final detail = await debts.get(d.id);
      expect(detail.schedule, hasLength(24));
      expect(iso(detail.schedule.first), '2027-01-05');
      expect(iso(detail.schedule.last), '2028-12-05');
      expect(updated.dueDate, DateTime.utc(2028, 12, 5));
    });
  });
}
