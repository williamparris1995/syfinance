import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:url_launcher/url_launcher.dart';

import 'package:yucai_client/account/domain/entities/account_entity.dart';
import 'package:yucai_client/core/data_refresh.dart';
import 'package:yucai_client/account/domain/repositories/account_repository.dart';
import 'package:yucai_client/account/domain/value_objects.dart';
import 'package:yucai_client/core/di/injection.dart';
import 'package:yucai_client/core/localdb/app_database.dart' show AppDatabase;
import 'package:yucai_client/core/notifications/reminder_dismissal_store.dart';
import 'package:yucai_client/core/selection/page_text_selection.dart';
import 'package:yucai_client/core/selection/selection_tracker_scope.dart';
import 'package:yucai_client/core/selection/tracked_list_view.dart';
import 'package:yucai_client/core/session_mode/online_mode.dart';
import 'package:yucai_client/core/theme/app_design.dart';
import 'package:yucai_client/core/widgets/app_toast.dart';
import 'package:yucai_client/core/widgets/data_card.dart';
import 'package:yucai_client/core/widgets/debt_delete_confirm.dart';
import 'package:yucai_client/core/widgets/debt_detail_widgets.dart';
import 'package:yucai_client/core/widgets/debt_list_widgets.dart';
import 'package:yucai_client/core/widgets/debt_view_semantics.dart';
import 'package:yucai_client/core/widgets/detail_title_sync.dart';
import 'package:design_kit/design_kit.dart';
import 'package:yucai_client/currency/presentation/bloc/currency_bloc.dart';
import 'package:yucai_client/debt/data/contract_attachment_store.dart';
import 'package:yucai_client/debt/domain/entities/debt_entity.dart';
import 'package:yucai_client/debt/domain/repositories/debt_repository.dart' as debt_repo;
import 'package:yucai_client/debt/domain/value_objects.dart';
import 'package:yucai_client/app/route_observer.dart';
import 'package:yucai_client/debt/presentation/bloc/debt_bloc.dart';
import 'package:yucai_client/debt/presentation/bloc/debt_event.dart';
import 'package:yucai_client/debt/presentation/bloc/debt_state.dart';
import 'package:yucai_client/debt/presentation/widgets/early_settlement_dialog.dart';
import 'package:yucai_client/core/widgets/error_retry_view.dart';

/// 债务详情页 —— 还款语义。
///
/// **结构样式与 [ReceivableDetailPage] 完全一致(镜像)** —— 共享 [DebtDetailHero] /
/// [DebtDetailStatsRow] / [DebtDetailSchedule] / [DebtDetailSidePanel] /
/// [DebtRecordDialog],差异只在内容(文案/数据/颜色)由 [DebtViewSemantics.debt] 注入:
/// 剩余本金 / 还款计划 / 立即记账 / 已还 / 待还 / 债权方 / 借款日期 等。
///
/// debt 专属附录:信用卡债务(subtype==creditCard)追加 信用卡 StatRow
/// (账单日/还款日/额度/利用率,颜色 绿<30/黄<70/红>=70)。receivables 无;不破坏主结构镜像。
///
/// 还款 = RecordPayment 还款语义(我付别人 → from 我的资产账户)。schedule entry
/// 已还 = 绿✓;待还 = 中性;逾期 = 红。
class DebtDetailPage extends StatefulWidget {
  const DebtDetailPage({super.key, required this.id, this.clock});

  final String id;

  /// 时钟注入(结清对话框的『今天』的测试确定性)。
  final DateTime Function()? clock;

  @override
  State<DebtDetailPage> createState() => _DebtDetailPageState();
}

class _DebtDetailPageState extends State<DebtDetailPage> with RouteAware {
  List<Account> _accounts = const [];
  // 全量账户缓存(供信用卡 StatRow 查 credit_card 账户,credit_card 属 liability
  // 不在 _accounts 的 asset 过滤集)。
  List<Account> _allAccounts = const [];
  bool _recordPending = false;
  // F77(9/10) 提前结清流:成功信号与记账流同为 DebtDetailLoaded,但提示语
  // 不同 → 独立标记(与 _recordPending 互斥,不会同时为真)。
  bool _settlePending = false;
  // 删除流(muted 淡显钮直达):成功信号是 DebtsLoaded(bloc 删除后刷新
  // 列表态),区别于记账流的 DebtDetailLoaded。
  bool _deletePending = false;
  // 合同文件附件(本地 v1):进页读取,编辑页替换后返回经 didPopNext 重读。
  ContractAttachment? _attachment;

