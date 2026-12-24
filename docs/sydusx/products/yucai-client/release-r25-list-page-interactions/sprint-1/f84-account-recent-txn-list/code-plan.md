# F84 账户详情页近期交易复用交易记录页的列表 — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use sydusx-subagent-driven-development or sydusx-executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

依据:[spec.md](spec.md)、[design.md](design.md)(2026-12-23 用户批准)、[feature.md](feature.md)。工作树 `.claude/worktrees/r25-f84`,分支 `feature/r25-f84`,从本地 `main`(2d56e254)开;路径相对于 `yucai/client/`;行号是改动前的。

**Goal:** 把交易记录页的列表提成公共部件,账户详情页「近期交易」换成它——按月、按日分段,行按栏宽决定宽表还是卡片,往下滚自动加载,宽表行带右键菜单;交易记录页的样子和行为不变。

**Architecture:** 两个新文件,都在 `lib/transaction/presentation/widgets/`:`txn_list.dart`(常量、分组与展开、形态界线、节头与页脚、整块的 `TxnList`)和 `txn_list_rows.dart`(宽表行、卡片行与它们的零件)。交易记录页留着它自己的虚拟化列表和页头,列表项改用公共部件;账户详情页在「近期交易」卡片里放 `TxnList`,取数、滚动、自动加载的触发归页面(design ADR-1、ADR-4)。

**Tech Stack:** Flutter 3.44(`LayoutBuilder`、`NotificationListener<ScrollNotification>`)、flutter_bloc、go_router 14、mocktail、flutter_test;真壳端到端 integration_test。

**Spec:** [spec.md](spec.md)(FR-1 到 FR-8、NFR-1、NFR-2);做法与取值见 [design.md](design.md) 的 ADR-1 到 ADR-6。

## Scope check

只涉及 Flutter 客户端的两个页面、一个路由层文件和它们的测试;服务端零改动、协议不动、没有数据库变化。七个任务前后依赖同一组接口(`TxnList`、`TxnListShape`、`expandTxnList`、`txnListPageSize`),按顺序做,不拆成多份计划。design ADR-2 点名的名字之外,计划另定了几个实现层的名字(`TxnList`、`TxnListEntryView`、`TxnListEntry`、`expandTxnList`、`TxnRowForm`、`TxnListShape`、`txnDayCount`、账户取值函数、两个界线常量),都是 ADR-1、ADR-3 已经写明的输入与分工。

## Global Constraints

每个任务都隐含遵守:

- 只改 `yucai/client/`;全部完成后 `git diff main -- yucai/server` 为空。不改表、不改协议。
- 交易记录页的既有测试一条断言不改(FR-1):`test/transaction/presentation/pages/` 下的六个文件,以及 `test/app/router_test.dart`、`test/app/txn_entry_intent_test.dart`、`test/core/selection/page_wiring_sweep_test.dart`、`test/core/widgets/context_menu_region_test.dart`、`test/tool/f49_visibility_gate_test.dart`、`test/transaction/presentation/widgets/list_query_widgets_test.dart` 里引用这个页面的用例,任务 2 之后原样全绿;`git diff --stat -- test/transaction/presentation/pages/` 为空。钉着旧行为的**账户详情页**断言改掉,别的页面不动。
- 搬家就是搬家(design ADR-2):搬走的部件行为、外观、注释原样带走,只改名字和引用,不重排版、不改写法。
- 文案逐字:页脚「已显示 N 笔 · 共 M 笔」「已全部加载 · 共 M 笔」;空状态「暂无交易」;月节头「2026 年 12 月」「N 笔」「收入 0.00」「支出 41.00」,窄栏「2026 年 12 月 · 3 笔」;日表头「12 月 21 日 · 周一 · 1 笔」(宽表行)、「12 月 21 日 · 1 笔」(卡片行);菜单四项「编辑、复制交易、复制备注、删除」;确认框标题「删除交易」,按钮「取消」「删除」;提示「已删除」「已复制备注」。
- 取值:每批 `txnListPageSize` = 50;触发距离 `txnLoadMoreEdge` = 400;宽表行的最小栏宽 720;月节头写小计的最小栏宽 560。事件的默认值(`LoadTransactionsRequested`、`LoadMoreTransactionsRequested` 的 `pageSize = 100`)不动。
- 不碰真库:真壳端到端一律带 `--dart-define=YUCAI_DB_FILE=yucai_test.db`,用内层命令 `flutter test <文件> -d windows …`,不经 `make client-e2e`;同一时间只跑一个 flutter 命令(在工作树里跑测试时,主检出的开发版应用可以开着,别去停它,也别动安装版)。
- 注释用中文,密度照周围,带 `F84` 标记;新类型用 `Txn` 前缀、文件名蛇形小写,不加应用名前缀。
- 行尾:本票改到的存量文件都是 CRLF(`transactions_page.dart`、`account_detail_page.dart`、`router.dart`、几份测试);多行替换先试 Edit,匹配不到就用落盘的 Python 脚本按字节改,保持 CRLF。别 `sed -i`;含中文或反斜杠的脚本用写文件的方式落盘。新文件用 LF。
- 提交:只 `git add` 点名的路径;工作树里 `linux/`、`macos/`、`windows/` 下显示已修改的生成文件永远不暂存;不推送。
- 质量门(任务 7 统一跑;每个任务收尾跑自己那几个文件,并 `dart analyze` 改到的文件):全量 `flutter test` 不新增失败(基线:4194 过 / 1 跳过 / 3 条已登记的存量红,都在 `test/assistant/data/tools/`);`flutter analyze` 468 条 = 409 info + 39 warning + 20 error,三级逐消息不升——搬走的代码别留下没用的 import、私有类和私有函数;端到端不多于基线。
- 测试数据全部合成,日期固定在 2026 年 11、12 月,不随运行当天变化。
- 栏宽怎么算(测试里选窗口用):「近期交易」卡片的栏宽 = 卡片外宽 − 42(边框 2 加内边距 20 × 2)。测试夹具里没有侧栏:窗口宽 900 以上左右排,栏宽 = (窗口宽 − 88) × 3 ÷ 5 − 42;721 到 900 上下排,栏宽 = 窗口宽 − 114;720 以下,栏宽 = 窗口宽 − 74。所以 1440 宽时栏宽 769(宽表行),1120 宽时 577(卡片行、月节头带小计),1000 宽时 505(卡片行、月节头不带小计),缺省的 800 宽时 686,390 宽时 316。(2026-12-24 执行更正:这一条的「− 42」是计划写错了——栏宽是卡片的**外宽**,与设计实测的 946 / 658 / 562、界线 720 / 560 同一把尺;按里面量会让 1280 的窗口成了紧凑月节头。实际:栏宽 = 卡片外宽;夹具里窗口宽 900 以上(不含 900)是 (窗口宽 − 88) × 3 ÷ 5,900 及以下是窗口宽 − 72(720 及以下是 − 32),1440 → 811、1120 → 619、1000 → 547、800 → 728(宽表行)、390 → 358。见 code-ledger.md。2026-12-24 评审后更正:这一段原写「900 以上」(没说不含 900)和「390 → 316」——316 是旧尺子(里面)的数,按同一句的式子是 358。)

## Review Focus

规格没有明写、但用户会先撞到的情形,每条在归属的任务里有测试:

1. 1440 的真实窗口里是卡片行,用户用的是鼠标:鼠标在卡片上单击(不拖动)要打开这一笔的详情 → 任务 5。
2. 列表尾还在视口下面(页脚还没进视口,不到 400 像素):滚动一停就接着加载,不用滚到页脚 → 任务 4。
3. 想看列表下面的「账户信息」:停在那一屏不再取数,一步跳过去(滚动条、翻页键)也不取数,往回滚近列表尾才接着取 → 任务 4。
4. 删到一笔不剩:「近期交易」回到「暂无交易」,没有表头带、节头和页脚 → 任务 5。
5. 已经加载了两批之后改搜索、列表变短:不多取数,页脚写新条件下的数 → 任务 4。

(2026-12-24 评审后更正:第 3 条里的「翻页键」不成立——翻页键是 100 毫秒的动画,路过触发窗口就取数;一步跳过的只有拖滚动条滑块和程序跳转。任务 4 的用例是用一步跳转模拟的。)

---

## Task 1 — 公共的分组、展开与形态界线

**Files:**
- Create: `lib/transaction/presentation/widgets/txn_list.dart`(本任务只放纯逻辑与常量;部件在任务 2 加进同一个文件)
- Modify: `lib/transaction/presentation/pages/transactions_page.dart`(`listPageSize` L77;`_loadMoreEdge` L321;`_groupByMonth` L725-735;`_accountOf`、`_accountNameOf` L737-749;`_MonthGroup` L755-764)
- Test: `test/transaction/presentation/widgets/txn_list_test.dart`(Create)

**Interfaces:**
- Produces(任务 2、3、4、5 都用):

```dart
// lib/transaction/presentation/widgets/txn_list.dart
const int txnListPageSize = 50;              // 每批笔数(反馈#2-B 拍板)
const double txnLoadMoreEdge = 400;          // 列表尾离视口下沿不到这个数就追加
const double txnWideRowMinWidth = 720;       // 栏宽到这个数用宽表行
const double txnMonthTotalsMinWidth = 560;   // 栏宽到这个数月节头才写收支小计

class TxnMonthGroup {
  TxnMonthGroup(this.key, this.year, this.month);
  final String key;                          // '2026-12',与合计的 byMonth、countByDay 同一个拼法
  final int year;
  final int month;
  final Map<String, List<Transaction>> days; // 键 '2026-12-10',保序
}

List<TxnMonthGroup> groupTxnsByMonth(List<Transaction> txns);   // 组序、日序都照输入的先后
int txnDayCount(TxnTotals? totals, DateTime day);               // 合计里的按日笔数;取不到按 0
Account? txnAccountOf(List<Account> accounts, String id);
String txnAccountNameOf(List<Account> accounts, String id);     // = txnAccountOf(...)?.name ?? txnFallbackAccountName(id)
String txnFallbackAccountName(String id);                       // 「#」加 id 的前六位(id 不满六位写全)

enum TxnRowForm { wide, card }

class TxnListShape {
  const TxnListShape({required this.rowForm, required this.compactMonth});
  factory TxnListShape.forWidth(double width);   // rowForm: width >= txnWideRowMinWidth ? wide : card;compactMonth: width < txnMonthTotalsMinWidth
  static const desktop = TxnListShape(rowForm: TxnRowForm.wide, compactMonth: false);
  static const mobile = TxnListShape(rowForm: TxnRowForm.card, compactMonth: true);
  final TxnRowForm rowForm;
  final bool compactMonth;
}

sealed class TxnListEntry {
  const TxnListEntry();
  const factory TxnListEntry.month(TxnMonthGroup month) = TxnMonthItem;
  const factory TxnListEntry.day(DateTime day) = TxnDayItem;
  const factory TxnListEntry.row(Transaction txn) = TxnRowItem;
}

List<TxnListEntry> expandTxnList(List<Transaction> txns, {required bool byDate});
```

