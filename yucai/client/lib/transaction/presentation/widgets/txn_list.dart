import 'package:flutter/material.dart';

import 'package:yucai_client/account/domain/entities/account_entity.dart';
import 'package:yucai_client/core/selection/copy_markers.dart';
import 'package:yucai_client/core/theme/app_design.dart';
import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/domain/txn_calendar.dart'
    show txnDayKey, txnMonthKey;
import 'package:yucai_client/transaction/domain/value_objects.dart';
import 'package:yucai_client/transaction/presentation/widgets/summary_card.dart';
import 'package:yucai_client/transaction/presentation/widgets/txn_list_rows.dart';

/// 每批笔数(反馈#2-B 拍板 50)。交易记录页的路由层首查、页内筛选、回拉与滚动
/// 追加,和账户详情页「近期交易」(F84)共用这一常量;事件的默认值不动。
const int txnListPageSize = 50;

/// 自动加载的触发距离(逻辑像素)。交易记录页看整页的距底;账户详情页看列表
/// 底沿到视口下沿的距离(F84,见页面)。
const double txnLoadMoreEdge = 400;

/// 栏宽(列表所在那一栏的宽度,逻辑像素)到这个数用宽表行,不到用卡片行
/// (F84,design ADR-3)。宽表行固定的几列占 462;760 时「交易详情」那一列
/// 约 196 个逻辑像素——线原来在 720,那时只有约 156,长描述只显示七八个字,
/// 2026-12-24 收尾裁定②提到 760。交易记录页不走这条界线,照旧按窗口断点。
const double txnWideRowMinWidth = 760;

/// 栏宽到这个数月节头才写笔数与收支小计,不到只写月份和笔数(F84)。
const double txnMonthTotalsMinWidth = 560;

/// 月份组(F81 FR-5 分组展开模型的组节点):年月 + 组内按日历日分组
/// (LinkedHashMap 保序)。小计不在这里:取合计里的 `byMonth`(键见
/// [key]),是整月的数。
class TxnMonthGroup {
  TxnMonthGroup(this.key, this.year, this.month)
    : days = <String, List<Transaction>>{};

  /// 月键,形如 `2026-12`,与合计的 `byMonth`、`countByDay` 同一个拼法。
  final String key;
  final int year;
  final int month;
  final Map<String, List<Transaction>> days;
}

/// 按月分组(F81 FR-5):外层月份组、组内按日历日分组,组序保持输入序(输入默认
/// 日期倒序;升序时最早的月份在最上面)。
///
/// 只分组,不算小计:笔数与收支小计是整月的数,节头取状态里的合计
/// (`totals.byMonth` / `countByDay`),不受分页影响。键直接读存储日期的
/// 年月日,不在循环里取日历日(本机构造一个本地 DateTime 约 40 微秒,见
/// `txn_calendar.dart`)。
List<TxnMonthGroup> groupTxnsByMonth(List<Transaction> txns) {
  final months = <String, TxnMonthGroup>{};
  for (final t in txns) {
    final d = t.transactionDate;
    final monthKey = txnMonthKey(d);
    final group = months.putIfAbsent(
      monthKey,
      () => TxnMonthGroup(monthKey, d.year, d.month),
    );
    group.days.putIfAbsent(txnDayKey(d), () => <Transaction>[]).add(t);
  }
  return months.values.toList();
}

/// 某一天的笔数:取合计里的按日笔数(整月的数,不受分页影响);取不到按 0。
int txnDayCount(TxnTotals? totals, DateTime day) =>
    totals?.countByDay[txnDayKey(day)] ?? 0;

/// 按 id 找账户;找不到为 null。
Account? txnAccountOf(List<Account> accounts, String id) {
  for (final a in accounts) {
    if (a.id == id) return a;
  }
  return null;
}

/// 账户名;账户表里没有这个 id 时写 [txnFallbackAccountName]。
String txnAccountNameOf(List<Account> accounts, String id) =>
    txnAccountOf(accounts, id)?.name ?? txnFallbackAccountName(id);

/// 账户表里没有的账户:「#」加 id 的前六位(id 不满六位写全)。
String txnFallbackAccountName(String id) =>
    id.length > 6 ? '#${id.substring(0, 6)}' : '#$id';

/// 行的形态(F84 FR-5):宽表行(桌面那种,带右键菜单)或卡片行(手机那种)。
enum TxnRowForm { wide, card }

