import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:yucai_client/account/domain/account_visibility.dart';
import 'package:yucai_client/account/domain/entities/account_entity.dart';
import 'package:yucai_client/account/domain/repositories/account_repository.dart';
import 'package:yucai_client/account/domain/value_objects.dart';
import 'package:yucai_client/core/theme/app_design.dart';
import 'package:yucai_client/core/selection/page_text_selection.dart';
import 'package:yucai_client/core/selection/tracked_list_view.dart';
import 'package:yucai_client/app/route_observer.dart';
import 'package:yucai_client/core/widgets/app_toast.dart';
import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/domain/txn_range.dart';
import 'package:yucai_client/transaction/domain/value_objects.dart';
import 'package:yucai_client/transaction/presentation/bloc/transaction_bloc.dart';
import 'package:yucai_client/transaction/presentation/bloc/transaction_event.dart';
import 'package:yucai_client/transaction/presentation/bloc/transaction_state.dart';
import 'package:yucai_client/transaction/presentation/pages/transaction_form_page.dart';
import 'package:yucai_client/transaction/presentation/widgets/filter_bar.dart';
import 'package:yucai_client/transaction/presentation/widgets/txn_list.dart';
import 'package:yucai_client/transaction/presentation/widgets/txn_range_button.dart';
import 'package:yucai_client/transaction/presentation/txn_entry_intent.dart';
import 'package:yucai_client/transaction/presentation/widgets/responsive_layout.dart';
import 'package:yucai_client/transaction/presentation/widgets/summary_card.dart';

/// 交易记录页。对齐 YNAB/MoneyWiz 式桌面主流形态(反馈#2-B 无限滚动改版;
/// F81 换成时间范围、合计与按月分段):
///   - 页头：H1「交易记录」+ 副标题（范围标签 · 共 N 笔,N 是当前筛选条件下的
///     总数）+ 导出按钮
///   - 汇总四卡（SummaryCard）—— 当前范围与筛选下的收入/支出/净额/日均,数字
///     取第一页查回来的合计
///   - 类型分段 + TxnFilterBar（搜索框 + 账户/分类下拉 + 范围钮 + 标签下拉 +
///     排序 + 重置）
///   - 单一 ListView.builder 虚拟化列表,按日期排序时数据 = 分组展开模型：
///     月份节头（「2026 年 12 月」+ 整月笔数与收支小计）→ 日表头（「12 月 10 日
///     · 周四 · 2 笔」）→ 表格行（日期 / 交易详情（图标+描述）/ 分类 chip /
///     账户标签 / 金额 / ⋯ 操作）；按金额排序时不分段,只有行
///   - 滚动加载：距底 <400px 自动追加下一页（首页 [listPageSize] 条，追加
///     同页大小）；页脚「已显示 N 笔 · 共 M 笔」,全部加载完是「已全部加载 ·
///     共 M 笔」
///   - Mobile：卡片堆叠 + 汇总条（TxnRow 移动分支），同一分组展开模型
///   - 选字与复制(F82):页身包在页面级组件(PageTextSelection)里——拖选、
///     双击、三击、长按都是框架的行为;Ctrl+C 按行与格拼装(行打「一行」的
///     标记,描述格打「格」的标记,格间制表符、行间换行);全选管到全部已加载
///     的笔(列表是可建完的 TrackedListView),菜单项写「全选已加载的 N 笔」;
///     右键落在选中的文字上出选区菜单、落在行上出行菜单,由页面级组件裁决
///
/// 三尺寸响应式（Desktop ≥1200 / Tablet 600–1200 / Mobile ≤600）。
///
/// Bloc 来源（按优先级）：
///   1. [bloc] 构造参数 —— 测试注入预构造 bloc。
///   2. 路由层 BlocProvider —— 生产路径（见 router.dart `/transactions` 分支）。
class TransactionsPage extends StatelessWidget {
  const TransactionsPage({
    super.key,
    this.bloc,
    this.initialFilter,
    this.entryIntent,
  });

  /// 无限滚动首页/追加页大小（反馈#2-B 拍板 50）。路由层首查与本页内的
  /// 筛选/回拉/滚动追加共用同一常量;账户详情页的近期交易也用它(F84)。
  static const int listPageSize = txnListPageSize;

  /// 测试可注入预构造 bloc；生产路径留空，bloc 由路由层 BlocProvider 提供。
  final TransactionBloc? bloc;

  /// 初始筛选:路由层按进入意图(或本页缺省)算出来的,首查与它同口径;null = 默认。
  /// 列表首查由路由层 bloc.create 派发,这里只给页面内的筛选状态对齐口径。
  final TxnFilterState? initialFilter;

  /// 进入意图(F81 ADR-9):首页与账户详情页的入口经路由参数带来;null = 没有
  /// 意图(侧栏、命令面板)。页面第一次创建时首查已按它发;页面已经挂载时又
  /// 收到新的意图(序号变了),页面按它重新加载。
  final TxnEntryIntent? entryIntent;

  @override
  Widget build(BuildContext context) {
    final injected = bloc;
    if (injected != null) {
      return BlocProvider<TransactionBloc>.value(
        value: injected,
        child: _TransactionsView(
          initialFilter: initialFilter,
          entryIntent: entryIntent,
        ),
      );
    }
    // 生产路径：bloc 由路由层 `/transactions` 分支的 BlocProvider 提供。
    return _TransactionsView(
      initialFilter: initialFilter,
      entryIntent: entryIntent,
    );
  }
}

class _TransactionsView extends StatefulWidget {
  const _TransactionsView({this.initialFilter, this.entryIntent});

  /// 见 [TransactionsPage.initialFilter]。
  final TxnFilterState? initialFilter;

  /// 见 [TransactionsPage.entryIntent]。
  final TxnEntryIntent? entryIntent;

  @override
  State<_TransactionsView> createState() => _TransactionsViewState();
}

class _TransactionsViewState extends State<_TransactionsView> with RouteAware {
  /// 上一次应用过的进入意图的序号(F81 ADR-9);挂载时没有意图是 null。
  int? _appliedNonce;

  @override
  void initState() {
    super.initState();
    // 挂载时的意图由路由层负责(首查就是按它发的),这里只记下序号:之后上层
    // 重建把同一个意图再送一遍,不重放。
    _appliedNonce = widget.entryIntent?.nonce;
  }