- `groupTxnsByMonth` 就是页面的 `_groupByMonth`(连注释一起搬):键直接读存储日期的年月日,不在循环里取日历日。`expandTxnList`:`byDate` 为真时按「月份节头 → (日表头 → 这一天的行)…」展开,否则只有行。`txnAccountOf`、`txnAccountNameOf` 就是页面的 `_accountOf`、`_accountNameOf`。

**示例数据**(两份测试文件各自带一份,值相同;取自 spec):账户「演示储蓄卡」`a-cash`(资产)、「餐饮」`a-food`(支出)、「交通」`a-traffic`(支出)、「工资」`a-salary`(收入)。四笔,自上而下是日期降序:午饭(12-21,3500,餐饮)、地铁(12-19,600,交通)、工资(12-15,1200000,收入)、聚餐(11-28,4200,餐饮)。合计 `_totals`:`byMonth` 里 `2026-12` 是 3 笔、收入 1200000、支出 4100,`2026-11` 是 1 笔、收入 0、支出 4200;`countByDay` 里四个日子各 1。

- [ ] **Step 1: 写失败的测试** `test/transaction/presentation/widgets/txn_list_test.dart`

```dart
// 构造助手:_cash _food _traffic _salary 四个 const Account;_expense(id, desc, date, cat, cents) = 借 cat、贷 a-cash
final _lunch = _expense('t-lunch', '午饭', DateTime(2026, 12, 21), _food, 3500);
final _subway = _expense('t-subway', '地铁', DateTime(2026, 12, 19), _traffic, 600);
final _salary = Transaction(id: 't-salary', transactionDate: DateTime(2026, 12, 15), description: '工资',
    entries: const [TransactionEntry(accountId: 'a-cash', debitCents: 1200000, creditCents: 0),
                     TransactionEntry(accountId: 'a-salary', debitCents: 0, creditCents: 1200000)]);
final _dinner = _expense('t-dinner', '聚餐', DateTime(2026, 11, 28), _food, 4200);
List<Transaction> get _sample => [_lunch, _subway, _salary, _dinner];
const _totals = TxnTotals(
  byMonth: {'2026-12': TxnMonthTotals(count: 3, incomeCents: 1200000, expenseCents: 4100),
            '2026-11': TxnMonthTotals(count: 1, incomeCents: 0, expenseCents: 4200)},
  countByDay: {'2026-12-21': 1, '2026-12-19': 1, '2026-12-15': 1, '2026-11-28': 1});

group('groupTxnsByMonth', () {
  test('月份与日子都照输入的先后;键与合计同一个拼法', () {
    final months = groupTxnsByMonth(_sample);
    expect(months.map((m) => m.key), ['2026-12', '2026-11']);
    expect((months.first.year, months.first.month), (2026, 12));
    expect(months.first.days.keys, ['2026-12-21', '2026-12-19', '2026-12-15']);
    expect(months.first.days['2026-12-21'], [_lunch]);
    expect(months.last.days['2026-11-28'], [_dinner]);
  });
  test('同一天多笔进同一组,先后照输入', () {
    final supper = _expense('t-supper', '晚饭', DateTime(2026, 12, 21), _food, 2000);
    final months = groupTxnsByMonth([_lunch, supper, _subway]);
    expect(months.first.days.keys, ['2026-12-21', '2026-12-19']);
    expect(months.first.days['2026-12-21'], [_lunch, supper]);
  });
  test('日期升序的输入:最早的月份在最上面', () {
    expect(groupTxnsByMonth([_dinner, _salary, _subway, _lunch]).map((m) => m.key), ['2026-11', '2026-12']);
  });
});

group('expandTxnList', () {
  String kind(TxnListEntry e) => switch (e) { TxnMonthItem() => 'm', TxnDayItem() => 'd', TxnRowItem() => 'r' };
  test('按日期排序:月份节头 → 日表头 → 行', () {
    final items = expandTxnList(_sample, byDate: true);
    expect(items.map(kind), ['m', 'd', 'r', 'd', 'r', 'd', 'r', 'm', 'd', 'r']);
    expect((items[1] as TxnDayItem).day, DateTime(2026, 12, 21));
    expect((items[2] as TxnRowItem).txn, _lunch);
  });
  test('不按日期排序:只有行', () {
    expect(expandTxnList(_sample, byDate: false).map(kind), ['r', 'r', 'r', 'r']);
  });
  test('没有交易:空列表', () {
    expect(expandTxnList(const [], byDate: true), isEmpty);
  });
});

group('txnDayCount', () {
  test('取合计里的按日笔数(整月的数);没有这一天或没有合计按 0', () {
    expect(txnDayCount(_totals, DateTime(2026, 12, 21)), 1);
    expect(txnDayCount(const TxnTotals(countByDay: {'2026-12-21': 80}), DateTime(2026, 12, 21)), 80);
    expect(txnDayCount(const TxnTotals(), DateTime(2026, 12, 21)), 0);
    expect(txnDayCount(null, DateTime(2026, 12, 21)), 0);
  });
});

group('账户取值', () {
  test('找得到写账户名;找不到写「#」加前六位', () {
    expect(txnAccountNameOf([_cash], 'a-cash'), '演示储蓄卡');
    expect(txnAccountOf([_cash], 'a-food'), isNull);
    expect(txnAccountNameOf([_cash], 'a-food'), '#a-food');
    expect(txnFallbackAccountName('abcdefgh'), '#abcdef');
  });
});

group('TxnListShape.forWidth', () {
  test('栏宽到 720 用宽表行,不到用卡片行', () {
    expect(TxnListShape.forWidth(720).rowForm, TxnRowForm.wide);
    expect(TxnListShape.forWidth(719.9).rowForm, TxnRowForm.card);
  });
  test('栏宽不到 560 月节头只写月份和笔数', () {
    expect(TxnListShape.forWidth(560).compactMonth, isFalse);
    expect(TxnListShape.forWidth(559.9).compactMonth, isTrue);
  });
});
```

- [ ] **Step 2: 跑,确认失败**

Run: `flutter test test/transaction/presentation/widgets/txn_list_test.dart`
Expected: FAIL——`txn_list.dart` 还不存在,测试文件加载失败。

- [ ] **Step 3: 在 `txn_list.dart` 里实现 Interfaces 里的全部声明;页面改用它们**

`transactions_page.dart`:`static const int listPageSize = txnListPageSize;`(注释 L74-76 这一步先不动,任务 4 改);`_loadMoreEdge` 删掉,`_maybeRequestLoadMore` 里用 `txnLoadMoreEdge`;`_groupByMonth(...)` 两处调用(L411)换成 `groupTxnsByMonth`,`_MonthGroup` 的类型标注换成 `TxnMonthGroup`;`_accountOf`、`_accountNameOf` 两个方法删掉,`_buildItem` 里(L530、L531、L540、L541)换成 `(id) => txnAccountOf(accounts, id)`、`(id) => txnAccountNameOf(accounts, id)`。

- [ ] **Step 4: 跑,确认通过;交易记录页的测试原样全绿**

Run: `flutter test test/transaction/presentation/widgets/txn_list_test.dart test/transaction/presentation/pages/`
Expected: PASS;`git diff --stat -- test/transaction/presentation/pages/` 没有输出。

- [ ] **Step 5: 静态检查这三个文件**

Run: `dart analyze lib/transaction/presentation/widgets/txn_list.dart lib/transaction/presentation/pages/transactions_page.dart test/transaction/presentation/widgets/txn_list_test.dart`
Expected: 没有新增问题(`txn_calendar.dart` 的 `show` import 如果页面不再用,删掉)。

- [ ] **Step 6: Commit**

```bash
git add yucai/client/lib/transaction/presentation/widgets/txn_list.dart yucai/client/lib/transaction/presentation/pages/transactions_page.dart yucai/client/test/transaction/presentation/widgets/txn_list_test.dart
git commit -m "feat(transaction): F84(1/7) 列表逻辑 — 分组、展开、形态界线提成公共函数"
```

---

## Task 2 — 列表部件搬家,交易记录页改用

**Files:**
- Create: `lib/transaction/presentation/widgets/txn_list_rows.dart`
- Modify: `lib/transaction/presentation/widgets/txn_list.dart`;`lib/transaction/presentation/pages/transactions_page.dart`
- Test: `test/transaction/presentation/widgets/txn_list_test.dart`(加部件的用例;`test/transaction/presentation/pages/` 一条断言不改)

**Interfaces:**
- Consumes: 任务 1 的全部声明。
- Produces(任务 3、5 用):

