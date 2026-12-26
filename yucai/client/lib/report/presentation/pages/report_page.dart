/// 报表分析页(/reports,sidebar「工具 › 报表分析」,shell branch 10 索引页):
/// 月/年 summary 汇总条 + 三图表(收支趋势 / 支出分类占比 / 近 6 月对比)+
/// 标签口径筛选(F8)与历史日期切换(P0-2)。页头含 F43「财务报告」入口
/// 按钮(→ /reports/full,FR-1 面包屑「报表分析 › 财务报告」);类级说明
/// 见下方 ReportPage 文档。
library;

import 'package:dartz/dartz.dart' hide State;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:yucai_client/core/di/injection.dart';
import 'package:yucai_client/core/error/failures.dart';
import 'package:yucai_client/core/selection/page_text_selection.dart';
import 'package:yucai_client/core/selection/selection_tracker_scope.dart';
import 'package:yucai_client/core/theme/app_design.dart';
import 'package:yucai_client/core/widgets/data_card.dart';
import 'package:yucai_client/report/presentation/widgets/category_breakdown_pie.dart';
import 'package:yucai_client/report/presentation/widgets/income_expense_trend_chart.dart';
import 'package:yucai_client/report/presentation/widgets/monthly_comparison_bar.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_repository.dart';
import 'package:yucai_client/transaction/domain/value_objects.dart';
import 'package:yucai_client/transaction/presentation/widgets/filter_bar.dart';

/// 报表分析页（sidebar「工具 › 报表分析」）。
///
/// shell branch 10 索引页（router.dart：/reports；/reports/full 财务报告
/// 为其子路由，两页同 branch 双形态一致 —— 本票把原 shell 外顶层路由挂回
/// 应用内页）。侧栏/顶栏由 AppShell 承载（顶栏面包屑单级「报表分析」），
/// 页面自带顶栏（返回 + 标题条）退役，照财务报告页先例；口径控件（标签
/// 下拉 + 日期按钮 + 月/年 period segmented）与「财务报告」入口按钮收进
/// 页头 [_PageHead]（滚动内容首行，随内容滚动）。
///
/// body 用 FutureBuilder 拉 [TransactionRepository.summary]
/// （[MonthlySummary]：income/expense/net/dailyAvg + byDay + byCategory），
/// 渲染三图表 section：
///   1. 收支趋势（LineChart，byDay）
///   2. 分类占比（PieChart，byCategory）
///   3. 月度对比（BarChart，多月）
///
/// period 切换：[SummaryScope.month]（默认，按日聚合当月）↔
/// [SummaryScope.year]（按月聚合当年）。切换时重建 Future 重新拉取。
///
/// **历史日期切换**（P0-2）：[_selectedDate]（默认 `DateTime.now()`）作为
/// summary 与近 6 月对比的「锚点」月份/年份。页头日期按钮触发
/// [showDatePicker]：month scope 取年月（日忽略 → `'YYYY 年 M 月'`）；
/// year scope 以 [DatePickerMode.year] 起步（取年 → `'YYYY 年'`）。选日期后
/// 同时重载 summary 与月度对比，让两图对齐到同一锚点。
class ReportPage extends StatefulWidget {
  const ReportPage({super.key});

  @override
  State<ReportPage> createState() => _ReportPageState();
}

class _ReportPageState extends State<ReportPage> {
  SummaryScope _scope = SummaryScope.month;
  /// 当前选中的「锚点」日期。月 scope 只用年月;年 scope 只用年。
  /// 默认 `DateTime.now()`(当月/当年),用户可通过顶栏 picker 切到历史。
  DateTime _selectedDate = DateTime.now();
  /// 标签口径筛选(F8 FR-4/ADR-5):null = 全部(现状);非 null → summary
  /// 聚合仅含带该标签的交易(T1 管道聚合前按 junction 关联集过滤)。
  String? _selectedTagId;
  late Future<Either<Failure, MonthlySummary>> _future;
  /// 近 6 月月度对比数据(锚点月份 `_selectedDate` 往前 6 个月)。
  late Future<List<MonthlySummary>> _monthlyComparison;

