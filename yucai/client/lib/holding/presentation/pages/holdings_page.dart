// 持仓列表页(holding 模块入口)。消费 Task 4 HoldingBloc。
//
// 对齐 A-od 设计源:
//  - holdings-mobile.html(主布局):顶栏 + StatCard 2×2 + 资产配置饼图 + chips
//    横滚 + 持仓明细卡片行(每行 sparkline + 盈亏色块)+ 多币种汇总 + FAB。
//  - styles.css:御财金 #b08d57 / 盈绿 #2d8a6e / 亏红 #c4544d / 米白底。
//
// 照搬御财 debt 列表页模板(debts_page.dart):BlocBuilder<HoldingBloc,HoldingState>
// + 空/Loading/Error(isPendingBackend → "⏳ 待后端")处理 + DataCard + CurrencyBloc
// 多币种换算。无 i18n(中文硬编码,御财惯例)。
//
// 路由:本页由路由层(Task 11)注入 BlocProvider<HoldingBloc>;此处
// context.watch<HoldingBloc>()。点击持仓行 → context.push('/holdings/${id}')
// (路由 Task 11 接,这里先写导航调用)。
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:yucai_client/app/route_observer.dart';
import 'package:yucai_client/core/selection/copy_markers.dart';
import 'package:yucai_client/core/selection/page_text_selection.dart';
import 'package:yucai_client/core/selection/selection_tracker_scope.dart';
import 'package:yucai_client/core/selection/tracked_list_view.dart';
import 'package:yucai_client/core/text/name_collation.dart';
import 'package:yucai_client/core/theme/app_design.dart';
import 'package:yucai_client/core/widgets/data_card.dart';
import 'package:yucai_client/core/widgets/page_cursor_stack.dart';
import 'package:yucai_client/core/widgets/pager_bar.dart';
import 'package:yucai_client/core/widgets/search_field.dart';
import 'package:yucai_client/core/widgets/sort_control.dart';
import 'package:yucai_client/currency/domain/currency_convert.dart';
import 'package:yucai_client/currency/presentation/bloc/currency_bloc.dart';
import 'package:yucai_client/holding/domain/entities/holding_entity.dart';
import 'package:yucai_client/holding/domain/value_objects.dart';
import 'package:yucai_client/holding/presentation/bloc/holding_event.dart';
import 'package:yucai_client/holding/presentation/bloc/holding_state.dart';
import 'package:yucai_client/holding/presentation/bloc/holding_bloc.dart';
import 'package:yucai_client/holding/presentation/widgets/holding_module_tabs.dart';
import 'package:yucai_client/holding/presentation/widgets/holding_pie_chart.dart';
import 'package:yucai_client/holding/presentation/widgets/holding_sparkline.dart';
import 'package:yucai_client/core/widgets/error_retry_view.dart';

/// 持仓列表页。对齐 A-od holdings-mobile.html。
///
/// 数据流:HoldingBloc.state(HoldingLoaded.summary + holdings) → StatCard / 饼图 /
/// 列表;CurrencyBloc.preferred + rates → 多币种换算(对齐 debt 页 toPreferredCents)。
class HoldingsPage extends StatefulWidget {
  const HoldingsPage({super.key});

  @override
  State<HoldingsPage> createState() => _HoldingsPageState();
}

/// F83:持仓页的排序项,声明顺序就是菜单顺序(design ADR-3)。
enum _HoldingSort {
  mvDesc('市值降序'),
  mvAsc('市值升序'),
  pnlDesc('盈亏降序'),
  pnlAsc('盈亏升序'),
  codeAsc('代码升序'),
  codeDesc('代码降序');
  const _HoldingSort(this.label);
  final String label;
}

class _HoldingsPageState extends State<HoldingsPage> with RouteAware {
  // ───── F9 FR-3 查询/分页态(页面 Stateful 管理,不必 bloc 化)─────
  // 理由:页面现有结构 = bloc 一次全量 LoadHoldings(bloc/repo 契约不动,
  // NFR-1 零回归),chips 筛选本就是前端二次过滤 —— 搜索与分页照同一管道
  // 落在页面态即可(与 DS listPaged 参数同口径,in-memory 切片,NFR-3);
  // 待规模需要真分页查询时再把状态下沉 bloc(接 DS listPaged)。

  /// 提交制搜索词('' = 无;匹配 symbol/name contains 忽略大小写)。
  String _search = '';

  /// F83:选中的排序,null = 默认顺序(市值降序,走原来的比较器)。页面自己的
  /// 状态,和搜索、筛选一起留着(FR-6);页面重新建立时回到默认。
  _HoldingSort? _sort;

  /// 当前页码(0 起)。
  int _pageIndex = 0;

  /// 每页条数(持仓卡信息密度高,20/页;与 F7 交易 100/页 不同属正常 ——
  /// 矩阵只要求「分页」能力,大小由实体形态定)。
  static const _pageSize = 20;