  @override
  void didUpdateWidget(covariant _TransactionsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // F81 ADR-9:页面已经挂载(分支常驻)时又从入口进来 —— 路由层的构建函数
    // 重跑,新的意图送到这里。没有意图(侧栏进入)或序号没变(上层重建)不动,
    // 用户改过的范围与筛选保留(FR-12);序号变了就按意图的筛选重新加载
    // (与首查同口径:带合计、同一页大小)。
    final intent = widget.entryIntent;
    if (intent == null || intent.nonce == _appliedNonce) return;
    _appliedNonce = intent.nonce;
    context.read<TransactionBloc>().add(LoadTransactionsRequested(
        filter: intent.filter, pageSize: TransactionsPage.listPageSize));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 订阅 transactions branch 专用 RouteObserver(F14 疑点 #3,照
    // accounts_page 先例):本页位于 StatefulShellRoute 的 IndexedStack 分支
    // 内常驻,顶栏创建(/transactions/new)或详情/编辑页提交 pop 回来时不会
    // 自动重建 —— didPopNext 统一触发回拉。前提:transactions branch 已挂
    // observers:[transactionsRouteObserver](router.dart),push/pop 都发生在
    // 该 branch 的嵌套 Navigator 上。
    transactionsRouteObserver.subscribe(
        this, ModalRoute.of(context)! as PageRoute);
  }

  @override
  void dispose() {
    transactionsRouteObserver.unsubscribe(this);
    super.dispose();
  }

  @override
  void didPopNext() {
    // F14 疑点 #3:pop 回列表 → 既有 Load 路径回拉(保留筛选,照 F7 语义,
    // _reloadAfterMutation 读当前 state.filter)。
    if (!mounted) return;
    _reloadAfterMutation();
  }

  /// FilterBar 受控状态：任何变化都重新发起 LoadTransactionsRequested。
  /// Load = 重置第 1 页(#2-B:追加页清零)。汇总卡不单独请求:第一页查回来
  /// 时带着当前筛选条件下的合计(F81 FR-8)。
  void _onFilterChanged(TxnFilterState next) {
    final bloc = context.read<TransactionBloc>();
    bloc.add(LoadTransactionsRequested(
        filter: next, pageSize: TransactionsPage.listPageSize));
  }

  Future<void> _openCreateForm() async {
    final ok = await Navigator.of(context).push<bool>(
          MaterialPageRoute(
            builder: (_) => const TransactionFormPage(),
          ),
        ) ??
        false;
    if (ok && mounted) {
      // 回拉统一由 didPopNext 承担(F14 #3):本 push 也落在 branch 的嵌套
      // Navigator 上,pop 必触发 RouteAware;此处只负责成功 toast,避免
      // 双重 Load 造成两次 loading 闪烁。
      AppToast.show(context, '交易已记录');
    }
  }

  void _reloadAfterMutation() {
    final bloc = context.read<TransactionBloc>();
    final state = bloc.state;
    final filter = state is TransactionsLoaded
        ? state.filter
        : (state is TransactionsError ? state.filter : const TxnFilterState());
    bloc.add(LoadTransactionsRequested(
        filter: filter, pageSize: TransactionsPage.listPageSize));
  }

  void _openDetail(String id) {
    // GoRouter 管理 /transactions/:id —— Navigator.pushNamed 不认(GoRouter 用
    // context.push by path)。改 context.push,mobile 整卡 tap + tablet/desktop
    // more 按钮(_RowOpMenu)都走此 → 跳交易详情。
    context.push('/transactions/$id');
  }

  void _export() {
    // 导出占位：原型有「导出」按钮但后端导出 RPC 尚未落地；此处仅提示。
    if (!mounted) return;
    AppToast.show(context, '导出功能即将上线');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.yucai.bg,
      // 创建入口移至全局 _TopBar(app_shell 路由感知创建按钮 /transactions/new);
      // emptyState 仍保留 _openCreateForm 引导。
      // F82:全页面文字选中与复制。页面级组件包住整个页身——加载态、错误态也在里面,出错
      // 时页面上的错误文案选得中、复制得到(FR-1)。全选的菜单项写明范围:已经取回的笔数
      // (页脚「已显示 N 笔」的那个数),取值时读 bloc 当前的状态。
      body: PageTextSelection(
        selectAllLabel: SelectAllLabel(
          unit: '笔',
          loadedCount: () {
            final TransactionState s = context.read<TransactionBloc>().state;
            return s is TransactionsLoaded
                ? s.transactions.length
                : (s is TransactionsLoadingMore ? s.transactions.length : 0);
          },
        ),
        child: BlocConsumer<TransactionBloc, TransactionState>(
          listener: (context, state) {
            // 错误态统一在 builder 内的 _ErrorView 展示（含重试按钮），
            // 不再额外弹 toast，避免「错误文案」在屏幕上重复出现。
          },
          builder: (context, state) {
            if (state is TransactionsInitial || state is TransactionsLoading) {
              return const Center(child: CircularProgressIndicator());
            }
            if (state is TransactionsError) {
              return _ErrorView(
                message: state.message,
                onRetry: () => context
                    .read<TransactionBloc>()
                    .add(RetryTransactionsRequested()),
                onCreate: _openCreateForm,
              );
            }
            // TransactionsLoaded / TransactionsLoadingMore —— 两者都携带列表。
            if (state is! TransactionsLoaded && state is! TransactionsLoadingMore) {
              return const Center(child: CircularProgressIndicator());
            }
            // 空列表(如切到无记录月份)保留 _Content 的 header(mobile month-bar/
            // sum-card/筛选 或 desktop _Header/SummaryCard/TxnFilterBar),列表区
            // 显示空提示(不再全屏 _EmptyView 覆盖 header)。
            return _Content(
              state: state,
              loadingMore: state is TransactionsLoadingMore,
              onFilterChanged: _onFilterChanged,
              onCreate: _openCreateForm,
              onExport: null, // F63 FR-7:导出后端未落地,入口隐藏(死按钮退役)
              onOpenDetail: _openDetail,
              // 反馈1b:右键删除后回拉(保留筛选,同 didPopNext 语义)。
              onRowDeleted: _reloadAfterMutation,
            );
          },
        ),
      ),
    );
  }
}

