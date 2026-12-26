/// F77 提前结清对话框(借款与借出款详情页共用,任务 9 挂到悬浮簇的
/// 「提前结清」圆钮上):收集结清日、还款/收款账户、结清利息三样东西,实时
/// 估算并展示结清金额与拆解小字,确认后把三样东西经 [onSubmit] 交回页面。
/// 记交易、改期次是数据层的事;发事件、关对话框是任务 9 的事 —— 本组件不碰
/// 数据库,确认后不自己关自己。
library;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:yucai_client/account/domain/entities/account_entity.dart';
import 'package:yucai_client/core/theme/app_design.dart';
import 'package:yucai_client/core/widgets/debt_list_widgets.dart';
import 'package:yucai_client/core/widgets/debt_view_semantics.dart';
import 'package:yucai_client/currency/domain/currency_convert.dart';
import 'package:yucai_client/debt/domain/early_settlement.dart';
import 'package:yucai_client/debt/domain/entities/debt_entity.dart';
import 'package:yucai_client/debt/presentation/widgets/interest_rule_field.dart';

/// 单栏结清对话框(520 宽,照 BankPlanImportDialog 的范本;design L11):
/// 标题 + 副行 → 结清日 / 账户 → 剩余只读行 + 结清利息(带拆解小字)→
/// 浅底金额块 → 说明句 → 取消 / 确认结清。借入 / 借出的用词全部经 [sem]
/// 注入,本组件不按 `debt.type` 分支写死文字。
class EarlySettlementDialog extends StatefulWidget {
  const EarlySettlementDialog({
    super.key,
    required this.debt,
    required this.schedule,
    required this.accounts,
    required this.preferred,
    required this.sem,
    required this.today,
    required this.onSubmit,
  });

  final Debt debt;
  final List<PaymentEntry> schedule;
  final List<Account> accounts;
  final String preferred;
  final DebtViewSemantics sem;

  /// 「今天」:任务 9 的页面传 `DateTime.now()`,测试传固定日期;取年月日
  /// 后使用(裁定 5)。
  final DateTime today;

  /// 确认结清:恰好在确认钮被点的时候调用一次。
  final void Function({
    required DateTime settlementDate,
    required String counterAccountId,
    required int interestCents,
  })
  onSubmit;

  @override
  State<EarlySettlementDialog> createState() => _EarlySettlementDialogState();
}

class _EarlySettlementDialogState extends State<EarlySettlementDialog> {
  final _interestCtrl = TextEditingController();
  String _accountId = '';

  /// 结清日:始终 UTC 零点;默认今天(裁定 5)。
  late DateTime _settleDate;

  /// 上一次被接受的估算的默认利息(分);估算被拒绝时是 null —— 改结清日时
  /// 用它判「利息框有没有被手改过」(裁定 2)。
  int? _lastDefaultCents;

  @override
  void initState() {
    super.initState();
    _settleDate = DateTime.utc(
      widget.today.year,
      widget.today.month,
      widget.today.day,
    );
    // 估算被接受时,利息框的初始文字就是默认利息;被拒绝时没有默认值可谈。
    final est = _estimate();
    if (est.rejection == null) {
      _interestCtrl.text = _fmtEditable(est.defaultInterestCents);
      _lastDefaultCents = est.defaultInterestCents;
    }
    // 默认不选;配置过回款/收款账户、且它在账户列表里时默认选它(裁定 8)。
    final preferredId = widget.debt.collectionAccountId;
    if (preferredId != null &&
        preferredId.isNotEmpty &&
        widget.accounts.any((a) => a.id == preferredId)) {
      _accountId = preferredId;
    }
  }

  @override
  void dispose() {
    _interestCtrl.dispose();
    super.dispose();
  }

  /// 取日粒度日期的年月日,组成 UTC 零点。
  DateTime _day(DateTime d) => DateTime.utc(d.year, d.month, d.day);

