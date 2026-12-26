// F81 时间范围(spec FR-11、FR-16、FR-17,design ADR-8 / L3):筛选状态里的
// 「月份」换成一个纯值——快捷项、某年某月、自定义起止。快捷项在每次查询
// 时按「现在」换算成闭区间;页头、汇总卡、空状态的文字都从同一个标签
// 函数取。
import 'package:flutter_test/flutter_test.dart';

import 'package:yucai_client/transaction/domain/txn_range.dart';

void main() {
  final now = DateTime(2026, 12, 12, 10, 54);
  DateTime d(int y, int m, int day) => DateTime(y, m, day);

  group('换算成闭区间(F81 / FR-11、FR-16)', () {
    test('五个快捷项', () {
      expect(const TxnRange.preset(TxnRangePreset.thisMonth).resolve(now),
          (from: d(2026, 12, 1), to: d(2026, 12, 31)));
      expect(const TxnRange.preset(TxnRangePreset.lastMonth).resolve(now),
          (from: d(2026, 11, 1), to: d(2026, 11, 30)));
      expect(const TxnRange.preset(TxnRangePreset.last3Months).resolve(now),
          (from: d(2026, 10, 1), to: d(2026, 12, 31)));
      expect(const TxnRange.preset(TxnRangePreset.thisYear).resolve(now),
          (from: d(2026, 1, 1), to: d(2026, 12, 31)));
      expect(TxnRange.allTime.resolve(now), (from: null, to: null));
    });

    test('跨年与闰年', () {
      expect(const TxnRange.preset(TxnRangePreset.last3Months).resolve(DateTime(2026, 2, 15)),
          (from: d(2025, 12, 1), to: d(2026, 2, 28)));
      expect(const TxnRange.preset(TxnRangePreset.lastMonth).resolve(DateTime(2026, 1, 1)),
          (from: d(2025, 12, 1), to: d(2025, 12, 31)));
      expect(const TxnRange.preset(TxnRangePreset.thisMonth).resolve(DateTime(2028, 2, 3)),
          (from: d(2028, 2, 1), to: d(2028, 2, 29)));
    });

    test('某年某月;自定义起止只取年月日,选反时对调(FR-17)', () {
      expect(const TxnRange.month(2025, 3).resolve(now),
          (from: d(2025, 3, 1), to: d(2025, 3, 31)));
      expect(const TxnRange.month(2028, 2).resolve(now),
          (from: d(2028, 2, 1), to: d(2028, 2, 29)));
      expect(
          TxnRange.custom(DateTime(2026, 11, 10, 9), DateTime(2026, 11, 20, 23, 30))
              .resolve(now),
          (from: d(2026, 11, 10), to: d(2026, 11, 20)));
      expect(TxnRange.custom(d(2026, 11, 20), d(2026, 11, 10)).resolve(now),
          (from: d(2026, 11, 10), to: d(2026, 11, 20)));
      expect(TxnRange.custom(d(2026, 11, 11), d(2026, 11, 11)).resolve(now),
          (from: d(2026, 11, 11), to: d(2026, 11, 11)));
    });
  });

  group('标签(F81:页头、汇总卡、空状态同出一路)', () {
    test('五个快捷项', () {
      expect(const TxnRange.preset(TxnRangePreset.thisMonth).label(now), '本月');
      expect(const TxnRange.preset(TxnRangePreset.lastMonth).label(now), '上月');
      expect(const TxnRange.preset(TxnRangePreset.last3Months).label(now), '近 3 个月');
      expect(const TxnRange.preset(TxnRangePreset.thisYear).label(now), '今年');
      expect(TxnRange.allTime.label(now), '全部时间');
    });

    test('某年某月;自定义起止——同年只写一次年份,跨年两端都带年份,同一天只写一个日期', () {
      expect(const TxnRange.month(2026, 10).label(now), '2026 年 10 月');
      expect(const TxnRange.month(2025, 3).label(now), '2025 年 3 月');
      expect(TxnRange.custom(d(2026, 11, 10), d(2026, 11, 20)).label(now),
          '2026 年 11 月 10 日 – 11 月 20 日');
      expect(TxnRange.custom(d(2025, 12, 20), d(2026, 1, 5)).label(now),
          '2025 年 12 月 20 日 – 2026 年 1 月 5 日');
      expect(TxnRange.custom(d(2026, 11, 11), d(2026, 11, 11)).label(now),
          '2026 年 11 月 11 日');
    });
  });

  // 范围钮靠相等来高亮当前项,筛选行靠它判断「与缺省是不是同一个选择」——
  // 所以必须是按值比较,不能是按引用。
  group('按值比较相等', () {
    test('同一种取值、同样的数,就是同一个范围', () {
      expect(const TxnRange.month(2026, 10), const TxnRange.month(2026, 10));
      expect(const TxnRange.preset(TxnRangePreset.lastMonth),
          const TxnRange.preset(TxnRangePreset.lastMonth));
      expect(TxnRange.allTime, const TxnRange.preset(TxnRangePreset.allTime));
      expect(TxnRange.custom(d(2026, 11, 10), d(2026, 11, 20)),
          TxnRange.custom(DateTime(2026, 11, 20, 23), d(2026, 11, 10)));
    });

    test('取值不同就不相等', () {
      expect(const TxnRange.month(2026, 10), isNot(const TxnRange.month(2026, 11)));
      expect(TxnRange.allTime, isNot(const TxnRange.preset(TxnRangePreset.thisMonth)));
      expect(const TxnRange.month(2026, 10),
          isNot(TxnRange.custom(d(2026, 10, 1), d(2026, 10, 31))));
      expect(const TxnRange.preset(TxnRangePreset.thisMonth),
          isNot(const TxnRange.month(2026, 12)));
    });
  });

  // 范围钮的面板要知道「当前是不是某个快捷项 / 某年某月」,筛选迁移要知道
  // 「当前是不是自定义区间」——三种取值各有一个访问器,不是这种取值时是 null。
  group('取值访问器', () {
    test('是哪一种取值就返回哪一种的数,其余是 null', () {
      expect(TxnRange.allTime.asPreset, TxnRangePreset.allTime);
      expect(const TxnRange.preset(TxnRangePreset.lastMonth).asPreset,
          TxnRangePreset.lastMonth);
      expect(const TxnRange.month(2026, 10).asMonth, (year: 2026, month: 10));
      expect(TxnRange.custom(d(2026, 11, 10), d(2026, 11, 20)).asCustom,
          (from: d(2026, 11, 10), to: d(2026, 11, 20)));
      expect(const TxnRange.month(2026, 10).asPreset, isNull);
      expect(TxnRange.allTime.asMonth, isNull);
      expect(TxnRange.allTime.asCustom, isNull);
      expect(TxnRange.custom(d(2026, 11, 10), d(2026, 11, 20)).asMonth, isNull);
    });
  });
}
