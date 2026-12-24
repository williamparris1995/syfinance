import 'package:yucai_client/account/domain/entities/account_entity.dart';
import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/domain/txn_calendar.dart'
    show txnDayKey, txnMonthKey;
import 'package:yucai_client/transaction/domain/value_objects.dart';

/// 每批笔数(反馈#2-B 拍板 50)。交易记录页的路由层首查、页内筛选、回拉与滚动
/// 追加,和账户详情页「近期交易」(F84)共用这一常量;事件的默认值不动。
const int txnListPageSize = 50;

/// 自动加载的触发距离(逻辑像素)。交易记录页看整页的距底;账户详情页看列表
/// 底沿到视口下沿的距离(F84,见页面)。
const double txnLoadMoreEdge = 400;

/// 栏宽(列表所在那一栏的宽度,逻辑像素)到这个数用宽表行,不到用卡片行
/// (F84,design ADR-3)。宽表行固定的几列占 462;720 时「交易详情」那一列
/// 约 190 个逻辑像素。交易记录页不走这条界线,照旧按窗口断点。
const double txnWideRowMinWidth = 720;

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