// ───────────────────────── 主内容 ─────────────────────────
//
// #2-B 无限滚动:列表区改为单一 ListView.builder(虚拟化),数据 = 分组
// 展开模型(头块 → 月份节头 → 日表头 → 行 … 页脚)。滚动控制器归 _Content
// State 持有:距底 <400px 发 LoadMoreTransactionsRequested(页面侧仅
// Loaded+hasMore 才发,bloc 侧 LoadingMore 再兜一道防抖)。

class _Content extends StatefulWidget {
  const _Content({
    required this.state,
    required this.loadingMore,
    required this.onFilterChanged,
    required this.onCreate,
    this.onExport, // F63 FR-7:可空 = 入口隐藏
    required this.onOpenDetail,
    this.onRowDeleted,
  });

  /// TransactionsLoaded or TransactionsLoadingMore (both carry the list).
  final TransactionState state;
  final bool loadingMore;
  final ValueChanged<TxnFilterState> onFilterChanged;
  final VoidCallback onCreate;
  final VoidCallback? onExport; // F63 FR-7:可空
  final ValueChanged<String> onOpenDetail;

  /// 反馈1b:行右键删除成功后的回拉(透传至 _TxTableRow)。
  final VoidCallback? onRowDeleted;

  @override
  State<_Content> createState() => _ContentState();
}