  Future<void> _loadAttachment() async {
    // 测试 harness 可能不注册 GetIt;缺注册 = 无附件,吞错保持页面可用。
    try {
      final a = await getIt<ContractAttachmentStore>().forDebt(widget.id);
      if (mounted) setState(() => _attachment = a);
    } catch (_) {}
  }

  Future<void> _openAttachment() async {
    final a = _attachment;
    if (a == null) return;
    final path = await getIt<ContractAttachmentStore>().absolutePath(a);
    if (!await File(path).exists()) {
      if (mounted) {
        AppToast.show(context, '合同文件不存在(本设备未上传该附件)',
            type: ToastType.warning);
      }
      return;
    }
    try {
      await launchUrl(Uri.file(path));
    } catch (_) {
      if (mounted) {
        AppToast.show(context, '无法打开文件', type: ToastType.warning);
      }
    }
  }

  static const _sem = DebtViewSemantics.debt;

  @override
  void initState() {
    super.initState();
    context.read<DebtBloc>().add(LoadDebtRequested(widget.id));
    _loadAccounts();
    _loadAttachment();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 订阅 debts 分支观察者:编辑/记账表单 pop 回本页时 didPopNext 重拉。
    // 缺此订阅时,bloc 状态已被列表态(DebtsLoaded,更新成功路径的
    // LoadDebtsRequested)覆盖,详情停在旧快照 —— 用户看到「保存了但没变」
    //(F33 验收缺陷根因)。
    debtsRouteObserver.subscribe(this, ModalRoute.of(context)! as PageRoute);
  }

  @override
  void didPopNext() {
    // 从编辑/记账表单返回:重拉详情 + 兑现 :56 附件重读注释。
    context.read<DebtBloc>().add(LoadDebtRequested(widget.id));
    _loadAttachment();
  }

  @override
  void dispose() {
    // F58 FR-2:离开详情页清理注入标题(双保险之一;另一道 = AppShell
    // location-diff scrubber)。guarded getIt:stripped 测试 harness 未注册
    // port 时静默跳过(照 app_shell 先例)。
    scheduleDetailTitleClear();
    debtsRouteObserver.unsubscribe(this);
    super.dispose();
  }

