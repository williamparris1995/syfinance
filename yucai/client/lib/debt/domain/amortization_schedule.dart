/// F76 按日计息规则:逐期金额的纯计算,数据层与两张表单的预览共用。
///
/// 期表的金额原来有三份各算各的(数据层一份、借款表单与借出款表单的预览各
/// 一份,而且并不逐位相同)。这里收成一处:调用方给出还款方式、各期还款日、
/// 本金(分)、年利率、周期规则、计息规则、起始日和最后一个已还期次的还款日,
/// 拿回每一期的本金和利息(分)。只依赖 Dart 自带能力与共享内核的两个日期
/// 函数,测试直接传参数。
library;

import 'package:yucai_client/core/recurrence/next_after.dart';
import 'package:yucai_client/core/recurrence/recurrence_rule.dart';
import 'package:yucai_client/debt/domain/interest_rule.dart';
import 'package:yucai_client/debt/domain/value_objects.dart';

/// 一期的金额(单位:分)。应还金额 = 两者之和,由调用方拼。
class AmortizationRow {
  const AmortizationRow({
    required this.principalCents,
    required this.interestCents,
  });

  final int principalCents;
  final int interestCents;

  @override
  bool operator ==(Object other) =>
      other is AmortizationRow &&
      other.principalCents == principalCents &&
      other.interestCents == interestCents;

  @override
  int get hashCode => Object.hash(principalCents, interestCents);

  @override
  String toString() =>
      'AmortizationRow(本金 $principalCents 分, 利息 $interestCents 分)';
}

/// 按还款方式生成逐期金额。
///
/// - [dates]        各期还款日(日粒度),长度即期数;为空返回空表
/// - [principalCents] 本金(分)
/// - [annualRate]   年利率(小数,0.144 表示 14.4%)
/// - [rule]         周期规则(按期计息时决定每期的年化长度)
/// - [interestRule] 计息规则
/// - [startDate]    起始日(借款日或借出日)
/// - [lastPaidDate] 最后一个已还期次的还款日;没有已还期次时传空
///
/// 「取整」都是四舍五入到分;末期吸收舍入差,本金合计等于传入的本金。
/// 按期计息的表达式与改动前数据层的四个私有算法逐字相同(存量贷款逐位不变)。
List<AmortizationRow> amortizationRows({
  required AmortizationMethod method,
  required List<DateTime> dates,
  required int principalCents,
  required double annualRate,
  required RecurrenceRule rule,
  required InterestRule interestRule,
  required DateTime startDate,
  required DateTime? lastPaidDate,
}) {
  final n = dates.length;
  if (n == 0) return const [];
  // 1. 起息日:最后一个已还期次的还款日;没有已还期次时是起始日的次日(按日历
  //    加一天)。锚:一次性还本付息按期时算整段月数 / 天数的起点。
  final valueDate = lastPaidDate ??
      DateTime.utc(startDate.year, startDate.month, startDate.day + 1);
  final anchor = lastPaidDate ?? startDate;
  // 2、3. 每期利率 = 年利率 × 该期计息年数。按期:每期都是周期年化长度;按日:
  //    当期天数 ÷ 360(首期 = 首个还款日 − 起息日,其后 = 本期还款日 − 上期还款日)。
  final rates = <double>[];
  if (interestRule == InterestRule.daily) {
    var prev = _day(valueDate);
    for (final date in dates) {
      final today = _day(date);
      rates.add(annualRate * (today.difference(prev).inDays / 360));
      prev = today;
    }
  } else {
    final periodRate = annualRate * periodYears(rule);
    rates.addAll(List<double>.filled(n, periodRate));
  }
  // 4. 按还款方式出金额。
  switch (method) {
    case AmortizationMethod.lumpSum:
      return [_lumpSumRow(dates.last, anchor, valueDate, n, principalCents,
          annualRate, rule, interestRule)];
    case AmortizationMethod.interestFirst:
      // 先息后本:每期付全本金 × 该期利率的利息,末期一次还本。
      return [
        for (var i = 0; i < n; i++)
          AmortizationRow(
              principalCents: i == n - 1 ? principalCents : 0,
              interestCents: (principalCents * rates[i]).round()),
      ];
    case AmortizationMethod.equalPrincipal:
      return _equalPrincipalRows(n, principalCents, rates);
    case AmortizationMethod.equalPrincipalInterest:
      return _equalInstallmentRows(n, principalCents, rates);
  }
}

