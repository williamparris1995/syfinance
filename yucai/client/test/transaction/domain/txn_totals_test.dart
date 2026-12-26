// F81 合计值对象(spec FR-5、FR-8;design ADR-7):能用 const 构造、按值比较
// 相等——月小计要能直接拿 const 实例去 expect,合计要能放进状态里比较。
import 'package:flutter_test/flutter_test.dart';

import 'package:yucai_client/transaction/domain/value_objects.dart';

void main() {
  group('合计值对象(F81)', () {
    test('月小计按值比较', () {
      const october = TxnMonthTotals(count: 4, incomeCents: 800000, expenseCents: 22000);
      expect(october,
          const TxnMonthTotals(count: 4, incomeCents: 800000, expenseCents: 22000));
      expect(
        october,
        isNot(const TxnMonthTotals(
            count: 3, incomeCents: 800000, expenseCents: 22000)),
      );
      expect(
        october,
        isNot(const TxnMonthTotals(
            count: 4, incomeCents: 800000, expenseCents: 22001)),
      );
    });

    test('净额 = 收入 − 支出;不带参数构造时全是 0', () {
      const t = TxnTotals(incomeCents: 800000, expenseCents: 22000);
      expect(t.netCents, 778000);
      const empty = TxnTotals();
      expect(
        (
          empty.incomeCents,
          empty.expenseCents,
          empty.netCents,
          empty.activeDays,
          empty.dailyAvgCents,
        ),
        (0, 0, 0, 0, 0),
      );
      expect(empty.byMonth, isEmpty);
      expect(empty.countByDay, isEmpty);
    });

    test('合计按值比较:两张映射逐项相等即可,与插入顺序无关;相等则哈希相同',
        () {
      const a = TxnTotals(
        incomeCents: 10,
        expenseCents: 4,
        activeDays: 2,
        dailyAvgCents: 3,
        byMonth: {
          '2026-11': TxnMonthTotals(count: 1, expenseCents: 4),
          '2026-10': TxnMonthTotals(count: 1, incomeCents: 10),
        },
        countByDay: {'2026-10-01': 1, '2026-11-03': 1},
      );
      // 同样的内容,换一个插入顺序。
      const b = TxnTotals(
        incomeCents: 10,
        expenseCents: 4,
        activeDays: 2,
        dailyAvgCents: 3,
        byMonth: {
          '2026-10': TxnMonthTotals(count: 1, incomeCents: 10),
          '2026-11': TxnMonthTotals(count: 1, expenseCents: 4),
        },
        countByDay: {'2026-11-03': 1, '2026-10-01': 1},
      );
      expect(a, b);
      expect(a.hashCode, b.hashCode);

      // 月小计里的笔数不同。
      const moreCounted = TxnTotals(
        incomeCents: 10,
        expenseCents: 4,
        activeDays: 2,
        dailyAvgCents: 3,
        byMonth: {
          '2026-10': TxnMonthTotals(count: 1, incomeCents: 10),
          '2026-11': TxnMonthTotals(count: 2, expenseCents: 4),
        },
        countByDay: {'2026-10-01': 1, '2026-11-03': 1},
      );
      expect(a, isNot(moreCounted));
      // 按日笔数少一天。
      const fewerDays = TxnTotals(
        incomeCents: 10,
        expenseCents: 4,
        activeDays: 2,
        dailyAvgCents: 3,
        byMonth: {
          '2026-11': TxnMonthTotals(count: 1, expenseCents: 4),
          '2026-10': TxnMonthTotals(count: 1, incomeCents: 10),
        },
        countByDay: {'2026-10-01': 1},
      );
      expect(a, isNot(fewerDays));
      // 有收支的天数不同。
      const otherDays = TxnTotals(
        incomeCents: 10,
        expenseCents: 4,
        activeDays: 1,
        dailyAvgCents: 6,
      );
      expect(const TxnTotals(incomeCents: 10, expenseCents: 4, activeDays: 2, dailyAvgCents: 3),
          isNot(otherDays));
    });
  });
}
