import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';

/// 一笔交易在页面上显示的日历日:本地时间、只含年月日。
///
/// F81(ADR-6):取法与行上显示日期相同——直接取存储值的年、月、日,不做
/// 时区换算。库里同一笔记账日有几种存储形态(镜像与表单写入的 UTC 零点、
/// 带本地偏移的本地时间),直接取年月日得到的都是用户记账的那一天;做了
/// 换算反而会和行上显示的日期对不上。区间筛选、按月分段、按日分段、合计
/// 里的天数全部用这个函数,几处才归得到同一天。
DateTime txnCalendarDay(Transaction txn) {
  final d = txn.transactionDate;
  return DateTime(d.year, d.month, d.day);
}

/// 日历日所在的年月。
({int year, int month}) txnCalendarMonth(DateTime calendarDay) =>
    (year: calendarDay.year, month: calendarDay.month);

String _two(int n) => n.toString().padLeft(2, '0');

/// 月键,形如 `2026-12`:合计的 `byMonth` 与列表的月分段共用同一个拼法。
String txnMonthKey(DateTime calendarDay) =>
    '${calendarDay.year}-${_two(calendarDay.month)}';

/// 日键,形如 `2026-12-10`:合计的 `countByDay` 与列表的日分段共用同一个拼法。
String txnDayKey(DateTime calendarDay) =>
    '${txnMonthKey(calendarDay)}-${_two(calendarDay.day)}';
