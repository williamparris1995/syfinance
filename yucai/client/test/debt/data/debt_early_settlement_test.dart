// F77 提前结清:数据层测试。本任务只放「读回」一条(表列 settlement_txn_id
// → 实体字段 settlementTransactionId);夹具(内存库、交易/债务数据源、三个
// 账户)为后续任务的结清事务测试预搭。
//
// 断言值手写,不经被测代码推导;「今天」一律经参数传入(固定日期)。
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:yucai_client/core/localdb/app_database.dart' as db;
import 'package:yucai_client/debt/data/debt_local_ds.dart';
import 'package:yucai_client/debt/domain/entities/debt_entity.dart';
import 'package:yucai_client/debt/domain/value_objects.dart';
import 'package:yucai_client/transaction/data/balance_updater.dart';
import 'package:yucai_client/transaction/data/transaction_local_ds.dart';

void main() {
  late db.AppDatabase database;
  late DebtLocalDataSource debts;

  /// 账户夹具(照 debt_repayment_day_test.dart 的 seedAccount,多带一个余额)。
  Future<void> seedAccount(
      db.AppDatabase on, String id, String name, int type, int balance) {
    final dao = on.accountDao;
    return dao.insertAccount(db.AccountsCompanion.insert(
      id: id,
      name: name,
      accountType: type,
      category: type == 2 ? 9 : 1, // liability→otherLiability;asset→savings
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
  }

  setUp(() async {
    database = db.AppDatabase(NativeDatabase.memory());
    debts = DebtLocalDataSource(
        database,
        TransactionLocalDataSource(
            database, BalanceLocalUpdater(database)));

    // 三个固定账户:储蓄卡(资产,有余额)/ 应收账款(资产)/ 贷款户(负债)。
    await seedAccount(database, 'acc-cash', '储蓄卡', 1, 3048376);
    await seedAccount(database, 'acc-lent', '应收账款', 1, 0);
    await seedAccount(database, 'acc-loan', '贷款户', 2, 0);
  });

  tearDown(() => database.close());

  /// 一笔等额本金、利率 0 的借款:2026-12-05 起,按到期日排期。
  Future<Debt> makeLoan() => debts.create(
        accountId: 'acc-loan',
        counterparty: '微粒贷',
        interestRate: 0,
        amortizationIndex: 1, // equalPrincipal
        startDate: DateTime.utc(2026, 12, 5),
        dueDate: DateTime.utc(2028, 12, 5),
        totalPrincipalCents: 1000000,
        type: DebtType.borrowedIn,
      );

  test('列里有值的行,读出来 debt.settlementTransactionId 就是它', () async {
    final d = await makeLoan();
    // 经 debtDao 直接落结清交易 id(结清事务由后续任务接手,这里只钉读回)。
    await database.debtDao.updateDebt(db.DebtsCompanion(
      id: Value(d.id),
      settlementTxnId: const Value('txn-settle'),
    ));

    final detail = await debts.get(d.id);
    expect(detail.debt.settlementTransactionId, 'txn-settle');
  });

  // 按结清交易 id 反查(F77,撤销结清的定位口):三个面都手写期望值 ——
  // 写了标记的行按标记查得到且就是那笔;别的 id 查不到;没写标记的行不会被
  // 任何 id 查到(拿它自己的 id 当结清交易 id 也是空)。
  test('按结清交易 id 反查:写了标记的行查得到,别的 id 与没标记的行都查不到',
      () async {
    final d = await makeLoan();
    await database.debtDao.updateDebt(db.DebtsCompanion(
      id: Value(d.id),
      settlementTxnId: const Value('txn-settle'),
    ));

    // 面 1:写了标记,按标记查得到,行就是那笔债务。
    final hit = await database.debtDao.getDebtBySettlementTxnId('txn-settle');
    expect(hit!.id, d.id);
    // 面 2:别的 id 查不到。
    expect(await database.debtDao.getDebtBySettlementTxnId('txn-other'),
        isNull);
    // 面 3:没写标记的行,拿它的 id 当结清交易 id 去查,也是空。
    final plain = await makeLoan();
    expect(await database.debtDao.getDebtBySettlementTxnId(plain.id), isNull);
  });
}
