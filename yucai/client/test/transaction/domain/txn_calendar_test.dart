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

    test('日历日的先后:只比年月日,不受是不是 UTC、是几点影响', () {
      // 本地凌晨半点按时刻比 UTC 零点早 8 小时,按日历日是同一天。
      expect(calendarDayBefore(DateTime(2026, 9, 30, 0, 30), DateTime.utc(2026, 9, 30)),
          isFalse);
      expect(calendarDayBefore(DateTime.utc(2026, 9, 30), DateTime(2026, 9, 30, 0, 30)),
          isFalse);
      expect(calendarDayBefore(DateTime.utc(2026, 9, 29, 23, 59), DateTime.utc(2026, 9, 30)),
          isTrue);
      expect(calendarDayBefore(DateTime.utc(2026, 9, 30), DateTime.utc(2026, 9, 29, 23, 59)),
          isFalse);
      expect(calendarDayBefore(DateTime(2026, 12, 31), DateTime(2027, 1, 1)), isTrue);
      expect(calendarDayBefore(DateTime(2027, 1, 1), DateTime(2026, 12, 31)), isFalse);
    });

    test('键与先后只看年月日:直接传存储的交易日期,与先取日历日再算相同', () {
      // 数据层在成批的循环里走这条捷径——构造一个日历日约 40 微秒,
      // 这三个函数必须只读年月日,捷径才站得住。
      final stored = [
        DateTime.utc(2026, 9, 30),
        DateTime(2026, 9, 30, 18),
        DateTime.parse('2026-09-30T18:00:00.000+08:00'),
      ];
      final others = [
        DateTime(2026, 9, 1),
        DateTime.utc(2026, 9, 30),
        DateTime(2026, 10, 1),
      ];
      for (final d in stored) {
        final day = txnCalendarDay(_txn(d));
        expect(txnMonthKey(d), txnMonthKey(day), reason: '$d');
        expect(txnDayKey(d), txnDayKey(day), reason: '$d');
        for (final other in others) {
          expect(calendarDayBefore(d, other), calendarDayBefore(day, other),
              reason: '$d 早于 $other ?');
          expect(calendarDayBefore(other, d), calendarDayBefore(other, day),
              reason: '$other 早于 $d ?');
        }
      }
    });
  });
}