  /// 分页游标栈(F9 共享 PageCursorStack):第 i 页起始 offset token,第 0 页
  /// 恒空串;仅搜索/typeFilter 变化、F83 换排序时 clear 重置(换了查询或
  /// 全序就作废历史页 token;与 PageCursorStack 头注释「Load 事件清栈」表述的
  /// 偏离是有意的 —— 本页 token 是 offset 串,对同一查询、同一全序天然有效,
  /// 价格刷新等重载不清栈)。
  final PageCursorStack _cursors = PageCursorStack();

  /// 重置分页(搜索提交 / typeFilter 切换 / F83 换排序时)。
  void _resetPaging() {
    _cursors.clear();
    _pageIndex = 0;
  }

  @override
  void initState() {
    super.initState();
    // 拉取全部持仓(typeFilter=null)。chips 筛选为前端二次过滤(对齐 brief:
    // proto ListHoldings 无 type 参数,bloc 前端过滤)。
    context.read<HoldingBloc>().add(const LoadHoldingsRequested());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 订阅 holdings branch 专用 RouteObserver(F14 疑点 #4,照 accounts_page
    // 先例):TradeSheet(/holdings/trade、/holdings/new)用路由层独立
    // HoldingBloc,提交成功 pop 回来时本页(IndexedStack 分支常驻,另一个
    // bloc 实例)不会自动更新 —— didPopNext 统一重拉。
    holdingsRouteObserver.subscribe(
        this, ModalRoute.of(context)! as PageRoute);
  }

  @override
  void dispose() {
    holdingsRouteObserver.unsubscribe(this);
    super.dispose();
  }

  @override
  void didPopNext() {
    // F14 疑点 #4:pop 回列表 → 重拉(保留当前 typeFilter,照 F9 查询口径;
    // 无背景(首次加载失败后)时退全量)。
    if (!mounted) return;
    final loaded = _loadedOf(context.read<HoldingBloc>().state);
    context
        .read<HoldingBloc>()
        .add(LoadHoldingsRequested(typeFilter: loaded?.typeFilter));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.yucai.bg,
      // 创建入口移至全局 _TopBar(app_shell 路由感知创建按钮 /holdings/new)。
      // F82:全页面文字选中与复制(design L10):页身接在页面级组件上。
      body: PageTextSelection(
        child: Column(
          children: [
            // 模块内 tab(Task 2 HoldingModuleTabs,持仓列表 active 金下划线)。
            // 固定于内容区顶部,不随滚动消失(OD .tabs 位于 page-head 下,这里置
            // 顶以保留模块导航常驻;page-head(_TopBar)随内容滚动)。
            const HoldingModuleTabs(),
            Expanded(
              child: BlocBuilder<HoldingBloc, HoldingState>(
                builder: (context, state) {
                  // 优先从 last 恢复背景(Error/Submitting 携带上次成功)。
                  final loaded = _loadedOf(state);
            if (state is HoldingLoading && loaded == null) {
              return const Center(child: CircularProgressIndicator());
            }
            if (state is HoldingError) {
              // isPendingBackend(⏳ 端点 fail)→ 空态 + 待后端提示,非真错误。
              if (state.isPendingBackend) {
                return _emptyState(pending: true);
              }
              // 真业务错误:有背景就降级渲染背景列表 + 顶部错误条;否则错误空态。
              if (loaded == null) return _errorState(state.message);
            }
            if (loaded == null || loaded.holdings.isEmpty) {
              return _emptyState();
            }
            return _content(loaded, state);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 从任意 state 取出 HoldingLoaded(从 HoldingError.last / HoldingSubmitting.last
  /// 恢复背景,对齐 debt 页 _debtsOf 模式)。
  HoldingLoaded? _loadedOf(HoldingState state) {
    if (state is HoldingLoaded) return state;
    HoldingState? probe = state;
    while (true) {
      if (probe is HoldingLoaded) return probe;
      if (probe is HoldingError) {
        probe = probe.last;
      } else if (probe is HoldingSubmitting) {
        probe = probe.last;
      } else {
        return null;
      }
      if (probe == null) return null;
    }
  }

  // ───────────────────────── 空态 / 错误态 ─────────────────────────

  Widget _emptyState({bool pending = false}) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: context.yucai.accentSoft,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Icon(LucideIcons.pieChart,
                size: 30, color: context.yucai.accent),
          ),
          const SizedBox(height: AppSpacing.md),
          Text(pending ? '⏳ 待后端' : '还没有持仓',
              style:
                  const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Text(
            pending
                ? '持仓接口尚未接入,稍后再试'
                : '点击顶栏「买入持仓」添加第一笔',
            style: TextStyle(color: context.yucai.muted, fontSize: 14),
          ),
        ],
      ),
    );
  }

  Widget _errorState(String message) {
    // F63 FR-1:错误态可重试(原纯文案无恢复路径)。
    return ErrorRetryView(
      message: '加载失败 · $message',
      onRetry: () =>
          context.read<HoldingBloc>().add(const LoadHoldingsRequested()),
    );
  }

  // ───────────────────────── 主内容 ─────────────────────────

  Widget _content(HoldingLoaded loaded, HoldingState state) {
    final cstate = context.watch<CurrencyBloc>().state;
    final preferred = cstate.preferred;
    final rates = cstate.rates;

    // 持仓原币 → preferred 换算(对齐 debt 页 toPreferredCents 模式)。
    int toPreferred(int cents, String fromCode) =>
        toPreferredCents(cents, fromCode, rates, preferred);

    // 多币种:按原 currency 分桶换算前市值,供多币种汇总 + summary。
    // summary 来自 bloc 聚合(原币求和),这里按 preferred 重算汇总(多币种一致)。
    int sumMvPreferred = 0;
    int sumCostPreferred = 0;
    int sumPnlPreferred = 0;
    final byCurrency = <String, int>{}; // currency → preferred 合计市值
    for (final h in loaded.holdings) {
      final code = h.currency ?? 'CNY';
      final costCents = (h.quantity * h.avgCostCents).round();
      final mvP = toPreferred(h.marketValueCents, code);
      final costP = toPreferred(costCents, code);
      final pnlP = toPreferred(h.unrealizedPnlCents, code);
      sumMvPreferred += mvP;
      sumCostPreferred += costP;
      sumPnlPreferred += pnlP;
      byCurrency[code] = (byCurrency[code] ?? 0) + mvP;
    }
    final pnlRatio = sumCostPreferred > 0
        ? sumPnlPreferred / sumCostPreferred
        : 0.0;
    final upTotal = sumPnlPreferred >= 0;

    // F9 FR-3 搜索 + 分页管道(与 DS listPaged 同口径,页面 in-memory 应用,
    // NFR-3):搜索(symbol/name contains 忽略大小写)→ 市值降序(preferred,
    // 口径照旧,从 _HoldingList 提升到此处 —— 分页切片必须作用于已排序全序;
    // F83 起选了排序就按所选的排,见 _sortedOf)
    // → offset 切片(token 来自共享 PageCursorStack)。
    // 饼图/StatCard/多币种汇总仍按全量 holdings 计算,搜索只作用于持仓明细。
    final searched = _searchedOf(_filtered(loaded));
    final sorted = _sortedOf(searched, toPreferred);
    final offset = int.tryParse(_cursors.tokenFor(_pageIndex) ?? '') ?? 0;
    final end = (offset + _pageSize).clamp(0, sorted.length);
    final page = offset >= sorted.length
        ? const <Holding>[]
        : sorted.sublist(offset, end);
    final hasMore = end < sorted.length;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg, AppSpacing.lg, AppSpacing.lg, AppSpacing.xl),
      // F82:滚动区里面的文字要套一层登记处,页面级组件才记得到各段。
      child: SelectionTrackerScope(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1200),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _TopBar(
                  count: loaded.holdings.length,
                  accountCount:
                      loaded.holdings.map((h) => h.accountId).toSet().length,
                  preferred: preferred,
                ),
                const SizedBox(height: AppSpacing.lg),
                // StatCard 2×2(对齐 .m-stats)。
                _StatGrid(
                  totalMv: sumMvPreferred,
                  totalCost: sumCostPreferred,
                  totalPnl: sumPnlPreferred,
                  pnlRatio: pnlRatio,
                  up: upTotal,
                  preferred: preferred,
                ),
                const SizedBox(height: AppSpacing.lg),
                // desk-grid:desktop(≥1024)饼图‖持仓表 并排;窄屏堆叠(对齐 OD
                // .desk-grid 320px 1fr)。_StatGrid(4 横排 desktop)维持不动。
                LayoutBuilder(builder: (ctx, c) {
                  final isDesktop = c.maxWidth >= 1024;
                  final pie = _AllocCard(
                    key: const ValueKey('allocCard'),
                    slices: _slicesByType(loaded.holdings, toPreferred),
                  );
                  final tableGroup = Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // F9 FR-3 列表头部搜索框(提交制,core 通用 SearchField)。
                      // F83 FR-1:搜索框改成搜索行 —— 搜索框占满,右端是排序控件
                      // (裁定⑨、design ADR-2)。换排序 = 换一种全序:游标栈里的
                      // 页起点作废,回第 1 页。
                      Row(
                        children: [
                          Expanded(
                            child: SearchField(
                              value: _search,
                              onCommit: (v) => setState(() {
                                _search = v;
                                _resetPaging();
                              }),
                              hintText: '搜索 symbol / 名称…',
                            ),
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          SortControl<_HoldingSort>(
                            options: [
                              for (final s in _HoldingSort.values)
                                SortOption(value: s, label: s.label),
                            ],
                            value: _sort,
                            onChanged: (v) => setState(() {
                              _sort = v;
                              _resetPaging();
                            }),
                          ),
                        ],
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      _ChipsRow(
                        holdings: loaded.holdings,
                        active: loaded.typeFilter,
                        onSelect: (t) {
                          // typeFilter 变化 = 新查询:清游标栈回第 1 页(照 F7
                          // 「筛选变化清栈重置」不变式)再重拉。
                          setState(_resetPaging);
                          context
                              .read<HoldingBloc>()
                              .add(LoadHoldingsRequested(typeFilter: t));
                        },
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      _SectionHead(count: searched.length, sortLabel: _sort?.label),
                      const SizedBox(height: AppSpacing.sm),
                      if (searched.isEmpty)
                        // 搜索/筛选后空结果 → 友好空提示(对齐 security_page 口径;
                        // 全量空态由 build 上游 _emptyState 承担)。
                        Padding(
                          padding: const EdgeInsets.all(24),
                          child: Center(
                            child: Text('未找到匹配的持仓',
                                style: TextStyle(
                                    color: context.yucai.muted, fontSize: 12)),
                          ),
                        )
                      else ...[
                        _HoldingList(
                          key: const ValueKey('holdingList'),
                          holdings: page,
                          preferred: preferred,
                          toPreferred: toPreferred,
                        ),
                        // F9 FR-3 底部分页条(单页整条隐藏;共享 PagerBar,
                        // loading=false —— in-memory 切片无异步翻页请求)。
                        if (hasMore || _pageIndex > 0) ...[
                          const SizedBox(height: AppSpacing.sm),
                          Center(
                            child: PagerBar(
                              pageIndex: _pageIndex,
                              hasMore: hasMore,
                              onPrev: _prevPage,
                              onNext: () => _nextPage(end),
                            ),
                          ),
                        ],
                      ],
                    ],
                  );
                  if (!isDesktop) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        pie,
                        const SizedBox(height: AppSpacing.lg),
                        tableGroup,
                      ],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(width: 320, child: pie),
                      const SizedBox(width: AppSpacing.lg),
                      Expanded(child: tableGroup),
                    ],
                  );
                }),
                const SizedBox(height: AppSpacing.lg),
                // 多币种汇总(对齐 .m-currency)。
                _CurrencyBar(
                  totalCents: sumMvPreferred,
                  byCurrency: byCurrency,
                  preferred: preferred,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 当前 typeFilter 下的列表(bloc 已做前端过滤;这里按 HoldingLoaded.typeFilter
  /// 再过滤一次,防御 double-source 不一致)。
  List<Holding> _filtered(HoldingLoaded loaded) {
    final f = loaded.typeFilter;
    if (f == null) return loaded.holdings;
    return loaded.holdings
        .where((h) => h.securityType == f)
        .toList();
  }

  /// F9 FR-3 搜索过滤:symbol/name contains 忽略大小写(空白 = 全部;与 DS
  /// listPaged searchText 同口径)。
  List<Holding> _searchedOf(List<Holding> source) {
    final q = _search.trim().toLowerCase();
    if (q.isEmpty) return source;
    return source
        .where((h) =>
            h.securitySymbol.toLowerCase().contains(q) ||
            h.securityName.toLowerCase().contains(q))
        .toList();
  }

  /// F83 FR-2:排的是筛选、搜索之后的 [source]。没选排序时照旧按市值(preferred
  /// 口径)降序 —— 比较器是从 _content 原样挪过来的,一个字不改;选了排序才按
  /// 选的那一项比,值相同的按名称升序,名称也相同按 id(FR-3)。
  List<Holding> _sortedOf(
    List<Holding> source,
    int Function(int, String) toPreferred,
  ) {
    final sorted = [...source];
    final s = _sort;
    if (s == null) {
      sorted.sort((a, b) {
        final av = toPreferred(a.marketValueCents, a.currency ?? 'CNY');
        final bv = toPreferred(b.marketValueCents, b.currency ?? 'CNY');
        return bv - av;
      });
    } else {
      sorted.sort(
        (a, b) => thenByName(
          _primaryOf(a, b, s, toPreferred),
          a.securityName,
          a.id,
          b.securityName,
          b.id,
        ),
      );
    }
    return sorted;
  }

  /// F83 FR-2、FR-3:主比较键。市值、盈亏先换算到首选货币再比(和默认顺序同
  /// 口径,币种缺省 CNY);代码不分大小写([compareByCode]);降序 = 升序的结果
  /// 取负。值相同的收尾(名称升序,再按 id)由 [thenByName] 做。
  int _primaryOf(
    Holding a,
    Holding b,
    _HoldingSort s,
    int Function(int, String) toPreferred,
  ) {
    final asc = switch (s) {
      _HoldingSort.mvDesc || _HoldingSort.mvAsc => toPreferred(
        a.marketValueCents,
        a.currency ?? 'CNY',
      ).compareTo(toPreferred(b.marketValueCents, b.currency ?? 'CNY')),
      _HoldingSort.pnlDesc || _HoldingSort.pnlAsc => toPreferred(
        a.unrealizedPnlCents,
        a.currency ?? 'CNY',
      ).compareTo(toPreferred(b.unrealizedPnlCents, b.currency ?? 'CNY')),
      _HoldingSort.codeAsc || _HoldingSort.codeDesc => compareByCode(
        a.securitySymbol,
        b.securitySymbol,
      ),
    };
    final desc = switch (s) {
      _HoldingSort.mvDesc ||
      _HoldingSort.pnlDesc ||
      _HoldingSort.codeDesc => true,
      _HoldingSort.mvAsc ||
      _HoldingSort.pnlAsc ||
      _HoldingSort.codeAsc => false,
    };
    return desc ? -asc : asc;
  }

  /// F9 FR-3 翻页(下一页):压入下一页起始 offset token(覆写同值幂等,
  /// 栈语义照 F7 不变式)。
  void _nextPage(int end) {
    setState(() {
      _cursors.push(_pageIndex + 1, '$end');
      _pageIndex += 1;
    });
  }

  /// F9 FR-3 翻页(上一页):复用栈内既有 token;栈深不足兜底整体回第 1 页
  /// (照 F7 prev 路径)。
  void _prevPage() {
    setState(() {
      if (_cursors.tokenFor(_pageIndex - 1) == null) {
        _resetPaging();
      } else {
        _pageIndex -= 1;
      }
    });
  }

  /// 按 SecurityType 聚合市值切片(饼图用),市值按 preferred 换算。
  List<HoldingSlice> _slicesByType(
      List<Holding> holdings, int Function(int, String) toPreferred) {
    final byType = <SecurityType, int>{};
    for (final h in holdings) {
      final t = h.securityType ?? SecurityType.other;
      final code = h.currency ?? 'CNY';
      byType[t] = (byType[t] ?? 0) + toPreferred(h.marketValueCents, code);
    }
    return [
      for (final t in byType.keys)
        HoldingSlice(type: t, valueCents: byType[t]!),
    ];
  }
}

// ───────────────────────── 顶栏 ─────────────────────────

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.count,
    required this.accountCount,
    required this.preferred,
  });
  final int count;
  final int accountCount;
  final String preferred;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              // h1 衬线「持仓列表」(对齐 OD .page-title h1 font-display serif)。
              Text(
                '持仓列表',
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w700,
                  fontFamily: AppTypography.displayFamily,
                  fontFamilyFallback: AppTypography.displayFallback,
                  color: context.yucai.fg,
                  height: 1.15,
                  letterSpacing: 0.2,
                ),
              ),
              const SizedBox(height: 5),
              // sub:共 N 只 · 跨 M 个账户 · CURRENCY 视图(对齐 OD .page-title
              // .sub;总额交由 StatCard / CurrencyBar 展示,这里不重复)。
              Text(
                '共 $count 只 · 跨 $accountCount 个账户 · $preferred 视图',
                style: TextStyle(
                  color: context.yucai.muted,
                  fontSize: 13,
                  fontFeatures: AppTypography.tabularFigures,
                ),
              ),
            ],
          ),
        ),
        // 刷新价格按钮 + last-updated(对齐 OD 原型 topbar-actions 的 icon-btn
        // 刷新,lucide refresh-cw 线性库)。submitting 时禁用 + loading spinner。
        const _RefreshAction(),
      ],
    );
  }
}

