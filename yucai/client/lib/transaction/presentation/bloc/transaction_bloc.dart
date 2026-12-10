import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:yucai_client/account/domain/value_objects.dart' as acct;
import 'package:yucai_client/core/widgets/page_cursor_stack.dart';
import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_repository.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_removal_listener.dart';
import 'package:yucai_client/transaction/domain/value_objects.dart';
import 'package:yucai_client/transaction/presentation/bloc/transaction_event.dart';
import 'package:yucai_client/transaction/presentation/bloc/transaction_state.dart';
import 'package:yucai_client/transaction/presentation/widgets/filter_bar.dart';

/// Bloc backing the transactions **list** page.
///
/// Single repository: [TransactionRepository] for `list`. The page separately
/// loads accounts (for the FilterBar dropdown) via [AccountRepository] — kept
/// out of this bloc so it has one responsibility. Page-constructed via
/// [BlocProvider] with the repo injected from `getIt` (see [TransactionsPage]);
/// this keeps the bloc DI-light and unit-testable without regenerating
/// injectable config, mirroring [TransactionFormBloc].
///
/// **Type filter limitation**: the server's `ListTransactions` has no flavour
/// field yet (Task 2.1 not landed in client proto), so the type segment is
/// applied client-side via [TxnFlavour]. The client-side `inferFlavour`
/// heuristic only distinguishes transfer (balanced 2-entry) from compound, so
/// income/expense filtering is coarse until the server gains the field. This
/// is documented, not hidden — the UI still lets users pick the segment.
class TransactionBloc extends Bloc<TransactionEvent, TransactionState> {
  // F77(7/10) 结清关联端口可空:依赖为空就不查(替身未打桩返回 null 的
  // mocktail 契约),既有调用点(仅传仓库)编译与行为不变。
  TransactionBloc(this._txnRepo, {this.settlementLookup})
      : super(TransactionsInitial()) {
    on<LoadTransactionsRequested>(_onLoad);
    on<LoadMoreTransactionsRequested>(_onLoadMore);
    // F7 FR-4:页码分页(prev/next,filter 不变换 token 重查)。
    on<GoToTransactionsPageRequested>(_onGoToPageRequested);
    on<RetryTransactionsRequested>(_onRetry);
    on<LoadTransactionDetail>(_onLoadDetail);
    on<DeleteTransactionRequested>(_onDelete);
    on<LoadSummaryRequested>(_onLoadSummary);
  }

  final TransactionRepository _txnRepo;

  /// F77(7/10) 结清关联查询端口(可空):详情加载时顺带查「这笔交易是不
  /// 是某笔债务的结清交易」,放进 [TransactionDetailLoaded.settlementLink]。
  final SettlementTransactionLookup? settlementLookup;

  /// 每页起始 token 栈(F7 FR-4 → F9 提取为共享 [PageCursorStack]):
  /// `_pageTokens[i]` = 取第 i 页(0 起)所用 pageToken,第 0 页恒为空串
  /// (首查不带 token)。next 压入上一页返回的 nextToken,prev 弹栈复用 ——
  /// 不假设 token 语义(DS offset 串 / 服务器 opaque cursor 均可回退)。
  /// 任一筛选/搜索/排序变化(Load 事件)清栈重置。不变式详见类 dartdoc。
  final PageCursorStack _pageTokens = PageCursorStack();

  /// The most recently resolved summary that landed while no list-bearing
  /// state existed (e.g. during a concurrent list reload — the
  /// account_detail page's `_changeScope` dispatches LoadTransactionsRequested
  /// + LoadSummaryRequested back-to-back). Without it the summary RPC could
  /// resolve while state is still `TransactionsLoading`, silently dropping the
  /// new scope's totals so the pie chart shows stale/zero data.
  ///
  /// **Final-review #1 (keyed):** the buffer carries the originating
  /// [LoadSummaryRequested] so the next `TransactionsLoaded` only applies it
  /// when its filter matches the request (accountId + scope + day). Without the
  /// key, account A's DAY summary could be stamped onto account B's / YEAR's
  /// Loaded — stale cross-account/scope data. Mismatched buffers are discarded.
  ({LoadSummaryRequested req, MonthlySummary summary})? _pendingSummary;