```dart
// txn_list_rows.dart
class TxnWideRow {   // 原 _TxTableRow:右键菜单、删除流程、行尾「···」原样带着
  const TxnWideRow({super.key, required this.txn, required this.accountNameOf,
      required this.accountOf, required this.onOpenDetail, this.onDeleted});
}
class TxnCardRow {   // 原 _MobileTxnCard:只有单击
  const TxnCardRow({super.key, required this.txn, required this.accountNameOf,
      required this.accountOf, required this.onTap});
}

// txn_list.dart
class TxnTableHeaderBand extends StatelessWidget { const TxnTableHeaderBand({super.key}); }           // 原 _TableHeaderBand
class TxnMonthBand extends StatelessWidget {                                                         // 原 _MonthRow
  const TxnMonthBand({super.key, required this.month, required this.totals, this.compact = false});
}
class TxnDayBand extends StatelessWidget {                                                           // 原 _DayRow,带星期
  const TxnDayBand({super.key, required this.day, required this.count});
}
class TxnDayHeader extends StatelessWidget {                                                         // 原 _DayHeader,不带星期
  const TxnDayHeader({super.key, required this.day, required this.count});
}
class TxnListFooter extends StatelessWidget {                                                        // 原 _ListFooter
  const TxnListFooter({super.key, required this.loadingMore, required this.hasMore,
      required this.shownCount, required this.totalCount, required this.surfaceBand});
}

/// 画表头带以下、页脚以上的一项。
class TxnListEntryView extends StatelessWidget {
  const TxnListEntryView({super.key, required this.entry, required this.shape,
      required this.accountOf, required this.accountNameOf,
      this.totals, this.onOpenDetail, this.onDeleted});
}

/// 整块列表(不虚拟化),放在别的滚动区里面用;transactions 为空时调用方自己画空状态。
class TxnList extends StatelessWidget {
  const TxnList({super.key, required this.transactions, required this.byDate, required this.shape,
      required this.accountOf, required this.accountNameOf,
      this.totals, this.totalCount = 0, this.hasMore = false, this.loadingMore = false,
      this.onOpenDetail, this.onDeleted});
}
```

- `TxnListEntryView`:月 → `TxnMonthBand(month, totals, compact: shape.compactMonth)`;日 → 笔数取 `txnDayCount(totals, day)`,`shape.rowForm` 是卡片用 `TxnDayHeader`,否则 `TxnDayBand`;行 → 卡片用 `TxnCardRow`,宽表用 `ColoredBox(color: context.yucai.surface, child: TxnWideRow(...))`(这层色带原来在页面的 `_buildItem` 里)。
- `TxnList.build`:`Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch)`,依次是——宽表形态才有 `const TxnTableHeaderBand()`;`expandTxnList(transactions, byDate: byDate)` 的每一项各一个 `TxnListEntryView`;最后 `TxnListFooter(loadingMore, hasMore, shownCount: transactions.length, totalCount, surfaceBand: shape.rowForm == TxnRowForm.wide)`。
- 搬家对照(行号是改动前的):

| 页面里的 | 搬到 | 新名字 |
| --- | --- | --- |
| `_MonthRow` L994-1109(含 `_dot`) | `txn_list.dart` | `TxnMonthBand` |
| `_weekdayChars`、`_dayHeaderText` L970-981 | `txn_list.dart` | 私有,原样 |
| `_TableHeaderBand` L1113-1126、`_TableHeader` L1186-1219 | `txn_list.dart` | `TxnTableHeaderBand`;`_TableHeader` 仍私有 |
| `_ListFooter` L1131-1184 | `txn_list.dart` | `TxnListFooter` |
| `_DayRow` L1224-1248 | `txn_list.dart` | `TxnDayBand` |
| `_DayHeader` L1945-1967 | `txn_list.dart` | `TxnDayHeader` |
| `_TxTableRow` L1250-1454 | `txn_list_rows.dart` | `TxnWideRow` |
| `_AccountCell`、`_TransferAccounts`、`_TxMain`、`_TxIconBox`、`_CategoryChip`、`_AccountTag`、`_RowOpMenu` L1457-1706 | `txn_list_rows.dart` | 私有,原样 |
| `_withSplitLine` L1767-1773 | `txn_list_rows.dart` | 私有,原样 |
| `_MobileTxnCard` L1775-1940 | `txn_list_rows.dart` | `TxnCardRow` |
| `_formatDate`、`_amountColor` L2070-2071、L2082-2104 | `txn_list_rows.dart` | 私有,整个搬走 |
| `_formatCents` L2073-2081 | 两边各一份 | 行里要,页面的 `MobileHeader`(L2524、L2551)也要;每个文件一份私有函数是这个仓库现有的写法 |

- 页面(`transactions_page.dart`)剩下的改动:
  - 私有的分组展开模型 `_TxnListItem`(L892-968)只留 `headerBlock`、`emptyHint`、`tableHeader`、`listEnd` 四种,另加一种 `const factory _TxnListItem.entry(TxnListEntry entry) = _TxnListEntryItem;`。
  - 列表项的拼装(L410-436):`if (!isMobile) _TxnListItem.tableHeader()`,然后 `for (final e in expandTxnList(_txns, byDate: byDate)) _TxnListItem.entry(e)`,然后页脚。
  - `_buildItem`(L494-560):表头带 → `const TxnTableHeaderBand()`;`entry` → `TxnListEntryView(entry:, shape: isMobile ? TxnListShape.mobile : TxnListShape.desktop, totals: _totals, accountOf:, accountNameOf:, onOpenDetail: widget.onOpenDetail, onDeleted: widget.onRowDeleted)`;页脚 → `TxnListFooter(... surfaceBand: !isMobile)`。
  - 上表里的类和函数从页面删掉;搬走之后页面不再用的 import 删掉。

- [ ] **Step 1: 写失败的测试**(加在 `txn_list_test.dart` 末尾)

```dart
Widget _app(Widget child, {double? width}) => MaterialApp(
      theme: AppTheme.light(),
      home: Scaffold(body: Align(alignment: Alignment.topLeft,
          child: width == null ? child : SizedBox(width: width, child: child))),
    );

TxnList _list({bool byDate = true, double? width}) => TxnList(
      transactions: _sample, byDate: byDate,
      shape: width == null ? TxnListShape.mobile : TxnListShape.forWidth(width),
      totals: _totals, totalCount: 4,
      accountOf: (id) => txnAccountOf(_accounts, id),
      accountNameOf: (id) => txnAccountNameOf(_accounts, id),
    );

group('TxnList(整块)', () {
  testWidgets('栏宽 720:表头带、带星期的日表头、宽表行', (t) async {
    await t.pumpWidget(_app(_list(width: 720), width: 720));
    expect(find.byType(TxnTableHeaderBand), findsOneWidget);
    expect(find.byType(TxnWideRow), findsNWidgets(4));
    expect(find.byType(TxnCardRow), findsNothing);
    expect(find.text('12 月 21 日 · 周一 · 1 笔'), findsOneWidget);
    expect(find.text('已全部加载 · 共 4 笔'), findsOneWidget);
    expect(t.takeException(), isNull, reason: '宽表行在 720 不溢出');
  });

  testWidgets('栏宽 719:没有表头带;卡片行和不带星期的日表头', (t) async {
    await t.pumpWidget(_app(_list(width: 719), width: 719));
    expect(find.byType(TxnTableHeaderBand), findsNothing);
    expect(find.byType(TxnCardRow), findsNWidgets(4));
    expect(find.byType(TxnDayBand), findsNothing);
    expect(find.text('12 月 21 日 · 1 笔'), findsOneWidget);
    expect(t.takeException(), isNull, reason: '卡片行在 719 不溢出');
  });

  testWidgets('月节头:栏宽到 560 写笔数和收支小计,不到只写月份和笔数', (t) async {
    await t.pumpWidget(_app(_list(width: 560), width: 560));
    expect(find.text('2026 年 12 月'), findsOneWidget);
    expect(find.text('3 笔'), findsOneWidget);
    expect(find.text('收入 12,000.00'), findsOneWidget);
    expect(find.text('支出 41.00'), findsOneWidget);
    await t.pumpWidget(_app(_list(width: 559), width: 559));
    expect(find.text('2026 年 12 月 · 3 笔'), findsOneWidget);
    expect(find.text('收入 12,000.00'), findsNothing);
    expect(t.takeException(), isNull, reason: '完整的月节头在 560 不溢出');
  });

  testWidgets('按金额排序:没有月节头和日表头,只有行和页脚', (t) async {
    await t.pumpWidget(_app(_list(byDate: false, width: 560), width: 560));
    expect(find.byType(TxnMonthBand), findsNothing);
    expect(find.byType(TxnDayBand), findsNothing);
    expect(find.byType(TxnDayHeader), findsNothing);
    expect(find.byType(TxnCardRow), findsNWidgets(4));
    expect(find.byType(TxnListFooter), findsOneWidget);
  });

  testWidgets('点一张卡片、点一行宽表,都回调这一笔的 id', (t) async {
    final opened = <String>[];
    for (final width in [719.0, 720.0]) {
      await t.pumpWidget(_app(TxnList(
        transactions: _sample, byDate: true, shape: TxnListShape.forWidth(width),
        totals: _totals, totalCount: 4,
        accountOf: (id) => txnAccountOf(_accounts, id),
        accountNameOf: (id) => txnAccountNameOf(_accounts, id),
        onOpenDetail: opened.add,
      ), width: width));
      await t.tap(find.text('午饭'));
      await t.pump();
    }
    expect(opened, ['t-lunch', 't-lunch']);
  });
});

group('TxnListFooter', () {
  testWidgets('加载中是转圈;还有更多「已显示 N 笔 · 共 M 笔」;没有了「已全部加载 · 共 M 笔」', (t) async {
    await t.pumpWidget(_app(const TxnListFooter(
        loadingMore: true, hasMore: true, shownCount: 50, totalCount: 120, surfaceBand: true)));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.textContaining('笔'), findsNothing);
    await t.pumpWidget(_app(const TxnListFooter(
        loadingMore: false, hasMore: true, shownCount: 50, totalCount: 120, surfaceBand: true)));
    expect(find.text('已显示 50 笔 · 共 120 笔'), findsOneWidget);
    await t.pumpWidget(_app(const TxnListFooter(
        loadingMore: false, hasMore: false, shownCount: 120, totalCount: 120, surfaceBand: false)));
    expect(find.text('已全部加载 · 共 120 笔'), findsOneWidget);
  });
});
```

- [ ] **Step 2: 跑,确认失败**

Run: `flutter test test/transaction/presentation/widgets/txn_list_test.dart`
Expected: FAIL——`TxnList`、`TxnWideRow` 等还没定义,编译不过。

- [ ] **Step 3: 搬家**——照上面的对照表把类和函数搬进两个新文件,加 `TxnListEntryView` 与 `TxnList`,页面按「剩下的改动」换过去。