class _ContentState extends State<_Content> {
  /// 附着页面主滚动,仅用于读取**定形后**的距底 extent(见
  /// [_onScrollNotification] 的估值坑)。
  final ScrollController _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  /// 距底触发追加(#2-B)。评估时机:
  ///  - [ScrollUpdateNotification]:滚动途中持续评估(真实设备连续拖动,
  ///    extent 估值随布局收敛,近底即触发);
  ///  - [ScrollEndNotification] + 帧后回调:滚动收尾时通知携带的 metrics
  ///    取自**布局刷新前**(ListView 的 maxExtent 是估值,大步拖动只发
  ///    一次 update 且估值偏大,通知口径会漏判)—— 帧后布局定形,按
  ///    controller 活值再评一次。
  ///
  /// 防抖:仅 Loaded 且 hasMore 才发;LoadingMore 在途期间 bloc 侧兜底
  /// 忽略(见 TransactionBloc._onLoadMore)。
  bool _onScrollNotification(ScrollNotification n) {
    // depth==0:只看本页滚动(过滤筛选输入框等内嵌 scrollable)。
    if (n.depth != 0) return false;
    switch (n) {
      case ScrollUpdateNotification():
        _maybeRequestLoadMore();
      case ScrollEndNotification():
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _maybeRequestLoadMore();
        });
      default:
        break;
    }
    return false;
  }

  void _maybeRequestLoadMore() {
    if (!_scrollController.hasClients) return;
    if (_scrollController.position.extentAfter >= txnLoadMoreEdge) return;
    final bloc = context.read<TransactionBloc>();
    final s = bloc.state;
    if (s is! TransactionsLoaded || !s.hasMore) return;
    bloc.add(const LoadMoreTransactionsRequested(
        pageSize: TransactionsPage.listPageSize));
  }

  TransactionState get _state => widget.state;

  List<Transaction> get _txns => _state is TransactionsLoaded
      ? (_state as TransactionsLoaded).transactions
      : (_state as TransactionsLoadingMore).transactions;

  TxnFilterState get _filter => _state is TransactionsLoaded
      ? (_state as TransactionsLoaded).filter
      : (_state as TransactionsLoadingMore).filter;

  String get _nextToken => _state is TransactionsLoaded
      ? (_state as TransactionsLoaded).nextPageToken
      : (_state as TransactionsLoadingMore).nextPageToken;

  bool get _hasMore => _nextToken.isNotEmpty;

  /// 当前筛选条件下的合计(F81 FR-8),与列表一起查回来。null = 这一次加载
  /// 没有带合计,四张卡显示 0.00。
  TxnTotals? get _totals => _state is TransactionsLoaded
      ? (_state as TransactionsLoaded).totals
      : (_state as TransactionsLoadingMore).totals;

  /// 当前筛选条件下的总笔数(F81 FR-7),不随滚动加载变。
  int get _totalCount => _state is TransactionsLoaded
      ? (_state as TransactionsLoaded).totalCount
      : (_state as TransactionsLoadingMore).totalCount;

  @override
  Widget build(BuildContext context) {
    // 账户选项从 AccountRepository 拉一次（FutureBuilder，避免把账户状态
    // 塞进 TransactionBloc）。失败时退回空选项。
    return FutureBuilder<List<Account>>(
      future: _loadAccounts(context),
      builder: (context, snapshot) {
        final accounts = snapshot.data ?? const <Account>[];

        // Task 4: mobile 分支判定 —— 与 accounts_page 同断点(Breakpoints mobileUpper=600)。
        final isMobile = Breakpoints.of(context) == Breakpoint.mobile;

        // #2-B 分组展开模型:月份组 → 日组 → 行,序保持输入序(默认日期倒序;
        // F81 FR-5:升序时最早的月份在最上面)。按金额排序时不分段(F81 FR-6)。
        final byDate = _filter.sortKey == TxnSortKey.date;
        final empty = _txns.isEmpty;
        final items = <_TxnListItem>[
          _TxnListItem.headerBlock(),
          if (empty)
            _TxnListItem.emptyHint()
          else ...[
            // 表头带仅 desktop/tablet(mobile 卡片堆叠无表格头)。
            if (!isMobile) _TxnListItem.tableHeader(),
            // 分组展开(F84):月份节头 → 日表头 → 行;不按日期排序时只有行。
            for (final e in expandTxnList(_txns, byDate: byDate))
              _TxnListItem.entry(e),
          ],
          if (!empty)
            _TxnListItem.listEnd(
              loadingMore: widget.loadingMore,
              hasMore: _hasMore,
              shownCount: _txns.length,
              totalCount: _totalCount,
            ),
        ];

        // 反馈⑥(桌面文本选择)+ 反馈1a 修复:选区 scope 在**页面体**(每页
        // 一个、随页生灭)。取舍:全局 scope(builder 层包整个 Router)在多
        // 滚动容器并存时拖选边沿更新被静默丢弃(Flutter #153004 家族,真机
        // 拖选全废);表头/顶栏等 chrome 不选,与标题栏同口径。TextField/
        // 表单自持选择系统不受影响。
        // 注意:不要上移到 shell/路由层 —— 路由 push 过场中注册会触发
        // SelectionContainer 排序对未布局盒的断言(router_test 回归)。
        // F82:页面级组件在 _TransactionsViewState.build 里包着整个页身(加载态、
        // 错误态也在选区里),选区、复制标记、全选、右键裁决、触摸工具条都在它
        // 里面(过渡门也在里面);这里只放下拉的刷新与列表。
        return RefreshIndicator(
          onRefresh: () async => context.read<TransactionBloc>().add(
              LoadTransactionsRequested(
                  filter: _filter,
                  pageSize: TransactionsPage.listPageSize)),
          // #2-B:单一虚拟化列表承载整页滚动 —— 头块/分组/行/页脚都是
          // 列表项,超长数据只构建视口内元素。F82:换成可建完的列表
          // (TrackedListView):行里各自的文字登记得到,全选期间把已加载
          // 的行全部建出来;平时与 ListView.builder 相同。
          // NotificationListener 承接滚动加载(见 _onScrollNotification);
          // AlwaysScrollable:空/短列表也可下拉刷新。
          child: NotificationListener<ScrollNotification>(
            onNotification: _onScrollNotification,
            child: TrackedListView.builder(
              controller: _scrollController,
              physics: const AlwaysScrollableScrollPhysics(),
              padding: isMobile
                  ? const EdgeInsets.fromLTRB(4, 4, 4, 96)
                  : const EdgeInsets.fromLTRB(
                      AppSpacing.lg, AppSpacing.lg, AppSpacing.lg, 96),
              itemCount: items.length,
              itemBuilder: (context, index) {
                final cell = _buildItem(
                  context,
                  items[index],
                  accounts: accounts,
                  isMobile: isMobile,
                );
                // 与旧版 Center+ConstrainedBox 同宽约束:桌面/平板内容列
                // ≤1120 居中;mobile 全宽。
                return Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                        maxWidth: isMobile ? double.infinity : 1120),
                    child: cell,
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }

  /// 单个列表项渲染(分组展开模型 → 具体 widget)。
  Widget _buildItem(
    BuildContext context,
    _TxnListItem item, {
    required List<Account> accounts,
    required bool isMobile,
  }) {
    switch (item) {
      case _TxnHeaderBlock():
        return _buildHeaderBlock(
          context,
          accounts: accounts,
          isMobile: isMobile,
        );
      case _TxnEmptyHint():
        return _EmptyState(
          rangeLabel: _filter.range.label(DateTime.now()),
          // 范围已经是全部时间时这枚钮点了也是空操作,不显示。
          onShowAll: _filter.range == TxnRange.allTime
              ? null
              : () => widget.onFilterChanged(
                  _filter.copyWith(range: TxnRange.allTime)),
        );
      case _TxnTableHeaderBandItem():
        return const TxnTableHeaderBand();
      case _TxnListEntryItem(:final entry):
        return TxnListEntryView(
          entry: entry,
          shape: isMobile ? TxnListShape.mobile : TxnListShape.desktop,
          totals: _totals,
          accountOf: (id) => txnAccountOf(accounts, id),
          accountNameOf: (id) => txnAccountNameOf(accounts, id),
          onOpenDetail: widget.onOpenDetail,
          onDeleted: widget.onRowDeleted,
        );
      case _TxnListEnd(
          :final loadingMore,
          :final hasMore,
          :final shownCount,
          :final totalCount,
        ):
        return TxnListFooter(
          loadingMore: loadingMore,
          hasMore: hasMore,
          shownCount: shownCount,
          totalCount: totalCount,
          surfaceBand: !isMobile,
        );
    }
  }

  /// 头块(列表首项):desktop/tablet = 页头 + SummaryCard + 类型段 + 筛选
  /// 条;mobile = appbar + MobileHeader + 类型段。与旧版 Column 头部逐位
  /// 同构,只是从外层 Column 挪进列表首项。
  Widget _buildHeaderBlock(
    BuildContext context, {
    required List<Account> accounts,
    required bool isMobile,
  }) {
    // F49 FR-3:账户/分类筛选下拉只列用户可见账户(isSystem 载体户退出
    // 选择器;分类选项由可见账户派生)。行渲染的 accountNameOf/accountOf
    // 名称解析仍走全量 accounts(载体上的卡贷交易要解析户名),故只滤
    // options 构造、不动 accounts 传递。
    final visibleAccounts = AccountVisibility.userVisible(accounts);
    final accountOptions = [
      for (final a in visibleAccounts) FilterOption(a.id, a.name),
    ];
    // 选中的账户不在选项里时补一项,免得下拉断言「当前值必须在选项里」:账户
    // 选项是异步取的,带着账户筛选挂载的那一帧还没有(F81 FR-14:从账户详情页
    // 进来);载体户不在可选范围里,也可能被入口选中。补的这项写账户名,账户
    // 列表还没回来时先写占位。
    final selectedAccount = _filter.accountId;
    if (selectedAccount != null &&
        !accountOptions.any((o) => o.value == selectedAccount)) {
      for (final a in accounts) {
        if (a.id == selectedAccount) {
          accountOptions.add(FilterOption(a.id, a.name));
        }
      }
      if (!accountOptions.any((o) => o.value == selectedAccount)) {
        accountOptions.add(FilterOption(selectedAccount, '…'));
      }
    }
    final categoryOptions = _categoryOptions(visibleAccounts);
    if (isMobile) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _MobileAppBar(
            onFilter: () => _showMobileFilterSheet(
              context,
              accountOptions: accountOptions,
              categoryOptions: categoryOptions,
            ),
          ),
          MobileHeader(
            filter: _filter,
            count: _totalCount,
            totals: _totals,
          ),
          const SizedBox(height: AppSpacing.md),
          TxnTypeSeg(
            type: _filter.type,
            onChanged: (tf) =>
                widget.onFilterChanged(_filter.copyWith(type: tf)),
          ),
          const SizedBox(height: AppSpacing.lg),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Header(
          // F81 FR-7:笔数是当前筛选条件下的总数(不只是已加载的那几页)。
          count: _totalCount,
          rangeLabel: _filter.range.label(DateTime.now()),
          onCreate: widget.onCreate,
          onExport: widget.onExport,
        ),
        const SizedBox(height: AppSpacing.md),
        SummaryCard(
          incomeCents: _totals?.incomeCents ?? 0,
          expenseCents: _totals?.expenseCents ?? 0,
          netCents: _totals?.netCents ?? 0,
          dailyAvgCents: _totals?.dailyAvgCents ?? 0,
          activeDays: _totals?.activeDays ?? 0,
        ),
        const SizedBox(height: AppSpacing.md),
        TxnTypeSeg(
          type: _filter.type,
          onChanged: (tf) => widget.onFilterChanged(_filter.copyWith(type: tf)),
        ),
        const SizedBox(height: AppSpacing.md),
        TxnFilterBar(
          state: _filter,
          onChanged: widget.onFilterChanged,
          accountOptions: accountOptions,
          categoryOptions: categoryOptions,
          // 重置的目标是本页的缺省:范围回到本月(F81 FR-11)。
          resetState: TxnFilterState.listPageDefault,
        ),
        const SizedBox(height: AppSpacing.lg),
      ],
    );
  }

  /// mobile 筛选 sheet 弹出(Task 2 MobileFilterSheet)。
  /// 由 _MobileAppBar 的筛选 btn 触发,应用筛选后回调 onFilterChanged 并关闭 sheet。
  void _showMobileFilterSheet(
    BuildContext context, {
    required List<FilterOption> accountOptions,
    required List<FilterOption> categoryOptions,
  }) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: context.yucai.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (_) => MobileFilterSheet(
        initial: _filter,
        accountOptions: accountOptions,
        categoryOptions: categoryOptions,
        resetState: TxnFilterState.listPageDefault,
        onApply: (next) {
          widget.onFilterChanged(next);
          Navigator.of(context).pop();
        },
      ),
    );
  }

  Future<List<Account>> _loadAccounts(BuildContext context) async {
    // 优先从树里读 RepositoryProvider<AccountRepository>（测试 harness 走这条）；
    // 路由层未 provide 时回退 getIt（生产路径）。与 detail 页同模式。
    AccountRepository? repo;
    try {
      repo = RepositoryProvider.of<AccountRepository>(context);
    } catch (_) {
      repo = null;
    }
    try {
      repo ??= GetIt.instance<AccountRepository>();
    } catch (_) {}
    if (repo == null) return const [];
    try {
      final result = await repo.list();
      final List<Account> accounts = result.fold((_) => const [], (list) => list);
      return accounts;
    } catch (_) {
      return const [];
    }
  }

  List<FilterOption> _categoryOptions(List<Account> accounts) {
    // 分类下拉复用账户 category（与 FilterBar 设计一致：account-as-category）。
    final seen = <String>{};
    final opts = <FilterOption>[];
    for (final a in accounts) {
      if (seen.add(a.category.label)) {
        opts.add(FilterOption(a.category.name, a.category.label));
      }
    }
    return opts;
  }

}