  @override
  void initState() {
    super.initState();
    _future = _load();
    _monthlyComparison = _loadMonthlyComparison();
  }

  Future<Either<Failure, MonthlySummary>> _load() {
    return getIt<TransactionRepository>().summary(_selectedDate.year,
        _selectedDate.month,
        scope: _scope, tagId: _selectedTagId);
  }

  /// 并发拉取以 [_selectedDate] 为终点的近 6 个月 summary(month scope)。
  /// 各月独立 Either;任一失败折叠为跳过(drop),全失败 → 空列表 →
  /// 月度对比 chart 自身空态。tagId(F8 FR-4)随锚月同口径透传,两图不脱节。
  Future<List<MonthlySummary>> _loadMonthlyComparison() async {
    final futures = <Future<Either<Failure, MonthlySummary>>>[];
    for (var i = 5; i >= 0; i--) {
      // DateTime(y, m-i) 自动处理跨年（month<=0 → 前一年 12 月等）。
      final d = DateTime(_selectedDate.year, _selectedDate.month - i);
      futures.add(getIt<TransactionRepository>().summary(d.year, d.month,
          scope: SummaryScope.month, tagId: _selectedTagId));
    }
    final results = await Future.wait(futures);
    return [
      for (final r in results)
        r.fold<MonthlySummary?>((_) => null, (s) => s),
    ].whereType<MonthlySummary>().toList();
  }

  void _switchScope(SummaryScope s) {
    if (s == _scope) return;
    setState(() {
      _scope = s;
      _future = _load();
    });
  }

  /// F8 FR-4/ADR-5:标签筛选变化 → summary 与近 6 月对比一起重查(锚点日期
  /// 不动,只换口径)。同值不重查(避免空刷新)。「全部」(null)= 现状零变化。
  void _setTag(String? tagId) {
    if (tagId == _selectedTagId) return;
    setState(() {
      _selectedTagId = tagId;
      _future = _load();
      _monthlyComparison = _loadMonthlyComparison();
    });
  }

