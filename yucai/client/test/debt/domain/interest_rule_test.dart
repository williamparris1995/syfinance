// F76 按日计息规则:计息规则的取值、编码读写、是否适用、名称。
//
// 期望值按 spec FR-1、FR-7 与 design L1 手写,不经被测函数推导。
import 'package:flutter_test/flutter_test.dart';

import 'package:yucai_client/core/recurrence/recurrence_rule.dart';
import 'package:yucai_client/debt/domain/interest_rule.dart';
import 'package:yucai_client/debt/domain/value_objects.dart';

/// 月度按日期、间隔 1(表单的默认规则)。
const monthly = RecurrenceRule();

/// 每月第几个星期几的规则(每月第二个周一)。
const nthWeekday = RecurrenceRule(
  cycle: RecurrenceCycle.monthly,
  monthlyMode: RecurrenceMonthlyMode.byNthWeekday,
  weekdayMask: 1,
  nth: 2,
);

void main() {
  group('F76 InterestRule', () {
    test('编码:按期 0、按日计息 1', () {
      expect(InterestRule.period.code, 0);
      expect(InterestRule.daily.code, 1);
    });

    test('编码读写:0 按期、1 按日计息;越界当按期', () {
      expect(interestRuleFromCode(0), InterestRule.period);
      expect(interestRuleFromCode(1), InterestRule.daily);
      for (final c in [-1, 2, 99]) {
        expect(interestRuleFromCode(c), InterestRule.period, reason: '$c');
      }
      for (final r in InterestRule.values) {
        expect(interestRuleFromCode(r.code), r);
      }
    });

    test('名称', () {
      expect(interestRuleLabel(InterestRule.period), '按期');
      expect(interestRuleLabel(InterestRule.daily), '按日计息');
    });
  });

  group('F76 interestRuleApplies', () {
    test('月度按日期的普通借款与借出款为真(每 N 个月也是)', () {
      for (final subtype in [
        DebtSubtypes.creditLoan,
        DebtSubtypes.mortgage,
        ReceivableSubtypes.business,
      ]) {
        expect(interestRuleApplies(subtype: subtype, rule: monthly), isTrue,
            reason: subtype);
        expect(
            interestRuleApplies(
                subtype: subtype,
                rule: const RecurrenceRule(interval: 3)),
            isTrue,
            reason: '$subtype 每 3 个月');
      }
    });

    test('这些情形为假:每周、每年、每 N 天、每月第几个星期几、信用卡分期、卡贷', () {
      expect(
          interestRuleApplies(
              subtype: DebtSubtypes.creditLoan,
              rule: const RecurrenceRule(cycle: RecurrenceCycle.weekly)),
          isFalse);
      expect(
          interestRuleApplies(
              subtype: DebtSubtypes.creditLoan,
              rule: const RecurrenceRule(cycle: RecurrenceCycle.yearly)),
          isFalse);
      expect(
          interestRuleApplies(
              subtype: DebtSubtypes.creditLoan,
              rule: const RecurrenceRule(
                  cycle: RecurrenceCycle.custom, cycleDays: 45)),
          isFalse);
      expect(interestRuleApplies(subtype: DebtSubtypes.creditLoan, rule: nthWeekday),
          isFalse);
      expect(interestRuleApplies(subtype: DebtSubtypes.creditCard, rule: monthly),
          isFalse);
      expect(interestRuleApplies(subtype: DebtSubtypes.cardLoan, rule: monthly),
          isFalse);
    });
  });
}
