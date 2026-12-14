import 'dart:math' show pi;

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:yucai_client/account/domain/entities/account_entity.dart';
import 'package:yucai_client/account/domain/repositories/account_repository.dart';
import 'package:yucai_client/account/domain/value_objects.dart';
import 'package:yucai_client/account/presentation/bloc/account_bloc.dart';
import 'package:yucai_client/account/presentation/bloc/account_event.dart';
import 'package:yucai_client/account/presentation/bloc/account_state.dart';
import 'package:yucai_client/account/presentation/pages/account_form_page.dart';
import 'package:yucai_client/account/presentation/widgets/credit_card_repay_dialog.dart';
import 'package:yucai_client/account/presentation/widgets/stored_value_topup_dialog.dart';
import 'package:yucai_client/account/presentation/widgets/credit_card_statement_panel.dart';
import 'package:yucai_client/app/route_observer.dart';
import 'package:yucai_client/core/data_refresh.dart';
import 'package:yucai_client/core/di/injection.dart';
import 'package:yucai_client/core/localdb/app_database.dart' show AppDatabase;
import 'package:yucai_client/core/notifications/credit_card_statement.dart';
import 'package:yucai_client/core/selection/copy_markers.dart';
import 'package:yucai_client/core/selection/page_text_selection.dart';
import 'package:yucai_client/core/selection/selection_tracker_scope.dart';
import 'package:yucai_client/core/selection/tracked_list_view.dart';
import 'package:yucai_client/core/shell_detail_title.dart';
import 'package:yucai_client/core/theme/app_design.dart';
import 'package:yucai_client/core/widgets/detail_title_sync.dart';
import 'package:yucai_client/core/widgets/repayment_plan_panel.dart';
import 'package:design_kit/design_kit.dart';
import 'package:yucai_client/currency/domain/currency_convert.dart';
import 'package:yucai_client/debt/domain/entities/debt_entity.dart';
import 'package:yucai_client/debt/domain/repositories/debt_repository.dart';
import 'package:yucai_client/debt/domain/value_objects.dart';
import 'package:yucai_client/debt/domain/debt_query.dart'
    show cardLoanOccupationCents, derivedLoanFields;
import 'package:yucai_client/holding/domain/entities/holding_entity.dart';
import 'package:yucai_client/holding/domain/holding_query.dart'
    show derivedInvestFields;
import 'package:yucai_client/holding/domain/repositories/holding_repository.dart';
import 'package:yucai_client/core/widgets/app_toast.dart';
import 'package:yucai_client/core/widgets/data_card.dart';
import 'package:yucai_client/core/widgets/hero_shell.dart';
import 'package:yucai_client/core/widgets/pager_bar.dart';
import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/presentation/widgets/txn_view_calc.dart';
import 'package:yucai_client/transaction/presentation/widgets/txn_split_summary.dart';
import 'package:yucai_client/transaction/domain/value_objects.dart';
import 'package:yucai_client/transaction/presentation/bloc/transaction_bloc.dart';
import 'package:yucai_client/transaction/presentation/widgets/txn_category_icon.dart';
import 'package:yucai_client/transaction/presentation/bloc/transaction_event.dart';
import 'package:yucai_client/transaction/presentation/bloc/transaction_state.dart';
import 'package:yucai_client/transaction/presentation/pages/transaction_form_page.dart';
import 'package:yucai_client/transaction/presentation/txn_entry_intent.dart';
import 'package:yucai_client/transaction/presentation/widgets/filter_bar.dart';
import 'package:yucai_client/core/widgets/error_retry_view.dart';

/// 账户详情页。承接 Task 11 GetAccountUseCase + AccountDetailLoaded。
///
/// F58 T5 壳层导航迁移:AppBar 整条退役(FR-5,回退唯一路径 = 顶栏面包屑
/// page 级),操作全量迁右下常驻悬浮簇 FloatingActionDock(FR-3/FR-4;F59
/// 模型 C' 三段式:活跃 = 记一笔 primary + 编辑/转账(还款·充值)secondary
/// + 复制/关闭/删除 muted 淡显;归档 = primary 禁用在场 + 仅 muted
/// [复制/重新激活/删除],菜单模型退役;loading/error 恒渲染全禁用 ADR-4)。
/// 结构:Hero(类型图标 + 名称 / 机构·币种·类型 / 余额 /
/// category 专属 chip)→ 统计行 → 双栏(近期交易 / 收支统计)→ 类型专属
/// 面板(投资 → 持仓列表占位 / 贷款 → 还款计划只读面板 F35)。标题注入:
/// loaded 分支 DetailTitleSync(账户名)(I-1 评审修复),dispose clear(FR-2)。
class AccountDetailPage extends StatefulWidget {
  const AccountDetailPage({super.key, required this.id});

  final String id;

  @override
  State<AccountDetailPage> createState() => _AccountDetailPageState();
}

class _AccountDetailPageState extends State<AccountDetailPage> with RouteAware {
  /// 关闭账户写操作进行中。_close dispatch 后置 true，BlocListener 收到
  /// AccountsLoaded（成功）/AccountError（失败）后清零 + toast + pop。
  /// 仿 accounts_page._pendingIds 的 listener 模式，避免 dispatch 即 toast
  /// 的过早提示，以及 UpdateAccountRequested → LoadAccountsRequested →
  /// AccountsLoaded 导致本页 BlocBuilder 渲染 SizedBox.shrink（页面空白）。
  bool _closePending = false;
  /// 写操作成功后的 toast 文案（关闭/激活共用同一套 pending → BlocListener 流程）。
  String? _pendingSuccessMsg;

  /// 跨 branch 刷新:交易在别处(交易 branch 的详情/编辑页)记/改/删后,本页
  /// 作为被覆盖的驻留路由不重建,余额/近期交易/统计滞留旧值 —— 订阅全局
  /// 通知器重拉(与 _recordTxn .then(ok) 的同组回拉,照 accounts_page 同款)。
  late final DataRefreshNotifier _dataRefresh = getIt<DataRefreshNotifier>();

  /// F58 ADR-1:壳层标题 port 访问(guarded getIt,照 app_shell._TopBar 先例 ——
  /// stripped 测试 harness 未注册时退化 null,跳过清理;生产 injection 1k
  /// 恒注册)。注入侧 = loaded 分支的 [DetailTitleSync](I-1 评审修复);
  /// 本访问仅供 dispose clear —— 双保险之一,另一道 = shell location-diff
  /// scrubber,防标题残留到后续页面(FR-2)。
  ShellDetailTitle? get _detailTitle =>
      getIt.isRegistered<ShellDetailTitle>() ? getIt<ShellDetailTitle>() : null;

  void _onDataRefresh() {
    if (!mounted) return;
    _refreshTxn();
    _loadLinkedHoldings();
    context.read<AccountBloc>().add(GetAccountRequested(widget.id));
  }

  /// 近期交易标准查询套件（F9 FR-2/ADR-4，替换 Task 6 的 5 条/页客户端
  /// 迷你分页 —— 旧 _recentPageSize/_recentPage/_recentPager 已删除）。
  ///
  /// 搜索/排序/分页状态不另起炉灶：复用路由层 provide 的 TransactionBloc
  /// （F7 查询管道，accountId 作用域）——筛选状态挂在 bloc 状态携带的
  /// TxnFilterState 上，分页游标由 bloc 内的共享 PageCursorStack（F9-T1
  /// 提取至 core/widgets）维护。本页只做三件事：
  ///   1. 读回当前 filter 驱动搜索框/排序控件（受控组件，单源真值）；
  ///   2. 任一筛选变化发 LoadTransactionsRequested（照 F7 语义 = 重置
  ///      第 1 页：bloc 清 PageCursorStack、pageIndex 归 0、pageSize 100）；
  ///   3. 翻页发 GoToTransactionsPageRequested（filter 不变，仅换 token）。

  /// 收支统计的周期粒度（Task 10）。默认月（与 OD 原型 `.period-tabs` 月段
  /// active 对齐）。切换 → setState + 发 LoadSummaryRequested(scope, day)。
  /// DAY scope 时 `_day` = 今天 day-of-month；MONTH/YEAR 时为 null。
  SummaryScope _scope = SummaryScope.month;
  int? _day;

  /// 全量账户缓存（accountId → Account）。initState 发 LoadAccountsRequested
  /// 拉取，BlocListener 在 AccountsLoaded/AccountFormSubmitting/AccountError
  ///（这些 state 都携带 accounts list）到达时更新。
  /// 供近期交易行解析 entries 拿分类账户 + 资产账户名。
  /// AccountBloc._onGet 的 AccountDetailLoaded 不带 accounts，故需 listener
  /// 异步捕获（而非 build 期同步读）。
  Map<String, Account> _accountsMap = const {};

  /// 关联债务(该账户名下全部借入债务,一户可多笔):贷款字段的实时数据源。
  List<Debt> _linkedDebts = const [];

  /// 挂接本账户的持仓(F51 FR-3,invest 估值派生源):拉取照 _loadLinkedDebt
  /// 模式(repo 一次性取 + 失败/未注册静默保持空 → 派生闭包返 null,回退
  /// 账户列口径)。生命周期 = initState + didPopNext + DataRefresh(持仓在
  /// 其他 branch 买卖后跨分支刷新)。
  List<Holding> _linkedHoldings = const [];

  /// F35:贷款账户「还款计划」面板数据(每笔债一节:债务 + 未来未还期次
  /// 前 3 条)。空 = 名下无借入债务,面板不渲染(FR-2 隐藏优于空占位)。
  List<({Debt debt, List<PaymentEntry> upcoming})> _debtPlans = const [];
  /// 全量期次(含已还;账单制面板的本期账单窗口要含已还期次 —— 银行账单
  /// 口径:全周期应还 + 已还 + 剩余应还,_debtPlans 的 upcoming 只有未还)。
  List<({String debtId, List<PaymentEntry> all})> _allSchedules = const [];

  /// T8:信用卡「账单周期」面板数据(共享推导 breakdown)。null = 未算/
  /// 账单日未设(面板自行降级提示)。随 AccountDetailLoaded 每次到达重算
  /// (首进/didPopNext/跨分支刷新/记一笔·还款回拉都重发 GetAccountRequested)。
  CreditCardStatementBreakdown? _statementBreakdown;

  /// 当前 scope 的中文前缀（Task 11）。用于 summary-based 的 label：
  /// 储蓄/其他类 4 卡（收入/支出/净流入/交易）+ hero-bal-sub「{scope}收支」+
  /// fixed/gold/realEstate 的 summary 4th 卡。类型专属字段 label（额度/市值/
  /// 本金…）不由此前缀修饰 —— 它们不是 summary 派生。
  String get _scopeLabel => switch (_scope) {
        SummaryScope.day => '本日',
        SummaryScope.month => '本月',
        SummaryScope.year => '本年',
      };

  @override
  void initState() {
    super.initState();
    context.read<AccountBloc>().add(GetAccountRequested(widget.id));
    _loadLinkedDebt();
    _loadLinkedHoldings();
    _loadRepaymentPlans();
    _dataRefresh.addListener(_onDataRefresh);
    // 加载全量账户列表，供近期交易行解析 entries（分类/资产账户名）。
    // 直接走 repository（不经 AccountBloc —— 其 _onGet 的 AccountDetailLoaded
    // 不带 accounts，且 _onLoad 的 AccountLoading 会覆盖 detail state，导致
    // 详情页 BlocBuilder 渲染空）。GetIt 注入 AccountRepository（路由层
    // provide AccountBloc 时同样解析这几个 usecase 的依赖）。
    _loadAccounts();
    // 跨模块：account 详情页接 transaction bloc。
    // TransactionBloc + 初始 LoadTransactionsRequested / LoadSummaryRequested
    //（account-scoped）在路由层 `/accounts/:id` 的 MultiBlocProvider 里
    // provide —— 详情页 State.context 位于该 BlocProvider 下，
    // context.watch<TransactionBloc>() 能找到。本页不再自建 BlocProvider
    //（旧实现把 Provider 放在 build 返回的 Builder child 里，而 State.context
    // 在 Provider 之上，运行时抛 ProviderNotFoundException）。
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // F35 FR-3:订阅 accounts 分支观察者(照 debt_detail_page 模式)——
    // 从编辑/记一笔/交易详情等表单 pop 回本页时 didPopNext 重拉。
    accountsRouteObserver.subscribe(this, ModalRoute.of(context)! as PageRoute);
  }

  @override
  void didPopNext() {
    // 从编辑/其他表单返回:详情 + 还款计划 + 挂接持仓一并重拉(FR-3)。
    if (!mounted) return;
    context.read<AccountBloc>().add(GetAccountRequested(widget.id));
    _loadLinkedHoldings();
    _loadRepaymentPlans();
  }

  @override
  void dispose() {
    accountsRouteObserver.unsubscribe(this);
    _dataRefresh.removeListener(_onDataRefresh);
    // F58 FR-2:离开详情页清理壳层标题(回 branch 元数据口径,防残留)。
    _detailTitle?.clear();
    super.dispose();
  }

  /// 按账户 id 收集名下全部借入债务(loan 字段聚合的数据源)。
  /// typeFilter: borrowedIn —— 与 _loadRepaymentPlans 同语义(borrowedOut
  /// 归应收模块,不进负债聚合)。

  /// F35 扩展:loan 与 otherLiability(个人待还款)挂借入债时,hero/信息卡/
  /// 还款计划面板均以债务实时数据呈现(单一数据源)。
  bool _isDebtDerivedLiability(Account a) =>
      (a.category == AccountCategory.loan ||
          a.category == AccountCategory.otherLiability) &&
      _linkedDebts.isNotEmpty;

  /// 信用卡挂分期债时也渲染还款计划面板(2026-09 分期还款);与
  /// _isDebtDerivedLiability 分开 —— 信用卡 hero/信息卡仍按账户本体呈现,
  /// 只有计划面板追加。
  bool _cardHasInstallmentPanel(Account a) =>
      a.category == AccountCategory.creditCard && _debtPlans.isNotEmpty;

  /// F49 FR-4b:并入型分期(卡贷经 collectionAccountId 挂接本卡)摘要行
  /// 数据源 —— 复用 F48 已落的 _loadRepaymentPlans 管道产物 _debtPlans
  ///(不新造查询),判别照 spec 语义边界:债的 collectionAccountId 指向
  /// 本卡 = 并入型。期次进度经 [_scheduleOf] 读 _allSchedules 全量期次。
  List<({Debt debt, List<PaymentEntry> upcoming})> get _cardInstallments => [
        for (final p in _debtPlans)
          if (p.debt.collectionAccountId == widget.id) p,
      ];

  /// F49 FR-4b:按债务 id 取全量期次(含已还;_loadRepaymentPlans 已加载
  /// 的 _allSchedules)。缺项回退空表 = 无期次进度/下一期可示。
  List<PaymentEntry> _scheduleOf(String debtId) {
    for (final s in _allSchedules) {
      if (s.debtId == debtId) return s.all;
    }
    return const <PaymentEntry>[];
  }

  /// F58:_allSchedules → debtId 期表 map(cardLoanOccupationCents 未出账
  /// 口径入参;缺项 = 该债计 0)。
  Map<String, List<PaymentEntry>> get _schedulesByDebtId => {
        for (final s in _allSchedules) s.debtId: s.all,
      };
  Future<void> _loadLinkedDebt() async {
    try {
      final r = await GetIt.instance<DebtRepository>()
          .list(typeFilter: DebtType.borrowedIn);
      r.fold((_) {}, (list) {
        final linked =
            list.where((d) => d.accountId == widget.id).toList();
        if (mounted) setState(() => _linkedDebts = linked);
      });
    } catch (_) {}
  }