/// 顶栏刷新价格动作:触发 RefreshPricesRequested(Task 10 bloc 手动刷新),
/// syncing 时显示 loading + 禁用;last-updated 显示 lastPriceSyncedAt(HH:mm,
/// client 本地时间戳,无 intl 依赖故手格式化)。
class _RefreshAction extends StatelessWidget {
  const _RefreshAction();

  String _fmtHm(DateTime t) {
    final hh = t.hour.toString().padLeft(2, '0');
    final mm = t.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<HoldingBloc, HoldingState>(
      builder: (context, state) {
        final syncing = state is HoldingSubmitting;
        final last = state is HoldingLoaded ? state.lastPriceSyncedAt : null;
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (last != null)
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Text(
                  '上次更新 ${_fmtHm(last)}',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: context.yucai.muted,
                    fontFeatures: AppTypography.tabularFigures,
                  ),
                ),
              ),
            IconButton(
              tooltip: '刷新价格',
              icon: syncing
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(LucideIcons.refreshCw, size: 18),
              onPressed: syncing
                  ? null
                  : () => context
                      .read<HoldingBloc>()
                      .add(const RefreshPricesRequested()),
            ),
          ],
        );
      },
    );
  }
}

// ───────────────────────── StatCard 2×2 ─────────────────────────