  Future<void> _loadAccounts() async {
    final repo = getIt<AccountRepository>();
    final result = await repo.list();
    if (!mounted) return;
    result.fold(
      (_) => null,
      (accounts) => setState(() {
        _allAccounts = accounts;
        _accounts = accounts
            .where((a) =>
                a.accountType == AccountType.asset &&
                a.status == AccountStatus.active)
            .toList();
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    return _scaffold();
  }

  Widget _scaffold() {
    // F58 FR-5:详情页自带 AppBar(面包屑标题条 + 编辑/更多 actions)整条
    // 退役 —— 导航语义移交全局 _TopBar 三段面包屑(page 级可点回退);
    // 原 AppBar actions 全量迁入右下悬浮簇(见 [_dock],零功能丢失)。
    return Scaffold(
      backgroundColor: context.yucai.bg,
      // F82:全页面文字选中与复制(design L10):页身接在页面级组件上。
      body: PageTextSelection(
        child: BlocListener<DebtBloc, DebtState>(
          listenWhen: (p, c) =>
              (_recordPending && (c is DebtDetailLoaded || c is DebtError)) ||
              (_settlePending && (c is DebtDetailLoaded || c is DebtError)) ||
              (_deletePending && (c is DebtsLoaded || c is DebtError)),
          listener: (context, state) {
            if (_deletePending && state is DebtsLoaded) {
              setState(() => _deletePending = false);
              // 跨页广播:borrowedIn 剩余≠0 删除会生成清账分录,账户余额变化。
              try {
                GetIt.instance<DataRefreshNotifier>().bump();
              } catch (_) {}
              AppToast.show(context, _sem.deletedToast,
                  type: ToastType.success);
              context.go(_sem.listRoutePrefix);
              return;
            }
            // F77(9/10) 结清流(先于记账支判:成功信号相同,提示语不同)。
            if (_settlePending && state is DebtDetailLoaded) {
              setState(() => _settlePending = false);
              _loadAccounts();
              // 跨页广播:结清记一笔交易并改账户余额与统计。
              try {
                GetIt.instance<DataRefreshNotifier>().bump();
              } catch (_) {}
              AppToast.show(context, '已结清。记错了,删除那笔结清交易就能撤销。',
                  type: ToastType.success);
              return;
            }
            if (_settlePending && state is DebtError) {
              setState(() => _settlePending = false);
              AppToast.show(context, state.message, type: ToastType.error);
              return;
            }
            if (state is DebtDetailLoaded) {
              setState(() => _recordPending = false);
              _loadAccounts();
              // 跨页广播:还款/标记已还/改日影响账户余额与统计。
              try {
                GetIt.instance<DataRefreshNotifier>().bump();
              } catch (_) {}
              AppToast.show(context, _sem.recordSuccessToast,
                  type: ToastType.success);
            } else if (state is DebtError) {
              setState(() => _recordPending = false);
              setState(() => _deletePending = false);
              AppToast.show(context, state.message, type: ToastType.error);
            }
          },
          // F58 FR-2 标题注入见 loaded 分支的 [DetailTitleSync](I-1 评审修复:
          // 组件化注入而非 BlocListener —— listener 只吃新 emission,跨分支
          // 回退(bloc 冻结无发射、scrubber 已清零)永不重放 → 标题永停
          // 「…」;组件随 builder 重跑重建,任何路径重加载即重注入)。
          child: Stack(
            children: [
              BlocBuilder<DebtBloc, DebtState>(
                builder: (context, state) {
                  if (state is DebtLoading) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (state is DebtError) {
                    // F63 FR-1:错误态可重试(原纯文案)。
                    return ErrorRetryView(
                      message: state.message,
                      onRetry: () =>
                          context.read<DebtBloc>().add(LoadDebtRequested(widget.id)),
                    );
                  }
                  if (state is DebtDetailLoaded) {
                    return Stack(
                      children: [
                        _body(state.detail),
                        // counterparty 经帧回调幂等注入顶栏当前级;放滚动
                        // 容器外(深滚动时 ListView 子项可能离树,不可依赖)。
                        DetailTitleSync(
                            title: state.detail.debt.counterparty),
                      ],
                    );
                  }
                  return const SizedBox.shrink();
                },
              ),
              // F58 FR-3:右下角常驻竖排悬浮簇(28 边距,不随页面滚动移动;
              // 定位是页面职责 —— 组件自身不含 Positioned,照 design LLD)。
              Positioned(right: 28, bottom: 28, child: _dock()),
            ],
          ),
        ),
      ),
    );
  }

  /// F59 FR-2 悬浮簇操作映射(debt 语义,模型 C' 全平铺三段式,经 [_sem]
  /// 双态复用;菜单模型退役):
  ///  - primary 立即记账:打开下期(首个未还期次)RecordPayment dialog ——
  ///    复用 [_openRecordPayment],与还款计划行内入口同款 dialog、行为一致;
  ///    无未还期次或卡贷(F48 期次自动并入挂接卡,手工记账停用防双重支付)
  ///    → 禁用(操作不缺席,仅降权);
  ///  - secondary 编辑:push `/{listRoutePrefix}/:id/edit`;
  ///  - muted 删除:降饱和淡显常驻钮(hover/焦点恢复亮度),一步直达
  ///    既有 [_confirmDelete] 二次确认弹窗 —— 原「更多」AnchoredMenu
  ///    挂载随菜单退役(F59 FR-2 零菜单零折叠)。
  /// loading/error 态(非 DebtDetailLoaded)恒渲染整簇,全部动作禁用
  /// (FR-3/ADR-4,操作锚点恒定 + 禁用语言)。
  Widget _dock() {
    return BlocBuilder<DebtBloc, DebtState>(
      builder: (context, state) {
        final detail = state is DebtDetailLoaded ? state.detail : null;
        final debt = detail?.debt;
        final schedule = detail?.schedule ?? const <PaymentEntry>[];
        final nextUnpaid = schedule.where((e) => !e.paid).toList();
        final isCardLoan = debt?.subtype == DebtSubtypes.cardLoan;
        // F77:登录在线判定只算一次,结清钮三个参数共用(纯读会话模式)。
        final boundOnline = isBoundOnline();
        return FloatingActionDock(
          primary: DockAction(
            icon: _sem.footCtaIcon,
            tooltip: _sem.footCtaLabel,
            onTap: (debt != null && nextUnpaid.isNotEmpty && !isCardLoan)
                ? () => _openRecordPayment(nextUnpaid.first)
                : null,
          ),
          secondary: [
            DockAction(
              icon: LucideIcons.pencil,
              tooltip: '编辑',
              onTap: debt != null
                  ? () => context
                      .push('${_sem.listRoutePrefix}/${debt.id}/edit')
                  : null,
            ),
            // v15「抄一次银行计划」:粘贴银行还款计划覆写未还期次
            //(金额与银行对齐,之后自动并入分毫不差)。
            DockAction(
              icon: LucideIcons.clipboardList,
              tooltip: '导入银行计划',
              onTap: debt != null ? () => _openBankPlanImport(debt) : null,
            ),
            // F77(9/10) 提前结清(列表自下而上,末项排页面上最上):
            // 有未还期次、且分类不是信用卡分期/卡贷才出现;不满足时整枚不出现。
            // 登录在线 → 禁用并常显原因(琥珀);提交进行中 → 仅禁用。
            if (debt != null &&
                nextUnpaid.isNotEmpty &&
                debt.subtype != DebtSubtypes.creditCard &&
                debt.subtype != DebtSubtypes.cardLoan)
              DockAction(
                icon: LucideIcons.badgeCheck,
                tooltip: '提前结清',
                onTap: (boundOnline || _settlePending)
                    ? null
                    : () => _openEarlySettlement(debt, schedule),
                disabledReason:
                    boundOnline ? '登录在线模式下暂不支持提前结清' : null,
                disabledReasonColor: boundOnline ? context.yucai.warn : null,
              ),
          ],
          muted: [
            DockAction(
              icon: LucideIcons.trash2,
              tooltip: _sem.deleteMenuItem,
              onTap: debt != null ? () => _confirmDelete(debt) : null,
            ),
          ],
        );
      },
    );
  }

  Widget _body(DebtDetail detail) {
    final cstate = context.watch<CurrencyBloc>().state;
    final preferred = cstate.preferred;
    final w = MediaQuery.of(context).size.width;
    final isMobile = w <= 720;
    final showSide = w > 1080;
    final debt = detail.debt;
    final paidCount = detail.schedule.where((e) => e.paid).length;
    final total = detail.schedule.length;

    final hero = DebtDetailHero(
      sem: _sem,
      debt: debt,
      preferred: preferred,
      paidCount: paidCount,
      total: total,
      badgeLabel: _badgeLabel(debt),
      avatarColor: _avatarColorFor(debt),
      accountName: _lookupAccountName(debt.accountId),
    );
    // F4-P2:buildDebtDetailStats 语义色经 context.yucai 解析,补 context 形参。
    final stats = DebtDetailStatsRow(
        stats: buildDebtDetailStats(context, detail, preferred, _sem));
    final isCardLoan = debt.subtype == DebtSubtypes.cardLoan;
    final schedule = DebtDetailSchedule(
      sem: _sem,
      schedule: detail.schedule,
      debt: debt,
      preferred: preferred,
      isMobile: isMobile,
      // debt 无 collection 账户:行内确认不启用 → 一律 dialog fallback(从账户转出)。
      collectionAccountId: debt.collectionAccountId,
      // 卡贷(F48):期次由账单日自动并入挂接卡,手工「记账/标记/改日」
      // 全部停用(手工从储蓄卡还会造成双重支付)。
      onConfirmInline: isCardLoan ? null : (e) => _confirmInline(e, preferred),
      onOpenDialog: isCardLoan ? null : _openRecordPayment,
      onEditDate: isCardLoan ? null : (e) => _editPaymentDate(e),
      onMarkPaid: isCardLoan ? null : (e) => _markEntryPaid(e),
      onMarkPaidBatch:
          isCardLoan ? null : (entries) => _markEntryPaidBatch(entries),
      // 未还清也可停掉本期催办(挂失=本地 ReminderDismissals,按期次 id)。
      onDismissReminder: (e) => _dismissEntryReminder(e),
    );
    final side = DebtDetailSidePanel(
      sem: _sem,
      debt: debt,
      preferred: preferred,
      // debt 无固定「还款至」账户字段 → 未设置;负债账户 = debt.accountId。
      collectionName: _lookupAccountName(debt.collectionAccountId),
      collectionTail: _lookupAccountTail(debt.collectionAccountId),
      receivableName: _lookupAccountName(debt.accountId),
      attachmentName: _attachment?.originalName,
      onOpenAttachment: _attachment == null ? null : _openAttachment,
    );

    // debt 专属附录:信用卡 StatRow(subtype==creditCard;卡贷经挂接卡
    // collectionAccountId 同样展示账单日/还款日/额度/利用率)。
    final creditCardRow =
        (debt.subtype == DebtSubtypes.creditCard || isCardLoan)
            ? _CreditCardStats(debt: debt, allAccounts: _allAccounts)
            : const SizedBox.shrink();

    return TrackedListView(
      // F59 FR-3:底部留白 253(spec 下限 = C' 满配簇高 171 [52 主钮 +
      // 2×44 次级 + 3×10 间距 + 分隔线 1] + 底边距 28 + 净空 54,末屏关键
      // 信息(合计/末期)不被遮挡);顶部 12/14 = AppBar 64px 让位后的
      // 呼吸位(≤24)。
      padding: isMobile
          ? const EdgeInsets.fromLTRB(16, 14, 16, 253)
          : const EdgeInsets.fromLTRB(28, 12, 28, 253),
      children: [
        if (showSide) ...[
          hero,
          const SizedBox(height: 12),
          stats,
          if (creditCardRow is! SizedBox) ...[
            const SizedBox(height: 12),
            creditCardRow,
          ],
          if (isCardLoan) ...[
            const SizedBox(height: 12),
            _cardLoanBanner(context),
            // F50:挂接卡贷追加债级开关只读行(值在编辑表单切换)。
            if ((debt.collectionAccountId ?? '').isNotEmpty) ...[
              const SizedBox(height: 12),
              _cardLimitFlagRow(debt),
            ],
          ],
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: schedule),
              const SizedBox(width: 18),
              SizedBox(width: 320, child: side),
            ],
          ),
        ] else ...[
          hero,
          const SizedBox(height: 12),
          stats,
          if (creditCardRow is! SizedBox) ...[
            const SizedBox(height: 12),
            creditCardRow,
          ],
          if (isCardLoan) ...[
            const SizedBox(height: 12),
            _cardLoanBanner(context),
            // F50:挂接卡贷追加债级开关只读行(值在编辑表单切换)。
            if ((debt.collectionAccountId ?? '').isNotEmpty) ...[
              const SizedBox(height: 12),
              _cardLimitFlagRow(debt),
            ],
          ],
          const SizedBox(height: 12),
          schedule,
          const SizedBox(height: 18),
          side,
        ],
      ],
    );
  }

