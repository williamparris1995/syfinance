// F81 日历日测试(spec FR-4,design ADR-6):交易在页面上显示的日历日
// 直接取存储值的年、月、日,不做时区换算——同一笔记账日的几种存储
// 形态必须取到同一天,月份筛选、月节头、合计的天数才归得到一处。
import 'package:flutter_test/flutter_test.dart';

import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/domain/txn_calendar.dart';

Transaction _txn(DateTime d) =>
    Transaction(transactionDate: d, entries: const []);

void main() {
  group('日历日(F81 / FR-4)', () {
    test('三种存储形态取到同一个日历日:UTC 零点、带时间的本地时间、带偏移的文本',
        () {
      for (final d in [
        DateTime.utc(2026, 9, 30),
        DateTime.parse('2026-09-30T00:00:00.000Z'),
        DateTime(2026, 9, 30, 18),
        DateTime.parse('2026-09-30T18:00:00.000+08:00'),
      ]) {
        final day = txnCalendarDay(_txn(d));
        expect(day, DateTime(2026, 9, 30), reason: '$d');
        expect(day.isUtc, isFalse, reason: '$d 本地时间');
        expect((day.hour, day.minute, day.second), (0, 0, 0), reason: '$d');
      }
    });

    test('年月与键', () {
      expect(txnCalendarMonth(DateTime(2026, 12, 31)), (year: 2026, month: 12));
      expect(txnMonthKey(DateTime(2026, 12, 31)), '2026-12');
      expect(txnDayKey(DateTime(2026, 12, 31)), '2026-12-31');
      expect(txnMonthKey(DateTime(2026, 1, 5)), '2026-01');
      expect(txnDayKey(DateTime(2026, 1, 5)), '2026-01-05');
    });
  });
}
