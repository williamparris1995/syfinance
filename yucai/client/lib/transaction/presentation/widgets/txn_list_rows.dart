// F84:交易列表的两种行——宽表行(桌面那种,带右键菜单与删除流程)和卡片行
// (手机那种,只有单击),连同它们的零件。2026-12-24 从交易记录页的页面文件里
// 原样搬来(只改名字和引用),交易记录页和账户详情页的「近期交易」共用。
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:design_kit/design_kit.dart';

import 'package:yucai_client/account/domain/entities/account_entity.dart';
import 'package:yucai_client/account/domain/value_objects.dart';
import 'package:yucai_client/core/di/injection.dart';
import 'package:yucai_client/core/selection/copy_markers.dart';
import 'package:yucai_client/core/session_mode/online_mode.dart';
import 'package:yucai_client/core/theme/app_design.dart';
import 'package:yucai_client/core/widgets/app_toast.dart';
import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_removal_listener.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_repository.dart';
import 'package:yucai_client/transaction/domain/value_objects.dart';
import 'package:yucai_client/transaction/presentation/widgets/settlement_delete_confirm.dart';
import 'package:yucai_client/transaction/presentation/widgets/txn_category_icon.dart';
import 'package:yucai_client/transaction/presentation/widgets/txn_split_summary.dart';
import 'package:yucai_client/transaction/presentation/widgets/txn_view_calc.dart';

class TxnWideRow extends StatefulWidget {
  const TxnWideRow({
    super.key,
    required this.txn,
    required this.accountNameOf,
    required this.accountOf,
    required this.onOpenDetail,
    this.onDeleted,
    this.currencySymbol = '¥',
  });

  final Transaction txn;
  final String Function(String id) accountNameOf;
  final Account? Function(String id) accountOf;
  final ValueChanged<String> onOpenDetail;

  /// 行里金额的货币符号(F84 整功能评审 A-Sp-1、B-Sp-1):缺省是交易记录页
  /// 一直以来的写法(¥);账户详情页按账户的币种传进来——换成本部件之前,
  /// 那一页的行就是照账户币种写的。
  final String currencySymbol;

  /// 反馈1b:右键删除成功后的列表回拉(页面注入 _reloadAfterMutation,
  /// 保留当前筛选 —— 与 didPopNext 回拉同语义)。
  final VoidCallback? onDeleted;

  @override
  State<TxnWideRow> createState() => _TxnWideRowState();
}

/// F77(7/10) 改有状态:登录在线时初始化查一次本行的结清关联(右键「删除」
/// 置灰依据);本机模式不查,点「删除」时现查一次(离线允许删,但结清交易
/// 要弹结清专用确认框)。
class _TxnWideRowState extends State<TxnWideRow> {
  /// F77:初始化查到的结清关联(登录在线且查到才非空)。
  SettlementLink? _settlementLink;

  // 部件上的入参在 State 里按原来的名字取:下面 build 与两个零件的写法
  // 一字不动(F84 从页面文件原样搬来的那段)。
  Transaction get txn => widget.txn;
  Account? Function(String id) get accountOf => widget.accountOf;
  String Function(String id) get accountNameOf => widget.accountNameOf;
  ValueChanged<String> get onOpenDetail => widget.onOpenDetail;
  String get currencySymbol => widget.currencySymbol;
  VoidCallback? get onDeleted => widget.onDeleted;

  @override
  void initState() {
    super.initState();
    _initSettlementLink();
  }

  /// F77:只有登录在线且端口已注册才查一次;本机模式(游客/登录离线)
  /// 一条查询都不发。查到再 setState(先判 mounted);查询抛错按查不到处理。
  Future<void> _initSettlementLink() async {
    final lookup = settlementLookupOrNull();
    if (!isBoundOnline() || lookup == null) return;
    SettlementLink? link;
    try {
      link = await lookup.settlementLinkFor(widget.txn.id);
    } catch (_) {
      return;
    }
    if (!mounted || link == null) return;
    setState(() => _settlementLink = link);
  }