/// 列表的形态(F84):行用宽表还是卡片、月节头写不写收支小计。
///
/// 交易记录页按窗口断点取 [desktop] / [mobile](它的内容列宽度与窗口断点
/// 一一对应);账户详情页按列表所在那一栏的宽度取 [TxnListShape.forWidth]。
class TxnListShape {
  const TxnListShape({required this.rowForm, required this.compactMonth});

  /// 按栏宽定形态:栏宽到 [txnWideRowMinWidth] 用宽表行;不到
  /// [txnMonthTotalsMinWidth] 月节头只写月份和笔数。
  factory TxnListShape.forWidth(double width) => TxnListShape(
    rowForm: width >= txnWideRowMinWidth ? TxnRowForm.wide : TxnRowForm.card,
    compactMonth: width < txnMonthTotalsMinWidth,
  );

  static const desktop = TxnListShape(
    rowForm: TxnRowForm.wide,
    compactMonth: false,
  );
  static const mobile = TxnListShape(
    rowForm: TxnRowForm.card,
    compactMonth: true,
  );

  final TxnRowForm rowForm;

  /// 月节头只写月份与笔数(栏窄到写不下小计时)。
  final bool compactMonth;
}

/// 列表的一项(表头带以下、页脚以上):月份节头、日表头、行(F84)。交易记录页
/// 把它包进自己的列表项模型交给虚拟化列表;整块的 [TxnList] 按次序画出来。
sealed class TxnListEntry {
  const TxnListEntry();

  /// 月份节头(年月 + 整月笔数 + 收入/支出小计)。
  const factory TxnListEntry.month(TxnMonthGroup month) = TxnMonthItem;

  /// 日表头(日期 + 星期 + 当天笔数)。这一天只读年月日;星期由节头算。
  const factory TxnListEntry.day(DateTime day) = TxnDayItem;

  /// 交易行。
  const factory TxnListEntry.row(Transaction txn) = TxnRowItem;
}

class TxnMonthItem extends TxnListEntry {
  const TxnMonthItem(this.month);
  final TxnMonthGroup month;
}

class TxnDayItem extends TxnListEntry {
  const TxnDayItem(this.day);
  final DateTime day;
}

class TxnRowItem extends TxnListEntry {
  const TxnRowItem(this.txn);
  final Transaction txn;
}

/// 分组展开(F81 FR-5、FR-6):按日期排序([byDate])时是「月份节头 →(日表头
/// → 这一天的行)…」,序保持输入序(默认日期倒序;升序时最早的月份在最上面);
/// 不按日期排序时不分段,只有行。
List<TxnListEntry> expandTxnList(
  List<Transaction> txns, {
  required bool byDate,
}) {
  if (!byDate) return [for (final t in txns) TxnListEntry.row(t)];
  return [
    for (final m in groupTxnsByMonth(txns)) ...[
      TxnListEntry.month(m),
      for (final d in m.days.values) ...[
        TxnListEntry.day(d.first.transactionDate),
        for (final t in d) TxnListEntry.row(t),
      ],
    ],
  ];
}

const _weekdayChars = '一二三四五六日';

/// 日表头的文字(F81 FR-5):桌面「12 月 10 日 · 周四 · 2 笔」,手机不写星期。
/// 星期按年月日算:用 `DateTime.utc` 取,同一个日历日的星期与本地一致,又
/// 不用查时区。
String _dayHeaderText(DateTime day, int count, {required bool withWeekday}) {
  final date = '${day.month} 月 ${day.day} 日';
  final weekday = withWeekday
      ? ' · 周${_weekdayChars[DateTime.utc(day.year, day.month, day.day).weekday - 1]}'
      : '';
  return '$date$weekday · $count 笔';
}

/// 月份节头(F81 FR-5):左边「2026 年 12 月」,右边依次是「8 笔」
/// 「收入 8,000.00」「支出 3,419.00」,中间用「·」隔开;手机宽度只写
/// 「2026 年 12 月 · 8 笔」。笔数与收支小计是整月的数,取状态里的合计
/// (取不到按 0),不受分页影响。金额与汇总卡同一个格式。
///
/// 样式照原型:全宽的强调色淡底色带 + 上下细边,月份加粗,不吸附;全部走
/// context.yucai 语义令牌(收入 positive / 支出默认前景色,照原型登记的
/// 令牌;整功能评审 G2-St-2、G2-Sp-3——负数色在浅色主题下只有 4.46 比 1)。
///
/// F82:节头打「一行」的标记,右边的小计(笔数、收入、支出几小段)打「格」的
/// 标记:复制出来节头占一行,小计之间用空格连接。
class TxnMonthBand extends StatelessWidget {
  const TxnMonthBand({
    super.key,
    required this.month,
    required this.totals,
    this.compact = false,
  });

