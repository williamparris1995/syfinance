import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:yucai_client/account/domain/account_presets.dart';
import 'package:yucai_client/account/domain/account_visibility.dart';
import 'package:yucai_client/account/domain/entities/account_entity.dart';
import 'package:yucai_client/account/domain/repositories/account_repository.dart';
import 'package:yucai_client/account/domain/value_objects.dart';
import 'package:yucai_client/account/presentation/bloc/account_bloc.dart';
import 'package:yucai_client/account/presentation/bloc/account_event.dart';
import 'package:yucai_client/account/presentation/bloc/account_state.dart';
import 'package:yucai_client/account/presentation/pages/account_form_page.dart';
import 'package:yucai_client/account/presentation/widgets/account_category_style.dart';
import 'package:yucai_client/account/presentation/widgets/credit_card_repay_dialog.dart';
import 'package:yucai_client/account/presentation/widgets/due_banner.dart';
import 'package:yucai_client/app/route_observer.dart';
import 'package:yucai_client/currency/domain/currency_convert.dart';
import 'package:yucai_client/currency/presentation/bloc/currency_bloc.dart';
import 'package:yucai_client/core/data_refresh.dart';
import 'package:yucai_client/core/di/injection.dart';
import 'package:yucai_client/core/notifications/due_candidate_provider.dart';
import 'package:yucai_client/core/notifications/due_target.dart';
import 'package:yucai_client/core/selection/copy_markers.dart';
import 'package:yucai_client/core/selection/page_text_selection.dart';
import 'package:yucai_client/core/selection/selection_tracker_scope.dart';
import 'package:yucai_client/core/selection/tracked_list_view.dart';
import 'package:yucai_client/debt/domain/debt_query.dart';
import 'package:yucai_client/debt/domain/entities/debt_entity.dart';
import 'package:yucai_client/debt/domain/repositories/debt_repository.dart';
import 'package:yucai_client/debt/domain/value_objects.dart';
import 'package:yucai_client/debt/domain/debt_query.dart'
    show cardLoanOccupationCents, derivedLoanFields, DebtNextPeriod;
import 'package:yucai_client/holding/domain/entities/holding_entity.dart';
import 'package:yucai_client/holding/domain/holding_query.dart'
    show derivedInvestFields;
import 'package:yucai_client/holding/domain/repositories/holding_repository.dart';
import 'package:yucai_client/core/theme/app_design.dart';
import 'package:yucai_client/core/widgets/search_field.dart';
import 'package:yucai_client/core/text/name_collation.dart';
import 'package:yucai_client/core/widgets/sort_control.dart';
import 'package:design_kit/design_kit.dart';
import 'package:yucai_client/core/widgets/app_toast.dart';
import 'package:yucai_client/transaction/presentation/pages/transaction_form_page.dart';
import 'package:yucai_client/core/widgets/error_retry_view.dart';

/// 账户管理列表页。对齐 OD 原型 CSS 1:1：
///  - design-output/accounts-responsive/tablet.html （desktop/tablet）
///  - design-output/accounts-responsive/mobile.html  （mobile 390）
///
/// 布局：汇总头（.sumcard/.summary）→ 水平滚动筛选 chips（.chips/.chip）
///       → 按类型分组的账户卡片（.group/.group-head/.grid/.card/.acc）。
///
/// 注意：本页内容渲染在 AppShell 内（侧栏 + topbar），原型中 .wrap/.pagerow/
/// body padding/.tabbar/status-bar 由 AppShell 承载或与本页无关，故不对齐。
class AccountsPage extends StatefulWidget {
  const AccountsPage({super.key});

  @override
  State<AccountsPage> createState() => _AccountsPageState();
}

/// 千分位 + 两位小数，前缀用 `currencySymbol(currencyCode)`。
/// 供总计/小计/状态卡等「单货币展示」场景复用（金额已是该货币口径）。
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

/// Card 主数字 + 总计/小计共用的「展示金额」(cents，原货币口径)。对齐 OD 原型
/// `numValue()`：各 category 取对应字段——investment→市值、gold→现价×数量、
/// realEstate→现估值、loan→剩余本金，其余→currentBalance。Card 显示与 fold
/// 统一用此值，避免「Card 显示现估值但小计用 balance(=0)不计入」的口径不一致。
///
/// F51 FR-3(design ADR-2):前置于各 category 分支的**派生估值闭包**——
/// 挂接 loan/invest 账户以债/持仓实时聚合为估值(账户列退为回退位,列值陈旧
/// 不得污染估值);闭包缺省或返回 null → 原列读逻辑逐分不变(FR-4 回归钉死)。
int _displayValueCents(Account a, {int? Function(Account)? derivedValueFor}) {
  // 派生优先:挂接账户估值 MUST 以派生值为准(FR-3);未挂接 null 短路。
  final derived = derivedValueFor?.call(a);
  if (derived != null) return derived;
  // 估值字段缺失（null/0）时回退 currentBalanceCents：例如武汉房产 currentBalance
  // =230万但 estateValue 未填，不能因估值缺失就把整笔资产踢出小计/总计。
  switch (a.category) {
    case AccountCategory.investment:
      final v = a.investMarketValueCents;
      return (v != null && v > 0) ? v : a.currentBalanceCents;
    case AccountCategory.goldFx:
      final cur = a.goldCurrentPriceCents;
      final qty = a.goldQuantity;
      return (cur != null && qty != null && cur > 0)
          ? (cur * qty).toInt()
          : a.currentBalanceCents;
    case AccountCategory.realEstate:
      final v = a.estateCurrentValueCents;
      return (v != null && v > 0) ? v : a.currentBalanceCents;
    case AccountCategory.fixedDeposit:
      final v = a.fixedPrincipalCents;
      return (v != null && v > 0) ? v : a.currentBalanceCents;
    case AccountCategory.loan:
      final v = a.loanRemainingCents;
      return (v != null && v != 0) ? v : a.currentBalanceCents;
    case AccountCategory.creditCard:
    case AccountCategory.savings:
    case AccountCategory.otherAsset:
    case AccountCategory.otherLiability:
    case AccountCategory.storedValue:
      return a.currentBalanceCents;
  }
}

/// 账户关联债务的聚合视图(贷款卡「原始/月供/下次/剩余」的数据源;
/// 一户关联多笔时:剩余/原始 = 合计,月供 = Σ 各债下一期,下次 = 最早
/// 到期日 —— 经 [derivedLoanFields] 统一口径,F51 评审 S1/S2)。
class AccountDebtInfo {
  const AccountDebtInfo({
    required this.remainingCents,
    required this.totalCents,
    required this.perPeriodCents,
    required this.nextPaymentDate,
    required this.count,
  });

  final int remainingCents; // Σ 剩余应还(本息口径:本金 + 未还利息)
  final int totalCents; // Σ 总本金
  final int? perPeriodCents; // Σ 各债下一期应还;全无期表 → null(显空态)
  final DateTime? nextPaymentDate; // 最早到期债务的下次还款日(全无 → null)
  final int count; // 关联债务笔数
}

/// 分组小计里逐账户的那一项(分,账户原货币):负债类先看派生估值,再看债务聚合,
/// 都没有走余额;其余账户走 [_displayValueCents]。和卡面主数字同源,只有两处存量
/// 边界不一样(F83 评审核过):没挂债的贷款账户,卡面写 loanRemainingCents、这里
/// 取余额;记在债务聚合表里的资产账户,卡面写聚合的剩余应还、这里不看它。
///
/// F83:从分组小计的 fold 里原样抽出来(小计的结果不变)—— 小计和余额排序
/// ([_AccountsPageState._balanceOf])从此用同一个式子。
int _cardValueCents(
  Account a, {
  required AccountDebtInfo? Function(Account) debtInfoFor,
  int? Function(Account)? derivedValueFor,
}) =>
    a.accountType == AccountType.liability
        ? (derivedValueFor?.call(a) ??
            debtInfoFor(a)?.remainingCents ??
            a.currentBalanceCents)
        : _displayValueCents(a, derivedValueFor: derivedValueFor);

/// F83:账户页的排序项,声明顺序就是菜单顺序(design ADR-3)。
enum _AccountSort {
  balanceDesc('余额降序'),
  balanceAsc('余额升序'),
  nameDesc('名称降序'),
  nameAsc('名称升序');
  const _AccountSort(this.label);
  final String label;
}

class _AccountsPageState extends State<AccountsPage> with RouteAware {
  /// null = 全部。
  AccountCategory? _filter;
  bool _showArchived = false; // 归档账户默认隐藏，勾选「含已归档」时显示
  /// F9 FR-5 提交制搜索词('' = 无)。匹配口径:name contains 忽略大小写
  /// (备注/notes 不搜 —— LLD 保守口径)。**选页面层过滤而非 DS searchText
  /// 参数**:账户量级小(个位数~几十),本页 _filter/_showArchived 已是前端
  /// 筛选管道,搜索进同管道实现最简 —— DS/repo/bloc 契约零改动(NFR-1)。
  String _search = '';
  /// F83:选中的排序,null = 默认顺序(按类别分组渲染,走原来的代码)。页面
  /// 自己的状态,和搜索、筛选一起留着(FR-6);页面重新建立时回到默认。
  _AccountSort? _sort;
  /// 正在执行写操作的账户 id 集合（删除 / 关闭等），支持多操作并发追踪。
  final _pendingIds = <String>{};

  // 跨 branch 刷新:交易记/改/删(表单页/详情页 bump DataRefreshNotifier)后
  // 本页驻留在 IndexedStack 分支里,RouteAware 只覆盖本分支内 pop → 需全局
  // 通知器补位(照 home_page _onDataRefresh 同款)。与 didPopNext 在本分支内
  // pop 时可能双双触发 → 两次 LoadAccountsRequested,事件队列串行,后者覆盖
  // 前者,无正确性问题。
  late final DataRefreshNotifier _dataRefresh = getIt<DataRefreshNotifier>();

  /// 借入债务(负债口径源):总负债/净资产对债务账户改用「剩余未还本金」
  /// 合成,而非负债账户余额 —— 账户余额不可靠(借入创建 server 不入账、
  /// guest 不选到账账户也不入账),与 networth 的 DebtSource 口径对齐。
  List<Debt> _debts = const [];

  /// F58:挂卡卡贷的期表(debtId → 全量期次)—— 占用/分期徽标的「未出账
  /// 口径」数据源(cardLoanOccupationCents/cardInstallmentSummary 只计
  /// unpaid 且 paymentDate > now 的期次,银行分期剩余不含已出账期次)。
  /// _loadDebts 随 debts 一并拉取;单债失败静默跳过(缺项 = 计 0)。
  Map<String, List<PaymentEntry>> _cardLoanSchedules = const {};

  /// 全量持仓(F51 FR-3,invest 估值派生源):拉取/生命周期照 [_debts] 既有
  /// 模式 —— initState/didPopNext/DataRefresh 三入口;经 getIt 直取
  /// HoldingRepository(binding/bound_mirror 同款跨模块消费先例)。失败/
  /// 未注册(测试 harness)静默保持空 → 派生闭包返 null,回退账户列口径。
  List<Holding> _holdings = const [];

  /// accountId → 账户关联债务聚合信息(剩余/原始/月供/下次)。
  Map<String, AccountDebtInfo> _debtInfoByAccount = {};

  // ── 到期聚合条(2026-09 常显提醒 FR-1/2/3/7):读侧候选订阅 ──
  // 候选来源 = bootstrap(T5)装配的共享 [DueCandidateProvider] 广播流
  // (banner/托盘行/收件箱三消费方共此一流,NFR-1 候选零新源);本页只订阅
  // 不启动/不销毁(生命周期归装配方)。未注册(测试/装配前)→ 不订阅不
  // 显示,fail-safe 照 app_shell 的 isRegistered 守卫先例。
  StreamSubscription<List<DueCandidateView>>? _dueSub;
  List<DueCandidateView> _dueCandidates = const [];

  void _subscribeDueCandidates() {
    if (!getIt.isRegistered<DueCandidateProvider>()) return;
    final provider = getIt<DueCandidateProvider>();
    _dueCandidates = provider.latest; // 首帧同步取值(启动初始值已发)。
    _dueSub = provider.stream.listen((views) {
      if (mounted) setState(() => _dueCandidates = views);
    });
  }

