// F80 账单周期计算矩阵测试(银行口径:上个账单日后一天到本次账单日,含两端;
// 推翻 F60 拍板 A。覆盖账单日 {1,6,12,20,28,30,31} × 平/闰年 × 短月钳制 ×
// 跨年 × 自然月回落 × latestBillingDateOnOrBefore × 全年逐日性质测试)。
import 'package:flutter_test/flutter_test.dart';
import 'package:yucai_client/core/billing/billing_cycle.dart';

void main() {
  group('FR-1 周期计算(银行口径)', () {
    test('FR-1 广发卡(账单日 6 号)相邻几天归属', () {
      for (final d in [DateTime(2026, 11, 5), DateTime(2026, 11, 6)]) {
        final c = billingCycleOf(d, billingDay: 6);
        expect(c.start, DateTime(2026, 10, 7), reason: '$d start');
        expect(c.end, DateTime(2026, 11, 7), reason: '$d end');
        expect(c.billingDate, DateTime(2026, 11, 6), reason: '$d billingDate');
      }
      for (final d in [DateTime(2026, 11, 7), DateTime(2026, 12, 6)]) {
        final c = billingCycleOf(d, billingDay: 6);
        expect(c.start, DateTime(2026, 11, 7), reason: '$d start');
        expect(c.end, DateTime(2026, 12, 7), reason: '$d end');
        expect(c.billingDate, DateTime(2026, 12, 6), reason: '$d billingDate');
      }
      final next = billingCycleOf(DateTime(2026, 12, 7), billingDay: 6);
      expect(next.start, DateTime(2026, 12, 7));
      expect(next.end, DateTime(2027, 1, 7));
      expect(next.billingDate, DateTime(2027, 1, 6));
    });

    test('FR-1 账单日 1 号的卡(平安)', () {
      for (final d in [DateTime(2026, 11, 30), DateTime(2026, 12, 1)]) {
        final c = billingCycleOf(d, billingDay: 1);
        expect(c.start, DateTime(2026, 11, 2), reason: '$d start');
        expect(c.end, DateTime(2026, 12, 2), reason: '$d end');
        expect(c.billingDate, DateTime(2026, 12, 1), reason: '$d billingDate');
      }
      final next = billingCycleOf(DateTime(2026, 12, 2), billingDay: 1);
      expect(next.start, DateTime(2026, 12, 2));
      expect(next.end, DateTime(2027, 1, 2));
      expect(next.billingDate, DateTime(2027, 1, 1));
    });

    test('账单日 20:月中、当天归当期,次日归下期', () {
      for (final d in [
        DateTime(2026, 10, 15),
        DateTime(2026, 10, 19),
        DateTime(2026, 10, 20),
      ]) {
        final c = billingCycleOf(d, billingDay: 20);
        expect(c.start, DateTime(2026, 9, 21), reason: '$d start');
        expect(c.end, DateTime(2026, 10, 21), reason: '$d end');
        expect(c.billingDate, DateTime(2026, 10, 20), reason: '$d billingDate');
      }
      final after = billingCycleOf(DateTime(2026, 10, 21), billingDay: 20);
      expect(after.start, DateTime(2026, 10, 21));
      expect(after.end, DateTime(2026, 11, 21));
      expect(after.billingDate, DateTime(2026, 11, 20));
    });

    test('账单日 12:月初与账单日当天同归当月账单', () {
      for (final d in [DateTime(2026, 10, 5), DateTime(2026, 10, 12)]) {
        final c = billingCycleOf(d, billingDay: 12);
        expect(c.start, DateTime(2026, 9, 13), reason: '$d start');
        expect(c.end, DateTime(2026, 10, 13), reason: '$d end');
        expect(c.billingDate, DateTime(2026, 10, 12), reason: '$d billingDate');
      }
    });

    test('账单日 28:月末常规与闰年 2/29', () {
      final oct = billingCycleOf(DateTime(2026, 10, 30), billingDay: 28);
      expect(oct.start, DateTime(2026, 10, 29));
      expect(oct.end, DateTime(2026, 11, 29));
      expect(oct.billingDate, DateTime(2026, 11, 28));

      final leap = billingCycleOf(DateTime(2028, 2, 29), billingDay: 28);
      expect(leap.start, DateTime(2028, 2, 29));
      expect(leap.end, DateTime(2028, 3, 29));
      expect(leap.billingDate, DateTime(2028, 3, 28));
    });

    test('FR-1 跨年(20 号与 31 号)', () {
      final dec20 = billingCycleOf(DateTime(2026, 12, 20), billingDay: 20);
      expect(dec20.start, DateTime(2026, 11, 21));
      expect(dec20.end, DateTime(2026, 12, 21));
      expect(dec20.billingDate, DateTime(2026, 12, 20));

      for (final d in [DateTime(2026, 12, 21), DateTime(2027, 1, 5)]) {
        final c = billingCycleOf(d, billingDay: 20);
        expect(c.start, DateTime(2026, 12, 21), reason: '$d start');
        expect(c.end, DateTime(2027, 1, 21), reason: '$d end');
        expect(c.billingDate, DateTime(2027, 1, 20), reason: '$d billingDate');
      }

      final dec31 = billingCycleOf(DateTime(2026, 12, 31), billingDay: 31);
      expect(dec31.start, DateTime(2026, 12, 1));
      expect(dec31.end, DateTime(2027, 1, 1));
      expect(dec31.billingDate, DateTime(2026, 12, 31));

      final jan1 = billingCycleOf(DateTime(2027, 1, 1), billingDay: 31);
      expect(jan1.start, DateTime(2027, 1, 1));
      expect(jan1.end, DateTime(2027, 2, 1));
      expect(jan1.billingDate, DateTime(2027, 1, 31));
    });
  });

  group('FR-1 短月钳制(30/31 号账单日)', () {
    test('FR-1 账单日 31 号遇到短月(平年二月、闰年二月、四月)', () {
      final feb28 = billingCycleOf(DateTime(2026, 2, 28), billingDay: 31);
      expect(feb28.start, DateTime(2026, 2, 1));
      expect(feb28.end, DateTime(2026, 3, 1));
      expect(feb28.billingDate, DateTime(2026, 2, 28));

      final mar1 = billingCycleOf(DateTime(2026, 3, 1), billingDay: 31);
      expect(mar1.start, DateTime(2026, 3, 1));
      expect(mar1.end, DateTime(2026, 4, 1));
      expect(mar1.billingDate, DateTime(2026, 3, 31));

      final leapFeb29 = billingCycleOf(DateTime(2028, 2, 29), billingDay: 31);
      expect(leapFeb29.start, DateTime(2028, 2, 1));
      expect(leapFeb29.end, DateTime(2028, 3, 1));
      expect(leapFeb29.billingDate, DateTime(2028, 2, 29));

      final apr30 = billingCycleOf(DateTime(2026, 4, 30), billingDay: 31);
      expect(apr30.start, DateTime(2026, 4, 1));
      expect(apr30.end, DateTime(2026, 5, 1));
      expect(apr30.billingDate, DateTime(2026, 4, 30));

      final may1 = billingCycleOf(DateTime(2026, 5, 1), billingDay: 31);
      expect(may1.start, DateTime(2026, 5, 1));
      expect(may1.end, DateTime(2026, 6, 1));
      expect(may1.billingDate, DateTime(2026, 5, 31));
    });

    test('31 号卡一月当天与二月内', () {
      final jan31 = billingCycleOf(DateTime(2026, 1, 31), billingDay: 31);
      expect(jan31.start, DateTime(2026, 1, 1));
      expect(jan31.end, DateTime(2026, 2, 1));
      expect(jan31.billingDate, DateTime(2026, 1, 31));

      final feb10 = billingCycleOf(DateTime(2026, 2, 10), billingDay: 31);
      expect(feb10.start, DateTime(2026, 2, 1));
      expect(feb10.end, DateTime(2026, 3, 1));
      expect(feb10.billingDate, DateTime(2026, 2, 28));
    });

    test('30 号卡二月(平年/闰年)与常规账单日当天', () {
      final nonLeap = billingCycleOf(DateTime(2026, 2, 5), billingDay: 30);
      expect(nonLeap.start, DateTime(2026, 1, 31));
      expect(nonLeap.end, DateTime(2026, 3, 1));
      expect(nonLeap.billingDate, DateTime(2026, 2, 28));

      final leap = billingCycleOf(DateTime(2028, 2, 5), billingDay: 30);
      expect(leap.start, DateTime(2028, 1, 31));
      expect(leap.end, DateTime(2028, 3, 1));
      expect(leap.billingDate, DateTime(2028, 2, 29));

      final oct30 = billingCycleOf(DateTime(2026, 10, 30), billingDay: 30);
      expect(oct30.start, DateTime(2026, 10, 1));
      expect(oct30.end, DateTime(2026, 10, 31));
      expect(oct30.billingDate, DateTime(2026, 10, 30));
    });
  });

  group('自然月回落不变与值对象语义', () {
    test('自然月回落不变(null / 0 / 32)', () {
      for (final day in [null, 0, 32]) {
        final c = billingCycleOf(DateTime(2026, 10, 15), billingDay: day);
        expect(c.start, DateTime(2026, 10, 1), reason: 'day=$day start');
        expect(c.end, DateTime(2026, 11, 1), reason: 'day=$day end');
        expect(c.billingDate, DateTime(2026, 10, 31),
            reason: 'day=$day billingDate');
      }
      final feb = billingCycleOf(DateTime(2026, 2, 15));
      expect(feb.start, DateTime(2026, 2, 1));
      expect(feb.end, DateTime(2026, 3, 1));
      expect(feb.billingDate, DateTime(2026, 2, 28));
    });

    test('时间分量归一:date-only 语义', () {
      final c = billingCycleOf(DateTime(2026, 10, 20, 23, 59, 59),
          billingDay: 20);
      expect(c.start, DateTime(2026, 9, 21));
      expect(c.end, DateTime(2026, 10, 21));
      expect(c.billingDate, DateTime(2026, 10, 20));
    });

    test('contains 四边界(左闭右开)', () {
      final c = billingCycleOf(DateTime(2026, 10, 15), billingDay: 20);
      expect(c.contains(DateTime(2026, 9, 21)), isTrue, reason: 'start 含');
      expect(c.contains(DateTime(2026, 9, 20)), isFalse, reason: 'start 前一日不含');
      expect(c.contains(DateTime(2026, 10, 21)), isFalse, reason: 'end 不含');
      expect(c.contains(DateTime(2026, 10, 20)), isTrue,
          reason: 'billingDate(end-1) 含');
    });

    test('==/hashCode 与 Set 语义', () {
      final a = billingCycleOf(DateTime(2026, 10, 15), billingDay: 20);
      final b = billingCycleOf(DateTime(2026, 10, 20), billingDay: 20);
      expect(a, b);
      expect(<BillingCycle>{a, b}.length, 1);
    });
  });

  group('latestBillingDateOnOrBefore 与全年性质测试', () {
    test('latestBillingDateOnOrBefore 三位置、短月钳制、跨年与时间归一', () {
      expect(latestBillingDateOnOrBefore(DateTime(2026, 12, 5), 6),
          DateTime(2026, 11, 6));
      expect(latestBillingDateOnOrBefore(DateTime(2026, 12, 6, 23, 59, 59), 6),
          DateTime(2026, 12, 6));
      expect(latestBillingDateOnOrBefore(DateTime(2026, 12, 8), 6),
          DateTime(2026, 12, 6));

      expect(latestBillingDateOnOrBefore(DateTime(2026, 3, 20), 31),
          DateTime(2026, 2, 28));
      expect(latestBillingDateOnOrBefore(DateTime(2026, 2, 28), 31),
          DateTime(2026, 2, 28));
      expect(latestBillingDateOnOrBefore(DateTime(2028, 2, 29), 31),
          DateTime(2028, 2, 29));

      expect(latestBillingDateOnOrBefore(DateTime(2026, 1, 5), 20),
          DateTime(2025, 12, 20));
      expect(latestBillingDateOnOrBefore(DateTime(2027, 1, 1), 1),
          DateTime(2027, 1, 1));
    });

    test('RF-3 latestBillingDateOnOrBefore 越界账单日抛 RangeError', () {
      expect(() => latestBillingDateOnOrBefore(DateTime(2026, 12, 8), 0),
          throwsRangeError);
      expect(() => latestBillingDateOnOrBefore(DateTime(2026, 12, 8), -1),
          throwsRangeError);
      expect(() => latestBillingDateOnOrBefore(DateTime(2026, 12, 8), 32),
          throwsRangeError);
    });

    test('RF-4 全年逐日性质测试(平年 2026 + 闰年 2028)', () {
      for (final year in [2026, 2028]) {
        final days = year == 2028 ? 366 : 365;
        for (final billingDay in [1, 6, 15, 28, 30, 31]) {
          BillingCycle? prev;
          for (var i = 0; i < days; i++) {
            final d = DateTime(year, 1, 1 + i);
            final latest = latestBillingDateOnOrBefore(d, billingDay);
            final c = billingCycleOf(d, billingDay: billingDay);

            expect(latest.isAfter(d), isFalse,
                reason: '$d day=$billingDay latest=$latest 不能晚于当天');
            expect(c.contains(d), isTrue,
                reason: '$d day=$billingDay 必须落入自身周期 $c');
            expect(
                c.contains(DateTime(c.start.year, c.start.month, c.start.day - 1)),
                isFalse,
                reason: '$d day=$billingDay start-1 不得落入');
            expect(c.contains(c.end), isFalse,
                reason: '$d day=$billingDay end 不得落入');

            final nextAfterLatest =
                DateTime(latest.year, latest.month, latest.day + 1);
            if (d == latest) {
              expect(c.billingDate, latest,
                  reason: '$d day=$billingDay 账单日当天 billingDate 须等于自身');
              expect(c.end, nextAfterLatest,
                  reason: '$d day=$billingDay 账单日当天 end 须为次日');
            } else {
              expect(c.start, nextAfterLatest,
                  reason: '$d day=$billingDay 周期起点须为最近已出账单日的次日');
              expect(c.billingDate.isAfter(d), isTrue,
                  reason: '$d day=$billingDay 非账单日当天 billingDate 须晚于当天');
            }

            if (prev != null && prev != c) {
              expect(prev.end, c.start,
                  reason: '$d day=$billingDay 相邻周期须严密衔接(无间隙无重叠)');
            }
            prev = c;
          }
        }
      }
    });
  });
}