  final TxnMonthGroup month;

  /// 当前筛选条件下的合计;月小计取它的 `byMonth`。
  final TxnTotals? totals;

  /// 手机宽度:只写月份与笔数。
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final t = context.yucai;
    final m = totals?.byMonth[month.key];
    final title = '${month.year} 年 ${month.month} 月';
    final count = '${m?.count ?? 0} 笔';
    final subStyle = TextStyle(
      color: t.muted,
      fontSize: 11.5,
      fontFeatures: AppTypography.tabularFigures,
    );
    final Widget right;
    if (compact) {
      right = Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: title,
              style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                fontFeatures: AppTypography.tabularFigures,
              ),
            ),
            TextSpan(text: ' · $count', style: subStyle),
          ],
        ),
      );
    } else {
      right = CopyCell(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(count, style: subStyle),
            _dot(t.muted),
            Flexible(
              child: Text(
                '收入 ${formatSummaryAmount(m?.incomeCents ?? 0, currencySymbol: '')}',
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: t.positive,
                  fontSize: 11.5,
                  fontFeatures: AppTypography.tabularFigures,
                ),
              ),
            ),
            _dot(t.muted),
            Flexible(
              child: Text(
                '支出 ${formatSummaryAmount(m?.expenseCents ?? 0, currencySymbol: '')}',
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: t.fg,
                  fontSize: 11.5,
                  fontFeatures: AppTypography.tabularFigures,
                ),
              ),
            ),
          ],
        ),
      );
    }
    // 高度照原型 v26(整条最少 36,加两条线 38):文字 13.5、上下各留 8。原先
    // 沿用旧节头的内边距(各 14),49(F81 收尾裁定⑦)。
    const padding = EdgeInsets.symmetric(
      horizontal: AppSpacing.md,
      vertical: 8,
    );
    final decoration = BoxDecoration(
      color: t.accentSoft,
      border: Border(
        top: BorderSide(color: t.border),
        bottom: BorderSide(color: t.border),
      ),
    );
    if (compact) {
      // F82:节头打「一行」的标记。色带撑满宽度、文字靠左,与桌面同一种画法
      // (照原型 v26 的手机稿;F81 收尾裁定⑧)——列表项外面有一层居中,不撑满
      // 就成了居中的一小块。
      return CopyRow(
        child: Container(
          width: double.infinity,
          padding: padding,
          decoration: decoration,
          child: right,
        ),
      );
    }
    // F82:节头打「一行」的标记,右边的小计打「格」的标记。
    return CopyRow(
      child: Container(
        padding: padding,
        decoration: decoration,
        child: Row(
          children: [
            Text(
              title,
              style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                fontFeatures: AppTypography.tabularFigures,
              ),
            ),
            // 小计靠右;窗口很窄时省略号兜底。
            Expanded(
              child: Align(alignment: Alignment.centerRight, child: right),
            ),
          ],
        ),
      ),
    );
  }

  /// 右边三段文字之间的「·」。
  Widget _dot(Color color) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 6),
    child: Text('·', style: TextStyle(color: color, fontSize: 11.5)),
  );
}

/// desktop/tablet 表头带:无整卡包裹后表头落在 surface 色带上,收顶细边
/// (下沿分隔线由首个月份组头的上边提供,避免双线)。
class TxnTableHeaderBand extends StatelessWidget {
  const TxnTableHeaderBand({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: context.yucai.surface,
        border: Border(top: BorderSide(color: context.yucai.border)),
      ),
      child: _TableHeader(),
    );
  }
}

/// 列表页脚(F81 FR-7、FR-18):加载中 spinner;还有更多显示「已显示 N 笔 ·
/// 共 M 笔」,没有更多显示「已全部加载 · 共 M 笔」(M = 当前筛选条件下的
/// 总数)。surface 色带 + 底部细边,不因加载态切换瞬闪。
class TxnListFooter extends StatelessWidget {
  const TxnListFooter({
    super.key,
    required this.loadingMore,
    required this.hasMore,
    required this.shownCount,
    required this.totalCount,
    required this.surfaceBand,
  });

  final bool loadingMore;
  final bool hasMore;

  /// 已显示的笔数(已加载各页之和)。
  final int shownCount;

  /// 当前筛选条件下的总笔数。
  final int totalCount;

  /// desktop/tablet:surface 色带 + 底部细边;mobile 无卡片 chrome。
  final bool surfaceBand;

