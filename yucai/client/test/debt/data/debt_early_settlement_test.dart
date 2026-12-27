// F77 提前结清:债务数据层测试 —— 结清事务、分录、结清估算读、各项拒绝、
// 结清后不能再做的操作。
//
// 断言值手写(任务简报逐字 + 由真实夹具算术独立推导),不经被测代码推导;
// 「今天」一律经参数传入(固定日期)。
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:yucai_client/core/error/failures.dart';
import 'package:yucai_client/core/localdb/app_database.dart' as db;
import 'package:yucai_client/core/localdb/sync_state.dart';
import 'package:yucai_client/core/notifications/drift_due_source.dart';
import 'package:yucai_client/core/notifications/due_target.dart';
import 'package:yucai_client/debt/data/debt_local_ds.dart';
import 'package:yucai_client/debt/data/settlement_revoker.dart';
import 'package:yucai_client/debt/domain/bank_plan_parser.dart';
import 'package:yucai_client/debt/domain/early_settlement.dart';
import 'package:yucai_client/debt/domain/entities/debt_entity.dart';
import 'package:yucai_client/debt/domain/interest_rule.dart';
import 'package:yucai_client/debt/domain/value_objects.dart';
import 'package:yucai_client/transaction/data/balance_updater.dart';
import 'package:yucai_client/transaction/data/transaction_local_ds.dart';
import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_repository.dart'
    show UpdateTransactionParams;

