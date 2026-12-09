/// F76 按日计息规则:计息规则的取值、编码读写、是否适用、名称。
///
/// 计息规则把年利率和天数换算成每一期的利息。「按期」是现状:每期利率 =
/// 年利率 × 周期年化长度(月度即 ÷ 12);「按日计息」:日利率 = 年利率 ÷ 360,
/// 每期利息 = 本金 × 日利率 × 当期天数。金额的计算见
/// amortization_schedule.dart。放在 domain 层:只依赖共享内核的规则类型与
/// 本模块的分类常量,两张表单、数据层和测试都能直接用(与 F75 的
/// repayment_day.dart 同理)。
library;

import 'package:yucai_client/core/recurrence/recurrence_rule.dart';
import 'package:yucai_client/debt/domain/value_objects.dart';

/// 计息规则:period = 按期(编码 0,默认);daily = 按日计息(编码 1)。
enum InterestRule {
  period,
  daily;

  /// 落库与数据包里用的编码(等于下标)。
  int get code => index;
}

/// 编码 → 规则。有效编码按下标取;越界(负数、大于等于取值个数)当「按期」
/// —— 未知编码回到列的缺省值,与存量行为一致。
InterestRule interestRuleFromCode(int code) =>
    code >= 0 && code < InterestRule.values.length
        ? InterestRule.values[code]
        : InterestRule.period;

/// 这笔债务(分类 [subtype]、周期 [rule])能否选用「按日计息」。
///
/// 适用 = 周期是「月度、按日期」∧ 不是信用卡分期 ∧ 不是卡贷。间隔(每 N 个
/// 月)不影响;到期一次还本付息也适用。
bool interestRuleApplies({
  required String subtype,
  required RecurrenceRule rule,
}) =>
    rule.cycle == RecurrenceCycle.monthly &&
    rule.monthlyMode == RecurrenceMonthlyMode.byDate &&
    subtype != DebtSubtypes.creditCard &&
    subtype != DebtSubtypes.cardLoan;

/// 名称:「按期」「按日计息」。
String interestRuleLabel(InterestRule rule) =>
    rule == InterestRule.daily ? '按日计息' : '按期';
