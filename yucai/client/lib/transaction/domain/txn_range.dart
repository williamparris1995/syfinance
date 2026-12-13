/// 时间范围的快捷项(F81,ADR-8)。
enum TxnRangePreset { thisMonth, lastMonth, last3Months, thisYear, allTime }

/// 时间范围:快捷项、某年某月、或自定义起止(F81,ADR-8)。
///
/// 是一个纯值。快捷项在每次查询时按「现在」换算成闭区间,应用开着跨过
/// 月份时也对;自定义起止是闭区间、只取年月日,起止选反时构造时就对调。
/// 月份、起止两个字段并列会组合出「既有月份又有起止」的无效状态,所以
/// 三种取值放在一个值里。页头副标题、范围钮的面板、汇总卡的标题、空状态
/// 的标题,都从同一个 [label] 取文字。按值比较相等。
sealed class TxnRange {
  const TxnRange._();

  const factory TxnRange.preset(TxnRangePreset preset) = _PresetRange;

  const factory TxnRange.month(int year, int month) = _MonthRange;

  /// 闭区间。[from]、[to] 只取年月日;晚的在前时对调。
  factory TxnRange.custom(DateTime from, DateTime to) {
    final a = DateTime(from.year, from.month, from.day);
    final b = DateTime(to.year, to.month, to.day);
    return a.isAfter(b) ? _CustomRange(b, a) : _CustomRange(a, b);
  }

  static const allTime = TxnRange.preset(TxnRangePreset.allTime);

  /// 换算成闭区间 `[from, to]`,两端都是本地零点的日历日;全部时间两端
  /// 都是 null。
  ({DateTime? from, DateTime? to}) resolve(DateTime now);

  /// 标签:本月 / 上月 / 近 3 个月 / 今年 / 全部时间 / `2026 年 10 月` /
  /// `2026 年 11 月 10 日 – 11 月 20 日`(跨年时两端都带年份;起止是同一天
  /// 时只写一个日期)。[now] 只留给以后可能按「现在」改口的快捷项,现在的
  /// 五个快捷项都是固定文字。
  String label(DateTime now);

  /// 三个取值访问器:是这种取值时返回它的数,不是时为 null。
  TxnRangePreset? get asPreset => null;

  ({int year, int month})? get asMonth => null;

  ({DateTime from, DateTime to})? get asCustom => null;
}

String _dayLabel(DateTime d, {required bool withYear}) => withYear
    ? '${d.year} 年 ${d.month} 月 ${d.day} 日'
    : '${d.month} 月 ${d.day} 日';

/// 某个月的 1 日与月末。
({DateTime from, DateTime to}) _monthBounds(int year, int month) =>
    (from: DateTime(year, month, 1), to: DateTime(year, month + 1, 0));

final class _PresetRange extends TxnRange {
  const _PresetRange(this.preset) : super._();

  final TxnRangePreset preset;

  @override
  ({DateTime? from, DateTime? to}) resolve(DateTime now) => switch (preset) {
        // 本月 = 当月 1 日到月末。
        TxnRangePreset.thisMonth => _monthBounds(now.year, now.month),
        // 上月 = 上月 1 日到上月月末(月号 0 由 DateTime 归到上一年 12 月)。
        TxnRangePreset.lastMonth => _monthBounds(now.year, now.month - 1),
        // 近 3 个月 = 两个月前的 1 日到本月月末。
        TxnRangePreset.last3Months => (
          from: DateTime(now.year, now.month - 2, 1),
          to: DateTime(now.year, now.month + 1, 0),
        ),
        TxnRangePreset.thisYear => (
          from: DateTime(now.year, 1, 1),
          to: DateTime(now.year, 12, 31),
        ),
        TxnRangePreset.allTime => (from: null, to: null),
      };

  @override
  String label(DateTime now) => switch (preset) {
        TxnRangePreset.thisMonth => '本月',
        TxnRangePreset.lastMonth => '上月',
        TxnRangePreset.last3Months => '近 3 个月',
        TxnRangePreset.thisYear => '今年',
        TxnRangePreset.allTime => '全部时间',
      };

  @override
  bool operator ==(Object other) =>
      other is _PresetRange && other.preset == preset;

  @override
  int get hashCode => preset.hashCode;

  @override
  TxnRangePreset? get asPreset => preset;
}

final class _MonthRange extends TxnRange {
  const _MonthRange(this.year, this.month) : super._();

  final int year;
  final int month;

  @override
  ({DateTime? from, DateTime? to}) resolve(DateTime now) =>
      _monthBounds(year, month);

  @override
  String label(DateTime now) => '$year 年 $month 月';

  @override
  bool operator ==(Object other) =>
      other is _MonthRange &&
      other.year == year &&
      other.month == month;

  @override
  int get hashCode => Object.hash(year, month);

  @override
  ({int year, int month})? get asMonth => (year: year, month: month);
}

final class _CustomRange extends TxnRange {
  const _CustomRange(this.from, this.to) : super._();

  final DateTime from;
  final DateTime to;

  @override
  ({DateTime? from, DateTime? to}) resolve(DateTime now) =>
      (from: from, to: to);

  @override
  String label(DateTime now) {
    final sameDay = from.year == to.year &&
        from.month == to.month &&
        from.day == to.day;
    if (sameDay) return _dayLabel(from, withYear: true);
    final sameYear = from.year == to.year;
    return '${_dayLabel(from, withYear: true)}'
        ' – ${_dayLabel(to, withYear: !sameYear)}';
  }

  @override
  bool operator ==(Object other) =>
      other is _CustomRange && other.from == from && other.to == to;

  @override
  int get hashCode => Object.hash(from, to);

  @override
  ({DateTime from, DateTime to})? get asCustom => (from: from, to: to);
}