class _StatGrid extends StatelessWidget {
  const _StatGrid({
    required this.totalMv,
    required this.totalCost,
    required this.totalPnl,
    required this.pnlRatio,
    required this.up,
    required this.preferred,
  });
  final int totalMv;
  final int totalCost;
  final int totalPnl;
  final double pnlRatio;
  final bool up;
  final String preferred;

  @override
  Widget build(BuildContext context) {
    final pnlColor = up ? context.yucai.positive : context.yucai.negative;
    final pnlSign = up ? '+' : '-';
    final pnlText = '$pnlSign${_fmtSymbol(totalPnl.abs(), preferred)}';
    final pctText = '${pnlRatio >= 0 ? '+' : ''}${(pnlRatio * 100).toStringAsFixed(2)}%';
    return LayoutBuilder(
      builder: (ctx, c) {
        final isMobile = c.maxWidth < 600;
        final cards = <Widget>[
          _StatCard(
            label: '总市值',
            icon: LucideIcons.wallet,
            value: _fmtSymbol(totalMv, preferred),
          ),
          _StatCard(
            label: '总成本',
            icon: LucideIcons.banknote,
            value: _fmtSymbol(totalCost, preferred),
          ),
          _StatCard(
            label: '总盈亏',
            icon: up ? LucideIcons.trendingUp : LucideIcons.trendingDown,
            value: pnlText,
            valueColor: pnlColor,
          ),
          _StatCard(
            label: '收益率',
            icon: LucideIcons.percent,
            value: pctText,
            valueColor: pnlColor,
          ),
        ];
        if (isMobile) {
          // 2×2 网格(对齐 .m-stats 移动端)。childAspectRatio 2.2 容纳 gold-soft
          // icon container(30px,对齐 OD .stat-icon);卡内 FittedBox 保证窄屏不溢出。
          return GridView.count(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisCount: 2,
            mainAxisSpacing: AppSpacing.sm,
            crossAxisSpacing: AppSpacing.sm,
            childAspectRatio: 2.2,
            // F82:网格是滚动区,每一格套一层登记处。
            children: [
              for (final Widget card in cards) SelectionTrackerScope(child: card),
            ],
          );
        }
        // desktop/tablet:四卡横排。
        return Row(
          children: [
            for (var i = 0; i < cards.length; i++) ...[
              Expanded(child: cards[i]),
              if (i < cards.length - 1) const SizedBox(width: AppSpacing.sm),
            ],
          ],
        );
      },
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({
    required this.label,
    required this.icon,
    required this.value,
    this.valueColor,
  });
  final String label;
  final IconData icon;
  final String value;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    return DataCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              // gold-soft icon bg(对齐 OD .stat-icon:30×30 圆角 8 金浅底 +
              // gold-deep 图标色)。御财金点缀,非盈亏色。
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: context.yucai.accentSoft,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(icon, size: 16, color: context.yucai.accentDeep),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(label,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 12.5, color: context.yucai.muted)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          // FittedBox + 紧凑 padding:窄屏(2 列 mobile,卡高 ~37px)下数值
          // 按 scaleDown 缩放,避免 Column 垂直溢出。
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.2,
                color: valueColor ?? context.yucai.fg,
                fontFeatures: AppTypography.tabularFigures,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ───────────────────────── 资产配置 ─────────────────────────

class _AllocCard extends StatelessWidget {
  const _AllocCard({super.key, required this.slices});
  final List<HoldingSlice> slices;

  @override
  Widget build(BuildContext context) {
    return DataCard(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Text('资产配置',
                  style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      fontFamily: AppTypography.displayFamily,
                      fontFamilyFallback: AppTypography.displayFallback)),
            ],
          ),
          const SizedBox(height: 14),
          HoldingPieChart(slices: slices),
        ],
      ),
    );
  }
}

