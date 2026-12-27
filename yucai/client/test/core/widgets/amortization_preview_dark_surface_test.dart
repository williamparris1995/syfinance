import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yucai_client/core/theme/app_design.dart';
import 'package:yucai_client/core/theme/app_theme.dart';
import 'package:yucai_client/core/widgets/amortization_preview.dart';

/// 新建债务 / 债权表单的还款预览卡是两个主题一致的固定深色渐变面,卡上的辅助
/// 文字不跟主题的灰走——亮色主题的灰压在它上面只有 2.66 到 2.94(F85)。
void main() {
  const sectionLabel = 'LIVE PREVIEW · 还款计划预览';
  const footNote = '前 5 期预览 · 实际以放款为准';

  Future<void> pump(WidgetTester t, ThemeData theme) async {
    await t.pumpWidget(MaterialApp(
      theme: theme,
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 372, // 桌面端表单右侧预览列的宽度
            child: AmortizationPreview(
              title: '测试银行 · 等额本息',
              sectionLabel: sectionLabel,
              footNote: footNote,
              preview: AmortizationPreviewData(
                label: '月供',
                headlineAmount: 879.59,
                n: 12,
                totalInterest: 555.08,
                totalPayment: 10555.08,
                annualRate: 0.06,
                rows: [
                  AmortizationPreviewRow(
                    index: 1,
                    date: DateTime(2026, 1, 15),
                    principal: 829.59,
                    interest: 50,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ));
    await t.pumpAndSettle();
  }

  Iterable<Text> textsOf(WidgetTester t) => t.widgetList<Text>(find.descendant(
      of: find.byKey(const ValueKey('amortizationPreview')),
      matching: find.byType(Text)));

  for (final (name, theme) in [
    ('亮色', AppTheme.light()),
    ('暗色', AppTheme.dark()),
  ]) {
    testWidgets('$name 主题:预览卡上的辅助文字取暗色主题的灰', (t) async {
      await pump(t, theme);
      final onDark = YucaiTheme.dark();

      // F87:利息子行写到分(此前取整到元,写的是「利息 ¥50」)。
      for (final label in [sectionLabel, '月供', '2026-01-15', '利息 ¥50.00', footNote]) {
        expect(t.widget<Text>(find.text(label)).style?.color, onDark.muted,
            reason: '「$label」');
      }
      // 白系标题、金额与金色的年化是卡内固定色,两个主题一致。
      expect(t.widget<Text>(find.text('测试银行 · 等额本息')).style?.color,
          Colors.white);

      // 整张卡上没有任何字用亮色主题的绿或灰。
      for (final text in textsOf(t)) {
        final what = text.data ?? text.textSpan?.toPlainText() ?? '';
        expect(text.style?.color, isNot(YucaiTheme.light().muted),
            reason: '「$what」用了亮色主题的灰');
        expect(text.style?.color, isNot(YucaiTheme.light().positive),
            reason: '「$what」用了亮色主题的绿');
      }
    });
  }
}