  /// 聚合条信用卡条目直达(FR-3):按 accountId 从本页账户列表查对象,唤起
  /// 还款对话框(照本页 _repayOrTransfer 既有链路);还款落账后 accounts/
  /// transactions watch 触发候选流刷新,欠款清零的候选自动从聚合条消失
  /// (FR-6/NFR-1,候选消失语义由共享管线裁决,本页不另判)。
  Future<void> _openRepayFromBanner(AccountTarget target) async {
    final st = context.read<AccountBloc>().state;
    final all = st is AccountsLoaded ? st.accounts : const <Account>[];
    final card = all.where((a) => a.id == target.accountId).firstOrNull;
    if (card == null) return; // 账户不在列表(已删/未加载)→ 静默不动作。
    await showCreditCardRepayDialog(context, card, all, onDone: () {
      if (mounted) {
        context.read<AccountBloc>().add(LoadAccountsRequested());
      }
    });
  }

  Future<void> _loadDebts() async {
    try {
      final r = await getIt<DebtRepository>().list();
      // fold 闭包不能 async(F58 期表拉取要 await),先经 fold 提取 nullable
      // 列表(失败 → null,保持旧 state,与原语义一致)。
      List<Debt>? loaded;
      r.fold((_) {}, (list) => loaded = list);
      final list = loaded;
      if (list == null || !mounted) return;
      {
        final borrowedIn =
            list.where((d) => d.type == DebtType.borrowedIn).toList();
        final byAccount = <String, List<Debt>>{};
        for (final d in borrowedIn) {
          byAccount.putIfAbsent(d.accountId, () => []).add(d);
        }
        AccountDebtInfo infoOf(List<Debt> ds) {
          // F51 评审 S1/S2:Σ 收敛到 derivedLoanFields 唯一口径(与表单/
          // 详情同源)。投影 map 从债实体的下一期字段构造 —— 该字段由
          // DebtLocalDataSource._toEntity 经 debtNextPeriod 派生,值同源,
          // 免去逐债 get 期表。无期表债(nextPaymentDate == null)不入 map
          // → 月供计 0、日期不参与(纯函数语义)。
          final nextByDebtId = <String, DebtNextPeriod>{
            for (final d in ds)
              if (d.nextPaymentDate != null)
                d.id: DebtNextPeriod(
                    totalCents: d.nextPaymentAmountCents,
                    date: d.nextPaymentDate!),
          };
          final f = derivedLoanFields(ds, nextByDebtId);
          // 剩余保持「本息」手算:Σ(本金 + 未还利息)与
          // derivedLoanFields.remainingPrincipalCents(Σ纯本金)是两套
          // 口径 —— 本息口径由分组小计/总负债(债源)共用并被读侧测试
          // 钉死,不与派生函数合并(避免口径漂移)。
          final remaining = ds.fold<int>(
              0, (s, d) => s + d.remainingPrincipalCents + d.unpaidInterestCents);
          return AccountDebtInfo(
            remainingCents: remaining,
            totalCents: f.totalPrincipalCents,
            // 月供 = Σ 各债下一期(全无期表 → null,卡面显空态 '-',
            // 不再取「最早到期那笔」单债值)。
            perPeriodCents: f.nextPaymentCents,
            nextPaymentDate: f.nextPaymentDate,
            count: ds.length,
          );
        }

        // F58:占用/徽标改未出账口径,先取挂卡卡贷期表再落 state。
        final cardSchedules = await _cardLoanSchedulesOf(borrowedIn);
        if (!mounted) return;
        setState(() {
          _debts = borrowedIn;
          _cardLoanSchedules = cardSchedules;
          _debtInfoByAccount = {
            for (final e in byAccount.entries) e.key: infoOf(e.value)
          };
        });
      }
    } catch (_) {
      // 静默降级:取不到债务时退回账户余额口径(与旧行为一致)。
    }
  }

  /// 账户的债务信息覆盖:账户被任一借入债务关联 → 返回聚合信息;
  /// 未关联 → null(回退账户余额口径)。**不限贷款类别** —— 个人待还款等
  /// 其他负债账户同样适用。
  AccountDebtInfo? _debtInfoFor(Account a) => _debtInfoByAccount[a.id];

  /// F58:取挂卡卡贷(collectionAccountId 非空的 card_loan 借入债)的
  /// 全量期表,供 cardLoanOccupationCents / cardInstallmentSummary 的
  /// 未出账口径(只计 unpaid 且 paymentDate > now 的期次)。单债失败
  /// 静默跳过(缺项 = 该债计 0,与 _loadDebts 静默降级同款)。
  Future<Map<String, List<PaymentEntry>>> _cardLoanSchedulesOf(
      List<Debt> borrowedIn) async {
    final out = <String, List<PaymentEntry>>{};
    for (final d in borrowedIn) {
      if (d.subtype != DebtSubtypes.cardLoan) continue;
      final card = d.collectionAccountId;
      if (card == null || card.isEmpty) continue;
      try {
        final det = await getIt<DebtRepository>().get(d.id);
        det.fold((_) {}, (detail) => out[d.id] = detail.schedule);
      } catch (_) {
        // 静默降级:取不到期表的债不计占用(下轮刷新重试)。
      }
    }
    return out;
  }

  /// 全量持仓拉取(F51 FR-3,照 _loadDebts 模式):一次性 list,失败静默
  /// 降级 —— 取不到持仓时 invest 派生闭包返 null,回退账户列口径。
  Future<void> _loadHoldings() async {
    try {
      final r = await getIt<HoldingRepository>().listHoldings();
      r.fold((_) {}, (list) {
        if (mounted) setState(() => _holdings = list);
      });
    } catch (_) {
      // 静默降级(与 _loadDebts 一致)。
    }
  }

  /// F51 FR-3:挂接账户的派生估值(ADR-2,occupationFor 同构的注入闭包)。
  /// - loan ∧ 挂接借入债 → Σ债剩余本金([derivedLoanFields] 唯一口径,
  ///   与表单/详情 hero 逐分一致);
  /// - investment ∧ 挂接持仓 → Σ持仓市值([derivedInvestFields],市值取
  ///   DS 投影 marketValueCents,live 价优先);
  /// - 其余类别/未挂接 → null(调用方回退既有列读逻辑,FR-4)。
  /// **display-only**:只进估值/聚合读侧,不写任何账户列/聚合落库路径。
  int? _derivedValueFor(Account a) {
    if (a.category == AccountCategory.loan) {
      final attached = _debts
          .where((d) => d.accountId == a.id)
          .toList(growable: false);
      if (attached.isEmpty) return null;
      return derivedLoanFields(attached, const {}).remainingPrincipalCents;
    }
    if (a.category == AccountCategory.investment) {
      final attached = _holdings
          .where((h) => h.accountId == a.id)
          .toList(growable: false);
      if (attached.isEmpty) return null;
      return derivedInvestFields(attached).totalMarketValueCents;
    }
    return null;
  }

  /// F49 FR-4a:信用卡卡面分期徽标数据 —— [cardInstallmentSummary] 归集
  /// 挂接本卡的并入型分期(笔数+未出账剩余本金,F58 口径)。数据通道 =
  /// **全量** [_debts] 流 + [_cardLoanSchedules] 期表(T4 列表过滤只作用
  /// 于账户行,不滤 debts)—— 载体户被滤后,其分期摘要仍在挂接卡上可见
  /// (spec FR-4 卡面摘要语义)。
  ({int count, int remainingCents}) _installmentSummaryFor(Account a) =>
      cardInstallmentSummary(_debts, a.id, _cardLoanSchedules);

  @override
  void initState() {
    super.initState();
    context.read<AccountBloc>().add(LoadAccountsRequested());
    _dataRefresh.addListener(_onDataRefresh);
    _loadDebts();
    _loadHoldings();
    _subscribeDueCandidates();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 订阅 accounts branch 专用观察者：从详情页 pop 回来时 didPopNext 触发，
    // 重新拉列表——详情页用独立 AccountBloc，编辑只刷新它自己的 bloc，列表
    // 不会自动更新。(修复:此前订阅顶层 routeObserver,但 go_router 只把
    // GoRouter.observers 给根 Navigator,accounts 分支无观察者 → didPopNext
    // 从未触发;详见 route_observer.dart 头注释。)
    accountsRouteObserver.subscribe(this, ModalRoute.of(context)! as PageRoute);
  }

  @override
  void dispose() {
    accountsRouteObserver.unsubscribe(this);
    _dataRefresh.removeListener(_onDataRefresh);
    _dueSub?.cancel();
    super.dispose();
  }

  @override
  void didPopNext() {
    // 从详情/编辑返回：账户数据可能已变（编辑估值、记交易等），重新拉取。
    if (mounted) {
      context.read<AccountBloc>().add(LoadAccountsRequested());
      _loadDebts();
      _loadHoldings();
    }
  }

  void _onDataRefresh() {
    if (!mounted) return;
    context.read<AccountBloc>().add(LoadAccountsRequested());
    _loadDebts();
    _loadHoldings();
  }

  String _formatCents(int cents, String currencyCode) {
    final sign = cents < 0 ? '-' : '';
    final abs = cents.abs();
    final yuan = abs ~/ 100;
    final fen = (abs % 100).toString().padLeft(2, '0');
    return '$sign${currencySymbol(currencyCode)}${_groupThousands(yuan)}.$fen';
  }