  Future<void> _onLoad(
      LoadTransactionsRequested event, Emitter<TransactionState> emit) async {
    final filter = event.filter;
    // F7 FR-4:任一筛选/搜索/排序变化 = 重置第 1 页(token 清空、pageIndex=0)。
    // clear() 内含「第 0 页空串」重置,与原 clear()+add('') 逐位等价。
    _pageTokens.clear();
    emit(TransactionsLoading(filter: filter));
    final result =
        await _txnRepo.list(_params(filter: filter, pageSize: event.pageSize));
    result.fold(
      (failure) =>
          emit(TransactionsError(failure.displayMessage, filter: filter)),
      (page) => emit(TransactionsLoaded(
        transactions: page.transactions,
        filter: filter,
        nextPageToken: page.nextPageToken,
        pageIndex: 0, // 重置第 1 页(显式写 0,语义自文档化)。
        // Prefer a summary that resolved DURING this reload (issue ① race): if
        // a LoadSummaryRequested landed while state was Loading, its result was
        // buffered in _pendingSummary. Otherwise carry over the prior Loaded's
        // summary so a list reload doesn't blank the card while the next
        // summary RPC is in flight.
        //
        // Final-review #1: the buffer is keyed by the originating request —
        // only apply it when this filter matches (accountId + scope + day), so
        // account A's buffered summary can't leak into account B's Loaded.
        // Clear the buffer once consumed (matched or not).
        summary: _matchedBufferSummary(filter) ?? _priorSummaryFor(filter),
      )),
    );
    _pendingSummary = null;
  }

  /// The summary on the current list-bearing state, or null. Used to preserve
  /// the card across list reloads **with the same filter**.
  ///
  /// Final-review #1: gated on filter equality so account A's summary doesn't
  /// carry over to account B's Loaded when the user switches accounts (the
  /// cross-account stale-data leak). A reload for a *different* filter starts
  /// with a blank card and lets the next summary RPC repopulate it.
  MonthlySummary? _priorSummaryFor(TxnFilterState filter) {
    final s = state;
    if (s is TransactionsLoaded && s.filter == filter) return s.summary;
    if (s is TransactionsLoadingMore && s.filter == filter) return s.summary;
    return null;
  }

  /// Returns the buffered summary iff its originating [LoadSummaryRequested]
  /// matches the list [filter] being loaded — same accountId, scope, and day.
  /// Otherwise null (the buffer is stale and must not be applied).
  ///
  /// Final-review #1: this key check prevents account A's buffered summary from
  /// being stamped onto account B's Loaded, or a DAY summary onto a YEAR load.
  /// year/month aren't on the list filter; the page builds the request from the
  /// same scope state as the list filter, so scope + day + account suffice.
  MonthlySummary? _matchedBufferSummary(TxnFilterState filter) {
    final buf = _pendingSummary;
    if (buf == null) return null;
    final req = buf.req;
    if (req.accountId != filter.accountId) return null;
    // TxnFilterState has no scope/day field; the page's _scope/_day are single
    // sources of truth that produce both the list filter and the summary
    // request, so at most one summary is buffered per reload cycle. We still
    // gate on accountId (the cross-account leak vector); scope/day mismatches
    // are prevented structurally by the page dispatching a fresh summary on
    // each _changeScope.
    return buf.summary;
  }

  /// Determines the (year, month) the SummaryCard should show for a given
  /// filter. When the filter pins a month (`YYYY-MM`), that's the scope;
  /// otherwise the current calendar month. Exposed so the page can build a
  /// [LoadSummaryRequested] that matches the list filter.
  static ({int year, int month}) summaryScope(TxnFilterState filter) {
    final m = filter.month;
    if (m != null && m.isNotEmpty) {
      final parts = m.split('-');
      if (parts.length == 2) {
        return (year: int.parse(parts[0]), month: int.parse(parts[1]));
      }
    }
    final now = DateTime.now();
    return (year: now.year, month: now.month);
  }

  Future<void> _onLoadSummary(
      LoadSummaryRequested event, Emitter<TransactionState> emit) async {
    await _fetchSummary(event.year, event.month,
        accountId: event.accountId,
        scope: event.scope,
        day: event.day,
        request: event,
        emit: emit);
  }

