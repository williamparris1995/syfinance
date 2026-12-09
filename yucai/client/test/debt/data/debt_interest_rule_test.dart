// F76 按日计息规则:计息规则存在本机列 interest_rule 里,数据层读回时映射到
// 实体;期表的金额经共用计算(debt/domain/amortization_schedule.dart)生成。
//
// 期望值按 spec FR-1、FR-3、FR-10、NFR-3 手写(单位:分),不经被测代码推导。
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:yucai_client/core/localdb/app_database.dart' as db;
import 'package:yucai_client/debt/data/debt_local_ds.dart';
import 'package:yucai_client/debt/domain/entities/debt_entity.dart';
import 'package:yucai_client/debt/domain/interest_rule.dart';
import 'package:yucai_client/debt/domain/value_objects.dart';
import 'package:yucai_client/transaction/data/balance_updater.dart';
import 'package:yucai_client/transaction/data/transaction_local_ds.dart';

String iso(PaymentEntry e) =>
    e.paymentDate.toIso8601String().substring(0, 10);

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
  Future<Debt> makeLoan({int billingDay = 0, required DateTime due}) =>
      debts.create(
        accountId: 'acc-loan',
        counterparty: '微粒贷',
        interestRate: 0.144,
        amortizationIndex: 0, // equalPrincipalInterest
        startDate: DateTime.utc(2026, 12, 5),
        dueDate: due,
        totalPrincipalCents: 1000000,
        type: DebtType.borrowedIn,
        billingDay: billingDay,
      );

  group('F76 计息规则(存储与读回)', () {
    test('列里是 1 的行,读出来是「按日计息」;0 是「按期」', () async {
      final d = await makeLoan(due: DateTime.utc(2028, 12, 5));
      expect((await debts.get(d.id)).debt.interestRule, InterestRule.period);
      await (database.update(database.debts)
            ..where((t) => t.id.equals(d.id)))
          .write(const db.DebtsCompanion(interestRule: Value(1)));
      expect((await debts.get(d.id)).debt.interestRule, InterestRule.daily);
    });
  });
}
