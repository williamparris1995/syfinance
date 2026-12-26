import 'package:flutter/material.dart';

import 'package:yucai_client/core/theme/app_design.dart';
import 'package:yucai_client/core/widgets/data_card.dart';
import 'package:yucai_client/transaction/presentation/widgets/responsive_layout.dart';

/// 汇总四卡(收入 / 支出 / 净额 / 日均)。
///
/// **纯 UI 组件**：四个数值以分（cents）传入，本组件只负责排版与配色。
/// 不接 bloc / repository —— 页面从列表状态里的合计取数(F81 FR-8)。
///
/// 配色遵循设计规范：收入绿 [context.yucai.positive]、支出红
/// [context.yucai.negative]、净额按正负染色，日均中性。数字采用 tabular-nums 等宽对齐。
/// 标题不带范围(F81 ADR-13):范围只在页头写一次,卡片跟着当前筛选变。
/// 日均卡下面一行小字写算法:「净额 ÷ 有收支的天数(N 天)」,N 是 [activeDays]。
/// Mobile 单列堆叠；Tablet 2×2；Desktop 一行 4 张。
class SummaryCard extends StatelessWidget {
  const SummaryCard({
    super.key,
    required this.incomeCents,
    required this.expenseCents,
    required this.netCents,
    required this.dailyAvgCents,
    this.activeDays = 0,
    this.currencySymbol = '¥',
  });

  /// 收入（分）。
  final int incomeCents;

  /// 支出（分）。
  final int expenseCents;

  /// 净额（分，可负）= 收入 − 支出。
  final int netCents;

  /// 日均（分）= 净额 ÷ [activeDays]。
  final int dailyAvgCents;

  /// 有收入或支出的日历日个数;写在日均卡下面的小字里。
  final int activeDays;

  final String currencySymbol;

  @override
  Widget build(BuildContext context) {
    return ResponsiveLayout(
      mobile: _grid(context, sliver: false, crossAxisCount: 1),
      tablet: _grid(context, sliver: false, crossAxisCount: 2),
      desktop: _row(context),
    );
  }

  Widget _row(BuildContext context) {
    // 四张卡等高:日均卡多一行小字,不把另外三张顶得高低不齐。外层的纵向
    // 布局高度没有上界,先按最高的一张定高,再让四张拉满。
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: _cell(context, _SummaryKind.income, incomeCents)),
          const SizedBox(width: AppSpacing.sm),
          Expanded(child: _cell(context, _SummaryKind.expense, expenseCents)),
          const SizedBox(width: AppSpacing.sm),
          Expanded(child: _cell(context, _SummaryKind.net, netCents)),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
              child: _cell(context, _SummaryKind.dailyAvg, dailyAvgCents,
                  activeDays: activeDays)),
        ],
      ),
    );
  }

  Widget _grid(BuildContext context,
      {required bool sliver, required int crossAxisCount}) {
    final cards = [
      _cell(context, _SummaryKind.income, incomeCents),
      _cell(context, _SummaryKind.expense, expenseCents),
      _cell(context, _SummaryKind.net, netCents),
      _cell(context, _SummaryKind.dailyAvg, dailyAvgCents,
          activeDays: activeDays),
    ];
    return GridView.count(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      crossAxisCount: crossAxisCount,
      mainAxisSpacing: AppSpacing.sm,
      crossAxisSpacing: AppSpacing.sm,
      childAspectRatio: 2.6,
      children: cards,
    );
  }

  Widget _cell(BuildContext context, _SummaryKind kind, int cents,
      {int activeDays = 0}) {
    final color = kind.colorFor(context, cents);
    return DataCard(
      padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md, vertical: AppSpacing.sm + 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            kind.label,
            style: TextStyle(
              color: context.yucai.muted,
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            formatSummaryAmount(
              cents,
              signed: kind == _SummaryKind.net ||
                  kind == _SummaryKind.dailyAvg,
                currencySymbol: currencySymbol),
            style: TextStyle(
              color: color,
              fontSize: 22,
              fontWeight: FontWeight.w600,
              fontFeatures: AppTypography.tabularFigures,
            ),
          ),
          if (kind == _SummaryKind.dailyAvg) ...[
            const SizedBox(height: 4),
            Text(
              dailyAvgNote(activeDays),
              style: TextStyle(
                color: context.yucai.muted,
                fontSize: 11,
                fontFeatures: AppTypography.tabularFigures,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 分 → 「¥1,234.56」(货币符号 + 千分位 + 两位小数)。纯本地格式化,不引
/// intl。汇总卡、列表的月节头与空状态共用(F81 FR-5)。[signed] 为真且
/// [cents] 为负时保留负号;否则按绝对值(收入、支出)。净额与日均带符号:
/// 日均就是净额 ÷ 有收支的天数(F81 FR-10)。原先日均按绝对值,净额为负
/// 时卡上的数与它下面那行小字正好相反(整功能评审 G2-Sp-2)。
String formatSummaryAmount(int cents,
    {bool signed = false, String currencySymbol = '¥'}) {
  final sign = signed && cents < 0 ? '-' : '';
  return '$sign$currencySymbol${_formatAbs(cents)}';
}

/// 分 → 「1,234.56」(千分位 + 两位小数),不带符号。
String _formatAbs(int cents) {
  final abs = cents.abs();
  final yuan = abs ~/ 100;
  final frac = (abs % 100).toString().padLeft(2, '0');
  return '${_groupThousands(yuan)}.$frac';
}

String _groupThousands(int yuan) {
  final s = yuan.toString();
  final buf = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
    buf.write(s[i]);
  }
  return buf.toString();
}

/// 日均下面那行小字:「净额 ÷ 有收支的天数(N 天)」。桌面的日均卡与手机
/// 汇总条的展开区共用(F81 FR-10)。
String dailyAvgNote(int activeDays) => '净额 ÷ 有收支的天数($activeDays 天)';

enum _SummaryKind { income, expense, net, dailyAvg }

extension _SummaryKindX on _SummaryKind {
  String get label {
    switch (this) {
      case _SummaryKind.income:
        return '收入';
      case _SummaryKind.expense:
        return '支出';
      case _SummaryKind.net:
        return '净额';
      case _SummaryKind.dailyAvg:
        return '日均';
    }
  }

  /// F4-P2:语义色经 context.yucai 解析(暗色跟随主题提亮档)。
  Color colorFor(BuildContext context, int cents) {
    switch (this) {
      case _SummaryKind.income:
        return context.yucai.positive;
      case _SummaryKind.expense:
        return context.yucai.negative;
      case _SummaryKind.net:
        return cents >= 0
            ? context.yucai.positive
            : context.yucai.negative;
      case _SummaryKind.dailyAvg:
        return context.yucai.fg;
    }
  }
}