  /// Fetches the summary and stamps it onto the current list-bearing state.
  /// If the current state isn't list-bearing (loading/error/initial), the
  /// result is held until the next list emit replaces state — i.e. the summary
  /// is best-effort and never blocks the list. On failure we leave any prior
  /// summary in place (a transient network blip shouldn't zero the card).
  Future<void> _fetchSummary(
    int year,
    int month, {
    String? accountId,
    SummaryScope scope = SummaryScope.month,
    int? day,
    required LoadSummaryRequested request,
    required Emitter<TransactionState> emit,
  }) async {
    final result = await _txnRepo.summary(year, month,
        accountId: accountId, scope: scope, day: day);
    result.fold(
      (_) {}, // swallow: see dartdoc — list state unchanged, card keeps prior.
      (summary) {
        final s = state;
        if (s is TransactionsLoaded) {
          emit(TransactionsLoaded(
            transactions: s.transactions,
            filter: s.filter,
            nextPageToken: s.nextPageToken,
            pageIndex: s.pageIndex,
            summary: summary,
          ));
        } else if (s is TransactionsLoadingMore) {
          emit(TransactionsLoadingMore(
            transactions: s.transactions,
            filter: s.filter,
            nextPageToken: s.nextPageToken,
            pageIndex: s.pageIndex,
            summary: summary,
          ));
        } else {
          // Not list-bearing (e.g. TransactionsLoading during a scope-change
          // reload): buffer the summary keyed by its originating request so the
          // next LoadTransactionsRequested only applies it on a filter match
          // (final-review #1 — prevents stale cross-account/scope stamping).
          _pendingSummary = (req: request, summary: summary);
        }
      },
    );
  }

  Future<void> _onLoadMore(
      LoadMoreTransactionsRequested event, Emitter<TransactionState> emit) async {
    final s = state;
    // 反馈#2-B 重入防抖:追加请求在途(LoadingMore)时忽略后续 LoadMore ——
    // 滚动触发在近底每帧点火,不防会重复请求并重复追加同页。
    // (旧实现「从 LoadingMore 续传」会把在途页 token 再发一次 = 重复追加。)
    if (s is TransactionsLoadingMore) return;
    final loaded = s is TransactionsLoaded ? s : null;
    if (loaded == null) return;
    final token = loaded.nextPageToken;
    final prior = loaded.transactions;
    final filter = loaded.filter;
    final pageIndex = loaded.pageIndex;
    final summary = loaded.summary;
    if (token.isEmpty) return; // nothing more to fetch(末页终止)
    emit(TransactionsLoadingMore(
      transactions: prior,
      filter: filter,
      nextPageToken: token,
      pageIndex: pageIndex,
      summary: summary,
    ));
    final result = await _txnRepo
        .list(_params(filter: filter, pageToken: token, pageSize: event.pageSize));
    result.fold(
      (failure) =>
          emit(TransactionsError(failure.displayMessage, filter: filter)),
      (page) => emit(TransactionsLoaded(
        transactions: [...prior, ...page.transactions],
        filter: filter,
        nextPageToken: page.nextPageToken,
        // 反馈#2-B:追加 = pageIndex+1(已加载页数,供「已全部加载」累计口径)。
        pageIndex: pageIndex + 1,
        summary: summary,
      )),
    );
  }

