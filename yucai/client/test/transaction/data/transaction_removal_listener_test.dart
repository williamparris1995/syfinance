// F77 Task 3 回看端口测试:删除结清交易 → 期次退回未还、债务行清标记
// (端口在删除事务内被调用,抛错 = 整次删除回滚);结清关联查询;
// 非结清交易的删除逐位不变。
// 夹具(任务简报钉死的数据形态):内存库;账户两行经 accountDao.insertAccount
// 种(照 offline_routing_test 写法);债务行/期次行经 debtDao 直接写 ——
// settlement_txn_id = 'txn-settle',期次两行已还挂 'txn-settle'、一行已还挂
// 'txn-other'、一行未还;两笔交易经 recordTransaction 记,各动两个账户的
// 余额(注入定序 uuid 得到固定交易 id;分录用显式 id,不消耗 v4 定序)。
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/data.dart';
import 'package:uuid/uuid.dart';

import 'package:yucai_client/core/localdb/app_database.dart' as db;
import 'package:yucai_client/core/localdb/daos/account_dao.dart';
import 'package:yucai_client/core/localdb/daos/debt_dao.dart';
import 'package:yucai_client/core/localdb/sync_state.dart';
import 'package:yucai_client/debt/data/settlement_revoker.dart';
import 'package:yucai_client/transaction/data/balance_updater.dart';
import 'package:yucai_client/transaction/data/transaction_local_ds.dart';
import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_removal_listener.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_repository.dart';

/// 定序 uuid:按调用次序吐出固定交易 id(第 1 笔 = txn-other,第 2 笔 =
/// txn-settle;夹具先记普通还款、后记结清,「结清前」余额口径见 test 1)。
/// 分录 id 由测试显式给定,不经过 v4。
class _QueuedUuid extends Uuid {
  _QueuedUuid(this._ids);

  final List<String> _ids;
  var _i = 0;

  @override
  String v4({Map<String, dynamic>? options, V4Options? config}) =>
      _ids[_i++ % _ids.length];
}

/// 回看实现抛错的假端口(评审重点 3:回看抛错 = 整次删除回滚,不留
/// 「交易没了、期次还是已还」)。
class _ThrowingListener implements TransactionRemovalListener {
  @override
  Future<void> onTransactionRemoved(
    String transactionId, {
    required bool markPending,
  }) async => throw StateError('revoker exploded');
}

/// 只数调用次数的假端口(FR-11:修改交易不得调回看端口)。
class _CountingListener implements TransactionRemovalListener {
  var calls = 0;

  @override
  Future<void> onTransactionRemoved(
    String transactionId, {
    required bool markPending,
  }) async =>
      calls++;
}