  /// 弹出 date picker 让用户选历史日期。month scope 默认日历模式（取年月,
  /// 日忽略）;year scope 以 year 模式起步（取年）。pick 到与当前相同的日期
  /// 不重载（避免空刷新）。`lastDate = now` 禁选未来（报表无未来数据）。
  Future<void> _pickDate() async {
    final today = DateTime.now();
    // 防 initialDate > lastDate 边界（_selectedDate 可能晚于 today 几毫秒）。
    final initial =
        _selectedDate.isAfter(today) ? today : _selectedDate;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: today,
      initialDatePickerMode: _scope == SummaryScope.year
          ? DatePickerMode.year
          : DatePickerMode.day,
      helpText: _scope == SummaryScope.year ? '选择年份' : '选择月份',
    );
    if (picked != null && picked != _selectedDate) {
      setState(() {
        _selectedDate = picked;
        _future = _load();
        _monthlyComparison = _loadMonthlyComparison();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    // 本票(挂回 shell,照财务报告页先例):顶栏(面包屑/搜索/主题钮)
    // 由 AppShell 承载,页面不再自带返回条;页头(标题 + 口径控件 +
    // 「财务报告」入口)随内容滚动(见 _PageHead)。
    return Scaffold(
      backgroundColor: context.yucai.bg,
      // 反馈1a 修复:页身自包选区;/reports/full 压栈时 isCurrent=false
      // 摘除(取舍见 current_route_selection_area.dart 头注)。
      // F82:全页面文字选中与复制(design L10):页身接在页面级组件上。
      body: PageTextSelection(child: _body()),
    );
  }

  Widget _body() {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg, AppSpacing.lg, AppSpacing.lg, AppSpacing.xl),
      // F82:全页面文字选中与复制(design L10):滚动区里面套登记处。
      child: SelectionTrackerScope(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1120),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _PageHead(
                  scope: _scope,
                  selectedDate: _selectedDate,
                  // F8 FR-4/ADR-5:头部标签下拉(复用 ADR-3 TxnTagPicker)。boundRemote
                  // 态整体不挂载(交付物 4:外层定宽 SizedBox 一并条件化,控件自身
                  // 也兜底自隐藏,避免空白占位)。
                  tagPicker: tagFilterAvailable()
                      ? SizedBox(
                          width: 170,
                          child: TxnTagPicker(
                              value: _selectedTagId, onChanged: _setTag),
                        )
                      : null,
                  onScopeChanged: _switchScope,
                  onPickDate: _pickDate,
                ),
                const SizedBox(height: AppSpacing.md),
                FutureBuilder<Either<Failure, MonthlySummary>>(
                  future: _future,
                  builder: (context, snap) {
                    if (snap.connectionState != ConnectionState.done) {
                      return SizedBox(
                        height: 320,
                        child: Center(
                          child: CircularProgressIndicator(
                              color: context.yucai.muted),
                        ),
                      );
                    }
                    if (!snap.hasData) {
                      return SizedBox(
                        height: 320,
                        child: _StateView(
                          icon: LucideIcons.alertCircle,
                          message: '加载失败',
                          onRetry: () => setState(() => _future = _load()),
                        ),
                      );
                    }
                    return snap.data!.fold(
                      (f) => SizedBox(
                        height: 320,
                        child: _StateView(
                          icon: LucideIcons.alertCircle,
                          message: f.message.isEmpty ? '加载失败' : f.message,
                          onRetry: () => setState(() => _future = _load()),
                        ),
                      ),
                      (summary) => _content(summary),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _content(MonthlySummary summary) {
    final periodLabel = _scope == SummaryScope.year
        ? '${summary.year} 年'
        : '${summary.year} 年 ${summary.month} 月';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SummaryStrip(summary: summary, periodLabel: periodLabel),
        const SizedBox(height: AppSpacing.md),
        _ChartSection(
          title: '收支趋势',
          child: IncomeExpenseTrendChart(
            byDay: summary.byDay,
            scope: summary.scope ?? _scope,
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        _ChartSection(
          title: '支出分类占比',
          child: CategoryBreakdownPie(
            slices: aggregateCategorySlices(summary),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        _ChartSection(
          title: '近 6 月对比',
          child: FutureBuilder<List<MonthlySummary>>(
            future: _monthlyComparison,
            builder: (context, snap) {
              if (snap.connectionState != ConnectionState.done) {
                return SizedBox(
                  height: 220,
                  child: Center(
                    child: CircularProgressIndicator(
                        color: context.yucai.muted),
                  ),
                );
              }
              final months = snap.data ?? const [];
              return MonthlyComparisonBar(months: months);
            },
          ),
        ),
      ],
    );
  }
}

// ───────────────── 页头:标题 + 口径控件 + 财务报告入口(原型 .page-head)
//
// 本票(挂回 shell,照财务报告页 _PageHead 先例):原自带顶栏(返回 +
// 标题 + 底色条的 60px chrome)退役,功能性控件收进滚动内容首行的页头
// —— 标题(24 档,与财务报告页同款)+ 副题 + 右侧控件组(标签下拉 +
// 日期按钮 + 月/年 segmented + 「财务报告」入口按钮)。

class _PageHead extends StatelessWidget {
  const _PageHead({
    required this.scope,
    required this.selectedDate,
    required this.onScopeChanged,
    required this.onPickDate,
    this.tagPicker,
  });

  final SummaryScope scope;
  final DateTime selectedDate;
  final ValueChanged<SummaryScope> onScopeChanged;
  final VoidCallback onPickDate;

  /// 标签筛选下拉槽位(F8 FR-4;null = boundRemote 态隐藏,不占位)。
  final Widget? tagPicker;

  /// 日期按钮文案。month scope → `'YYYY 年 M 月'`;year scope → `'YYYY 年'`。
  String get _dateLabel => scope == SummaryScope.year
      ? '${selectedDate.year} 年'
      : '${selectedDate.year} 年 ${selectedDate.month} 月';

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      // 宽度门槛 860(财务报告页用 760):本页控件组多 170 定宽标签下拉,
      // 760 档下 title(副题 ~286px)+ controls(~490px)临界溢出;860 起
      // 同行排布才稳,以下走窄列(标题在上、控件组在下)。
      final wide = c.maxWidth > 860;
      final controls = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // F8 FR-4:标签口径筛选,与日期/period 同属「口径」控件组
          //(null = boundRemote 隐藏时整体不渲染)。
          if (tagPicker != null) ...[
            tagPicker!,
            const SizedBox(width: AppSpacing.sm),
          ],
          _DateButton(
            key: const ValueKey('reportDateButton'),
            label: _dateLabel,
            onTap: onPickDate,
          ),
          const SizedBox(width: AppSpacing.sm),
          _PeriodSegmented(scope: scope, onChanged: onScopeChanged),
          const SizedBox(width: AppSpacing.sm),
          const _FinancialReportEntry(),
        ],
      );
      final title = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '报表分析',
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w700,
              color: context.yucai.fg,
              fontFamily: AppTypography.displayFamily,
              fontFamilyFallback: AppTypography.displayFallback,
            ),
          ),
          const SizedBox(height: 4),
          Text('按月或按年,纵览收支趋势、分类占比与月度对比',
              style: TextStyle(fontSize: 13, color: context.yucai.muted)),
        ],
      );
      if (wide) {
        return Row(
          children: [
            title,
            const Spacer(),
            controls,
          ],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          title,
          const SizedBox(height: AppSpacing.sm),
          controls,
        ],
      );
    });
  }
}