  String _groupThousands(int n) {
    final s = n.toString();
    final buf = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
      buf.write(s[i]);
    }
    return buf.toString();
  }

  /// F63 FR-1:错误且无背景数据的文案(分治门);非错误态返回 null。
  String? _lastError(AccountState state) =>
      state is AccountError && state.accounts.isEmpty ? state.message : null;

  List<Account> _accountsOf(AccountState state) {
    if (state is AccountsLoaded) return state.accounts;
    if (state is AccountError) {
      // F63 FR-1 错误/空态分治:有背景(降级渲染)回落背景;无背景走错误
      // 态(可重试)—— 原口径错误+空列表渲染「还没有账户」空态,误导。
      return state.accounts;
    }
    if (state is AccountFormSubmitting) return state.accounts;
    return const [];
  }

  Future<void> _confirmDelete(Account account) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除账户'),
        content: Text('确定删除「${account.name}」吗？此操作不可撤销。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('删除')),
        ],
      ),
    );
    if (ok == true && mounted) {
      setState(() => _pendingIds.add(account.id));
      context.read<AccountBloc>().add(DeleteAccountRequested(account.id));
    }
  }

  /// 建户表单打开(创建路径)。
  ///
  /// F52 FR-2/FR-3:六项菜单的落点 —— 参数形态走**构造参数直传**(design LLD
  /// 两案之对象直传,照本页 `_openEditForm(existing: a)` 既有先例;表单页
  /// 本就不经 router 路由,无 `/accounts/new` 路由可挂参):
  ///  - [preset] 非 null:预设项(花呗等),表单预填类别/名称/机构(日期);
  ///  - [preselectCreditCard]:普通信用卡项,仅预选类别;
  ///  - 两参缺省(「全部自定义…」)= 现状无参路径,**逐位一致**(FR-2 回归)。
  Future<void> _openCreateForm(
      {AccountPreset? preset, bool preselectCreditCard = false}) async {
    final created = await Navigator.of(context).push<bool>(
          MaterialPageRoute(
            builder: (_) => BlocProvider.value(
              value: context.read<AccountBloc>(),
              child: AccountFormPage(
                preset: preset,
                preselectCreditCard: preselectCreditCard,
              ),
            ),
          ),
        ) ??
        false;
    if (created && mounted) {
      AppToast.show(context, '账户创建成功');
    }
  }

  /// F52 FR-2:六项菜单选中分发(菜单项语义 → 表单参数)。
  void _onCreateSelected(_CreateSelection sel) {
    if (sel.preset != null) {
      _openCreateForm(preset: sel.preset);
    } else if (sel.creditCard) {
      _openCreateForm(preselectCreditCard: true);
    } else {
      _openCreateForm(); // 「全部自定义…」= 现状无参路径
    }
  }

  /// 编辑：预填现有账户，提交后触发更新。
  void _openEditForm(Account a) {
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
        AppToast.show(context, '账户已更新');
      }
    });
  }

  /// 复制：清空 id/version，以原账户为 seed 走创建流程。
  void _openCopyForm(Account a) {
    Navigator.of(context)
        .push<bool>(
      MaterialPageRoute(
        builder: (_) => BlocProvider.value(
          value: context.read<AccountBloc>(),
          child: AccountFormPage(
            existing:
                a.copyWith(id: '', version: 0, name: '${a.name}（副本）'),
          ),
        ),
      ),
    )
        .then((ok) {
      if (ok == true && mounted) {
        AppToast.show(context, '账户已复制');
      }
    });
  }

  /// 关闭账户：归档（status=archived），账户仍可见但停止参与活跃统计。
  void _confirmClose(Account a) {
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
        setState(() => _pendingIds.add(a.id));
        context.read<AccountBloc>().add(UpdateAccountRequested(
              UpdateAccountParams(
                id: a.id,
                version: a.version,
                status: AccountStatus.archived,
                // 保留现有值字段：account_remote_ds.update 对非 optional 标量
                // （name/icon/color/institution/creditLimitCents）无条件覆盖，
                // 不传会用默认值（''/0）→ 关闭账户会清空这些字段。补传当前值
                // 确保关闭只改 status，不破坏其他字段。
                name: a.name,
                icon: a.icon,
                color: a.color,
                institution: a.institution,
                creditLimitCents: a.creditLimitCents,
                cardNumberTail: a.cardNumberTail,
                notes: a.notes,
                goldProductType: a.goldProductType,
              ),
            ));
      }
    });
  }

  /// 重新激活:把归档账户恢复为 active。F63 FR-6:可逆操作直接做
  ///(确认弹窗退役,「已重新激活」轻提示;再归档随时可逆)。
  void _reactivate(Account a) {
    {
      AppToast.show(context, '已重新激活「${a.name}」', type: ToastType.success);
      if (mounted) {
        setState(() => _pendingIds.add(a.id));
        context.read<AccountBloc>().add(UpdateAccountRequested(
              UpdateAccountParams(
                id: a.id,
                version: a.version,
                status: AccountStatus.active,
                // 保留现有值字段（同 _confirmClose）。
                name: a.name,
                icon: a.icon,
                color: a.color,
                institution: a.institution,
                creditLimitCents: a.creditLimitCents,
                cardNumberTail: a.cardNumberTail,
                notes: a.notes,
                goldProductType: a.goldProductType,
              ),
            ));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.yucai.bg,
      body: PageTextSelection(
        // F82:全页面文字选中与复制(design L10):页身接在页面级组件上。
        child: BlocConsumer<AccountBloc, AccountState>(
          listener: (context, state) {
            if (state is AccountError && _pendingIds.isNotEmpty) {
              AppToast.show(context, state.message, type: ToastType.error);
              setState(_pendingIds.clear);
            } else if (state is AccountsLoaded && _pendingIds.isNotEmpty) {
              setState(_pendingIds.clear);
              AppToast.show(context, '操作完成');
            }
          },
          builder: (context, state) {
            final accounts = _accountsOf(state);
            final loading = state is AccountLoading && accounts.isEmpty;

            if (loading) {
              return const Center(child: CircularProgressIndicator());
            }
            if (accounts.isEmpty) {
              // F63 FR-1 错误/空态分治:错误无背景 → 可重试错误态。
              if (_lastError(state) case final msg?) {
                return ErrorRetryView(
                  message: msg,
                  onRetry: () => context
                      .read<AccountBloc>()
                      .add(LoadAccountsRequested()),
                );
              }
              return _emptyState();
            }
            return _content(accounts);
          },
        ),
      ),
    );
  }

  Widget _emptyState() {
    return RefreshIndicator(
      onRefresh: () async =>
          context.read<AccountBloc>().add(LoadAccountsRequested()),
      // F82:空状态是滚动区,里面套登记处,上下两行各是一段(design L10「账户」一行)。
      child: TrackedListView(
        children: [
          const SizedBox(height: 120),
          Center(
            child: Column(
              children: [
                Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    color: context.yucai.accentSoft,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Icon(LucideIcons.wallet,
                      size: 30, color: context.yucai.accent),
                ),
                const SizedBox(height: AppSpacing.md),
                const Text('还没有账户',
                    style:
                        TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                Text('点击右上角「新建账户」开始记录',
                    style: TextStyle(color: context.yucai.muted, fontSize: 14)),
                const SizedBox(height: AppSpacing.lg),
                _NewAccountButton(onSelected: _onCreateSelected),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _content(List<Account> accounts) {
    // 货币换算口径（rates/preferred 来自 CurrencyBloc）。总计/小计统一换算到
    // preferred 后累加；Card 余额仍按各账户原货币显示（见 _formatCents）。
    final cstate = context.watch<CurrencyBloc>().state;
    // account-as-category 方案下 Expense/Income 类型账户 = 分类，归属分类管理页，
    // 不应出现在账户列表。这里只保留资产/负债账户（equity 系统账户也排除）。
    final balanceSheet = accounts.where((a) =>
        a.accountType == AccountType.asset ||
        a.accountType == AccountType.liability);
    // 归档账户不参与活跃统计（合计/默认列表）；_showArchived 时才显示。
    final active = balanceSheet
        .where((a) => a.status == AccountStatus.active)
        .toList();
    final assetCents = active.where((a) => a.accountType == AccountType.asset).fold<int>(
        0,
        (s, a) => s +
            // F51 FR-3:总资产走 numValue + 派生闭包(invest 挂持仓 → Σ持仓市值)。
            toPreferredCents(_displayValueCents(a, derivedValueFor: _derivedValueFor), a.currencyCode, cstate.rates, cstate.preferred));
    // 负债类用 currentBalanceCents（欠款，credit-正不变式），不用 _displayValueCents：
    // loan 的 loanRemainingCents 已由下方债务实时聚合取代。
    // 负债 = 非债务负债账户欠款 + Σ 借入债务剩余未还本金(按各自账户币种
    // 换算)。债务账户余额不参与(可能从未入账或仅剩已还冲减),保证总负债
    // 恒等于「真实的剩余应还」。
    final debtAccountIds = _debts.map((d) => d.accountId).toSet();
    final otherLiabCents = active
        .where((a) =>
            a.accountType == AccountType.liability &&
            !debtAccountIds.contains(a.id))
        .fold<int>(
            0,
            (s, a) => s +
                toPreferredCents(a.currentBalanceCents, a.currencyCode,
                    cstate.rates, cstate.preferred));
    var debtRemainingCents = 0;
    for (final d in _debts) {
      final code = active
              .where((a) => a.id == d.accountId)
              .firstOrNull
              ?.currencyCode ??
          'CNY';
      // Principal + interest (same semantics as group subtotal AccountDebtInfo /
      // debt page card) — total liability = sum of true remaining amounts to be repaid.
      debtRemainingCents += toPreferredCents(
          d.remainingPrincipalCents + d.unpaidInterestCents,
          code,
          cstate.rates,
          cstate.preferred);
    }
    // credit-正不变式(欠款=正):总负债 = 非债务欠款 + 债务剩余,两者同号
    // 相加;净资产 = 资产 − 总负债。此前沿用旧「欠款为负」约定做减法,把
    // 总负债算成负数、净资产虚低约 2×债务剩余(dev 反馈:总计不正确)。
    final liabCents = otherLiabCents + debtRemainingCents;
    final netCents = assetCents - liabCents;
    // F49 FR-3:isSystem=true 载体户(卡贷并入模式)退出用户视野 —— 在列表
    // 作用域入口一次过滤,下游搜索/chips 计数/分组/分组小计全部基于可见行
    // (贷款组小计=可见行之和)。上方汇总头(净资产/总资产/总负债)走全量
    // active,金额计算刻意不滤(spec FR-3「可见处过滤、计算处保留」)。
    final scoped = AccountVisibility.userVisible(
        _showArchived ? balanceSheet.toList() : active);
    // F9 FR-5 搜索（页面层，见 _search 字段注释）：作用域 = 归档开关后的
    // scoped 集合;分类 chips 与分组列表都基于搜索后的集合（搜索空 = 全量，
    // 与现状一致）。汇总头（净资产/资产/负债）仍按全量 active 计算 —— 搜索
    // 只作用于列表，不改合计口径。
    final searched = _searchedOf(scoped);
    final filtered = _filter == null
        ? searched
        : searched.where((a) => a.category == _filter).toList();
    // F83 FR-2:排序作用在筛选、搜索之后;没选排序时它就是 filtered 本身。
    final sorted = _sortedOf(filtered, cstate.rates, cstate.preferred);
    final groups = _groupByCategory(filtered);

    // chips 计数：全部 = 搜索后 scoped 总数；分类 = 该分类搜索后数。
    final chipCounts = <AccountCategory?, int>{
      null: searched.length,
      for (final c in AccountCategory.values)
        c: searched.where((a) => a.category == c).length,
    };

    // F83 FR-1:分组列表(默认顺序)和平铺列表(选了排序)画的是同一种块,
    // 回调参数只写这一处。
    Widget block(
      AccountCategory type,
      List<Account> accounts, {
      bool showHeader = true,
    }) {
      return _GroupBlock(
        type: type,
        accounts: accounts,
        showHeader: showHeader,
        formatCents: _formatCents,
        debtInfoFor: _debtInfoFor,
        // F50:卡贷额度占用(仅剩余本金 + 开关过滤,domain 纯函数;
        // F58 未出账口径:期表级过滤已出账期次)注入信用卡卡片
        // 「已用/利用率」;display-only —— 不进任何
        // 余额/负债聚合/净资产口径。
        occupationFor: (a) =>
            cardLoanOccupationCents(_debts, a.id, _cardLoanSchedules),
        // F51 FR-3:挂接 loan/invest 账户的派生估值闭包,小计与
        // 卡面主数字共用(卡面 == 小计同口径);未挂接 null →
        // 既有列读路径不变(FR-4)。
        derivedValueFor: _derivedValueFor,
        installmentSummaryFor: _installmentSummaryFor,
        onEdit: _openEditForm,
        onDuplicate: _openCopyForm,
        onClose: _confirmClose,
        onReactivate: _reactivate,
        onDelete: _confirmDelete,
      );
    }

    return RefreshIndicator(
      onRefresh: () async =>
          context.read<AccountBloc>().add(LoadAccountsRequested()),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg, AppSpacing.lg, AppSpacing.lg, AppSpacing.xl),
        // F82:滚动区里面的文字要套一层登记处,页面级组件才记得到各段。
        child: SelectionTrackerScope(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1120),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 到期聚合条(FR-1):净资产 hero 上方;空列表时 DueBanner
                  // 自身 shrink 不渲染,此处的间距也随集合条件一起消失(hero
                  // 回到页面顶部原位,不占位)。
                  if (_dueCandidates.isNotEmpty) ...[
                    DueBanner(
                      candidates: _dueCandidates,
                      onOpenCard: _openRepayFromBanner,
                      onOpenDebt: (target) =>
                          context.go('/debts/${target.debtId}'),
                      onViewAll: () => context.go('/inbox'),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                  ],
                  _AccountsHeader(
                    netCents: netCents,
                    assetCents: assetCents,
                    liabCents: liabCents,
                    preferred: cstate.preferred,
                    onCreateSelected: _onCreateSelected,
                  ),
                  // F9 FR-5 头部搜索框（提交制，core 通用 SearchField；无排序
                  // 无分页 —— 矩阵定案，低增长页保持简洁）。
                  // F83(裁定⑨、design ADR-2):搜索框改成搜索行 —— 搜索框占满,
                  // 右端是排序控件(F9 的「无排序」自此作废)。
                  Row(
                    children: [
                      Expanded(
                        child: SearchField(
                          value: _search,
                          onCommit: (v) => setState(() => _search = v),
                          hintText: '搜索账户名…',
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      SortControl<_AccountSort>(
                        options: [
                          for (final s in _AccountSort.values)
                            SortOption(value: s, label: s.label),
                        ],
                        value: _sort,
                        onChanged: (v) => setState(() => _sort = v),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  // .chips：水平滚动 + gap9 + chip h32 px14，active 黑底白字。
                  // proto tablet padding:18px 0 4px；mobile padding:14px 0 4px。
                  _FilterChips(
                    active: _filter,
                    counts: chipCounts,
                    onChanged: (v) => setState(() => _filter = v),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                    child: Row(
                      children: [
                        Checkbox(
                          value: _showArchived,
                          onChanged: (v) =>
                              setState(() => _showArchived = v ?? false),
                        ),
                        Text('含已归档账户',
                            style: TextStyle(
                                color: context.yucai.muted, fontSize: 13)),
                      ],
                    ),
                  ),
                  // F83 FR-1:没选排序 → 按类别分组(组标题 + 小计),照旧;
                  // 选了排序 → 筛选、搜索之后的整张表平铺成一个块,不带组
                  // 标题和小计(平铺时块的类别不参与显示:组标题不画,卡片各按
                  // 自己的类别配色)。空表先判,平铺分支才不会去取第一行。
                  if (sorted.isEmpty)
                    Padding(
                      padding: EdgeInsets.symmetric(vertical: AppSpacing.xl),
                      child: Center(
                        child: Text('该筛选下暂无账户',
                            style: TextStyle(color: context.yucai.muted))),
                    )
                  else if (_sort != null) ...[
                    block(sorted.first.category, sorted, showHeader: false),
                    // 和分组时每个块后面一样留一段,页面底部两种样子一致。
                    const SizedBox(height: AppSpacing.lg),
                  ] else
                    for (final entry in groups.entries) ...[
                      block(entry.key, entry.value),
                      // .group margin-top:28px（首个由 _content padding 提供，后续由此 SizedBox 提供）。
                      const SizedBox(height: AppSpacing.lg),
                    ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Map<AccountCategory, List<Account>> _groupByCategory(List<Account> accounts) {
    final groups = <AccountCategory, List<Account>>{};
    for (final a in accounts) {
      groups.putIfAbsent(a.category, () => []).add(a);
    }
    return groups;
  }

  /// F9 FR-5 搜索过滤：账户名 contains 忽略大小写（空白 = 不过滤；仅搜
  /// name，institution/notes 不搜 —— LLD 保守口径）。
  List<Account> _searchedOf(List<Account> source) {
    final q = _search.trim().toLowerCase();
    if (q.isEmpty) return source;
    return source.where((a) => a.name.toLowerCase().contains(q)).toList();
  }

  /// F83 FR-2:排的是筛选、搜索之后的 [accounts]。没选排序原样返回(页面照旧
  /// 分组渲染);选了就复制一份再排,不动上游的列表。
  List<Account> _sortedOf(
    List<Account> accounts,
    Map<String, double> rates,
    String preferred,
  ) {
    final s = _sort;
    if (s == null) return accounts;
    return [...accounts]..sort(
      (a, b) => thenByName(
        _primaryOf(a, b, s, rates, preferred),
        a.name,
        a.id,
        b.name,
        b.id,
      ),
    );
  }

  /// F83 FR-2、FR-3:主比较键。余额比换算到首选货币后的卡面口径([_balanceOf]),
  /// 名称按拼音比([compareByName]);降序 = 升序的结果取负。值相同的收尾
  /// (名称升序,再按 id)由 [thenByName] 做。
  int _primaryOf(
    Account a,
    Account b,
    _AccountSort s,
    Map<String, double> rates,
    String preferred,
  ) {
    final asc = switch (s) {
      _AccountSort.balanceDesc || _AccountSort.balanceAsc => _balanceOf(
        a,
        rates,
        preferred,
      ).compareTo(_balanceOf(b, rates, preferred)),
      _AccountSort.nameDesc ||
      _AccountSort.nameAsc => compareByName(a.name, b.name),
    };
    final desc = switch (s) {
      _AccountSort.balanceDesc || _AccountSort.nameDesc => true,
      _AccountSort.balanceAsc || _AccountSort.nameAsc => false,
    };
    return desc ? -asc : asc;
  }

  /// F83 FR-2:余额比较键 —— 卡面主数字口径([_cardValueCents])换算到首选货币
  /// 后的分值(design ADR-3),和分组小计逐账户那一项是同一个式子。
  int _balanceOf(Account a, Map<String, double> rates, String preferred) =>
      toPreferredCents(
        _cardValueCents(
          a,
          debtInfoFor: _debtInfoFor,
          derivedValueFor: _derivedValueFor,
        ),
        a.currencyCode,
        rates,
        preferred,
      );
}

// ───────────────────────── 汇总头 ─────────────────────────

class _AccountsHeader extends StatelessWidget {
  const _AccountsHeader({
    required this.netCents,
    required this.assetCents,
    required this.liabCents,
    required this.preferred,
    required this.onCreateSelected,
  });

  final int netCents;
  final int assetCents;
  final int liabCents;
  /// 总计金额的展示货币代码（已换算到此货币），用于符号前缀。
  final String preferred;
  /// F52 FR-2:新建入口六项菜单选中分发(页头两触发位共用)。
  final void Function(_CreateSelection) onCreateSelected;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (ctx, c) => c.maxWidth < 600 ? _mobileCard(context) : _sumcard(context),
    );
  }

  /// desktop/tablet：白卡 sumcard（对齐 tablet.html .sumcard）。
  /// 右上 accent-soft 圆形装饰（原型 .sumcard .deco，190px，比 mobile 124 大）。
  /// proto: padding:26px 30px; gap:32px; border-radius:14; bg:#fff; 无 box-shadow。
  Widget _sumcard(BuildContext context) {
    return Stack(
      children: [
        Positioned(
          top: -54,
          right: -44,
          child: Container(
            width: 190,
            height: 190,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: context.yucai.accentSoft,
            ),
          ),
        ),
        Container(
          // .sumcard padding:26px 30px（vertical 26 / horizontal 30）
          padding: const EdgeInsets.symmetric(horizontal: 30, vertical: 26),
          decoration: BoxDecoration(
            color: context.yucai.surface,
            borderRadius: AppRadius.lgBorder, // radius-lg 14
            // proto .sumcard 无 box-shadow（仅有 deco 圆 + border-radius + bg）。
          ),
          child: Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    _netBlock(context),
                    const SizedBox(width: 32), // gap:32px
                    _vline(context),
                    const SizedBox(width: 32),
                    _statBlock(
                        context, '总资产', assetCents, context.yucai.positive),
                    const SizedBox(width: 32),
                    _vline(context),
                    const SizedBox(width: 32),
                    _statBlock(
                        context, '总负债', liabCents, context.yucai.negative),
                  ],
                ),
              ),
              const SizedBox(width: 32),
              _NewAccountButton(onSelected: onCreateSelected),
            ],
          ),
        ),
      ],
    );
  }

  /// mobile：紧凑汇总卡（对齐 mobile.html .summary）。
  /// proto: padding:18px 20px 17px; border-radius:14; margin-top:6; deco 124 circle。
  Widget _mobileCard(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 6), // .summary margin-top:6px
      clipBehavior: Clip.hardEdge, // 让 deco 圆被 radius 裁剪
      decoration: BoxDecoration(
        color: context.yucai.surface,
        borderRadius: AppRadius.lgBorder,
      ),
      child: Stack(
        children: [
          // 右上 accent-soft 圆形装饰（原型 .deco）。
          Positioned(
            top: -38,
            right: -32,
            child: Container(
              width: 124,
              height: 124,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: context.yucai.accentSoft,
              ),
            ),
          ),
          // 右上角圆形 + 新建菜单（mobile：只 Icon 无文字，对齐原型 mobile topbar + 意图；
          // F52 FR-2:同 desktop 药丸钮,点击展开六项平权菜单）。
          Positioned(
            top: 14,
            right: 14,
            child: _CreateMenuAnchor(
              onSelected: onCreateSelected,
              child: Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: context.yucai.accent,
                ),
                child: Icon(LucideIcons.plus,
                    // 内容色 = onAccent(暗色鎏金底配深墨,原硬白会刺眼)。
                    color: context.yucai.onAccent,
                    size: 20),
              ),
            ),
          ),
          Padding(
            // .summary padding:18px 20px 17px
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 17),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('全部账户余额合计',
                    style: TextStyle(color: context.yucai.muted, fontSize: 12.5)),
                const SizedBox(height: 5),
                Text(
                  _fmtSymbol(netCents, preferred),
                  style: TextStyle(
                    fontSize: 27,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.5,
                    color: netCents < 0 ? context.yucai.negative : context.yucai.fg,
                    fontFeatures: AppTypography.tabularFigures,
                  ),
                ),
                const SizedBox(height: 9),
                Text.rich(
                  TextSpan(
                    style: TextStyle(fontSize: 12, color: context.yucai.muted),
                    children: [
                      const TextSpan(text: '资产 '),
                      TextSpan(
                          text: _fmtSymbol(assetCents, preferred),
                          style: TextStyle(color: context.yucai.positive)),
                      const TextSpan(text: '   ·   负债 '),
                      TextSpan(
                          text: _fmtSymbol(liabCents, preferred),
                          style: TextStyle(color: context.yucai.negative)),
                    ],
                  ),
                  style: const TextStyle(
                      fontFeatures: AppTypography.tabularFigures),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// .net-label 13 muted + .net-val 30 display w600 mt:6 letter-spacing:.5。
  Widget _netBlock(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('净资产合计',
            style: TextStyle(color: context.yucai.muted, fontSize: 13)),
        const SizedBox(height: 6),
        Text(
          _fmtSymbol(netCents, preferred),
          style: TextStyle(
            fontSize: 30,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.5,
            color: netCents < 0 ? context.yucai.negative : context.yucai.fg,
            fontFamily: AppTypography.displayFamily,
            fontFamilyFallback: AppTypography.displayFallback,
          ),
        ),
      ],
    );
  }

  /// .stat-label 12 muted + .stat-val 19 mono w600 mt:5 tabular。
  Widget _statBlock(BuildContext context, String label, int cents, Color color) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: TextStyle(color: context.yucai.muted, fontSize: 12)),
        const SizedBox(height: 5),
        Text(
          _fmtSymbol(cents, preferred),
          style: TextStyle(
            fontSize: 19,
            fontWeight: FontWeight.w600,
            color: color,
            fontFeatures: AppTypography.tabularFigures,
          ),
        ),
      ],
    );
  }

  /// .vline 1×48 border color。
  Widget _vline(BuildContext context) =>
      Container(width: 1, height: 48, color: context.yucai.border);
}

/// .newbtn：margin-left:auto height:40 padding:0 20 radius:9999px accent bg
/// #fff 14 w600 gap7 box-shadow:0 4px 12px rgba(176,141,87,.32)；:hover accent-press。
/// + 字号 18 w400。
/// F52 FR-2:点击不再是直开表单 —— 展开六项平权新建菜单([_CreateMenuAnchor]
/// 锚定本按钮,药丸视觉零变化)。
class _NewAccountButton extends StatefulWidget {
  const _NewAccountButton({required this.onSelected});
  final void Function(_CreateSelection) onSelected;

  @override
  State<_NewAccountButton> createState() => _NewAccountButtonState();
}

class _NewAccountButtonState extends State<_NewAccountButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return _CreateMenuAnchor(
      onSelected: widget.onSelected,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          height: 40, // .newbtn height:40px
          padding: const EdgeInsets.symmetric(horizontal: 20), // 0 20px
          decoration: BoxDecoration(
            color: _hover ? context.yucai.accentDeep : context.yucai.accent, // :hover accent-press(#98773f)
            borderRadius: BorderRadius.circular(9999), // radius:9999px (pill)
            boxShadow: [
              // .newbtn box-shadow:0 4px 12px rgba(176,141,87,.32)——原 v1 金
              // 投影 → accent 令牌 32% 派生,暗色跟随鎏金(const 因派生失效去 const)。
              BoxShadow(
                color: (_hover ? context.yucai.accentDeep : context.yucai.accent)
                    .withValues(alpha: 0.32),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // 按钮内容色 = onAccent(亮=白 / 暗=鎏金深墨),随 accent 双板。
              Icon(LucideIcons.plus,
                  size: 18, color: context.yucai.onAccent), // .pl 18 w400
              const SizedBox(width: 7), // gap:7px
              Text('新建账户',
                  style: TextStyle(
                      color: context.yucai.onAccent,
                      fontSize: 14, // 14 w600
                      fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      ),
    );
  }
}

// ───────────────── F52:新建入口六项平权菜单(FR-2/ADR-2) ─────────────────

/// 六项菜单的选中语义(值 = 表单参数面):预设项直传目录对象;普通信用卡项
/// 仅置 [creditCard];两字段空 = 「全部自定义…」(现状无参路径)。
typedef _CreateSelection = ({AccountPreset? preset, bool creditCard});

/// 预设项展示元数据(与 [accountPresets] 同序):字牌首字 + 身份色。
/// 字符/色值照 v14 原型形态 ii(theme.css .lg-*:花呗金 #C9964A/京东红
/// #F87171/美团青 #22D3EE/微信绿 #34D399;花呗取机构首字「蚂」、微信分付
/// 取产品首字「微」照原型,非机械推导)。身份色口径同
/// account_category_style 的 F4-P2 裁决(中饱和中间调,双板共用硬编码豁免)。
const List<(String, Color)> _presetTiles = [
  ('蚂', Color(0xFFC9964A)),
  ('京', Color(0xFFF87171)),
  ('美', Color(0xFF22D3EE)),
  ('微', Color(0xFF34D399)),
];

/// 预设项副行:日期齐 → 「账单 X 日 · 还款 Y 日」(花呗);否则目录 hint
/// (白条类「账单日按激活日,建后可改」)—— 单一来源跟随目录,目录改即随动。
String _presetSubLine(AccountPreset p) =>
    (p.billingDay != null && p.repaymentDay != null)
        ? '账单 ${p.billingDay} 日 · 还款 ${p.repaymentDay} 日'
        : p.hint;

/// 新建入口锚定菜单:任意触发子体(desktop 药丸钮 / mobile 圆钮)包一层
/// PopupMenuButton,点击展开六项平权菜单。
///
/// 原语选型(ADR-4 → ADR-007 次序):design_kit [AnchoredMenu] 优先,但其
/// [MenuItemData] 无副行/分隔语义,无法表达 FR-2 六项结构(恰六项含分隔 +
/// 预设副行文案);扩 design_kit 又越本票文件面 → 按任务书次序退
/// PopupMenuButton(库内先例:DebtSortControl / TxnSortControl 同款
/// position.under + constraints;分隔用 PopupMenuDivider,副行用自定义
/// child)。容器样式以 design_kit [popupMenuStyle] 为底(surface/黑阴影
/// 豁免/elevation6 同值同口径)+ v14 .dd 的 radius14/1px border/minWidth300。
class _CreateMenuAnchor extends StatelessWidget {
  const _CreateMenuAnchor({required this.onSelected, required this.child});

  final void Function(_CreateSelection) onSelected;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    assert(_presetTiles.length == accountPresets.length,
        'menu preset tiles must stay in sync with accountPresets catalog');
    return PopupMenuButton<_CreateSelection>(
      position: PopupMenuPosition.under,
      // 容器样式与 design_kit popupMenuStyle(卡操作菜单统一样式)同值同口径
      // (surface/黑阴影豁免/elevation6),叠加 v14 .dd 的 width300/radius14/
      // 1px border(PopupMenuButton.style 是按钮面 ButtonStyle,菜单容器走
      // 下列独立参数)。
      color: context.yucai.surface,
      surfaceTintColor: Colors.transparent,
      shadowColor: const Color(0x1F000000),
      elevation: 6,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: context.yucai.border),
      ),
      constraints: const BoxConstraints(minWidth: 300), // v14 .dd width:300
      // 触发体自带视觉/热区(药丸/圆钮),不再叠加默认 8px 按钮内边距。
      padding: EdgeInsets.zero,
      onSelected: onSelected,
      itemBuilder: (ctx) => <PopupMenuEntry<_CreateSelection>>[
        // ① 信用卡(普通):与预设同层平权,仅预选类别(FR-2 平权修正的落点)。
        const PopupMenuItem<_CreateSelection>(
          value: (preset: null, creditCard: true),
          padding: EdgeInsets.symmetric(horizontal: 11, vertical: 9),
          child: _CreateMenuTile(
            title: '信用卡',
            chip: '普通',
            sub: '银行信用卡,参数自填 · 填额度/账单日/还款日',
            icon: LucideIcons.creditCard,
          ),
        ),
        // ② - ⑤ 预设四件套(FR-1 目录展开,两击直达)。
        for (final (i, p) in accountPresets.indexed)
          PopupMenuItem<_CreateSelection>(
            value: (preset: p, creditCard: false),
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
            child: _CreateMenuTile(
              title: p.name,
              sub: _presetSubLine(p),
              tileChar: _presetTiles[i].$1,
              tileColor: _presetTiles[i].$2,
            ),
          ),
        // 分隔(v14 .dd-sep)。
        const PopupMenuDivider(height: 9),
        // ⑥ 全部自定义…:现有表单原路径,零类别预选。
        PopupMenuItem<_CreateSelection>(
          value: (preset: null, creditCard: false),
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
          child: _CreateMenuTile(
            title: '全部自定义…',
            sub: '储蓄/投资/贷款等其余类型',
            tileChar: '自',
            tileColor: ctx.yucai.muted, // .lg-slate = muted 令牌口径
          ),
        ),
      ],
      child: child,
    );
  }
}