  @override
  Widget build(BuildContext context) {
    final Widget content;
    if (loadingMore) {
      content = const SizedBox(
        width: 16,
        height: 16,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    } else if (!hasMore) {
      content = Text(
        '已全部加载 · 共 $totalCount 笔',
        style: TextStyle(color: context.yucai.muted, fontSize: 12),
      );
    } else {
      content = Text(
        '已显示 $shownCount 笔 · 共 $totalCount 笔',
        style: TextStyle(color: context.yucai.muted, fontSize: 12),
      );
    }
    if (!surfaceBand) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm + 2),
        child: Center(child: content),
      );
    }
    return Container(
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm + 2),
      decoration: BoxDecoration(
        color: context.yucai.surface,
        border: Border(bottom: BorderSide(color: context.yucai.border)),
      ),
      child: content,
    );
  }
}

class _TableHeader extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final headerStyle = TextStyle(
      color: context.yucai.muted,
      fontSize: 11.5,
      letterSpacing: 0.8,
      fontWeight: FontWeight.w500,
    );
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm + 2,
      ),
      child: Row(
        children: [
          SizedBox(width: 56, child: Text('日期', style: headerStyle)),
          SizedBox(width: AppSpacing.sm),
          Expanded(flex: 3, child: Text('交易详情', style: headerStyle)),
          SizedBox(width: AppSpacing.sm),
          SizedBox(width: 100, child: Text('分类', style: headerStyle)),
          SizedBox(width: AppSpacing.sm),
          SizedBox(width: 120, child: Text('账户', style: headerStyle)),
          SizedBox(width: AppSpacing.sm),
          SizedBox(
            width: 110,
            child: Align(
              alignment: Alignment.centerRight,
              child: Text('金额', style: headerStyle),
            ),
          ),
          SizedBox(width: AppSpacing.sm),
          SizedBox(width: 36),
        ],
      ),
    );
  }
}

/// 桌面/平板的日表头(F81 FR-5):「12 月 10 日 · 周四 · 2 笔」。
///
/// F82:打「一行」的标记,复制出来占一行。
class TxnDayBand extends StatelessWidget {
  const TxnDayBand({super.key, required this.day, required this.count});
  final DateTime day;
  final int count;

