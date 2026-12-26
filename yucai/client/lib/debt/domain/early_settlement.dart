/// F77 提前结清:结清估算、摊利息、实还金额与少付利息的纯计算。
///
/// 「提前结清」= 一笔借款或借出款一次还清剩余全部。这里收领域层的四个纯函数:
/// 结清要不要拒、结清金额怎么拆、结清利息怎么摊回各期、结清后各期的实还口径
/// 与比原计划少付的利息。只依赖 Dart 自带能力与本模块的期次实体,数据层
/// (任务 4)与两个对话框(任务 8)共用。
library;

import 'dart:math';

import 'package:yucai_client/debt/domain/entities/debt_entity.dart';

/// 拒绝结清的原因(ADR-3)。
enum EarlySettlementRejection { afterToday, beforeLastPaid, beforeValueDate, noUnpaid }

/// 结清估算结果(照 design L2 的七步)。[rejection] 空 = 接受;被拒绝时其余
/// 字段都是零值或空表。
class EarlySettlementEstimate {
  const EarlySettlementEstimate({
    this.rejection,
    this.rejectionMessage,
    required this.remainingPrincipalCents,
    required this.unpaidPeriods,
    required this.duePeriods,
    required this.dueInterestCents,
    required this.lastPaidDate,
    required this.interestStartDate,
    required this.days,
    required this.tailPrincipalCents,
    required this.tailInterestCents,
    required this.defaultInterestCents,
    required this.settlementCents,
  });

  final EarlySettlementRejection? rejection;

  /// 拒绝时给人看的一句;接受时空。
  final String? rejectionMessage;

  /// 未还期次的本金合计(分)。
  final int remainingPrincipalCents;

  /// 未还的期次(按还款日、再按期表顺序排好)。
  final List<PaymentEntry> unpaidPeriods;

  /// 其中还款日不晚于结清日的(同序)。
  final List<PaymentEntry> duePeriods;

  /// 已到期期次的利息合计 = Σ(利息 − 优惠)。
  final int dueInterestCents;

  /// 最后一个已还期次的还款日;没有已还期次时空。
  final DateTime? lastPaidDate;

  /// 计息起点:最后已还与最后已到期里较晚的一天;两者都没有时是起始日的次日。
  final DateTime? interestStartDate;

  /// 结清日 − 计息起点(天)。
  final int days;

  /// 尾段本金 = 剩余本金 − 已到期期次的本金合计。
  final int tailPrincipalCents;

  /// 尾段利息 = round(尾段本金 × 年利率% ÷ 100 ÷ 360 × 天数)。
  final int tailInterestCents;

  /// 默认利息 = 已到期利息合计 + 尾段利息。
  final int defaultInterestCents;

  /// 结清金额 = 剩余本金 + 默认利息。
  final int settlementCents;
}

/// 取日粒度日期的年月日,组成 UTC 零点(只取年月日,不做时区换算;与 F76
/// 引擎同一个办法)。表单给的本地时区日期、数据层给的 UTC 日期,混着相减会
/// 差出几个小时,`inDays` 截断后天数就错了。
DateTime _day(DateTime d) => DateTime.utc(d.year, d.month, d.day);

/// 期次先按规整后的还款日、再按期表顺序排好(稳定排序)。
List<PaymentEntry> _sortedByPaymentDate(List<PaymentEntry> schedule) {
  final indexed = [for (var i = 0; i < schedule.length; i++) (i, schedule[i])];
  indexed.sort((a, b) {
    final byDate = _day(a.$2.paymentDate).compareTo(_day(b.$2.paymentDate));
    return byDate != 0 ? byDate : a.$1.compareTo(b.$1);
  });
  return [for (final (_, entry) in indexed) entry];
}

/// 「M月D日」:月、日不补零(如「2月5日」)。
String _monthDay(DateTime d) => '${d.month}月${d.day}日';

