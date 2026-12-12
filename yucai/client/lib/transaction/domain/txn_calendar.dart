import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';

/// 一笔交易在页面上显示的日历日:本地时间、只含年月日。
///
/// F81(ADR-6):取法与行上显示日期相同——直接取存储值的年、月、日,不做
/// 时区换算。库里同一笔记账日有几种存储形态(镜像与表单写入的 UTC 零点、
/// 带本地偏移的本地时间),直接取年月日得到的都是用户记账的那一天;做了
/// 换算反而会和行上显示的日期对不上。区间筛选、按月分段、按日分段、合计
/// 里的天数全部用这个口径,几处才归得到同一天。
///
/// **成批的数据别在循环里调它**:构造一个本地 DateTime 要向操作系统查
/// 时区偏移,Windows 上一次约 40 微秒(2026-12-12 实测),一万笔就是 0.4
/// 秒。要比较先后或拼键时,把存储的交易日期直接传给
/// [calendarDayBefore]、[txnMonthKey]、[txnDayKey]——它们只读年、月、日,
/// 结果与本函数的返回值逐位相同。
DateTime txnCalendarDay(Transaction txn) {
  final d = txn.transactionDate;
  return DateTime(d.year, d.month, d.day);
}

/// 日历日所在的年月。
({int year, int month}) txnCalendarMonth(DateTime calendarDay) =>
    (year: calendarDay.year, month: calendarDay.month);

/// 日历日 [a] 是否早于日历日 [b]:只比年、月、日,不比时刻,也不受两个值
/// 是不是 UTC 影响。区间的两端来自不同的地方——筛选状态给的是本地零点,
/// 别的调用方给的是「YYYY-MM-DD」解析出或归一化成的 UTC 零点——按时刻比
/// 会差出几个小时,刚好把边界当天的交易挤出去。
///
/// 两个参数都只读年、月、日:直接传存储的交易日期即可,不必先取日历日。
bool calendarDayBefore(DateTime a, DateTime b) {
  if (a.year != b.year) return a.year < b.year;
  if (a.month != b.month) return a.month < b.month;
  return a.day < b.day;
}

String _two(int n) => n.toString().padLeft(2, '0');

/// 月键,形如 `2026-12`:合计的 `byMonth` 与列表的月分段共用同一个拼法。
///
/// [calendarDay] 只读年、月:直接传存储的交易日期即可,不必先取日历日。
String txnMonthKey(DateTime calendarDay) =>
    '${calendarDay.year}-${_two(calendarDay.month)}';

/// 日键,形如 `2026-12-10`:合计的 `countByDay` 与列表的日分段共用同一个拼法。
///
/// [calendarDay] 只读年、月、日:直接传存储的交易日期即可,不必先取日历日。
String txnDayKey(DateTime calendarDay) =>
    '${txnMonthKey(calendarDay)}-${_two(calendarDay.day)}';