  @override
  Widget build(BuildContext context) {
    return CopyRow(
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.xs + 2,
        ),
        color: context.yucai.surfaceAlt,
        child: Row(
          children: [
            Text(
              _dayHeaderText(day, count, withWeekday: true),
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                fontFeatures: AppTypography.tabularFigures,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 手机的日表头(F81 FR-5):「12 月 10 日 · 2 笔」(不写星期)。
///
/// F82:打「一行」的标记,复制出来占一行。
class TxnDayHeader extends StatelessWidget {
  const TxnDayHeader({super.key, required this.day, required this.count});

  /// 这一天(只读年月日;星期由它算)。
  final DateTime day;
  final int count;

  @override
  Widget build(BuildContext context) {
    return CopyRow(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
        child: Row(
          children: [
            Text(
              _dayHeaderText(day, count, withWeekday: false),
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                fontFeatures: AppTypography.tabularFigures,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 画列表的一项(F84):月份节头、日表头、行。节头与行的样子跟着 [shape] 走——
/// 卡片形态配不带星期的日表头,宽表形态配带星期的(design ADR-3)。
class TxnListEntryView extends StatelessWidget {
  const TxnListEntryView({
    super.key,
    required this.entry,
    required this.shape,
    required this.accountOf,
    required this.accountNameOf,
    this.totals,
    this.onOpenDetail,
    this.onDeleted,
    this.currencySymbol = '¥',
    this.byDate = true,
  });

  final TxnListEntry entry;
  final TxnListShape shape;

  /// 按账户 id 取账户;账户表里没有的为 null。
  final Account? Function(String id) accountOf;

  /// 按账户 id 取账户名;账户表里没有的写「#」加前六位。
  final String Function(String id) accountNameOf;

  /// 当前筛选条件下的合计;节头的笔数与小计取它(取不到按 0)。
  final TxnTotals? totals;

  /// 打开一笔交易的详情。
  final ValueChanged<String>? onOpenDetail;

  /// 宽表行里右键删除成功之后;怎么刷新归页面。
  final VoidCallback? onDeleted;

  /// 行里金额的货币符号(F84 整功能评审 A-Sp-1、B-Sp-1);缺省是交易记录页
  /// 的写法(¥),账户详情页按账户的币种传。
  final String currencySymbol;

  /// 列表是不是按日期排序:不是的话卡片行把日期写在行上(F84 整功能评审
  /// B-Sp-2)。缺省是,交易记录页的样子不变。
  final bool byDate;

  @override
  Widget build(BuildContext context) {
    final card = shape.rowForm == TxnRowForm.card;
    return switch (entry) {
      TxnMonthItem(:final month) => TxnMonthBand(
        month: month,
        totals: totals,
        compact: shape.compactMonth,
      ),
      TxnDayItem(:final day) =>
        card
            ? TxnDayHeader(day: day, count: txnDayCount(totals, day))
            : TxnDayBand(day: day, count: txnDayCount(totals, day)),
      TxnRowItem(:final txn) =>
        card
            ? TxnCardRow(
                txn: txn,
                accountNameOf: accountNameOf,
                accountOf: accountOf,
                currencySymbol: currencySymbol,
                byDate: byDate,
                onTap: () => onOpenDetail?.call(txn.id),
              )
            // 无整卡包裹后,行落在 surface 色带上(与 surfaceAlt 分隔条
            // 交替),视觉沿用卡片内景;右键菜单接线不变(反馈1b)。
            : ColoredBox(
                color: context.yucai.surface,
                child: TxnWideRow(
                  // F77(评审修复 1):State 里缓存的是**这一笔交易**的结清
                  // 关联;ListView.builder 按下标复用元素,不按交易 id 设 key
                  // 的话,列表变动(删除回拉/换筛选/排序)后旧交易的关联会被
                  // 错挂到占这个行位的另一笔交易上。key 保证一个 State 不换
                  // 交易,无需 didUpdateWidget 重查。
                  key: ValueKey('txn-${txn.id}'),
                  txn: txn,
                  accountNameOf: accountNameOf,
                  accountOf: accountOf,
                  currencySymbol: currencySymbol,
                  onOpenDetail: (id) => onOpenDetail?.call(id),
                  onDeleted: onDeleted,
                ),
              ),
    };
  }
}

/// 整块列表(F84):表头带 + 节头 + 行 + 页脚,按次序画出来、不虚拟化。放在
/// 别的滚动区里面用(账户详情页的「近期交易」是整页滚动里的一个列表项);
/// 交易记录页用自己的虚拟化列表,逐项用 [TxnListEntryView]。
///
/// 只管画:取数、搜索、排序、自动加载的触发归页面(design ADR-1)。
/// [transactions] 为空时调用方自己画空状态,这里不画页脚以外的任何东西。
class TxnList extends StatelessWidget {
  const TxnList({
    super.key,
    required this.transactions,
    required this.byDate,
    required this.shape,
    required this.accountOf,
    required this.accountNameOf,
    this.totals,
    this.totalCount = 0,
    this.hasMore = false,
    this.loadingMore = false,
    this.onOpenDetail,
    this.onDeleted,
    this.currencySymbol = '¥',
  });

  /// 已加载的交易。
  final List<Transaction> transactions;

  /// 当前是不是按日期排序(是才分段)。
  final bool byDate;
  final TxnListShape shape;
  final Account? Function(String id) accountOf;
  final String Function(String id) accountNameOf;

  /// 当前筛选条件下的合计;月节头的笔数与小计、日表头的笔数取它。
  final TxnTotals? totals;

  /// 当前筛选条件下的总笔数(页脚写它)。
  final int totalCount;

  /// 还有没有更多。
  final bool hasMore;

  /// 正在加载下一批。
  final bool loadingMore;
  final ValueChanged<String>? onOpenDetail;
  final VoidCallback? onDeleted;

  /// 行里金额的货币符号(F84 整功能评审 A-Sp-1、B-Sp-1):缺省是交易记录页
  /// 的写法(¥);账户详情页按账户的币种传进来。
  final String currencySymbol;

  @override
  Widget build(BuildContext context) {
    final wide = shape.rowForm == TxnRowForm.wide;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (wide) const TxnTableHeaderBand(),
        for (final e in expandTxnList(transactions, byDate: byDate))
          TxnListEntryView(
            entry: e,
            shape: shape,
            accountOf: accountOf,
            accountNameOf: accountNameOf,
            totals: totals,
            currencySymbol: currencySymbol,
            byDate: byDate,
            onOpenDetail: onOpenDetail,
            onDeleted: onDeleted,
          ),
        TxnListFooter(
          loadingMore: loadingMore,
          hasMore: hasMore,
          shownCount: transactions.length,
          totalCount: totalCount,
          surfaceBand: wide,
        ),
      ],
    );
  }
}
