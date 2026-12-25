import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yucai_client/core/theme/app_design.dart';
import 'package:yucai_client/core/theme/app_theme.dart';
// F15-T1 探针挂载 debt 共享件(debt_list_widgets re-export DebtListFilter)。
import 'package:yucai_client/core/widgets/debt_list_widgets.dart';
// F15-T2 探针挂载 transaction 模块件(SummaryCard)。
import 'package:yucai_client/transaction/presentation/widgets/summary_card.dart';

void main() {
  group('YucaiTheme v2 tokens (A+B dual theme)', () {
    final light = YucaiTheme.light();
    final dark = YucaiTheme.dark();

    test('light = 晨白:净白底 + 翡翠绿主色', () {
      expect(light.bg, const Color(0xFFF8FAFC));
      expect(light.surface, Colors.white);
      expect(light.accent, const Color(0xFF047857));
      expect(light.accentDeep, const Color(0xFF047857));
      expect(light.onAccent, Colors.white);
      expect(light.fg, const Color(0xFF0F172A));
      expect(light.muted, const Color(0xFF5D6B80));
      expect(light.positive, const Color(0xFF047857));
      expect(light.negative, const Color(0xFFE11D48));
      // 亮色侧栏 = 白底 + 翡翠激活(替代 v1 深色侧栏)。
      expect(light.sidebarBg, Colors.white);
      expect(light.sidebarActiveBg, const Color(0xFFECFDF5));
      expect(light.sidebarActiveFg, const Color(0xFF047857));
    });

    test('dark = 墨鎏金:墨黑底 + 鎏金主色', () {
      expect(dark.bg, const Color(0xFF0B0E13));
      expect(dark.surface, const Color(0xFF141922));
      expect(dark.border, const Color(0xFF232B38));
      expect(dark.accent, const Color(0xFFE8C07A));
      expect(dark.accentDeep, const Color(0xFFC9964A));
      expect(dark.onAccent, const Color(0xFF1A1408));
      expect(dark.fg, const Color(0xFFF2F4F8));
      expect(dark.muted, const Color(0xFF8B93A3));
      expect(dark.positive, const Color(0xFF34D399));
      expect(dark.negative, const Color(0xFFF87171));
      expect(dark.info, const Color(0xFF22D3EE));
      // 暗色侧栏 = 墨黑一体 + 金色激活。
      expect(dark.sidebarBg, const Color(0xFF0E1219));
      expect(dark.sidebarActiveFg, const Color(0xFFE8C07A));
    });

    test('light/dark differ on identity-critical tokens', () {
      expect(light.accent, isNot(dark.accent));
      expect(light.bg, isNot(dark.bg));
      expect(light.surface, isNot(dark.surface));
    });

    test('lerp interpolates accent between themes', () {
      final mid = light.lerp(dark, 0.5);
      expect(
        mid.accent,
        Color.lerp(const Color(0xFF047857), const Color(0xFFE8C07A), 0.5),
      );
    });

    test('copyWith overrides only the given field', () {
      final copy = light.copyWith(accent: const Color(0xFF123456));
      expect(copy.accent, const Color(0xFF123456));
      expect(copy.bg, light.bg);
      expect(copy, isNot(light));
    });

    test('equality is value-based', () {
      expect(YucaiTheme.light(), YucaiTheme.light());
      expect(YucaiTheme.dark(), isNot(YucaiTheme.light()));
    });
  });

  group('AppTheme v2 (ThemeData wiring)', () {
    test('light() is light-brightened and carries YucaiTheme extension', () {
      final theme = AppTheme.light();
      expect(theme.brightness, Brightness.light);
      expect(theme.scaffoldBackgroundColor, const Color(0xFFF8FAFC));
      expect(theme.colorScheme.primary, const Color(0xFF047857));
      final yucai = theme.extension<YucaiTheme>();
      expect(yucai, YucaiTheme.light());
    });

    test('dark() is dark-brightened and carries YucaiTheme extension', () {
      final theme = AppTheme.dark();
      expect(theme.brightness, Brightness.dark);
      expect(theme.scaffoldBackgroundColor, const Color(0xFF0B0E13));
      expect(theme.colorScheme.primary, const Color(0xFFE8C07A));
      expect(theme.colorScheme.onPrimary, const Color(0xFF1A1408));
      expect(theme.extension<YucaiTheme>(), YucaiTheme.dark());
    });

    test('v2 is all-sans: display family no longer serif Georgia', () {
      // v1 用 Georgia serif 标题;v2 全无衬线(Windows 中文 serif 发虚)。
      expect(AppTypography.displayFamily, isNot('Georgia'));
      expect(AppTypography.displayFamily, AppTypography.bodyFamily);
    });

    test('legacy AppColors re-pointed to v2 light tokens (transition shim)',
        () {
      expect(AppColors.bg, const Color(0xFFF8FAFC));
      expect(AppColors.accent, const Color(0xFF047857));
      expect(AppColors.accentSoft, const Color(0xFFECFDF5));
      // v1 值不再出现。
      expect(AppColors.bg, isNot(const Color(0xFFF7F6F2)));
      expect(AppColors.accent, isNot(const Color(0xFFB08D57)));
    });

    test('v2 radius scale bumped one notch (sm 12 / lg 16 / xl 24)', () {
      expect(AppRadius.sm, 12.0);
      expect(AppRadius.lg, 16.0);
      expect(AppRadius.xl, 24.0);
    });
  });

  group('context.yucai follows the ambient theme (F4 dark-awareness)', () {
    testWidgets('reads dark tokens under AppTheme.dark()', (tester) async {
      YucaiTheme? captured;
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.dark(),
        home: Builder(
          builder: (context) {
            captured = context.yucai;
            return const SizedBox.shrink();
          },
        ),
      ));
      expect(captured, isNotNull);
      expect(captured!.bg, const Color(0xFF0B0E13));
      expect(captured!.accent, const Color(0xFFE8C07A));
    });

    testWidgets('reads light tokens under AppTheme.light()', (tester) async {
      YucaiTheme? captured;
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light(),
        home: Builder(
          builder: (context) {
            captured = context.yucai;
            return const SizedBox.shrink();
          },
        ),
      ));
      expect(captured!.bg, const Color(0xFFF8FAFC));
      expect(captured!.accent, const Color(0xFF047857));
    });

    testWidgets('falls back to light tokens under a bare MaterialApp '
        '(test harnesses mounting pages without AppTheme)', (tester) async {
      YucaiTheme? captured;
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) {
            captured = context.yucai;
            return const SizedBox.shrink();
          },
        ),
      ));
      expect(captured, YucaiTheme.light());
    });

    // F15-T1:debt 共享件迁移(core/widgets 清 AppColors)的最小暗色守卫 ——
    // 筛选条文本/激活 chip 配色必须读暗色令牌(旧 AppColors 静态量 = 亮色锁定,
    // 会把 0xFF64748B 等 v1 亮色值漏进暗色)。
    testWidgets('debt shared widget (DebtListFilterSegmented) renders dark '
        'tokens under AppTheme.dark() (F15-T1 guard)', (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: Center(
            child: DebtListFilterSegmented(
              filter: DebtListFilter.active,
              activeCount: 2,
              settledCount: 1,
              overdueCount: 0,
              onChanged: (_) {},
            ),
          ),
        ),
      ));
      // 未激活段 label = dark muted(#8B93A3);激活段 label = dark fg(#F2F4F8)。
      final inactive = tester.widget<Text>(find.text('全部'));
      expect(inactive.style!.color, const Color(0xFF8B93A3));
      final active = tester.widget<Text>(find.text('进行中'));
      expect(active.style!.color, const Color(0xFFF2F4F8));
      // 激活段 count pill 数字 = dark accentDeep(原 AppColors.accentHover 映射)。
      final activeCount = tester.widget<Text>(find.text('2'));
      expect(activeCount.style!.color, const Color(0xFFC9964A));
    });

    // F15-T2:transaction 模块件迁移(模块页清 AppColors)的最小暗色守卫 ——
    // 月度汇总卡语义色必须读暗色令牌(旧 AppColors 静态量 = 亮色锁定,会把
    // 0xFF059669 等 v2 亮色值漏进暗色)。
    testWidgets('transaction module widget (SummaryCard) renders dark '
        'tokens under AppTheme.dark() (F15-T2 guard)', (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: Center(
            child: SummaryCard(
              incomeCents: 100000,
              expenseCents: 40000,
              netCents: 60000,
              dailyAvgCents: 1667,
            ),
          ),
        ),
      ));
      // 收入卡 label = dark muted(#8B93A3);金额 = dark positive(#34D399)。
      // F81 ADR-13:标题不带范围,是「收入」。
      final incomeLabel = tester.widget<Text>(find.text('收入'));
      expect(incomeLabel.style!.color, const Color(0xFF8B93A3));
      final incomeValue = tester.widget<Text>(find.text('¥1,000.00'));
      expect(incomeValue.style!.color, const Color(0xFF34D399));
      // 支出金额 = dark negative(#F87171)。
      final expenseValue = tester.widget<Text>(find.text('¥400.00'));
      expect(expenseValue.style!.color, const Color(0xFFF87171));
    });
  });
}