  /// 反馈1b:右键「复制备注」—— Clipboard 直写(先例 feedback_launcher
  /// Clipboard.setData;本文件 TagRepository/TransactionRepository getIt
  /// 直取同款 widget 层先例)。
  void _copyNote(BuildContext context) {
    Clipboard.setData(ClipboardData(text: txn.description));
    AppToast.show(context, '已复制备注', type: ToastType.success);
  }

  /// F77:先取结清关联(初始化查到的那份,没有就现查一次),再走共用的
  /// [confirmDeleteTransaction](结清交易换结清专用文案);取到结清关联且
  /// 登录在线时直接返回(双保险,不弹框 —— 仓库层本就会拒绝)。
  Future<SettlementLink?> _currentSettlementLink() async {
    final cached = _settlementLink;
    if (cached != null) return cached;
    final lookup = settlementLookupOrNull();
    if (lookup == null) return null;
    try {
      return await lookup.settlementLinkFor(widget.txn.id);
    } catch (_) {
      return null;
    }
  }

  /// 反馈1b:右键「删除」—— 执行走 repo.delete(直连;列表 bloc 的
  /// _onDelete 是详情页状态机,不复用),成功后 toast + 回拉列表。
  Future<void> _delete(BuildContext context) async {
    final link = await _currentSettlementLink();
    if (!context.mounted) return;
    if (link != null && isBoundOnline()) return;
    final ok = await confirmDeleteTransaction(context,
        description: widget.txn.description, link: link);
    if (ok != true || !context.mounted) return;
    final result = await getIt<TransactionRepository>().delete(widget.txn.id);
    if (!context.mounted) return;
    result.fold(
      (failure) => AppToast.show(context, failure.displayMessage,
          type: ToastType.error),
      (_) {
        AppToast.show(context, '已删除', type: ToastType.success);
        widget.onDeleted?.call();
      },
    );
  }