  /// 写进利息框的默认利息:两位小数、**不带千分位** —— 框里的文字要能被
  /// _parseInterestCents 原样解析回来(带逗号的 '1,610.35' 不是数字);
  /// 拆解小字照裁定 9 用 sharedFmtAmtNoSymbol。
  String _fmtEditable(int cents) {
    final abs = cents.abs();
    return '${abs ~/ 100}.${(abs % 100).toString().padLeft(2, '0')}';
  }

  /// 改结清日就重新估算(年利率是小数,0.144 存 14.4%;「今天」取年月日
  /// 组成 UTC 零点再传 —— 裁定 5)。
  EarlySettlementEstimate _estimate() => estimateEarlySettlement(
    schedule: widget.schedule,
    annualRatePercent: widget.debt.interestRate * 100,
    startDate: widget.debt.startDate,
    settlementDate: _settleDate,
    today: _day(widget.today),
  );

  /// 日期框的可选范围(裁定 6):上限是今天;下限是有已还期次时取最后一个
  /// 已还期次的还款日本身、否则起息日(起始日的次日),再和今天取小。
  DateTime get _firstDate {
    final upper = _day(widget.today);
    final paidDates = [
      for (final e in widget.schedule)
        if (e.paid) _day(e.paymentDate),
    ]..sort();
    final lower = paidDates.isEmpty
        ? DateTime.utc(
            widget.debt.startDate.year,
            widget.debt.startDate.month,
            widget.debt.startDate.day + 1,
          )
        : paidDates.last;
    return lower.isAfter(upper) ? upper : lower;
  }

