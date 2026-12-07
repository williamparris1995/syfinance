// F75 独立还款日:借贷分期日期序列(scheduleDatesFrom)在「月度按日期 +
// 固定日大于 0 + 按到期日排期」时按固定日逐期推进;固定日为 0(未填还款日)
// 走原路径,日期不变。
//
// 期望日期全部按 spec FR-4 的验收值手算,不经被测函数推导。
import 'package:flutter_test/flutter_test.dart';

import 'package:yucai_client/core/recurrence/next_after.dart';
import 'package:yucai_client/core/recurrence/recurrence_rule.dart';

/// 月度按日期规则:[billingDay] 为 0 = 跟起始日同一天。
RecurrenceRule rule(int billingDay, {int interval = 1}) => RecurrenceRule(
      cycle: RecurrenceCycle.monthly,
      interval: interval,
      billingDay: billingDay,
    );

DateTime d(String s) => DateTime.parse('${s}T00:00:00Z');

String iso(DateTime t) => t.toIso8601String().substring(0, 10);

void main() {
  group('F75 scheduleDatesFrom 按到期日排期认固定日', () {
    test('按到期日排期 + 还款日 10:微粒贷这笔 24 期', () {
      final dates =
          scheduleDatesFrom(rule(10), d('2026-12-05'), d('2028-12-10'), 0);
      expect(dates, hasLength(24));
      expect(iso(dates.first), '2027-01-10');
      expect(iso(dates[22]), '2028-11-10');
      expect(iso(dates.last), '2028-12-10');
    });

    test('到期日不在还款日:期数按月数,末期落在到期月的还款日', () {
      final dates =
          scheduleDatesFrom(rule(10), d('2026-12-05'), d('2028-12-05'), 0);
      expect(dates, hasLength(24));
      expect(iso(dates.last), '2028-12-10');
    });

    test('还款日 31:短月落月末,下个月回到 31', () {
      final dates =
          scheduleDatesFrom(rule(31), d('2027-01-15'), d('2027-07-31'), 0);
      expect(dates.map(iso), [
        '2027-02-28',
        '2027-03-31',
        '2027-04-30',
        '2027-05-31',
        '2027-06-30',
        '2027-07-31',
      ]);
    });

    test('还款日早于起始日的日号:首期在起始日次月', () {
      final dates =
          scheduleDatesFrom(rule(10), d('2027-01-15'), d('2027-07-15'), 0);
      expect(dates, hasLength(6));
      expect(iso(dates.first), '2027-02-10');
    });

    test('每 3 个月:每期在起始月加 3k 个月的还款日', () {
      final dates = scheduleDatesFrom(
          rule(10, interval: 3), d('2026-12-05'), d('2027-12-05'), 0);
      expect(dates.map(iso),
          ['2027-03-10', '2027-06-10', '2027-09-10', '2027-12-10']);
    });

    test('还款日与起始日同号:与不填时逐日相同(含月末)', () {
      expect(scheduleDatesFrom(rule(5), d('2026-12-05'), d('2028-12-05'), 0),
          scheduleDatesFrom(rule(0), d('2026-12-05'), d('2028-12-05'), 0));
      expect(scheduleDatesFrom(rule(31), d('2027-01-31'), d('2027-12-31'), 0),
          scheduleDatesFrom(rule(0), d('2027-01-31'), d('2027-12-31'), 0));
    });

    test('不填还款日:原路径的日期不变', () {
      final dates =
          scheduleDatesFrom(rule(0), d('2026-12-05'), d('2028-12-05'), 0);
      expect(dates, hasLength(24));
      expect(iso(dates.first), '2027-01-05');
      expect(iso(dates.last), '2028-12-05');
    });

    test('按期数 + 还款日:既有行为不变', () {
      final dates =
          scheduleDatesFrom(rule(10), d('2026-12-05'), d('2026-12-05'), 3);
      expect(dates.map(iso), ['2027-01-10', '2027-02-10', '2027-03-10']);
    });
  });
}
