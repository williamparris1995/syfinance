import 'package:equatable/equatable.dart';

import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_removal_listener.dart';
import 'package:yucai_client/transaction/domain/value_objects.dart';
import 'package:yucai_client/transaction/presentation/widgets/filter_bar.dart';

/// States for [TransactionBloc] (list-page).
///
/// - [TransactionsInitial] — pre-first-load.
/// - [TransactionsLoading] — page-1 fetch in flight; list empty.
/// - [TransactionsLoaded] — page-1 done; carries the list + cursor + filter +
///   an optional [MonthlySummary] (Task 5.2 SummaryCard).
/// - [TransactionsLoadingMore] — next-page fetch in flight; carries the
///   already-loaded list so the UI keeps rendering it.
/// - [TransactionsError] — fetch failed; retains the filter for retry.
///
/// **分页**(F7 FR-4):list-bearing 状态携带 [TransactionsLoaded.pageIndex]
/// (0 起;UI 页码 = pageIndex+1)与 `nextPageToken`(游标;空 = 末页,
/// `hasMore` 由此推出)。任一筛选/搜索/排序变化 → Load 事件重置 pageIndex=0。
///
/// **Summary** (Task 5.2): the month's [MonthlySummary] rides on
/// [TransactionsLoaded]/[TransactionsLoadingMore] via the [summary] field.
/// It is loaded in parallel with the list (separate RPC) and stamped onto
/// whatever list state is current when it resolves. `null` = not yet loaded;
/// the SummaryCard falls back to zeros. A summary-only failure does NOT blank
/// the list — it leaves [summary] at its prior value.
abstract class TransactionState extends Equatable {
  const TransactionState();
  @override
  List<Object?> get props => [];
}

class TransactionsInitial extends TransactionState {}

class TransactionsLoading extends TransactionState {
  const TransactionsLoading({this.filter = const TxnFilterState()});

  final TxnFilterState filter;

  @override
  List<Object?> get props => [filter];
}

class TransactionsLoaded extends TransactionState {
  const TransactionsLoaded({
    required this.transactions,
    required this.filter,
    this.nextPageToken = '',
    this.pageIndex = 0,
    this.summary,
    this.totalCount = 0,
    this.totals,
  });

  final List<Transaction> transactions;
  final TxnFilterState filter;

  /// 当前筛选条件下的总笔数(F81 FR-7),不随滚动加载变。
  final int totalCount;

  /// 当前筛选条件下的合计(F81 FR-8),第一页查回来时带上;之后原样携带。
  /// null = 这一次加载没有带合计(数据源不支持或出错)。
  final TxnTotals? totals;

  /// 游标(F7 FR-4):下一页 pageToken;空 = 末页。首查不带 token(第 1 页)。
  final String nextPageToken;

  /// 当前页码(0 起;UI 显示「第 N 页」= pageIndex+1)。筛选/搜索/排序变化
  /// 时由 Load 事件重置为 0;翻页([GoToTransactionsPageRequested])时 ±1。
  final int pageIndex;

  /// This month's summary for the SummaryCard. null until the parallel
  /// `TransactionSummary` RPC resolves. The bloc updates this in place via
  /// `copyWith`-style re-emit (new state object, same list) when the summary
  /// lands, so the UI rebuilds the card without touching the list.
  final MonthlySummary? summary;

  bool get hasMore => nextPageToken.isNotEmpty;

  @override
  List<Object?> get props =>
      [transactions, filter, nextPageToken, pageIndex, summary, totalCount, totals];
}

/// Next-page fetch in flight. [transactions] is the previously loaded list so
/// the UI can keep rendering it with a trailing spinner.
class TransactionsLoadingMore extends TransactionState {
  const TransactionsLoadingMore({
    required this.transactions,
    required this.filter,
    required this.nextPageToken,
    this.pageIndex = 0,
    this.summary,
    this.totalCount = 0,
    this.totals,
  });

  final List<Transaction> transactions;
  final TxnFilterState filter;

  /// 同 [TransactionsLoaded.totalCount]。
  final int totalCount;

  /// 同 [TransactionsLoaded.totals]。
  final TxnTotals? totals;

  /// 正在请求的页所用 token(翻页)或下一页 token(追加 load-more)。
  final String nextPageToken;

  /// 正在请求的页码(0 起,翻页目标页;追加 load-more 保持当前页)。
  final int pageIndex;

  final MonthlySummary? summary;

  bool get hasMore => nextPageToken.isNotEmpty;

  @override
  List<Object?> get props =>
      [transactions, filter, nextPageToken, pageIndex, summary, totalCount, totals];
}

class TransactionsError extends TransactionState {
  const TransactionsError(this.message, {this.filter = const TxnFilterState()});

  final String message;
  final TxnFilterState filter;

  @override
  List<Object?> get props => [message, filter];
}

/// Detail-page states (Task 3.2). Separate from the list lifecycle so the two
/// pages can share [TransactionBloc] without their states interfering.
///
/// - [TransactionDetailLoading] — fetch in flight.
/// - [TransactionDetailLoaded] — carries the transaction + same-account
///   recent list (best-effort; empty when the recent fetch fails or there is
///   no usable account id on the transaction).
/// - [TransactionDetailError] — primary fetch failed.
class TransactionDetailLoading extends TransactionState {}

class TransactionDetailLoaded extends TransactionState {
  const TransactionDetailLoaded({
    required this.transaction,
    this.recent = const [],
    this.settlementLink,
  });

  final Transaction transaction;

  /// Recent transactions touching the same account(s) as [transaction].
  /// Excludes [transaction] itself. Best-effort: empty when unavailable.
  final List<Transaction> recent;

  /// F77(7/10) 结清关联:「这笔交易是不是某笔债务的结清交易」;null = 不是
  /// (或查询失败,附加信息不阻塞详情)。详情页两处删除钮据此换确认文案
  /// /登录在线禁用。仅在 [TransactionBloc.settlementLookup] 非空时查询。
  final SettlementLink? settlementLink;

  @override
  List<Object?> get props => [transaction, recent, settlementLink];
}

class TransactionDetailError extends TransactionState {
  const TransactionDetailError(this.message);

  final String message;

  @override
  List<Object?> get props => [message];
}

/// Delete in flight (Task 3.2 CRUD). The detail page disables its actions
/// while this is the state so a double-tap can't fire two `delete` RPCs.
class TransactionDeleting extends TransactionState {
  const TransactionDeleting(this.previous);
  final Transaction previous;
  @override
  List<Object?> get props => [previous];
}

/// Delete succeeded (Task 3.2 CRUD). The detail page listens for this and
/// pops with `true` so the originating list refreshes.
class TransactionDeleted extends TransactionState {
  const TransactionDeleted();
}