  /// 卡贷并账说明条(F48):解释「期次到账单日自动并入挂接卡」的机制,
  /// 避免用户在还款计划里找不到手工记账入口而困惑。
  Widget _cardLoanBanner(BuildContext context) {
    final cardName = _lookupAccountName(
        (context.read<DebtBloc>().state as DebtDetailLoaded)
            .detail
            .debt
            .collectionAccountId);
    return Container(
      key: const ValueKey('cardLoanBanner'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: context.yucai.accentSoft,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(LucideIcons.creditCard, size: 15, color: context.yucai.accent),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              cardName == null
                  ? '信用卡分期:每期在放款对应日入卡(占用该卡额度),随还款日一起还'
                  : '信用卡分期:每期在放款对应日入「$cardName」账单(占用该卡额度),随还款日一起还',
              style: TextStyle(
                  fontSize: 12, color: context.yucai.accentDeep, height: 1.5),
            ),
          ),
        ],
      ),
    );
  }

  /// F50 只读信息行:展示债级「计入挂接卡额度占用」当前值(是否把剩余
  /// 本金计入挂接卡可用额度;编辑表单的开关处修改)。形态照 [_cardLoanBanner]
  /// 信息条(surface + border + 图标 + 标签 + 右侧值)。
  Widget _cardLimitFlagRow(Debt debt) {
    final counts = debt.countsTowardCardLimit;
    return Container(
      key: const ValueKey('cardLimitFlagRow'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: context.yucai.surface,
        border: Border.all(color: context.yucai.border),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(LucideIcons.gauge, size: 15, color: context.yucai.accent),
          const SizedBox(width: 8),
          Expanded(
            child: Text('计入挂接卡额度占用',
                style:
                    TextStyle(fontSize: 12, color: context.yucai.muted)),
          ),
          Text(counts ? '计入' : '不计入',
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: counts ? context.yucai.fg : context.yucai.muted)),
        ],
      ),
    );
  }

  // ───────────────────── 删除(muted 淡显钮直达) ─────────────────────

  Future<void> _confirmDelete(Debt? debt) async {
    if (debt == null) return;
    final ok = await confirmDeleteDebt(context, _sem, debt.counterparty);
    if (!ok || !mounted) return;
    setState(() => _deletePending = true);
    context.read<DebtBloc>().add(DeleteDebtRequested(debt.id));
  }

  // ───────────────────────── 记账 (RecordPayment) ─────────────────────────

  void _confirmInline(PaymentEntry e, String preferred) {
    final debt =
        (context.read<DebtBloc>().state as DebtDetailLoaded).detail.debt;
    final from = debt.collectionAccountId!;
    setState(() => _recordPending = true);
    context.read<DebtBloc>().add(RecordPaymentRequested(
          debtId: widget.id,
          scheduleEntryId: e.id,
          fromAccountId: from,
        ));
    AppToast.show(context, '${_sem.recordSuccessToast} ${sharedFmtSymbol(e.totalCents, preferred)}',
        type: ToastType.success);
  }

  /// 批量标记已还:一次确认 → 逐个派发(每个内部自带刷新,最后一致)。
  Future<void> _markEntryPaidBatch(List<PaymentEntry> entries) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dctx) => AlertDialog(
        title: Text('批量标记已还(${entries.length} 期)'),
        content: const Text('所选期次将直接标记为已还，不创建还款交易、'
            '不改动任何账户余额。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dctx, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(dctx, true),
              child: const Text('标记已还')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final bloc = context.read<DebtBloc>();
    for (final e in entries) {
      bloc.add(MarkEntryPaidRequested(debtId: widget.id, entryId: e.id));
    }
  }

  /// 标记已还(历史还款,不记账):确认对话框 → MarkEntryPaidRequested。
  Future<void> _markEntryPaid(PaymentEntry e) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dctx) => AlertDialog(
        title: const Text('标记为已还'),
        content: const Text('该期次将直接标记为已还，不创建还款交易、'
            '不改动任何账户余额。适用于账本建立前就已还清的期次。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dctx, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(dctx, true),
              child: const Text('标记已还')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    context.read<DebtBloc>().add(MarkEntryPaidRequested(
      debtId: widget.id,
      entryId: e.id,
    ));
  }

  /// 单期改日(Google-Calendar 式):日期选择器 → SetPaymentDateRequested。
  /// 已还期次在组件层不可点;服务端/本地再兜底校验冻结与撞日。
  Future<void> _editPaymentDate(PaymentEntry e) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: e.paymentDate.isAfter(now) ? e.paymentDate : now,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      helpText: '修改还款日期',
    );
    if (picked == null || !mounted) return;
    context.read<DebtBloc>().add(SetPaymentDateRequested(
      debtId: widget.id,
      entryId: e.id,
      // F38:归一化 UTC 零点(日期字段全链一致)。
      paymentDate: DateTime.utc(picked.year, picked.month, picked.day),
    ));
  }

  /// 本期不再提醒:挂失到期催办(不改动任何账务数据)。
  Future<void> _dismissEntryReminder(PaymentEntry e) async {
    await ReminderDismissalStore(GetIt.instance<AppDatabase>())
        .dismiss(e.id);
    if (!mounted) return;
    AppToast.show(context, '本期已不再提醒', type: ToastType.success);
  }

  /// v15 银行计划导入:对话框 → repo.importBankSchedule(未还期次按日期
  /// 覆写,已还冻结)→ toast 摘要 → 刷新详情。直连 repo 为 widget 层先例
  /// (transactions 页右键删除同款);bloc 只负责刷新。
  Future<void> _openBankPlanImport(Debt debt) async {
    await showDialog<void>(
      context: context,
      builder: (dctx) => BankPlanImportDialog(
        counterparty: debt.counterparty,
        onApply: (rows) async {
          final r = await getIt<debt_repo.DebtRepository>()
              .importBankSchedule(debtId: widget.id, rows: rows);
          if (!dctx.mounted) return;
          r.fold(
            (failure) {
              AppToast.show(dctx, failure.displayMessage,
                  type: ToastType.error);
            },
            (summary) {
              AppToast.show(
                dctx,
                '已更新 ${summary.applied} 期'
                '${summary.skippedPaid > 0 ? '(已还冻结 ${summary.skippedPaid} 期)' : ''}'
                '${summary.noMatch.isNotEmpty ? ' · 未匹配 ${summary.noMatch.length} 行(日期对不上)' : ''}',
                  type: ToastType.success);
            },
          );
        },
      ),
    );
    if (!mounted) return;
    // 关闭即刷新(导入可能已发生;bloc 重拉详情)。
    context.read<DebtBloc>().add(LoadDebtRequested(widget.id));
  }

  void _openRecordPayment(PaymentEntry e) {
    final preferred = context.read<CurrencyBloc>().state.preferred;
    showDialog<void>(
      context: context,
      builder: (dctx) => DebtRecordDialog(
        sem: _sem,
        entry: e,
        accounts: _accounts,
        preferred: preferred,
        // 贴息腿候选 = 活动收入类账户(账户页创建,如「财政贴息」)。
        incomeAccounts: _allAccounts
            .where((a) =>
                a.accountType == AccountType.income &&
                a.status == AccountStatus.active)
            .toList(),
        onSubmit: (fromAccountId, subsidyCents, subsidyAccountId) {
          Navigator.pop(dctx);
          setState(() => _recordPending = true);
          context.read<DebtBloc>().add(RecordPaymentRequested(
                debtId: widget.id,
                scheduleEntryId: e.id,
                fromAccountId: fromAccountId,
                subsidyCents: subsidyCents,
                subsidyAccountId: subsidyAccountId,
              ));
        },
      ),
    );
  }

  /// F77(9/10) 提前结清:打开任务 8 的结清对话框(照 [_openRecordPayment]
  /// 的 showDialog 写法)。「今天」经页面的 clock 注入,生产路径缺省现在。
  /// 确认后:先关对话框(对话框不自己关自己),置 [_settlePending],发
  /// [EarlySettlementRequested] —— 对话框三参原样透传;`now` 与对话框的
  /// 「今天」是同一个值,数据层校验结清日用的口径与对话框数字永远一致。
  void _openEarlySettlement(Debt debt, List<PaymentEntry> schedule) {
    final preferred = context.read<CurrencyBloc>().state.preferred;
    final today = widget.clock?.call() ?? DateTime.now();
    showDialog<void>(
      context: context,
      builder: (dctx) => EarlySettlementDialog(
        debt: debt,
        schedule: schedule,
        accounts: _accounts,
        preferred: preferred,
        sem: _sem,
        today: today,
        onSubmit: ({
          required settlementDate,
          required counterAccountId,
          required interestCents,
        }) {
          Navigator.pop(dctx);
          setState(() => _settlePending = true);
          context.read<DebtBloc>().add(EarlySettlementRequested(
                debtId: widget.id,
                settlementDate: settlementDate,
                counterAccountId: counterAccountId,
                interestCents: interestCents,
                now: today,
              ));
        },
      ),
    );
  }

  // ───────────────────────── 账户 / 类型 lookup ─────────────────────────

  String? _lookupAccountName(String? id) {
    if (id == null || id.isEmpty) return null;
    for (final a in _allAccounts) {
      if (a.id == id) return a.name;
    }
    return null;
  }

  String? _lookupAccountTail(String? id) {
    if (id == null || id.isEmpty) return null;
    for (final a in _allAccounts) {
      if (a.id == id && a.cardNumberTail.isNotEmpty) return a.cardNumberTail;
    }
    return null;
  }

  String _badgeLabel(Debt debt) {
    if (debt.subtype.isNotEmpty) {
      final lbl = DebtSubtypes.labels[debt.subtype];
      if (lbl != null) return lbl;
    }
    return _inferBadge(debt.counterparty);
  }

  String _inferBadge(String counterparty) {
    final s = counterparty.toLowerCase();
    if (counterparty.contains('房') || s.contains('mortgage')) return '房贷';
    if (counterparty.contains('车') || s.contains('car')) return '车贷';
    if (counterparty.contains('信用卡') || s.contains('credit')) return '信用卡';
    if (counterparty.contains('亲友') ||
        counterparty.contains('借') ||
        s.contains('friend')) {
      return '亲友借款';
    }
    return '借款';
  }

  Color _avatarColorFor(Debt debt) {
    if (debt.subtype.isNotEmpty) return context.yucai.accentDeep;
    final s = debt.counterparty.toLowerCase();
    if (debt.counterparty.contains('房') || s.contains('mortgage')) {
      return context.yucai.accentDeep;
    }
    if (debt.counterparty.contains('车') || s.contains('car')) {
      return context.yucai.muted;
    }
    if (debt.counterparty.contains('信用卡') || s.contains('credit')) {
      return context.yucai.negative;
    }
    if (debt.counterparty.contains('亲友') ||
        debt.counterparty.contains('借') ||
        s.contains('friend')) {
      return context.yucai.positive;
    }
    return context.yucai.muted;
  }
}