// ───────────────────────── chips 筛选 ─────────────────────────

class _ChipsRow extends StatelessWidget {
  const _ChipsRow({
    required this.holdings,
    required this.active,
    required this.onSelect,
  });
  final List<Holding> holdings;
  final SecurityType? active;
  final ValueChanged<SecurityType?> onSelect;

  @override
  Widget build(BuildContext context) {
    // 全部 + 出现过的 type(对齐 A-od chips 横滚 + count)。
    final present = <SecurityType>{};
    for (final h in holdings) {
      final t = h.securityType;
      if (t != null) present.add(t);
    }
    final entries = <(SecurityType?, String, int)>[
      (null, '全部', holdings.length),
      for (final t in SecurityType.values)
        if (present.contains(t))
          (t, kHoldingTypeLabels[t] ?? t.name,
              holdings.where((h) => h.securityType == t).length),
    ];

    return SizedBox(
      height: 36,
      // 横向的按需构建列表:换成 TrackedListView,全选期间把滚出屏幕的片也建出来
      // (FR-10;用户 2026-12-16 裁定)。
      child: TrackedListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: entries.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (_, i) {
          final (type, label, count) = entries[i];
          final isActive = type == active;
          // F82:横向滚动条是滚动区,里面套一层登记处。
          return SelectionTrackerScope(
            child: _Chip(
              label: '$label $count',
              active: isActive,
              onTap: () => onSelect(type),
            ),
          );
        },
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.active, required this.onTap});
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active ? context.yucai.accent : context.yucai.surface,
      borderRadius: BorderRadius.circular(9999),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(9999),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(9999),
            border: Border.all(
                color: active ? context.yucai.accent : context.yucai.border),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: active ? FontWeight.w600 : FontWeight.w400,
              // F27 FR-1①:激活 pill 为 accent 面 → onAccent(暗=金底深墨)。
              color: active ? context.yucai.onAccent : context.yucai.fg,
              fontFeatures: AppTypography.tabularFigures,
            ),
          ),
        ),
      ),
    );
  }
}

