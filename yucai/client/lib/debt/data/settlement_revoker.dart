import 'package:drift/drift.dart';
import 'package:injectable/injectable.dart';

import 'package:yucai_client/core/localdb/app_database.dart' as db;
import 'package:yucai_client/core/localdb/sync_state.dart';
import 'package:yucai_client/debt/domain/value_objects.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_removal_listener.dart';

/// F77 回看端口实现(debt data 层,生产方 —— port 定义在 transaction
/// domain,AccountCloser 家法)。两个实现类都只持有 [db.AppDatabase]:
/// 在交易删除事务内被调用时,一次性查询与写自然加入同一事务(事务占用
/// 的单连接上流式查询会死锁,一律用 one-shot 读)。注入接线在任务 5
/// (lib/core/di/injection.config.dart 手工补丁)。

/// 删除交易的回看:结清交易 → 期次退回未还、债务行清结清标记;
/// 非结清交易 → 立刻返回(默认删除路径逐位不变,NFR-2)。
@LazySingleton(as: TransactionRemovalListener)
class SettlementRemovalListener implements TransactionRemovalListener {
  SettlementRemovalListener(this._db);

  final db.AppDatabase _db;

  @override
  Future<void> onTransactionRemoved(
    String transactionId, {
    required bool markPending,
  }) async {
    // 按结清交易 id 反查债务;查不到 = 不是结清交易 → 立刻返回。
    // getSingleOrNull 在库里出现重复标记时抛 StateError → 整次删除回滚
    // (「一个结清交易 id 至多对应一笔债务」不变式由结清流程保证)。
    final debt = await _db.debtDao.getDebtBySettlementTxnId(transactionId);
    if (debt == null) return;
    // 挂在该交易上的期次(不要求已还)退回未还:paid=false、已还金额 0、
    // 交易关联空(const Value(null),与期次未还时的形态一致)。
    final schedule = await _db.debtDao.getScheduleByDebt(debt.id);
    for (final e in schedule) {
      if (e.transactionId != transactionId) continue;
      await _db.debtDao.updateScheduleEntry(
        db.PaymentScheduleEntriesCompanion(
          id: Value(e.id),
          paid: const Value(false),
          paidCents: const Value(0),
          transactionId: const Value(null),
        ),
      );
    }
    // 债务行清结清标记(库 NULL);markPending(写墓碑 = 绑定离线路由)
    // 时置 pending —— 期次退回的本地事实随头行被镜像协调保护,repayBill
    // 同款写法。
    await _db.debtDao.updateDebt(
      db.DebtsCompanion(
        id: Value(debt.id),
        settlementTxnId: const Value(null),
        syncState: markPending
            ? const Value(SyncState.pending)
            : const Value.absent(),
      ),
    );
  }
}

/// 结清关联查询:「这笔交易是谁的结清交易、勾了几期」;不是任何债务的
/// 结清交易返回空。
@LazySingleton(as: SettlementTransactionLookup)
class SettlementLinkLookup implements SettlementTransactionLookup {
  SettlementLinkLookup(this._db);

  final db.AppDatabase _db;

  @override
  Future<SettlementLink?> settlementLinkFor(String transactionId) async {
    // 与回看实现同一句反查(重复标记抛 StateError 的口径同上)。
    final debt = await _db.debtDao.getDebtBySettlementTxnId(transactionId);
    if (debt == null) return null;
    // 「结清时勾掉的期数」= 这笔债务下挂在该交易上的期次数。
    final schedule = await _db.debtDao.getScheduleByDebt(debt.id);
    final count = schedule
        .where((e) => e.transactionId == transactionId)
        .length;
    return SettlementLink(
      debtId: debt.id,
      debtName: debt.counterparty,
      // 方向取债务行的类型(debt_type 存 DebtType.index + 1)。
      isReceivable: debt.debtType == DebtType.borrowedOut.index + 1,
      settledPeriodCount: count,
    );
  }
}