/// 菜单项两行瓦片(v14 .dd-item):32×32 radius9 字牌/图标 + 标题行(可带
/// dn-chip)+ 11px muted 副行。
class _CreateMenuTile extends StatelessWidget {
  const _CreateMenuTile({
    required this.title,
    required this.sub,
    this.icon,
    this.tileChar,
    this.tileColor,
    this.chip,
  });

  final String title;
  final String sub;
  /// 与 [tileChar] 二选一:图标牌(信用卡项)。
  final IconData? icon;
  /// 字牌首字(预设/自定义项,原型 .di)。
  final String? tileChar;
  /// 牌前景色;null → 信用卡类别身份色([categoryColor])。
  final Color? tileColor;
  /// 标题旁 dn-chip 文案(仅普通信用卡项「普通」)。
  final String? chip;

  @override
  Widget build(BuildContext context) {
    final color = tileColor ?? categoryColor(context, AccountCategory.creditCard);
    return Row(
      children: [
        // .di 32×32 radius9,软底 14%(同本页 cicon 口径),w800 13 号字牌。
        Container(
          width: 32,
          height: 32,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(9),
          ),
          child: icon != null
              ? Icon(icon, size: 15, color: color)
              : Text(tileChar!,
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: color)),
        ),
        const SizedBox(width: 12), // .dd-item gap:12
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // .dn 13 w600
                  Flexible(
                    child: Text(title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: context.yucai.fg)),
                  ),
                  if (chip != null) ...[
                    const SizedBox(width: 6),
                    // .dn-chip 10 w700 muted pill(照已归档徽标 muted 软底口径)。
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 7, vertical: 1),
                      decoration: BoxDecoration(
                        color: context.yucai.muted.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(chip!,
                          style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: context.yucai.muted)),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 1), // .ds margin-top:1
              // .ds 11 muted
              Text(sub,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style:
                      TextStyle(fontSize: 11, color: context.yucai.muted)),
            ],
          ),
        ),
      ],
    );
  }
}