// ───────────────────────── 区头 ─────────────────────────

class _SectionHead extends StatelessWidget {
  const _SectionHead({required this.count, this.sortLabel});
  final int count;

  /// F83:说明行里的排序名;null = 默认顺序,写「按市值」。
  final String? sortLabel;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const Text('持仓明细',
            style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                fontFamily: AppTypography.displayFamily,
                fontFamilyFallback: AppTypography.displayFallback)),
        const SizedBox(width: 6),
        Expanded(
          child: Divider(height: 1, color: context.yucai.border),
        ),
        const SizedBox(width: 8),
        Text('$count 笔 · ${sortLabel ?? '按市值'}',
            style: TextStyle(
                fontSize: 12, color: context.yucai.muted)),
      ],
    );
  }
}

// ───────────────────────── 持仓列表(每行 + sparkline) ─────────────────────────

class _HoldingList extends StatelessWidget {
  const _HoldingList({
    super.key,
    required this.holdings,
    required this.preferred,
    required this.toPreferred,
  });
  final List<Holding> holdings;
  final String preferred;
  final int Function(int cents, String fromCode) toPreferred;

  @override
  Widget build(BuildContext context) {
    // F9 FR-3:市值(preferred 口径)降序排序已提升至页面管道(_content 内,
    // 分页切片必须作用于已排序全序),本组件按传入顺序渲染(口径不变)。
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < holdings.length; i++) ...[
          _HoldingCard(
            holding: holdings[i],
            preferred: preferred,
            toPreferred: toPreferred,
          ),
          if (i < holdings.length - 1) const SizedBox(height: AppSpacing.sm),
        ],
      ],
    );
  }
}