  Future<void> _pickDate() async {
    final upper = _day(widget.today);
    final lower = _firstDate;
    // initialDate 必须落在范围内(默认今天本来就在;防御性夹一下)。
    final initial = _settleDate.isBefore(lower)
        ? lower
        : _settleDate.isAfter(upper)
        ? upper
        : _settleDate;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: lower,
      lastDate: upper,
    );
    if (picked == null) return;
    _applyDate(DateTime.utc(picked.year, picked.month, picked.day));
  }

  /// 换结清日:重新估算;没手改过就把利息框换成新的默认值,手改过就保留。
  void _applyDate(DateTime date) {
    final wasManual =
        _lastDefaultCents != null && _parseInterestCents() != _lastDefaultCents;
    setState(() {
      _settleDate = date;
      final est = _estimate();
      if (est.rejection == null) {
        if (!wasManual) {
          _interestCtrl.text = _fmtEditable(est.defaultInterestCents);
        }
        _lastDefaultCents = est.defaultInterestCents;
      } else {
        _lastDefaultCents = null;
      }
    });
  }

  /// 利息框可接受的上限(元):一万亿(F77 评审修复)。远高于任何真实的利息,
  /// 又小到乘 100 转成分之后仍在 double 的精确整数范围内;再大的有限数转成分
  /// 会在结清金额的加法里溢出,一律按「不是数字」挡掉。
  static const double _maxInterestInput = 1e12;

  /// 利息框的解析(裁定 4):空串按 0;不是数字 → null;数字 → (v*100).round()。
  /// F77 评审修复:double.tryParse 还接受 'NaN'/'Infinity'/'1e999' 这类字面量
  /// (解析出来不是有限数,.round() 会抛 UnsupportedError 让对话框崩溃),所以
  /// tryParse 之后加两道闸 —— 一挡非有限数,二挡超过 [_maxInterestInput] 的
  /// 输入 —— 都返回 null,走已有的「利息必须是数字」文案,不新增文案。科学
  /// 计数法('1e2')照 double.tryParse 的结果算,不另挡。
  int? _parseInterestCents() {
    final s = _interestCtrl.text.trim();
    if (s.isEmpty) return 0;
    final v = double.tryParse(s);
    if (v == null || !v.isFinite || v.abs() > _maxInterestInput) return null;
    return (v * 100).round();
  }

  @override
  Widget build(BuildContext context) {
    final sem = widget.sem;
    final est = _estimate();
    final accepted = est.rejection == null;
    final interestCents = _parseInterestCents();
    // 副行与说明句里的「剩余 N 期」从期表自己数(被拒绝的估算里是空的)。
    final unpaidCount = widget.schedule.where((e) => !e.paid).length;
    // 结清金额 = 剩余本金 + 结清利息;估算被拒绝或利息无效时显示「—」。
    final settlementTotal =
        accepted && interestCents != null && interestCents >= 0
        ? widget.debt.remainingPrincipalCents + interestCents
        : null;
    // 拆解小字(裁定 9):金额不带货币符号,日息与 F76 同一写法。
    final tailSeg =
        '尾段 ${sharedFmtAmtNoSymbol(est.tailPrincipalCents)} × ${formatDailyRatePercent(widget.debt.interestRate * 100)}% × ${est.days} 天 = ${sharedFmtAmtNoSymbol(est.tailInterestCents)}';
    // 尾段本金是 0 时省掉「+ 尾段 …」那一段(裁定 9)。
    final breakdown = est.duePeriods.isEmpty
        ? '估算:$tailSeg(算到结清日的前一天)。${sem.settleEstimateBasis},可以改。'
        : est.tailPrincipalCents == 0
        ? '估算:已到期 ${est.duePeriods.length} 期的利息 ${sharedFmtAmtNoSymbol(est.dueInterestCents)}(算到结清日的前一天)。${sem.settleEstimateBasis},可以改。'
        : '估算:已到期 ${est.duePeriods.length} 期的利息 ${sharedFmtAmtNoSymbol(est.dueInterestCents)} + $tailSeg(算到结清日的前一天)。${sem.settleEstimateBasis},可以改。';
    // 「手改过」不另设标记:框里的钱(分)≠ 当前的默认利息就是手改过;改回
    // 默认值就回到正常的拆解小字(裁定 2)。
    final manual = interestCents != est.defaultInterestCents;
    // 不能确认的三种情形,原因写在字段下面(裁定 4)。
    final interestError = interestCents == null
        ? '利息必须是数字'
        : interestCents < 0
        ? '利息不能是负数'
        : null;
    final accountError = _accountId.isEmpty ? sem.settleAccountRequired : null;
    // 确认钮只有在「估算被接受、利息不小于 0、选了账户」三件事同时成立时能点
    // (裁定 10)。
    final canSubmit =
        accepted &&
        interestCents != null &&
        interestCents >= 0 &&
        _accountId.isNotEmpty;
    // 选中账户框下的小字:余额 {金额}(裁定 8)。
    final selected = widget.accounts.where((a) => a.id == _accountId).toList();
    return AlertDialog(
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('提前结清'),
          const SizedBox(height: 4),
          Text(
            '${widget.debt.counterparty} · 剩余 $unpaidCount 期',
            style: TextStyle(fontSize: 12.5, color: context.yucai.muted),
          ),
        ],
      ),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '结清日 *',
                style: TextStyle(fontSize: 12, color: context.yucai.muted),
              ),
              const SizedBox(height: 7),
              InputDecorator(
                decoration: InputDecoration(
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                    borderSide: BorderSide(color: context.yucai.border),
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  // 结清日不合法:估算的拒绝文案写在日期框下面,红描边。
                  errorText: accepted ? null : est.rejectionMessage,
                  suffixIcon: const Icon(LucideIcons.calendar, size: 18),
                ),
                child: InkWell(
                  onTap: _pickDate,
                  child: Text(sharedFmtDate(_settleDate)),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                '${sem.settleAccountLabel} *',
                style: TextStyle(fontSize: 12, color: context.yucai.muted),
              ),
              const SizedBox(height: 7),
              DropdownButtonFormField<String>(
                initialValue: _accountId.isEmpty ? null : _accountId,
                decoration: InputDecoration(
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                    borderSide: BorderSide(color: context.yucai.border),
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  errorText: accountError,
                ),
                items: widget.accounts.isEmpty
                    ? const [DropdownMenuItem(value: '', child: Text('无可用账户'))]
                    : [
                        for (final a in widget.accounts)
                          DropdownMenuItem(
                            value: a.id,
                            child: Text(
                              '${a.name}（余额 ${sharedFmtSymbol(a.currentBalanceCents, a.currencyCode)}）',
                            ),
                          ),
                      ],
                onChanged: (v) {
                  if (v != null) setState(() => _accountId = v);
                },
              ),
              if (selected.isNotEmpty) ...[
                const SizedBox(height: 7),
                Text(
                  '余额 ${sharedFmtSymbol(selected.first.currentBalanceCents, selected.first.currencyCode)}',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: context.yucai.muted,
                    fontFeatures: AppTypography.tabularFigures,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    sem.settleRemainingLabel,
                    style: TextStyle(fontSize: 12, color: context.yucai.muted),
                  ),
                  // 只读行用债务自己的剩余本金:被拒绝的估算里这个数是 0。
                  Text(
                    sharedFmtSymbol(
                      widget.debt.remainingPrincipalCents,
                      widget.preferred,
                    ),
                    style: TextStyle(
                      fontSize: 13,
                      color: context.yucai.fg,
                      fontFeatures: AppTypography.tabularFigures,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                '结清利息 *',
                style: TextStyle(fontSize: 12, color: context.yucai.muted),
              ),
              const SizedBox(height: 7),
              TextField(
                controller: _interestCtrl,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                    borderSide: BorderSide(color: context.yucai.border),
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  prefixText: currencySymbol(widget.preferred),
                  errorText: interestError,
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 7),
              // 被拒绝时没有默认值可谈,小字不显示拆解(裁定 3)。
              if (interestError == null && accepted)
                Text(
                  manual
                      ? '按结清日估算 ${sharedFmtAmtNoSymbol(est.defaultInterestCents)} · 已手改'
                      : breakdown,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: context.yucai.muted,
                    fontFeatures: AppTypography.tabularFigures,
                  ),
                ),
              const SizedBox(height: 16),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: context.yucai.accentSoft,
                  border: Border.all(color: context.yucai.accentSoft),
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '结清金额',
                      style: TextStyle(
                        fontSize: 12,
                        color: context.yucai.muted,
                      ),
                    ),
                    const SizedBox(height: 7),
                    Text(
                      settlementTotal == null
                          ? '—'
                          : sharedFmtSymbol(settlementTotal, widget.preferred),
                      style: TextStyle(
                        color: context.yucai.accent,
                        fontSize: 28,
                        fontWeight: FontWeight.w700,
                        fontFeatures: AppTypography.tabularFigures,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '= ${sem.settleRemainingLabel} + 结清利息',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: context.yucai.muted,
                        fontFeatures: AppTypography.tabularFigures,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Text(
                '确认后:剩余 $unpaidCount 期全部转为${sem.settleDoneWord},记一笔「提前结清 ${widget.debt.counterparty}」。记错了,删除那笔交易就能撤销。',
                style: TextStyle(fontSize: 11.5, color: context.yucai.muted),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        ElevatedButton(
          // canSubmit 已保证 interestCents 非空且不小于 0(经 canSubmit 的
          // 判空在此保持非空提升)。对话框不在确认后自己关自己(裁定 11)。
          onPressed: canSubmit
              ? () => widget.onSubmit(
                  settlementDate: _settleDate,
                  counterAccountId: _accountId,
                  interestCents: interestCents,
                )
              : null,
          style: ElevatedButton.styleFrom(
            backgroundColor: context.yucai.accent,
            foregroundColor: context.yucai.onAccent,
          ),
          child: const Text('确认结清'),
        ),
      ],
    );
  }
}