class _Header extends StatelessWidget {
  const _Header({
    required this.count,
    required this.rangeLabel,
    required this.onCreate,
    this.onExport, // F63 FR-7:可空 = 入口隐藏
  });
  final int count;

  /// 当前时间范围的标签(「本月」「2026 年 10 月」…),与范围钮的面、空状态
  /// 的标题同出一路(F81 FR-11)。
  final String rangeLabel;
  final VoidCallback onCreate;
  final VoidCallback? onExport; // F63 FR-7:可空

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              // F81 ADR-18:页面名统一成侧栏的叫法「交易记录」。
              const Text('交易记录',
                  style: TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.w600,
                      fontFamily: AppTypography.displayFamily,
                      fontFamilyFallback: AppTypography.displayFallback)),
              const SizedBox(height: 4),
              // OD sub：「2026年6月 · 共 47 笔交易 · 已对账 45 笔」。已对账笔数
              // 无数据源（backend 未返回 reconciled 计数）→ defer，仅展示范围+笔数。
              Text('$rangeLabel · 共 $count 笔',
                  style: TextStyle(
                      color: context.yucai.muted, fontSize: 12)),
            ],
          ),
        ),
        if (onExport != null) _ExportButton(onPressed: onExport!),
      ],
    );
  }
}

class _CreateButton extends StatelessWidget {
  const _CreateButton({required this.onPressed});
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onPressed,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
          decoration: BoxDecoration(
            color: context.yucai.accent,
            borderRadius: AppRadius.smBorder,
          ),
          // F27 FR-1①:新增交易为 accent 面主按钮 —— icon/文字全部 onAccent
          // (暗=金底深墨 #1A1408,亮=绿底白)。
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(LucideIcons.plus, size: 15, color: context.yucai.onAccent),
              const SizedBox(width: 6),
              Text('新增交易',
                  style: TextStyle(
                      color: context.yucai.onAccent,
                      fontSize: 13,
                      fontWeight: FontWeight.w500)),
            ],
          ),
        ),
      ),
    );
  }
}

class _ExportButton extends StatelessWidget {
  const _ExportButton({required this.onPressed});
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onPressed,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            color: context.yucai.surface,
            borderRadius: AppRadius.smBorder,
            border: Border.all(color: context.yucai.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(LucideIcons.download, size: 15, color: context.yucai.muted),
              SizedBox(width: 6),
              Text('导出',
                  style: TextStyle(
                      color: context.yucai.muted,
                      fontSize: 13,
                      fontWeight: FontWeight.w500)),
            ],
          ),
        ),
      ),
    );
  }
}

// ───────────────────────── 分组展开模型 + 列表项(#2-B) ─────────────────────────
//
// ListView.builder 的数据源:头块 → (desktop 表头带) → [月份节头 → 日表头
// → 行]* → 页脚(加载 spinner / 「已显示 N 笔 · 共 M 笔」)。sealed 小类
// 区分项类型,itemBuilder 按类型分发(虚拟化:只构建视口内项)。
// 旧「单张 tx-card 包裹 + 分页页脚」形态已随无限滚动改版退役(DataCard/
// PagerBar 组件本体保留,其它列表页仍在用)。

