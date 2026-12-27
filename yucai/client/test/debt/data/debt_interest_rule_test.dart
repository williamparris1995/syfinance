// F76 按日计息规则:计息规则存在本机列 interest_rule 里,数据层读回时映射到
// 实体;创建与编辑带上计息规则,期表的金额经共用计算
// (debt/domain/amortization_schedule.dart)生成。
//
// 期望值按 spec FR-1、FR-3、FR-10、NFR-3 手写(单位:分),不经被测代码推导。
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:yucai_client/core/localdb/app_database.dart' as db;
import 'package:yucai_client/debt/data/debt_local_ds.dart';
import 'package:yucai_client/debt/domain/bank_plan_parser.dart';
import 'package:yucai_client/debt/domain/entities/debt_entity.dart';
import 'package:yucai_client/debt/domain/interest_rule.dart';
import 'package:yucai_client/debt/domain/value_objects.dart';
import 'package:yucai_client/transaction/data/balance_updater.dart';
import 'package:yucai_client/transaction/data/transaction_local_ds.dart';

String iso(PaymentEntry e) =>
    e.paymentDate.toIso8601String().substring(0, 10);

/// 一期的(本金, 利息, 应还)。
typedef Amounts = (int principal, int interest, int total);

Amounts amounts(PaymentEntry e) =>
    (e.principalCents, e.interestCents, e.totalCents);

/// 一期不随「已还」标记变化的身份:id、日期、三项金额。
typedef Key = (String id, String date, int principal, int interest, int total);

Key keyOf(PaymentEntry e) =>
    (e.id, iso(e), e.principalCents, e.interestCents, e.totalCents);