// ───────────────────────── 信用卡 StatRow(debt 专属附录) ─────────────────────────

/// 信用卡债务额外 StatRow:账单日 / 还款日 / 额度 / 利用率(绿<30/黄<70/红>=70)。
/// receivables 无对应物 —— 5-stat 下方的 debt 专属附录,不参与主结构镜像。
class _CreditCardStats extends StatelessWidget {
  const _CreditCardStats({required this.debt, required this.allAccounts});
  final Debt debt;
  final List<Account> allAccounts;

  @override
  Widget build(BuildContext context) {
    // 卡贷(F48):账单日/额度等取挂接卡(collectionAccountId);消费分期
    // (creditCard)债务本身就挂在卡账户上,取 accountId。
    final cardId = debt.subtype == DebtSubtypes.cardLoan
        ? debt.collectionAccountId
        : debt.accountId;
    final acct = allAccounts.firstWhere(
      (a) => a.id == cardId,
      orElse: () => _emptyAccount(cardId ?? ''),
    );
    final billingDay = acct.creditBillingDay;
    final repaymentDay = acct.creditRepaymentDay;
    final limit = acct.creditLimitCents;
    final balance = acct.currentBalanceCents;
    final util = limit > 0 ? (balance / limit).clamp(0.0, 1.0) : null;
    final utilPct = util == null ? null : (util * 100).toStringAsFixed(1);
    final utilColor = _utilizationColor(context, util);
    final preferred = _preferredOf(context);
    final stats = <DebtStatCardData>[
      DebtStatCardData(
        label: '账单日',
        icon: LucideIcons.calendarDays,
        value: billingDay != null ? '每月 $billingDay 日' : '—',
        sub: billingDay != null ? '出账日' : '未设置',
      ),
      DebtStatCardData(
        label: '还款日',
        icon: LucideIcons.calendarClock,
        value: repaymentDay != null ? '每月 $repaymentDay 日' : '—',
        sub: repaymentDay != null ? '到期还款' : '未设置',
      ),
      DebtStatCardData(
        label: '信用额度',
        icon: LucideIcons.creditCard,
        value: limit > 0 ? sharedFmtSymbol(limit, preferred) : '—',
        sub: limit > 0
            ? '尾号 ${acct.cardNumberTail.isEmpty ? "—" : acct.cardNumberTail}'
            : '未设置额度',
      ),
      DebtStatCardData(
        label: '利用率',
        icon: LucideIcons.gauge,
        value: utilPct != null ? '$utilPct%' : '—',
        sub: _utilizationLabel(util),
        valueColor: utilColor,
      ),
    ];
    final w = MediaQuery.of(context).size.width;
    final isTablet = w <= 900;
    return GridView.count(
      key: const ValueKey('creditCardStatsRow'),
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      crossAxisCount: isTablet ? 2 : 4,
      mainAxisSpacing: 13,
      crossAxisSpacing: 13,
      mainAxisExtent: 140,
      // F82:每一张卡套一层登记处。
      children: [
        for (final s in stats)
          SelectionTrackerScope(child: _CcStatCard(data: s)),
      ],
    );
  }