- [ ] **Step 4: 跑,确认通过;交易记录页的测试一条不改、原样全绿**

Run: `flutter test test/transaction/presentation/widgets/ test/transaction/presentation/pages/ test/app/router_test.dart test/app/txn_entry_intent_test.dart test/core/selection/page_wiring_sweep_test.dart test/core/widgets/context_menu_region_test.dart test/tool/f49_visibility_gate_test.dart`
Expected: PASS;`git diff --stat -- test/transaction/presentation/pages/` 没有输出。

- [ ] **Step 5: 静态检查三个源文件和测试**

Run: `dart analyze lib/transaction/presentation/widgets/txn_list.dart lib/transaction/presentation/widgets/txn_list_rows.dart lib/transaction/presentation/pages/transactions_page.dart test/transaction/presentation/widgets/txn_list_test.dart`
Expected: 新文件零问题;页面没有新增(搬走后留下的 `unused_import`、`unused_element` 都删干净)。

- [ ] **Step 6: Commit**

```bash
git add yucai/client/lib/transaction/presentation/widgets/txn_list.dart yucai/client/lib/transaction/presentation/widgets/txn_list_rows.dart yucai/client/lib/transaction/presentation/pages/transactions_page.dart yucai/client/test/transaction/presentation/widgets/txn_list_test.dart
git commit -m "feat(transaction): F84(2/7) 列表部件 — 节头、行、页脚搬家,交易记录页改用"
```

---

## Task 3 — 账户详情页「近期交易」换成公共列表

**Files:**
- Modify: `lib/account/presentation/pages/account_detail_page.dart`(`_recentTxnPanel` L1775-1890;`_txnPrevPage`、`_txnNextPage` L1921-1927;`_recentTxnRow` L1929-2026;`_resolveRecentTxnCell` L2028-2054;`_RecentTxnCell` L3008 起;`_TxnTypeIcon` L3024 起;文件头注释 L110-120)
- Test: `test/account/presentation/pages/account_detail_txn_suite_test.dart`(重写);`test/account/presentation/pages/account_detail_page_test.dart`(改四处旧行断言)

**Interfaces:**
- Consumes: `TxnList`、`TxnListShape.forWidth`、`txnFallbackAccountName`(任务 1、2)。
- Produces: 页面上「近期交易」卡片里是 `TxnList`;没有 `PagerBar`、没有「本页 N 笔」、没有 `recentTxn-<id>` 这个键。

- `_recentTxnPanel` 改后的样子:标题行只有「近期交易」和「查看本账户本月交易」(L1823-1826 的「本页 N 笔」和它后面的间隔删掉);搜索框与排序控件照旧;列表那一块是——

```dart
if (txns.isEmpty)
  Padding(padding: EdgeInsets.all(24), child: Center(child: Text('暂无交易', style: TextStyle(color: context.yucai.muted, fontSize: 12))))
else
  LayoutBuilder(builder: (context, constraints) => TxnList(
        transactions: txns,
        byDate: filter.sortKey == TxnSortKey.date,
        shape: TxnListShape.forWidth(constraints.minWidth),
        totals: totals, totalCount: totalCount, hasMore: hasMore, loadingMore: loadingMore,
        accountOf: (id) => _accountsMap[id],
        accountNameOf: (id) => _accountsMap[id]?.name ?? txnFallbackAccountName(id),
        onOpenDetail: (id) => context.go('/transactions/$id'),   // 跨分支的读视图用 go(F81 ADR-9)
      )),
```

  `totals`、`totalCount` 从状态里读,与交易记录页同一种读法:`txnState is TransactionsLoaded ? txnState.totals : (txnState is TransactionsLoadingMore ? txnState.totals : null)`;`totalCount` 取不到时是 `txns.length`。`hasMore`、`loadingMore` 用现在就有的两个局部变量(L1802-1805);`pageIndex`、`showPager` 删掉。
- 删掉:`PagerBar` 那一段(L1873-1886)、`_txnPrevPage`、`_txnNextPage`、`_recentTxnRow`、`_resolveRecentTxnCell`、`_RecentTxnCell`、`_TxnTypeIcon`。跟着没用的 import 删掉(预计是 `core/widgets/pager_bar.dart`、`core/selection/copy_markers.dart`、`txn_category_icon.dart`、`txn_split_summary.dart`、`txn_view_calc.dart`,以 analyze 为准)。`_fmtSigned` 别处还在用,留着。
- 注释:L110-120 那一段「本页只做三件事」和 L1775-1791 的方法头注改成 F84 的口径(搜索、排序、刷新都走 Load 事件;往下滚自动加载;行按栏宽选形态),带 `F84` 标记。

**测试夹具**(`account_detail_txn_suite_test.dart` 整份重写,头注改成 F84):沿用现有的替身与 `pumpSuite`,加三样——窗口缺省 `Size(1120, 2400)`(`t.view.physicalSize`、`devicePixelRatio = 1.0`,`addTearDown` 复位;整块列表不用滚就在屏上);`accountRepo.list()` 返回示例数据的四个账户;`txnRepo.list` 的回答由 `onList` 给,缺省返回示例四笔、`totalCount: 4`、`totals: _totals`。示例数据、`_totals` 与任务 1 的测试相同(账户 id 是 `a1` 的那一张是「演示储蓄卡」)。

- [ ] **Step 1: 写失败的测试**

```dart
double y(WidgetTester t, String text) => t.getTopLeft(find.text(text)).dy;

testWidgets('默认首屏:按日期降序,按月、按日分段;月节头写着整月的笔数与收支小计;页脚写总数', (t) async {
  await pumpSuite(t);
  // 取数:列表一次、收支统计一次(NFR-2)。
  verify(() => txnRepo.list(any())).called(1);
  verify(() => txnRepo.summary(any(), any(), accountId: any(named: 'accountId'),
      scope: any(named: 'scope'), day: any(named: 'day'))).called(1);
  const order = ['2026 年 12 月', '12 月 21 日 · 1 笔', '午饭', '12 月 19 日 · 1 笔', '地铁',
                '12 月 15 日 · 1 笔', '工资', '2026 年 11 月', '11 月 28 日 · 1 笔', '聚餐'];
  final ys = [for (final s in order) y(t, s)];
  expect(ys, orderedEquals([...ys]..sort()), reason: '自上而下的次序(FR-2)');
  expect(find.text('3 笔'), findsOneWidget);
  expect(find.text('收入 12,000.00'), findsOneWidget);
  expect(find.text('支出 41.00'), findsOneWidget);
  expect(find.text('1 笔'), findsOneWidget);
  expect(find.text('收入 0.00'), findsOneWidget);
  expect(find.text('支出 42.00'), findsOneWidget);
  expect(find.text('已全部加载 · 共 4 笔'), findsOneWidget, reason: '不足一批(FR-4)');
  // 页码条与「本页 N 笔」不再出现(MODIFIED、FR-4)。
  expect(find.byType(PagerBar), findsNothing);
  expect(find.textContaining('本页'), findsNothing);
  expect(find.text('第 1 页'), findsNothing);
});

testWidgets('日期升序:最早的月份在最上面(FR-2)', (t) async {
  await pumpSuite(t, onList: (p) => _result(
      p.sortDir == TxnSortDir.asc ? _sample.reversed.toList() : _sample,
      totalCount: 4, totals: _totals));
  await _pickSort(t, '日期升序');
  expect(y(t, '2026 年 11 月'), lessThan(y(t, '2026 年 12 月')));
});

testWidgets('某月 80 笔只加载了 50:月节头写着 80 笔和整月的小计;页脚「已显示 50 笔 · 共 80 笔」(FR-2、FR-4)', (t) async {
  // 80 笔都在 12 月 8 日到 28 日,每天 4 笔;只交前 50 笔,token 'p2'。
  await pumpSuite(t, onList: (_) => _result(_eighty.take(50).toList(), token: 'p2', totalCount: 80,
      totals: TxnTotals(byMonth: const {'2026-12': TxnMonthTotals(count: 80, incomeCents: 0, expenseCents: 80000)},
                 countByDay: {for (var d = 8; d <= 28; d++) '2026-12-${d.toString().padLeft(2, '0')}': 4})));
  expect(find.text('2026 年 12 月'), findsOneWidget);
  expect(find.text('80 笔'), findsOneWidget);
  expect(find.text('支出 800.00'), findsOneWidget);
  expect(find.text('12 月 28 日 · 4 笔'), findsOneWidget);
  expect(find.byType(TxnCardRow), findsNWidgets(50));
  expect(find.text('已显示 50 笔 · 共 80 笔'), findsOneWidget);
});

testWidgets('搜索之后:只剩命中的,月节头的小计跟着变(FR-2)', (t) async {
  await pumpSuite(t, onList: (p) => p.searchText == '饭'
      ? _result([_lunch], totalCount: 1,
          totals: const TxnTotals(byMonth: {'2026-12': TxnMonthTotals(count: 1, incomeCents: 0, expenseCents: 3500)},
                                countByDay: {'2026-12-21': 1}))
      : _result(_sample, totalCount: 4, totals: _totals));
  await _search(t, '饭');
  expect(find.text('午饭'), findsOneWidget);
  expect(find.text('地铁'), findsNothing);
  expect(find.text('2026 年 12 月'), findsOneWidget);
  expect(find.text('2026 年 11 月'), findsNothing);
  expect(find.text('1 笔'), findsOneWidget);
  expect(find.text('收入 0.00'), findsOneWidget);
  expect(find.text('支出 35.00'), findsOneWidget);
});

testWidgets('按金额排序:没有月节头和日表头,自上而下是工资、聚餐、午饭、地铁(FR-3)', (t) async {
  await pumpSuite(t, onList: (p) => p.sortKey == TxnSortKey.amount
      ? _result([_salary, _dinner, _lunch, _subway], totalCount: 4)
      : _result(_sample, totalCount: 4, totals: _totals));
  await _pickSort(t, '金额降序');
  expect(find.byType(TxnMonthBand), findsNothing);
  expect(find.byType(TxnDayHeader), findsNothing);
  expect(find.byType(TxnDayBand), findsNothing);
  final ys = [for (final s in ['工资', '聚餐', '午饭', '地铁']) y(t, s)];
  expect(ys, orderedEquals([...ys]..sort()));
});

testWidgets('行按栏宽走(FR-5):1440 宽是宽表行带表头带;1120 宽是卡片行;1000 宽月节头只写月份和笔数', (t) async {
  await pumpSuite(t, window: const Size(1440, 1100));
  expect(find.byType(TxnTableHeaderBand), findsOneWidget);
  expect(find.byType(TxnWideRow), findsNWidgets(4));
  expect(find.text('12 月 21 日 · 周一 · 1 笔'), findsOneWidget);
  expect(t.takeException(), isNull, reason: '宽表行在这一栏不溢出');

  t.view.physicalSize = const Size(1120, 1100);
  await t.pumpAndSettle();
  expect(find.byType(TxnTableHeaderBand), findsNothing);
  expect(find.byType(TxnCardRow), findsNWidgets(4));
  expect(find.text('12 月 21 日 · 1 笔'), findsOneWidget);
  expect(find.text('收入 12,000.00'), findsOneWidget);
  expect(t.takeException(), isNull);

  t.view.physicalSize = const Size(1000, 1100);
  await t.pumpAndSettle();
  expect(find.text('2026 年 12 月 · 3 笔'), findsOneWidget);
  expect(find.text('收入 12,000.00'), findsNothing);
  expect(t.takeException(), isNull, reason: '卡片行与紧凑月节头在 505 宽不溢出');
});

testWidgets('手机宽度 390:卡片行占满一行、在收支统计上方,月节头只写月份和笔数(FR-5、FR-8)', (t) async {
  await pumpSuite(t, window: const Size(390, 2400));
  t.takeException();   // 页头、统计行在手机宽度下有存量的溢出,与本票无关(同目录既有用例的做法)
  expect(find.byType(TxnCardRow), findsNWidgets(4));
  expect(find.byType(TxnWideRow), findsNothing);
  expect(find.byType(TxnTableHeaderBand), findsNothing);
  expect(find.text('2026 年 12 月 · 3 笔'), findsOneWidget);
  expect(y(t, '近期交易'), lessThan(y(t, '收支统计')));
  final e = t.takeException();
  if (e != null) expect(e.toString(), isNot(contains('txn_list')), reason: '列表自己不溢出');
});

testWidgets('没有交易:只有搜索框、排序控件和「暂无交易」(FR-8)', (t) async {
  await pumpSuite(t, onList: (_) => _result(const [], totalCount: 0));
  expect(find.text('暂无交易'), findsOneWidget);
  expect(find.byType(TxnListFooter), findsNothing);
  expect(find.byType(TxnTableHeaderBand), findsNothing);
  expect(find.byType(TxnMonthBand), findsNothing);
  expect(find.byType(TxnSearchField), findsOneWidget);
});

testWidgets('搜索:提交搜索词 → searchText 透传,列表跟着变,重置第 1 页', (t) async {
  await pumpSuite(t, onList: (p) => p.searchText == '饭' ? _result([_lunch], totalCount: 1) : _result(_sample, totalCount: 4, totals: _totals));
  await _search(t, '饭');
  expect(find.text('午饭'), findsOneWidget);
  expect(find.text('地铁'), findsNothing);
  expect(listCalls().last.searchText, '饭');
  expect(listCalls().last.pageToken, isNull, reason: '筛选变化重置第 1 页');
});

testWidgets('排序:切「金额升序」→ sortKey=amount / sortDir=asc 透传 + 控件回显', (t) async {
  await pumpSuite(t);
  await _pickSort(t, '金额升序');
  expect(listCalls().last.sortKey, TxnSortKey.amount);
  expect(listCalls().last.sortDir, TxnSortDir.asc);
  expect(listCalls().last.pageToken, isNull);
  expect(find.text('金额升序'), findsOneWidget);
});
```