// ─────────────────────── 筛选 chips（水平滚动） ───────────────────────

/// 对齐 prototype .chips + .chip：
///  - .chips display:flex gap:9 overflow-x:auto padding:18px 0 4px（tablet）
///    / gap:8 padding:14px 0 4px（mobile）
///  - .chip h:32 padding:0 14 radius:9999 bg:#fff border:1 #e6e3dc 13 #1a1916
///    .cnt 12 mono muted；active bg/border #1a1916 #fff .cnt 55%white
///    :not(.active):hover border-color accent
///
/// 决策：弃用共享 FilterBar（Wrap 布局，active 用 accent 金、无 count），
/// 改为本页内联水平滚动 chip 行以 1:1 还原原型（黑底 active + count badge +
/// hover 金边）。FilterBar 本身不改（被 transactions_page 等复用）。
class _FilterChips extends StatelessWidget {
  const _FilterChips({
    required this.active,
    required this.counts,
    required this.onChanged,
  });

  final AccountCategory? active;
  final Map<AccountCategory?, int> counts;
  final ValueChanged<AccountCategory?> onChanged;

  @override
  Widget build(BuildContext context) {
    final defs = <AccountCategory?>[null, ...AccountCategory.values];
    final isMobile = MediaQuery.of(context).size.width < 600;
    // proto gap：tablet 9 / mobile 8；padding-top：tablet 18 / mobile 14。
    final gap = isMobile ? 8.0 : 9.0;
    final padTop = isMobile ? 14.0 : 18.0;
    return Padding(
      padding: EdgeInsets.only(top: padTop, bottom: 4),
      // 横向滚动 + 隐藏滚动条（还原原型 .chips{overflow-x:auto} 无可见 scrollbar）。
      child: ScrollConfiguration(
        behavior: const ScrollBehavior().copyWith(scrollbars: false),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal, // overflow-x:auto
          // F82:横向滚动条是滚动区,里面套一层登记处。
          child: SelectionTrackerScope(
            child: SeparatedRow(
              gap: gap,
              children: [
                for (final c in defs)
                  _Chip(
                    label: c?.label ?? '全部',
                    count: counts[c] ?? 0,
                    selected: c == active,
                    onTap: () => onChanged(c),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 简单的 Row + 等宽 gap（无 Expanded，支持横向滚动自然宽度）。
class SeparatedRow extends StatelessWidget {
  const SeparatedRow({super.key, required this.gap, required this.children});
  final double gap;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final items = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      items.add(children[i]);
      if (i < children.length - 1) items.add(SizedBox(width: gap));
    }
    return Row(mainAxisSize: MainAxisSize.min, children: items);
  }
}

class _Chip extends StatefulWidget {
  const _Chip({
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_Chip> createState() => _ChipState();
}

class _ChipState extends State<_Chip> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final activeBg = context.yucai.fg; // v2:.chip.active 用前景深底
    final activeBorder = context.yucai.fg;
    final border = widget.selected
        ? activeBorder
        : (_hover ? context.yucai.accent : context.yucai.border); // :not(.active):hover accent
    final bg = widget.selected ? activeBg : context.yucai.surface;
    // active 底 = fg(亮=深墨 / 暗=浅白),反色字取 bg(亮=近白 / 暗=墨黑)
    // ——原硬白字在暗色 active(浅白底)下会白上加白不可辨识。
    final fg = widget.selected ? context.yucai.bg : context.yucai.fg;
    // .cnt：非 active muted；active 55% 反色(bg 55% 派生,原 rgba(255,255,255,.55))
    final cntColor = widget.selected
        ? context.yucai.bg.withValues(alpha: 0.55)
        : context.yucai.muted;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150), // .chip transition:.15s
          // .chip height:32 padding:0 14 radius:9999
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: bg,
            border: Border.all(color: border),
            borderRadius: BorderRadius.circular(9999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // .chip 13 #1a1916（active #fff）
              Text(widget.label,
                  style: TextStyle(
                      color: fg, fontSize: 13, fontWeight: FontWeight.w400)),
              const SizedBox(width: 6), // gap:6
              // .cnt 12 mono tabular muted
              Text('${widget.count}',
                  style: TextStyle(
                    color: cntColor,
                    fontSize: 12,
                    fontFeatures: AppTypography.tabularFigures,
                  )),
            ],
          ),
        ),
      ),
    );
  }
}

// ───────────────────────── 分组 ─────────────────────────

/// 卡贷额度占用查询的缺省(恒 0):不注入闭包的调用方(测试 harness 等)
/// 行为与 F50 前完全一致。
int _zeroOccupation(Account _) => 0;

class _GroupBlock extends StatelessWidget {
  const _GroupBlock({
    required this.type,
    required this.accounts,
    this.showHeader = true,
    required this.formatCents,
    required this.debtInfoFor,
    this.occupationFor = _zeroOccupation,
    this.derivedValueFor,
    required this.installmentSummaryFor,
    required this.onEdit,
    required this.onDuplicate,
    required this.onClose,
    required this.onReactivate,
    required this.onDelete,
  });

  final AccountCategory type;
  final List<Account> accounts;

  /// F83 FR-1:画不画组标题(类别名、N 个账户、小计)。选了排序的平铺列表传
  /// false —— 只剩卡片网格,块的类别不参与显示(卡片各按自己的类别配色)。
  final bool showHeader;
  final String Function(int, String) formatCents;
  final AccountDebtInfo? Function(Account) debtInfoFor;

  /// 卡贷额度占用(分;F50 银行口径:仅剩余本金 + 债级开关过滤)查询,
  /// 供信用卡卡片「已用/利用率」计入。缺省恒 0(不影响既有调用方)。
  /// **display-only**:只进显示口径,不改任何聚合/净资产计算。
  final int Function(Account) occupationFor;

  /// F51 FR-3:挂接 loan/invest 账户的派生估值查询(loan→Σ债剩余本金,
  /// investment→Σ持仓市值;null = 未挂接)。小计与卡面主数字共用,保证
  /// 「卡面 == 小计」同口径;缺省 null → 行为与 F51 前逐分一致(FR-4)。
  final int? Function(Account)? derivedValueFor;