  /// 挂接持仓拉取(F51 FR-3):accountId 作用域一次性取(市值已由 DS 投影算
  /// 好,live 价优先、缺价退 avgCost)。
  Future<void> _loadLinkedHoldings() async {
    try {
      final r = await getIt<HoldingRepository>()
          .listHoldings(accountId: widget.id);
      r.fold((_) {}, (list) {
        if (mounted) setState(() => _linkedHoldings = list);
      });
    } catch (_) {
      // 静默降级(与 _loadLinkedDebt 一致):取不到 → invest 估值回退列读。
    }
  }

  /// F51 FR-3:挂接账户派生估值 —— 与 accounts_page._derivedValueFor 同一
  /// 闭包口径(跨页逐分一致):loan 挂债 → Σ债剩余本金;investment 挂持仓
  /// → Σ持仓市值;未挂接/其他类别 → null(回退既有列读,FR-4)。
  /// **display-only**:只进估值显示,不写任何账户列/聚合落库路径。
  int? _derivedValueFor(Account a) {
    if (a.category == AccountCategory.loan && _linkedDebts.isNotEmpty) {
      return derivedLoanFields(_linkedDebts, const {})
          .remainingPrincipalCents;
    }
    if (a.category == AccountCategory.investment &&
        _linkedHoldings.isNotEmpty) {
      return derivedInvestFields(_linkedHoldings).totalMarketValueCents;
    }
    return null;
  }

  /// F35:「还款计划」面板数据管道 —— 借入债务 list(typeFilter: borrowedIn)
  /// → 本账户 accountId 过滤(卡贷 F48 另经 collectionAccountId 挂卡:期次
  /// 并入该卡账单,计划在卡页呈现)→ 逐笔 repo.get(id) 取 schedule → 未还
  /// 期次按 paymentDate 升序取前 3。失败/未注册(测试 harness)静默保持空面板。
  Future<void> _loadRepaymentPlans() async {
    try {
      final repo = getIt<DebtRepository>();
      final r = await repo.list(typeFilter: DebtType.borrowedIn);
      final linked = r.fold(
          (_) => <Debt>[],
          (l) => l
              .where((d) =>
                  d.accountId == widget.id ||
                  (d.subtype == DebtSubtypes.cardLoan &&
                      d.collectionAccountId == widget.id))
              .toList());
      final plans = <({Debt debt, List<PaymentEntry> upcoming})>[];
      final all = <({String debtId, List<PaymentEntry> all})>[];
      for (final d in linked) {
        final det = await repo.get(d.id);
        det.fold((_) {}, (detail) {
          final unpaid = detail.schedule.where((e) => !e.paid).toList()
            ..sort((a, b) => a.paymentDate.compareTo(b.paymentDate));
          plans.add((debt: detail.debt, upcoming: unpaid.take(3).toList()));
          all.add((debtId: detail.debt.id, all: detail.schedule));
        });
      }
      if (mounted) {
        setState(() {
          _debtPlans = plans;
          _allSchedules = all;
        });
      }
    } catch (_) {}
  }

  Future<void> _loadAccounts() async {
    final repo = getIt<AccountRepository>();
    final result = await repo.list();
    if (!mounted) return;
    result.fold(
      (_) => null, // 失败：保持空 map，近期交易行退化为账号短 id。
      (accounts) => setState(() {
        _accountsMap = {for (final a in accounts) a.id: a};
      }),
    );
  }