`_result(List<Transaction> rows, {String token = '', int totalCount = 0, TxnTotals? totals})` 拼出交出去的 `ListTransactionsResult`(`nextPageToken: token`);`_search(t, text)`、`_pickSort(t, label)` 是现有用例里的输入与选排序的几步(在搜索框输入、发提交动作、`pumpAndSettle`;点当前排序钮、再点菜单里的那一项),抽成助手;`_eighty` 是那 80 笔。旧的翻页三条用例(「翻页:token 前进/回退」「翻页透传筛选」「筛选变化重置第 1 页」)删掉,任务 4 用新用例接上。

`account_detail_page_test.dart` 里改四处(其余用例不动):
- L1552-1593「recent txn row: expense」→ 名字改成「近期交易行(F84 公共卡片行):名称、账户、分类、时间、红色金额」:`find.text('午餐')`;卡片行里有 `find.text('现金')`(账户)和 `find.text('餐饮')`(分类)——用 `find.descendant(of: find.byType(TxnCardRow), matching: …)`,页面上「现金」别处也有;时间 `find.text('· 09:30')`;金额那一行找 `t.data == '¥50.00'`(公共行不带正负号,只靠颜色),颜色仍是 `AppColors.negative`。
- L1595-1644「recent txn row: income」:卡片行里有「工资」(分类)和「现金」;`find.text('06-03')` findsNothing(没有时间就不写);金额 `'¥8,000.00'`,颜色 `AppColors.positive`。
- L1781-1834 转账图标用例:`find.byKey(const ValueKey('recentTxn-tt'))` 换成 `find.ancestor(of: find.text('内部转账'), matching: find.byType(TxnCardRow))`。
- L2946-2948 全选用例的期望行:`'近期交易\t本页 2 笔\t查看本账户本月交易'` 改成 `'近期交易\t查看本账户本月交易'`;两行旧行文字换成公共列表复制出来的样子。做法:先跑这一条,从失败信息里读实际复制出的那几行(「近期交易」那一行与「收支统计」那一行之间),逐行对着 F82 的规则核对——行间换行、同一行的格间制表符、头像字不进选区、月节头和日表头各占一行——核对无误再钉进期望;对不上规则的停下来报告,别把实际输出直接抄进期望。核对时至少钉住这几条:`lines` 里有 `'近期交易\t查看本账户本月交易'`;没有含「本页」的行;以 `交易 t1`、`交易 t2` 开头的行各一条,都以 `\t¥50.00` 结尾。

- [ ] **Step 2: 跑,确认失败**

Run: `flutter test test/account/presentation/pages/account_detail_txn_suite_test.dart test/account/presentation/pages/account_detail_page_test.dart`
Expected: 新用例失败(没有月节头、还有页码条和「本页 N 笔」);`account_detail_page_test.dart` 里改过的四处按旧长相找不到。

- [ ] **Step 3: 改页面**——照上面「Interfaces」里的做法。

- [ ] **Step 4: 跑,确认通过**

Run: `flutter test test/account/presentation/pages/`
Expected: PASS(整个目录,别的账户页用例没有被带坏)。

- [ ] **Step 5: 静态检查**

Run: `dart analyze lib/account/presentation/pages/account_detail_page.dart test/account/presentation/pages/account_detail_txn_suite_test.dart test/account/presentation/pages/account_detail_page_test.dart`
Expected: 没有新增;删干净的私有类和 import 不留 `unused_element`、`unused_import`。

- [ ] **Step 6: Commit**

```bash
git add yucai/client/lib/account/presentation/pages/account_detail_page.dart yucai/client/test/account/presentation/pages/account_detail_txn_suite_test.dart yucai/client/test/account/presentation/pages/account_detail_page_test.dart
git commit -m "feat(account): F84(3/7) 近期交易 — 换成公共列表,行按栏宽选形态,去掉页码条"
```

---

## Task 4 — 往下滚自动加载;四处调用每批 50 笔

**Files:**
- Modify: `lib/app/router.dart`(`/accounts/:id` 的首查 L255-258,加 import);`lib/account/presentation/pages/account_detail_page.dart`(`_onTxnSearchCommit` L1909-1913、`_onTxnSortChanged` L1916-1919、`_refreshTxn` L2345-2352、`_body` L558 的列表外面、L119 的注释);`lib/transaction/presentation/pages/transactions_page.dart`(`listPageSize` 的注释 L74-76)
- Test: `test/account/presentation/pages/account_detail_txn_suite_test.dart`(加);`test/app/router_test.dart`(加一条)

**Interfaces:**
- Consumes: `txnListPageSize`、`txnLoadMoreEdge`、`TxnList`(的 key)。
- Produces: 路由层首查与页面里的搜索、排序、刷新都显式带 `pageSize: txnListPageSize`;列表尾进入视口下沿上下 400 像素之内时页面发 `LoadMoreTransactionsRequested(pageSize: txnListPageSize)`。

- 页面里加三样(都私有,归 `_AccountDetailPageState`):

```dart
final GlobalKey _recentTxnListKey = GlobalKey();     // 挂在 TxnList 上,量列表底沿用
bool _onBodyScroll(ScrollNotification n);           // depth != 0 返回 false;ScrollUpdate 立即量;ScrollEnd 等一帧再量(mounted 才量);返回 false
double _gapToListEnd();                             // 列表底沿到视口下沿的距离(逻辑像素):正数 = 列表尾还在视口下面;量不到返回 double.infinity
void _maybeRequestLoadMore();                       // 状态是 TransactionsLoaded 且 hasMore,且 (_gapToListEnd()).abs() < txnLoadMoreEdge,才发 LoadMore
```

  `_body` 里的 `TrackedListView` 外面套 `NotificationListener<ScrollNotification>(onNotification: _onBodyScroll, child: …)`;`TxnList(key: _recentTxnListKey, …)`。`_gapToListEnd()` 的量法:`list = _recentTxnListKey.currentContext?.findRenderObject()`、`scrollable = Scrollable.maybeOf(那个 context)?.context.findRenderObject()`,两个都是 `RenderBox` 才量——`list.localToGlobal(Offset.zero, ancestor: scrollable).dy + list.size.height - scrollable.size.height`。只在滚动通知里量,别在 build 之后另加一帧后的补量(页面在别的分支后面挂着时也会重建)。