/// 期表快照:各行的身份与已还标记(重排会换 id,不重排则逐行相同)。
List<(Key, bool)> snapshot(DebtDetail detail) =>
    detail.schedule.map((e) => (keyOf(e), e.paid)).toList();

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
      createdAt: DateTime.utc(2026, 12, 5),
      updatedAt: DateTime.utc(2026, 12, 5),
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

  /// 一笔等额本息、年利率 14.4% 的借款(微粒贷参数):2026-12-05 起,按到期日
  /// 排期。
  Future<Debt> makeLoan({
    InterestRule interestRule = InterestRule.period,
    int billingDay = 0,
    required DateTime due,
    DebtLocalDataSource? ds,
  }) =>
      (ds ?? debts).create(
        accountId: 'acc-loan',
        counterparty: '微粒贷',
        interestRate: 0.144,
        amortizationIndex: 0, // equalPrincipalInterest
        startDate: DateTime.utc(2026, 12, 5),
        dueDate: due,
        totalPrincipalCents: 1000000,
        type: DebtType.borrowedIn,
        subtype: DebtSubtypes.creditLoan,
        billingDay: billingDay,
        interestRule: interestRule,
      );

  /// 一笔按固定手续费排期的卡贷(夹具照 debt_repayment_day_test 的卡贷组)。
  Future<Debt> makeCardLoan() => debts.create(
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

  /// 前 [n] 期直接落「已还」标记(照 debt_local_ds_test 的做法,不走记账)。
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

  /// 直接改一期的日期(模拟手工改期)。
  Future<void> moveEntry(PaymentEntry e, DateTime date) async {
    await (database.update(database.paymentScheduleEntries)
          ..where((t) => t.id.equals(e.id)))
        .write(db.PaymentScheduleEntriesCompanion(
      paymentDate: Value(date),
    ));
  }

  Future<int> interestRuleInDb(String id) async =>
      (await database.debtDao.getDebtById(id))!.interestRule;

  /// 编辑保存:只改传进来的项(与表单保存走同一个入口)。
  Future<Debt> save(Debt d,
          {String counterparty = '微粒贷',
          double interestRate = 0.144,
          InterestRule? interestRule,
          String subtype = '',
          DateTime? dueDate,
          int? billingDay}) =>
      debts.update(
        id: d.id,
        counterparty: counterparty,
        interestRate: interestRate,
        version: d.version,
        interestRule: interestRule,
        subtype: subtype,
        dueDate: dueDate,
        billingDay: billingDay,
      );

  group('F76 数据层 · 存储与读回', () {
    test('列里是 1 的行,读出来是「按日计息」;0 是「按期」', () async {
      final d = await makeLoan(due: DateTime.utc(2028, 12, 5));
      expect((await debts.get(d.id)).debt.interestRule, InterestRule.period);
      await (database.update(database.debts)
            ..where((t) => t.id.equals(d.id)))
          .write(const db.DebtsCompanion(interestRule: Value(1)));
      expect((await debts.get(d.id)).debt.interestRule, InterestRule.daily);
    });
  });

  group('F76 数据层 · 新建', () {
    test('create 带按日计息、还款日 10:落库期表就是微粒贷验收数字', () async {
      final d = await makeLoan(
          interestRule: InterestRule.daily,
          billingDay: 10,
          due: DateTime.utc(2028, 12, 10));
      final detail = await debts.get(d.id);
      expect(d.interestRule, InterestRule.daily);
      expect(await interestRuleInDb(d.id), 1);
      expect(detail.schedule, hasLength(24));
      expect(iso(detail.schedule.first), '2027-01-10');
      expect(amounts(detail.schedule[0]), (34376, 14000, 48376));
      expect(amounts(detail.schedule[1]), (36402, 11974, 48376));
      expect(iso(detail.schedule[23]), '2028-12-10');
      expect(amounts(detail.schedule[23]), (47813, 574, 48387));
      expect(detail.schedule.fold(0, (a, e) => a + e.principalCents), 1000000);
      expect(detail.schedule.fold(0, (a, e) => a + e.interestCents), 161035);
    });

    // R24 Done criteria 第 5 条:「导入银行计划」对指定了还款日的贷款可按日期
    // 匹配(2026-12-27 收官时补的回归钉;行为改之前就有,这条改前就是绿的)。
    test('指定还款日的贷款导入银行计划:按日期匹配上落在还款日的期次', () async {
      final d = await makeLoan(
          interestRule: InterestRule.daily,
          billingDay: 10,
          due: DateTime.utc(2028, 12, 10));
      final before = await debts.get(d.id);
      final r = await debts.importBankSchedule(
          debtId: d.id,
          rows: [
            BankPlanRow(
                date: DateTime.utc(2027, 1, 10),
                principalCents: 34000,
                interestCents: 14376),
            BankPlanRow(
                date: DateTime.utc(2027, 2, 10),
                principalCents: 36000,
                interestCents: 12376),
            BankPlanRow( // 借款日的日号:没有这一天的期次
                date: DateTime.utc(2027, 1, 5),
                principalCents: 1,
                interestCents: 1),
          ]);
      expect((r.applied, r.skippedPaid), (2, 0));
      expect(r.noMatch, [DateTime.utc(2027, 1, 5)]);
      final after = await debts.get(d.id);
      expect((iso(after.schedule[0]), amounts(after.schedule[0])),
          ('2027-01-10', (34000, 14376, 48376)));
      expect((iso(after.schedule[1]), amounts(after.schedule[1])),
          ('2027-02-10', (36000, 12376, 48376)));
      expect(
          snapshot(after).sublist(2), snapshot(before).sublist(2),
          reason: '银行计划没有提到的期次原样不动');
    });

    test('关闭后重新打开:计息规则仍是按日计息', () async {
      final dir = await Directory.systemTemp.createTemp('yucai_f76_rule');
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
                interestRule: InterestRule.daily,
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
        expect(detail.debt.interestRule, InterestRule.daily);
        expect(amounts(detail.schedule.first), (34376, 14000, 48376));
      } finally {
        await second.close();
        dir.deleteSync(recursive: true);
      }
    });

    test('按期的贷款期表不变:每期 482.02,第 24 期 482.03', () async {
      final detail = await debts.get(
          (await makeLoan(billingDay: 10, due: DateTime.utc(2028, 12, 10))).id);
      expect(amounts(detail.schedule.first), (36202, 12000, 48202));
      expect(detail.schedule.take(23).every((e) => e.totalCents == 48202), isTrue);
      expect(amounts(detail.schedule[23]), (47631, 572, 48203));
    });
  });

  group('F76 数据层 · 编辑', () {
    final due = DateTime.utc(2028, 12, 10);

    test('update 改成按日计息(没有已还期次):整表重排', () async {
      final d = await makeLoan(billingDay: 10, due: due);
      final before = await debts.get(d.id);

      final updated = await save(d, interestRule: InterestRule.daily);

      final after = await debts.get(d.id);
      expect(updated.interestRule, InterestRule.daily);
      expect(await interestRuleInDb(d.id), 1);
      // 整表重排:每一行都是新行;日期不变,金额是按日的数字。
      expect(
          after.schedule.map((e) => e.id).toSet().intersection(
              before.schedule.map((e) => e.id).toSet()),
          isEmpty);
      final fresh = await debts.get((await makeLoan(
              interestRule: InterestRule.daily, billingDay: 10, due: due))
          .id);
      expect(after.schedule.map(keyOf).map((k) => k.$2), fresh.schedule.map(iso));
      expect(after.schedule.map(amounts), fresh.schedule.map(amounts));
    });

    test('还过一期后从按期改成按日:第 1 期原样,未还 23 期按新规则重排(FR-10)', () async {
      final d = await makeLoan(billingDay: 10, due: due);
      final before = await debts.get(d.id);
      await payFirst(before, 1);

      await save(d, interestRule: InterestRule.daily);

      final after = await debts.get(d.id);
      expect(after.schedule, hasLength(24));
      expect(keyOf(after.schedule[0]), keyOf(before.schedule[0]));
      expect(after.schedule[0].paid, isTrue);
      expect(iso(after.schedule[1]), '2027-02-10');
      expect(amounts(after.schedule[1]), (36334, 11951, 48285));
      expect(after.schedule[2].interestCents, 10388);
      expect(iso(after.schedule[23]), '2028-12-10');
      expect(amounts(after.schedule[23]), (47714, 573, 48287));
      expect(after.schedule.skip(1).fold(0, (a, e) => a + e.principalCents),
          963798);
    });

    test('按日计息的贷款改利率 10.8%,第 1 期已还:第 2 期 467.28,第 3 期利息 77.94,第 24 期 467.26',
        () async {
      final d =
          await makeLoan(interestRule: InterestRule.daily, billingDay: 10, due: due);
      await payFirst(await debts.get(d.id), 1);

      await save(d,
          interestRate: 0.108, interestRule: InterestRule.daily);

      final after = await debts.get(d.id);
      expect(amounts(after.schedule[1]), (37748, 8980, 46728));
      expect(after.schedule[2].interestCents, 7794);
      expect(amounts(after.schedule[23]), (46309, 417, 46726));
    });

    test('规则没变只改名称:期表各行的 id 与金额都不变(已还 3 期)', () async {
      final d =
          await makeLoan(interestRule: InterestRule.daily, billingDay: 10, due: due);
      await payFirst(await debts.get(d.id), 3);
      final before = await debts.get(d.id);

      await save(d,
          counterparty: '微粒贷(改备注)',
          interestRule: InterestRule.daily);

      expect(snapshot(await debts.get(d.id)), snapshot(before));
    });

    test('update 不传 interestRule:这一列不变,期表不重排', () async {
      final d =
          await makeLoan(interestRule: InterestRule.daily, billingDay: 10, due: due);
      final before = await debts.get(d.id);

      final updated = await save(d, counterparty: '微粒贷(改备注)');

      expect(updated.interestRule, InterestRule.daily);
      expect(await interestRuleInDb(d.id), 1);
      expect(snapshot(await debts.get(d.id)), snapshot(before));
    });

    test('最后一个已还期次被手工改过日期:重排首期的天数从它算起', () async {
      final d =
          await makeLoan(interestRule: InterestRule.daily, billingDay: 10, due: due);
      final detail = await debts.get(d.id);
      await moveEntry(detail.schedule[0], DateTime.utc(2027, 1, 20));
      await payFirst(detail, 1);

      await save(d,
          interestRate: 0.108, interestRule: InterestRule.daily);

      final after = await debts.get(d.id);
      expect(iso(after.schedule[0]), '2027-01-20');
      expect(iso(after.schedule[1]), '2027-02-10');
      // 1 月 20 日到 2 月 10 日是 21 天:965,624 × 10.8% × 21 ÷ 360 = 60.83。
      // 要是按期次序号推(31 天)会得到 89.80。
      expect(after.schedule[1].interestCents, 6083);
    });

    test('卡贷编辑只改名称:账单日、固定手续费和期表都不变(NFR-3)', () async {
      final d = await makeCardLoan();
      final before = await debts.get(d.id);
      expect(before.debt.billingDay, 5);
      expect(before.schedule.map(iso), ['2026-10-05', '2026-11-05', '2026-12-05']);
      expect(amounts(before.schedule.first), (1666666, 30000, 1696666));

      final updated = await save(d,
          counterparty: 'e招贷(改备注)',
          interestRate: 0.072,
          subtype: DebtSubtypes.cardLoan);

      expect(updated.billingDay, 5);
      expect(updated.interestRule, InterestRule.period);
      final row = (await database.debtDao.getDebtById(d.id))!;
      expect(row.billingDay, 5);
      expect(row.flatFeeCents, 30000);
      expect(snapshot(await debts.get(d.id)), snapshot(before));
    });

    test('普通贷款改成卡贷分类并传按期:规则清成按期,未还期次按普通摊销重排', () async {
      final d =
          await makeLoan(interestRule: InterestRule.daily, billingDay: 10, due: due);

      await save(d,
          subtype: DebtSubtypes.cardLoan,
          dueDate: DateTime.utc(2028, 12, 5),
          billingDay: 0,
          interestRule: InterestRule.period);

      expect(await interestRuleInDb(d.id), 0);
      final detail = await debts.get(d.id);
      expect(detail.schedule, hasLength(24));
      expect(iso(detail.schedule.first), '2027-01-05');
      expect(amounts(detail.schedule.first), (36202, 12000, 48202));
      expect(iso(detail.schedule.last), '2028-12-05');
    });

    test('卡贷改成普通分类并选按日:规则存下来,期表不重排', () async {
      final d = await makeCardLoan();
      final before = await debts.get(d.id);

      final updated = await save(d,
          interestRate: 0.072,
          subtype: DebtSubtypes.creditLoan,
          dueDate: DateTime.utc(2026, 12, 5),
          interestRule: InterestRule.daily);

      expect(updated.interestRule, InterestRule.daily);
      expect(await interestRuleInDb(d.id), 1);
      expect(snapshot(await debts.get(d.id)), snapshot(before));
    });
  });

  // F76(NFR-3):利息减免的行为不变。数据层的 applyInterestWaiver 这次改成调用
  // 共用的 waiveInterest;减免金额大于 0 的路径原先没有测试走到,这里钉住两条:
  // 创建时扣一次,编辑重排后再扣一次。期望值手写(单位:分)。
  group('F76 利息减免(NFR-3)', () {
    /// 先息后本、6 期、本金 10,000.00 的借款;[billingDay] 为 0 时期次落在每月 5 日。
    Future<Debt> interestFirstLoan({
      InterestRule interestRule = InterestRule.period,
      int billingDay = 0,
      double rate = 0.144,
      required int interestWaivedCents,
    }) =>
        debts.create(
          accountId: 'acc-loan',
          counterparty: '微粒贷',
          interestRate: rate,
          amortizationIndex: 3, // interestFirst
          startDate: DateTime.utc(2026, 12, 5),
          dueDate: DateTime.utc(2027, 6, billingDay == 0 ? 5 : 10),
          totalPrincipalCents: 1000000,
          type: DebtType.borrowedIn,
          subtype: DebtSubtypes.creditLoan,
          billingDay: billingDay,
          interestRule: interestRule,
          interestWaivedCents: interestWaivedCents,
        );

    test('创建时扣减免(按期):每期利息 120.00,减免 250.00 后是 0、0、110.00、120.00…', () async {
      final d = await interestFirstLoan(interestWaivedCents: 25000);
      final s = (await debts.get(d.id)).schedule;
      expect(s, hasLength(6));
      // 减免从最早一期依次扣:120 + 120 = 240,第三期再扣 10。
      expect(s.map((e) => e.interestCents), [0, 0, 11000, 12000, 12000, 12000]);
      // 只减利息:前 5 期本金 0,末期一次还本 10,000.00。
      expect(s.take(5).map((e) => e.principalCents), everyElement(0));
      expect(s.last.principalCents, 1000000);
      expect(s.map((e) => e.totalCents), [0, 0, 11000, 12000, 12000, 1012000]);
      expect(d.interestWaivedCents, 25000);
    });

    test('创建时扣减免(按日计息、还款日 10):利息 140.00、124.00、112.00…,减免 200.00 后是 0、64.00、112.00…', () async {
      final d = await interestFirstLoan(
          interestRule: InterestRule.daily,
          billingDay: 10,
          interestWaivedCents: 20000);
      final s = (await debts.get(d.id)).schedule;
      expect(iso(s.first), '2027-01-10');
      // 140 全扣,第二期再扣 60(124 剩 64);其后各期不动。
      expect(s.map((e) => e.interestCents), [0, 6400, 11200, 12400, 12000, 12400]);
      expect(s.last.principalCents, 1000000);
    });

    test('改利率重排后减免照旧生效:年利率改成 10.8%(每天 3.00)', () async {
      final d = await interestFirstLoan(
          interestRule: InterestRule.daily,
          billingDay: 10,
          interestWaivedCents: 20000);
      final updated = await save(d, interestRate: 0.108);
      final s = (await debts.get(d.id)).schedule;
      // 每期利息 105、93、84、93、90、93;105 + 93 = 198,第三期再扣 2。
      expect(s.map((e) => e.interestCents), [0, 0, 8200, 9300, 9000, 9300]);
      expect(s.take(5).map((e) => e.principalCents), everyElement(0));
      expect(s.last.principalCents, 1000000);
      expect(updated.interestWaivedCents, 20000);
    });
  });
}