void main() {
  late db.AppDatabase database;
  late TransactionLocalDataSource txns;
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
    txns = TransactionLocalDataSource(
        database, BalanceLocalUpdater(database));
    debts = DebtLocalDataSource(database, txns);

    // 四个固定账户:储蓄卡(资产)/ 应收账款(资产)/ 贷款户(负债)
    // / 收款卡(资产,借出款结清的收款账户)。储蓄卡初始 1048376 = 规格
    // FR-5 场景前提「还款账户余额 20,000.00」的倒推(结清前 2000000 =
    // 1048376 + 建贷到账 1000000 − 第 1 期还款 48376;借入 create 是到账
    // 流入,简报注释「从储蓄卡转出」方向写反,控制器 2026-12-10 裁定改
    // 夹具不改期望值)。
    await seedAccount(database, 'acc-cash', '储蓄卡', 1, 1048376);
    await seedAccount(database, 'acc-lent', '应收账款', 1, 0);
    await seedAccount(database, 'acc-loan', '贷款户', 2, 0);
    await seedAccount(database, 'acc-recv', '收款卡', 1, 10500000);
  });

  tearDown(() => database.close());

  /// 微粒贷夹具:2026-12-05 起、还款日 10 号、年利率 14.4%(小数)、按日
  /// 计息的等额本息借款,24 期(2027-01-10 .. 2028-12-10);借入从储蓄卡
  /// 到账 1000000(create 双写:现金流入)。
  Future<Debt> makeLoan({
    DebtType type = DebtType.borrowedIn,
    double interestRate = 0.144,
    int principalCents = 1000000,
    int billingDay = 10,
    int interval = 1,
    int termPeriods = 0,
    DateTime? start,
    DateTime? due,
    String counterparty = '微粒贷',
    String sourceAccountId = 'acc-cash',
    String? subtype,
  }) =>
      debts.create(
        accountId: type == DebtType.borrowedIn ? 'acc-loan' : 'acc-lent',
        counterparty: counterparty,
        interestRate: interestRate,
        amortizationIndex: 0,
        startDate: start ?? DateTime.utc(2026, 12, 5),
        dueDate: due ?? DateTime.utc(2028, 12, 10),
        totalPrincipalCents: principalCents,
        type: type,
        subtype: subtype ??
            (type == DebtType.borrowedOut ? ReceivableSubtypes.business : ''),
        billingDay: billingDay,
        interval: interval,
        termPeriods: termPeriods,
        interestRule: InterestRule.daily,
        sourceAccountId: sourceAccountId,
      );

  /// 还第 1 期(48376:本金 34376 + 利息 14000),走真实记账管道。
  Future<Debt> payFirst(Debt d) async {
    final e = (await debts.get(d.id)).schedule.first;
    await debts.recordPayment(
        debtId: d.id, scheduleEntryId: e.id, fromAccountId: 'acc-cash');
    return d;
  }

  Future<int> balance(String id) async =>
      (await database.accountDao.getAccountById(id))!.currentBalanceCents;

  Future<int> balanceByName(String name) async =>
      (await database.accountDao.getAllAccounts())
          .firstWhere((a) => a.name == name)
          .currentBalanceCents;

  /// 库里的交易笔数(拒绝类测试的「没有多出交易」断言用)。
  Future<int> txnCount() async =>
      (await database.select(database.transactions).get()).length;

  /// 期次行快照:id、日期、金额、paid、paidCents、transactionId。
  List<(String, String, int, int, bool, int, String)> rowsOf(
          DebtDetail detail) =>
      [
        for (final e in detail.schedule)
          (
            e.id,
            e.paymentDate.toIso8601String(),
            e.principalCents,
            e.totalCents,
            e.paid,
            e.paidCents,
            e.transactionId,
          )
      ];

  /// 结清一笔第 1 期已还的微粒贷(2027-02-05,默认利息 10042)。
  Future<String> settlePaidLoan(
    Debt loan, {
    bool markPending = false,
    DateTime? settlementDate,
    int? interestCents,
  }) =>
      debts.settleDebt(
        debtId: loan.id,
        settlementDate: settlementDate ?? DateTime.utc(2027, 2, 5),
        counterAccountId: 'acc-cash',
        interestCents: interestCents ?? 10042,
        now: DateTime(2027, 2, 5),
        markPending: markPending,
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

  group('结清事务(FR-5、FR-7、FR-8、NFR-3)', () {
    test('微粒贷第 1 期已还,2027-02-05 以默认利息结清:交易、两个账户、利息支出',
        () async {
      final loan = await payFirst(await makeLoan());
      final txnId = await settlePaidLoan(loan);
      // 储蓄卡:结清前 2000000(种子 1048376 + 建贷到账 1000000 − 第 1 期
      // 还款 48376,规格 FR-5 场景前提);结清付 975666 → 1024334。
      expect(await balance('acc-cash'), 1024334);
      expect(await balance('acc-loan'), 0);
      // 「贷款利息」费用户:第 1 期利息 140.00 + 结清利息 100.42。
      expect(await balanceByName('贷款利息'), 24042);
      final txn = await txns.getById(txnId);
      expect((txn.description, txn.transactionDate),
          ('提前结清 微粒贷', DateTime.utc(2027, 2, 5)));
      expect(txn.totalDebitCents, 975666);
    });

    test('未还的 23 期全部转为已还,已还金额记实还,挂的是这笔交易;标记指向它',
        () async {
      final loan = await payFirst(await makeLoan());
      final txnId = await settlePaidLoan(loan);
      final detail = await debts.get(loan.id);
      // 24 期全部已还(第 1 期是此前真实还款,后 23 期是结清勾掉的)。
      expect(detail.schedule.where((e) => e.paid), hasLength(24));
      // 第 2 期实还 = 本金 36402 + 摊到的结清利息 10042;第 3 期 = 本金
      // 37969 + 0;都挂在这笔结清交易上。
      final e2 = detail.schedule[1];
      expect(e2.paidCents, 46444);
      expect(e2.transactionId, txnId);
      final e3 = detail.schedule[2];
      expect(e3.paidCents, 37969);
      expect(e3.transactionId, txnId);
      // FR-7:各期 paidCents 之和 = 第 1 期 48376 + 结清金额 975666。
      final sumPaid = detail.schedule.fold<int>(0, (a, e) => a + e.paidCents);
      expect(sumPaid, 1024042);
      expect(detail.debt.settlementTransactionId, txnId);
    });

    test('结清之后不再进入还款提醒(FR-7)', () async {
      final loan = await makeLoan(
        counterparty: '提醒用借款',
        interestRate: 0,
        billingDay: 0,
        start: DateTime.utc(2026, 1, 5),
        due: DateTime.utc(2027, 1, 5),
      );
      // 提醒源内部用真实当前时间(无可注入时钟),所以夹具期次日期都在
      // 过去;按债务 id 数「属于这笔贷款」的候选期次。
      final source = DriftDueSource(database);
      Future<int> mineCount() async =>
          (await source.unpaidDueCandidates())
              .map((c) => c.target)
              .whereType<DebtTarget>()
              .where((t) => t.debtId == loan.id)
              .length;
      expect(await mineCount(), greaterThan(0));
      await debts.settleDebt(
        debtId: loan.id,
        settlementDate: DateTime.utc(2026, 12, 10),
        counterAccountId: 'acc-cash',
        interestCents: 0,
        now: DateTime(2026, 12, 10),
      );
      expect(await mineCount(), 0);
    });

    test('结清之后待还和未付利息是 0(FR-8)', () async {
      final loan = await payFirst(await makeLoan());
      await settlePaidLoan(loan);
      final debt = (await debts.get(loan.id)).debt;
      expect(debt.unpaidInterestCents, 0);
      expect(debt.remainingPrincipalCents, 0);
    });

    test('结清再撤销:两个账户的余额和全部期次与结清前逐位相同(NFR-3)',
        () async {
      final loan = await payFirst(await makeLoan());
      final rowsBefore = rowsOf(await debts.get(loan.id));
      final cashBefore = await balance('acc-cash');
      final loanBefore = await balance('acc-loan');
      final txnId = await settlePaidLoan(loan);

      // 另建一个带回看实现的交易数据源删除这笔结清交易(撤销结清)。
      final revoker = TransactionLocalDataSource(
          database, BalanceLocalUpdater(database),
          removalListener: SettlementRemovalListener(database));
      await revoker.delete(txnId);

      expect(rowsOf(await debts.get(loan.id)), rowsBefore);
      expect(await balance('acc-cash'), cashBefore);
      expect(await balance('acc-loan'), loanBefore);
      expect((await debts.get(loan.id)).debt.settlementTransactionId, isNull);
    });

    test('修改结清交易的金额:只改交易,期次和少付利息都不变(FR-11)', () async {
      final loan = await payFirst(await makeLoan());
      final txnId = await settlePaidLoan(loan);
      final settledRows = rowsOf(await debts.get(loan.id));
      final txn = await txns.getById(txnId);
      // 经 txns.update 改:利息腿与储蓄卡腿各减 500,其余照原样(含 id)。
      final updated = await txns.update(UpdateTransactionParams(
        id: txnId,
        version: txn.version,
        transactionDate: txn.transactionDate,
        description: txn.description,
        entries: [
          for (final e in txn.entries)
            if (e.creditCents > 0)
              TransactionEntry(
                  id: e.id,
                  accountId: e.accountId,
                  debitCents: 0,
                  creditCents: e.creditCents - 500)
            else if (e.note == '利息')
              TransactionEntry(
                  id: e.id,
                  accountId: e.accountId,
                  debitCents: e.debitCents - 500,
                  creditCents: 0,
                  note: e.note)
            else
              e,
        ],
      ));
      // 交易金额变了(965624 + 9542)。
      expect(updated.totalDebitCents, 975666 - 500);
      // 期次逐位不变,贷款仍是已结清。
      final after = await debts.get(loan.id);
      expect(rowsOf(after), settledRows);
      expect(after.debt.settlementTransactionId, txnId);
      // 少付利息只看期次,不受改交易影响:计划息合计 161035 − 实收 24042。
      expect(
        savedInterestCents(
          schedule: after.schedule,
          settlementTransactionId: after.debt.settlementTransactionId,
          settled: true,
        ),
        136993,
      );
    });
  });

  group('分录(ADR-5)', () {
    test('第 1 期逾期未还、2027-01-25 结清:默认利息 197.94,贷款户归零',
        () async {
      final loan = await makeLoan(); // 不还第 1 期
      final txnId = await debts.settleDebt(
        debtId: loan.id,
        settlementDate: DateTime.utc(2027, 1, 25),
        counterAccountId: 'acc-cash',
        interestCents: 19794,
        now: DateTime(2027, 1, 25),
      );
      // 储蓄卡:结清前 2048376(种子 1048376 + 建贷到账 1000000)− 结清
      // 1019794 = 1028582。
      expect(await balance('acc-cash'), 1028582);
      // 贷款户借剩余本金 1000000(一期未还,已到期利息不冲载体)→ 归零。
      expect(await balance('acc-loan'), 0);
      // 利息支出 = 默认利息 197.94(已到期 140.00 + 尾段 15 天 57.94)。
      expect(await balanceByName('贷款利息'), 19794);
      expect((await txns.getById(txnId)).totalDebitCents, 1019794);
    });

    test('已到期期次带优惠:借贷两边相等,还款账户减少的是结清金额全额',
        () async {
      final loan = await makeLoan();
      // 经 debtDao 把第 1 期的 discount_cents 改成 1000(已到期未还期次的
      // 银行优惠,v15:毛口径 total 不含优惠列,记账实付 = total − 优惠)。
      final e1 = (await debts.get(loan.id)).schedule.first;
      await database.debtDao.updateScheduleEntry(
          db.PaymentScheduleEntriesCompanion(
        id: Value(e1.id),
        discountCents: const Value(1000),
      ));
      final txnId = await debts.settleDebt(
        debtId: loan.id,
        settlementDate: DateTime.utc(2027, 1, 25),
        counterAccountId: 'acc-cash',
        interestCents: 18794,
        now: DateTime(2027, 1, 25),
      );
      // 四条分录:贷款户 借 1000000;贷款利息 借 19794(毛息 = 结清利息
      // 18794 + 已到期优惠 1000);储蓄卡 贷 1018794(结清金额全额);
      // 贷款利息优惠 贷 1000。
      final txn = await txns.getById(txnId);
      final legs = txn.entries;
      expect(legs, hasLength(4));
      final interestId = (await database.accountDao.getAllAccounts())
          .firstWhere((a) => a.name == '贷款利息')
          .id;
      final discountId = (await database.accountDao.getAllAccounts())
          .firstWhere((a) => a.name == '贷款利息优惠')
          .id;
      expect(
          legs.where((e) => e.accountId == 'acc-loan').single.debitCents,
          1000000);
      expect(legs.where((e) => e.accountId == interestId).single.debitCents,
          19794);
      expect(legs.where((e) => e.accountId == 'acc-cash').single.creditCents,
          1018794);
      expect(legs.where((e) => e.accountId == discountId).single.creditCents,
          1000);
      expect(txn.totalDebitCents, txn.totalCreditCents);
      // 储蓄卡 2048376 − 1018794(减少的是结清金额全额);优惠收入户 1000。
      expect(await balance('acc-cash'), 1029582);
      expect(await balanceByName('贷款利息优惠'), 1000);
    });

    test('年利率 0:只有本金两腿;手改利息 500 时多出利息腿', () async {
      // 默认利息 0 → 毛息 0 → 利息腿不写(记账侧拒 0 元分录),只有本金
      // 两腿。
      final loan1 = await makeLoan(interestRate: 0);
      final txnId1 = await debts.settleDebt(
        debtId: loan1.id,
        settlementDate: DateTime.utc(2027, 1, 25),
        counterAccountId: 'acc-cash',
        interestCents: 0,
        now: DateTime(2027, 1, 25),
      );
      expect((await txns.getById(txnId1)).entries, hasLength(2));
      // 手改利息 500 → 利息腿出现,利息支出 500。
      final loan2 = await makeLoan(interestRate: 0);
      final txnId2 = await debts.settleDebt(
        debtId: loan2.id,
        settlementDate: DateTime.utc(2027, 1, 25),
        counterAccountId: 'acc-cash',
        interestCents: 500,
        now: DateTime(2027, 1, 25),
      );
      final txn2 = await txns.getById(txnId2);
      expect(txn2.entries, hasLength(3));
      expect(txn2.totalDebitCents, 1000500);
      expect(await balanceByName('贷款利息'), 500);
    });

    test('借出款结清:收款账户增加结清金额,借出款账户只减本金,利息进「利息收入」(F86 改写 FR-6)',
        () async {
      // 借出 100000(10000000 分)给对手方,从收款卡转出:收款卡 10500000
      // − 10000000 = 500000,借出款户 10000000。
      final loan = await makeLoan(
        type: DebtType.borrowedOut,
        interestRate: 0.05,
        principalCents: 10000000,
        termPeriods: 2,
        interval: 6,
        start: DateTime.utc(2026, 8, 21),
        due: DateTime.utc(2027, 8, 21),
        billingDay: 0,
        sourceAccountId: 'acc-recv',
      );
      expect(await balance('acc-recv'), 500000);
      expect(await balance('acc-lent'), 10000000);
      final txnId = await debts.settleDebt(
        debtId: loan.id,
        settlementDate: DateTime.utc(2027, 1, 10),
        counterAccountId: 'acc-recv',
        interestCents: 195833,
        now: DateTime(2027, 1, 10),
      );
      // 收款卡 500000 + 结清 10195833 = 10695833;借出款户只减剩余本金
      // 10000000 → 0;利息 195833 进「利息收入」(F86)。
      expect(await balance('acc-recv'), 10695833);
      expect(await balance('acc-lent'), 0);
      expect(await balanceByName('利息收入'), 195833);
      // 交易三条分录,合计 10195833。
      final txn = await txns.getById(txnId);
      expect(txn.entries, hasLength(3));
      expect(txn.totalDebitCents, 10195833);
    });
  });

  group('估算读(FR-2、FR-4)', () {
    test('数据层的估算与规格数字相同;年利率从小数换成百分数', () async {
      final loan = await payFirst(await makeLoan());
      final est = await debts.estimateSettlement(
        debtId: loan.id,
        settlementDate: DateTime.utc(2027, 2, 5),
        now: DateTime(2027, 2, 5),
      );
      expect(est.rejection, isNull);
      // 默认利息 10042 = 尾段本金 965624 × 14.4% ÷ 360 × 26 天。表行存的
      // 是小数 0.144:数据层不 ×100 换算成百分数,这里就会差两个数量级。
      expect(est.defaultInterestCents, 10042);
      expect(est.settlementCents, 975666);
      expect(est.unpaidPeriods, hasLength(23));
    });

    test('期表与 F76 落库的那份相同', () async {
      final loan = await makeLoan();
      final detail = await debts.get(loan.id);
      final e1 = detail.schedule[0];
      expect(
        (e1.principalCents, e1.interestCents, e1.totalCents),
        (34376, 14000, 48376),
      );
      final e2 = detail.schedule[1];
      expect(
        (e2.principalCents, e2.interestCents, e2.totalCents),
        (36402, 11974, 48376),
      );
    });
  });

  group('各项拒绝', () {
    test('已经结清过 → 拒绝', () async {
      final loan = await payFirst(await makeLoan());
      await settlePaidLoan(loan);
      await expectLater(
        settlePaidLoan(loan),
        throwsA(isA<ServerFailure>()
            .having((f) => f.message, 'message', '这笔贷款已经提前结清')),
      );
    });

    test('信用卡分期、卡贷 → 拒绝', () async {
      for (final subtype in [DebtSubtypes.creditCard, DebtSubtypes.cardLoan]) {
        final loan = await makeLoan(subtype: subtype);
        // 建贷本身有一笔到账交易;快照取在尝试结清之前。
        final before = await txnCount();
        await expectLater(
          debts.settleDebt(
            debtId: loan.id,
            settlementDate: DateTime.utc(2027, 1, 25),
            counterAccountId: 'acc-cash',
            interestCents: 19794,
            now: DateTime(2027, 1, 25),
          ),
          throwsA(isA<ServerFailure>().having((f) => f.message, 'message',
              '信用卡分期和卡贷不支持提前结清')),
        );
        // 库里没有多出交易。
        expect(await txnCount(), before);
      }
    });

    test('结清日不合法、利息为负 → 拒绝,库里没有任何改动', () async {
      final loan = await payFirst(await makeLoan());
      final rowsBefore = rowsOf(await debts.get(loan.id));
      final cashBefore = await balance('acc-cash');
      final txnBefore = await txnCount();
      // 结清日 2027-02-06 晚于今天 2027-02-05 → 输入问题,ValidationFailure。
      await expectLater(
        settlePaidLoan(loan, settlementDate: DateTime.utc(2027, 2, 6)),
        throwsA(isA<ValidationFailure>()
            .having((f) => f.message, 'message', '结清日不能晚于今天(2月5日)')),
      );
      // 利息为负 → ValidationFailure(前一次拒绝没有产生任何写,同一笔
      // 贷款仍可继续尝试)。
      await expectLater(
        settlePaidLoan(loan, interestCents: -1),
        throwsA(isA<ValidationFailure>()
            .having((f) => f.message, 'message', '利息不能是负数')),
      );
      // 库里没有任何改动:期次、余额、标记、交易数都不变。
      expect(rowsOf(await debts.get(loan.id)), rowsBefore);
      expect(await balance('acc-cash'), cashBefore);
      expect((await debts.get(loan.id)).debt.settlementTransactionId, isNull);
      expect(await txnCount(), txnBefore);
    });

    test('登录离线结清:债务行和交易都是待同步', () async {
      final loan = await payFirst(await makeLoan());
      final txnId = await settlePaidLoan(loan, markPending: true);
      final debtRow = await database.debtDao.getDebtById(loan.id);
      expect(debtRow!.syncState, SyncState.pending);
      final txnRow = await database.transactionDao.getTransactionById(txnId);
      expect(txnRow!.syncState, SyncState.pending);
    });
  });

  group('结清之后不能再做的操作(FR-14)', () {
    test('记一笔、标记已还、改期都被拒', () async {
      final loan = await payFirst(await makeLoan());
      await settlePaidLoan(loan);
      final e2 = (await debts.get(loan.id)).schedule[1];
      await expectLater(
        debts.recordPayment(
            debtId: loan.id, scheduleEntryId: e2.id, fromAccountId: 'acc-cash'),
        throwsA(isA<ServerFailure>()),
      );
      await expectLater(
        debts.markEntryPaid(debtId: loan.id, entryId: e2.id),
        throwsA(isA<ServerFailure>()),
      );
      await expectLater(
        debts.setPaymentDate(
          debtId: loan.id,
          entryId: e2.id,
          paymentDate: DateTime.utc(2027, 3, 20),
        ),
        throwsA(isA<ServerFailure>()),
      );
      // 期次不变(仍是结清时落下的形态)。
      final after = (await debts.get(loan.id)).schedule[1];
      expect(
        (after.paid, after.paidCents, after.paymentDate),
        (true, 46444, DateTime.utc(2027, 2, 10)),
      );
    });

    test('导入银行计划被拒,没有任何期次被改动', () async {
      final loan = await payFirst(await makeLoan());
      await settlePaidLoan(loan);
      final rowsBefore = rowsOf(await debts.get(loan.id));
      await expectLater(
        debts.importBankSchedule(
          debtId: loan.id,
          rows: [
            BankPlanRow(
              date: DateTime.utc(2027, 3, 10),
              principalCents: 36402,
              interestCents: 11974,
            ),
          ],
        ),
        throwsA(isA<ServerFailure>().having((f) => f.message, 'message',
            '已结清的贷款不能再导入银行计划')),
      );
      expect(rowsOf(await debts.get(loan.id)), rowsBefore);
    });

    test('编辑名称成功,期表不变', () async {
      final loan = await payFirst(await makeLoan());
      await settlePaidLoan(loan);
      final before = await debts.get(loan.id);
      final updated = await debts.update(
        id: loan.id,
        counterparty: '新名称',
        interestRate: 0.144,
        version: before.debt.version,
      );
      expect(updated.counterparty, '新名称');
      expect(rowsOf(await debts.get(loan.id)), rowsOf(before));
    });

    test('删除贷款成功,不产生清账分录', () async {
      final loan = await payFirst(await makeLoan());
      await settlePaidLoan(loan);
      await debts.delete(loan.id);
      // 删除后无「删除清账」分录(结清后剩余本金 0,不清账)。
      final allTxns = await database.select(database.transactions).get();
      expect(
        allTxns.where((t) => t.description.startsWith('删除清账')),
        isEmpty,
      );
      expect(await database.debtDao.getDebtById(loan.id), isNull);
    });
  });

  // 简报测试清单之外的契约钉:估算的「不抛拒绝」、两个端口的「不存在才
  // 抛」、settleDebt 的 now 缺省取当前时间(接口签名里的行为,逐一钉住)。
  group('接口契约补充(F77 数据层)', () {
    test('债务不存在才抛:估算与结清都是 ServerFailure', () async {
      await expectLater(
        debts.estimateSettlement(
          debtId: 'no-such',
          settlementDate: DateTime.utc(2027, 2, 5),
          now: DateTime(2027, 2, 5),
        ),
        throwsA(isA<ServerFailure>()),
      );
      await expectLater(
        debts.settleDebt(
          debtId: 'no-such',
          settlementDate: DateTime.utc(2027, 2, 5),
          counterAccountId: 'acc-cash',
          interestCents: 0,
          now: DateTime(2027, 2, 5),
        ),
        throwsA(isA<ServerFailure>()),
      );
    });

    test('估算不抛拒绝:拒绝原因和文案在返回值上(输入与状态两类)', () async {
      final loan = await makeLoan();
      // 输入问题:结清日晚于今天 → afterToday,不抛。
      final est = await debts.estimateSettlement(
        debtId: loan.id,
        settlementDate: DateTime.utc(2027, 2, 6),
        now: DateTime(2027, 2, 5),
      );
      expect(est.rejection, EarlySettlementRejection.afterToday);
      expect(est.rejectionMessage, '结清日不能晚于今天(2月5日)');
      // 状态问题:期次全部已还(结清后)→ noUnpaid,也不抛(settleDebt
      // 对同一状态是 ServerFailure,见「已经结清过 → 拒绝」)。
      await settlePaidLoan(loan);
      final after = await debts.estimateSettlement(
        debtId: loan.id,
        settlementDate: DateTime.utc(2027, 2, 5),
        now: DateTime(2027, 2, 5),
      );
      expect(after.rejection, EarlySettlementRejection.noUnpaid);
      expect(after.rejectionMessage, '没有未还的期次');
    });

    test('settleDebt 不传 now:今天取当前时间,当天可结清', () async {
      final loan = await makeLoan(interestRate: 0);
      final now = DateTime.now();
      final today = DateTime.utc(now.year, now.month, now.day);
      // 缺省 now(今天 = 当前时间)时,以「今天」结清必须被接受;若实现
      // 把缺省当成了别的时刻(如拒绝或纪元),这里会抛或日期不符。
      final txnId = await debts.settleDebt(
        debtId: loan.id,
        settlementDate: today,
        counterAccountId: 'acc-cash',
        interestCents: 0,
      );
      expect((await txns.getById(txnId)).transactionDate, today);
    });
  });
}