  /// T8:「账单周期」面板取数 —— 共享推导 breakdown(与催办 toast/聚合条/
  /// 还款对话框同一数字;account→core import 合法,同还款对话框组合根)。
  /// 账单日未设不查(面板降级提示);失败/未注册(测试 harness 无 db)静默
  /// 保持 null(四行不渲染)。候选交易变化不监听 —— 详情页进出/余额变更
  /// 均重发 GetAccountRequested → 本方法经 BlocListener 重算。
  Future<void> _loadStatementBreakdown(Account a) async {
    final billingDay = a.creditBillingDay;
    if (billingDay == null) {
      if (_statementBreakdown != null) {
        setState(() => _statementBreakdown = null);
      }
      return;
    }
    try {
      final b = await CreditCardStatementDue.breakdown(
        db: getIt<AppDatabase>(),
        accountId: a.id,
        accountType: a.accountType.index + 1, // 域枚举序 +1 = 契约 int
        currentBalanceCents: a.currentBalanceCents,
        billingDay: billingDay,
      );
      if (mounted) setState(() => _statementBreakdown = b);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return _scaffold();
  }

  Widget _scaffold() {
    // F58 FR-5:AppBar 整条退役(BackButton/标题「账户详情」/actions 含
    // tablet icon-only 与 desktop TextButton 两分支全删)—— 回退唯一路径 =
    // 顶栏面包屑 page 级;页面自身不再承载任何导航语义。
    // FR-3:body Stack = 滚动内容 + 右下常驻悬浮簇(定位是页面职责,组件
    // 自身不含 Positioned)。
    return Scaffold(
      backgroundColor: context.yucai.bg,
      // F82:全页面文字选中与复制(design L10):页身接在页面级组件上。
      body: PageTextSelection(
        child: Stack(
          children: [
            BlocListener<AccountBloc, AccountState>(
              // T8:账单周期面板取数 —— AccountDetailLoaded 每次到达即重算(首进/
              // didPopNext/跨分支 DataRefresh/记一笔·还款回拉都重发 GetAccountRequested,
              // 余额与分录变化经此单一入口刷新,无需另监听交易候选)。
              // F58 FR-2 标题注入不在 listener(见 loaded 分支 [DetailTitleSync],
              // I-1 评审修复:listener 只吃 bloc 新 emission,跨分支回退下冻结
              // bloc 无发射、scrubber 已清零 → 标题永停「…」)。
              listenWhen: (p, c) => c is AccountDetailLoaded,
              listener: (context, state) {
                final a = (state as AccountDetailLoaded).account;
                if (a.category == AccountCategory.creditCard) {
                  _loadStatementBreakdown(a);
                }
              },
              child: BlocListener<AccountBloc, AccountState>(
                // 仅在写操作进行中时（关闭/重新激活/删除），对终态（成功
                // AccountsLoaded / 失败 AccountError）反应。
                listenWhen: (p, c) =>
                    _closePending && (c is AccountsLoaded || c is AccountError),
                listener: (context, state) {
                  if (state is AccountsLoaded) {
                    final msg = _pendingSuccessMsg ?? '操作完成';
                    setState(() {
                      _closePending = false;
                      _pendingSuccessMsg = null;
                    });
                    AppToast.show(context, msg, type: ToastType.success);
                    // F63:GoRouter 可用才走 pop(裸 harness 测试无 GoRouter)。
                    try {
                      context.pop(); // 回列表
                    } on AssertionError {
                      // 无 GoRouter 的测试 harness:留在当前页(toast 已示)。
                    }
                  } else if (state is AccountError) {
                    setState(() {
                      _closePending = false;
                      _pendingSuccessMsg = null;
                    });
                    AppToast.show(context, state.message, type: ToastType.error);
                  }
                },
                child: BlocBuilder<AccountBloc, AccountState>(
                  builder: (context, state) {
                    if (state is AccountLoading) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    if (state is AccountError) {
                      // F63 FR-1:错误态可重试。
                      return ErrorRetryView(
                        message: state.message,
                        onRetry: () => context
                            .read<AccountBloc>()
                            .add(GetAccountRequested(widget.id)),
                      );
                    }
                    if (state is AccountDetailLoaded) {
                      return Stack(
                        children: [
                          _body(state.account),
                          // F58 FR-2 标题注入(I-1 评审修复,照 debt_detail_page
                          // 接法):账户名经 [DetailTitleSync] 帧回调幂等注入
                          // 顶栏当前级 —— 组件随 TickerMode 活跃位翻转重建,
                          // 跨分支回退(冻结 bloc 无新发射、scrubber 已清零)
                          // 亦重注入;放滚动容器外(深滚动时 ListView 子项
                          // 可能离树,不可依赖)。
                          DetailTitleSync(title: state.account.name),
                        ],
                      );
                    }
                    return const SizedBox.shrink();
                  },
                ),
              ),
            ),
            // F59 FR-3/ADR-4:右下角常驻悬浮簇(视口边距 28,不随滚动移动)
            // —— 恒渲染,移出 AccountDetailLoaded 门(照债务/债权页形态):
            // loading/error 态整簇全禁用(操作锚点恒定 + 禁用语言,menu 退役
            // 后 _dock 以 account == null 表达全禁用)。
            Positioned(
              right: 28,
              bottom: 28,
              child: BlocBuilder<AccountBloc, AccountState>(
                builder: (context, state) =>
                    _dock(state is AccountDetailLoaded ? state.account : null),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// F59 FR-2:悬浮簇操作集(模型 C' 全平铺三段式,「更多」菜单模型退役)。
  ///
  /// - 活跃:primary「记一笔」(_recordTxn)+ secondary[编辑(_edit)、
  ///   转账(_transfer;信用卡=还款/储值=充值,标签逻辑沿用旧 AppBar)]+
  ///   muted[复制账户(_copy)/关闭账户(_close)/删除账户(_delete)]——
  ///   原菜单三项平铺淡显,直达既有确认弹窗(复制直达表单,零功能丢失);
  /// - 归档:primary 禁用在场(FR-4「每页必有一个主 FAB」故主钮不缺席,
  ///   「无主操作可用」以禁用表达)+ secondary 空(编辑/转账照旧
  ///   `!archived` 隐藏)+ muted[复制账户/重新激活账户(_reactivate)/
  ///   删除账户] 全淡显(菜单换平铺:关闭 → 重新激活);
  /// - loading/error([a] == null):恒渲染整簇,全部动作禁用(FR-3/ADR-4,
  ///   与债务/债权页口径一致)。
  /// muted 列表末项(删除)渲染置顶 —— 危险项离主钮最远(FR-1)。
  Widget _dock(Account? a) {
    final archived = a?.status == AccountStatus.archived;
    // 转账标签(信用卡=还款 / 储值=充值 / 其余=转账)与图标,复用旧
    // AppBar 既有映射;a == null(loading/error)时回退通用「转账」。
    final transferLabel = a?.category == AccountCategory.creditCard
        ? '还款'
        : a?.category == AccountCategory.storedValue
            ? '充值'
            : '转账';
    final transferIcon = a?.category == AccountCategory.creditCard
        ? LucideIcons.creditCard
        : LucideIcons.arrowLeftRight;
    return FloatingActionDock(
      primary: DockAction(
        icon: LucideIcons.penLine,
        tooltip: '记一笔',
        // 归档/loading/error:禁用态(不可触发、不获焦、半透明降权)。
        onTap: (a != null && !archived) ? _recordTxn : null,
      ),
      secondary: [
        // 归档:secondary 空(编辑/转账照旧 !archived 隐藏);loading/error
        // 保留在场禁用(操作锚点恒定,FR-3/ADR-4)。
        if (!archived) ...[
          DockAction(
              icon: LucideIcons.edit,
              tooltip: '编辑',
              onTap: a != null ? () => _edit(a) : null),
          DockAction(
              icon: transferIcon,
              tooltip: transferLabel,
              onTap: a != null ? _transfer : null),
        ],
      ],
      muted: [
        DockAction(
            icon: LucideIcons.copy,
            tooltip: '复制账户',
            onTap: a != null ? () => _copy(a) : null),
        DockAction(
            icon: archived ? LucideIcons.rotateCcw : LucideIcons.archive,
            tooltip: archived ? '重新激活账户' : '关闭账户',
            onTap: a == null
                ? null
                : () => archived ? _reactivate(a) : _close(a)),
        DockAction(
            icon: LucideIcons.trash2,
            tooltip: '删除账户',
            onTap: a != null ? () => _delete(a) : null),
      ],
    );
  }

  Widget _body(Account a) {
    // 读 TransactionBloc state（页面 build 顶部已确保 bloc 存在）。
    final txnState = context.watch<TransactionBloc>().state;
    final txns = txnState is TransactionsLoaded
        ? txnState.transactions
        : (txnState is TransactionsLoadingMore ? txnState.transactions : const <Transaction>[]);
    final summary = txnState is TransactionsLoaded
        ? txnState.summary
        : (txnState is TransactionsLoadingMore ? txnState.summary : null);
    // 三端响应式断点（对齐 OD @media 900/720）。
    final w = MediaQuery.of(context).size.width;
    final isTablet = w <= 900; // ≤900 tablet（含 mobile）
    final isMobile = w <= 720; // ≤720 mobile
    return TrackedListView(
      // F58 T5:AppBar 退役后 hero 直升页顶 —— 顶部只留 8-16px 呼吸位
      // (mobile 14 / 其余 16,原 24 收敛)。F59 FR-3:底部留白 ≥370
      // (= C' 满配 6 钮簇高 333 [52 主钮 + 5×44 次级 + 6×10 间距 +
      // 分隔线 1] + 视口底距 28 + 冗余,防末屏关键信息被悬浮簇遮挡),
      // 原 OD 60/70 padding 随迁移退役。
      padding: isMobile
          ? const EdgeInsets.fromLTRB(16, 14, 16, 370)
          : const EdgeInsets.fromLTRB(36, 16, 36, 370),
      children: [
        _hero(a, summary?.netCents ?? 0),
        const SizedBox(height: 18),
        _statsRow(a, txns, summary),
        // 账单制贷款面板(独立账单卡贷,如 e招贷):账单日已设且挂债时,
        // 显示本期账单/到期还款日/下期预计 + 一键整单还款 —— 对齐银行
        // 「X日合并出账、Y日前一次还清」口径(dev 2026-10-08 定案)。
        if (a.category == AccountCategory.loan &&
            a.creditBillingDay != null &&
            _allSchedules.isNotEmpty) ...[
          const SizedBox(height: 18),
          _loanBillPanel(a, txns),
        ],
        // T8:信用卡「账单周期」面板(v5 原型拍板 B「应还拆解」)—— 欠款
        // hero 与额度 stats 之下、近期交易之上(信用卡区就近欠款/额度概览;
        // 账单日未设面板内部降级提示 +「去设置」直达编辑)。
        if (a.category == AccountCategory.creditCard) ...[
          const SizedBox(height: 18),
          CreditCardStatementPanel(
            key: const ValueKey('statementCyclePanel'),
            billingDay: a.creditBillingDay,
            repaymentDay: a.creditRepaymentDay,
            currencyCode: a.currencyCode,
            breakdown: _statementBreakdown,
            onSetupBilling: () => _edit(a),
          ),
          // v5 原型页面级对齐:「还款日提醒」callout(与催办同数声明;
          // breakdown 已算出且还款日已设才渲染 —— 提醒无还款日无从谈起)。
          if (_statementBreakdown != null && a.creditRepaymentDay != null) ...[
            const SizedBox(height: 12),
            _ccRepayReminder(a),
          ],
          // F49 FR-4b(v12 原型):「现金分期」区块 —— 挂接本卡的并入型分期
          // 每笔一行摘要 + 「查看债务」入口;账单周期/还款日提醒之下、近期
          // 交易之上(照 v12 详情页顺位「本期应还 → 现金分期」)。无挂接
          // 整块隐藏(与下方还款计划面板同语义,空态优于占位);既有
          // 「还款计划」面板不动(FR-6 回归)。
          if (_cardInstallments.isNotEmpty) ...[
            const SizedBox(height: 12),
            _cashInstallmentPanel(a),
          ],
        ],
        const SizedBox(height: 18),
        // OD .cols:>900 双栏(交易 1.5fr + 饼图 1fr)/ ≤900 堆叠单列。
        // 贷款类账户隐藏收支饼图:其流水(放款/还款)全为转账性质,收支
        // 恒为 0,饼图只余「暂无收支」占位(dev 2026-10-08 反馈:疑似没
        // 接数据)——信息由账单面板 + 四卡承载,位置让给近期交易。
        if (a.category == AccountCategory.loan) ...[
          _recentTxnPanel(txnState, a.currencyCode),
        ] else if (isTablet)
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _recentTxnPanel(txnState, a.currencyCode),
              const SizedBox(height: 16),
              _summaryPanel(summary, a.currencyCode),
            ],
          )
        else
          Row(
            key: const ValueKey('detailBodyRow'),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                  flex: 3, child: _recentTxnPanel(txnState, a.currencyCode)),
              const SizedBox(width: 16),
              Expanded(flex: 2, child: _summaryPanel(summary, a.currencyCode)),
            ],
          ),
        const SizedBox(height: 18),
        _infoCard(a),
        const SizedBox(height: AppSpacing.lg),
        if (a.category == AccountCategory.investment)
          _panel('持仓列表', '待 Holding 模块接入')
        else if (_cardHasInstallmentPanel(a) || _isDebtDerivedLiability(a))
          // F35:还款计划只读面板(名下有借入债务才渲染,FR-2 隐藏优于空占位);
          // 「查看完整还款计划 →」跳债务详情页(完整交互计划所在处)。
          // F35 扩展:otherLiability(个人待还款)与 loan 同待遇。
          if (_debtPlans.isNotEmpty)
            AccountRepaymentPlanPanel(
              key: const ValueKey('repaymentPlanPanel'),
              plans: _debtPlans,
              preferred: a.currencyCode,
              onOpenDebt: (id) => context.go('/debts/$id'),
            )
          else
            const SizedBox.shrink()
        else
          const SizedBox.shrink(),
      ],
    );
  }

  /// 账户信息卡：独立 3 列字段表（对齐 OD .info-card / .info-grid）。
  /// 仅展示 entity 已有字段；累计利息/安全等级/最后更新无数据源不渲染。
  Widget _infoCard(Account a) {
    final cells = <(String, String)>[];
    void add(String label, String? v) {
      if (v != null && v.isNotEmpty) cells.add((label, v));
    }
    void addNum(String label, int? cents) {
      if (cents != null && cents != 0) {
        cells.add((label, _fmtSigned(cents, a.currencyCode)));
      }
    }
    add('开户机构', a.institution.isEmpty ? null : a.institution);
    add('卡号尾号', a.cardNumberTail.isEmpty ? null : '尾号 ${a.cardNumberTail}');
    add('账户类型', '${a.category.label} · ${_typeSuffix(a)}');
    addNum('初始余额', a.initialBalanceCents == 0 ? null : a.initialBalanceCents);
    addNum('当前余额', a.currentBalanceCents);
    final rate = a.interestRate;
    add('年化利率', rate == null ? null : '${rate.toStringAsFixed(2)}%');
    final opening = a.openingDate;
    add('开户日期', opening == null ? null : _fmtDate(opening));
    add('币种', '${a.currencyCode} ${_currencyName(a.currencyCode)}');
    add('备注', a.notes.isEmpty ? null : a.notes);
    // 类型专属补充字段
    switch (a.category) {
      case AccountCategory.creditCard:
        add('账单日', a.creditBillingDay == null ? null : '${a.creditBillingDay}日');
        add('还款日',
            a.creditRepaymentDay == null ? null : '${a.creditRepaymentDay}日');
        addNum('年费', a.creditAnnualFeeCents);
      case AccountCategory.loan:
      case AccountCategory.otherLiability:
        // 贷款字段以债务模块实时数据为准(一户多笔:原始/剩余/利息 = 合计,
        // 月供/下次 = 最早到期那笔);无关联债务时回退账户静态字段。
        // F35 扩展:otherLiability(个人待还款)同待遇。
        if (_linkedDebts.isNotEmpty) {
          final first1 = _linkedDebts.reduce((x, y) =>
              (x.nextPaymentDate ?? DateTime(9999))
                      .isBefore(y.nextPaymentDate ?? DateTime(9999))
                  ? x
                  : y);
          // F51 评审 S2:Σ原始/Σ剩余收敛到 derivedLoanFields 唯一口径
          // (与表单/accounts 页同源,数值不变;月供/下次保持本面板语义)。
          final loanFields = derivedLoanFields(_linkedDebts, const {});
          final totalPrincipal = loanFields.totalPrincipalCents;
          final remainPrincipal = loanFields.remainingPrincipalCents;
          addNum('原始本金', totalPrincipal);
          addNum('剩余本金', remainPrincipal);
          addNum('剩余利息',
              _linkedDebts.fold<int>(0, (s, d) => s + d.unpaidInterestCents));
          addNum('月供', first1.nextPaymentAmountCents);
          // F35 验收:已还比例自 stats 条挪入(原 stats 读静态字段恒 0)。
          if (totalPrincipal > 0) {
            add('已还比例',
                '${((totalPrincipal - remainPrincipal) / totalPrincipal * 100).toStringAsFixed(1)}%');
          }
          final npd1 = first1.nextPaymentDate;
          if (npd1 != null) add('下次还款', _fmtDate(npd1));
        } else {
          addNum('原始本金', a.loanOriginalCents);
          addNum('剩余本金', a.loanRemainingCents);
          addNum('月供', a.loanMonthlyCents);
          add('下次还款',
              a.loanNextPaymentDate == null ? null : _fmtDate(a.loanNextPaymentDate!));
        }
      case AccountCategory.investment:
        // F51 FR-3:挂持仓 → 市值派生(与 hero/账户页卡面同源);未挂接读列。
        addNum('市值', _derivedValueFor(a) ?? a.investMarketValueCents);
        addNum('成本', a.investCostCents);
        add('今年收益率',
            a.investReturnYtd == null ? null : '${a.investReturnYtd!.toStringAsFixed(2)}%');
      case AccountCategory.fixedDeposit:
        addNum('本金', a.fixedPrincipalCents);
        add('起息日',
            a.fixedStartDate == null ? null : _fmtDate(a.fixedStartDate!));
        add('到期日',
            a.fixedMaturityDate == null ? null : _fmtDate(a.fixedMaturityDate!));
        add('期限', a.fixedTermMonths == null ? null : '${a.fixedTermMonths}月');
      case AccountCategory.storedValue:
        // v6 储值卡:充值/赠送/消费聚合面板的数据在 StoredValuePanel,信息卡
        // 只补商户与尾号(institution 已进通用行,这里补储值语义)。
        add('卡号尾号', a.cardNumberTail.isEmpty ? null : a.cardNumberTail);
      case AccountCategory.goldFx:
        add('品种', a.goldProductType.isEmpty ? null : a.goldProductType);
        if (a.goldQuantity != null) {
          add('数量', a.goldQuantity!.toStringAsFixed(3));
        }
        addNum('买入价', a.goldBuyPriceCents);
        addNum('现价', a.goldCurrentPriceCents);
      case AccountCategory.realEstate:
        addNum('买入价', a.estatePurchasePriceCents);
        addNum('现估值', a.estateCurrentValueCents);
        add('买入日期',
            a.estatePurchaseDate == null ? null : _fmtDate(a.estatePurchaseDate!));
        add('折旧率',
            a.estateDepreciationRate == null ? null : '${a.estateDepreciationRate!.toStringAsFixed(2)}%');
      case AccountCategory.savings:
      case AccountCategory.otherAsset:
        // otherLiability 已由上方 loan 债务行分支覆盖(F35 扩展)。
        break;
    }
    return DataCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('账户信息', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: AppSpacing.md),
          LayoutBuilder(
            builder: (ctx, c) {
              final isDesktop = MediaQuery.of(ctx).size.width > 900;
              return GridView.count(
                key: const ValueKey('infoCard'),
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                crossAxisCount: isDesktop ? 3 : 2,
                mainAxisSpacing: 14,
                crossAxisSpacing: 12,
                childAspectRatio: 2.8,
                // F82:每一格套一层登记处,格子里的文字各归各的。
                children: [
                  for (final cell in cells)
                    SelectionTrackerScope(
                        child: _infoCell(cell.$1, cell.$2)),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _infoCell(String label, String value) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(label,
              style: TextStyle(
                  fontSize: 11,
                  color: context.yucai.muted,
                  letterSpacing: 0.07)),
          const SizedBox(height: 5),
          Text(value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: 14,
                  color: context.yucai.fg,
                  fontWeight: FontWeight.w500,
                  fontFeatures: AppTypography.tabularFigures)),
        ],
      );

  String _typeSuffix(Account a) =>
      a.accountType == AccountType.liability ? '负债' : '资产';

  String _currencyName(String code) => switch (code) {
        'CNY' => '人民币',
        'USD' => '美元',
        'EUR' => '欧元',
        'HKD' => '港元',
        'GBP' => '英镑',
        'JPY' => '日元',
        _ => '',
      };

  Widget _hero(Account a, int netCents) {
    final isMobile = MediaQuery.of(context).size.width <= 720;
    final isLiability = a.accountType == AccountType.liability;
    final netPositive = netCents >= 0;
    // hero-org: 机构 · 人民币 币种 · 卡号 **** 尾号（对齐 OD .hero-org）。
    // 机构/尾号都缺失时回退到 类别 · 人民币 币种（保持 hero-org 非空）。
    final curName = _currencyName(a.currencyCode);
    final curLabel = curName.isEmpty
        ? a.currencyCode
        : '$curName ${a.currencyCode}';
    final org = a.institution.isEmpty && a.cardNumberTail.isEmpty
        ? '${a.category.label} · $curLabel'
        : [
            if (a.institution.isNotEmpty) a.institution,
            curLabel,
            if (a.cardNumberTail.isNotEmpty) '卡号 **** ${a.cardNumberTail}',
          ].join(' · ');
    // 第2 badge：{资产类/负债类}·活期/定期（fixedDeposit→定期，其他→活期）。
    final liquidity = a.category == AccountCategory.fixedDeposit ? '定期' : '活期';
    final classLabel = '${isLiability ? '负债类' : '资产类'} · $liquidity';
    // F4-P2 豁免已退役(F26,R12 sprint-1):hero 迁 design-v2 §4 变体 A(与
    // home 净资产 hero 同款)—— 暗 = surface 墨面卡 + 1.5px 金渐变描边 +
    // 余额数字 ShaderMask 渐变金;亮 = surface 白卡 + 柔影。历史:曾为 OD
    // 原型刻意固定深渐变面(#1C1E21→#2A2D33 两主题同款)+ 白系文本/白透描边
    // (hero-pick/ghost badge/hero-fields 分隔线)豁免,语义令牌化(fg/muted/
    // border)后退役;金晕/金饰/语义色本就走 context.yucai。
    return HeroShell(
      // OD .hero padding 28 32 30（top 28 / 左右 32 / bottom 30）。
      padding: const EdgeInsets.fromLTRB(32, 28, 32, 30),
      child: Stack(
        // 默认 Clip.hardEdge 把负偏移金晕裁在内容框上;放行后由 HeroShell
        // 卡面 antiAlias 按卡片圆角裁(同 home 净资产 hero 口径)。
        clipBehavior: Clip.none,
        children: [
          // 径向金色光晕（ADR-4 暗 0.18 / 亮 0.10 两主题保留）。
          Positioned(
            top: -40,
            right: -40,
            child: Container(
              width: 180,
              height: 180,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    context.yucai.accent
                        .withValues(alpha: heroGlowAlpha(context)),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
          // hero-pick（右上角）：已绑定实名 · 银行直连（对齐 OD .hero-pick）。
          // Positioned 在 Column 之上但不挡 Column（Column 左上起，pill 右上角）。
          // Final-review #4：仅银行类账户（储蓄/信用卡/定期/贷款）+ institution 非空
          // 才显示「银行直连」pill —— 对 goldFx/realEstate/otherAsset/investment 等非银
          // 行账户该文案误导，隐藏。
          if (_isBankLinked(a))
            Positioned(top: 0, right: 0, child: _heroPick()),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // hero-badges: 类型徽章（金色实心 + icon）+ 资产/负债类·活期/定期（ghost）。
              // 对齐 OD .hero-badges（第1 .hero-badge 金色 icon，第2 .hero-badge.ghost）。
              Wrap(
                spacing: 7,
                runSpacing: 8,
                children: [
                  _heroBadge(
                    '${a.category.label}账户',
                    icon: _categoryIcon(a.category),
                  ),
                  _heroBadge(classLabel, ghost: true),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              // hero-name: 账户名 28px serif（对齐 OD .hero-name）。
              // 账户名从 AppBar title 移入 hero（AppBar title 保持「账户详情」）。
              // F26:名称走 fg 不渐变(ADR-2 克制 —— 仅「大数字」渐变金)。
              Text(
                a.name,
                style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w700,
                  color: context.yucai.fg,
                  letterSpacing: 0.01,
                  height: 1.15,
                  fontFamily: AppTypography.displayFamily,
                  fontFamilyFallback: AppTypography.displayFallback,
                ),
              ),
              const SizedBox(height: 6),
              // hero-org: 机构 · 币种 · 尾号（对齐 OD .hero-org）。
              Text(
                org,
                style: TextStyle(
                  fontSize: 13,
                  color: context.yucai.muted,
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              // hero-bal-label「可用余额」（对齐 OD .hero-bal-label）。
              // F35 验收:挂债贷款账户改显「剩余应还」= 债务实时剩余本金
              // 合计 —— currentBalance 是流水残值(如 -¥6,795.20),用户无法
              // 理解;余额本身的重算治本在 F36,此处先做展示语义纠正。
              // F35 扩展:otherLiability(个人待付款)与 loan 同待遇。
              // 信用卡:负债 credit-正,currentBalance 即欠款,标签须说真话
              // (原先标「可用余额」但值是欠款,误导)。
              // F51 FR-3:挂持仓投资账户 hero 标签改「当前市值」= Σ持仓市值
              // (与 accounts_page 卡面/表单同源;列 stale 不污染估值)。
              Text(
                _isDebtDerivedLiability(a)
                    ? '剩余应还'
                    : (a.category == AccountCategory.creditCard
                        ? '当前欠款'
                        : (a.category == AccountCategory.investment &&
                                _linkedHoldings.isNotEmpty
                            ? '当前市值'
                            : '可用余额')),
                style: TextStyle(
                  fontSize: 12,
                  color: context.yucai.muted,
                  letterSpacing: 0.04,
                ),
              ),
              const SizedBox(height: 6),
              // 余额 mobile 32px / desktop 40px serif display。
              // F26:暗色经 HeroGradientText 渐变金(ADR-2),亮色 fg 直出。
              HeroGradientText(
                child: Text(
                  key: const ValueKey('heroBalance'),
                  // F51 FR-3:挂接 loan/invest 账户 hero 大数字 = 派生估值,
                  // 与 accounts_page 卡面/表单同源逐分一致 —— loan/otherLiability
                  // 挂债沿用 F35 债务实时口径(现经 derivedLoanFields 与两页
                  // 同源);invest 挂持仓 → Σ持仓市值;未挂接回退余额(FR-4)。
                  _fmt(
                      _isDebtDerivedLiability(a)
                          ? derivedLoanFields(_linkedDebts, const {})
                              .remainingPrincipalCents
                          : (_derivedValueFor(a) ?? a.currentBalanceCents),
                      a.currencyCode),
                  style: TextStyle(
                    fontSize: isMobile ? 32 : 40,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.5,
                    color: context.yucai.fg,
                    fontFeatures: AppTypography.tabularFigures,
                    fontFamily: AppTypography.displayFamily,
                    fontFamilyFallback: AppTypography.displayFallback,
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              if (a.category == AccountCategory.creditCard)
                // v5 原型页面级对齐:信用卡 hero 副行改账单周期口径 ——
                // 恒等式 caption(= 上期剩余 + 本期账单,与 breakdown 不变式
                // 同源);未设账单日 → 全额欠款口径降级文案;加载中不占位。
                _ccHeroCaption(a)
              else
                // hero-bal-sub {scope}收支（正绿 #6FCF9A 负红 #E57373）。
                // Task 11：前缀跟随 _scope（本日/本月/本年）。
                Text(
                  '$_scopeLabel收支 ${netPositive ? '+' : '-'}${currencySymbol(a.currencyCode)}'
                  '${(netCents.abs() ~/ 100).toString()}.'
                  '${(netCents.abs() % 100).toString().padLeft(2, '0')}',
                  style: TextStyle(
                    fontSize: 13,
                    color: netPositive
                        ? context.yucai.positive
                        : context.yucai.negative,
                    fontFeatures: AppTypography.tabularFigures,
                  ),
                ),
              const SizedBox(height: 26),
              // hero-fields 类型专属字段网格（OD .hero-fields：margin-top 26，
              // padding-top 22 + border-top，gap 18）。
              _heroFields(a),
            ],
          ),
        ],
      ),
    );
  }

  /// v5 原型:信用卡 hero 副行 —— 恒等式 caption「= 上期剩余 X + 本期账单
  /// (未出账) Y」(muted 底 + fg 加粗数字段,同原型 .hero-eq)。breakdown
  /// 未算出(加载中)不占位;账单日未设 → 全额欠款口径降级文案。
  Widget _ccHeroCaption(Account a) {
    final b = _statementBreakdown;
    if (b != null) {
      return Text.rich(
        TextSpan(
          style: TextStyle(
              fontSize: 12.5,
              height: 1.6,
              color: context.yucai.muted,
              fontFeatures: AppTypography.tabularFigures),
          children: [
            const TextSpan(text: '= '),
            TextSpan(
                text: '上期剩余 ${_fmtSigned(b.remainingCents, a.currencyCode)}',
                style: TextStyle(
                    color: context.yucai.fg, fontWeight: FontWeight.w600)),
            const TextSpan(text: ' + '),
            TextSpan(
                text: '本期账单(未出账) ${_fmtSigned(b.cycleNewCents, a.currencyCode)}',
                style: TextStyle(
                    color: context.yucai.fg, fontWeight: FontWeight.w600)),
          ],
        ),
      );
    }
    if (a.creditBillingDay == null) {
      return Text(
        '未设账单日 · 按全额欠款口径',
        style: TextStyle(fontSize: 12.5, color: context.yucai.muted),
      );
    }
    // 加载中:不占位(到达后 BlocListener 重算重绘)。
    return const SizedBox.shrink();
  }

  /// v5 原型:「还款日提醒」callout(.callout.pos 形态 —— positive 软底 +
  /// 标题/正文)。应还数 = breakdown.remainingCents(与催办/还款对话框/
  /// 面板同数);天数经 [CreditCardStatementDue.nextRepaymentDate] 单一口径。
  Widget _ccRepayReminder(Account a) {
    final b = _statementBreakdown!;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final days = CreditCardStatementDue.nextRepaymentDate(
            today, a.creditRepaymentDay!)
        .difference(today)
        .inDays;
    final dueLabel = days > 0 ? '还有 $days 天' : '今天到期';
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: BoxDecoration(
        color: context.yucai.positive.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(LucideIcons.creditCard,
              size: 18, color: context.yucai.positive),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('还款日提醒',
                    style: TextStyle(
                        fontSize: 13.5, fontWeight: FontWeight.w700)),
                const SizedBox(height: 3),
                Text.rich(
                  TextSpan(
                    style: TextStyle(
                        fontSize: 12.5,
                        height: 1.7,
                        color: context.yucai.muted,
                        fontFeatures: AppTypography.tabularFigures),
                    children: [
                      TextSpan(
                          text:
                              '还款日 ${a.creditRepaymentDay}日,$dueLabel · 上期剩余 '),
                      TextSpan(
                          text: _fmtSigned(b.remainingCents, a.currencyCode),
                          style: TextStyle(
                              color: context.yucai.accent,
                              fontWeight: FontWeight.w600)),
                      const TextSpan(text: ' 应还。首页提醒条/托盘/收件箱与还款对话框均以此数为准。'),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// F49 FR-4b(v12 原型):信用卡「现金分期」区块 —— 挂接本卡的并入型分期
  /// 每笔一摘要行(债权方 / muted「N 期 · 第 k 期 · 放款对应日出账」/
  /// 右侧「剩余 ¥X」+「下一期 ¥Y · M/D 并入账单」/ 行尾「查看债务 →」)
  /// + 尾注。数据源 [_cardInstallments](既有 debts 流);跳转照 _body
  /// 还款计划面板 onOpenDebt 先例(context.go('/debts/:id')——跨分支链接走 go,面包屑/shell 元数据随切;push 只叠页不切分支,e2e 走查实锤)。
  Widget _cashInstallmentPanel(Account a) {
    final plans = _cardInstallments;
    return DataCard(
      key: const ValueKey('cashInstallmentPanel'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('现金分期', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: AppSpacing.sm),
          for (var i = 0; i < plans.length; i++) ...[
            if (i > 0) Divider(height: 1, color: context.yucai.border),
            _cashInstallmentRow(a, plans[i]),
          ],
          const SizedBox(height: 10),
          Text(
            '分期期次自动并入本卡账单;债务记录与完整还款计划在债务页',
            style: TextStyle(fontSize: 11.5, color: context.yucai.muted),
          ),
        ],
      ),
    );
  }

  /// 单笔并入型分期摘要行(照 v12 .inst-row 结构:左主信息 / 右侧数字 /
  /// 行尾入口;行间细分隔线)。期次进度 N/k 取 [_scheduleOf] 全量期次,
  /// 下一期取 upcoming 首条(_loadRepaymentPlans 已按 paymentDate 升序)。
  Widget _cashInstallmentRow(
      Account a, ({Debt debt, List<PaymentEntry> upcoming}) plan) {
    final debt = plan.debt;
    final schedule = _scheduleOf(debt.id);
    final total = schedule.length;
    final paid = schedule.where((e) => e.paid).length;
    final parts = [
      // 期次进度:N = 全量期数,k = 已还期数 + 1(全还清时收敛到 N,
      // 空计划只剩出账口径尾注)。
      if (total > 0) ...['$total 期', '第 ${(paid + 1).clamp(1, total)} 期'],
      '放款对应日出账',
    ];
    final next = plan.upcoming.isEmpty ? null : plan.upcoming.first;
    final subStyle = TextStyle(
        fontSize: 11.5,
        color: context.yucai.muted,
        fontFeatures: AppTypography.tabularFigures);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        children: [
          // 左:债权方 + muted 期次进度。
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(debt.counterparty,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: context.yucai.fg)),
                const SizedBox(height: 3),
                Text(parts.join(' · '), style: subStyle),
              ],
            ),
          ),
          const SizedBox(width: 14),
          // 右:剩余(强调)+ 下一期(金额·日期·并入账单)。
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '剩余 ${_fmtSigned(debt.remainingPrincipalCents, a.currencyCode)}',
                style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: context.yucai.fg,
                    fontFeatures: AppTypography.tabularFigures),
              ),
              if (next != null) ...[
                const SizedBox(height: 3),
                Text(
                  '下一期 ${_fmtSigned(next.totalCents, a.currencyCode)}'
                  ' · ${next.paymentDate.month}/${next.paymentDate.day} 并入账单',
                  style: subStyle,
                ),
              ],
            ],
          ),
          const SizedBox(width: 12),
          // 行尾「查看债务 →」:区块唯一出口(完整计划/记账交互归债务页)。
          InkWell(
            key: ValueKey('cashInstOpenDebt-${debt.id}'),
            onTap: () => context.go('/debts/${debt.id}'),
            borderRadius: BorderRadius.circular(AppRadius.sm),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
              child: Text('查看债务 →',
                  style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: context.yucai.accent)),
            ),
          ),
        ],
      ),
    );
  }

  /// Final-review #4：是否显示「已绑定实名 · 银行直连」pill。仅银行类账户
  /// （savings/creditCard/fixedDeposit/loan）且 institution 非空 —— 模拟「银行直连」
  /// 的真实语义。goldFx/realEstate/otherAsset/otherLiability/investment 等非银行账户
  /// （现金/黄金/房产/手工）该文案误导，隐藏。
  bool _isBankLinked(Account a) {
    const bankCategories = {
      AccountCategory.savings,
      AccountCategory.creditCard,
      AccountCategory.fixedDeposit,
      AccountCategory.loan,
    };
    return bankCategories.contains(a.category) && a.institution.isNotEmpty;
  }

  /// hero-pick：右上角 pill「已绑定实名 · 银行直连」（对齐 OD .hero-pick）。
  /// r9 + padding 8/14 + shieldCheck 金色。F26:白底 8%/白描边 14%/白字 85%
  /// 白系豁免退役 → fg 8% 派生底 + border 语义描边 + fg 文本。
  Widget _heroPick() => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(9),
          color: context.yucai.fg.withValues(alpha: 0.08),
          border: Border.all(color: context.yucai.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              LucideIcons.shieldCheck,
              size: 15,
              color: context.yucai.accent,
            ),
            const SizedBox(width: 8),
            Text(
              '已绑定实名 · 银行直连',
              style: TextStyle(
                fontSize: 12.5,
                color: context.yucai.fg,
              ),
            ),
          ],
        ),
      );

  /// 按 account.category 映射类型 lucide icon（hero-badge 第1徽章前置图标）。
  IconData _categoryIcon(AccountCategory c) => switch (c) {
        AccountCategory.savings => LucideIcons.landmark,
        AccountCategory.fixedDeposit => LucideIcons.landmark,
        AccountCategory.creditCard => LucideIcons.creditCard,
        AccountCategory.investment => LucideIcons.trendingUp,
        AccountCategory.goldFx => LucideIcons.gem,
        AccountCategory.realEstate => LucideIcons.building2,
        AccountCategory.loan => LucideIcons.landmark,
        AccountCategory.otherAsset => LucideIcons.wallet,
        AccountCategory.otherLiability => LucideIcons.wallet,
        AccountCategory.storedValue => LucideIcons.gift,
      };

  /// hero-badge：第1金色实心（icon + 文字）；第2 ghost（半透明）。
  /// 对齐 OD .hero-badge（金底 #b08d57 18% + 金描边 32% + #e0bd84 字 + bank icon）
  /// 与 .hero-badge.ghost（白底 7% + 白描边 12% + 白字 70%）。F26:ghost 的白系
  /// 豁免退役 → fg 7% 派生底 + border 语义描边 + muted 文本。
  Widget _heroBadge(String label, {IconData? icon, bool ghost = false}) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: ghost
                ? context.yucai.border
                : context.yucai.accent.withValues(alpha: 0.32),
          ),
          color: ghost
              ? context.yucai.fg.withValues(alpha: 0.07)
              : context.yucai.accent.withValues(alpha: 0.18),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 13, color: context.yucai.accent),
              const SizedBox(width: 5),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.02,
                color: ghost ? context.yucai.muted : context.yucai.accent,
              ),
            ),
          ],
        ),
      );

  /// hero-fields：类型专属字段结构化网格（desktop 4 列 / mobile 2 列）。
  /// 替代原 _specificChips 的扁平 Chip Wrap。
  Widget _heroFields(Account a) {
    final fields = <(String, String)>[]; // (label, value)
    void add(String label, String? v) {
      if (v != null && v.isNotEmpty) fields.add((label, v));
    }

    void addNum(String label, int? cents) {
      if (cents != null && cents != 0) {
        fields.add((label, _fmt(cents, a.currencyCode)));
      }
    }

    void addRate(String label, double? r) {
      // 利率/收益率/折旧率统一 2 位小数。
      if (r != null) fields.add((label, '${r.toStringAsFixed(2)}%'));
    }

    void addDay(String label, int? d) {
      if (d != null) fields.add((label, '$d日'));
    }

    void addDate(String label, DateTime? d) {
      if (d != null) fields.add((label, _fmtDate(d)));
    }

    switch (a.category) {
      case AccountCategory.creditCard:
        addNum('额度', a.creditLimitCents == 0 ? null : a.creditLimitCents);
        addDay('账单日', a.creditBillingDay);
        addDay('还款日', a.creditRepaymentDay);
        addNum('年费', a.creditAnnualFeeCents);
      case AccountCategory.loan:
      case AccountCategory.otherLiability:
        // F35 扩展:otherLiability(个人待还款)同待遇。
        if (_linkedDebts.isNotEmpty) {
          final first2 = _linkedDebts.reduce((x, y) =>
              (x.nextPaymentDate ?? DateTime(9999))
                      .isBefore(y.nextPaymentDate ?? DateTime(9999))
                  ? x
                  : y);
          // F51 评审 S2:Σ原始/Σ剩余收敛到 derivedLoanFields(数值不变,
          // 来源唯一);剩余利息无派生函数同义值,保持本处 fold。
          final loanFields = derivedLoanFields(_linkedDebts, const {});
          addNum('原始本金', loanFields.totalPrincipalCents);
          addNum('剩余本金', loanFields.remainingPrincipalCents);
          addNum('剩余利息',
              _linkedDebts.fold<int>(0, (s, d) => s + d.unpaidInterestCents));
          addNum('月供', first2.nextPaymentAmountCents);
          if (first2.nextPaymentDate != null) {
            addDate('下次还款', first2.nextPaymentDate);
          }
        } else {
          addNum('原始本金', a.loanOriginalCents);
          addNum('剩余本金', a.loanRemainingCents);
          addNum('月供', a.loanMonthlyCents);
          addDate('下次还款', a.loanNextPaymentDate);
        }
      case AccountCategory.investment:
        // F51 FR-3:挂持仓 → 市值 = Σ持仓市值(派生,与 hero/账户页同源);
        // 未挂接读列(FR-4)。成本/收益率持仓侧无同义字段,保持列读
        // (spec:不造新数字)。
        addNum('市值', _derivedValueFor(a) ?? a.investMarketValueCents);
        addNum('成本', a.investCostCents);
        addRate('今年收益率', a.investReturnYtd);
      case AccountCategory.goldFx:
        add('品种', a.goldProductType.isEmpty ? null : a.goldProductType);
        if (a.goldQuantity != null) {
          // 黄金/外汇数量精度 3 位（克/盎司通常 2-3 位小数）。
          add('数量', a.goldQuantity!.toStringAsFixed(3));
        }
        addNum('买入价', a.goldBuyPriceCents);
        addNum('现价', a.goldCurrentPriceCents);
      case AccountCategory.realEstate:
        addNum('买入价', a.estatePurchasePriceCents);
        addNum('现估值', a.estateCurrentValueCents);
        addDate('买入日期', a.estatePurchaseDate);
        addRate('折旧率', a.estateDepreciationRate);
      case AccountCategory.fixedDeposit:
        addNum('本金', a.fixedPrincipalCents);
        addDate('起息日', a.fixedStartDate);
        addDate('到期日', a.fixedMaturityDate);
        if (a.fixedTermMonths != null) {
          add('期限', '${a.fixedTermMonths}月');
        }
      case AccountCategory.savings:
      case AccountCategory.otherAsset:
        // otherLiability 已由上方 loan 债务行分支覆盖(F35 扩展)。
        // 对齐 OD .hero-fields 储蓄分支 4 字段：
        // 年化利率 / 开户日期 / 账户类型 ·活期·定期 / 币种（code + 中文名）。
        addRate('年化利率', a.interestRate);
        addDate('开户日期', a.openingDate);
        final liquidity =
            a.category == AccountCategory.fixedDeposit ? '定期' : '活期';
        add('账户类型', '${a.category.label} · $liquidity');
        final cn = _currencyName(a.currencyCode);
        add('币种', cn.isEmpty ? a.currencyCode : '${a.currencyCode} $cn');
      case AccountCategory.storedValue:
        add('卡号尾号', a.cardNumberTail.isEmpty ? null : a.cardNumberTail);
        add('账户类型', '${a.category.label} · 充值即转账');
    }

    return Container(
      // OD .hero-fields：padding-top 22 + 顶部细分割线。F26:白透分隔线
      // (#1AFFFFFF)豁免退役 → border 语义令牌。
      padding: const EdgeInsets.only(top: 22),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: context.yucai.border, width: 1),
        ),
      ),
      child: LayoutBuilder(
        builder: (ctx, c) {
          // 断点用 viewport 宽（MediaQuery）对齐 OD @media 900，而非 content 宽
          //（content = viewport - sidebar 240，会偏移断点）。
          final isDesktop = MediaQuery.of(ctx).size.width > 900;
          return GridView.count(
            key: const ValueKey('heroFields'),
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisCount: isDesktop ? 4 : 2,
            // OD .hero-fields gap 18px。
            mainAxisSpacing: 18,
            crossAxisSpacing: 18,
            childAspectRatio: 2.6,
            // F82:每一格套一层登记处。
            children: [
              for (final f in fields)
                SelectionTrackerScope(child: _heroField(f.$1, f.$2)),
            ],
          );
        },
      ),
    );
  }

  /// hero-field：浅色 label + fg value 的单格(F26 白系文本已语义令牌化)。
  Widget _heroField(String label, String value) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              color: context.yucai.muted,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14,
              color: context.yucai.fg,
              fontWeight: FontWeight.w500,
              fontFeatures: AppTypography.tabularFigures,
            ),
          ),
        ],
      );

  /// quick-stats 4 卡：按 account.category 渲染类型专属 (label, value)。
  /// 储蓄/其他类用通用本月收支 4 卡；其余按现有类型专属字段（无积分/未出账
  /// 数据源的指标不显示）。summary 接 TransactionBloc 的 account-scoped
  /// MonthlySummary；交易数取已加载列表长度。
  Widget _statsRow(
      Account a, List<Transaction> txns, MonthlySummary? summary) {
    // F35 验收:loan 账户挂债时隐藏 stats 条——4 卡读账户静态贷款字段
    // (loanOriginalCents 等从未回填,恒 0),且标签与上方债务实时信息卡
    // 完全重合;已还比例已挪入信息卡债务行。
    if (a.category == AccountCategory.loan && _linkedDebts.isNotEmpty) {
      return const SizedBox.shrink();
    }
    final stats = _statsFor(a: a, txns: txns, summary: summary);
    // 4 卡按位置映射 colored icon square（OD .stat-ico 24×24 r6，icon ico-sm 15px）：
    //   card1 收入 → bg #e1efe8 + income-green LucideIcons.trendingUp
    //   card2 支出 → bg #f6e3e1 + expense-red LucideIcons.trendingDown
    //   card3 净流入 → bg #f3ebdd (accent-soft) + accent-gold LucideIcons.wallet
    //   card4 交易 → bg #e3ecf7 + #3b6fb0 blue LucideIcons.fileText
    // 全 account 类型共用同一 4 卡 icon set（按位置，不按 category）。
    // Lucide 线性 stroke 2px（最接近 OD 原型 inline SVG stroke 1.6px），取代
    // Task 14 的 Material 实心 icon。fileText 在 lucide 0.257 无 notebookText。
    // F4-P2:icon 方块软底由语义令牌 12% 派生(原 v1 硬软底 #E1EFE8/#F6E3E1/
    // #E3ECF7 为亮板专用,暗色下随令牌呈微亮底);蓝 #3B6FB0 → info 令牌
    // (同「中性信息」语义,暗色自动提亮)。
    final iconSpecs = <(Color, Color, IconData)>[
      (context.yucai.positive.withValues(alpha: 0.12),
          context.yucai.positive, LucideIcons.trendingUp),
      (context.yucai.negative.withValues(alpha: 0.12),
          context.yucai.negative, LucideIcons.trendingDown),
      (context.yucai.accentSoft, context.yucai.accent, LucideIcons.wallet),
      (context.yucai.info.withValues(alpha: 0.12),
          context.yucai.info, LucideIcons.fileText),
    ];
    // OD .stat-row：>900 4 列 / ≤900 2 列（gap 14）。
    final w = MediaQuery.of(context).size.width;
    final isTablet = w <= 900;
    return GridView.count(
      key: const ValueKey('statsRow'),
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      crossAxisCount: isTablet ? 2 : 4,
      mainAxisSpacing: 14,
      crossAxisSpacing: 14,
      // 固定卡高(mainAxisExtent):内容 = label Row(24) + 6 + val(24) + 4 + tag(16)
      // + DataCard padding(30) ≈ 104,留余量 116。原 childAspectRatio(isTablet?3.0:1.6)
      // 在窄屏算出卡高 55-79 < 内容 104,导致 stat 文本竖向溢出卡高度。
      mainAxisExtent: 116,
      children: [
        for (var i = 0; i < stats.length; i++)
          // F82:每一张卡套一层登记处。
          SelectionTrackerScope(
            child: DataCard(
              padding: const EdgeInsets.fromLTRB(17, 15, 17, 15),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      _StatIconSquare(
                        bg: iconSpecs[i].$1,
                        fg: iconSpecs[i].$2,
                        icon: iconSpecs[i].$3,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(stats[i].$1,
                            style: TextStyle(
                                color: context.yucai.muted, fontSize: 11)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  // v5 原型:上期剩余(应还)卡值 accent 强调(= 还款日应还,
                  // 原型 sum-strip 第二卡 mini-big accent);其余卡值默认 fg。
                  Text(
                    stats[i].$2,
                    style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                        color: (a.category == AccountCategory.creditCard &&
                                _statementBreakdown != null &&
                                stats[i].$1 == '上期剩余(应还)')
                            ? context.yucai.accent
                            : null),
                  ),
                  const SizedBox(height: 4),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                    decoration: BoxDecoration(
                      color: context.yucai.accentSoft,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text('实时',
                        style: TextStyle(
                          color: context.yucai.accent,
                          fontSize: 10,
                          fontWeight: FontWeight.w500,
                        )),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  /// 类型专属 4 卡 (label, value)。储蓄/其他类用通用本月收支；其余按现有字段。
  /// 仅用 Account 现有字段（无积分/未出账数据源的指标不显示）。
  List<(String, String)> _statsFor({
    required Account a,
    required List<Transaction> txns,
    required MonthlySummary? summary,
  }) {
    switch (a.category) {
      case AccountCategory.creditCard:
        final limit = a.creditLimitCents;
        // F50:已用 = 欠款 + 卡贷额度占用(银行口径:仅剩余本金 + 债级开关
        // 过滤 —— 复用 domain 纯函数,口径单一事实源;F58 改未出账口径:
        // 期表级过滤已出账期次)。数据源取 _debtPlans/_allSchedules:
        // 该管道已并入「subtype==card_loan 且 collectionAccountId==本卡」的
        // 挂卡卡贷(F48);纯函数内部再做 subtype/挂接/开关三重过滤,普通
        // 挂账户债(accountId 路径)不会误计。**display-only**:仅四卡显示
        // 口径,余额/hero/账单周期推导均不含占用。
        final occupation = cardLoanOccupationCents(
            _debtPlans.map((p) => p.debt).toList(), a.id, _schedulesByDebtId);
        final used =
            a.currentBalanceCents.abs() + occupation; // 欠款为负，取绝对值
        // v5 原型页面级对齐:breakdown 已算出 → 四卡换账单周期语义卡
        //(上期剩余(应还) = 还款日应还,accent 强调 —— 原型 sum-strip 第二卡;
        // 本期新增 = 未出账,第三卡)。未算出/未设账单日 → 回退额度四卡。
        final b = _statementBreakdown;
        if (b != null) {
          // 可用额度(而非静态信用额度):分期/消费入账即扣减,还款日还清恢复
          // —— 静态额度在信息卡字段里已有展示。可用 = limit − 已用(已用含
          // 卡贷占用,F50:再减占用,银行可用口径)。
          final avail = (limit - used).clamp(0, limit);
          return [
            ('可用额度', _fmtSigned(avail, a.currencyCode)),
            ('已用额度', _fmtSigned(used, a.currencyCode)),
            ('上期剩余(应还)', _fmtSigned(b.remainingCents, a.currencyCode)),
            ('本期新增(未出账)', _fmtSigned(b.cycleNewCents, a.currencyCode)),
          ];
        }
        // 回退额度四卡:可用同式 = limit − 已用(已用含卡贷占用)。
        final avail = (limit - used).clamp(0, limit);
        return [
          ('信用额度', _fmtSigned(limit, a.currencyCode)),
          ('已用额度', _fmtSigned(used, a.currencyCode)),
          ('可用额度', _fmtSigned(avail, a.currencyCode)),
          ('账单日', '${a.creditBillingDay ?? '-'}日'),
        ];
      case AccountCategory.loan:
        // 挂债贷款(卡贷/借入)静态字段全空(债务模块建户不写 loan_* 列),
        // 四卡与 hero 字段区/信息卡同口径:优先债务实时聚合;无挂债才回退
        // 静态字段。此前只读静态 → 挂债贷款四卡恒 ¥0.00(dev 反馈:统计不对)。
        if (_linkedDebts.isNotEmpty) {
          final first = _linkedDebts.reduce((x, y) =>
              (x.nextPaymentDate ?? DateTime(9999))
                      .isBefore(y.nextPaymentDate ?? DateTime(9999))
                  ? x
                  : y);
          // F51 评审 S2:Σ原始/Σ剩余收敛到 derivedLoanFields(数值不变,
          // 来源唯一)。
          final loanFields = derivedLoanFields(_linkedDebts, const {});
          final orig = loanFields.totalPrincipalCents;
          final remain = loanFields.remainingPrincipalCents;
          final repaidPct = orig > 0 ? ((orig - remain) / orig * 100) : 0.0;
          return [
            ('原始本金', _fmtSigned(orig, a.currencyCode)),
            ('剩余本金', _fmtSigned(remain, a.currencyCode)),
            ('月供', _fmtSigned(first.nextPaymentAmountCents, a.currencyCode)),
            ('已还比例', '${repaidPct.toStringAsFixed(1)}%'),
          ];
        }
        final orig = a.loanOriginalCents ?? 0;
        final remain = a.loanRemainingCents ?? 0;
        final repaidPct = orig > 0 ? ((orig - remain) / orig * 100) : 0.0;
        return [
          ('原始本金', _fmtSigned(orig, a.currencyCode)),
          ('剩余本金', _fmtSigned(remain, a.currencyCode)),
          ('月供', _fmtSigned(a.loanMonthlyCents ?? 0, a.currencyCode)),
          ('已还比例', '${repaidPct.toStringAsFixed(1)}%'),
        ];
      case AccountCategory.investment:
        return [
          // F51 FR-3:挂持仓 → 当前市值 = Σ持仓市值(派生);未挂接读列(FR-4)。
          ('当前市值',
              _fmtSigned(_derivedValueFor(a) ?? a.investMarketValueCents ?? 0,
                  a.currencyCode)),
          ('投入成本', _fmtSigned(a.investCostCents ?? 0, a.currencyCode)),
          ('今年收益率', '${(a.investReturnYtd ?? 0).toStringAsFixed(2)}%'),
          ('持仓交易数', '${txns.length}'),
        ];
      case AccountCategory.fixedDeposit:
        return [
          ('本金', _fmtSigned(a.fixedPrincipalCents ?? 0, a.currencyCode)),
          ('到期日', a.fixedMaturityDate == null
              ? '-'
              : _fmtDate(a.fixedMaturityDate!)),
          ('年化利率', '${(a.interestRate ?? 0).toStringAsFixed(2)}%'),
          ('$_scopeLabel收支', _fmtSigned(summary?.netCents ?? 0, a.currencyCode)),
        ];
      case AccountCategory.goldFx:
        final cur = a.goldCurrentPriceCents ?? 0;
        final buy = a.goldBuyPriceCents ?? 0;
        final pct = buy > 0 ? (cur - buy) / buy * 100 : 0.0;
        return [
          ('现值', _fmtSigned(
              (cur * (a.goldQuantity ?? 0)).toInt(), a.currencyCode)),
          ('买入价', _fmtSigned(buy, a.currencyCode)),
          ('涨幅', '${pct.toStringAsFixed(2)}%'),
          ('$_scopeLabel收支', _fmtSigned(summary?.netCents ?? 0, a.currencyCode)),
        ];
      case AccountCategory.realEstate:
        final cur = a.estateCurrentValueCents ?? 0;
        final buy = a.estatePurchasePriceCents ?? 0;
        final pct = buy > 0 ? (cur - buy) / buy * 100 : 0.0;
        return [
          ('现估值', _fmtSigned(cur, a.currencyCode)),
          ('买入价', _fmtSigned(buy, a.currencyCode)),
          ('增值率', '${pct.toStringAsFixed(2)}%'),
          ('$_scopeLabel收支', _fmtSigned(summary?.netCents ?? 0, a.currencyCode)),
        ];
      case AccountCategory.savings:
      case AccountCategory.otherAsset:
      case AccountCategory.otherLiability:
        return [
          ('$_scopeLabel收入', _fmtSigned(summary?.incomeCents ?? 0, a.currencyCode)),
          ('$_scopeLabel支出', _fmtSigned(summary?.expenseCents ?? 0, a.currencyCode)),
          ('$_scopeLabel净流入', _fmtSigned(summary?.netCents ?? 0, a.currencyCode)),
          // Issue ②: 交易数 must match the scope of the other three cards
          // (which are scope-scoped via the summary RPC). The txns list is
          // account-scoped (all recent), so filter it by the current scope:
          // DAY = today, MONTH = this month, YEAR = this year. Otherwise the
          // count was inconsistent (scope-scoped totals + all-recent count).
          ('$_scopeLabel交易', '${_txnCountInScope(txns)}'),
        ];
      case AccountCategory.storedValue:
        // v6 储值卡 sum-strip:本卡分录聚合(借=入卡:充值+赠送;贷=出卡:
        // 消费+转出)。充值/赠送的拆分依赖对端账户类型,流水面板后续迭代;
        // 四卡口径与原型一致:累计入卡/累计出卡/卡内余额/交易数。
        var debit = 0, credit = 0;
        for (final t in txns) {
          for (final e in t.entries) {
            if (e.accountId != a.id) continue;
            debit += e.debitCents;
            credit += e.creditCents;
          }
        }
        return [
          ('累计入卡(充值+赠送)', _fmtSigned(debit, a.currencyCode)),
          ('累计出卡(消费+转出)', _fmtSigned(credit, a.currencyCode)),
          ('卡内余额', _fmtSigned(a.currentBalanceCents, a.currencyCode)),
          ('交易数', '${txns.length}'),
        ];
    }
  }

  /// Counts the transactions in [txns] that fall within the current [_scope]
  /// (本日/本月/本年), based on each txn's calendar [Transaction.transactionDate]
  /// (local time). Used by the savings/other stat-card 4th tile so all four
  /// cards reflect the same period as the scope-scoped income/expense/net.
  int _txnCountInScope(List<Transaction> txns) {
    final now = DateTime.now();
    int inScope(Transaction t) {
      final d = t.transactionDate;
      switch (_scope) {
        case SummaryScope.day:
          return d.year == now.year &&
                  d.month == now.month &&
                  d.day == (_day ?? now.day)
              ? 1
              : 0;
        case SummaryScope.month:
          return d.year == now.year && d.month == now.month ? 1 : 0;
        case SummaryScope.year:
          return d.year == now.year ? 1 : 0;
      }
    }
    return txns.fold(0, (acc, t) => acc + inScope(t));
  }

  Widget _panel(String title, String hint) => DataCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: AppSpacing.md),
            Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(hint,
                    style: TextStyle(
                        color: context.yucai.muted, fontSize: 12)),
              ),
            ),
          ],
        ),
      );

  /// 近期交易 panel（F9 FR-2 升级为标准查询套件）：接 TransactionBloc 的
  /// account-scoped 分页列表（pageSize 100，第 N 页切片替换）。头部加
  /// 搜索框 + 排序控件（复用 F7 的 TxnSearchField/TxnSortControl —— 它们
  /// 依赖 transaction domain 的 TxnSortKey/TxnSortDir 类型，提升到 core 会
  /// 造成 core → 模块 domain 的反向依赖，故保持落点、跨模块 presentation
  /// import，与页内既有的 txn_category_icon/transaction_form_page 同模式）；
  /// 底部挂共享 PagerBar（单页隐藏，照 F7 _showPager 语义）。
  /// 空列表显示占位文案；行渲染仍是紧凑行（描述 + 金额，不用 TxnRow 宽表
  /// —— 该 panel 在窄列里，TxnRow 会溢出）。
  Widget _recentTxnPanel(TransactionState txnState, String currencyCode) {
    final txns = txnState is TransactionsLoaded
        ? txnState.transactions
        : (txnState is TransactionsLoadingMore
            ? txnState.transactions
            : const <Transaction>[]);
    final filter = _txnFilterOf(txnState);
    final pageIndex = txnState is TransactionsLoaded
        ? txnState.pageIndex
        : (txnState is TransactionsLoadingMore ? txnState.pageIndex : 0);
    final hasMore = txnState is TransactionsLoaded
        ? txnState.hasMore
        : (txnState is TransactionsLoadingMore ? txnState.hasMore : false);
    final loadingMore = txnState is TransactionsLoadingMore;
    // 单页（hasMore==false 且 pageIndex==0）整个分页条隐藏；翻页请求中
    // （loadingMore）保持显示 —— LoadingMore 态的 nextPageToken 是「正在取
    // 的页」token（prev 回第 1 页时为空 → hasMore 推出 false），不含 loading
    // 态会瞬闪隐藏，loading 双禁已防连点（照 F7 _showPager 语义逐位）。
    final showPager = hasMore || pageIndex > 0 || loadingMore;
    return DataCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('近期交易',
                  style: TextStyle(fontWeight: FontWeight.w600)),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('本页 ${txns.length} 笔',
                      style: TextStyle(
                          color: context.yucai.muted, fontSize: 12)),
                  const SizedBox(width: AppSpacing.md),
                  // 查看本账户本月交易 → 交易记录页(/transactions 在独立
                  // branch)。F81 FR-14/ADR-9:入口文案与点进去看到的内容一致
                  // (该账户加本月);带着进入意图 go —— 交易记录页之前打开过、
                  // 选了别的账户和范围的话,这次进入也会被替换(页面已挂载时
                  // 意图经 didUpdateWidget 送达)。
                  InkWell(
                    onTap: () => context.go('/transactions',
                        extra: txnEntryForAccountExtra(widget.id)),
                    child: Text('查看本账户本月交易',
                        style: TextStyle(
                            color: context.yucai.accent, fontSize: 12)),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          // F9 FR-2 轻量控件行：搜索（提交制 —— 回车/清除才触发重查，防逐键
          // 重载丢焦点）+ 排序四态。口径与交易列表页一致（复用 F7 widget）。
          Row(
            children: [
              Expanded(
                child: TxnSearchField(
                  value: filter.searchText ?? '',
                  onCommit: _onTxnSearchCommit,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              TxnSortControl(
                sortKey: filter.sortKey,
                sortDir: filter.sortDir,
                onChanged: _onTxnSortChanged,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          if (txns.isEmpty)
            Padding(
              padding: EdgeInsets.all(24),
              child: Center(
                child: Text('暂无交易',
                    style: TextStyle(color: context.yucai.muted, fontSize: 12)),
              ),
            )
          else
            for (final t in txns) _recentTxnRow(t, currencyCode),
          if (showPager) ...[
            const SizedBox(height: AppSpacing.sm),
            Center(
              // F9 FR-1 共享 PagerBar：翻页 = GoToTransactionsPageRequested
              //（filter 不变，bloc 内共享 PageCursorStack 换 token 重查切片）。
              child: PagerBar(
                pageIndex: pageIndex,
                hasMore: hasMore,
                loading: loadingMore,
                onPrev: _txnPrevPage,
                onNext: _txnNextPage,
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// 从 TransactionBloc 状态读回当前交易筛选（F9 单源真值；与
  /// transactions_page._filter 同口径）。非 list-bearing 状态（Initial /
  /// detail 系）回退本账户默认筛选 —— 日期降序、无搜索（NFR-2 首屏语义）。
  TxnFilterState _txnFilterOf(TransactionState s) => switch (s) {
        TransactionsLoaded s => s.filter,
        TransactionsLoadingMore s => s.filter,
        TransactionsLoading s => s.filter,
        TransactionsError s => s.filter,
        _ => TxnFilterState(accountId: widget.id),
      };

  /// 当前 bloc 状态的筛选（供控件受控值与筛选变化 handler 读取）。
  TxnFilterState _currentTxnFilter() =>
      _txnFilterOf(context.read<TransactionBloc>().state);

  /// F9 FR-2 搜索提交（回车/清除）：换 filter 重查 —— Load 事件即
  /// 「重置第 1 页」（bloc 清 PageCursorStack、pageIndex 归 0），照 F7 语义。
  void _onTxnSearchCommit(String v) {
    context.read<TransactionBloc>().add(LoadTransactionsRequested(
        filter: _currentTxnFilter()
            .copyWith(searchText: v.isEmpty ? null : v)));
  }

  /// F9 FR-3 排序四态切换：同样走 Load 事件（重置第 1 页）。
  void _onTxnSortChanged(TxnSortKey key, TxnSortDir dir) {
    context.read<TransactionBloc>().add(LoadTransactionsRequested(
        filter: _currentTxnFilter().copyWith(sortKey: key, sortDir: dir)));
  }

  /// F9 FR-2 翻页：filter 不变，仅换 pageToken（bloc 内共享 PageCursorStack
  /// 维护前进/回退游标，回第 1 页用栈内空串 token）。
  void _txnPrevPage() => context.read<TransactionBloc>()
      .add(const GoToTransactionsPageRequested(TxnPageDirection.prev));

  void _txnNextPage() => context.read<TransactionBloc>()
      .add(const GoToTransactionsPageRequested(TxnPageDirection.next));

  /// 近期交易行（Task 12 重写，对齐 OD .txn-row）：
  /// 分类 icon 圆角方块（income 绿/expense 红/transfer 灰）+ 名称（描述）+
  /// 副行（分类·账户）+ 金额（正绿/负红，mono tabular-nums）+ 日期时间
  /// （transactionTime → MM-dd HH:mm；null 回退 transactionDate → MM-dd）。
  ///
  /// entries 解析（复用 P0 txn_row 双账户逻辑）：
  ///   - 转账（2 条 entry 且两端都是 asset）：flavour=transfer，灰 icon，
  ///     副行 = 转出账户名 · 转入账户名。
  ///   - 非转账：asset 账户 = 资产账户名；对侧 income/expense 账户 = 分类。
  ///     副行 = `${分类账户 category.label} · ${资产账户名}`。
  Widget _recentTxnRow(Transaction t, String currencyCode) {
    // 底层计算单源(txn_view_calc,2026-10-26)。
    final flavour = txnFlavourOf(t, (id) => _accountsMap[id]);
    final amount = t.totalDebitCents;
    final cell = _resolveRecentTxnCell(t, flavour);
    // 分腿摘要(2026-10-26):还贷类交易副行尾拼「本金 x · 利息 y(· 贴息 z)」,
    // 与交易记录页同源(txnSplitOf 口径单源)。
    final split = txnSplitOf(t, (id) => _accountsMap[id]);
    final subLine = split == null
        ? cell.subLine
        : (cell.subLine.isEmpty
            ? txnSplitLabel(split, currencySymbol(currencyCode))
            : '$cell.subLine · ${txnSplitLabel(split, currencySymbol(currencyCode))}');

    // 日期时间：transactionTime 优先（MM-dd HH:mm），回退 transactionDate（MM-dd）。
    final dt = t.transactionTime;
    final dateLabel = dt != null
        ? '${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')} '
            '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}'
        : '${t.transactionDate.month.toString().padLeft(2, '0')}-${t.transactionDate.day.toString().padLeft(2, '0')}';

    // 金额符号：income 正（+）/ expense 负（-）/ transfer 不加号。
    final isNegative = amount < 0 || flavour == TxnFlavour.expense;
    final signedAmount = flavour == TxnFlavour.income
        ? amount.abs()
        : (flavour == TxnFlavour.expense ? -amount.abs() : amount);
    final amountColor = flavour == TxnFlavour.income
        ? context.yucai.positive
        : (flavour == TxnFlavour.expense ? context.yucai.negative : context.yucai.fg);

    // F82:列表里的一项,复制出来占一行。
    return CopyRow(
      child: InkWell(
        key: ValueKey('recentTxn-${t.id}'),
        onTap: () => context.go('/transactions/${t.id}'),
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
          children: [
            _TxnTypeIcon(flavour: flavour, categoryAccount: cell.categoryAccount),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: CopyCell(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      t.description.isEmpty ? '(无描述)' : t.description,
                      style: const TextStyle(fontSize: 13),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subLine,
                      style: TextStyle(
                          color: context.yucai.muted, fontSize: 11),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(dateLabel,
                        style: TextStyle(
                            color: context.yucai.muted, fontSize: 11)),
                  ],
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Text(
              isNegative
                  ? '-${_fmtSigned(signedAmount.abs(), currencyCode)}'
                  : (flavour == TxnFlavour.income
                      ? '+${_fmtSigned(signedAmount, currencyCode)}'
                      : _fmtSigned(signedAmount, currencyCode)),
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: amountColor,
                fontFeatures: AppTypography.tabularFigures,
              ),
            ),
          ],
        ),
        ),
      ),
    );
  }

  /// 推断 flavour（与 txn_row._inferFlavour 同语义：平衡 + 两条 entry → transfer）。
  /// 解析近期交易行的账户列内容:计算走 [txnAccountCellOf] 单源
  /// (2026-10-26),这里只做名称映射;副行口径保持「分类 · 资产账户」,
  /// 分类 = 对侧账户(otherAccount,任意类型)。
  _RecentTxnCell _resolveRecentTxnCell(Transaction t, TxnFlavour flavour) {
    String labelOf(String id) {
      final a = _accountsMap[id];
      if (a != null) return a.name;
      return id.length > 6 ? '#${id.substring(0, 6)}' : '#$id';
    }

    final c = txnAccountCellOf(t, (id) => _accountsMap[id]);
    if (c.isTransfer) {
      return _RecentTxnCell(
        subLine: '${labelOf(c.fromAccountId)} · ${labelOf(c.toAccountId)}',
        categoryAccount: null,
      );
    }
    final assetName = labelOf(c.primaryAccountId);
    final categoryLabel = c.categoryAccount?.name ?? '';
    return _RecentTxnCell(
      subLine: categoryLabel.isEmpty
          ? assetName
          : '$categoryLabel · $assetName',
      categoryAccount: c.categoryAccount,
    );
  }

  /// 周期切换 segmented control（日/月/年），对齐 OD 原型 `.period-tabs`。
  /// 容器 bg `#f7f6f2`（context.yucai.bg）+ 边框 `#e6e3dc`（context.yucai.border），
  /// active 段白底（context.yucai.surface）；inactive 段透明、灰字（context.yucai.muted）。
  /// active 段文字用 accent-press 金 `#98773f`（比 accent 更深，对齐 OD press 态）。
  /// 三段等宽，整组圆角 AppRadius.sm。
  Widget _periodSegmentedControl() {
    /// accent-press 金（OD 原型 active 段文字色，比 context.yucai.accent 更深）。
    final accentPress = context.yucai.accentDeep;
    const segments = [
      (SummaryScope.day, '日'),
      (SummaryScope.month, '月'),
      (SummaryScope.year, '年'),
    ];
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      decoration: BoxDecoration(
        color: context.yucai.bg,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        border: Border.all(color: context.yucai.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (scope, label) in segments)
            _periodSegment(scope, label, accentPress),
        ],
      ),
    );
  }

  /// 单个周期段。active 时白底 + 金字；inactive 时透明 + 灰字。点击切换 scope。
  Widget _periodSegment(
      SummaryScope scope, String label, Color activeColor) {
    final active = scope == _scope;
    return InkWell(
      onTap: () => _changeScope(scope),
      borderRadius: BorderRadius.circular(6),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: active ? context.yucai.surface : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: active ? FontWeight.w600 : FontWeight.w400,
            color: active ? activeColor : context.yucai.muted,
          ),
        ),
      ),
    );
  }

  /// 收支统计 panel：双色饼图 + 圆心净流入 + 图例（Task 13，对齐 OD .pie-wrap）。
  ///
  /// 双色饼图（取代 Task 8 按分类多色）：income 弧绿 + expense 弧红，
  /// 占比按 incomeCents/expenseCents 相对 (income+expense) 计算。圆心 overlay
  /// 显净流入（+¥X 正绿 / -¥X 负红）+「本X净流入」label（scope-aware via
  /// [_scopeLabel]）。图例 2 行：收入类 / 支出类（色点 + 金额 · 占比）。
  ///
  /// income+expense == 0 时改显占位「暂无收支」（避免除零 + 空弧）。
  Widget _summaryPanel(MonthlySummary? summary, String currencyCode) {
    final income = summary?.incomeCents ?? 0;
    final expense = summary?.expenseCents ?? 0;
    final net = summary?.netCents ?? 0;
    final total = income + expense;
    return DataCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('收支统计',
                  style: TextStyle(fontWeight: FontWeight.w600)),
              _periodSegmentedControl(),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          if (total == 0)
            Padding(
              padding: EdgeInsets.all(24),
              child: Center(
                child: Text('暂无收支',
                    style: TextStyle(color: context.yucai.muted, fontSize: 12)),
              ),
            )
          else ...[
            _pieChart(income, expense, net, currencyCode),
            const SizedBox(height: AppSpacing.md),
            _legendRow(
                label: '收入类',
                amountCents: income,
                total: total,
                isIncome: true,
                currencyCode: currencyCode),
            _legendRow(
                label: '支出类',
                amountCents: expense,
                total: total,
                isIncome: false,
                currencyCode: currencyCode),
          ],
        ],
      ),
    );
  }

  /// 双色饼图：CustomPaint(_DonutPainter) + 圆心 overlay 净流入 + scope label。
  /// 净流入正 → context.yucai.positive（绿）；负 → context.yucai.negative（红）。
  Widget _pieChart(
      int incomeCents, int expenseCents, int netCents, String currencyCode) {
    final netColor =
        netCents >= 0 ? context.yucai.positive : context.yucai.negative;
    // 净流入金额带符号：正 + / 负 -（_fmtSigned 已含负号；正号此处补）。
    final netLabel = netCents >= 0
        ? '+${_fmtSigned(netCents, currencyCode)}'
        : _fmtSigned(netCents, currencyCode);
    return Center(
      child: SizedBox(
        width: 128,
        height: 128,
        child: CustomPaint(
          painter: _DonutPainter(
              incomeCents: incomeCents,
              expenseCents: expenseCents,
              // 背景环 = surfaceAlt(暗色随卡面浅一档)。
              trackColor: context.yucai.surfaceAlt,
              incomeColor: context.yucai.positive,
              expenseColor: context.yucai.negative),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(netLabel,
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: netColor,
                        fontFeatures: AppTypography.tabularFigures)),
                Text('$_scopeLabel净流入',
                    style: TextStyle(
                        color: context.yucai.muted, fontSize: 10)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 图例行：色点 + 标签（收入类/支出类）+ 金额 · 占比%（对齐 OD .legend-row）。
  /// [isIncome] 决定色点颜色（收入绿 / 支出红）。
  Widget _legendRow({
    required String label,
    required int amountCents,
    required int total,
    required bool isIncome,
    required String currencyCode,
  }) {
    final pct = total > 0 ? (amountCents / total * 100) : 0.0;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Container(
            width: 9,
            height: 9,
            margin: const EdgeInsets.only(right: 8),
            decoration: BoxDecoration(
              color: isIncome ? context.yucai.positive : context.yucai.negative,
              borderRadius: BorderRadius.circular(3),
            ),
          ),
          Text(label,
              style: TextStyle(color: context.yucai.muted, fontSize: 12)),
          const Spacer(),
          Text(
              '${_fmtSigned(amountCents, currencyCode)} · ${pct.toStringAsFixed(0)}%',
              style: TextStyle(
                  color: context.yucai.muted,
                  fontSize: 12,
                  fontFeatures: AppTypography.tabularFigures)),
        ],
      ),
    );
  }

  // ───────────────────────── 操作 ─────────────────────────

  /// 记一笔：push TransactionFormPage，预选本账户（省去用户在表单里重挑）。
  /// 表单返回 true（提交成功）后刷新本账户的近期交易 + 月度统计
  ///（余额由 GetAccountRequested 同步刷新）。
  void _recordTxn() {
    Navigator.of(context)
        .push<bool>(MaterialPageRoute(
            builder: (_) => TransactionFormPage(
                  initialAccountId: widget.id,
                )))
        .then((ok) {
      if (ok == true && mounted) {
        AppToast.show(context, '交易已记录', type: ToastType.success);
        _refreshTxn();
        context.read<AccountBloc>().add(GetAccountRequested(widget.id));
      }
    });
  }

  /// 转账/还款/充值：信用卡 → 三方式还款对话框；储值卡 → 充值对话框
  /// (v6:转账+可选赠送两笔交易)；其余 → 转账表单（预选本账户转出）。
  void _transfer() {
    final st = context.read<AccountBloc>().state;
    final a = st is AccountDetailLoaded ? st.account : null;
    if (a != null && a.category == AccountCategory.creditCard) {
      _repay(a);
      return;
    }
    if (a != null && a.category == AccountCategory.storedValue) {
      _topup(a);
      return;
    }
    _transferForm();
  }

  /// 储值卡充值对话框(候选源同 _repay:详情态取不到列表 → 仓库拉取)。
  Future<void> _topup(Account card) async {
    final all = await _allAccountsOr(card);
    if (!mounted) return;
    await showStoredValueTopupDialog(context, card, all, onDone: () {
      if (mounted) {
        context.read<AccountBloc>().add(GetAccountRequested(widget.id));
        _refreshTxn();
      }
    });
  }

  /// 信用卡还款对话框。储蓄卡候选:详情页 bloc 状态是 AccountDetailLoaded
  /// (非列表态 AccountsLoaded,取不到全量列表)→ 经仓库拉取;失败/空回退
  /// 仅本卡(对话框自行降级提示,与旧行为一致)。
  Future<void> _repay(Account card) async {
    final all = await _allAccountsOr(card);
    if (!mounted) return;
    await showCreditCardRepayDialog(context, card, all,
        onDone: () {
          if (mounted) {
            context.read<AccountBloc>().add(GetAccountRequested(widget.id));
            _refreshTxn();
          }
        });
  }

  /// 全量账户列表(还款/充值对话框候选源);仓库失败或空 → [fallback]。
  Future<List<Account>> _allAccountsOr(Account fallback) async {
    try {
      final repo = getIt<AccountRepository>();
      final result = await repo.list();
      return result.fold((_) => [fallback],
          (l) => l.isEmpty ? [fallback] : l);
    } catch (_) {
      return [fallback];
    }
  }

  /// 转账表单：push TransactionFormPage 并直入转账 tab，预选本账户为转出账户。
  void _transferForm() {
    Navigator.of(context)
        .push<bool>(MaterialPageRoute(
            builder: (_) => TransactionFormPage(
                  initialAccountId: widget.id,
                  initialType: TxnType.transfer,
                )))
        .then((ok) {
      if (ok == true && mounted) {
        AppToast.show(context, '交易已记录', type: ToastType.success);
        _refreshTxn();
        context.read<AccountBloc>().add(GetAccountRequested(widget.id));
      }
    });
  }

  /// 重新拉取本账户的近期交易 + 收支统计。
  /// TransactionBloc 由路由层 provide（见 router.dart `/accounts/:id`）。
  /// Task 10：summary 现按当前 `_scope` / `_day` 发 LoadSummaryRequested，
  /// 切换周期粒度走同一入口。
  /// F9：list 重载保留当前搜索/排序（从 bloc 状态读回 filter；仍走 Load
  /// 事件 = 重置第 1 页，与 F7 语义一致）。
  void _refreshTxn() {
    final b = context.read<TransactionBloc>();
    final now = DateTime.now();
    b.add(LoadTransactionsRequested(filter: _currentTxnFilter()));
    b.add(LoadSummaryRequested(
      year: now.year,
      month: now.month,
      accountId: widget.id,
      scope: _scope,
      day: _scope == SummaryScope.day ? (_day ?? now.day) : null,
    ));
  }

  /// 切周期粒度（Task 10）。更新 `_scope`/`_day` 后重载 summary。
  /// DAY scope 时把 `_day` 钉到今天 day-of-month。
  /// 账单制贷款面板数据。**窗口方向 = 银行(e招贷)口径:账单日向前覆盖** ——
  /// D 日出账列示 (D, nextD] 内到期的期次,还款日前整单还(取证:2025-04-22
  /// 首笔还款 2,399.70 = 04-05 账单所列 04-28 期次;各月还款额
  /// 与向前窗口逐月精确吻合)。上期未结 = D 及更早的未还期次(欠账尾差)。
  ({DateTime d, DateTime prevD, DateTime nextD, DateTime nextNextD,
      DateTime? dueDate,
      List<({String debtId, String entryId, int totalCents})> unpaidItems,
      List<({DateTime date, int principal, int interest, int total, bool paid})> items,
      int billedTotal, int billedPrincipal, int billedInterest,
      int paidTotal, int unpaidTotal, int arrearsTotal,
      int nextTotal})? _loanBill(Account a) {
    final billDay = a.creditBillingDay;
    if (billDay == null || _allSchedules.isEmpty) return null;
    DateTime clamp(int y, int m, int d) =>
        CreditCardStatementDue.clampDay(y, m, d);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final thisBill = clamp(today.year, today.month, billDay);
    final d = thisBill.isAfter(today)
        ? clamp(today.year, today.month - 1, billDay)
        : thisBill;
    final prevD = clamp(d.year, d.month - 1, billDay);
    final nextD = clamp(d.year, d.month + 1, billDay);
    final nextNextD = clamp(d.year, d.month + 2, billDay);
    DateTime? due;
    final repayDay = a.creditRepaymentDay;
    if (repayDay != null) {
      due = clamp(d.year, d.month, repayDay);
      if (!due.isAfter(d)) due = clamp(d.year, d.month + 1, repayDay);
    }
    final unpaidItems = <({String debtId, String entryId, int totalCents})>[];
    // 逐期明细(银行账单列示:日期/本金/利息/合计)。
    final items = <({DateTime date, int principal, int interest, int total, bool paid})>[];
    var billedTotal = 0, paidTotal = 0, unpaidTotal = 0, arrearsTotal = 0;
    var billedPrincipal = 0, billedInterest = 0;
    var nextTotal = 0;
    for (final p in _allSchedules) {
      for (final e in p.all) {
        final day = DateTime(
            e.paymentDate.year, e.paymentDate.month, e.paymentDate.day);
        if (day.isAfter(d) && !day.isAfter(nextD)) {
          // 本期账单(向前窗口):D 出账列示的未来周期期次。
          billedTotal += e.totalCents;
          billedPrincipal += e.principalCents;
          billedInterest += e.interestCents;
          items.add((date: day, principal: e.principalCents,
              interest: e.interestCents, total: e.totalCents, paid: e.paid));
          if (e.paid) {
            paidTotal += e.totalCents;
          } else {
            unpaidTotal += e.totalCents;
            unpaidItems.add(
                (debtId: p.debtId, entryId: e.id, totalCents: e.totalCents));
          }
        } else if (!day.isAfter(d) && !e.paid) {
          // 上期未结:D 及更早的未还期次(欠账尾差,随本期一并还)。
          arrearsTotal += e.totalCents;
          unpaidItems.add(
              (debtId: p.debtId, entryId: e.id, totalCents: e.totalCents));
        } else if (day.isAfter(nextD) && !day.isAfter(nextNextD)) {
          nextTotal += e.totalCents;
        }
      }
    }
    items.sort((x, y) => x.date.compareTo(y.date));
    return (
      d: d,
      prevD: prevD,
      nextD: nextD,
      nextNextD: nextNextD,
      dueDate: due,
      unpaidItems: unpaidItems,
      items: items,
      billedTotal: billedTotal,
      billedPrincipal: billedPrincipal,
      billedInterest: billedInterest,
      paidTotal: paidTotal,
      unpaidTotal: unpaidTotal,
      arrearsTotal: arrearsTotal,
      nextTotal: nextTotal,
    );
  }

  /// 一键整单还款:选储蓄账户 → 单笔交易还清本期账单,批量标记期次已还。
  Future<void> _repayLoanBill(
      Account a,
      List<({String debtId, String entryId, int totalCents})> items,
      int total) async {
    final assets = _accountsMap.values
        .where((x) => x.accountType == AccountType.asset)
        .toList()
      ..sort((x, y) => x.name.compareTo(y.name));
    if (assets.isEmpty) {
      AppToast.show(context, '无储蓄账户可扣款', type: ToastType.warning);
      return;
    }
    String? from = assets.first.id;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dctx) => StatefulBuilder(
        builder: (dctx, setSt) => AlertDialog(
          title: const Text('账单还款'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('本期账单 ${_fmt(total, a.currencyCode)}(${items.length} 期)'
                  '${_loanBill(a)?.dueDate == null ? '' : ' · ${_fmtDate(_loanBill(a)!.dueDate!)}前'}'),
              const SizedBox(height: AppSpacing.md),
              DropdownButtonFormField<String>(
                initialValue: from,
                isExpanded: true,
                decoration: const InputDecoration(labelText: '还款账户'),
                items: [
                  for (final acc in assets)
                    DropdownMenuItem(value: acc.id, child: Text(acc.name)),
                ],
                onChanged: (v) => setSt(() => from = v),
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dctx, false),
                child: const Text('取消')),
            FilledButton(
              onPressed: () => Navigator.pop(dctx, true),
              child: const Text('还款'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || from == null || !mounted) return;
    final r = await getIt<DebtRepository>().repayBill(
      loanAccountId: a.id,
      items: [
        for (final it in items) (debtId: it.debtId, entryId: it.entryId),
      ],
      fromAccountId: from!,
      description: '账单还款 ${a.name}',
    );
    if (!mounted) return;
    r.fold(
      (f) => AppToast.show(context, f.displayMessage, type: ToastType.error),
      (_) {
        AppToast.show(context, '账单已还清 ${_fmt(total, a.currencyCode)}',
            type: ToastType.success);
        GetIt.instance<DataRefreshNotifier>().bump();
        setState(() {});
        context.read<AccountBloc>().add(GetAccountRequested(widget.id));
        _loadLinkedDebt();
        _loadRepaymentPlans();
      },
    );
  }

  /// 历史账单(近 [months] 期,不含本期):出账日/期数/本金/利息/合计/对应
  /// 还款(窗口内「账单还款」交易匹配;账单=推导视图,还款=真实流水)。
  List<({DateTime billDate, int count, int principal, int interest,
      int billed, DateTime? repayDate, int repaid})> _billHistory(
      Account a, List<Transaction> txns,
      {int months = 6}) {
    final billDay = a.creditBillingDay;
    if (billDay == null || _allSchedules.isEmpty) return const [];
    DateTime clamp(int y, int m, int d) =>
        CreditCardStatementDue.clampDay(y, m, d);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    var d0 = clamp(today.year, today.month, billDay);
    if (d0.isAfter(today)) d0 = clamp(today.year, today.month - 1, billDay);
    final repays = txns
        .where((t) => t.description.contains('账单还款'))
        .toList()
      ..sort((x, y) => x.transactionDate.compareTo(y.transactionDate));
    final out = <({DateTime billDate, int count, int principal, int interest,
        int billed, DateTime? repayDate, int repaid})>[];
    for (var k = 1; k <= months; k++) {
      final dThis = clamp(d0.year, d0.month - k, billDay);
      final dNext = clamp(d0.year, d0.month - k + 1, billDay);
      var count = 0, principal = 0, interest = 0, billed = 0;
      for (final p in _allSchedules) {
        for (final e in p.all) {
          final day = DateTime(
              e.paymentDate.year, e.paymentDate.month, e.paymentDate.day);
          if (day.isAfter(dThis) && !day.isAfter(dNext)) {
            count++;
            principal += e.principalCents;
            interest += e.interestCents;
            billed += e.totalCents;
          }
        }
      }
      if (count == 0) continue;
      Transaction? repay;
      for (final t in repays) {
        final td = DateTime(t.transactionDate.year, t.transactionDate.month,
            t.transactionDate.day);
        if (td.isAfter(dThis) && !td.isAfter(dNext)) repay = t;
      }
      var repaid = 0;
      for (final e in repay?.entries ?? const <TransactionEntry>[]) {
        if (e.accountId == a.id && e.debitCents > 0) repaid += e.debitCents;
      }
      out.add((billDate: dThis, count: count, principal: principal,
          interest: interest, billed: billed,
          repayDate: repay == null ? null : DateTime(
              repay.transactionDate.year, repay.transactionDate.month,
              repay.transactionDate.day),
          repaid: repaid));
    }
    return out;
  }

  Widget _billItemRow(
      DateTime date, int principal, int interest, int total, bool paid,
      String currencyCode) {
    final style = TextStyle(
        color: context.yucai.muted,
        fontSize: 12,
        fontFeatures: AppTypography.tabularFigures);
    return Padding(
      padding: const EdgeInsets.only(top: 5),
      child: Row(children: [
        Text('${date.month}月${date.day}日', style: style),
        const Spacer(),
        Text('本金 ${_fmt(principal, currencyCode)}', style: style),
        const SizedBox(width: 10),
        Text('利息 ${_fmt(interest, currencyCode)}', style: style),
        const SizedBox(width: 10),
        Text('${_fmt(total, currencyCode)}${paid ? ' ✓' : ''}',
            style: style.copyWith(
                color: paid ? context.yucai.positive : context.yucai.fg,
                fontWeight: FontWeight.w600)),
      ]),
    );
  }

  /// 账单制贷款面板:本期账单(向前窗口,银行口径,逐期明细)+ 上期未结 +
  /// 下期预计 + 一键还清 + 近几期历史账单(出账/明细汇总/对应还款)。
  Widget _loanBillPanel(Account a, List<Transaction> txns) {
    final b = _loanBill(a);
    if (b == null) return const SizedBox.shrink();
    final repayTotal = b.unpaidTotal + b.arrearsTotal;
    final settled = repayTotal == 0;
    final history = _billHistory(a, txns);
    return Container(
      key: const ValueKey('loanBillPanel'),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: context.yucai.surface,
        borderRadius: AppRadius.lgBorder,
        border: Border.all(color: context.yucai.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(LucideIcons.receipt, size: 15, color: context.yucai.accent),
            const SizedBox(width: 7),
            Text('本期账单',
                style: TextStyle(
                    color: context.yucai.muted,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8)),
            const Spacer(),
            Text('${a.creditBillingDay}日出账',
                style:
                    TextStyle(color: context.yucai.muted, fontSize: 12)),
          ]),
          const SizedBox(height: 10),
          Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
            Text(
              _fmt(b.billedTotal, a.currencyCode),
              style: TextStyle(
                  fontSize: 30,
                  fontWeight: FontWeight.w600,
                  fontFamily: AppTypography.displayFamily,
                  fontFamilyFallback: AppTypography.displayFallback,
                  color: b.billedTotal == 0 ? context.yucai.muted : context.yucai.fg),
            ),
            const SizedBox(width: 10),
            if (settled)
              Text('已还清', style: TextStyle(color: context.yucai.muted, fontSize: 13))
            else if (b.dueDate != null)
              Text('${_fmtDate(b.dueDate!)}前还清', style: TextStyle(color: context.yucai.negative, fontSize: 13)),
          ]),
          Text(
              '含本金 ${_fmt(b.billedPrincipal, a.currencyCode)} + 利息 ${_fmt(b.billedInterest, a.currencyCode)} · ${b.items.length} 期',
              style: TextStyle(color: context.yucai.muted, fontSize: 12)),
          if (b.paidTotal > 0) ...[
            const SizedBox(height: 4),
            Text.rich(TextSpan(children: [
              const TextSpan(text: '已还 '),
              TextSpan(
                  text: _fmt(b.paidTotal, a.currencyCode),
                  style: TextStyle(color: context.yucai.positive)),
              const TextSpan(text: ' · 剩余应还 '),
              TextSpan(
                  text: _fmt(b.unpaidTotal, a.currencyCode),
                  style: TextStyle(
                      color: b.unpaidTotal == 0
                          ? context.yucai.muted
                          : context.yucai.negative,
                      fontWeight: FontWeight.w600)),
            ]), style: TextStyle(color: context.yucai.muted, fontSize: 12)),
          ],
          if (b.arrearsTotal > 0) ...[
            const SizedBox(height: 4),
            Text.rich(TextSpan(children: [
              const TextSpan(text: '上期未结 '),
              TextSpan(
                  text: _fmt(b.arrearsTotal, a.currencyCode),
                  style: TextStyle(
                      color: context.yucai.negative,
                      fontWeight: FontWeight.w600)),
              const TextSpan(text: ' · 随本期一并还清'),
            ]), style: TextStyle(color: context.yucai.muted, fontSize: 12)),
          ],
          const SizedBox(height: 6),
          Text('下期预计(未出账)${_fmt(b.nextTotal, a.currencyCode)} · ${b.nextD.month}月${b.nextD.day}日出账',
              style: TextStyle(color: context.yucai.muted, fontSize: 12)),
          if (!settled) ...[
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: () => _repayLoanBill(a, b.unpaidItems, repayTotal),
              icon: const Icon(LucideIcons.check, size: 15),
              label: Text('一键还清 ${_fmt(repayTotal, a.currencyCode)}'),
            ),
          ],
          // 本期账单逐期明细(银行账单列示:日期/本金/利息/合计)。
          if (b.items.isNotEmpty) ...[
            const SizedBox(height: 12),
            Divider(height: 1, color: context.yucai.border),
            const SizedBox(height: 8),
            Text('账单明细',
                style: TextStyle(
                    color: context.yucai.muted,
                    fontSize: 12,
                    fontWeight: FontWeight.w700)),
            for (final it in b.items)
              _billItemRow(it.date, it.principal, it.interest, it.total,
                  it.paid, a.currencyCode),
          ],
          // 历史账单(近6期:出账/汇总/对应还款)。
          if (history.isNotEmpty) ...[
            const SizedBox(height: 12),
            Divider(height: 1, color: context.yucai.border),
            const SizedBox(height: 8),
            Text('历史账单',
                style: TextStyle(
                    color: context.yucai.muted,
                    fontSize: 12,
                    fontWeight: FontWeight.w700)),
            for (final h in history)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(children: [
                  Expanded(
                    child: Text(
                        '${h.billDate.month}月${h.billDate.day}日出账 · ${h.count}期 · 本金 ${_fmt(h.principal, a.currencyCode)} + 利息 ${_fmt(h.interest, a.currencyCode)}',
                        style: TextStyle(
                            color: context.yucai.muted,
                            fontSize: 12,
                            fontFeatures: AppTypography.tabularFigures)),
                  ),
                  if (h.repaid > 0)
                    Text(
                        '${h.repayDate?.month ?? ''}月${h.repayDate?.day ?? ''}日已还${h.repaid >= h.billed ? '✓' : ''}',
                        style: TextStyle(
                            color: context.yucai.positive,
                            fontSize: 12,
                            fontFeatures: AppTypography.tabularFigures)),
                ]),
              ),
          ],
        ],
      ),
    );
  }

  void _changeScope(SummaryScope next) {
    if (next == _scope) return;
    setState(() {
      _scope = next;
      _day = next == SummaryScope.day ? DateTime.now().day : null;
    });
    _refreshTxn();
  }

  void _edit(Account a) {
    Navigator.of(context)
        .push<bool>(
      MaterialPageRoute(
        builder: (_) => BlocProvider.value(
          value: context.read<AccountBloc>(),
          child: AccountFormPage(existing: a),
        ),
      ),
    )
        .then((ok) {
      if (ok == true && mounted) {
        AppToast.show(context, '账户已更新', type: ToastType.success);
        context.read<AccountBloc>().add(GetAccountRequested(widget.id));
      }
    });
  }

  void _copy(Account a) {
    Navigator.of(context)
        .push<bool>(
      MaterialPageRoute(
        builder: (_) => BlocProvider.value(
          value: context.read<AccountBloc>(),
          child: AccountFormPage(existing: a.copyWith(id: '', version: 0, name: '${a.name}（副本）')),
        ),
      ),
    )
        .then((ok) {
      if (ok == true && mounted) {
        AppToast.show(context, '账户已复制', type: ToastType.success);
      }
    });
  }

  /// 关闭账户：归档（status=archived）。补传值字段，避免 account_remote_ds 对
  /// 非可选标量（name/icon/color/institution/creditLimitCents）的无条件覆盖
  /// 清空 —— 同 accounts_page._confirmClose 的修复（Task 14 c930caf）。
  void _close(Account a) {
    showDialog<bool>(
      context: context,
      builder: (dctx) => AlertDialog(
        title: const Text('关闭账户'),
        content: Text('关闭「${a.name}」？关闭后账户归档，详情仍可查看。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dctx, false),
              child: const Text('取消')),
          TextButton(
              onPressed: () => Navigator.pop(dctx, true),
              child: const Text('关闭')),
        ],
      ),
    ).then((ok) {
      if (ok == true && mounted) {
        // 不直接 toast：dispatch 后 bloc 成功会发 LoadAccountsRequested →
        // AccountsLoaded（本页 BlocBuilder 不认此 state，会渲染空白）。
        // 改由下方 BlocListener 在 AccountsLoaded 时 toast + pop。
        setState(() {
          _closePending = true;
          _pendingSuccessMsg = '账户已关闭';
        });
        context.read<AccountBloc>().add(
              UpdateAccountRequested(
                UpdateAccountParams(
                  id: a.id,
                  version: a.version,
                  status: AccountStatus.archived,
                  // 保留现有值字段（防 remote_ds 无条件覆盖清空）。
                  name: a.name,
                  icon: a.icon,
                  color: a.color,
                  institution: a.institution,
                  creditLimitCents: a.creditLimitCents,
                  cardNumberTail: a.cardNumberTail,
                  notes: a.notes,
                  goldProductType: a.goldProductType,
                ),
              ),
            );
      }
    });
  }

  /// 重新激活账户：把归档账户恢复为 active（与 _close 对称）。
  /// 同 _close：补传值字段，防 remote_ds 对非可选标量无条件覆盖清空。
  void _reactivate(Account a) {
    // F63 FR-6:可逆操作直接做(确认弹窗退役;toast 由 BlocListener 承载)。
    if (!mounted) return;
    // 同 _close：由 BlocListener 在 AccountsLoaded 时 toast + pop。
    setState(() {
      _closePending = true;
      _pendingSuccessMsg = '账户已激活';
    });
    context.read<AccountBloc>().add(
          UpdateAccountRequested(
            UpdateAccountParams(
              id: a.id,
              version: a.version,
              status: AccountStatus.active,
              // 保留现有值字段（防 remote_ds 无条件覆盖清空）。
              name: a.name,
              icon: a.icon,
              color: a.color,
              institution: a.institution,
              creditLimitCents: a.creditLimitCents,
              cardNumberTail: a.cardNumberTail,
              notes: a.notes,
              goldProductType: a.goldProductType,
            ),
          ),
        );
  }

  void _delete(Account a) {
    showDialog<bool>(
      context: context,
      builder: (dctx) => AlertDialog(
        title: const Text('删除账户'),
        content: Text('删除「${a.name}」？此操作不可恢复。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dctx, false),
              child: const Text('取消')),
          TextButton(
              onPressed: () => Navigator.pop(dctx, true),
              child: const Text('删除')),
        ],
      ),
    ).then((ok) {
      if (ok == true && mounted) {
        // 同 _close：由 BlocListener 在 AccountsLoaded 时 toast + pop；
        // 删除被守卫拒绝（余额非零/被引用）时 AccountError 留在本页 toast
        // 原因 —— 此前 dispatch 后立即 pop，失败完全无反馈（dev 反馈：
        // 储蓄卡删不掉却看不到任何报错）。
        setState(() {
          _closePending = true;
          _pendingSuccessMsg = '账户已删除';
        });
        context.read<AccountBloc>().add(DeleteAccountRequested(a.id));
      }
    });
  }

  // ───────────────────────── 工具 ─────────────────────────

  String _fmt(int cents, String currencyCode) {
    final sign = cents < 0 ? '-' : '';
    final abs = cents.abs();
    final yuan = abs ~/ 100;
    final fen = (abs % 100).toString().padLeft(2, '0');
    return '$sign${currencySymbol(currencyCode)} $yuan.$fen';
  }

  /// 千分位 + 两位小数（与 SummaryCard 格式一致：¥1,234.56）。负数保留负号。
  String _fmtSigned(int cents, String currencyCode) {
    final sign = cents < 0 ? '-' : '';
    final abs = cents.abs();
    final yuan = abs ~/ 100;
    final frac = (abs % 100).toString().padLeft(2, '0');
    final yuanStr = _groupThousands(yuan);
    return '$sign${currencySymbol(currencyCode)}$yuanStr.$frac';
  }

  static String _groupThousands(int yuan) {
    final s = yuan.toString();
    final buf = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
      buf.write(s[i]);
    }
    return buf.toString();
  }

  String _fmtDate(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

/// 收支统计双色饼图 painter（Task 13，对齐 OD .pie-wrap）。
///
/// 仅两段弧（取代 Task 8 的按分类多色）：
///   - income 弧：[incomeColor]（context.yucai.positive），占比 = incomeCents/total。
///   - expense 弧：[expenseColor]（context.yucai.negative），占比 = expenseCents/total。
///
/// 12 点起顺时针先画 income 再画 expense。背景环 [trackColor]。total == 0 时仅画
/// 背景环（由调用方在 income+expense==0 时改为渲染占位，不走本 painter）。
///
/// F4-P2:CustomPainter 无 context,三色由调用方(_pieChart)从 context.yucai
/// 解析后经构造注入,暗色跟随主题(原 AppColors 静态量 = 亮色锁定)。
class _DonutPainter extends CustomPainter {
  _DonutPainter({
    required this.incomeCents,
    required this.expenseCents,
    required this.trackColor,
    required this.incomeColor,
    required this.expenseColor,
  });

  final int incomeCents;
  final int expenseCents;
  final Color trackColor;
  final Color incomeColor;
  final Color expenseColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2;
    const thickness = 16.0;
    // 背景环。
    canvas.drawCircle(
      center,
      radius - thickness / 2,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = thickness
        ..color = trackColor,
    );
    final total = incomeCents + expenseCents;
    if (total == 0) return;
    final rect =
        Rect.fromCircle(center: center, radius: radius - thickness / 2);
    // income 绿弧（12 点起）。
    final incomeSweep = (incomeCents / total) * 2 * pi;
    canvas.drawArc(
      rect,
      -pi / 2,
      incomeSweep,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = thickness
        ..color = incomeColor,
    );
    // expense 红弧（紧接 income 弧之后）。
    final expenseSweep = (expenseCents / total) * 2 * pi;
    canvas.drawArc(
      rect,
      -pi / 2 + incomeSweep,
      expenseSweep,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = thickness
        ..color = expenseColor,
    );
  }

  @override
  bool shouldRepaint(_DonutPainter old) =>
      old.incomeCents != incomeCents ||
      old.expenseCents != expenseCents ||
      old.trackColor != trackColor ||
      old.incomeColor != incomeColor ||
      old.expenseColor != expenseColor;
}

