/// F81 交易记录页的进入意图(ADR-9)。
///
/// 首页与账户详情页的「近期交易」面板各有一个进交易记录页的入口。进去之后
/// 看到的范围和筛选要与入口文案一致(「查看本月交易」「查看本账户本月交易」),
/// 所以入口带着一份「进入意图」,经路由参数送到页面:
///
///   | 路由参数                        | 意图           | 进入后的筛选                        |
///   |---------------------------------|----------------|-------------------------------------|
///   | 没有参数(侧栏、命令面板)        | 没有意图       | 本页缺省(本月);页面已挂载时不动    |
///   | [txnEntryResetThisMonthExtra]   | resetThisMonth | 重置为本月,去掉其余筛选            |
///   | [txnEntryForAccountExtra]       | account        | 该账户加本月                        |
///   | `{'tagId': id}`(标签页)         | tag            | 该标签加全部时间                    |
///
/// 页面第一次创建时由路由层按意图发首查。页面已经挂载时(这个分支常驻,切走
/// 再回来还是同一个页面),意图经 `didUpdateWidget` 送到页面,由页面重新加载。
/// 「entry」「nonce」的取值与两个构造函数只写在这个文件里。
///
/// 序号用来区分两件事:又一次从入口进来(新序号,重新加载)与上层重建把同一个
/// 意图又送了一遍(序号没变,不动,用户改过的筛选不会被冲掉)。
library;

import 'package:yucai_client/transaction/domain/txn_range.dart';
import 'package:yucai_client/transaction/presentation/widgets/filter_bar.dart';

enum TxnEntryKind { resetThisMonth, account, tag }

class TxnEntryIntent {
  const TxnEntryIntent({
    required this.kind,
    this.accountId,
    this.tagId,
    this.nonce = 0,
  });

  final TxnEntryKind kind;

  /// [TxnEntryKind.account] 限定的账户 id;其余意图是 null。
  final String? accountId;

  /// [TxnEntryKind.tag] 限定的标签 id;其余意图是 null。
  final String? tagId;

  /// 这一次进入的序号。同一种意图每从入口进来一次就换一个新序号。
  final int nonce;

  /// 这个意图对应的筛选(路由层的首查与页面的重新加载共用同一份)。
  TxnFilterState get filter => switch (kind) {
        TxnEntryKind.resetThisMonth => TxnFilterState.listPageDefault,
        TxnEntryKind.account => TxnFilterState(
            accountId: accountId,
            range: const TxnRange.preset(TxnRangePreset.thisMonth),
          ),
        TxnEntryKind.tag => TxnFilterState(tagId: tagId),
      };
}

const txnEntryKey = 'entry';
const txnNonceKey = 'nonce';
const txnEntryResetThisMonth = 'resetThisMonth';
const txnEntryAccount = 'account';

int _lastNonce = 0;

/// 首页「近期交易」面板入口的路由参数:重置为本月,去掉其余筛选。
Map<String, Object?> txnEntryResetThisMonthExtra() => {
      txnEntryKey: txnEntryResetThisMonth,
      txnNonceKey: ++_lastNonce,
    };

/// 账户详情页「近期交易」面板入口的路由参数:该账户加本月,去掉其余筛选。
Map<String, Object?> txnEntryForAccountExtra(String accountId) => {
      txnEntryKey: txnEntryAccount,
      'accountId': accountId,
      txnNonceKey: ++_lastNonce,
    };

/// 把路由参数翻译成进入意图;不是入口带来的参数(没有意图)返回 null。
TxnEntryIntent? txnEntryIntentOf(Object? extra) {
  if (extra is! Map) return null;
  final rawNonce = extra[txnNonceKey];
  final nonce = rawNonce is int ? rawNonce : 0;
  switch (extra[txnEntryKey]) {
    case txnEntryResetThisMonth:
      return TxnEntryIntent(kind: TxnEntryKind.resetThisMonth, nonce: nonce);
    case txnEntryAccount:
      final accountId = extra['accountId'];
      if (accountId is! String || accountId.isEmpty) return null;
      return TxnEntryIntent(
          kind: TxnEntryKind.account, accountId: accountId, nonce: nonce);
  }
  // 标签页的标签卡:照旧只带 tagId(push 出来的是新页面,不需要序号)。
  final tagId = extra['tagId'];
  if (tagId is String && tagId.isNotEmpty) {
    return TxnEntryIntent(kind: TxnEntryKind.tag, tagId: tagId);
  }
  return null;
}
