import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yucai_client/core/theme/app_design.dart';
import 'package:yucai_client/core/theme/app_theme.dart';
import 'package:yucai_client/report/presentation/widgets/income_expense_trend_chart.dart';
import 'package:yucai_client/report/presentation/widgets/monthly_comparison_bar.dart';
import 'package:yucai_client/transaction/domain/value_objects.dart';

/// 报表页两个图表的提示框是两个主题一致的固定深色面(#0E1219),面上的「收入」
/// 不跟主题的绿走——亮色主题的绿压在它上面只有 3.42(F85)。
void main() {
  for (final (name, theme) in [
    ('亮色', AppTheme.light()),
    ('暗色', AppTheme.dark()),
  ]) {
    testWidgets('$name 主题:月度对比柱状图的提示框「收入」取暗色主题的绿', (t) async {
      await t.pumpWidget(MaterialApp(
        theme: theme,
        home: const Scaffold(
          body: MonthlyComparisonBar(months: [
            MonthlySummary(year: 2026, month: 2, incomeCents: 10000, expenseCents: 6000),
          ]),
        ),
      ));
      await t.pumpAndSettle();

      final chart = t.widget<BarChart>(find.byType(BarChart));
      final group = chart.data.barGroups.single;
      final item = chart.data.barTouchData.touchTooltipData.getTooltipItem(
          group, 0, group.barRods.first, 0)!;
      final income = item.children!.single;
      expect(income.text, '收入  ¥100.00');
      expect(income.style!.color, YucaiTheme.dark().positive,
          reason: '提示框的底色两个主题一致,面上的绿要压得住深底');
    });

    testWidgets('$name 主题:收支趋势折线图的提示框「收入」取暗色主题的绿', (t) async {
      await t.pumpWidget(MaterialApp(
        theme: theme,
        home: const Scaffold(
          body: IncomeExpenseTrendChart(byDay: [
            DailySummary(date: '2026-07-01', byCategory: [
              CategoryTotal(
                  categoryId: 'inc',
                  name: '收入',
                  accountType: 'income',
                  amountCents: 10000),
            ]),
            DailySummary(date: '2026-07-02', byCategory: [
              CategoryTotal(
                  categoryId: 'inc',
                  name: '收入',
                  accountType: 'income',
                  amountCents: 8000),
            ]),
          ]),
        ),
      ));
      await t.pumpAndSettle();

      final chart = t.widget<LineChart>(find.byType(LineChart));
      final bar = chart.data.lineBarsData.first;
      final items = chart.data.lineTouchData.touchTooltipData.getTooltipItems(
          [LineBarSpot(bar, 0, bar.spots.first)]);
      final income = items.single!.children!.first;
      expect(income.text, '收入 ');
      expect(income.style!.color, YucaiTheme.dark().positive,
          reason: '提示框的底色两个主题一致,面上的绿要压得住深底');
    });
  }
}