/// 被拒绝的估算结果:除拒绝原因与文案之外都是零值或空表。
EarlySettlementEstimate _rejected(
    EarlySettlementRejection rejection, String message) {
  return EarlySettlementEstimate(
    rejection: rejection,
    rejectionMessage: message,
    remainingPrincipalCents: 0,
    unpaidPeriods: const [],
    duePeriods: const [],
    dueInterestCents: 0,
    lastPaidDate: null,
    interestStartDate: null,
    days: 0,
    tailPrincipalCents: 0,
    tailInterestCents: 0,
    defaultInterestCents: 0,
    settlementCents: 0,
  );
}

/// 结清估算(design L2 七步)。[annualRatePercent] 是百分数(14.4 表示 14.4%);
/// 日期一律取年月日规整后再比较相减;期次先按还款日、再按期表顺序排好。
EarlySettlementEstimate estimateEarlySettlement({
  required List<PaymentEntry> schedule,
  required double annualRatePercent,
  required DateTime startDate,
  required DateTime settlementDate,
  required DateTime today,
}) {
  final sorted = _sortedByPaymentDate(schedule);
  final unpaid = [for (final e in sorted) if (!e.paid) e];
  // 第 1 步:没有未还的期次 → 拒绝。
  if (unpaid.isEmpty) return _rejected(EarlySettlementRejection.noUnpaid, '没有未还的期次');
  final settle = _day(settlementDate);
  final now = _day(today);
  // 第 3 步(ADR-3):晚于今天 → 拒绝。
  if (settle.isAfter(now)) {
    return _rejected(EarlySettlementRejection.afterToday,
        '结清日不能晚于今天(${_monthDay(now)})');
  }
  // 第 2 步:最后一个已还期次的还款日;没有已还期次时是空。
  final paidDates = [
    for (final e in sorted)
      if (e.paid) _day(e.paymentDate)
  ]..sort();
  final lastPaid = paidDates.isEmpty ? null : paidDates.last;
  // 第 3 步:有已还期次、且结清日早于最后一个已还期次的还款日 → 拒绝
  // (等于那一天不拒,尾段 0 天)。
  if (lastPaid != null && settle.isBefore(lastPaid)) {
    return _rejected(EarlySettlementRejection.beforeLastPaid,
        '结清日不能早于最后一个已还期次的还款日(${_monthDay(lastPaid)})');
  }
  // 第 4 步:已到期 = 未还期次里还款日不晚于结清日的。
  final due = [
    for (final e in unpaid)
      if (!_day(e.paymentDate).isAfter(settle)) e
  ];
  // 第 3 步:没有已还、也没有已到期未还期次,且结清日早于起息日(起始日的次日)
  // → 拒绝。
  if (lastPaid == null && due.isEmpty) {
    final valueDate =
        DateTime.utc(startDate.year, startDate.month, startDate.day + 1);
    if (settle.isBefore(valueDate)) {
      return _rejected(
          EarlySettlementRejection.beforeValueDate, '借款次日起才能结清');
    }
  }
  // 计息起点(design L2 第 5 步):最后已还与最后已到期里较晚的一天;都没有时
  // 是起息日(起始日的次日)。
  final dueDates = [for (final e in due) _day(e.paymentDate)]..sort();
  final interestStart = lastPaid != null || dueDates.isNotEmpty
      ? [if (lastPaid != null) lastPaid, if (dueDates.isNotEmpty) dueDates.last]
          .reduce((a, b) => b.isAfter(a) ? b : a)
      : DateTime.utc(startDate.year, startDate.month, startDate.day + 1);
  final days = settle.difference(interestStart).inDays;
  final remaining = unpaid.fold<int>(0, (sum, e) => sum + e.principalCents);
  final duePrincipal = due.fold<int>(0, (sum, e) => sum + e.principalCents);
  // 已到期期次的利息合计 = Σ(利息 − 优惠)。
  final dueInterest = due.fold(
      0, (sum, e) => sum + e.interestCents - e.discountCents);
  final tailPrincipal = remaining - duePrincipal;
  final tailInterest =
      (tailPrincipal * annualRatePercent / 100 / 360 * days).round();
  final defaultInterest = dueInterest + tailInterest;
  return EarlySettlementEstimate(
    remainingPrincipalCents: remaining,
    unpaidPeriods: unpaid,
    duePeriods: due,
    dueInterestCents: dueInterest,
    lastPaidDate: lastPaid,
    interestStartDate: interestStart,
    days: days,
    tailPrincipalCents: tailPrincipal,
    tailInterestCents: tailInterest,
    defaultInterestCents: defaultInterest,
    settlementCents: remaining + defaultInterest,
  );
}

