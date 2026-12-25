import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yucai_client/core/theme/app_design.dart';
import 'package:yucai_client/core/theme/app_theme.dart';
import 'package:yucai_client/core/widgets/debt_detail_widgets.dart';
import 'package:yucai_client/core/widgets/debt_view_semantics.dart';
import 'package:yucai_client/debt/domain/entities/debt_entity.dart';
import 'package:yucai_client/debt/domain/value_objects.dart';

/// 负债 / 债权详情页顶部大卡是两个主题一致的固定深色渐变面,卡上的辅助文字与
/// 趋势胶囊的绿不跟主题的灰与绿走——亮色主题的灰压在它上面只有 2.98 到 3.09,
/// 绿只有 2.47 到 2.56(F85)。
void main() {
  Debt debt() => Debt(
        id: 'd1',
        accountId: 'a1',
        counterparty: '测试银行 · 消费贷',
        interestRate: 0.06,
        amortization: AmortizationMethod.equalPrincipalInterest,
        startDate: DateTime(2026, 2, 15),
        dueDate: DateTime(2027, 2, 15),
        totalPrincipalCents: 10000000,
        remainingPrincipalCents: 7574200,
        version: 1,
        createdAt: DateTime(2026, 2, 15),
        updatedAt: DateTime(2026, 6, 1),
        remainingTrendCents: -869900, // 负 = 较上月减少 = 绿胶囊
      );

  Future<void> pump(WidgetTester t, ThemeData theme) async {
    await t.pumpWidget(MaterialApp(
      theme: theme,
      home: Scaffold(
        body: SingleChildScrollView(
          child: DebtDetailHero(
            sem: DebtViewSemantics.debt,
            debt: debt(),
            preferred: 'CNY',
            paidCount: 12,
            total: 36,
            badgeLabel: '还款中',
            avatarColor: Colors.teal,
          ),
        ),
      ),
    ));
    await t.pumpAndSettle();
  }

  Iterable<Text> textsOf(WidgetTester t, Finder scope) => t.widgetList<Text>(
      find.descendant(of: scope, matching: find.byType(Text)));

  for (final (name, theme) in [
    ('亮色', AppTheme.light()),
    ('暗色', AppTheme.dark()),
  ]) {
    testWidgets('$name 主题:大卡上的辅助文字取暗色主题的灰,趋势胶囊取暗色主题的绿',
        (t) async {
      await pump(t, theme);
      final hero = find.byType(DebtDetailHero);
      final onDark = YucaiTheme.dark();
      const sem = DebtViewSemantics.debt;

      // 趋势胶囊:金额、箭头与两成透底都来自同一个绿。
      final pill = find.byKey(const ValueKey('heroDelta'));
      expect(pill, findsOneWidget);
      expect(textsOf(t, pill).single.style?.color, onDark.positive);
      expect(
          t
              .widget<Icon>(find.descendant(of: pill, matching: find.byType(Icon)))
              .color,
          onDark.positive);
      expect((t.widget<Container>(pill).decoration as BoxDecoration).color,
          onDark.positive.withValues(alpha: 0.20));

      // 点名的几处辅助文字。
      expect(
          t.widget<Text>(find.text(sem.detailHeroRemainingLabel)).style?.color,
          onDark.muted);
      // 先确认找得到再断言:遍历写法在找不到时会一声不响地跳过。
      final periods = find.textContaining('36 期');
      expect(periods, findsWidgets);
      for (final text in textsOf(t, periods)) {
        expect(text.style?.color, onDark.muted, reason: '「${text.data}」');
      }
      expect(
          t
              .widget<Text>(find.textContaining(sem.detailHeroPaidProgCollected))
              .style
              ?.color,
          onDark.muted);

      // 整张大卡上没有任何字用亮色主题的绿或灰(四格标签、元信息行都在内)。
      final allTexts = textsOf(t, hero).toList();
      expect(allTexts, isNotEmpty);
      for (final text in allTexts) {
        final what = text.data ?? text.textSpan?.toPlainText() ?? '';
        expect(text.style?.color, isNot(YucaiTheme.light().muted),
            reason: '「$what」用了亮色主题的灰');
        expect(text.style?.color, isNot(YucaiTheme.light().positive),
            reason: '「$what」用了亮色主题的绿');
      }
    });
  }
}