/// F43 T5(FR-1):「财务报告」入口按钮 → /reports/full(同 branch 子路由;
/// 面包屑语义:报表分析 › 财务报告)。
class _FinancialReportEntry extends StatelessWidget {
  const _FinancialReportEntry();

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => context.go('/reports/full'),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Container(
          key: const ValueKey('financialReportEntryButton'),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: context.yucai.accentSoft,
            borderRadius: AppRadius.smBorder,
            border: Border.all(color: context.yucai.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(LucideIcons.fileText,
                  size: 14, color: context.yucai.accentDeep),
              const SizedBox(width: 6),
              Text('财务报告',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: context.yucai.accentDeep,
                  )),
            ],
          ),
        ),
      ),
    );
  }
}

/// 顶栏日期选择按钮：日历图标 + 当前选中日期文案 + 下拉箭头，点击触发
/// [onTap]（页面弹 showDatePicker）。对齐 [_PeriodSegmented] 的 pill 风格
/// （surface 底 + border + sm 圆角）以读作同一组控件。
class _DateButton extends StatelessWidget {
  const _DateButton({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: '选择日期',
      child: GestureDetector(
        onTap: onTap,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: Container(
            padding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: context.yucai.surface,
              borderRadius: AppRadius.smBorder,
              border: Border.all(color: context.yucai.border),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(LucideIcons.calendar,
                    size: 14, color: context.yucai.muted),
                const SizedBox(width: 6),
                Text(label,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: context.yucai.fg,
                    )),
                const SizedBox(width: 4),
                Icon(LucideIcons.chevronDown,
                    size: 14, color: context.yucai.muted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 月/年 period 切换（pill segmented，对齐 app 圆角/配色 token）。
class _PeriodSegmented extends StatelessWidget {
  const _PeriodSegmented({required this.scope, required this.onChanged});

  final SummaryScope scope;
  final ValueChanged<SummaryScope> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: context.yucai.bg,
        borderRadius: AppRadius.smBorder,
        border: Border.all(color: context.yucai.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _segment(context, '月', scope == SummaryScope.month,
              () => onChanged(SummaryScope.month)),
          _segment(context, '年', scope == SummaryScope.year,
              () => onChanged(SummaryScope.year)),
        ],
      ),
    );
  }

  Widget _segment(
      BuildContext context, String label, bool selected, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
          decoration: BoxDecoration(
            color: selected ? context.yucai.accent : Colors.transparent,
            borderRadius: AppRadius.smBorder,
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              // 选中字 = onAccent(亮=白 / 暗=鎏金深墨,随 accent 双板)。
              color: selected ? context.yucai.onAccent : context.yucai.muted,
            ),
          ),
        ),
      ),
    );
  }
}