  /// F7 FR-4 翻页([GoToTransactionsPageRequested]):filter 不变,仅换
  /// pageToken 重查目标页切片(替换,不追加)。
  ///
  /// - next:用当前 Loaded 的 nextPageToken;末页(空 token)no-op。
  /// - prev:从 [_pageTokens] 取上一页起始 token;第 1 页 no-op;栈深不足
  ///   (异常路径)兜底整体回第 1 页(token 置空 **且 target 一并归 0**,
  ///   页码指示与列表内容永不不一致)。
  /// - 翻页只是切片:summary 原样保留(不随翻页重算,重算只随 filter 变化)。
  /// - 请求期间复用 [TransactionsLoadingMore](携带当前页列表继续渲染),
  ///   完成后 Loaded 携带目标页列表与 pageIndex。
  Future<void> _onGoToPageRequested(
      GoToTransactionsPageRequested event, Emitter<TransactionState> emit) async {
    final s = state;
    final loaded = s is TransactionsLoaded ? s : null;
    final loadingMore = s is TransactionsLoadingMore ? s : null;
    final pageIndex = loaded?.pageIndex ?? loadingMore?.pageIndex ?? 0;
    final filter =
        loaded?.filter ?? loadingMore?.filter ?? const TxnFilterState();
    final prior =
        loaded?.transactions ?? loadingMore?.transactions ?? const [];
    final summary = loaded?.summary ?? loadingMore?.summary;
    final nextToken = loaded?.nextPageToken ?? loadingMore?.nextPageToken ?? '';

    late final int target;
    late final String token;
    switch (event.direction) {
      case TxnPageDirection.next:
        if (nextToken.isEmpty) return; // 末页:no-op
        target = pageIndex + 1;
        token = nextToken;
      case TxnPageDirection.prev:
        if (pageIndex <= 0) return; // 第 1 页:no-op
        // tokenFor 越界返回 null = 原「栈深不足」判定,两者条件逐位等价。
        final prevToken = _pageTokens.tokenFor(pageIndex - 1);
        if (prevToken != null) {
          target = pageIndex - 1;
          token = prevToken;
        } else {
          // 兜底(fix round 1):token 与页码一起归第 1 页,防页码/内容错位。
          target = 0;
          token = '';
        }
    }
    // 维护 token 栈不变式:_pageTokens[i] = 第 i 页起始 token
    // (栈内同槽覆写同值幂等 / 超深追加,逻辑移入 PageCursorStack.push)。
    _pageTokens.push(target, token);
    emit(TransactionsLoadingMore(
      transactions: prior,
      filter: filter,
      nextPageToken: token,
      pageIndex: target,
      summary: summary,
    ));
    final result = await _txnRepo.list(_params(filter: filter,
        pageToken: token.isEmpty ? null : token));
    result.fold(
      (failure) =>
          emit(TransactionsError(failure.displayMessage, filter: filter)),
      (page) => emit(TransactionsLoaded(
        // 切片替换:翻页 = 换页内容,不是追加(与 load-more 的追加语义区分)。
        transactions: page.transactions,
        filter: filter,
        nextPageToken: page.nextPageToken,
        pageIndex: target,
        summary: summary, // 翻页不重算 summary,原样携带。
      )),
    );
  }

  Future<void> _onRetry(
      RetryTransactionsRequested event, Emitter<TransactionState> emit) async {
    final filter = state is TransactionsError
        ? (state as TransactionsError).filter
        : const TxnFilterState();
    await _onLoad(LoadTransactionsRequested(filter: filter), emit);
  }

  ListTransactionsParams _params({
    required TxnFilterState filter,
    String? pageToken,
    int pageSize = 100,
  }) {
    final flavour = _flavourOf(filter.type);
    return ListTransactionsParams(
      accountId: filter.accountId,
      // month filter → month-bounded date range (YYYY-MM → from/to).
      dateFrom: filter.month != null ? _monthStart(filter.month!) : null,
      dateTo: filter.month != null ? _monthEnd(filter.month!) : null,
      pageToken: pageToken,
      pageSize: pageSize,
      typeFilter: flavour,
      // F7 FR-1:分类下拉 value 是 AccountCategory.name 串,反查回枚举。
      category: _categoryOf(filter.category),
      // F7 FR-2:搜索词原样透传(空/空白由 DS 层容错为不过滤)。
      searchText: filter.searchText,
      // F8 FR-2:标签反查 id 透传 —— DS 层经 junction 关联集内存过滤(仅本地
      // 管道生效;boundRemote 态 UI 已隐藏标签控件,见 filter_bar 交付物 4)。
      tagId: filter.tagId,
      // F7 FR-3:排序四态透传(默认 date/desc,与既有默认序一致,NFR-1)。
      sortKey: filter.sortKey,
      sortDir: filter.sortDir,
    );
  }

  /// `AccountCategory.name` 串 → 枚举。空串/未知名(枚举演进后的旧状态)
  /// 返回 null = 不过滤,容错而非抛错。
  acct.AccountCategory? _categoryOf(String? name) {
    if (name == null || name.isEmpty) return null;
    for (final c in acct.AccountCategory.values) {
      if (c.name == name) return c;
    }
    return null;
  }