/// 到期一次还本付息:只有一期。整段年数——按期:月度是月数 ÷ 12(月数至少为
/// 1),其余周期是天数 ÷ 365、不大于 0 时退回「周期年数 × 期数」;按日:(到期日 −
/// 起息日)÷ 360。
AmortizationRow _lumpSumRow(
    DateTime last,
    DateTime anchor,
    DateTime valueDate,
    int n,
    int principalCents,
    double annualRate,
    RecurrenceRule rule,
    InterestRule interestRule) {
  double years;
  if (interestRule == InterestRule.daily) {
    years = _day(last).difference(_day(valueDate)).inDays / 360;
  } else if (rule.cycle == RecurrenceCycle.monthly) {
    years = monthsBetween(anchor, last) / 12.0;
  } else {
    years = last.difference(anchor).inDays / 365;
    if (years <= 0) years = periodYears(rule) * n;
  }
  return AmortizationRow(
      principalCents: principalCents,
      interestCents: (principalCents * annualRate * years).round());
}

/// 等额本金:每期本金 = 本金 ÷ 期数(取整),末期还清剩余;每期利息 = 剩余
/// 本金 × 该期利率(取整)。
List<AmortizationRow> _equalPrincipalRows(
    int n, int principalCents, List<double> rates) {
  final perPeriod = principalCents / n;
  var remaining = principalCents.toDouble();
  final out = <AmortizationRow>[];
  for (var i = 0; i < n; i++) {
    final interest = (remaining * rates[i]).round();
    final principalPart = i == n - 1 ? remaining.round() : perPeriod.round();
    out.add(AmortizationRow(
        principalCents: principalPart, interestCents: interest));
    remaining -= principalPart;
  }
  return out;
}

/// 等额本息:固定还款额取整到分,逐期「利息 = 剩余本金 × 该期利率(取整),
/// 本金 = 还款额 − 利息」,最后一期本金 = 剩余本金。
///
/// 各期利率都相同时(按期,或按日但各期天数碰巧相同)是闭式公式:本金 × 利率 ×
/// (1 + 利率)^期数 ÷ ((1 + 利率)^期数 − 1),幂用连乘;利率为 0 时是本金 ÷ 期数。
/// 各期利率不同时(按日):固定还款额 = 本金 ÷ 各期折现因子之和(逐期累乘
/// 1 ÷ (1 + 每期利率))——「不计逐期舍入时,本金在最后一期恰好还清」的那个数。
List<AmortizationRow> _equalInstallmentRows(
    int n, int principalCents, List<double> rates) {
  final p = principalCents.toDouble();
  final first = rates.first;
  double payment;
  if (rates.every((r) => r == first)) {
    if (first == 0) {
      payment = p / n;
    } else {
      final factor = _pow(1 + first, n);
      payment = p * first * factor / (factor - 1);
    }
  } else {
    var factors = 0.0;
    var factor = 1.0;
    for (final r in rates) {
      factor *= 1 / (1 + r);
      factors += factor;
    }
    payment = p / factors;
  }
  final paymentCents = payment.round();
  var remaining = p;
  final out = <AmortizationRow>[];
  for (var i = 0; i < n; i++) {
    final interest = (remaining * rates[i]).round();
    final principalPart =
        i == n - 1 ? remaining.round() : paymentCents - interest;
    out.add(AmortizationRow(
        principalCents: principalPart, interestCents: interest));
    remaining -= principalPart;
  }
  return out;
}

/// 取日粒度日期的年月日,组成 UTC 零点(只取年月日,不做时区换算)。表单和
/// 测试夹具里的日期可能是本地时区的 DateTime,数据层给的是 UTC;混着相减会
/// 差出几个小时,`inDays` 截断后天数就错了。按日计息的天数一律经它相减。
DateTime _day(DateTime d) => DateTime.utc(d.year, d.month, d.day);

double _pow(double base, int exp) {
  var r = 1.0;
  for (var i = 0; i < exp; i++) {
    r *= base;
  }
  return r;
}

/// 一次性利息减免:从最早一期起依次扣减、逐期触底、余量后移(镜像服务端的
/// ApplyInterestWaiver)。返回扣减后的各期利息,不改入参;减免不大于 0 时原样
/// 返回入参。
List<int> waiveInterest(List<int> interestCents, int waiverCents) {
  if (waiverCents <= 0) return interestCents;
  final out = List<int>.of(interestCents);
  var left = waiverCents;
  for (var i = 0; i < out.length && left > 0; i++) {
    final take = out[i] > left ? left : out[i];
    out[i] -= take;
    left -= take;
  }
  return out;
}