  /// F49 FR-4a:卡面分期徽标数据(信用卡卡渲染,见 _AccountCard)。
  final ({int count, int remainingCents}) Function(Account)
      installmentSummaryFor;
  final void Function(Account) onEdit;
  final void Function(Account) onDuplicate;
  final void Function(Account) onClose;
  final void Function(Account) onReactivate;
  final Future<void> Function(Account) onDelete;

  @override
  Widget build(BuildContext context) {
    final cstate = context.watch<CurrencyBloc>().state;
    final subtotal = accounts.fold<int>(
        0,
        (s, a) {
          // 负债小计 = 正数欠款口径(不变式:欠款=正)。挂接 loan 账户取
          // F51 派生 Σ债剩余本金(与卡面主数字同源,FR-3);其余债务关联户
          // 取剩余应还(本息),无关联取余额 —— 与卡面主数字同源同号(此前
          // 债务取负、卡取正,组内混号,小计互相抵扣失真)。
          // F83:逐账户那一项抽成 [_cardValueCents],和余额排序共用一个式子。
          final cents = _cardValueCents(
            a,
            debtInfoFor: debtInfoFor,
            derivedValueFor: derivedValueFor,
          );
          return s + toPreferredCents(cents, a.currencyCode, cstate.rates, cstate.preferred);
        });
    final isLiability = accounts.first.accountType == AccountType.liability;
    final typeColor = categoryColor(context, type);
    // .group-head：gap 11 / padding 0 2 15（tablet）；mobile gap 9 / padding 4 2 10。
    final isMobile = MediaQuery.of(context).size.width < 600;
    final headGap = isMobile ? 9.0 : 11.0;
    final headPad = isMobile
        ? const EdgeInsets.fromLTRB(2, 4, 2, 10)
        : const EdgeInsets.fromLTRB(2, 0, 2, 15);
    final giconSize = isMobile ? 28.0 : 34.0; // mobile 28 / tablet 34
    final gnameSize = isMobile ? 15.0 : 17.0; // mobile 15 / tablet 17
    final gcntSize = isMobile ? 11.5 : 12.5; // mobile 11.5 / tablet 12.5
    final gsubSize = isMobile ? 13.5 : 15.0; // mobile 13.5 / tablet 15
    final iconIconSize = isMobile ? 14.0 : 16.0; // gicon font-size 14/16
    // 小计金额（已换算到 preferred 货币 + preferred 符号）。
    final subText = _fmtSymbol(subtotal, cstate.preferred);

    // .group margin-top:28px（首组无 margin，由外层 spacing 提供；此 widget 自身不加）。
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // group-head（无 Divider —— 原型 .group-head 后直接 .grid，无分隔线）
        // F83:选了排序的平铺列表不画组标题(只剩卡片网格)。
        if (showHeader)
          Padding(
            padding: headPad,
            child: Row(
              children: [
                // .gicon 圆 bg:类型色软底 + 类型图标
                Container(
                  width: giconSize,
                  height: giconSize,
                  decoration: BoxDecoration(
                    color: typeColor.withValues(alpha: 0.14),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(categoryIcon(type), size: iconIconSize, color: typeColor),
                ),
                SizedBox(width: headGap),
                Text(type.label,
                    style: TextStyle(
                        fontSize: gnameSize, fontWeight: FontWeight.w600)),
                const SizedBox(width: 6),
                // .gcnt N 个账户
                Text('${accounts.length} 个账户',
                    style: TextStyle(color: context.yucai.muted, fontSize: gcntSize)),
                const Spacer(),
                // .gsub 小计：换算到 preferred 货币后用 preferred 符号显示。
                if (!isMobile)
                  Text.rich(
                    TextSpan(
                      style: TextStyle(
                        fontSize: gsubSize,
                        fontWeight: FontWeight.w600,
                        fontFeatures: AppTypography.tabularFigures,
                        color: isLiability ? context.yucai.negative : context.yucai.fg,
                      ),
                      children: [
                        TextSpan(
                          text: '小计 ',
                          style: TextStyle(
                              fontSize: 11,
                              color: context.yucai.muted,
                              fontWeight: FontWeight.w400),
                        ),
                        TextSpan(text: subText),
                      ],
                    ),
                  )
                else
                  // mobile .gsub 无「小计」前缀，直接金额
                  Text(
                    subText,
                    style: TextStyle(
                      fontSize: gsubSize,
                      fontWeight: FontWeight.w600,
                      fontFeatures: AppTypography.tabularFigures,
                      color: isLiability ? context.yucai.negative : context.yucai.fg,
                    ),
                  ),
              ],
            ),
          ),
        // account-grid
        LayoutBuilder(
          builder: (context, constraints) {
            // 三断点（基于 group 容器宽 ≈ page 内容宽）：
            //   mobile <600     → 1 列 Column（卡片高度自适应内容，无 aspect 约束）
            //   tablet 600-1099 → 2 列 GridView，mainAxisExtent 固定高度
            //   desktop >=1100  → auto-fill 280px GridView，同上 mainAxisExtent
            //
            // 高度问题：固定 childAspectRatio 会让高内容卡（cicon row + csub +
            // bar + bar-meta + hover action bar，如信用卡/贷款）底部被裁剪
            //（aspect 依赖 cell width，宽视口算出的高度不足以容纳最高卡片）。
            // 改用 mainAxisExtent 设固定卡片高度（与 cell width 无关），
            // 直接取能容纳最高卡内容（信用卡，含始终渲染的 hover action bar）的值。
            //
            // 内容高度估算（_fullCard 最高 = 信用卡，含 csub+bar+meta+action bar）：
            //   padding 18*2 = 36
            //   cicon row 44
            //   csub 14(margin)+13(padding-top/border)+~17(text) = 44
            //   bar  13(margin)+6 = 19
            //   meta 7(margin)+~15(text) = 22
            //   action bar 13(margin)+11(padding-top)+16(icon)+3+14(text)+2*2(vpad) = 61
            //   合计 ≈ 226px，+10 余量 → mainAxisExtent = 236
            //   F49 fchip 约束:分期徽标**行内**呈现于脚注行(见
            //   _sublineWidget 信用卡分支),不增卡高 —— 本值被 e2e
            //   full_audit_test A2 实测锚定(更多菜单 tap 命中区,125%
            //   嵌入层),改动即断 A2,钉死勿增。
            const gap = 14.0;
            // 固定卡片高度（与列数/视口宽无关），覆盖最高卡（信用卡）。
            const cardExtent = 236.0;
            if (constraints.maxWidth < 600) {
              // mobile：Column + SizedBox gap 还原 mainAxisSpacing:14。
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < accounts.length; i++) ...[
                    _AccountCard(
                      account: accounts[i],
                      cardLoanOccupationCents: occupationFor(accounts[i]),
                      derivedValueFor: derivedValueFor,
                      formatCents: formatCents,
                      debtInfoFor: debtInfoFor,
                      installmentSummaryFor: installmentSummaryFor,
                      onEdit: () => onEdit(accounts[i]),
                      onDuplicate: () => onDuplicate(accounts[i]),
                      onClose: () => onClose(accounts[i]),
                      onReactivate: () => onReactivate(accounts[i]),
                      onDelete: () => onDelete(accounts[i]),
                    ),
                    if (i < accounts.length - 1) const SizedBox(height: gap),
                  ],
                ],
              );
            }
            int cols;
            if (constraints.maxWidth < 1100) {
              cols = 2;
            } else {
              const colWidth = 280.0;
              cols = ((constraints.maxWidth + gap) / (colWidth + gap)).floor();
              if (cols < 1) cols = 1;
            }
            return GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: cols,
                mainAxisSpacing: gap,
                crossAxisSpacing: gap,
                // 固定卡片高度（与 cell width 无关），确保最高卡（信用卡）
                // 完整显示不裁剪；矮卡（如储蓄）底部留白可接受。
                mainAxisExtent: cardExtent,
              ),
              itemCount: accounts.length,
              // F82:网格是滚动区,每一格套一层登记处。
              itemBuilder: (_, i) => SelectionTrackerScope(
                  child: _AccountCard(
                  account: accounts[i],
                  cardLoanOccupationCents: occupationFor(accounts[i]),
                  derivedValueFor: derivedValueFor,
                  formatCents: formatCents,
                  debtInfoFor: debtInfoFor,
                  installmentSummaryFor: installmentSummaryFor,
                  onEdit: () => onEdit(accounts[i]),
                  onDuplicate: () => onDuplicate(accounts[i]),
                  onClose: () => onClose(accounts[i]),
                  onReactivate: () => onReactivate(accounts[i]),
                  onDelete: () => onDelete(accounts[i]),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

// ───────────────────────── 账户卡 ─────────────────────────

/// 原型 .card / .acc：自承载 hover（MouseRegion + AnimatedContainer）以精确还原
/// translateY(-2px) + box-shadow:0 10px 26px rgba(0,0,0,.07)。
/// 弃用共享 DataCard（其 translateY-1 + border + 不同 shadow 无法 1:1 匹配原型）。
class _AccountCard extends StatefulWidget {
  const _AccountCard({
    required this.account,
    this.cardLoanOccupationCents = 0,
    this.derivedValueFor,
    required this.formatCents,
    required this.debtInfoFor,
    required this.installmentSummaryFor,
    required this.onEdit,
    required this.onDuplicate,
    required this.onClose,
    required this.onReactivate,
    required this.onDelete,
  });

  final Account account;

  /// 卡贷额度占用(分;F50 银行口径:仅剩余本金 + 债级开关过滤)。信用卡卡片
  /// 「已用 X / 额度」与利用率条计入 —— **display-only**,不参与任何余额/
  /// 聚合口径。缺省 0(未注入时行为与 F50 前一致)。
  final int cardLoanOccupationCents;

  /// F51 FR-3:挂接账户派生估值(闭包注入,occupationFor 同构):loan 挂债 →
  /// Σ债剩余本金;invest 挂持仓 → Σ持仓市值。卡面主数字前置 —— 非 null 用
  /// 派生值(与表单/详情 hero 逐分一致),null → 既有 info/列读路径逐分不变
  /// (FR-4)。**display-only**,不进任何落库路径。
  final int? Function(Account)? derivedValueFor;
  final String Function(int, String) formatCents;
  final AccountDebtInfo? Function(Account) debtInfoFor;
  /// F49 FR-4a:卡面分期徽标数据([cardInstallmentSummary] 归集,全量
  /// debts 流 —— 见 _AccountsPageState._installmentSummaryFor)。
  final ({int count, int remainingCents}) Function(Account)
      installmentSummaryFor;
  final VoidCallback onEdit;
  final VoidCallback onDuplicate;
  final VoidCallback onClose;
  final VoidCallback onReactivate;
  final VoidCallback onDelete;

  @override
  State<_AccountCard> createState() => _AccountCardState();
}

class _AccountCardState extends State<_AccountCard> {
  bool _hover = false;
  // mobile :active transform:scale(.985) —— 仅 press 期间。
  bool _pressed = false;

  /// 透传 widget.formatCents，使 helper 方法内部沿用原 `formatCents(...)` 调用。
  String Function(int, String) get formatCents => widget.formatCents;

  Account get a => widget.account;

  /// 记一笔/转账：push TransactionFormPage，预选本账户（省去用户在表单里
  /// 重挑账户）。记一笔默认支出 tab；转账直入转账 tab 且本账户作为转出方。
  /// 同 account_detail_page._recordTxn：成功返回后 toast + 重新拉账户列表
  ///（交易可能改变余额）。
  /// 信用卡 → 还款对话框(三方式,储蓄卡付款);其余账户 → 原转账表单。
  Future<void> _repayOrTransfer(BuildContext context) async {
    if (a.category != AccountCategory.creditCard) {
      _recordTxn(context, initialType: TxnType.transfer);
      return;
    }
    final st = context.read<AccountBloc>().state;
    final all = st is AccountsLoaded ? st.accounts : <Account>[a];
    await showCreditCardRepayDialog(context, a, all,
        onDone: () {
          if (context.mounted) {
            context.read<AccountBloc>().add(LoadAccountsRequested());
          }
        });
  }

  void _recordTxn(BuildContext context, {TxnType? initialType}) {
    Navigator.of(context)
        .push<bool>(MaterialPageRoute(
            builder: (_) => TransactionFormPage(
                  initialAccountId: a.id,
                  initialType: initialType,
                )))
        .then((ok) {
      if (ok == true && context.mounted) {
        AppToast.show(context, '交易已记录', type: ToastType.success);
        // 刷新账户列表（余额/近期交易视图依赖最新数据）。
        context.read<AccountBloc>().add(LoadAccountsRequested());
      }
    });
  }

  /// 长按 → 弹出快捷操作菜单（编辑/记一笔/转账/复制/关闭or激活/删除）。
  /// anchor 必须取本次手势的即时 globalPosition —— 禁用任何跨触发的缓存
  /// 锚点（F5 前用上一次长按的坐标，桌面端点「更多」会飞到旧位置）。
  Future<void> _showQuickMenu(BuildContext context, Offset anchor) async {
    final archived = a.status == AccountStatus.archived;
    // useRootNavigator:true → 菜单在根 Overlay(全窗口),尺寸也取根 Overlay。
    final overlay = Overlay.of(context, rootOverlay: true)
        .context.findRenderObject() as RenderBox;
    final selected = await showMenu<String>(
      context: context,
      // 关键:走根导航的 Overlay(全窗口)。默认用分支 Navigator 的 Overlay,
      // 其原点被侧栏(236px)+顶栏(60px)偏移 → 菜单整体飞位(F5 用户复测)。
      useRootNavigator: true,
      // 相对 Overlay 的长按全局坐标定位。
      position: RelativeRect.fromLTRB(
        anchor.dx,
        anchor.dy,
        overlay.size.width - anchor.dx,
        overlay.size.height - anchor.dy,
      ),
      items: <PopupMenuEntry<String>>[
        const PopupMenuItem(value: 'edit', child: Text('编辑')),
        const PopupMenuItem(value: 'record', child: Text('记一笔')),
        PopupMenuItem(
            value: 'transfer',
            child: Text(a.category == AccountCategory.creditCard
                ? '还款'
                : '转账')),
        const PopupMenuItem(value: 'duplicate', child: Text('复制')),
        PopupMenuItem(
            value: archived ? 'reactivate' : 'close',
            child: Text(archived ? '重新激活' : '关闭账户')),
        const PopupMenuDivider(),
        PopupMenuItem(
            value: 'delete',
            child: Text('删除账户',
                style: TextStyle(color: context.yucai.negative))),
      ],
    );
    if (!mounted || selected == null) return;
    switch (selected) {
      case 'edit':
        widget.onEdit();
      case 'record':
        _recordTxn(this.context);
      case 'transfer':
        _repayOrTransfer(this.context);
      case 'duplicate':
        widget.onDuplicate();
      case 'close':
        widget.onClose();
      case 'reactivate':
        widget.onReactivate();
      case 'delete':
        widget.onDelete();
    }
  }



  @override
  Widget build(BuildContext context) {
    // 断点基于页面宽度：mobile(<600) 紧凑行，desktop/tablet 完整卡。
    final isMobile = MediaQuery.of(context).size.width < 600;
    return isMobile ? _compactCard(context) : _fullCard(context);
  }

  /// 计算 hover/active 的 transform：
  ///  - desktop/tablet .card:hover → translateY(-2px)
  ///  - mobile .acc:active → scale(0.985)
  Matrix4 _transformFor(bool isMobile) {
    if (isMobile) {
      if (!_pressed) return Matrix4.identity();
      // .acc:active scale(0.985) —— 直接构造缩放矩阵（vector_math 的 scale() 已废弃）。
      return Matrix4.diagonal3Values(0.985, 0.985, 1.0);
    }
    return _hover
        ? Matrix4.translationValues(0.0, -2.0, 0.0)
        : Matrix4.identity();
  }

  Widget _cardShell({required Widget child, required bool isMobile}) {
    final a = widget.account;
    final archived = a.status == AccountStatus.archived;
    // .card padding:18px 20px radius:14；.acc padding:12px 14px radius:10 mb:8。
    final padding = isMobile
        ? const EdgeInsets.symmetric(horizontal: 14, vertical: 12)
        : const EdgeInsets.symmetric(horizontal: 20, vertical: 18);
    final radius = isMobile ? AppRadius.sm : AppRadius.lg; // 10 / 14
    Widget card = MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() {
        _hover = false;
        _pressed = false;
      }),
      child: GestureDetector(
        onTap: () => context.go('/accounts/${a.id}'),
        // 长按 → 弹出快捷菜单（含删除）；不再直接删除。
        onLongPressStart: (details) =>
            // 即时 globalPosition 定位（跨触发缓存锚点会飞位，见 F5）。
            _showQuickMenu(context, details.globalPosition),
        onTapDown: (_) => isMobile ? setState(() => _pressed = true) : null,
        onTapUp: (_) => isMobile ? setState(() => _pressed = false) : null,
        onTapCancel: () => isMobile ? setState(() => _pressed = false) : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140), // .card transition:.14s
          transform: _transformFor(isMobile),
          padding: padding,
          decoration: BoxDecoration(
            color: context.yucai.surface,
            borderRadius: BorderRadius.all(Radius.circular(radius)),
            // 无 border（原型 .card/.acc 均无 border，仅有 bg + radius）。
            boxShadow: isMobile
                ? const []
                : [
                    if (_hover)
                      // .card:hover box-shadow:0 10px 26px rgba(0,0,0,.07)
                      // 黑阴影豁免(暗底不可见 = v2 暗色无阴影),保原值。
                      const BoxShadow(
                        color: Color(0x12000000), // .07 alpha
                        blurRadius: 26,
                        offset: Offset(0, 10),
                      ),
                  ],
          ),
          child: child,
        ),
      ),
    );
    if (archived) card = Opacity(opacity: 0.55, child: card);
    // 反馈1b:账户卡右键场景菜单(「账户详情」「记一笔」—— 动作复用
    // 本卡既有 onTap 详情路由与 _recordTxn 快捷记账;共享组件
    // ContextMenuRegion,取舍见其头注。两类先例面之一,不铺开。
    // F82:一张卡是列表里的一项:复制出来占一行。
    return CopyRow(
      child: ContextMenuRegion(
        items: [
          MenuItemData(
            label: '账户详情',
            icon: LucideIcons.info,
            onTap: () => context.go('/accounts/${a.id}'),
          ),
          MenuItemData(
            label: '记一笔',
            icon: LucideIcons.plus,
            onTap: () => _recordTxn(context),
          ),
        ],
        child: card,
      ),
    );
  }