sealed class _TxnListItem {
  const _TxnListItem();

  /// 页头块(desktop 页头+汇总+筛选 / mobile appbar+MobileHeader+类型段)。
  factory _TxnListItem.headerBlock() = _TxnHeaderBlock;

  /// 空状态(保留 header,列表区提示)。
  factory _TxnListItem.emptyHint() = _TxnEmptyHint;

  /// desktop/tablet 表头带(日期/交易详情/分类/账户/金额)。
  factory _TxnListItem.tableHeader() = _TxnTableHeaderBandItem;

  /// 公共列表的一项:月份节头、日表头、行(F84,见 txn_list.dart)。
  const factory _TxnListItem.entry(TxnListEntry entry) = _TxnListEntryItem;

  /// 列表页脚:加载中 spinner;还有更多「已显示 N 笔 · 共 M 笔」,没有更多
  /// 「已全部加载 · 共 M 笔」。
  factory _TxnListItem.listEnd({
    required bool loadingMore,
    required bool hasMore,
    required int shownCount,
    required int totalCount,
  }) = _TxnListEnd;
}

class _TxnHeaderBlock extends _TxnListItem {
  const _TxnHeaderBlock();
}

class _TxnEmptyHint extends _TxnListItem {
  const _TxnEmptyHint();
}

class _TxnTableHeaderBandItem extends _TxnListItem {
  const _TxnTableHeaderBandItem();
}

class _TxnListEntryItem extends _TxnListItem {
  const _TxnListEntryItem(this.entry);
  final TxnListEntry entry;
}

class _TxnListEnd extends _TxnListItem {
  const _TxnListEnd({
    required this.loadingMore,
    required this.hasMore,
    required this.shownCount,
    required this.totalCount,
  });

  final bool loadingMore;
  final bool hasMore;

  /// 已显示的笔数(已加载各页之和)。
  final int shownCount;

  /// 当前筛选条件下的总笔数。
  final int totalCount;
}

// 旧「分页页脚」(_PagerFooter + F7 FR-4 页条装配)已随 #2-B 无限滚动改版
// 退役:分页条语义由滚动加载(距底自动追加)与列表页脚(TxnListFooter:
// spinner / 「已全部加载 · 共 N 笔」)接管。共享 PagerBar 组件保留在
// core/widgets,其它列表页(持仓)仍在用(F84 起账户详情页的近期交易不用它)。

// ───────────────────────── 移动端：卡片堆叠 ─────────────────────────
// (#2-B:旧 _MobileList Column 装配已并入分组展开模型的 itemBuilder ——
// mobile 与 desktop 同一 ListView,行项分发到公共的 TxnCardRow,
// 见 txn_list_rows.dart(F84)。)