/// 单持仓卡(对齐 A-od .acc):顶部 symbol + 名称 + 市值/现价;中部 sparkline +
/// 盈亏 pill;底部持有量/成本价/盈亏 meta。点击 → 详情页(路由 Task 11)。
class _HoldingCard extends StatelessWidget {
  const _HoldingCard({
    required this.holding,
    required this.preferred,
    required this.toPreferred,
  });
  final Holding holding;
  final String preferred;
  final int Function(int cents, String fromCode) toPreferred;

  @override
  Widget build(BuildContext context) {
    final code = holding.currency ?? 'CNY';
    final costCents = (holding.quantity * holding.avgCostCents).round();
    final mvP = toPreferred(holding.marketValueCents, code);
    final costP = toPreferred(costCents, code);
    final pnlP = toPreferred(holding.unrealizedPnlCents, code);
    final up = holding.unrealizedPnlCents >= 0;
    final pnlColor = up ? context.yucai.positive : context.yucai.negative;
    final pnlPct = costP != 0 ? (pnlP / costP) * 100 : (holding.pnlPct ?? 0.0);
    final typeLabel = holding.securityType != null
        ? (kHoldingTypeLabels[holding.securityType!] ?? '')
        : '';

    // F82:一张卡(一行)是列表里的一项:复制出来占一行。
    return CopyRow(
      child: DataCard(
        onTap: () => context.push('/holdings/${holding.id}'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 顶部:symbol + 名称 + 市值/现价。
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // F82:上下叠着几行字的一个格(design L10 第 3 件事):复制出来这几行之间是空格。
                CopyCell(
                  child: Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            Text(holding.securitySymbol,
                                style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    fontFamily: AppTypography.displayFamily,
                                    fontFamilyFallback:
                                        AppTypography.displayFallback)),
                            if (typeLabel.isNotEmpty)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 7, vertical: 2),
                                decoration: BoxDecoration(
                                  color: context.yucai.accentSoft,
                                  borderRadius: BorderRadius.circular(9999),
                                ),
                                child: Text(typeLabel,
                                    style: TextStyle(
                                        fontSize: 10.5,
                                        color: context.yucai.accentDeep,
                                        fontWeight: FontWeight.w500)),
                              ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(holding.securityName,
                            style: TextStyle(
                                fontSize: 11.5, color: context.yucai.muted)),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                // F82:上下叠着几行字的一个格(design L10 第 3 件事):复制出来这几行之间是空格。
                CopyCell(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(_fmtSymbol(mvP, preferred),
                          style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              fontFeatures: AppTypography.tabularFigures)),
                      if (holding.currentPriceCents != null)
                        Text(
                          '现价 ${_fmtRaw(holding.currentPriceCents!, code)}',
                          style: TextStyle(
                              fontSize: 11, color: context.yucai.muted),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            // 中部:sparkline + 盈亏 pill。
            Row(
              children: [
                // sparkline:无历史价时用 [avgCost, currentPrice] 两点近似走势。
                HoldingSparkline(
                  points: _sparkPoints(),
                  up: up,
                  width: 96,
                  height: 30,
                ),
                const Spacer(),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: pnlColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(9999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                          up ? LucideIcons.trendingUp : LucideIcons.trendingDown,
                          size: 13,
                          color: pnlColor),
                      const SizedBox(width: 3),
                      Text(
                        '${pnlPct >= 0 ? '+' : ''}${pnlPct.toStringAsFixed(2)}%',
                        style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: pnlColor,
                            fontFeatures: AppTypography.tabularFigures),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            // meta:持有量 / 成本价 / 盈亏。
            Wrap(
              spacing: 14,
              runSpacing: 5,
              children: [
                _MetaKV(
                    k: '持有量',
                    v: _fmtQuantity(holding.quantity)),
                _MetaKV(
                    k: '成本价',
                    v: _fmtRaw(holding.avgCostCents, code)),
                _MetaKV(
                  k: '盈亏',
                  v: '${pnlP >= 0 ? '+' : '-'}${_fmtSymbol(pnlP.abs(), preferred)}',
                  vColor: pnlColor,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// sparkline 采样:无历史时用 [avgCost, currentPrice] 两点近似
  /// (currentPrice > avgCost → 上升);currentPrice 缺失 → 平线。
  List<double> _sparkPoints() {
    final cur = holding.currentPriceCents;
    if (cur != null) {
      return [holding.avgCostCents.toDouble(), cur.toDouble()];
    }
    return [
      holding.avgCostCents.toDouble(),
      holding.avgCostCents.toDouble()
    ];
  }
}

class _MetaKV extends StatelessWidget {
  const _MetaKV({required this.k, required this.v, this.vColor});
  final String k;
  final String v;
  final Color? vColor;

  @override
  Widget build(BuildContext context) {
    return Text.rich(
      TextSpan(
        style: TextStyle(fontSize: 12.5, color: context.yucai.muted),
        children: [
          TextSpan(text: '$k '),
          TextSpan(
            text: v,
            style: TextStyle(
                color: vColor ?? context.yucai.fg,
                fontWeight: vColor != null ? FontWeight.w600 : FontWeight.w400,
                fontFeatures: AppTypography.tabularFigures),
          ),
        ],
      ),
    );
  }
}

// ───────────────────────── 多币种汇总 ─────────────────────────

class _CurrencyBar extends StatelessWidget {
  const _CurrencyBar({
    required this.totalCents,
    required this.byCurrency,
    required this.preferred,
  });
  final int totalCents;
  final Map<String, int> byCurrency; // currency → preferred 合计市值
  final String preferred;

  @override
  Widget build(BuildContext context) {
    return DataCard(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('本币合计',
                  style: TextStyle(fontSize: 12, color: context.yucai.muted)),
              Text('汇率基准 · $preferred',
                  style: TextStyle(
                      fontSize: 11, color: context.yucai.muted)),
            ],
          ),
          const SizedBox(height: 6),
          // 合计金色强调(对齐 OD .ccy-col.total .v color:gold-deep)。
          Text(_fmtSymbol(totalCents, preferred),
              style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.2,
                  color: context.yucai.accentDeep,
                  fontFeatures: AppTypography.tabularFigures)),
          const SizedBox(height: 10),
          Wrap(
            spacing: 18,
            runSpacing: 6,
            children: [
              for (final entry in byCurrency.entries)
                _CurrencyItem(
                    code: entry.key,
                    cents: entry.value,
                    preferred: preferred),
            ],
          ),
        ],
      ),
    );
  }
}

class _CurrencyItem extends StatelessWidget {
  const _CurrencyItem({
    required this.code,
    required this.cents,
    required this.preferred,
  });
  final String code;
  final int cents; // 已是 preferred 口径
  final String preferred;

  @override
  Widget build(BuildContext context) {
    // F82:币种与金额是一句话:复制时接成一格。
    return CopyRun(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('$code ',
              style: TextStyle(
                  fontSize: 11.5,
                  color: context.yucai.muted,
                  fontFeatures: AppTypography.tabularFigures)),
          Text(_fmtSymbol(cents, preferred),
              style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  fontFeatures: AppTypography.tabularFigures)),
        ],
      ),
    );
  }
}

// ───────────────────────── helpers ─────────────────────────

/// 千分位 + 两位小数 + 货币符号前缀(对齐 debt 页 _fmtSymbol)。
String _fmtSymbol(int cents, String currencyCode) {
  final sign = cents < 0 ? '-' : '';
  final abs = cents.abs();
  final yuan = abs ~/ 100;
  final fen = (abs % 100).toString().padLeft(2, '0');
  final s = yuan.toString();
  final buf = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
    buf.write(s[i]);
  }
  return '$sign${currencySymbol(currencyCode)}$buf.$fen';
}

/// 单位价/原值格式化(cents → 2 位小数 + 货币符号,对齐原型 fmtRaw)。
String _fmtRaw(int cents, String currencyCode) {
  final v = (cents / 100).toStringAsFixed(2);
  return '${currencySymbol(currencyCode)}$v';
}

/// 持有量格式化(份额,2 位小数,trim 尾零)。
String _fmtQuantity(double q) {
  final s = q.toStringAsFixed(4);
  // 去尾零 + 可能的点。
  var out = s;
  if (out.contains('.')) {
    out = out.replaceFirst(RegExp(r'0+$'), '');
    out = out.replaceFirst(RegExp(r'\.$'), '');
  }
  return out;
}