  /// 转账判定（两条 entry 且两端账户都是 asset）。
  @override
  Widget build(BuildContext context) {
    // 底层计算单源(txn_view_calc,2026-10-26):flavour/账户格/转账判定
    // 不再持有本地副本。
    final flavour = txnFlavourOf(txn, accountOf);
    final amount = txn.totalDebitCents; // 表格用主金额（借方合计）展示
    final cell = _resolveAccountCell();

    // 反馈1b:行右键场景菜单 —— 编辑复用既有 /transactions/:id/edit 路由;
    // 复制/删除见上;共享组件 ContextMenuRegion。两类先例面之一,不铺开。
    //
    // F81:四项自上而下是编辑、复制交易、复制备注、删除。「复制交易」与
    // 详情页悬浮簇的同名项是同一条路(ADR-11):打开「记一笔」的新建表单,
    // 把这一笔带过去。
    //
    // F82:整行打「一行」的标记,复制出来占一行、格间是制表符;描述与下面的
    // 小字这个格打「格」的标记。账户格前面的头像字是普通文字,不参与选字;
    // 分类图标和行尾的按钮是 Icon 部件,框架本来不给它们登记选区。右键落在
    // 选中的文字上时弹选区菜单,由页面级组件统一裁决
    // (design ADR-6、ADR-7):外面有了宿主,行上的右键菜单挂载区把自己登记
    // 给页面,不挂手势。
    // F77:查到了结清关联 → 「删除」置灰,后面加一项不可点的说明行。
    return CopyRow(
      child: ContextMenuRegion(
        items: [
          MenuItemData(
            label: '编辑',
            icon: LucideIcons.pencil,
            onTap: () => context.push('/transactions/${txn.id}/edit'),
          ),
          MenuItemData(
            label: '复制交易',
            icon: LucideIcons.copyPlus,
            onTap: () => context.push('/transactions/new', extra: txn),
          ),
          MenuItemData(
            label: '复制备注',
            icon: LucideIcons.copy,
            onTap: () => _copyNote(context),
          ),
          MenuItemData(
            label: '删除',
            icon: LucideIcons.trash2,
            destructive: true,
            enabled: _settlementLink == null,
            onTap: () => _delete(context),
          ),
          if (_settlementLink != null)
            MenuItemData(
              label: kSettlementDeleteOnlineNote,
              icon: LucideIcons.info,
              enabled: false,
              onTap: () {},
            ),
        ],
        child: InkWell(
          onTap: () => onOpenDetail(txn.id),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.sm + 2,
            ),
            child: Row(
              children: [
                SizedBox(
                  width: 56,
                  child: Text(
                    _formatDate(txn.transactionDate),
                    style: TextStyle(
                      color: context.yucai.muted,
                      fontSize: 13,
                      fontFeatures: AppTypography.tabularFigures,
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  flex: 3,
                  child: _TxMain(
                    description: txn.description,
                    flavour: flavour,
                    secondary: _withSplitLine(
                      _secondaryLine(cell),
                      txn,
                      accountOf,
                      currencySymbol,
                    ),
                    category: cell.categoryAccount,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                SizedBox(
                  width: 100,
                  child: _CategoryChip(account: cell.categoryAccount),
                ),
                const SizedBox(width: AppSpacing.sm),
                SizedBox(
                  width: 120,
                  child: cell.isTransfer
                      ? _TransferAccounts(
                          fromLabel: cell.fromLabel,
                          toLabel: cell.toLabel,
                        )
                      : _AccountTag(
                          label: cell.primaryLabel,
                          account: accountOf(cell.primaryAccountId),
                        ),
                ),
                const SizedBox(width: AppSpacing.sm),
                SizedBox(
                  width: 110,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: Text(
                      _formatCents(
                        amount,
                        signed: true,
                        symbol: currencySymbol,
                      ),
                      style: TextStyle(
                        color: _amountColor(context, flavour),
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        fontFeatures: AppTypography.tabularFigures,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                SizedBox(
                  width: 36,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: _RowOpMenu(onTap: () => onOpenDetail(txn.id)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 副标题：转账 from → to；非转账用主账户名。
  String _secondaryLine(_AccountCell cell) {
    if (cell.isTransfer) {
      return '${cell.fromLabel} → ${cell.toLabel}';
    }
    return cell.primaryLabel;
  }

  /// 解析账户列内容:计算走 [txnAccountCellOf] 单源,这里只做名称映射。
  _AccountCell _resolveAccountCell() {
    final c = txnAccountCellOf(txn, accountOf);
    if (c.isTransfer) {
      return _AccountCell.transfer(
        accountNameOf(c.fromAccountId),
        accountNameOf(c.toAccountId),
      );
    }
    return _AccountCell.single(
      accountNameOf(c.primaryAccountId),
      c.categoryAccount,
      c.primaryAccountId,
    );
  }
}

/// 账户列解析结果。
class _AccountCell {
  _AccountCell.transfer(this.fromLabel, this.toLabel)
    : primaryLabel = fromLabel,
      primaryAccountId = '',
      categoryAccount = null;
  _AccountCell.single(
    this.primaryLabel,
    this.categoryAccount,
    this.primaryAccountId,
  ) : fromLabel = '',
      toLabel = '';

  final String primaryLabel;
  final String primaryAccountId;
  final String fromLabel;
  final String toLabel;
  final Account? categoryAccount;
  bool get isTransfer => fromLabel.isNotEmpty;
}

/// 转账双账户：from → to + 箭头。
class _TransferAccounts extends StatelessWidget {
  const _TransferAccounts({required this.fromLabel, required this.toLabel});
  final String fromLabel;
  final String toLabel;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: _AccountTag(label: fromLabel, account: null)),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 4),
          child: Icon(
            LucideIcons.arrowRight,
            size: 14,
            color: context.yucai.muted,
          ),
        ),
        Flexible(child: _AccountTag(label: toLabel, account: null)),
      ],
    );
  }
}

/// 交易主信息：图标圆角块 + 描述 + 副标题。
///
/// F82:描述与副标题上下叠在同一个格里,打「格」的标记(复制出来这两行之间
/// 用空格连接);图标盒不参与选字。
class _TxMain extends StatelessWidget {
  const _TxMain({
    required this.description,
    required this.flavour,
    required this.secondary,
    this.category,
  });

  final String description;
  final TxnFlavour flavour;
  final String secondary;
  final Account? category;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        _TxIconBox(
          flavour: flavour,
          category: category,
          description: description,
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: CopyCell(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  description.isEmpty ? '(无描述)' : description,
                  style: TextStyle(
                    color: context.yucai.fg,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
                if (secondary.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    secondary,
                    style: TextStyle(color: context.yucai.muted, fontSize: 12),
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _TxIconBox extends StatelessWidget {
  const _TxIconBox({
    required this.flavour,
    this.category,
    this.description = '',
  });
  final TxnFlavour flavour;
  final Account? category;
  final String description;

  /// F4-P2:原 getter 改方法补 context 收线;icon 底由语义令牌 10% 派生
  /// (原 v1 绿/红 10% 透底,暗色跟随主题)。
  (Color, Color, IconData) _styling(BuildContext context) {
    // icon 对齐 OD thin-stroke per-category lucide（餐饮 utensils / 购物
    // shopping-bag / 交通 car / 工资 banknote …）；传入 description 让同名分类
    // 下不同商户也能差异化（餐饮+星巴克 → coffee，餐饮+望江楼 → utensils）。
    switch (flavour) {
      case TxnFlavour.income:
        return (
          context.yucai.positive,
          context.yucai.positive.withValues(alpha: 0.10),
          txnCategoryIcon(flavour, category, description: description),
        );
      case TxnFlavour.expense:
        return (
          context.yucai.negative,
          context.yucai.negative.withValues(alpha: 0.10),
          txnCategoryIcon(flavour, category, description: description),
        );
      case TxnFlavour.transfer:
        return (
          context.yucai.accent,
          context.yucai.accentSoft,
          LucideIcons.arrowLeftRight,
        );
      case TxnFlavour.compound:
        return (
          context.yucai.accent,
          context.yucai.accentSoft,
          LucideIcons.receipt,
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final (fg, bg, icon) = _styling(context);
    return Container(
      width: 34,
      height: 34,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(icon, size: 16, color: fg),
    );
  }
}

class _CategoryChip extends StatelessWidget {
  const _CategoryChip({required this.account});
  final Account? account;

  @override
  Widget build(BuildContext context) {
    if (account == null) return const SizedBox.shrink();
    // 显示账户名(餐饮/购物/工资)而非 category.label(分类账户 category 可能是
    // savings/other,不代表分类语义)。
    final label = account!.name;
    final isIncomeType = account!.accountType == AccountType.income;
    final isExpenseType = account!.accountType == AccountType.expense;
    final fg = isIncomeType
        ? context.yucai.positive
        : (isExpenseType ? context.yucai.negative : context.yucai.muted);
    // chip 底由语义令牌 10% 派生(原 v1 绿/红 10% 透底,暗色跟随主题)。
    final bg = isIncomeType
        ? context.yucai.positive.withValues(alpha: 0.10)
        : (isExpenseType
              ? context.yucai.negative.withValues(alpha: 0.10)
              : context.yucai.surfaceAlt);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: fg.withValues(alpha: 0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: fg, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              style: TextStyle(
                color: fg,
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

class _AccountTag extends StatelessWidget {
  const _AccountTag({required this.label, required this.account});
  final String label;
  final Account? account;

  @override
  Widget build(BuildContext context) {
    if (label.isEmpty) return const SizedBox.shrink();
    final ab = label.isNotEmpty ? label.characters.first : '';
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // F82:头像字(账户名的第一个字)不参与选字。
        SelectionContainer.disabled(
          child: Container(
            width: 20,
            height: 20,
            decoration: BoxDecoration(
              color: context.yucai.surfaceAlt,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: context.yucai.border),
            ),
            alignment: Alignment.center,
            child: Text(
              ab,
              style: TextStyle(
                color: context.yucai.muted,
                fontSize: 10,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            label,
            style: TextStyle(color: context.yucai.fg, fontSize: 13),
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}

class _RowOpMenu extends StatelessWidget {
  const _RowOpMenu({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Padding(
          padding: EdgeInsets.all(4),
          child: Icon(
            LucideIcons.moreHorizontal,
            size: 16,
            color: context.yucai.muted,
          ),
        ),
      ),
    );
  }
}

/// 分腿摘要(2026-10-26):还贷类交易副行尾拼「本金 x · 利息 y(· 贴息 z)」。
/// 无分腿(普通交易)原样返回,零扰动。金额的符号跟着行走([currencySymbol],
/// F84 整功能评审 A-Sp-1、B-Sp-1)。
String _withSplitLine(
  String secondary,
  Transaction txn,
  Account? Function(String) accountOf,
  String currencySymbol,
) {
  final split = txnSplitOf(txn, accountOf);
  if (split == null) return secondary;
  final label = txnSplitLabel(split, currencySymbol);
  return secondary.isEmpty ? label : '$secondary · $label';
}

class TxnCardRow extends StatelessWidget {
  const TxnCardRow({
    super.key,
    required this.txn,
    required this.accountNameOf,
    required this.accountOf,
    required this.onTap,
    this.currencySymbol = '¥',
    this.byDate = true,
  });

  final Transaction txn;
  final String Function(String id) accountNameOf;
  final Account? Function(String id) accountOf;
  final VoidCallback onTap;

  /// 行里金额的货币符号,同 [TxnWideRow.currencySymbol]。
  final String currencySymbol;

  /// 列表是不是按日期排序(F84 整功能评审 B-Sp-2):是的话日期在日表头里,
  /// 行上只写时间;不是的话列表平铺、没有日表头,日期写在行上。
  final bool byDate;

  /// HH:MM:优先 transactionTime,回退 transactionDate。
  String get _hhmm {
    final dt = txn.transactionTime ?? txn.transactionDate;
    return '${dt.hour.toString().padLeft(2, '0')}:'
        '${dt.minute.toString().padLeft(2, '0')}';
  }

  /// 行上「· …」那一段小字:按日期排序是时间(没有时间就不写);不按日期
  /// 排序是「MM-dd」,有时间再接「· HH:mm」。
  String? get _whenLabel {
    final time = txn.transactionTime;
    if (byDate) return time == null ? null : '· $_hhmm';
    final date = _formatDate(txn.transactionDate);
    return time == null ? '· $date' : '· $date · $_hhmm';
  }

  @override
  Widget build(BuildContext context) {
    // 底层计算单源(txn_view_calc,2026-10-26):flavour/账户格/转账判定
    // 不再持有本地副本。
    final flavour = txnFlavourOf(txn, accountOf);
    final amount = txn.totalDebitCents;
    final cell = txnAccountCellOf(txn, accountOf);
    final isTransfer = cell.isTransfer;
    final split = txnSplitOf(txn, accountOf);
    final fromLabel = isTransfer ? accountNameOf(cell.fromAccountId) : '';
    final toLabel = isTransfer ? accountNameOf(cell.toAccountId) : '';
    final singleLabel = isTransfer ? '' : accountNameOf(cell.primaryAccountId);

    // F82:整张卡打「一行」的标记,复制出来占一行;头像字在 _AccountTag 里排除,
    // 图标盒是 Icon 部件,不进选区。
    return CopyRow(
      child: MouseRegion(
        // F84 整功能评审 A-Sp-2:卡片行原是手机上的,现在也在桌面上用
        // (1440 / 1280 宽的缺省形态)——鼠标放上去是手形,看得出能点;触摸屏
        // 没有光标,样子不变。
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: onTap,
          child: Container(
            margin: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm,
              vertical: AppSpacing.xs,
            ),
            padding: const EdgeInsets.all(AppSpacing.sm),
            decoration: BoxDecoration(
              color: context.yucai.surface,
              borderRadius: AppRadius.smBorder,
              border: Border.all(color: context.yucai.border),
            ),
            child: Row(
              children: [
                _TxIconBox(
                  flavour: flavour,
                  category: cell.categoryAccount,
                  description: txn.description,
                ),
                const SizedBox(width: AppSpacing.sm),
                // F82:描述与它下面的账户、时间、分腿小字是叠在一个格里的几行字,
                // 打格标记(与桌面行的描述格一致,FR-6):复制出来
                // 「午餐 招行卡 · 12:30」是一格。
                Expanded(
                  child: CopyCell(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          txn.description.isEmpty ? '(无描述)' : txn.description,
                          style: TextStyle(
                            color: context.yucai.fg,
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 4),
                        if (isTransfer)
                          Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 4,
                            runSpacing: 2,
                            children: [
                              _AccountTag(
                                label: fromLabel,
                                account: accountOf(
                                  txn.entries
                                      .firstWhere(
                                        (e) => e.creditCents > 0,
                                        orElse: () => txn.entries.first,
                                      )
                                      .accountId,
                                ),
                              ),
                              Padding(
                                padding: EdgeInsets.symmetric(horizontal: 2),
                                child: Icon(
                                  LucideIcons.arrowRight,
                                  size: 14,
                                  color: context.yucai.muted,
                                ),
                              ),
                              _AccountTag(
                                label: toLabel,
                                account: accountOf(
                                  txn.entries
                                      .firstWhere(
                                        (e) => e.debitCents > 0,
                                        orElse: () => txn.entries.last,
                                      )
                                      .accountId,
                                ),
                              ),
                              if (_whenLabel != null)
                                Text(
                                  _whenLabel!,
                                  style: TextStyle(
                                    color: context.yucai.muted,
                                    fontSize: 12,
                                  ),
                                ),
                              if (split != null)
                                Text(
                                  '· ${txnSplitLabel(split, currencySymbol)}',
                                  style: TextStyle(
                                    color: context.yucai.muted,
                                    fontSize: 11,
                                    fontFeatures: AppTypography.tabularFigures,
                                  ),
                                ),
                            ],
                          )
                        else
                          Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 6,
                            runSpacing: 2,
                            children: [
                              if (singleLabel.isNotEmpty)
                                _AccountTag(
                                  label: singleLabel,
                                  account: accountOf(
                                    txn.entries
                                        .firstWhere(
                                          (e) =>
                                              accountOf(
                                                e.accountId,
                                              )?.accountType ==
                                              AccountType.asset,
                                          orElse: () => txn.entries.first,
                                        )
                                        .accountId,
                                  ),
                                ),
                              if (_whenLabel != null)
                                Text(
                                  _whenLabel!,
                                  style: TextStyle(
                                    color: context.yucai.muted,
                                    fontSize: 12,
                                  ),
                                ),
                              if (split != null)
                                Text(
                                  '· ${txnSplitLabel(split, currencySymbol)}',
                                  style: TextStyle(
                                    color: context.yucai.muted,
                                    fontSize: 11,
                                    fontFeatures: AppTypography.tabularFigures,
                                  ),
                                ),
                            ],
                          ),
                      ],
                    ),
                  ),
                ),
                // 右侧:分类 chip + 金额
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    _CategoryChip(account: cell.categoryAccount),
                    const SizedBox(height: 4),
                    Text(
                      _formatCents(
                        amount,
                        signed: true,
                        symbol: currencySymbol,
                      ),
                      style: TextStyle(
                        color: _amountColor(context, flavour),
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        fontFeatures: AppTypography.tabularFigures,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String _formatDate(DateTime d) =>
    '${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

String _formatCents(int cents, {bool signed = false, String symbol = '¥'}) {
  final abs = cents.abs();
  final yuan = abs ~/ 100;
  final frac = (abs % 100).toString().padLeft(2, '0');
  final sign = signed && cents < 0 ? '-' : '';
  return '$sign$symbol$yuan.$frac';
}

/// F4-P2:顶层函数无 context → 补形参穿线;语义色走 context.yucai。
Color _amountColor(BuildContext context, TxnFlavour f) {
  switch (f) {
    case TxnFlavour.income:
      return context.yucai.positive;
    case TxnFlavour.expense:
      return context.yucai.negative;
    case TxnFlavour.transfer:
    case TxnFlavour.compound:
      return context.yucai.fg;
  }
}
