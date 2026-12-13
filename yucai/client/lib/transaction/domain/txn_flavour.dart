import 'package:yucai_client/account/domain/value_objects.dart';
import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/domain/value_objects.dart';

/// 按账户类型判断一笔交易的类型(F81,ADR-5)。
///
/// 行渲染、列表筛选、合计聚合三处都调这一个函数——同一条规则只写一份。
/// 规则与此前行渲染里的判断逐条相同,只是挪到了领域层:
///   - 恰好两条分录、两端都是资产账户 → [TxnFlavour.transfer];
///   - 恰好两条分录、有一条的账户查不到([typeOf] 返回 null)→ 两条且平衡
///     算转账,否则往下走;
///   - 按分录的先后顺序看,第一条落在支出账户或收入账户上的分录决定类型;
///   - 都没有落在支出或收入账户上 → [TxnFlavour.compound](例如资产账户与
///     负债账户之间的还款)。
///
/// 不看账户类型的 [inferFlavour] 保留,给详情页和远端数据层里没有账户信息
/// 的调用方用。
TxnFlavour txnFlavourOfTypes(
    Transaction txn, AccountType? Function(String accountId) typeOf) {
  if (txn.entries.length == 2) {
    final first = typeOf(txn.entries[0].accountId);
    final second = typeOf(txn.entries[1].accountId);
    if (first == null || second == null) {
      if (txn.isBalanced) return TxnFlavour.transfer;
    } else if (first == AccountType.asset && second == AccountType.asset) {
      return TxnFlavour.transfer;
    }
  }
  for (final e in txn.entries) {
    final type = typeOf(e.accountId);
    if (type == AccountType.expense) return TxnFlavour.expense;
    if (type == AccountType.income) return TxnFlavour.income;
  }
  return TxnFlavour.compound;
}