// ───────────────────────── 汇总条（income/expense/net/dailyAvg） ──────────

class _SummaryStrip extends StatelessWidget {
  const _SummaryStrip({required this.summary, required this.periodLabel});

  final MonthlySummary summary;
  final String periodLabel;

  @override
  Widget build(BuildContext context) {
    return DataCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(periodLabel,
              style: TextStyle(
                  color: context.yucai.muted,
                  fontSize: 12,
                  fontWeight: FontWeight.w500)),
          const SizedBox(height: AppSpacing.sm),
          LayoutBuilder(builder: (context, c) {
            final wide = c.maxWidth > 620;
            final stats = <_Stat>[
              _Stat('收入', summary.incomeCents, context.yucai.positive),
              _Stat('支出', summary.expenseCents, context.yucai.negative),
              _Stat(
                  '结余', summary.netCents, _netColor(context, summary.netCents)),
              _Stat('日均', summary.dailyAvgCents, context.yucai.fg),
            ];
            if (wide) {
              return Row(
                children: [
                  for (var i = 0; i < stats.length; i++) ...[
                    Expanded(child: _StatTile(stat: stats[i])),
                    if (i < stats.length - 1)
                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: 4),
                        child: SizedBox(
                            height: 32,
                            child: VerticalDivider(
                                width: 1, color: context.yucai.border)),
                      ),
                  ],
                ],
              );
            }
            return Wrap(
              spacing: AppSpacing.md,
              runSpacing: AppSpacing.sm,
              children: [for (final s in stats) _StatTile(stat: s)],
            );
          }),
        ],
      ),
    );
  }

  Color _netColor(BuildContext context, int cents) =>
      cents >= 0 ? context.yucai.positive : context.yucai.negative;
}

class _Stat {
  const _Stat(this.label, this.cents, this.valueColor);
  final String label;
  final int cents;
  final Color valueColor;
}

class _StatTile extends StatelessWidget {
  const _StatTile({required this.stat});
  final _Stat stat;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(stat.label,
            style:
                TextStyle(color: context.yucai.muted, fontSize: 12)),
        const SizedBox(height: 4),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            _formatCents(stat.cents),
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w600,
              color: stat.valueColor,
              letterSpacing: -0.3,
              fontFamily: AppTypography.displayFamily,
              fontFamilyFallback: AppTypography.displayFallback,
              fontFeatures: AppTypography.tabularFigures,
            ),
          ),
        ),
      ],
    );
  }

  String _formatCents(int cents) {
    final neg = cents < 0;
    final abs = cents.abs();
    final yuan = abs ~/ 100;
    final fen = (abs % 100).toString().padLeft(2, '0');
    final grouped = _groupThousands(yuan);
    return '${neg ? '-' : ''}¥ $grouped.$fen';
  }

  String _groupThousands(int n) {
    final s = n.toString();
    final buf = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
      buf.write(s[i]);
    }
    return buf.toString();
  }
}

// ───────────────────────── 图表 section（DataCard 包标题 + child） ─────────

/// 单个图表 section：DataCard 包标题 + 分隔线 + 任意 chart widget。
class _ChartSection extends StatelessWidget {
  const _ChartSection({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return DataCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style: const TextStyle(
                  fontSize: 17, fontWeight: FontWeight.w600)),
          const SizedBox(height: AppSpacing.sm),
          Divider(height: 1, color: context.yucai.border),
          const SizedBox(height: AppSpacing.sm),
          child,
        ],
      ),
    );
  }
}

// ───────────────────────── 三态：错误/空（带重试） ────────────────────────

class _StateView extends StatelessWidget {
  const _StateView({
    required this.icon,
    required this.message,
    required this.onRetry,
  });

  final IconData icon;
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 32, color: context.yucai.muted.withValues(alpha: 0.6)),
          const SizedBox(height: AppSpacing.sm),
          Text(message, style: TextStyle(color: context.yucai.muted)),
          const SizedBox(height: AppSpacing.md),
          TextButton(
            onPressed: onRetry,
            child: const Text('重试'),
          ),
        ],
      ),
    );
  }
}