- 量法为什么是这样见 design ADR-4 的 2026-12-24 补记:整页滚动在列表下面还有账户信息和底部留白,按整页距底算不合规格。
- 四处调用:`router.dart` 的 `b.add(LoadTransactionsRequested(filter: TxnFilterState(accountId: id), pageSize: txnListPageSize))`;页面的 `_onTxnSearchCommit`、`_onTxnSortChanged`、`_refreshTxn` 里各补 `pageSize: txnListPageSize`。事件默认值不动。
- 注释:`transactions_page.dart` L74-76 与 `account_detail_page.dart` L119 里「账户详情页仍走事件默认 pageSize 100」的说法改成「账户详情页的近期交易也用这个常量(F84)」。

**测试夹具**:`_pagedRows(int total)` 是第 0 到 total − 1 笔——id 是 `t` 加三位序号(补零),描述「交易 i」(不补零),日期 `DateTime(2026, 6, 30 - i ~/ 4)`(06-30 起每天 4 笔往前排),借餐饮 1000、贷 `a1`。`_paged(int total)` 是回答函数:偏移 = `int.tryParse(p.pageToken ?? '') ?? 0`,切 `[偏移, min(偏移 + p.pageSize, total))`,`nextPageToken` 是下一批的偏移(没有了是空串),`totalCount: total`,`totals` 的 `byMonth` 里 `2026-06` 是 total 笔、`countByDay` 里 06-30 是 4。`parkListEnd` 把页面滚到「列表底沿离视口下沿 gap 像素」的位置(一次跳到位——它只靠滚动停下后的那一次补量触发,正好盯住那一半):

```dart
/// 列表底沿到视口下沿的距离(逻辑像素):正数 = 列表尾还在视口下面。
double _gapNow(WidgetTester t) {
  final pos = t.state<ScrollableState>(find.byType(Scrollable).first).position;
  final end = t.getTopLeft(find.byType(TxnList)).dy + t.getSize(find.byType(TxnList)).height + pos.pixels;
  return end - pos.viewportDimension;
}

Future<void> parkListEnd(WidgetTester t, double gap) async {
  final pos = t.state<ScrollableState>(find.byType(Scrollable).first).position;
  pos.jumpTo(pos.pixels + (_gapNow(t) - gap));
  await t.pumpAndSettle();
}
```

- [ ] **Step 1: 写失败的测试**

```dart
// account_detail_txn_suite_test.dart
testWidgets('往下滚自动加载:50 → 100 → 120,页脚跟着变;每批 50 笔,带着上一批的 token(FR-4)', (t) async {
  await pumpSuite(t, onList: _paged(120));
  expect(find.byType(TxnCardRow), findsNWidgets(50));
  expect(find.text('已显示 50 笔 · 共 120 笔'), findsOneWidget);
  expect(find.text('6 月 30 日 · 4 笔'), findsOneWidget, reason: '日表头写着整月的数');
  await parkListEnd(t, 450);
  expect(listCalls(), hasLength(1), reason: '列表尾还在 400 以外,不取数');
  await parkListEnd(t, 300);
  expect(listCalls(), hasLength(2));
  expect(listCalls().last.pageToken, '50');
  expect(listCalls().last.pageSize, txnListPageSize);
  expect(find.text('已显示 100 笔 · 共 120 笔'), findsOneWidget);
  await parkListEnd(t, 300);
  expect(listCalls(), hasLength(3));
  expect(listCalls().last.pageToken, '100');
  expect(find.text('已全部加载 · 共 120 笔'), findsOneWidget);
  expect(find.byType(TxnCardRow), findsNWidgets(120));
  await parkListEnd(t, 300);
  expect(listCalls(), hasLength(3), reason: '没有了就不再取');
});

testWidgets('跳过列表尾、停在账户信息那一屏不取数;往回滚近列表尾才接着取(FR-4)', (t) async {
  await pumpSuite(t, onList: _paged(120));
  await parkListEnd(t, -600);
  expect(find.text('账户信息'), findsOneWidget);
  expect(listCalls(), hasLength(1), reason: '一步跳过去、列表底沿已经在视口下沿 400 以上');
  await parkListEnd(t, -300);
  expect(listCalls(), hasLength(2), reason: '刚滚过列表尾不到 400,接着取');
});

testWidgets('拖着页面往下滚:列表尾到了视口下沿 400 像素以内就接着加载,不用拖到页脚(FR-4)', (t) async {
  await pumpSuite(t, window: const Size(1120, 1100), onList: _paged(60));
  var drags = 0;
  while (listCalls().length == 1 && drags < 40) {
    await t.drag(find.byType(Scrollable).first, const Offset(0, -300));
    await t.pumpAndSettle();
    drags++;
  }
  expect(listCalls(), hasLength(2), reason: '滚了 $drags 次接上了下一批(真指针事件走一遍监听)');
  expect(listCalls().last.pageToken, '50');
  expect(find.text('已全部加载 · 共 60 笔'), findsOneWidget);
});

testWidgets('加载中不重复发', (t) async {
  final gate = Completer<void>();
  await pumpSuite(t, onList: _paged(120));
  // 第二次起的 list 调用挂在闸上:加载途中怎么滚,页面都还在「加载中」。
  when(() => txnRepo.list(any())).thenAnswer((inv) async {
    final p = inv.positionalArguments.first as ListTransactionsParams;
    if ((p.pageToken ?? '').isNotEmpty) await gate.future;
    return dartz.Right(_paged(120)(p));
  });
  await parkListEnd(t, 300);
  expect(listCalls(), hasLength(2));
  await parkListEnd(t, 300);
  await t.drag(find.byType(Scrollable).first, const Offset(0, -200));
  await t.pumpAndSettle();
  expect(listCalls(), hasLength(2), reason: '加载途中再滚,不重复取数');
  gate.complete();
  await t.pumpAndSettle();
  expect(find.text('已显示 100 笔 · 共 120 笔'), findsOneWidget);
});

testWidgets('改排序回到第一批(FR-4)', (t) async {
  await pumpSuite(t, onList: _paged(120));
  await parkListEnd(t, 300);
  expect(find.text('已显示 100 笔 · 共 120 笔'), findsOneWidget);
  await _pickSort(t, '金额降序');
  expect(listCalls().last.pageToken, isNull);
  expect(listCalls().last.pageSize, txnListPageSize);
  expect(find.byType(TxnCardRow), findsNWidgets(50));
  expect(find.text('已显示 50 笔 · 共 120 笔'), findsOneWidget);
});

testWidgets('加载了两批之后改搜索、列表变短:只多取一次,页脚写搜索后的数', (t) async {
  await pumpSuite(t, onList: (p) => p.searchText == '交易 11'
      ? _result(_pagedRows(120).where((x) => x.description.startsWith('交易 11')).toList(), totalCount: 11)
      : _paged(120)(p));
  await parkListEnd(t, 300);
  expect(find.byType(TxnCardRow), findsNWidgets(100));
  final before = listCalls().length;
  await _search(t, '交易 11');
  expect(find.text('已全部加载 · 共 11 笔'), findsOneWidget);
  expect(find.byType(TxnCardRow), findsNWidgets(11));
  expect(listCalls().length, before + 1);
});

testWidgets('搜索、排序、数据刷新都按每批 50 笔要,刷新回到第一批(FR-4、FR-7)', (t) async {
  await pumpSuite(t, onList: _paged(120));
  await _search(t, '交易');
  expect(listCalls().last.pageSize, txnListPageSize);
  await _pickSort(t, '金额降序');
  expect(listCalls().last.pageSize, txnListPageSize);
  await parkListEnd(t, 300);
  GetIt.instance<DataRefreshNotifier>().bump();
  await t.pumpAndSettle();
  expect(listCalls().last.pageSize, txnListPageSize);
  expect(listCalls().last.pageToken, isNull);
  expect(find.byType(TxnCardRow), findsNWidgets(50));
});
```

```dart
// test/app/router_test.dart —— 照同文件「账户详情页入口…(F81 FR-14)」的夹具
testWidgets('/accounts/:id 首查:按账户、每批 50 笔(F84)', (t) async {
  final calls = recordListCalls();
  final authBloc = _seededAuthBloc();
  final router = buildRouter(authBloc);
  router.go('/accounts/a1');
  await pumpShell(t, router, authBloc);
  final first = calls.firstWhere((c) => c.accountId == 'a1' && c.dateFrom == null,
      orElse: () => throw StateError('没有账户详情页的首查'));
  expect(first.pageSize, txnListPageSize, reason: 'F84:账户详情页的近期交易每批 50 笔');
  expect(first.pageToken, isNull);
});
```

`pumpSuite` 里镜像路由层的那一句(L166-167)同步改成 `LoadTransactionsRequested(filter: TxnFilterState(accountId: 'a1'), pageSize: txnListPageSize)`;`account_detail_page_test.dart` 里 `pumpPage` 等几处镜像路由层的 `LoadTransactionsRequested(filter: TxnFilterState(accountId: …))` 同样补上 `pageSize: txnListPageSize`(同文件里几处都补;别的测试文件里镜像这一句的夹具不动,它们的桩不看每批笔数)。

- [ ] **Step 2: 跑,确认失败**

Run: `flutter test test/account/presentation/pages/account_detail_txn_suite_test.dart test/app/router_test.dart`
Expected: 自动加载的几条失败(滚到列表尾 `listCalls()` 不增加);每批 50 笔的断言失败(现在还是 100)。

- [ ] **Step 3: 实现**——四处调用、页面里的三样、注释。

- [ ] **Step 4: 跑,确认通过**

Run: `flutter test test/account/presentation/pages/ test/app/`
Expected: PASS。

- [ ] **Step 5: 静态检查**

Run: `dart analyze lib/app/router.dart lib/account/presentation/pages/account_detail_page.dart lib/transaction/presentation/pages/transactions_page.dart test/account/presentation/pages/account_detail_txn_suite_test.dart test/account/presentation/pages/account_detail_page_test.dart test/app/router_test.dart`
Expected: 没有新增。

- [ ] **Step 6: Commit**

```bash
git add yucai/client/lib/app/router.dart yucai/client/lib/account/presentation/pages/account_detail_page.dart yucai/client/lib/transaction/presentation/pages/transactions_page.dart yucai/client/test/account/presentation/pages/account_detail_txn_suite_test.dart yucai/client/test/account/presentation/pages/account_detail_page_test.dart yucai/client/test/app/router_test.dart
git commit -m "feat(account): F84(4/7) 自动加载 — 往下滚接着取,四处调用每批 50 笔"
```