/// 把结清利息摊回各未还期次(ADR-4):返回与 [unpaidPeriods] 等长、同序的实还
/// 利息列表;[interestCents] 非负、[unpaidPeriods] 非空时,各项之和恒等于
/// [interestCents]。按顺序:已到期的期次取
/// min(该期利息 − 优惠, max(余数, 0));第一个未到期的期次取当时的余数;其余取 0。
/// 没有未到期期次时(未还的期次全部已到期),余数落到最后一个已到期期次——
/// 否则手改利息高于默认时多出的部分没有落点(违反 FR-7)。
List<int> allocateSettlementInterest({
  required List<PaymentEntry> unpaidPeriods,
  required DateTime settlementDate,
  required int interestCents,
}) {
  final settle = _day(settlementDate);
  final out = List<int>.filled(unpaidPeriods.length, 0);
  var remainder = interestCents;
  // 收余数的期次:第一个未到期的期次;没有未到期期次时(未还的期次全部
  // 已到期)落到最后一期。
  final firstUnduedIndex =
      unpaidPeriods.indexWhere((e) => _day(e.paymentDate).isAfter(settle));
  final takerIndex =
      firstUnduedIndex >= 0 ? firstUnduedIndex : unpaidPeriods.length - 1;
  // 已到期的期次(收余数的期次之前)逐期取 min(该期利息 − 优惠, 余数)。
  for (var i = 0; i < takerIndex; i++) {
    final e = unpaidPeriods[i];
    out[i] = min(max(e.interestCents - e.discountCents, 0), max(remainder, 0));
    remainder -= out[i];
  }
  // 收余数的期次取当时的余数;之后的期次保持 0(filled 的初值)。
  if (takerIndex >= 0) {
    out[takerIndex] = max(remainder, 0);
  }
  return out;
}

/// 这期是否挂在结清交易上:[settlementTransactionId] 非空、且期次的交易关联
/// 与它相同。
bool _isSettlementEntry(PaymentEntry e, String? settlementTransactionId) =>
    settlementTransactionId != null &&
    settlementTransactionId.isNotEmpty &&
    e.transactionId == settlementTransactionId;

/// 一期的实还金额(分);给界面用(ADR-8)。没还的期次是 0;挂在结清交易上的
/// 取已还金额,其余已还期次按计划取毛口径减优惠。
int actualPaidCents(PaymentEntry e, {required String? settlementTransactionId}) {
  if (!e.paid) return 0;
  return _isSettlementEntry(e, settlementTransactionId)
      ? e.paidCents
      : e.totalCents - e.discountCents;
}

/// 一期的实还利息(分)。挂在结清交易上的取已还金额减本金,其余已还期次取
/// 利息 − 优惠。
int actualPaidInterestCents(PaymentEntry e, {required String? settlementTransactionId}) {
  if (!e.paid) return 0;
  return _isSettlementEntry(e, settlementTransactionId)
      ? e.paidCents - e.principalCents
      : e.interestCents - e.discountCents;
}

/// 比原计划少付的利息(分,FR-9);没有结清标记、贷款没结清、或不大于 0 时空。
int? savedInterestCents({
  required List<PaymentEntry> schedule,
  required String? settlementTransactionId,
  required bool settled,
}) {
  // 没有结清标记(空也算没有)、或贷款没有结清 → 空。
  if (!settled ||
      settlementTransactionId == null ||
      settlementTransactionId.isEmpty) {
    return null;
  }
  final planned = schedule
      .fold(0, (sum, e) => sum + e.interestCents - e.discountCents);
  final actual = schedule.fold(
      0,
      (sum, e) =>
          sum +
          actualPaidInterestCents(e, settlementTransactionId: settlementTransactionId));
  final saved = planned - actual;
  return saved > 0 ? saved : null;
}