void main() {
  late db.AppDatabase database;
  late TransactionLocalDataSource txns;
  late AccountDao accounts;
  late DebtDao debts;

  setUp(() {
    database = db.AppDatabase(NativeDatabase.memory());
    txns = TransactionLocalDataSource(
      database,
      BalanceLocalUpdater(database),
      uuid: _QueuedUuid(const ['txn-other', 'txn-settle']),
      removalListener: SettlementRemovalListener(database),
    );
    accounts = database.accountDao;
    debts = database.debtDao;
  });

  tearDown(() => database.close());

  /// 已结清的债务夹具:账户(现金 10000 / 贷款载体 0)→ 普通还款 txn-other
  /// (1200)→ 结清 txn-settle(3000)→ 期次 4 行(两行已还挂 txn-settle、
  /// 一行已还挂 txn-other、一行未还)。
  Future<void> seedSettledFixture() async {
    Future<void> seedAccount(
      String id,
      String name,
      int type,
      int category,
      int balance,
    ) {
      return accounts.insertAccount(
        db.AccountsCompanion.insert(
          id: id,
          name: name,
          accountType: type,
          category: category,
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
        ),
      );
    }

    await seedAccount('acc-cash', '储蓄卡', 1, 2, 10000);
    await seedAccount('acc-loan', '贷款', 2, 9, 0);
    // 债务行(借入;结清标记挂 'txn-settle')。
    await debts.insertDebt(
      db.DebtsCompanion.insert(
        id: 'd1',
        accountId: 'acc-loan',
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
        settlementTxnId: const Value('txn-settle'),
      ),
    );
    // 两笔交易(定序 uuid → txn-other、txn-settle),各两条分录动两户余额。
    await txns.recordTransaction(
      RecordTransactionParams(
        transactionDate: DateTime.utc(2027, 1, 5),
        description: '还款 银行',
        entries: [
          const TransactionEntry(
            accountId: 'acc-loan',
            debitCents: 1200,
            creditCents: 0,
            id: 'e1',
          ),
          const TransactionEntry(
            accountId: 'acc-cash',
            debitCents: 0,
            creditCents: 1200,
            id: 'e2',
          ),
        ],
      ),
    );
    await txns.recordTransaction(
      RecordTransactionParams(
        transactionDate: DateTime.utc(2027, 2, 5),
        description: '提前结清 银行',
        entries: [
          const TransactionEntry(
            accountId: 'acc-loan',
            debitCents: 3000,
            creditCents: 0,
            id: 'e3',
          ),
          const TransactionEntry(
            accountId: 'acc-cash',
            debitCents: 0,
            creditCents: 3000,
            id: 'e4',
          ),
        ],
      ),
    );
    // 期次:两行已还挂 'txn-settle'、一行已还挂 'txn-other'、一行未还。
    Future<void> seedEntry(String id, DateTime date, bool paid, String? txnId) {
      return debts.insertScheduleEntry(
        db.PaymentScheduleEntriesCompanion.insert(
          id: id,
          debtId: 'd1',
          paymentDate: date,
          principalCents: 3600,
          interestCents: 1200,
          totalCents: 4800,
          paidCents: paid ? 4800 : 0,
          paid: paid,
          transactionId: Value(txnId),
        ),
      );
    }

    await seedEntry('s1', DateTime.utc(2027, 1, 5), true, 'txn-settle');
    await seedEntry('s2', DateTime.utc(2027, 2, 5), true, 'txn-settle');
    await seedEntry('s3', DateTime.utc(2027, 3, 5), true, 'txn-other');
    await seedEntry('s4', DateTime.utc(2027, 4, 5), false, null);
  }

  test('删除结清交易:挂在上面的期次退回未还,标记清空,交易没了,两个账户的余额复原', () async {
    await seedSettledFixture();
    final before = await debts.getScheduleByDebt('d1');
    final s3Before = before.singleWhere((s) => s.id == 's3');
    final s4Before = before.singleWhere((s) => s.id == 's4');
    await txns.delete('txn-settle');
    // 交易没了。
    expect(
      await database.transactionDao.getTransactionById('txn-settle'),
      isNull,
    );
    // 挂结清交易的两行:退回未还、已还金额 0、交易关联 NULL。
    final after = await debts.getScheduleByDebt('d1');
    expect(after, hasLength(4));
    final byId = {for (final s in after) s.id: s};
    for (final id in ['s1', 's2']) {
      expect(byId[id]!.paid, isFalse, reason: id);
      expect(byId[id]!.paidCents, 0, reason: id);
      expect(byId[id]!.transactionId, isNull, reason: id);
    }
    // 挂 'txn-other' 的那行与未还那行逐字段不变。
    expect(byId['s3'], s3Before);
    expect(byId['s4'], s4Before);
    // 债务行标记清空(库 NULL)。
    expect((await debts.getDebtById('d1'))!.settlementTxnId, isNull);
    // 两个账户余额 == 结清前(txn-other 之后:现金 10000−1200 = 8800;
    // 贷款载体是负债户,BalanceLocalUpdater 口径 delta = credit−debit,
    // 0−1200 = −1200;结清 3000 的余额效果由删除冲回)。
    expect(
      (await accounts.getAccountById('acc-cash'))!.currentBalanceCents,
      8800,
    );
    expect(
      (await accounts.getAccountById('acc-loan'))!.currentBalanceCents,
      -1200,
    );
  });

  test('登录离线删除:期次退回,债务行标成待同步,写墓碑', () async {
    await seedSettledFixture();
    await txns.delete('txn-settle', writeTombstone: true);
    // 期次退回:挂结清交易的两行 paid=false、已还金额 0、交易关联 NULL。
    final schedule = await debts.getScheduleByDebt('d1');
    final byId = {for (final s in schedule) s.id: s};
    for (final id in ['s1', 's2']) {
      expect(byId[id]!.paid, isFalse, reason: id);
      expect(byId[id]!.paidCents, 0, reason: id);
      expect(byId[id]!.transactionId, isNull, reason: id);
    }
    // 债务行标成待同步(markPending=true 跟随 writeTombstone)。
    expect((await debts.getDebtById('d1'))!.syncState, SyncState.pending);
    // 墓碑表有这一笔(墓碑由交易数据层自己写,回看实现不碰墓碑表)。
    final tombstones = await database.syncTombstoneDao.getAllTombstones();
    expect(tombstones, hasLength(1));
    expect(tombstones.single.module, SyncModule.transaction);
    expect(tombstones.single.entityId, 'txn-settle');
  });

  test('删除的不是结清交易:期次和标记都不动', () async {
    await seedSettledFixture();
    final before = await debts.getScheduleByDebt('d1');
    await txns.delete('txn-other');
    // 删除本身生效(排除整条删除没跑的空过)。
    expect(
      await database.transactionDao.getTransactionById('txn-other'),
      isNull,
    );
    // 全部期次逐字段不变。
    expect(await debts.getScheduleByDebt('d1'), before);
    // 结清标记原样。
    expect((await debts.getDebtById('d1'))!.settlementTxnId, 'txn-settle');
  });

  test('回看的实现抛错:整次删除回滚', () async {
    await seedSettledFixture();
    final before = await debts.getScheduleByDebt('d1');
    // 带抛错假端口的交易数据源(delete 其余路径同款)。
    final throwing = TransactionLocalDataSource(
      database,
      BalanceLocalUpdater(database),
      uuid: _QueuedUuid(const ['txn-other', 'txn-settle']),
      removalListener: _ThrowingListener(),
    );
    await expectLater(throwing.delete('txn-settle'), throwsStateError);
    // 交易还在。
    expect(
      await database.transactionDao.getTransactionById('txn-settle'),
      isNotNull,
    );
    // 期次逐字段不变(不留下「交易没了、期次还是已还」)。
    expect(await debts.getScheduleByDebt('d1'), before);
    // 余额未冲回(结清前后如夹具:现金 5800、贷款载体 −4200)。
    expect(
      (await accounts.getAccountById('acc-cash'))!.currentBalanceCents,
      5800,
    );
    expect(
      (await accounts.getAccountById('acc-loan'))!.currentBalanceCents,
      -4200,
    );
    // 债务行标记原样。
    expect((await debts.getDebtById('d1'))!.settlementTxnId, 'txn-settle');
  });

  test('结清关联查询:是结清交易返回债务、名称、方向、期数;不是返回空', () async {
    await seedSettledFixture();
    final lookup = SettlementLinkLookup(database);
    final link = await lookup.settlementLinkFor('txn-settle');
    expect(link, isNotNull);
    // ('d1', '银行', false, 2):借入债(debt_type=1 → isReceivable false),
    // 挂 'txn-settle' 的期次 2 行。
    expect(link!.debtId, 'd1');
    expect(link.debtName, '银行');
    expect(link.isReceivable, isFalse);
    expect(link.settledPeriodCount, 2);
    // 不是结清交易(有这笔交易但没有债务标记指向它)→ 空。
    expect(await lookup.settlementLinkFor('txn-other'), isNull);
    // 交易不存在 → 空。
    expect(await lookup.settlementLinkFor('nope'), isNull);
  });

  test('挂在结清交易上的期次当时未还:也一并解除关联(不要求已还)', () async {
    await seedSettledFixture();
    // 追加一行裁定 2 的形态:未还(paid=false、paid_cents=0)但挂着
    // 'txn-settle'。既有 5 条测试的夹具不动,本测试单独补种这一行。
    await debts.insertScheduleEntry(db.PaymentScheduleEntriesCompanion.insert(
      id: 's5',
      debtId: 'd1',
      paymentDate: DateTime.utc(2027, 5, 5),
      principalCents: 3600,
      interestCents: 1200,
      totalCents: 4800,
      paidCents: 0,
      paid: false,
      transactionId: const Value('txn-settle'),
    ));
    await txns.delete('txn-settle');
    // 未还的关联期次:交易关联解除成 NULL,paid/paid_cents 本就是未还值、
    // 维持未还(「只处理已还期次」的突变在这里红在 transaction_id 上)。
    final after = await debts.getScheduleByDebt('d1');
    final byId = {for (final s in after) s.id: s};
    expect(byId['s5']!.paid, isFalse);
    expect(byId['s5']!.paidCents, 0);
    expect(byId['s5']!.transactionId, isNull);
    // 另外两行已还的关联期次照旧退回未还。
    for (final id in ['s1', 's2']) {
      expect(byId[id]!.paid, isFalse, reason: id);
      expect(byId[id]!.paidCents, 0, reason: id);
      expect(byId[id]!.transactionId, isNull, reason: id);
    }
  });

  test('修改交易不调回看:期次和标记都不动', () async {
    await seedSettledFixture();
    // 只数调用次数的假端口(FR-11 在数据层的保证:改交易不动期次)。
    final counting = _CountingListener();
    final updating = TransactionLocalDataSource(
      database,
      BalanceLocalUpdater(database),
      removalListener: counting,
    );
    final before = await debts.getScheduleByDebt('d1');
    final t = await updating.getById('txn-settle');
    await updating.update(UpdateTransactionParams(
      id: t.id,
      version: t.version,
      description: '提前结清 银行(改备注)',
      entries: t.entries,
    ));
    // 假端口一次都没被调。
    expect(counting.calls, 0);
    // 全部期次逐字段不变。
    expect(await debts.getScheduleByDebt('d1'), before);
    // 结清标记原样。
    expect((await debts.getDebtById('d1'))!.settlementTxnId, 'txn-settle');
  });
}