  /// desktop/tablet 完整卡（对齐 tablet.html .card）。
  Widget _fullCard(BuildContext context) {
    final a = widget.account;
    final negative = a.currentBalanceCents < 0;
    final typeColor = categoryColor(context, a.category);
    final spec = _usageSpec(a);
    final (label, val) = _compactVal(a);
    final archived = a.status == AccountStatus.archived;

    return _cardShell(
      isMobile: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // r1：cicon(左 44) + cmain + cv(右)
          Row(
            children: [
              // .cicon 44 circle font-size 21
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: typeColor.withValues(alpha: 0.14),
                  shape: BoxShape.circle,
                ),
                child: Icon(categoryIcon(a.category), size: 21, color: typeColor),
              ),
              const SizedBox(width: 13), // .r1 gap:13
              Expanded(
                // F82:名字与副行上下叠着,是一个格。
                child: CopyCell(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(a.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 16, fontWeight: FontWeight.w600)),
                          ),
                          if (archived) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 5, vertical: 1),
                              decoration: BoxDecoration(
                                color: context.yucai.muted.withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text('已归档',
                                  style: TextStyle(
                                      color: context.yucai.muted, fontSize: 10)),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 3), // .corg margin-top:3
                      Text(
                        _subline(a),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: context.yucai.muted, fontSize: 12.5),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8), // .cv padding-left:8
              // Flexible(loose)：窄卡时把 val 限制在分配宽度内（cval ellipsis），
              // 避免裸 Column 溢出；由左侧 Expanded 推到行末，crossAxisAlignment.end
              // 让 cvlabel/cval 在 val 列内靠右（行末）。
              Flexible(
                // F82:右下的标签与数值上下叠着,是一个格。
                child: CopyCell(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      // .cvlabel 11.5 muted
                      Text(label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: context.yucai.muted, fontSize: 11.5)),
                      const SizedBox(height: 2), // .cval margin-top:2
                      // .cval 21 mono w600 tabular
                      Text(
                        val,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 21,
                          fontWeight: FontWeight.w600,
                          color: negative ? context.yucai.negative : context.yucai.fg,
                          fontFeatures: AppTypography.tabularFigures,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          // .csub margin-top:14 padding-top:13 border-top 1px #e6e3dc 12.5 muted
          // (F49 fchip 并入本行行内 —— 见 _sublineWidget 信用卡分支。)
          if (_hasSub(a)) ...[
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.only(top: 13),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: context.yucai.border)),
              ),
              child: _sublineWidget(a),
            ),
          ],
          // .bar 6 radius:6 bg:accent-soft margin-top:13
          if (spec != null) ...[
            const SizedBox(height: 13),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: spec.$1,
                minHeight: 6,
                backgroundColor: context.yucai.accentSoft,
                valueColor: AlwaysStoppedAnimation<Color>(spec.$2),
              ),
            ),
            // .bar-meta margin-top:7 mono 11.5 space-between
            const SizedBox(height: 7),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Text(
                    // F50:已用 = 欠款 + 卡贷额度占用(银行口径;仅显示口径,
                    // 卡面主数字/小计/总负债仍按欠款计)。
                    a.category == AccountCategory.creditCard
                        ? '已用 ${formatCents(a.currentBalanceCents.abs() + widget.cardLoanOccupationCents, a.currencyCode)} / ${formatCents(a.creditLimitCents, a.currencyCode)}'
                        : '已还 ${formatCents((a.loanOriginalCents ?? 0) - (a.loanRemainingCents ?? 0), a.currencyCode)} / ${formatCents(a.loanOriginalCents ?? 0, a.currencyCode)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: context.yucai.muted,
                        fontSize: 11.5,
                        fontFeatures: AppTypography.tabularFigures),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${(spec.$1 * 100).toStringAsFixed(1)}%',
                  style: TextStyle(
                      color: spec.$2,
                      fontSize: 11.5,
                      fontFeatures: AppTypography.tabularFigures),
                ),
              ],
            ),
          ],
          // 操作栏贴卡片底部：Spacer 占据剩余高度把操作栏推到最底（对齐原型
          // .ac-actions 位于 .card 底部，而非内容流末尾的留白处）。
          const Spacer(),
          // 快捷操作栏（对齐 accounts.html .ac-actions）：详情/编辑/记账/转账/更多，
          // 始终常驻显示（此前仅 hover 淡入，desktop 不悬停看不到操作入口）。
          _hoverActionBar(context),
        ],
      ),
    );
  }

  /// desktop/tablet 卡片底部快捷操作栏（对齐 prototype .ac-actions）。
  /// 5 个等宽按钮（详情/编辑/记账/转账/更多），始终渲染以保持卡片高度稳定，
  /// 通过 AnimatedOpacity + Transform.translate 实现 hover 时淡入 + 上滑动画。
  /// 非悬停时 IgnorePointer 屏蔽点击（避免误触透明按钮）。
  Widget _hoverActionBar(BuildContext context) {
    final archived = a.status == AccountStatus.archived;
    // 始终显示在卡片底部（详情/编辑/记账/转账/更多），对齐 OD 原型 .ac-actions。
    // 此前仅 hover 时淡入，desktop 不悬停看不到操作入口，改为常驻可见。
    return Container(
      margin: const EdgeInsets.only(top: 13),
      padding: const EdgeInsets.only(top: 11),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: context.yucai.border, width: 1.0),
        ),
      ),
      child: Row(
        children: [
          _actionBtn(
            icon: LucideIcons.info,
            label: '详情',
            onTap: () => context.go('/accounts/${a.id}'),
          ),
          _actionBtn(
            key: ValueKey('cardEdit-${a.id}'),
            icon: LucideIcons.pencil,
            label: '编辑',
            onTap: widget.onEdit,
          ),
          _actionBtn(
            icon: LucideIcons.filePlus,
            label: '记账',
            onTap: () => _recordTxn(context),
          ),
          _actionBtn(
            icon: a.category == AccountCategory.creditCard
                ? LucideIcons.creditCard
                : LucideIcons.arrowLeftRight,
            label: a.category == AccountCategory.creditCard ? '还款' : '转账',
            onTap: () => _repayOrTransfer(context),
          ),
          // 更多：MenuAnchor 锚定按钮本体（自动翻转/钳制窗口内，
          // 不做任何手算坐标 —— F5 前复用长按陈旧锚点导致菜单飞位）。
          Expanded(
            child: AnchoredMenu(
              items: [
                MenuItemData(
                    label: '编辑',
                    icon: LucideIcons.pencil,
                    onTap: widget.onEdit),
                MenuItemData(
                    label: '记一笔',
                    icon: LucideIcons.plus,
                    onTap: () => _recordTxn(context)),
                MenuItemData(
                    label:
                        a.category == AccountCategory.creditCard ? '还款' : '转账',
                    icon: a.category == AccountCategory.creditCard
                        ? LucideIcons.creditCard
                        : LucideIcons.arrowLeftRight,
                    onTap: () => _repayOrTransfer(context)),
                MenuItemData(
                    label: '复制',
                    icon: LucideIcons.copy,
                    onTap: widget.onDuplicate),
                MenuItemData(
                    label: archived ? '重新激活' : '关闭账户',
                    icon: LucideIcons.archive,
                    onTap: archived ? widget.onReactivate : widget.onClose),
                MenuItemData(
                    label: '删除账户',
                    icon: LucideIcons.trash2,
                    destructive: true,
                    onTap: widget.onDelete),
              ],
              builder: (menuContext, open) => MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  onTap: open,
                  behavior: HitTestBehavior.opaque,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(LucideIcons.moreHorizontal,
                            size: 16, color: menuContext.yucai.muted),
                        const SizedBox(height: 3),
                        Text('更多',
                            style: TextStyle(
                                color: menuContext.yucai.muted,
                                fontSize: 11)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 单个等宽快捷按钮（icon + label，纵向）。
  Widget _actionBtn({
    Key? key,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool isLast = false,
  }) {
    return Expanded(
      key: key,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: onTap,
          behavior: HitTestBehavior.opaque,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 16, color: context.yucai.muted),
                const SizedBox(height: 3),
                Text(label,
                    style: TextStyle(
                        color: context.yucai.muted, fontSize: 11)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// mobile 紧凑行卡片（对齐 mobile.html .acc）。
  Widget _compactCard(BuildContext context) {
    final a = widget.account;
    final negative = a.currentBalanceCents < 0;
    final typeColor = categoryColor(context, a.category);
    final archived = a.status == AccountStatus.archived;
    final spec = _usageSpec(a);
    final (label, val) = _compactVal(a);

    // .acc margin-bottom:8（由外层 GridView mainAxisSpacing 提供，故不加内 margin）。
    return _cardShell(
      isMobile: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // r1：aicon(36) + amain + av
          Row(
            children: [
              // .aicon 36 circle font-size 17
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: typeColor.withValues(alpha: 0.14),
                  shape: BoxShape.circle,
                ),
                child: Icon(categoryIcon(a.category), size: 17, color: typeColor),
              ),
              const SizedBox(width: 11), // .r1 gap:11
              Expanded(
                // F82:紧凑卡的名字与副行上下叠着,是一个格。
                child: CopyCell(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(a.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 14.5, fontWeight: FontWeight.w600)),
                          ),
                          if (archived) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 5, vertical: 1),
                              decoration: BoxDecoration(
                                color: context.yucai.muted.withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text('已归档',
                                  style: TextStyle(
                                      color: context.yucai.muted, fontSize: 10)),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2), // .aorg margin-top:2
                      Text(
                        _subline(a),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: context.yucai.muted, fontSize: 11.5),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8), // .av padding-left:8
              // F82:右下的标签与数值上下叠着,是一个格。
              CopyCell(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    // .avlabel 10.5 muted margin-bottom:2
                    Text(label,
                        style: TextStyle(
                            color: context.yucai.muted, fontSize: 10.5)),
                    const SizedBox(height: 2),
                    // .aval 15 mono w600 tabular
                    Text(
                      val,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: negative ? context.yucai.negative : context.yucai.fg,
                        fontFeatures: AppTypography.tabularFigures,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          // .bar 5 radius:5 margin-top:10（在 .asub 之前 —— proto 顺序）
          if (spec != null) ...[
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(5),
              child: LinearProgressIndicator(
                value: spec.$1,
                minHeight: 5,
                backgroundColor: context.yucai.accentSoft,
                valueColor: AlwaysStoppedAnimation<Color>(spec.$2),
              ),
            ),
          ],
          // .asub margin-top:9 padding-top:9 border-top 1px (dashed→solid) 11.5 muted
          if (_hasSub(a)) ...[
            const SizedBox(height: 9),
            Padding(
              padding: const EdgeInsets.only(top: 9),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.only(top: 9),
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: context.yucai.border)),
                ),
                child: _sublineWidget(a),
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ─── 以下为业务副信息 helper（保持原逻辑不变） ───

  /// F49 FR-4a(v12 .fchip):信用卡卡面分期徽标 —— accent 软底 pill
  /// 「分期 N 笔 · 剩余 ¥X」(N≥1 才渲染;tabular 数字,令牌照 v12
  /// `w700/radius:999px/color:var(--acc)/bg:acc 12%`)。**行内**呈现于
  /// 脚注行(_sublineWidget 信用卡分支)行尾 —— 卡高被 e2e full_audit
  /// A2 钉死(cardExtent 236,fix-loop r1),fchip 不增高(紧凑号 10.5/
  /// v-pad 1,行高≈脚注文本行,零净增高)。数据源
  /// [widget.installmentSummaryFor] = 全量 debts 流的
  /// [cardInstallmentSummary] 归集(本金口径,与卡详情 FR-4b 区块、F50
  /// 额度占用同源)。
  Widget? _cardInstallmentChip(BuildContext context) {
    final s = widget.installmentSummaryFor(a);
    if (s.count < 1) return null;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
      decoration: BoxDecoration(
        // color-mix(in srgb, var(--acc) 12%, transparent) → accent 12% 派生。
        color: context.yucai.accent.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(9999), // radius:9999px (pill)
      ),
      child: Text(
        '分期 ${s.count} 笔 · 剩余 ${formatCents(s.remainingCents, a.currencyCode)}',
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: context.yucai.accent,
          fontFeatures: AppTypography.tabularFigures,
        ),
      ),
    );
  }

  (String, String) _compactVal(Account a) {
    final label = switch (a.category) {
      AccountCategory.creditCard => '当前欠款',
      AccountCategory.loan => '剩余本金',
      AccountCategory.investment => '当前市值',
      AccountCategory.goldFx => '当前现值',
      AccountCategory.realEstate => '现估值',
      AccountCategory.fixedDeposit => '存单本金',
      AccountCategory.otherAsset => '账户金额',
      AccountCategory.otherLiability => '待还金额',
      AccountCategory.savings => '可用余额',
      AccountCategory.storedValue => '卡内余额',
    };
    // 金额统一取 _displayValueCents(与总计/小计同口径),原货币符号。
    // F51 FR-3:派生闭包前置 —— 挂接 loan/invest 账户主数字 = Σ债剩余本金 /
    // Σ持仓市值(派生优先于 F50 期本息聚合与列读,与表单/详情逐分一致);
    // 未挂接 → 既有路径(关联债务本息聚合 → numValue 列读)逐分不变(FR-4)。
    final derived = widget.derivedValueFor?.call(a);
    final info = widget.debtInfoFor(a);
    return (label,
        formatCents(derived ?? info?.remainingCents ?? _displayValueCents(a), a.currencyCode));
  }

  bool _hasSub(Account a) {
    if (a.category == AccountCategory.savings && a.interestRate == null) {
      return false;
    }
    return true;
  }

  String _subline(Account a) {
    if (a.institution.isNotEmpty) {
      return a.cardNumberTail.isNotEmpty
          ? '${a.institution} · 尾号 ${a.cardNumberTail}'
          : a.institution;
    }
    return '${a.category.label} · ${a.currencyCode}';
  }

  Widget _sublineWidget(Account a) {
    final style = TextStyle(color: context.yucai.muted, fontSize: 12);
    Color tone(double v) => v >= 0 ? context.yucai.positive : context.yucai.negative;
    String sign(double v) => v >= 0 ? '+' : '';
    // 关联债务的账户(贷款/个人待还款等):副行直接给债务实时数据。
    final info = widget.debtInfoFor(a);
    if (info != null) {
      final sub = info.count > 1 ? '（${info.count} 笔债务）' : '';
      // 月供 Σ 口径:全无期表 → null 显空态 '-'(区别于 ¥0.00,见
      // derivedLoanFields.nextPaymentCents 注释);下次同式(_fmtDate 空安全)。
      final monthly = info.perPeriodCents == null
          ? '-'
          : formatCents(info.perPeriodCents!, a.currencyCode);
      return Text(
        '原始 ${formatCents(info.totalCents, a.currencyCode)} · '
        '月供 $monthly · '
        '下次 ${_fmtDate(info.nextPaymentDate)}$sub',
        style: style,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
    }
    switch (a.category) {
      case AccountCategory.creditCard:
        // F49 FR-4a:fchip 并入脚注行行尾(零增高 —— 行高被 cardExtent
        // 236/e2e A2 钉死,见 _cardInstallmentChip 注释)。文本侧
        // Expanded+ellipsis 保证窄卡不溢出。
        final chip = _cardInstallmentChip(context);
        return Row(
          children: [
            Expanded(
              child: Text(
                '额度 ${formatCents(a.creditLimitCents, a.currencyCode)} · '
                '账单${a.creditBillingDay ?? '-'}日 / '
                '还款${a.creditRepaymentDay ?? '-'}日',
                style: style,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (chip != null) ...[
              const SizedBox(width: 8),
              chip,
            ],
          ],
        );
      case AccountCategory.investment:
        final r = a.investReturnYtd ?? 0.0;
        return Text(
          '${sign(r)}${r.toStringAsFixed(2)}% 今年收益',
          style: TextStyle(color: tone(r), fontSize: 12),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        );
      case AccountCategory.fixedDeposit:
        return Text(
          '到期 ${_fmtDate(a.fixedMaturityDate)} · '
          '利率 ${a.interestRate?.toStringAsFixed(2) ?? '-'}%',
          style: style,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        );
      case AccountCategory.goldFx:
        final cur = a.goldCurrentPriceCents ?? 0;
        final buy = a.goldBuyPriceCents ?? 0;
        final pct = buy > 0 ? (cur - buy) / buy * 100 : 0.0;
        return Text(
          '买入 ${formatCents(buy, a.currencyCode)} · 涨幅 ${sign(pct)}${pct.toStringAsFixed(2)}%',
          style: TextStyle(color: tone(pct), fontSize: 12),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        );
      case AccountCategory.realEstate:
        final cur = a.estateCurrentValueCents ?? 0;
        final buy = a.estatePurchasePriceCents ?? 0;
        final pct = buy > 0 ? (cur - buy) / buy * 100 : 0.0;
        return Text(
          '买入 ${formatCents(buy, a.currencyCode)} · 增值 ${sign(pct)}${pct.toStringAsFixed(2)}%',
          style: TextStyle(color: tone(pct), fontSize: 12),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        );
      case AccountCategory.loan:
        return Text(
          '原始 ${formatCents(a.loanOriginalCents ?? 0, a.currencyCode)} · '
          '月供 ${formatCents(a.loanMonthlyCents ?? 0, a.currencyCode)} · '
          '下次 ${_fmtDate(a.loanNextPaymentDate)}',
          style: style,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        );
      case AccountCategory.savings:
      case AccountCategory.otherAsset:
      case AccountCategory.otherLiability:
        final rate = a.interestRate;
        return rate == null
            ? Text('可用余额', style: style)
            : Text('利率 ${rate.toStringAsFixed(2)}%', style: style);
      case AccountCategory.storedValue:
        return Text('卡内余额', style: style);
    }
  }

  (double, Color)? _usageSpec(Account a) {
    switch (a.category) {
      case AccountCategory.creditCard:
        if (a.creditLimitCents <= 0) return null;
        // F50:利用率分子 = 欠款 + 卡贷占用(与 bar-meta「已用」同式),
        // clamp(0,1) 保留(超限封顶 100%)。
        final v = ((a.currentBalanceCents.abs() + widget.cardLoanOccupationCents) /
                a.creditLimitCents)
            .clamp(0.0, 1.0);
        return (v, context.yucai.negative);
      case AccountCategory.loan:
        final orig = a.loanOriginalCents ?? 0;
        final remain = a.loanRemainingCents ?? 0;
        if (orig <= 0) return null;
        final v = ((orig - remain) / orig).clamp(0.0, 1.0);
        return (v, context.yucai.positive);
      default:
        return null;
    }
  }

  static String _fmtDate(DateTime? d) =>
      d == null ? '-' : '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}
