/// F77 提前结清 —— 回看端口(跨模块 port 模式,AccountCloser 家法):
/// 定义在消费方(transaction domain),实现在生产方(debt data 层,
/// `lib/debt/data/settlement_revoker.dart`)—— 债务数据层已依赖交易数据层,
/// 反过来再依赖就成环;实现类只持有 AppDatabase,所以在调用方的数据库
/// 事务内被调用时,它的读写与删除同生共死。
library;

/// 删除交易的回看端口。调用点:[TransactionLocalDataSource.delete] ——
/// **在删除交易的那个数据库事务里**、删行之后、写墓碑之前被调用:
/// - 抛异常 = 整次删除回滚(交易、余额冲回、期次回看一并不留);
/// - [transactionId] 不是任何债务的结清交易时必须立刻返回(默认删除
///   路径逐位不变)。
abstract interface class TransactionRemovalListener {
  Future<void> onTransactionRemoved(
    String transactionId, {
    required bool markPending,
  });
}

/// 结清交易与债务的关联快照([SettlementTransactionLookup] 的结果)。
/// 方向用 bool 承载,交易侧不 import 债务枚举。
class SettlementLink {
  final String debtId;

  /// 债务对手方名称(确认框文案直接用)。
  final String debtName;

  /// true = 借出款(应收,debt_type=2);false = 借入款(debt_type=1)。
  final bool isReceivable;

  /// 结清时勾掉的期数。
  final int settledPeriodCount;

  const SettlementLink({
    required this.debtId,
    required this.debtName,
    required this.isReceivable,
    required this.settledPeriodCount,
  });
}

/// 结清关联查询端口:「这笔交易是谁的结清交易、勾了几期」;不是任何债务
/// 的结清交易返回空。
abstract interface class SettlementTransactionLookup {
  Future<SettlementLink?> settlementLinkFor(String transactionId);
}