  String _preferredOf(BuildContext context) {
    final bloc = context.read<CurrencyBloc>();
    return bloc.state.preferred;
  }

  /// 利用率三档语义色:健康绿 / 适中 accent / 偏高红(F4-P2:context 化,
  /// 暗色跟随主题)。
  Color? _utilizationColor(BuildContext context, double? util) {
    if (util == null) return null;
    if (util < 0.30) return context.yucai.positive;
    if (util < 0.70) return context.yucai.accent;
    return context.yucai.negative;
  }

  String _utilizationLabel(double? util) {
    if (util == null) return '未设额度';
    if (util < 0.30) return '使用健康';
    if (util < 0.70) return '使用适中';
    return '使用偏高';
  }

  Account _emptyAccount(String id) => Account(
        id: id,
        name: '',
        accountType: AccountType.liability,
        category: AccountCategory.creditCard,
        currencyCode: 'CNY',
        initialBalanceCents: 0,
        currentBalanceCents: 0,
        ownership: Ownership.personal,
        status: AccountStatus.active,
      );
}

/// 信用卡 StatRow 单卡(复用 DebtStatCardData;valueColorOverride 支持利用率语义色)。
class _CcStatCard extends StatelessWidget {
  const _CcStatCard({required this.data});
  final DebtStatCardData data;

  @override
  Widget build(BuildContext context) {
    return DataCard(
      padding: const EdgeInsets.fromLTRB(16, 15, 16, 15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(data.icon, size: 13, color: context.yucai.accent),
              const SizedBox(width: 6),
              Expanded(
                child: Text(data.label,
                    style: TextStyle(
                        fontSize: 11.5, color: context.yucai.muted)),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(data.value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.01,
                color: data.valueColor ?? context.yucai.fg,
                fontFeatures: AppTypography.tabularFigures,
              )),
          const SizedBox(height: 4),
          Text(data.sub,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: 11,
                  color: context.yucai.muted,
                  fontFeatures: AppTypography.tabularFigures)),
        ],
      ),
    );
  }
}