/// 近期交易行的账户列解析结果（_recentTxnRow 内部用）。
class _RecentTxnCell {
  const _RecentTxnCell({required this.subLine, this.categoryAccount});
  final String subLine;
  final Account? categoryAccount;
}

/// 分类 icon 圆角方块（income 绿 #2d8a6e / expense 红 #c4544d / transfer 灰
/// #8a8b8f）。OD .txn-cat 36×36 r10，白色 lucide 线性 icon（stroke ~1.7）。
///
/// icon 按「分类语义」而非方向箭头选（对齐 OD 近期交易行 income→coins /
/// expense→receipt / transfer→card）：
///   - income → coins（默认）；可按分类 name 细化：工资→banknote / 利息→percent。
///   - expense → receipt（默认）；按分类 name 细化：餐饮→utensils / 购物→shoppingBag
///     / 交通→car / 娱乐→gamepad / 医疗→heartPulse。
///   - transfer / compound → creditCard（保留 arrowLeftRight 兜底语义）。
class _TxnTypeIcon extends StatelessWidget {
  const _TxnTypeIcon({required this.flavour, this.categoryAccount});
  final TxnFlavour flavour;
  final Account? categoryAccount;

  @override
  Widget build(BuildContext context) {
    final bg = switch (flavour) {
      TxnFlavour.income => context.yucai.positive,
      TxnFlavour.expense => context.yucai.negative,
      TxnFlavour.transfer => context.yucai.muted,
      TxnFlavour.compound => context.yucai.muted,
    };
    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
      ),
      alignment: Alignment.center,
      // F27 FR-1② 豁免:icon 方块底为交易类目身份彩底(positive/negative/
      // muted 品类色,OD .txn-cat 白色线性 icon)—— 固定白双板可辨识。
      child: Icon(txnCategoryIcon(flavour, categoryAccount),
          size: 18, color: Colors.white),
    );
  }
}

/// stat 卡 colored icon square（OD .stat-ico 24×24 r6，icon ico-sm 15px）。
/// bg = 浅色品类色（收入 #e1efe8 / 支出 #f6e3e1 / 净流入 #f3ebdd / 交易 #e3ecf7），
/// fg = 同色系深色（用于 icon）。尺寸/圆角对齐原型，lucide 线性 icon。
class _StatIconSquare extends StatelessWidget {
  const _StatIconSquare({
    required this.bg,
    required this.fg,
    required this.icon,
  });
  final Color bg;
  final Color fg;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 24,
      height: 24,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      alignment: Alignment.center,
      child: Icon(icon, size: 15, color: fg),
    );
  }
}