---

## Task 5 — 行上的操作;删除之后刷新账户数据

**Files:**
- Modify: `lib/account/presentation/pages/account_detail_page.dart`(`TxnList` 的两个回调)
- Test: `test/account/presentation/pages/account_detail_txn_suite_test.dart`(加)

**Interfaces:**
- Consumes: `TxnWideRow`、`TxnCardRow` 自带的菜单、删除流程、单击(任务 2);`DataRefreshNotifier.bump()`(`_onDataRefresh` L103-108 已有的刷新链路)。
- Produces: 页面交给 `TxnList` 的是 `onOpenDetail: (id) => context.go('/transactions/$id')`(任务 3 已接)和 `onDeleted: () => _dataRefresh.bump()`。

- `TxnWideRow._delete` 成功后调 `onDeleted`;页面发一次数据刷新通知,`_onDataRefresh` 会重拉列表(`_refreshTxn`,带着当前的搜索与排序、回到第一批)、收支统计、账户和挂接持仓——与本页自己的写操作之后是同一条路。「编辑」「复制交易」是跨分支的表单路由,行里照旧 push(design ADR-5);表单保存后自己发刷新通知(`transaction_form_page.dart` L687)。

**测试夹具**:加 `pumpSuiteRouter(t, {onList, onNew, window = const Size(1440, 1100), account, summary})`,照 `pumpSuite` 搭替身,窗口缺省 1440 × 1100(这一栏 769 宽,是宽表行),用 `MaterialApp.router` 代替 `MaterialApp(home:)`,路由五条——`/accounts/:id`(照 `pumpSuite` 的那组 `MultiBlocProvider` 包着 `AccountDetailPage`)、`/transactions`(文字「交易记录页占位」)、`/transactions/new`(先调 `onNew(state.extra)`,再给「新建表单占位」)、`/transactions/:id`(「详情占位」)、`/transactions/:id/edit`(「编辑表单占位」)。`pumpSuite`、`pumpSuiteRouter` 都加两个可选参数 `Account Function()? account`、`MonthlySummary Function()? summary`——桩里每次被调时才取值,删除前后改一个变量就行。鼠标的按下、抬起用 `t.startGesture(at, kind: PointerDeviceKind.mouse, buttons: …)`(`kPrimaryButton` 左键、`kSecondaryButton` 右键)。

- [ ] **Step 1: 写失败的测试**

```dart
testWidgets('宽表行右键:四项,自上而下是编辑、复制交易、复制备注、删除(FR-6)', (t) async {
  await pumpSuiteRouter(t);
  await _rightClick(t, t.getRect(find.text('午饭')).center);
  for (final label in ['编辑', '复制交易', '复制备注', '删除']) {
    expect(find.text(label), findsOneWidget, reason: '行菜单里有「$label」');
  }
  final ys = [for (final l in ['编辑', '复制交易', '复制备注', '删除']) t.getTopLeft(find.text(l)).dy];
  expect(ys, orderedEquals([...ys]..sort()));
});

testWidgets('「复制交易」:带着这一笔打开新建表单(FR-6)', (t) async {
  Object? openedWith;
  await pumpSuiteRouter(t, onNew: (extra) => openedWith = extra);
  await _rightClick(t, t.getRect(find.text('午饭')).center);
  await t.tap(find.text('复制交易'));
  await t.pumpAndSettle();
  expect(find.text('新建表单占位'), findsOneWidget);
  expect(openedWith, same(_lunch));
});

testWidgets('宽表行单击打开这一笔的详情(FR-6)', (t) async {
  await pumpSuiteRouter(t);
  await _click(t, t.getRect(find.text('午饭')).center);
  expect(find.text('详情占位'), findsOneWidget);
});

testWidgets('从菜单删除:这一行消失、页脚更新;列表、收支统计、账户重取,余额和本月支出跟着变(FR-6、FR-7)', (t) async {
  var deleted = false;
  var balance = 100000;   // 1,000.00
  when(() => txnRepo.delete(any())).thenAnswer((_) async => const dartz.Right(null));
  await pumpSuiteRouter(t,
      account: () => _account().copyWith(currentBalanceCents: balance),
      summary: () => MonthlySummary(year: 2026, month: 12, incomeCents: 0,
          expenseCents: deleted ? 6500 : 10000, netCents: deleted ? -6500 : -10000),
      onList: (_) => deleted
          ? _result([_subway, _salary, _dinner], totalCount: 3,
              totals: const TxnTotals(byMonth: {
                '2026-12': TxnMonthTotals(count: 2, incomeCents: 1200000, expenseCents: 600),
                '2026-11': TxnMonthTotals(count: 1, incomeCents: 0, expenseCents: 4200),
              }))
          : _result(_sample, totalCount: 4, totals: _totals));
  expect(find.textContaining('1,000.00'), findsWidgets);
  expect(find.text('¥100.00'), findsOneWidget, reason: '夹具前提:本月支出 100.00');
  final lists = listCalls().length;
  final getIds = verify(() => accountRepo.getById(any())).captured.length;
  final summaries = verify(() => txnRepo.summary(any(), any(), accountId: any(named: 'accountId'),
      scope: any(named: 'scope'), day: any(named: 'day'))).captured.length;

  await t.ensureVisible(find.text('午饭'));
  await t.pumpAndSettle();
  await _rightClick(t, t.getRect(find.text('午饭')).center);
  await t.tap(find.text('删除'));
  await t.pumpAndSettle();
  expect(find.text('删除交易'), findsOneWidget, reason: '同一个确认框');
  deleted = true;
  balance = 103500;       // 1,035.00
  await t.tap(find.widgetWithText(TextButton, '删除'));
  await t.pumpAndSettle();

  verify(() => txnRepo.delete('t-lunch')).called(1);
  expect(find.text('午饭'), findsNothing);
  expect(find.text('已全部加载 · 共 3 笔'), findsOneWidget);
  expect(find.textContaining('1,035.00'), findsWidgets);
  expect(find.text('¥65.00'), findsOneWidget, reason: '本月支出 65.00');
  expect(listCalls().length, lists + 1, reason: '列表重取一次');
  expect(verify(() => accountRepo.getById(any())).captured.length, getIds + 1, reason: '账户重取');
  expect(verify(() => txnRepo.summary(any(), any(), accountId: any(named: 'accountId'),
      scope: any(named: 'scope'), day: any(named: 'day'))).captured.length, summaries + 1,
      reason: '收支统计重取');
});

testWidgets('删到一笔不剩:「近期交易」写「暂无交易」,没有表头带、节头和页脚(FR-8)', (t) async {
  var deleted = false;
  when(() => txnRepo.delete(any())).thenAnswer((_) async => const dartz.Right(null));
  await pumpSuiteRouter(t, onList: (_) => deleted ? _result(const [], totalCount: 0) : _result([_lunch], totalCount: 1));
  await _rightClick(t, t.getRect(find.text('午饭')).center);
  await t.tap(find.text('删除'));
  await t.pumpAndSettle();
  deleted = true;
  await t.tap(find.widgetWithText(TextButton, '删除'));
  await t.pumpAndSettle();
  expect(find.text('暂无交易'), findsOneWidget);
  expect(find.byType(TxnTableHeaderBand), findsNothing);
  expect(find.byType(TxnMonthBand), findsNothing);
  expect(find.byType(TxnListFooter), findsNothing);
});

testWidgets('卡片行:右键不出菜单;鼠标单击打开这一笔的详情(FR-6)', (t) async {
  await pumpSuiteRouter(t, window: const Size(1120, 2400));   // 这一栏 577 宽,是卡片行
  expect(find.byType(TxnCardRow), findsNWidgets(4), reason: '夹具前提:这一栏是卡片行');
  await _rightClick(t, t.getRect(find.text('午饭')).center);
  expect(find.text('删除'), findsNothing);
  expect(find.text('编辑'), findsNothing);
  expect(find.text('复制'), findsNothing, reason: '也没有选区菜单');
  await _click(t, t.getRect(find.text('午饭')).center);
  expect(find.text('详情占位'), findsOneWidget);
});
```

`_rightClick`、`_click` 是鼠标右键、左键的按下抬起(右键照 `transactions_page_row_menu_test.dart` 的 `_rightClick`:抬起后 `pump()`、再 `pump(Duration(milliseconds: 300))`)。`txnRepo.delete` 的桩若类型推断不过,写成 `dartz.Right<Failure, void>(null)`。

- [ ] **Step 2: 跑,确认失败**

Run: `flutter test test/account/presentation/pages/account_detail_txn_suite_test.dart`
Expected: 删除两条失败(行还在、没有重取——`onDeleted` 还没接);其余四条(行上的操作随部件走)在这一步就应当通过,哪条不过先查清为什么再往下做。

- [ ] **Step 3: 实现**——`TxnList(... onDeleted: () => _dataRefresh.bump())`。

- [ ] **Step 4: 跑,确认通过**

Run: `flutter test test/account/presentation/pages/`
Expected: PASS。

- [ ] **Step 5: 静态检查并提交**

Run: `dart analyze lib/account/presentation/pages/account_detail_page.dart test/account/presentation/pages/account_detail_txn_suite_test.dart`
Expected: 没有新增。

```bash
git add yucai/client/lib/account/presentation/pages/account_detail_page.dart yucai/client/test/account/presentation/pages/account_detail_txn_suite_test.dart
git commit -m "feat(account): F84(5/7) 行操作 — 右键菜单随行走,删除后刷新账户数据"
```

---

## Task 6 — 端到端用例改成新行为,真壳单跑

**Files:**
- Modify: `integration_test/ui_list_unify_test.dart`(头注 L4、L24;用例 L255-342)

**Interfaces:**
- Consumes: 任务 3、4 的行为;文件里现成的 `pumpApp`、`goPage`、`commitSearch`、`detailRowsInOrder`(L577-581,不用改)。
- Produces: 无(只改测试)。

- [ ] **Step 1: 改用例**——名字改成「统UI①账户详情近期交易:第一批 50 行 + 搜索收窄 + 往下滚自动接上」,断言换成:

```dart
// 默认:真应用 1440 宽,栏宽 658 → 卡片行。
expect(find.text('近期交易'), findsOneWidget);
expect(find.byType(TxnCardRow), findsNWidgets(50));
expect(detailRowsInOrder(t), hasLength(50), reason: '默认:第一批 50 行');
expect(detailRowsInOrder(t).first, '统UI翻101', reason: '默认日期降序:最晚的居首');
expect(find.text('已显示 50 笔 · 共 101 笔'), findsOneWidget);
expect(find.byTooltip('下一页'), findsNothing, reason: '没有上一页、下一页了');
expect(find.textContaining('本页'), findsNothing);
// 搜索「统UI翻10」:命中 101、100 两笔。
expect(detailRowsInOrder(t), ['统UI翻101', '统UI翻100']);
expect(find.text('已全部加载 · 共 2 笔'), findsOneWidget);
// 清除:回到第一批。
expect(detailRowsInOrder(t), hasLength(50));
expect(find.text('已显示 50 笔 · 共 101 笔'), findsOneWidget);
// 往下滚到列表尾附近:自动接上。找第 52 行(接上之后才有),不找页脚——页脚的文字一加载就变。
await t.scrollUntilVisible(find.text('统UI翻052'), 400, scrollable: find.byType(Scrollable).last);
await t.pump(const Duration(seconds: 1));
await t.pumpAndSettle(const Duration(seconds: 2));
expect(detailRowsInOrder(t), hasLength(100));
expect(find.text('已显示 100 笔 · 共 101 笔'), findsOneWidget);
await t.scrollUntilVisible(find.text('统UI翻001'), 400, scrollable: find.byType(Scrollable).last);
await t.pump(const Duration(seconds: 1));
await t.pumpAndSettle(const Duration(seconds: 2));
expect(detailRowsInOrder(t), hasLength(101));
expect(find.text('已全部加载 · 共 101 笔'), findsOneWidget);
```

  `pagerBtnEnabled`(L570-575)只有这一条用例和持仓页那条在用;持仓页那条还在用就留着。夹具的行描述是「统UI翻」加三位序号(L90),所以是 `统UI翻052`、`统UI翻001`。

- [ ] **Step 2: 真壳单跑**

Run: `flutter test integration_test/ui_list_unify_test.dart -d windows --dart-define=YUCAI_DB_FILE=yucai_test.db`
Expected: PASS。真壳里的几个坑:行找不到时等到目标行再重试(过时不过);页面是按需构建的,滚着找;`pump` 之后留真实时间。

- [ ] **Step 3: Commit**

```bash
git add yucai/client/integration_test/ui_list_unify_test.dart
git commit -m "test(e2e): F84(6/7) 账户详情近期交易的翻页断言改成自动加载"
```

---

## Task 7 — 质量门、变异核对、真应用截图、台账

**Files:**
- Create: `docs/sydusx/products/yucai-client/release-r25-list-page-interactions/sprint-1/f84-account-recent-txn-list/code-ledger.md`(仓库路径;LF)
- Test: 只在核对要求时补用例(补了就并入所属任务的文件,单独提交)

**Interfaces:**
- Consumes: 前六个任务的提交。
- Produces: 台账里的四样记录——每个任务的完成情况与出入、质量门的数、变异核对表、截图路径。

- [ ] **Step 1: 全量测试与静态检查**

Run(工作树的 `yucai/client/`):`flutter test --reporter expanded > <日志> 2>&1`,再 `flutter analyze > <日志> 2>&1`
Expected: 测试的尾行是「+N ~1 -3」,N 比基线 4194 多出的正好是本票新增的用例数,3 条失败与基线是同三条(逐条对名字);analyze 三级逐消息对比基线 468 = 409 + 39 + 20,新增的消息为零,解析出的条数等于尾行总数(对比脚本照 `.tmp_forensics/f82_text_selection/analyze_diff2.py` 的做法,三级都数)。

- [ ] **Step 2: 变异核对**——先确认要跑的那几个测试文件原样全绿,再逐个改、跑、还原(一个变异一次只改一处;编译不过的变异不算杀死;存活的先查清为什么,等价的记等价):

| 改什么 | 该被哪条杀死 |
| --- | --- |
| `groupTxnsByMonth` 的月键只取月份(丢掉年),或日键用月键 | 任务 1「月份与日子都照输入的先后」 |
| `groupTxnsByMonth` 把输出倒过来 | 任务 1「日期升序的输入」、任务 3「默认首屏」的次序 |
| `expandTxnList` 不看 `byDate`,永远分组(或永远平铺) | 任务 1「按日期排序 / 不按日期排序」、任务 3「按金额排序」 |
| `txnDayCount` 恒返回 0(或这一天的行数) | 任务 1「取合计里的按日笔数」、任务 3「某月 80 笔」的「12 月 28 日 · 4 笔」 |
| 月节头的小计改从已加载的行里数 | 任务 3「某月 80 笔」的「80 笔」 |
| `TxnListShape.forWidth` 的 720 写成 `>`(或取反) | 任务 1「栏宽到 720」、任务 2 的 720 / 719 两条 |
| `TxnListShape.forWidth` 的 560 写成 `<=`(或取反) | 任务 1「栏宽不到 560」、任务 2 的 560 / 559 |
| `TxnList` 在卡片形态下也放表头带、宽表形态下不放 | 任务 2 的 720 / 719、任务 3「行按栏宽走」 |
| 卡片行外包一层右键菜单 | 任务 5「卡片行:右键不出菜单」 |
| `_maybeRequestLoadMore` 不发事件 | 任务 4「往下滚自动加载」 |
| 触发条件去掉下界(只看 `gap < 400`,列表底沿滚到视口下沿以上也算) | 任务 4「停在账户信息那一屏不取数」 |
| 触发条件去掉上界(只看 `gap > -400`,列表尾还远也算) | 任务 4「往下滚自动加载」里 `parkListEnd(t, 450)` 那一步 |
| 触发条件只认列表底沿进了视口(`gap <= 0`) | 任务 4 里几处 `parkListEnd(t, 300)` |
| 滚动停下后不再补量(去掉 ScrollEnd 的那一半) | 任务 4 的 `parkListEnd`(一次跳到位,滚动途中量到的是跳之前的位置,只靠停下后的补量触发) |
| `_maybeRequestLoadMore` 去掉「已加载」这个前提 | 预期等价:加载途中状态管理那边本来就忽略追加事件,页面这一半是纵深防御;核对时确认「加载中不重复发」照旧通过,记等价 |
| 日表头不跟着行形态走(卡片行也配带星期的) | 任务 2「栏宽 719」 |
| 月节头始终带小计(不看栏宽) | 任务 2「栏宽 559」、任务 3「1000 宽」「手机宽度 390」 |
| 行上的单击不回调 | 任务 2「点一张卡片、点一行宽表」、任务 5「宽表行单击」「卡片行…鼠标单击」 |
| 「复制交易」不带这一笔 | 任务 5「「复制交易」」 |
| 行里删掉确认框 | 任务 5「从菜单删除」里的「删除交易」 |
| `router.dart` 首查去掉 `pageSize` | `router_test.dart`「/accounts/:id 首查」 |
| 页面的搜索、排序、`_refreshTxn` 任一处去掉 `pageSize` | 任务 4「搜索、排序、数据刷新都按每批 50 笔要」 |
| `onDeleted` 不接(删完不发刷新通知) | 任务 5「从菜单删除」的重取与余额 |
| 空列表时照样放 `TxnList`(或非空时漏掉页脚) | 任务 3「没有交易」、任务 5「删到一笔不剩」 |

Run: 每个变异跑上表点名的那个测试文件
Expected: 全部被杀死;有存活的照规矩处理(补用例或记等价),结果写进台账。

- [ ] **Step 3: 端到端复核**——真壳单跑另外三个引用交易记录页列表的文件,确认搬家没带坏

Run: `flutter test integration_test/ui_txn_row_menu_test.dart -d windows --dart-define=YUCAI_DB_FILE=yucai_test.db`,然后 `ui_list_filter_test.dart`、`f82_page_text_selection_e2e_test.dart`(一次一个)
Expected: 与基线相同(基线里过时不过的那几条照旧记)。

- [ ] **Step 4: 真应用截图**——给用户看的「现状 / 改后」

把 `.tmp_forensics/f82_text_selection/closeout/r13/zz_adv_probe_test.dart.keep` 拷成工作树里的 `yucai/client/integration_test/zz_f84_probe_test.dart`(不入库),去掉切换排法的那一段,四个宽度各出四张:1920(宽表行)、1440、1280(卡片行)、390。跑法照做对比图时那样:`--dart-define=YUCAI_DB_FILE=yucai_test.db --dart-define=YUCAI_E2E_SHOTS_DIR=<closeout/r14/shots>`,窗口钉在主屏(设位置后读回 `devicePixelRatio`),整层 `toImage`。截图落在 `.tmp_forensics/f82_text_selection/closeout/r14/`,拼图照 `r13/adv_compare*.py`;现状用 `r13/shots/`、`r13/shots_wide/`。
Expected: 1440、1280 的截图里没有 `RenderFlex overflowed`;1920 与设计时的宽表一致;390 是卡片行、紧凑月节头。每张图发出去之前完整看一遍;链接用 `http://127.0.0.1:8766/r14/…`,先核对能打开。

- [ ] **Step 5: 写台账并提交**

`code-ledger.md` 记:七个任务的完成情况与和计划的出入(计划写了什么、实际做了什么、为什么)、Step 1 的两个数(基线与这次)、Step 2 的变异表(改了什么、被哪条杀死、存活的怎么说)、Step 3 的结果、Step 4 的路径;「账户信息在自动加载的列表下面」这个后果记一条(design ADR-4 的 2026-12-24 补记);实现里新发现的存量问题记一条待立票。

```bash
git add docs/sydusx/products/yucai-client/release-r25-list-page-interactions/sprint-1/f84-account-recent-txn-list/code-ledger.md
git commit -m "docs(sydusx): F84(7/7) 收尾 — 质量门、变异核对、真应用截图、台账"
```

之后按收尾流程把分支合回本地 `main`(不推送),更新记忆 `f84-account-recent-txn-list`。
