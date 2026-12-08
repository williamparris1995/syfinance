// 账单周期计算 —— 全仓单一事实源(F60 引入,F80 2026-12-08 改为银行口径,
// 推翻 R20/F60 拍板 A)。
//
// 归位 core/billing(照 core/recurrence 先例):跨模块纯日历算术,零 IO/零
// Flutter 依赖。
//
// 语义(银行口径:上个账单日的后一天到本次账单日,含两端):
//  - 区间 [start, end) 左闭右开,分量恒为本地 date-only(零时,非 isUtc):
//    start = 上个账单日 + 1 天(含),end = 本次账单日 + 1 天(不含),
//    派生属性 billingDate = end − 1 天(本次账单日);
//  - 实际账单日 = min(billingDay, 当月天数)(30/31 号过短月钳为月末);
//  - 交易日 ≤ 当月实际账单日(含当天与钳制日)→ 归当月账单;否则归下月账单;
//  - latestBillingDateOnOrBefore 返回不晚于给定日期的最近已出账单日,供
//    CreditCardStatementDue.breakdown 取 D(账单日拆解下界);
//  - billingCycleOf 在 billingDay 为 null 或越界(∉ 1..31)时仍回落自然月
//    [当月 1 日, 次月 1 日),此时 billingDate 为当月最后一天。
library;

/// 一个账单周期区间。值语义:按 [start]/[end] 判等。
///
/// 时区口径:分量恒为**本地** date-only(零时,非 isUtc)——与构造入参的
/// 时区无关按日历分量归一;与 UTC 日期对象直接 == 会因 isUtc 不等而判否
/// (如需跨时区比较,先做分量归一)。
class BillingCycle {
  const BillingCycle({required this.start, required this.end});

  /// 周期第一个入账日(上个账单日的后一天,含)。
  final DateTime start;

  /// 周期最后一个入账日的次日(本次账单日的次日,不含)。
  final DateTime end;

  /// 本次账单日([end] 的前一天;日历减一,避免夏令时偏差)。
  ///
  /// 自然月回落区间 [当月 1 日, 次月 1 日) 下对应当月最后一天。
  DateTime get billingDate => DateTime(end.year, end.month, end.day - 1);

  /// [date] 是否落在本周期内。
  bool contains(DateTime date) {
    final d = DateTime(date.year, date.month, date.day);
    return !d.isBefore(start) && d.isBefore(end);
  }

  @override
  bool operator ==(Object other) =>
      other is BillingCycle && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(start, end);

  @override
  String toString() => 'BillingCycle[$start, $end)';
}

int _daysInMonth(int year, int month) {
  // DateTime 构造对 month+1 取 0 日 = 当月末日,天然处理闰年。
  return DateTime(year, month + 1, 0).day;
}

/// (year, month) 的实际账单日(钳制:账单日 > 当月天数 → 当月最后一天)。
DateTime _billingDateOf(int year, int month, int billingDay) {
  final maxDay = _daysInMonth(year, month);
  return DateTime(year, month, billingDay > maxDay ? maxDay : billingDay);
}

/// 不晚于 [date] 日历日的最近一个实际账单日(短月钳制,本地 date-only)。
///
/// 仅接受 1..31 的有效 [billingDay],越界抛 [RangeError]。
DateTime latestBillingDateOnOrBefore(DateTime date, int billingDay) {
  RangeError.checkValueInInterval(billingDay, 1, 31, 'billingDay');
  final d = DateTime(date.year, date.month, date.day);
  final thisMonth = _billingDateOf(d.year, d.month, billingDay);
  if (!thisMonth.isAfter(d)) return thisMonth;
  return _billingDateOf(
    d.month == 1 ? d.year - 1 : d.year,
    d.month == 1 ? 12 : d.month - 1,
    billingDay,
  );
}

/// [date] 在账单日为 [billingDay] 的卡上所属的账单周期(银行口径)。
///
/// [billingDay] 为 null 或 ∉ 1..31 时回落自然月。见库注释的边界语义。
BillingCycle billingCycleOf(DateTime date, {int? billingDay}) {
  final d = DateTime(date.year, date.month, date.day);
  final day = billingDay;
  if (day == null || day < 1 || day > 31) {
    return BillingCycle(
      start: DateTime(d.year, d.month, 1),
      end: DateTime(d.year, d.month + 1, 1),
    );
  }
  final thisMonth = _billingDateOf(d.year, d.month, day);
  // 银行口径(F80):交易日 ≤ 当月实际账单日(含当天与短月钳制日)归当月账单,
  // 否则归下月账单;半开区间端点分别取上个账单日与本次账单日的次日。
  final DateTime prevBill;
  final DateTime bill;
  if (!d.isAfter(thisMonth)) {
    bill = thisMonth;
    prevBill = _billingDateOf(
      d.month == 1 ? d.year - 1 : d.year,
      d.month == 1 ? 12 : d.month - 1,
      day,
    );
  } else {
    prevBill = thisMonth;
    bill = _billingDateOf(
      d.month == 12 ? d.year + 1 : d.year,
      d.month == 12 ? 1 : d.month + 1,
      day,
    );
  }
  return BillingCycle(
    start: DateTime(prevBill.year, prevBill.month, prevBill.day + 1),
    end: DateTime(bill.year, bill.month, bill.day + 1),
  );
}