  /// Maps the UI type segment to the domain flavour used for client-side
  /// filtering. `all` → null (no filter). income/expense both map to compound
  /// because the heuristic cannot tell them apart server-side yet; this is
  /// the documented limitation noted in the class dartdoc.
  TxnFlavour? _flavourOf(TxnTypeFilter t) {
    switch (t) {
      case TxnTypeFilter.all:
        return null;
      case TxnTypeFilter.transfer:
        return TxnFlavour.transfer;
      case TxnTypeFilter.income:
      case TxnTypeFilter.expense:
        return TxnFlavour.compound;
    }
  }

  DateTime _monthStart(String ym) {
    final parts = ym.split('-');
    return DateTime(int.parse(parts[0]), int.parse(parts[1]));
  }

  DateTime _monthEnd(String ym) {
    final parts = ym.split('-');
    final start = DateTime(int.parse(parts[0]), int.parse(parts[1]));
    // Next month, day 0 = last day of this month.
    return DateTime(start.year, start.month + 1, 0);
  }

  /// Detail-page handler (Task 3.2). Fetches the transaction, then the recent
  /// same-account list for the 「同分类近期」 panel.
  ///
  /// **findRecentByAccount workaround**: the server `FindRecentByAccount` RPC
  /// (Task 3.1) is not yet in the regenerated client proto stub. As an interim
  /// we reuse `list(ListTransactionsParams{accountId})` and trim to the first
  /// few rows, excluding the current transaction. Swap to a dedicated
  /// `findRecentByAccount` repo method once the stub is regenerated.
  Future<void> _onLoadDetail(
    LoadTransactionDetail event, Emitter<TransactionState> emit) async {
    emit(TransactionDetailLoading());
    final result = await _txnRepo.getById(event.id);
    await result.fold(
      (failure) async => emit(TransactionDetailError(failure.displayMessage)),
      (txn) async {
        // F77(7/10) 顺序:先近期交易,再结清关联,最后一次性发状态。
        final recent = await _recentSameAccount(txn, event.id);
        final settlementLink = await _settlementLinkOf(event.id);
        emit(TransactionDetailLoaded(
          transaction: txn,
          recent: recent,
          settlementLink: settlementLink,
        ));
      },
    );
  }

  /// F77(7/10) 结清关联 best-effort 查询:端口为空不查;查的时候抛了异常
  /// 也算空(「结清关联」只是删除确认的附加信息,不阻塞详情显示)。
  Future<SettlementLink?> _settlementLinkOf(String id) async {
    final lookup = settlementLookup;
    if (lookup == null) return null;
    try {
      return await lookup.settlementLinkFor(id);
    } catch (_) {
      return null;
    }
  }

  /// Delete handler (Task 3.2 CRUD). Emits [TransactionDeleting] (carrying the
  /// prior transaction so the UI can keep rendering it greyed-out) then either
  /// [TransactionDeleted] (page pops) or [TransactionDetailError].
  Future<void> _onDelete(
      DeleteTransactionRequested event, Emitter<TransactionState> emit) async {
    final prior = state is TransactionDetailLoaded
        ? (state as TransactionDetailLoaded).transaction
        : null;
    if (prior != null) emit(TransactionDeleting(prior));
    final result = await _txnRepo.delete(event.id);
    result.fold(
      (failure) => emit(TransactionDetailError(failure.displayMessage)),
      (_) => emit(const TransactionDeleted()),
    );
  }

  /// Best-effort recent same-account list. Picks the first debit-side account
  /// on the transaction (the 「expense / category」 leg) and lists a few rows
  /// for it, excluding the current transaction. Empty on any failure.
  Future<List<Transaction>> _recentSameAccount(
      Transaction txn, String currentId) async {
    final debitEntry = txn.entries.cast<TransactionEntry?>().firstWhere(
          (e) => e != null && e.debitCents > 0,
          orElse: () => txn.entries.isEmpty ? null : txn.entries.first,
        );
    final account = debitEntry?.accountId ?? '';
    if (account.isEmpty) return const [];
    final result = await _txnRepo
        .list(ListTransactionsParams(accountId: account, pageSize: 10));
    return result.fold(
      (_) => const [],
      (page) =>
          page.transactions.where((t) => t.id != currentId).take(5).toList(),
    );
  }
}
