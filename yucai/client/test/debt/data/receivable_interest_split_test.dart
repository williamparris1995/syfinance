// F86 借出款利息记成收入:债务数据层——每期收款的三腿分录、「利息收入」
// 账户的找与建、三个账户的余额、当月收支、升级前后、备份往返。
// 断言值照规格手写,不经被测代码推导;「今天」经参数传入。
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:yucai_client/backup/data/archive_importer.dart';
import 'package:yucai_client/backup/data/local_snapshot_exporter.dart';
import 'package:yucai_client/core/localdb/app_database.dart' as db;
import 'package:yucai_client/core/localdb/sync_state.dart';
import 'package:yucai_client/debt/data/debt_local_ds.dart';
import 'package:yucai_client/debt/data/settlement_revoker.dart';
import 'package:yucai_client/debt/domain/entities/debt_entity.dart';
import 'package:yucai_client/debt/domain/value_objects.dart';
import 'package:yucai_client/transaction/data/balance_updater.dart';
import 'package:yucai_client/transaction/data/transaction_local_ds.dart';
import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_repository.dart'
    show RecordTransactionParams;
import 'package:yucai_client/transaction/domain/value_objects.dart' show SummaryScope;

/// 账户夹具(照 debt_early_settlement_test.dart 的 seedAccount)。
Future<void> seedAccount(
    db.AppDatabase on, String id, String name, int type, int balance) {
  return on.accountDao.insertAccount(db.AccountsCompanion.insert(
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

void main() {
  late db.AppDatabase database;
  late TransactionLocalDataSource txns;
  late DebtLocalDataSource debts;

  setUp(() async {
    database = db.AppDatabase(NativeDatabase.memory());
    txns = TransactionLocalDataSource(database, BalanceLocalUpdater(database));
    debts = DebtLocalDataSource(database, txns);
    // 收款卡 11,000.00(借出 10,000.00 之后是规格里的 1,000.00)、借出款户 0.00。
    await seedAccount(database, 'acc-recv', '收款卡', 1, 1100000);
    await seedAccount(database, 'acc-lent', '借出款', 1, 0);
  });
  tearDown(() => database.close());

  Future<int> balance(String id) async =>
      (await database.accountDao.getAccountById(id))!.currentBalanceCents;
  Future<List<db.Account>> accountsNamed(String name) async =>
      (await database.accountDao.getAllAccounts())
          .where((a) => a.name == name)
          .toList();
  Future<int> accountCount() async =>
      (await database.accountDao.getAllAccounts()).length;
  // 自动找到或新建的那个「利息收入」收入户。
  Future<db.Account> interestAccount() async =>
      (await database.accountDao.getAllAccounts())
          .singleWhere((a) => a.name == '利息收入' && a.accountType == 4);

  Future<List<db.PaymentScheduleEntry>> periods(String debtId) async {
    final rows = await database.debtDao.getScheduleByDebt(debtId);
    rows.sort((a, b) => a.paymentDate.compareTo(b.paymentDate));
    return rows;
  }

  Future<db.PaymentScheduleEntry> period(String debtId, int i) async =>
      (await periods(debtId))[i];

  // 期表改写成给定的数(还款日、本金、利息;应还 = 本金 + 利息)。
  Future<void> rewrite(String debtId, List<(DateTime, int, int)> spec) async {
    final rows = await periods(debtId);
    expect(rows, hasLength(spec.length));
    for (var i = 0; i < spec.length; i++) {
      final (date, principal, interest) = spec[i];
      await database.debtDao.updateScheduleEntry(
          db.PaymentScheduleEntriesCompanion(
        id: Value(rows[i].id),
        paymentDate: Value(date),
        principalCents: Value(principal),
        interestCents: Value(interest),
        totalCents: Value(principal + interest),
      ));
    }
  }

  // 借出 10,000.00 的借出款,建贷走真实管道(借 借出款户 / 贷 收款卡)。
  // 单期用到期一次还,多期用等额本息;期表由 spec 改写。
  Future<Debt> makeReceivable(List<(DateTime, int, int)> spec) async {
    final d = await debts.create(
      accountId: 'acc-lent',
      counterparty: '朋友',
      interestRate: 0.05,
      amortizationIndex: spec.length == 1 ? 2 : 0,
      startDate: DateTime.utc(2026, 12, 31),
      dueDate: DateTime.utc(2027, 12, 31),
      totalPrincipalCents: 1000000,
      type: DebtType.borrowedOut,
      sourceAccountId: 'acc-recv',
      termPeriods: spec.length,
      interval: 6,
      billingDay: 0,
    );
    await rewrite(d.id, spec);
    return d;
  }

  // 再借出第二笔、挂在同一个借出款户上(两笔共用账户的用例用)。借出方向
  // 的开账分录以有资金账户为前提,所以先给收款卡补上 10,000.00,建贷后
  // 收款卡回到 1,000.00、借出款户 2,000,000。
  Future<Debt> makeSecondReceivable(List<(DateTime, int, int)> spec) async {
    final recv = (await database.accountDao.getAccountById('acc-recv'))!;
    await database.accountDao.updateAccount(db.AccountsCompanion(
      id: const Value('acc-recv'),
      currentBalanceCents: Value(recv.currentBalanceCents + 1000000),
    ));
    return makeReceivable(spec);
  }

  // 规格的两期:2027-06-30 本金 4,000.00 利息 250.00;
  // 2027-12-31 本金 6,000.00 利息 300.00。
  final twoPeriods = [
    (DateTime.utc(2027, 6, 30), 400000, 25000),
    (DateTime.utc(2027, 12, 31), 600000, 30000),
  ];

  Future<void> pay(String debtId, int i) async {
    await debts.recordPayment(
        debtId: debtId,
        scheduleEntryId: (await period(debtId, i)).id,
        fromAccountId: 'acc-recv');
  }

  // 某一期挂的那笔交易,分录按 (账户, 借, 贷, 说明) 列出。
  Future<({String id, String description, List<(String, int, int, String)> legs})>
      txnOf(String debtId, int i) async {
    final txn = await txns.getById((await period(debtId, i)).transactionId!);
    return (
      id: txn.id,
      description: txn.description,
      legs: [
        for (final e in txn.entries)
          (e.accountId, e.debitCents, e.creditCents, e.note)
      ],
    );
  }

  group('FR-1 每期收款的分录', () {
    test('本金与利息都大于 0:借 收款卡 4,250.00 / 贷 借出款户 4,000.00 / 贷 利息收入 250.00',
        () async {
      final d = await makeReceivable(twoPeriods);
      expect((await balance('acc-lent'), await balance('acc-recv')),
          (1000000, 100000));
      await pay(d.id, 0);
      final income = await interestAccount();
      final txn = await txnOf(d.id, 0);
      expect(txn.description, '还款 朋友');
      expect(txn.legs, [
        ('acc-recv', 425000, 0, ''),
        ('acc-lent', 0, 400000, ''),
        (income.id, 0, 25000, '利息'),
      ]);
      expect((await balance('acc-lent'), await balance('acc-recv')),
          (600000, 525000));
    });

    test('只付息的期次:两腿,借出款账户不变', () async {
      final d = await makeReceivable([(DateTime.utc(2027, 6, 30), 0, 25000)]);
      await pay(d.id, 0);
      final income = await interestAccount();
      expect((await txnOf(d.id, 0)).legs, [
        ('acc-recv', 25000, 0, ''),
        (income.id, 0, 25000, '利息'),
      ]);
      expect(await balance('acc-lent'), 1000000);
    });

    test('无息的期次:两腿,与改之前逐字相同;不建利息收入账户', () async {
      final d = await makeReceivable([(DateTime.utc(2027, 6, 30), 1000000, 0)]);
      await pay(d.id, 0);
      expect((await txnOf(d.id, 0)).legs, [
        ('acc-recv', 1000000, 0, ''),
        ('acc-lent', 0, 1000000, ''),
      ]);
      expect(await accountsNamed('利息收入'), isEmpty);
      expect((await balance('acc-lent'), await balance('acc-recv')),
          (0, 1100000));
    });

    test('期次上的已还金额是 4,250.00(本金 + 利息),挂在这一笔交易上', () async {
      final d = await makeReceivable(twoPeriods);
      await pay(d.id, 0);
      final e = (await debts.get(d.id)).schedule[0];
      final txn = await txnOf(d.id, 0);
      expect((e.paid, e.paidCents, e.transactionId), (true, 425000, txn.id));
    });
  });

  group('FR-2 利息收入账户', () {
    test('库里已有收入类的「利息收入」:用它,不新建', () async {
      await seedAccount(database, 'acc-int', '利息收入', 4, 0);
      final d = await makeReceivable(twoPeriods);
      await pay(d.id, 0);
      expect((await txnOf(d.id, 0)).legs[2].$1, 'acc-int');
      expect(await accountCount(), 3);
      expect(await balance('acc-int'), 25000);
    });

    test('没有同名收入账户:新建收入类的「利息收入」', () async {
      final d = await makeReceivable(twoPeriods);
      await pay(d.id, 0);
      final income = await interestAccount();
      expect(
          (income.name, income.accountType, income.initialBalanceCents),
          ('利息收入', 4, 0));
      expect(await balance(income.id), 25000);
    });

    test('同名但类型不是收入的账户不算', () async {
      await seedAccount(database, 'acc-x', '利息收入', 1, 0);
      final d = await makeReceivable(twoPeriods);
      await pay(d.id, 0);
      final income = await interestAccount();
      expect(income.id, isNot('acc-x'));
      expect((await balance('acc-x'), await accountCount()), (0, 4));
    });

    test('登录离线(markPending):新建的账户、交易、债务行都带待同步标记',
        () async {
      final d = await makeReceivable(twoPeriods);
      await debts.recordPayment(
          debtId: d.id,
          scheduleEntryId: (await period(d.id, 0)).id,
          fromAccountId: 'acc-recv',
          markPending: true);
      final income = await interestAccount();
      expect(
          (await database.accountDao.getAccountById(income.id))!.syncState,
          SyncState.pending);
      expect((await database.debtDao.getDebtById(d.id))!.syncState,
          SyncState.pending);
      // 库里还有建贷的开账交易,收款这一笔按期次上挂的交易 id 取。
      final paidTxn = (await period(d.id, 0)).transactionId!;
      expect(
          (await database.select(database.transactions).get())
              .singleWhere((t) => t.id == paidTxn)
              .syncState,
          SyncState.pending);
    });
  });

  group('FR-3 借出款账户余额', () {
    test('两期都收清:借出款户 0.00、收款卡 11,550.00、利息收入 550.00', () async {
      final d = await makeReceivable(twoPeriods);
      await pay(d.id, 0);
      await pay(d.id, 1);
      final income = await interestAccount();
      expect(
          (await balance('acc-lent'), await balance('acc-recv'),
              await balance(income.id)),
          (0, 1155000, 55000));
    });

    test('两笔借出款共用一个账户:其中一笔收了只付息的一期,这个账户的余额不变',
        () async {
      await makeReceivable(twoPeriods);
      final b =
          await makeSecondReceivable([(DateTime.utc(2027, 6, 30), 0, 25000)]);
      expect((await balance('acc-lent'), await balance('acc-recv')),
          (2000000, 100000));
      await pay(b.id, 0);
      expect(await balance('acc-lent'), 2000000);
    });
  });

  group('FR-4 收支统计', () {
    test('当月与全年:2027-06 收入 250.00,2027-12 收入 300.00,全年 550.00',
        () async {
      final d = await makeReceivable(twoPeriods);
      await pay(d.id, 0);
      await pay(d.id, 1);
      expect((await txns.summary(2027, 6)).incomeCents, 25000);
      expect((await txns.summary(2027, 12)).incomeCents, 30000);
      expect((await txns.summary(2027, 1, scope: SummaryScope.year)).incomeCents,
          55000);
    });

    test('无息的收款不计收入', () async {
      final d = await makeReceivable([(DateTime.utc(2027, 6, 30), 1000000, 0)]);
      await pay(d.id, 0);
      expect((await txns.summary(2027, 6)).incomeCents, 0);
    });
  });

  group('FR-7 历史不重写', () {
    test('改之前按两腿收过的第 1 期原样不动,第 2 期按三腿记', () async {
      final d = await makeReceivable(twoPeriods);
      // 改之前的记法:两腿、本息合记,期次挂在这一笔上。
      final old = await txns.recordTransaction(RecordTransactionParams(
        transactionDate: DateTime.utc(2027, 6, 30),
        description: '还款 朋友',
        entries: const [
          TransactionEntry(accountId: 'acc-recv', debitCents: 425000, creditCents: 0),
          TransactionEntry(accountId: 'acc-lent', debitCents: 0, creditCents: 425000),
        ],
      ));
      await database.debtDao.updateScheduleEntry(
          db.PaymentScheduleEntriesCompanion(
        id: Value((await period(d.id, 0)).id),
        paid: const Value(true),
        paidCents: const Value(425000),
        transactionId: Value(old.id),
      ));
      await pay(d.id, 1);
      final oldAfter = await txns.getById(old.id);
      expect(
          [
            for (final e in oldAfter.entries)
              (e.accountId, e.debitCents, e.creditCents, e.note)
          ],
          [('acc-recv', 425000, 0, ''), ('acc-lent', 0, 425000, '')]);
      expect((await txnOf(d.id, 1)).legs, hasLength(3));
      // 旧记法把利息也冲了借出款户:留下 −250.00。
      expect(await balance('acc-lent'), -25000);
      expect(await balance((await interestAccount()).id), 30000);
    });
  });

  group('NFR-2 备份往返', () {
    test('三腿的收款交易导出再导入后,分录、余额、期次关联逐位相同', () async {
      final d = await makeReceivable(twoPeriods);
      await pay(d.id, 0);
      final source = await txnOf(d.id, 0);
      final sourceTxn = await txns.getById(source.id);
      final income = await interestAccount();
      final sourceRows = [
        for (final e in (await debts.get(d.id)).schedule)
          (e.id, e.paid, e.paidCents, e.transactionId)
      ];
      final envelope = await LocalSnapshotExporter(database).exportAll();
      final target = db.AppDatabase(NativeDatabase.memory());
      addTearDown(target.close);
      await ArchiveImporter(target).importAll(envelope);
      final targetTxn = await TransactionLocalDataSource(
              target, BalanceLocalUpdater(target))
          .getById(source.id);
      expect(
          (targetTxn.description, targetTxn.totalDebitCents,
              targetTxn.totalCreditCents),
          (sourceTxn.description, sourceTxn.totalDebitCents,
              sourceTxn.totalCreditCents));
      expect(
          [
            for (final e in targetTxn.entries)
              (e.accountId, e.debitCents, e.creditCents, e.note)
          ],
          [
            for (final e in sourceTxn.entries)
              (e.accountId, e.debitCents, e.creditCents, e.note)
          ]);
      for (final id in ['acc-recv', 'acc-lent', income.id]) {
        expect((await target.accountDao.getAccountById(id))!.currentBalanceCents,
            await balance(id),
            reason: '账户 $id 的余额往返后相同');
      }
      final targetDebts = DebtLocalDataSource(target,
          TransactionLocalDataSource(target, BalanceLocalUpdater(target)));
      expect(
          [
            for (final e in (await targetDebts.get(d.id)).schedule)
              (e.id, e.paid, e.paidCents, e.transactionId)
          ],
          sourceRows);
    });
  });

  group('FR-5 提前结清与撤销', () {
    // 2027-09-15 结清(第 1 期已收、第 2 期未到期);利息缺省手改成 200.00。
    Future<String> settle(Debt d, {int interestCents = 20000}) =>
        debts.settleDebt(
          debtId: d.id,
          settlementDate: DateTime.utc(2027, 9, 15),
          counterAccountId: 'acc-recv',
          interestCents: interestCents,
          now: DateTime(2027, 9, 15),
        );

    test('带利息的提前结清:借 收款卡 6,200.00 / 贷 借出款户 6,000.00 / 贷 利息收入 200.00',
        () async {
      final d = await makeReceivable(twoPeriods);
      await pay(d.id, 0);
      final txnId = await settle(d);
      final income = await interestAccount();
      final txn = await txns.getById(txnId);
      expect((txn.description, txn.totalDebitCents), ('提前结清 朋友', 620000));
      expect(
          [
            for (final e in txn.entries)
              (e.accountId, e.debitCents, e.creditCents, e.note)
          ],
          [
            ('acc-recv', 620000, 0, ''),
            ('acc-lent', 0, 600000, ''),
            (income.id, 0, 20000, '利息')
          ]);
      final detail = await debts.get(d.id);
      final second = detail.schedule[1];
      expect((second.paid, second.paidCents, second.transactionId),
          (true, 620000, txnId));
      expect(detail.debt.settlementTransactionId, txnId);
      expect(
          (await balance('acc-lent'), await balance('acc-recv'),
              await balance(income.id)),
          (0, 1145000, 45000));
    });

    test('撤销:删除结清交易后,三个账户与期次回到结清之前', () async {
      final d = await makeReceivable(twoPeriods);
      await pay(d.id, 0);
      final txnId = await settle(d);
      final revoker = TransactionLocalDataSource(database,
          BalanceLocalUpdater(database),
          removalListener: SettlementRemovalListener(database));
      await revoker.delete(txnId);
      final income = await interestAccount();
      expect(
          (await balance('acc-lent'), await balance('acc-recv'),
              await balance(income.id)),
          (600000, 525000, 25000));
      final detail = await debts.get(d.id);
      final second = detail.schedule[1];
      expect((second.paid, second.paidCents, second.transactionId),
          (false, 0, ''));
      expect(detail.debt.settlementTransactionId, isNull);
    });

    test('结清利息为 0:两腿,借 收款卡 6,000.00 / 贷 借出款户 6,000.00', () async {
      final d = await makeReceivable(twoPeriods);
      await pay(d.id, 0);
      final txnId = await settle(d, interestCents: 0);
      final income = await interestAccount();
      expect(
          [
            for (final e in (await txns.getById(txnId)).entries)
              (e.accountId, e.debitCents, e.creditCents, e.note)
          ],
          [('acc-recv', 600000, 0, ''), ('acc-lent', 0, 600000, '')]);
      expect((await balance('acc-recv'), await balance(income.id)),
          (1125000, 25000));
    });

    test('Review focus:两笔借出款共用账户,结清其中一笔,另一笔的余额不动', () async {
      await makeReceivable(twoPeriods);
      final b = await makeSecondReceivable(twoPeriods);
      await settle(b, interestCents: 0);
      expect((await balance('acc-lent'), await balance('acc-recv')),
          (1000000, 1100000));
    });
  });

  group('Review focus', () {
    test('期表的应还与本金、利息之和不等的期次:收款照常成功,差额进利息收入',
        () async {
      final d = await makeReceivable(twoPeriods);
      // 应还改成 4,300.00(本金 4,000.00 + 利息 200.00 = 4,200.00,差 100.00)。
      await database.debtDao.updateScheduleEntry(
          db.PaymentScheduleEntriesCompanion(
        id: Value((await period(d.id, 0)).id),
        interestCents: const Value(20000),
        totalCents: const Value(430000),
      ));
      await pay(d.id, 0);
      final income = await interestAccount();
      expect((await txnOf(d.id, 0)).legs, [
        ('acc-recv', 430000, 0, ''),
        ('acc-lent', 0, 400000, ''),
        (income.id, 0, 30000, '利息'),
      ]);
    });

    test('期表的利息是 0、应还却大于本金:差额进利息收入', () async {
      final d = await makeReceivable(twoPeriods);
      // 利息 0.00,应还改成 4,300.00(本金 4,000.00,差 300.00)。
      await database.debtDao.updateScheduleEntry(
          db.PaymentScheduleEntriesCompanion(
        id: Value((await period(d.id, 0)).id),
        interestCents: const Value(0),
        totalCents: const Value(430000),
      ));
      await pay(d.id, 0);
      final income = await interestAccount();
      expect((await txnOf(d.id, 0)).legs, [
        ('acc-recv', 430000, 0, ''),
        ('acc-lent', 0, 400000, ''),
        (income.id, 0, 30000, '利息'),
      ]);
    });

    test('应还小于本金的期次:两腿记成应还全额,不记不了账', () async {
      final d = await makeReceivable(twoPeriods);
      // 应还改成 3,000.00(本金 4,000.00、利息 250.00 都没动)。
      await database.debtDao.updateScheduleEntry(
          db.PaymentScheduleEntriesCompanion(
        id: Value((await period(d.id, 0)).id),
        totalCents: const Value(300000),
      ));
      await pay(d.id, 0);
      expect((await txnOf(d.id, 0)).legs, [
        ('acc-recv', 300000, 0, ''),
        ('acc-lent', 0, 300000, ''),
      ]);
      expect(await accountsNamed('利息收入'), isEmpty);
      expect(await balance('acc-lent'), 700000);
    });

    test('删除一笔普通的收款交易:三个账户回到收款前,期次仍算已还', () async {
      final d = await makeReceivable(twoPeriods);
      await pay(d.id, 0);
      final txn = await txnOf(d.id, 0);
      final revoker = TransactionLocalDataSource(database,
          BalanceLocalUpdater(database),
          removalListener: SettlementRemovalListener(database));
      await revoker.delete(txn.id);
      expect(
          (await balance('acc-lent'), await balance('acc-recv'),
              await balance((await interestAccount()).id)),
          (1000000, 100000, 0));
      final e = (await debts.get(d.id)).schedule[0];
      expect((e.paid, e.paidCents), (true, 425000));
    });
  });
}
