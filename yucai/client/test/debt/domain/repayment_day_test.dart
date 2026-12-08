// F75 独立还款日:还款日是否适用、输入怎么解析、实体带上还款日。
//
// 期望值按 spec FR-1、FR-2 手写,不经被测函数推导。
import 'package:flutter_test/flutter_test.dart';

import 'package:yucai_client/core/recurrence/recurrence_rule.dart';
import 'package:yucai_client/debt/domain/entities/debt_entity.dart';
import 'package:yucai_client/debt/domain/repayment_day.dart';
import 'package:yucai_client/debt/domain/value_objects.dart';

/// 月度按日期、间隔 1(表单的默认规则)。
const monthly = RecurrenceRule();

/// 只有还款日不同的一笔借款(其余字段任意但固定)。
Debt debt({int billingDay = 0}) => Debt(
      id: 'd1',
      accountId: 'a1',
      counterparty: '银行',
      interestRate: 0,
      amortization: AmortizationMethod.equalPrincipalInterest,
      startDate: DateTime.utc(2026, 12, 5),
      dueDate: DateTime.utc(2028, 12, 10),
      totalPrincipalCents: 1000000,
      remainingPrincipalCents: 1000000,
      version: 1,
      createdAt: DateTime.utc(2026, 12, 5),
      updatedAt: DateTime.utc(2026, 12, 5),
      billingDay: billingDay,
    );

void main() {
  group('F75 parseRepaymentDay', () {
    test('空与纯空白返回 0', () {
      expect(parseRepaymentDay(''), 0);
      expect(parseRepaymentDay('   '), 0);
    });

    test('合法输入', () {
      expect(parseRepaymentDay('10'), 10);
      expect(parseRepaymentDay(' 10 '), 10);
      expect(parseRepaymentDay('31'), 31);
      expect(parseRepaymentDay('010'), 10);
    });

    test('不合法输入返回 null', () {
      for (final s in ['0', '32', '-5', '+10', '10.0', '十', '１０', '1 0']) {
        expect(parseRepaymentDay(s), isNull, reason: s);
      }
    });
  });

  group('F75 repaymentDayApplies', () {
    const annuity = AmortizationMethod.equalPrincipalInterest;

    test('借款与借出款的月度按日期为真(间隔 1 与 3 都是)', () {
      for (final subtype in [
        DebtSubtypes.creditLoan,
        ReceivableSubtypes.business,
      ]) {
        expect(repaymentDayApplies(subtype: subtype, rule: monthly, amortization: annuity),
            isTrue, reason: subtype);
        expect(
            repaymentDayApplies(
                subtype: subtype,
                rule: const RecurrenceRule(interval: 3),
                amortization: annuity),
            isTrue,
            reason: '$subtype 每 3 个月');
      }
    });

    test('这些情形为假:每周、每年、月度第几个星期几、卡贷、信用卡分期、一次性还本付息', () {
      expect(
          repaymentDayApplies(
              subtype: DebtSubtypes.creditLoan,
              rule: const RecurrenceRule(cycle: RecurrenceCycle.weekly),
              amortization: annuity),
          isFalse);
      expect(
          repaymentDayApplies(
              subtype: DebtSubtypes.creditLoan,
              rule: const RecurrenceRule(cycle: RecurrenceCycle.yearly),
              amortization: annuity),
          isFalse);
      expect(
          repaymentDayApplies(
              subtype: DebtSubtypes.creditLoan,
              rule: const RecurrenceRule(
                  monthlyMode: RecurrenceMonthlyMode.byNthWeekday,
                  weekdayMask: 1 << 0,
                  nth: 1),
              amortization: annuity),
          isFalse);
      expect(repaymentDayApplies(subtype: DebtSubtypes.cardLoan, rule: monthly, amortization: annuity),
          isFalse);
      expect(repaymentDayApplies(subtype: DebtSubtypes.creditCard, rule: monthly, amortization: annuity),
          isFalse);
      expect(repaymentDayApplies(subtype: DebtSubtypes.creditLoan, rule: monthly, amortization: AmortizationMethod.lumpSum),
          isFalse);
    });
  });

  group('F75 Debt.billingDay', () {
    test('rule 带上还款日;缺省为 0;只有还款日不同的两个实体不相等', () {
      expect(debt(billingDay: 10).rule.billingDay, 10);
      expect(debt().rule.billingDay, 0);
      expect(debt(billingDay: 10), isNot(debt()));
      // 其余规则字段不因还款日而变。
      expect(debt(billingDay: 10).rule.copyWith(billingDay: 0), debt().rule);
    });
  });

  test('错误文案', () {
    expect(kRepaymentDayError, '还款日需为 1–31 的整数');
  });
}