/// 类型 segmented(全部/收入/支出/转账)——对齐 OD typeSeg,复用 TxnTypeFilter。
/// mobile + tablet/desktop 共用(mobile 在 sum-card 后;tablet/desktop 在 SummaryCard 后)。
class TxnTypeSeg extends StatelessWidget {
  const TxnTypeSeg({super.key, required this.type, required this.onChanged});
  final TxnTypeFilter type;
  final ValueChanged<TxnTypeFilter> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: context.yucai.surface,
        border: Border.all(color: context.yucai.border),
        borderRadius: BorderRadius.circular(11),
      ),
      child: Row(
        children: [
          for (final tf in TxnTypeFilter.values)
            Expanded(
              child: GestureDetector(
                onTap: () => onChanged(tf),
                behavior: HitTestBehavior.opaque,
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  decoration: BoxDecoration(
                    color: type == tf
                        ? context.yucai.accentSoft
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(tf.label,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          color:
                              type == tf ? context.yucai.accent : context.yucai.muted,
                          fontSize: 14,
                          fontWeight:
                              type == tf ? FontWeight.w600 : FontWeight.w400)),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// ───────────────────────── 空态 / 错误态 ─────────────────────────

/// 列表区的空状态(F81 FR-13,非全屏):当前范围与筛选下没有交易。图标、标题
/// 「范围标签还没有交易」、说明,以及一枚描边钮「查看全部时间」——点了把范围
/// 换成全部时间,其余筛选不变。范围已经是全部时间时不显示这枚钮(点了也是
/// 空操作)。记一笔的入口在顶栏,这里不再放。
class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.rangeLabel, this.onShowAll});

  /// 当前时间范围的标签(「本月」「2026 年 10 月」…),与页头副标题同出一路。
  final String rangeLabel;

  /// 点「查看全部时间」;null = 范围已是全部时间,不显示这枚钮。
  final VoidCallback? onShowAll;

  @override
  Widget build(BuildContext context) {
    final t = context.yucai;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 16),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(LucideIcons.receipt, size: 48, color: t.muted.withValues(alpha: 0.65)),
            const SizedBox(height: 12),
            Text('$rangeLabel还没有交易',
                style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: t.fg)),
            const SizedBox(height: 8),
            Text('可以换一个时间范围,或者直接看全部',
                style: TextStyle(fontSize: 12.5, color: t.muted)),
            if (onShowAll != null) ...[
              const SizedBox(height: 10),
              // 照原型的描边钮:默认前景色的文字、边框色的描边。应用主题
              // 没有配 OutlinedButton,缺省文字是主题主色,浅色下压在页面
              // 底色上只有 3.6 比 1(整功能评审 G2-St-2、G2-Sp-4)。
              OutlinedButton(
                onPressed: onShowAll,
                style: OutlinedButton.styleFrom(
                  foregroundColor: t.fg,
                  side: BorderSide(color: t.border),
                ),
                child: const Text('查看全部时间'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({
    required this.message,
    required this.onRetry,
    required this.onCreate,
  });
  final String message;
  final VoidCallback onRetry;
  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    return ListView(
      children: [
        const SizedBox(height: 120),
        Center(
          child: Column(
            children: [
              Icon(LucideIcons.alertCircle,
                  size: 40, color: context.yucai.negative),
              const SizedBox(height: AppSpacing.md),
              Text(message,
                  style: TextStyle(
                      color: context.yucai.negative, fontSize: 15)),
              const SizedBox(height: AppSpacing.lg),
              Wrap(
                spacing: AppSpacing.sm,
                children: [
                  OutlinedButton.icon(
                    onPressed: onRetry,
                    icon: const Icon(LucideIcons.refreshCw, size: 16),
                    label: const Text('重试'),
                  ),
                  _CreateButton(onPressed: onCreate),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ───────────────────────── 格式化辅助 ─────────────────────────

String _formatCents(int cents, {bool signed = false}) {
  final abs = cents.abs();
  final yuan = abs ~/ 100;
  final frac = (abs % 100).toString().padLeft(2, '0');
  final sign = signed && cents < 0 ? '-' : '';
  return '$sign¥$yuan.$frac';
}

// ───────────────────────── Task 2: mobile 筛选 sheet + appbar ─────────────────────────
//
// mobile 专属筛选 UI:filterBtn 触发底部 sheet(类型/账户/分类/月份 chip 单选 +
// 重置/应用)。_MobileAppBar 提供标题 + 搜索 btn + 筛选 btn。
// 组装进 _Content 是 Task 4;此处仅新增 widget 定义,不改 _Content。

/// mobile 筛选底部 sheet(filterBtn 触发)。
/// 内部持临时 filter state,应用时一次性回传 onApply。
///
/// 公开 + `@visibleForTesting`:Task 2 单元 test 直接 pump 本 widget
/// (不依赖 _Content 组装,组装在 Task 4)。生产路径由 _Content 内部构造。
@visibleForTesting
class MobileFilterSheet extends StatefulWidget {
  const MobileFilterSheet({
    super.key,
    required this.initial,
    required this.accountOptions,
    required this.categoryOptions,
    required this.onApply,
    this.resetState = const TxnFilterState(),
  });

  final TxnFilterState initial;
  final List<FilterOption> accountOptions;
  final List<FilterOption> categoryOptions;
  final ValueChanged<TxnFilterState> onApply;

  /// 「重置」的目标:范围回到它的范围,其余筛选清空(F81 FR-11;交易记录页
  /// 传 [TxnFilterState.listPageDefault])。
  final TxnFilterState resetState;

  @override
  State<MobileFilterSheet> createState() => _MobileFilterSheetState();
}

class _MobileFilterSheetState extends State<MobileFilterSheet> {
  late TxnFilterState _draft;

  @override
  void initState() {
    super.initState();
    _draft = widget.initial;
  }

  Widget _chipGroup({
    required String label,
    required List<FilterOption> options,
    required String? selectedId, // null = 全部
    required ValueChanged<String?> onSelect, // null = 选「全部」
    String allLabel = '全部',
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 9),
            child: Text(label,
                style: TextStyle(color: context.yucai.muted, fontSize: 12.5)),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _filterChip(allLabel, selectedId == null, () => onSelect(null)),
              for (final o in options)
                _filterChip(
                    o.label, selectedId == o.value, () => onSelect(o.value)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _filterChip(String text, bool on, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(9),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 9),
        decoration: BoxDecoration(
          color: on ? context.yucai.accentSoft : context.yucai.surfaceAlt,
          border:
              Border.all(color: on ? context.yucai.accentDeep : context.yucai.border),
          borderRadius: BorderRadius.circular(9),
        ),
        child: Text(text,
            style: TextStyle(
                color: on ? context.yucai.accentDeep : context.yucai.fg,
                fontSize: 13.5,
                fontWeight: on ? FontWeight.w500 : FontWeight.w400)),
      ),
    );
  }

  Widget _typeGroup() {
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.only(bottom: 9),
            child: Text('交易类型',
                style: TextStyle(color: context.yucai.muted, fontSize: 12.5)),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final tf in TxnTypeFilter.values)
                _filterChip(tf.label, _draft.type == tf,
                    () => setState(() => _draft = _draft.copyWith(type: tf))),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 8, 18, 20),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(
                    color: context.yucai.border,
                    borderRadius: BorderRadius.circular(2)),
              ),
              const Text('筛选交易',
                  style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                      fontFamily: 'Georgia')),
              _typeGroup(),
              // 搜索 + 排序(F7 FR-2/3):同样进草稿,「应用筛选」一次性回传。
              Padding(
                padding: const EdgeInsets.only(bottom: 18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(bottom: 9),
                      child: Text('搜索描述',
                          style: TextStyle(
                              color: context.yucai.muted, fontSize: 12.5)),
                    ),
                    TxnSearchField(
                      value: _draft.searchText ?? '',
                      onChanged: (v) => setState(() =>
                          _draft = _draft.copyWith(
                              searchText: v.isEmpty ? null : v)),
                    ),
                    const SizedBox(height: 12),
                    TxnSortControl(
                      sortKey: _draft.sortKey,
                      sortDir: _draft.sortDir,
                      onChanged: (k, d) => setState(() =>
                          _draft = _draft.copyWith(sortKey: k, sortDir: d)),
                    ),
                  ],
                ),
              ),
              _chipGroup(
                label: '账户',
                options: widget.accountOptions,
                selectedId: _draft.accountId,
                onSelect: (id) =>
                    setState(() => _draft = _draft.copyWith(accountId: id)),
                allLabel: '全部账户',
              ),
              _chipGroup(
                label: '分类',
                options: widget.categoryOptions,
                selectedId: _draft.category,
                onSelect: (id) =>
                    setState(() => _draft = _draft.copyWith(category: id)),
                allLabel: '全部分类',
              ),
              // 时间范围(F81 FR-11、FR-23):与桌面范围钮的面板是同一段内容
              // (快捷范围 / 选择月份 / 自定义起止),改的是抽屉里的草稿。
              Padding(
                padding: const EdgeInsets.only(bottom: 18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(bottom: 9),
                      child: Text('时间范围',
                          style: TextStyle(
                              color: context.yucai.muted, fontSize: 12.5)),
                    ),
                    TxnRangeSections(
                      value: _draft.range,
                      padding: EdgeInsets.zero,
                      // 手机上月份格照原型排成 4 列 × 3 行(桌面面板是 6 列 ×
                      // 2 行;F81 收尾裁定⑤)。
                      monthColumns: 4,
                      // 抽屉里不画「应用」钮(原型手机稿没有它):选好日期范围
                      // 直接进草稿,底部的「应用筛选」统一应用(F81 收尾裁定⑨)。
                      applyOnPick: true,
                      onChanged: (r) =>
                          setState(() => _draft = _draft.copyWith(range: r)),
                    ),
                    // 自定义起止是闭区间:两个日期框下面写明(design L10)。
                    Padding(
                      padding: const EdgeInsets.only(top: 5),
                      child: Text('两端都算在内',
                          style: TextStyle(
                              color: context.yucai.muted, fontSize: 11)),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => setState(
                          () => _draft = TxnFilterState(range: widget.resetState.range)),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: const RoundedRectangleBorder(
                            borderRadius: AppRadius.smBorder),
                      ),
                      child: const Text('重置'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: () => widget.onApply(_draft),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: context.yucai.accent,
                        // F27 FR-1①:accent 面主按钮前景 → onAccent(暗=金底深墨)。
                        foregroundColor: context.yucai.onAccent,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: const RoundedRectangleBorder(
                            borderRadius: AppRadius.smBorder),
                      ),
                      child: const Text('应用筛选'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// mobile appbar:标题 + 搜索 btn + 筛选 btn。
class _MobileAppBar extends StatelessWidget {
  const _MobileAppBar({required this.onFilter});
  final VoidCallback onFilter;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        children: [
          const Text('交易记录',
              style: TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.w600,
                  fontFamily: 'Georgia')),
          const Spacer(),
          IconButton(
            tooltip: '搜索',
            icon: const Icon(LucideIcons.search, size: 21),
            onPressed: () {}, // 搜索本期占位(P2 search)
          ),
          IconButton(
            tooltip: '筛选',
            icon: const Icon(LucideIcons.slidersHorizontal, size: 21),
            onPressed: onFilter,
          ),
        ],
      ),
    );
  }
}

// ───────────────────────── Task 3: mobile 范围行 + 可展开 sum-card ─────────────────────────
//
// mobile 顶部:范围标签与笔数(F81 ADR-17:翻月箭头去掉,换月份走筛选抽屉)+
// 可展开 sum-card(收入/支出/净额 三列 + 「查看月度明细」展开日均)。
// 组装进 _Content 是 Task 4;此处仅新增 widget 定义。

/// mobile 顶部:范围标签与笔数 + 可展开 sum-card。
///
/// 公开 + `@visibleForTesting`:Task 3 单元 test 直接 pump 本 widget
/// (不依赖 _Content 组装,组装在 Task 4)。生产路径由 _Content 内部构造。
@visibleForTesting
class MobileHeader extends StatefulWidget {
  const MobileHeader({
    super.key,
    required this.filter,
    required this.count,
    required this.totals,
  });

  final TxnFilterState filter;
  final int count;

  /// 当前筛选条件下的合计(F81 FR-8);null = 还没有合计,三格显示 0.00。
  final TxnTotals? totals;

  @override
  State<MobileHeader> createState() => _MobileHeaderState();
}

class _MobileHeaderState extends State<MobileHeader> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final totals = widget.totals;
    return Column(
      children: [
        // 范围标签 · 共 N 笔(与桌面页头的副标题同出一路)。
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(
            '${widget.filter.range.label(DateTime.now())} · 共 ${widget.count} 笔',
            style: TextStyle(color: context.yucai.muted, fontSize: 12),
          ),
        ),
        // sum-card
        Container(
          margin: const EdgeInsets.only(bottom: 14),
          decoration: BoxDecoration(
            color: context.yucai.surface,
            border: Border.all(color: context.yucai.border),
            borderRadius: AppRadius.lgBorder,
          ),
          child: Column(
            children: [
              Row(
                children: [
                  // 标题不带「本月」(F81 ADR-13):数字是当前范围和筛选的合计。
                  _sumCol('收入', totals?.incomeCents ?? 0, context.yucai.positive),
                  _vd(),
                  _sumCol('支出', totals?.expenseCents ?? 0, context.yucai.negative),
                  _vd(),
                  _sumCol('净额', totals?.netCents ?? 0, null),
                ],
              ),
              InkWell(
                onTap: () => setState(() => _expanded = !_expanded),
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  decoration: BoxDecoration(
                      border:
                          Border(top: BorderSide(color: context.yucai.border))),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                          _expanded ? '收起月度明细' : '查看月度明细',
                          style: TextStyle(
                              color: context.yucai.muted, fontSize: 12.5)),
                      Icon(
                        _expanded
                            ? LucideIcons.chevronUp
                            : LucideIcons.chevronDown,
                        size: 16,
                        color: context.yucai.muted,
                      ),
                    ],
                  ),
                ),
              ),
              if (_expanded)
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // 行名是「日均」:它算的一直是净额的日均,不是支出的。
                      _extraRow('日均', totals?.dailyAvgCents ?? 0),
                      // 算法小字(design L10):与桌面日均卡下面那行同一个写法。
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          dailyAvgNote(totals?.activeDays ?? 0),
                          style: TextStyle(
                            color: context.yucai.muted,
                            fontSize: 11,
                            fontFeatures: AppTypography.tabularFigures,
                          ),
                        ),
                      ),
                      // 储蓄率/已对账/较上月 无数据源,本期省略(spec §3.3)
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _sumCol(String label, int cents, Color? color) {
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Column(
          children: [
            Text(label,
                style: TextStyle(
                    color: context.yucai.muted, fontSize: 11.5)),
            const SizedBox(height: 6),
            Text(
              _formatCents(cents, signed: cents != 0),
              style: TextStyle(
                  color: color ?? context.yucai.fg,
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                  fontFeatures: AppTypography.tabularFigures),
            ),
          ],
        ),
      ),
    );
  }

  Widget _vd() => Container(
      width: 1,
      margin: const EdgeInsets.symmetric(vertical: 12),
      color: context.yucai.border);

  /// 展开区的一行(目前只有日均)。日均带负号:它算的是净额的日均,不是
  /// 支出的(F81 FR-10;整功能评审 G2-Sp-2)。
  Widget _extraRow(String label, int cents) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: TextStyle(color: context.yucai.muted, fontSize: 13)),
          Text(_formatCents(cents, signed: true),
              style: TextStyle(
                  color: context.yucai.fg,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  fontFeatures: AppTypography.tabularFigures)),
        ],
      ),
    );
  }
}
