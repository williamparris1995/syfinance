# Code plan: F81 交易记录列表交互补齐

依据:[spec.md](spec.md)(2026-12-12 用户批准)、[design.md](design.md)(2026-12-12 用户批准)、原型 [prototype/v26](../../../prototype/v26/ui/f81-txn-list.html)(实现基准;六项选定记在 design.md 的 ADR-13,手机页头与页面名称记在 ADR-17、ADR-18)。工作树 `.claude/worktrees/r25-f81`,分支 `feature/r25-f81`;路径相对于 `yucai/client/`(设计包写作 `packages/design_kit/`);行号是改动前的。

## Scope check

只涉及 Flutter 客户端:交易模块(领域、数据、表现三层)、绑定模块(镜像与绑定向导的 bloc)、债务 / 持仓 / 模板三个仓库的写入口、设计包的浮层与右键组件、应用壳层(路由、页面名)、三个入口页面(首页、账户详情、标签)。服务端零改动、协议不动、没有数据库结构变化,不需要拆成多份计划。十二个任务前后依赖同几个接口(`TxnRange`、`TxnTotals`、`ListTransactionsParams.withTotals`、镜像的两个入口、筛选状态的 `range`),按顺序做。

## Global constraints

每个任务都隐含遵守:

- 只改 `yucai/client/` 与 `yucai/packages/design_kit/`;全部完成后 `git diff main -- yucai/server` 为空。通信协议、远端数据源(`transaction_remote_ds.dart`)一行不改(ADR-14)。
- 没有数据库结构变化:不改表、不写启动修复、`app_database.dart` 与 `app_database.g.dart` 不动;除「远端写成功后的回填」和原有的镜像重建之外,不写任何已有交易。
- 不碰用户真库:测试一律用内存库或测试库;真壳端到端一律带 `--dart-define=YUCAI_DB_FILE=yucai_test.db`;开发期不得以登录状态在真库上运行(ADR-15 落地之前,一次成功的重建会删光标签关联)。
- 依赖方向 domain ← data ← presentation;`core/` 被各层引用;镜像照旧经 getIt 懒取各模块仓库;表现层不直接读数据库。交易模块的领域层引用账户模块领域层的 `AccountType`,有先例(`value_objects.dart` 已经引用 `AccountCategory`)。
- 界面照原型 v26:一枚「范围」下拉(面板三段——快捷项、月份选择、自定义起止);月节头加粗、不吸附;汇总卡标题不带范围;行菜单顺序是编辑、复制交易、复制备注、删除;入口文案「查看本月交易」「查看本账户本月交易」;手机上三段竖排;页面名称是「交易记录」(桌面页头、手机顶栏、面包屑);手机页头没有翻月箭头。文案逐字取 design.md 的 ADR-13、ADR-17、ADR-18、L8、L10 与原型的 components.md。
- 注释用中文,密度与周围代码一致,带 `F81` 标记。新增日志只用英文,照镜像现有的写法(`debugPrint('[mirror] …')`),日志串里不能有中文。
- 复用第一:日历日、类型判断、时间范围只有领域层一份;回填用镜像现有的 `mirrorTransactionToRow` / `mirrorEntryToRow`;行菜单用设计包的 `ContextMenuRegion`;「复制交易」走详情页已有的通道(`context.push('/transactions/new', extra: txn)`)。
- 给接口加方法(`TransactionRepository.listFromServer`、`BoundMirror` 的两个入口、两个数据访问类、`ContextMenuRegion` 的新参数)之后 grep 全部实现者与替身(含 `test/`、`integration_test/`),跑全量测试。mocktail 替身按完整的命名参数集合匹配:`applyRemoteTransactionWrite` 的桩要同时给出 `written` 和 `deletedId`。
- 测试数据全部是合成数据,日期与时钟固定,不随运行当天变化。
- 质量门:全量 `flutter test` 不新增失败(基线 2026-12-11 本分支实测:3696 过 / 1 跳过 / 3 条已登记的存量失败,三条都在 `test/assistant/data/tools/` 下;跳过的「真引擎冒烟」在工作树里属正常);`flutter analyze` 问题数不升(基线 468 条 = 409 info + 39 warning + 20 error,三级分别不升,只比 info 会假通过);真壳端到端通过。
- 每个任务的提交只包含该任务的文件;不要 `git add` 工作树里 `linux/`、`macos/`、`windows/` 下显示已修改的生成文件(换行符假差异)。
- 不经 `make client-e2e` 跑真壳端到端——它会先杀掉 `yucai_client` 进程,用户可能正开着开发版应用;直接用 `flutter test <文件> -d windows --dart-define=YUCAI_DB_FILE=yucai_test.db`,跑之前先确认用户的开发版应用没在运行。

## Review focus

spec 没有明写、但用户会先撞到的输入和情形,每条在归属任务里都有测试:

1. 同一笔记账日的三种存储形态(镜像与表单写入的 UTC 零点、带本地偏移的本地时间、时区修复前带 Z 的文本):日历日必须相同,月份筛选、月节头、合计的天数都归到同一天 → 任务 2。
2. 列表的其他调用方也传日期区间(AI 助手的搜索与写工具把「YYYY-MM-DD」解析成本地零点):上界从「时刻比较」改成「日历日比较」后,结束日当天从被排除变成包含——与参数文档「包含上界」一致;别的调用方没有被带坏 → 任务 2,任务 12 的全量测试复核。
3. 重建读出标签关联之后中途失败:事务整体回滚,关联不能停在「读出来了、还没写回去」→ 任务 4。
4. 面板里点日期框弹出日期选择器:选择器要盖在面板上面,选完面板还在(设计写了三段,没写两个弹层怎么叠)→ 任务 7。
5. 页面缺省从「全部」变「本月」之后,不带范围的查询(账户详情页「近期交易」面板、首页「最近 5 笔」、AI 助手的读)结果必须与改动前逐位相同——缺省范围是全部时间,不是本月 → 任务 8。

---

## Task 1 — 领域:日历日、类型判断、时间范围

- [x] 提交:`feat(transaction): F81(1/12) 领域 — 日历日、按账户类型判断类型、时间范围`

**Files**:Create `lib/transaction/domain/txn_calendar.dart`;Create `lib/transaction/domain/txn_flavour.dart`;Create `lib/transaction/domain/txn_range.dart`;Modify `lib/transaction/presentation/widgets/txn_view_calc.dart`(`txnIsTransfer` L19-26、`txnFlavourOf` L30-38)。Test:`test/transaction/domain/txn_calendar_test.dart`(Create)、`test/transaction/domain/txn_flavour_test.dart`(Create)、`test/transaction/domain/txn_range_test.dart`(Create);`test/transaction/presentation/widgets/txn_view_calc_test.dart` 不改,必须照旧全绿。

**Interfaces** — Produces(任务 2、7、8、9 使用;签名照 design.md 的 L1 到 L3):

```dart
// txn_calendar.dart
DateTime txnCalendarDay(Transaction txn)                    // 本地时间、只含年月日
({int year, int month}) txnCalendarMonth(DateTime calendarDay)
String txnMonthKey(DateTime calendarDay)                    // '2026-12'
String txnDayKey(DateTime calendarDay)                      // '2026-12-10'

// txn_flavour.dart
TxnFlavour txnFlavourOfTypes(Transaction txn, AccountType? Function(String accountId) typeOf)

// txn_range.dart
enum TxnRangePreset { thisMonth, lastMonth, last3Months, thisYear, allTime }
sealed class TxnRange {
  const factory TxnRange.preset(TxnRangePreset preset);
  const factory TxnRange.month(int year, int month);
  factory TxnRange.custom(DateTime from, DateTime to);
  static const allTime = TxnRange.preset(TxnRangePreset.allTime);
  ({DateTime? from, DateTime? to}) resolve(DateTime now);
  String label(DateTime now);
  TxnRangePreset? get asPreset;          // 三个取值访问器,不是快捷项 / 月份 / 自定义时为 null
  ({int year, int month})? get asMonth;
  ({DateTime from, DateTime to})? get asCustom;
}
```

- `txnCalendarDay`:取 `txn.transactionDate` 的年、月、日组成新的本地 `DateTime`,不做时区换算。
- `txnFlavourOfTypes` 与现行行显示的规则逐条相同:恰好两条分录时,两条的账户类型都查得到且都是资产 → 转账;有一条查不到 → 两条且平衡算转账,否则往下走;其余情况按分录先后看,第一条落在支出账户上的是支出、落在收入账户上的是收入;都没有 → 复式。表现层的 `txnIsTransfer`、`txnFlavourOf` 保留签名,内部改调它。
- `resolve` 返回闭区间,两端都是本地零点的日历日;全部时间两端都是 null。本月 = 当月 1 日到月末;上月 = 上月 1 日到上月月末;近 3 个月 = 两个月前的 1 日到本月月末;今年 = 1 月 1 日到 12 月 31 日;某年某月 = 当月 1 日到月末;自定义只保留年月日,起止选反时构造时就对调。
- `label`:本月 / 上月 / 近 3 个月 / 今年 / 全部时间 / `2026 年 10 月` / 自定义同年 `2026 年 11 月 10 日 – 11 月 20 日`、跨年 `2025 年 12 月 20 日 – 2026 年 1 月 5 日`、起止同一天 `2026 年 11 月 11 日`。
- `TxnRange` 按值比较相等(重写 `==` 与 `hashCode`)。

**Tests**(测试里 `Transaction txn(DateTime d, List<TransactionEntry> entries)` 是各文件自带的构造助手):

```dart
// txn_calendar_test.dart
test('三种存储形态取到同一个日历日(FR-4)', () {
  for (final d in [DateTime.utc(2026, 9, 30), DateTime.parse('2026-09-30T00:00:00.000Z'),
                   DateTime(2026, 9, 30, 18), DateTime.parse('2026-09-30T18:00:00.000+08:00')]) {
    expect(txnCalendarDay(txn(d, [])), DateTime(2026, 9, 30), reason: '$d');
  }
});
test('年月与键', () {
  expect(txnCalendarMonth(DateTime(2026, 12, 31)), (year: 2026, month: 12));
  expect(txnMonthKey(DateTime(2026, 12, 31)), '2026-12');
  expect(txnDayKey(DateTime(2026, 12, 31)), '2026-12-31');
});
```

```dart
// txn_flavour_test.dart —— 四笔交易同 FR-3 的场景数据
// typeOf:现金 cash、储蓄卡 debit、理财卡 wealth → asset;餐饮 food → expense;工资 salary → income;信用卡 credit → liability;其余 null
// flavour([(账户, 借, 贷), …]) = txnFlavourOfTypes(这笔交易, typeOf)
test('四笔交易的类型(FR-3)', () {
  expect(flavour([('cash', 3500, 0), ('food', 0, 3500)]), TxnFlavour.expense);
  expect(flavour([('salary', 800000, 0), ('cash', 0, 800000)]), TxnFlavour.income);
  expect(flavour([('debit', 50000, 0), ('wealth', 0, 50000)]), TxnFlavour.transfer);
  expect(flavour([('debit', 200000, 0), ('credit', 0, 200000)]), TxnFlavour.compound);
});
test('分录的先后决定类型;都没落在收支账户上是复式', () {
  expect(flavour([('food', 10000, 0), ('salary', 0, 2000), ('cash', 0, 8000)]), TxnFlavour.expense);
  expect(flavour([('salary', 2000, 0), ('food', 0, 2000)]), TxnFlavour.income);
  expect(flavour([('cash', 100, 0), ('credit', 0, 60), ('cash', 0, 40)]), TxnFlavour.compound);
});
test('有一条分录的账户查不到:两条且平衡算转账,否则按其余分录判断', () {
  expect(flavour([('cash', 100, 0), ('ghost', 0, 100)]), TxnFlavour.transfer);
  expect(flavour([('cash', 100, 0), ('ghost', 0, 60)]), TxnFlavour.compound);
  expect(flavour([('food', 100, 0), ('ghost', 0, 100)]), TxnFlavour.expense);
});
```

```dart
// txn_range_test.dart
final now = DateTime(2026, 12, 12, 10, 54);
DateTime d(int y, int m, int day) => DateTime(y, m, day);
test('快捷项换算成闭区间(FR-11、FR-16)', () {
  expect(TxnRange.preset(TxnRangePreset.thisMonth).resolve(now), (from: d(2026, 12, 1), to: d(2026, 12, 31)));
  expect(TxnRange.preset(TxnRangePreset.lastMonth).resolve(now), (from: d(2026, 11, 1), to: d(2026, 11, 30)));
  expect(TxnRange.preset(TxnRangePreset.last3Months).resolve(now), (from: d(2026, 10, 1), to: d(2026, 12, 31)));
  expect(TxnRange.preset(TxnRangePreset.thisYear).resolve(now), (from: d(2026, 1, 1), to: d(2026, 12, 31)));
  expect(TxnRange.allTime.resolve(now), (from: null, to: null));
});
test('跨年与闰年', () {
  expect(TxnRange.preset(TxnRangePreset.last3Months).resolve(DateTime(2026, 2, 15)), (from: d(2025, 12, 1), to: d(2026, 2, 28)));
  expect(TxnRange.preset(TxnRangePreset.lastMonth).resolve(DateTime(2026, 1, 1)), (from: d(2025, 12, 1), to: d(2025, 12, 31)));
  expect(TxnRange.month(2028, 2).resolve(now), (from: d(2028, 2, 1), to: d(2028, 2, 29)));
});
test('某年某月;自定义起止只取年月日,选反时对调(FR-17)', () {
  expect(TxnRange.month(2025, 3).resolve(now), (from: d(2025, 3, 1), to: d(2025, 3, 31)));
  expect(TxnRange.custom(DateTime(2026, 11, 10, 9), DateTime(2026, 11, 20, 23, 30)).resolve(now), (from: d(2026, 11, 10), to: d(2026, 11, 20)));
  expect(TxnRange.custom(d(2026, 11, 20), d(2026, 11, 10)).resolve(now), (from: d(2026, 11, 10), to: d(2026, 11, 20)));
  expect(TxnRange.custom(d(2026, 11, 11), d(2026, 11, 11)).resolve(now), (from: d(2026, 11, 11), to: d(2026, 11, 11)));
});
test('标签:页头、汇总卡、空状态同出一路', () {
  expect(TxnRange.preset(TxnRangePreset.thisMonth).label(now), '本月');
  expect(TxnRange.preset(TxnRangePreset.lastMonth).label(now), '上月');
  expect(TxnRange.preset(TxnRangePreset.last3Months).label(now), '近 3 个月');
  expect(TxnRange.preset(TxnRangePreset.thisYear).label(now), '今年');
  expect(TxnRange.allTime.label(now), '全部时间');
  expect(TxnRange.month(2026, 10).label(now), '2026 年 10 月');
  expect(TxnRange.custom(d(2026, 11, 10), d(2026, 11, 20)).label(now), '2026 年 11 月 10 日 – 11 月 20 日');
  expect(TxnRange.custom(d(2025, 12, 20), d(2026, 1, 5)).label(now), '2025 年 12 月 20 日 – 2026 年 1 月 5 日');
  expect(TxnRange.custom(d(2026, 11, 11), d(2026, 11, 11)).label(now), '2026 年 11 月 11 日');
});
test('按值比较相等', () {
  expect(TxnRange.month(2026, 10), TxnRange.month(2026, 10));
  expect(TxnRange.custom(d(2026, 11, 10), d(2026, 11, 20)), TxnRange.custom(d(2026, 11, 20, 23), d(2026, 11, 10)));
  expect(TxnRange.allTime, isNot(TxnRange.preset(TxnRangePreset.thisMonth)));
  expect(TxnRange.month(2026, 10).asMonth, (year: 2026, month: 10));
});
```

---

## Task 2 — 本机查询:类型分段、日历日区间、合计

- [x] 提交:`feat(transaction): F81(2/12) 数据 — 本机查询的类型分段、日历日区间与合计`

**Files**:Modify `lib/transaction/domain/value_objects.dart`(`ListTransactionsParams` L95-155;新增两个合计类);Modify `lib/transaction/domain/repositories/transaction_repository.dart`(`ListTransactionsResult` L18-30);Modify `lib/transaction/data/transaction_local_ds.dart`(`list` L178-275;新增 `isPending`)。Test:Create `test/transaction/data/transaction_local_ds_flavour_test.dart`、`test/transaction/data/transaction_local_ds_range_test.dart`、`test/transaction/data/transaction_local_ds_totals_test.dart`;Modify `test/transaction/data/transaction_local_ds_list_query_test.dart`、`transaction_local_ds_tag_filter_test.dart`、`transaction_local_ds_test.dart` 里受类型分段影响的断言(夹具照这些文件现有的 `seedAccount` / `seedTxn`)。

**Interfaces** — Consumes:任务 1。Produces(任务 5、6、8、9 使用):

```dart
// value_objects.dart
class ListTransactionsParams { /* 原有字段不变 */ final bool withTotals; }   // 构造加 this.withTotals = false;远端数据源不读它
class TxnMonthTotals { final int count; final int incomeCents; final int expenseCents; }
class TxnTotals {
  final int incomeCents; final int expenseCents; final int netCents;   // 净额 = 收入 − 支出
  final int activeDays;        // 有收入或支出分录的日历日个数
  final int dailyAvgCents;     // 净额 ÷ activeDays,整除;activeDays 为 0 时是 0
  final Map<String, TxnMonthTotals> byMonth;   // 键是 txnMonthKey
  final Map<String, int> countByDay;           // 键是 txnDayKey
}
// transaction_repository.dart
class ListTransactionsResult { /* 原有字段不变 */ final TxnTotals? totals; }   // 构造加 this.totals;不算时为 null
// transaction_local_ds.dart
Future<bool> isPending(String id)     // 这一行在本机是不是待上传;本机没有这一行时 false
```

`TxnTotals`、`TxnMonthTotals` 能用 `const` 构造,按值比较相等。`list` 的步骤照 design.md L4:

1. 需要时读两张映射:账户 id 到账户类型(带了类型筛选,或要算合计;换算是 `AccountType.values[a.accountType - 1]`,与 `account_local_ds.dart` L221 相同,下标越界的账户不进映射);账户 id 到分类(带了分类筛选,现状)。
2. 取全部交易,依次过滤:账户 → 日历日落在闭区间里(`day = txnCalendarDay(t)`,与 `from`、`to` 两个日历日比较,两端都包含)→ 类型(`txnFlavourOfTypes`)→ 分类 → 搜索词 → 标签。
3. 要算合计时在过滤结果上走一遍:收入 = 收入账户分录的贷方之和,支出 = 支出账户分录的借方之和;有收入或支出分录的日历日计入天数;`byMonth` 按月累加笔数、收入、支出(转账与还款也计一笔);`countByDay` 按日历日累加笔数。
4. 排序、切页不变。

**Tests**

```dart
// transaction_local_ds_flavour_test.dart —— 先种六个账户与 FR-3 的四笔交易
// ids(TxnFlavour? f) = (await ds.list(ListTransactionsParams(typeFilter: f))).transactions.map((t) => t.id).toList()
test('选支出、收入、转账、全部(FR-3)', () async {
  expect(await ids(TxnFlavour.expense), ['expense']);
  expect(await ids(TxnFlavour.income), ['income']);
  expect(await ids(TxnFlavour.transfer), ['transfer']);
  expect(await ids(null), hasLength(4));
});
test('还款不属于任何一段(FR-3)', () async {
  for (final f in [TxnFlavour.expense, TxnFlavour.income, TxnFlavour.transfer]) {
    expect(await ids(f), isNot(contains('repay')), reason: '$f');
  }
});
test('与行显示的判断出自同一个函数', () async {
  // 同一批交易逐笔比较:txnFlavourOfTypes(t, 账户映射) 与「选这个类型时它在不在结果里」一致
});
```

```dart
// transaction_local_ds_range_test.dart —— 三笔都经真实写路径落库
test('月末最后一天不漏:UTC 零点与带时间的都算在内(FR-4)', () async {
  // 2026-09-30(日期是 DateTime.utc(2026, 9, 30))、2026-09-30(本地 18:00)、2026-10-01;
  // 另有一笔经 mirrorTransactionToRow 写入、日期是 2026-09-30 的 UTC 零点
  expect(await idsInRange(DateTime(2026, 9, 1), DateTime(2026, 9, 30)), hasLength(3));
});
test('自定义区间的第一天与最后一天(FR-4)', () async {
  // 11-09、11-20 23:30、11-21;区间 11-10 到 11-20
  expect(await idsInRange(DateTime(2026, 11, 10), DateTime(2026, 11, 20)), ['1120-2330']);
});
test('结束日是今天、起始日当天凌晨(FR-4)', () async { /* 今天 10:54 的一笔在「结束日 = 今天」的区间里;11-10 00:30 的在「起始日 = 11-10」的区间里 */ });
test('上界是本地零点时,当天整天都算在内', () async {
  // 08-31 23:30 的一笔;dateTo = DateTime(2026, 8, 31) —— AI 助手的工具就是这么传的
});
test('区间、类型、搜索词一起用(FR-16)', () async { /* 10 月里描述含「打车」的支出:别的月份的、不是支出的、描述不含的都排除 */ });
```

若某一种存法经真实写路径往返后落不到记账那天,停下来报告,不要改断言。

```dart
// transaction_local_ds_totals_test.dart
test('合计与 summary() 逐位相同;月小计(FR-5、FR-8)', () async {
  // 10 月:支出 100.00、120.00,收入 8,000.00,另有储蓄卡→信用卡 2,000.00 的还款
  final t = (await ds.list(ListTransactionsParams(dateFrom: DateTime(2026, 10, 1), dateTo: DateTime(2026, 10, 31), withTotals: true))).totals!;
  expect((t.incomeCents, t.expenseCents, t.netCents), (800000, 22000, 778000));
  expect(t.byMonth['2026-10'], const TxnMonthTotals(count: 4, incomeCents: 800000, expenseCents: 22000));
  final s = await ds.summary(2026, 10);
  expect((t.incomeCents, t.expenseCents, t.netCents, t.dailyAvgCents), (s.incomeCents, s.expenseCents, s.netCents, s.dailyAvgCents));
});
test('日均只按有收支的天数除;转账的日子不算(FR-10)', () async { /* 3 天有收支 + 1 天只有转账,净额 900.00 → activeDays 3、dailyAvgCents 30000 */ });
test('净额为负时向零取整,与 summary() 相同', () async { /* 净额 −1.00,3 天 → −33,不是 −34 */ });
test('没有符合条件的交易:全 0(FR-7、FR-10)', () async { /* incomeCents、expenseCents、netCents、activeDays、dailyAvgCents 都是 0;byMonth、countByDay 为空 */ });
test('合计覆盖全部符合条件的交易,不止当前页(FR-8)', () async { /* 120 笔,pageSize 50 → byMonth 当月 count 120;totalCount 120 */ });
test('日历日的笔数', () async { /* 12-10 两笔、12-09 一笔 → countByDay['2026-12-10'] == 2 */ });
test('合计跟随搜索词与类型(FR-8)', () async { /* 搜索「打车」→ 收入 0、支出 12650、净额 −12650;类型选转账 → 收入、支出、净额都是 0 */ });
test('withTotals 为 false:totals 是 null', () async { /* 同一批数据带与不带 withTotals,transactions、nextPageToken、totalCount 逐项相同 */ });
test('NFR-3:一万笔交易,改排序、选月份、输入搜索词都在 1 秒内', () async {
  // (2026-12-23 更正:这条测试只量数据层查询那一段;状态层、页面重建、布局、绘帧
  // 没有量,规格 NFR-3「列表在 1 秒内更新」的整页耗时没有测过,见 code-ledger.md 的 A-Sp-2)
  // 两万条分录、一万笔头行经数据访问类批量写入(24 个月);
  // 三组参数(金额降序、某年 10 月、搜索「打车」)各带 withTotals 跑三次,取最快的一次,断言 < 1 秒;打印九个耗时
}, timeout: const Timeout(Duration(minutes: 5)));
```

---

## Task 3 — 仓库:读本机,新增 `listFromServer`

- [x] 提交:`feat(transaction): F81(3/12) 数据 — 列表与单笔读取走本机,新增 listFromServer`

**Files**:Modify `lib/transaction/domain/repositories/transaction_repository.dart`(`list` 之后加一个方法);Modify `lib/transaction/data/transaction_repository_impl.dart`(`list` L62-64、`getById` L67-68;新增 `listFromServer`;`_useLocalDs` L32-35 只剩写路由用);Modify `lib/binding/data/bound_mirror.dart`(L124)、`lib/binding/presentation/bloc/binding_bloc.dart`(L71-72)。Test:Modify `test/transaction/data/transaction_repository_impl_test.dart`(`list`、`getById` 两组)、`test/transaction/data/dual_source_routing_test.dart`;把绑定模块测试里替身 `list` 的桩改成 `listFromServer`——`test/binding/data/bound_mirror_pending_test.dart`、`test/binding/presentation/bloc/binding_bloc_test.dart`、`test/e2e/r6_acceptance_test.dart`、`test/binding/offline_sync_pipeline_test.dart`、`integration_test/link_bind_merge_e2e_test.dart`(逐个 grep 确认,没有桩的不动)。

**Interfaces** — Produces(任务 4 至 6 使用):

```dart
// transaction_repository.dart
/// 只读服务端,不按使用模式分流。镜像重建与绑定向导的守卫用它。
Future<Either<Failure, ListTransactionsResult>> listFromServer(ListTransactionsParams params);
```

- `list`、`getById` 一律走本机(`_guard(() => _local.list(params))`、`_guard(() => _local.getById(id))`),删掉按使用模式分流的写法。`summary` 不动(账户详情页、首页、报表页照旧)。
- `listFromServer` 一律走远端,异常映射与现在相同;游客和绑定离线下调它,结果是网络失败。
- 镜像的 `_refreshTransactions` 与绑定向导的守卫改调 `listFromServer`,参数不变(`pageSize: 10000`、`pageSize: 1`)。

**Tests**

```dart
// transaction_repository_impl_test.dart
for (final route in ['guest', 'boundOfflineLocal', 'boundRemote']) {
  test('$route:list 与 getById 都读本机,远端零调用', () async {
    // 本机库有一笔 t1;远端替身不给任何桩(被调用就抛)
    final page = (await repo.list(const ListTransactionsParams())).toIterable().single;
    expect(page.transactions.single.id, 't1');
    expect((await repo.getById('t1')).toIterable().single.id, 't1');
    verifyZeroInteractions(remote);
  });
}
test('待上传的行也在本机查询结果里(FR-1)', () async { /* 一笔 sync_state 是 pending 的交易出现在 list 的结果里 */ });
test('本机没有这一行:getById 返回 ServerFailure', () async { /* 现有的 notFound 断言挪到这里 */ });
test('listFromServer 一律走远端:游客下也是', () async { /* tracker.isGuest = true;verify(() => remote.list(any())) */ });
test('listFromServer:远端不可用 → NetworkFailure', () async { /* 原有的映射断言挪到这里 */ });
```

`dual_source_routing_test.dart` 的「guest list reads local, session flips to remote」改成「三种路由都读本机;`listFromServer` 才去远端」。

---

## Task 4 — 镜像:重建保留标签关联

- [x] 提交:`fix(binding): F81(4/12) 镜像 — 重建保留标签关联`

**Files**:Modify `lib/core/localdb/daos/tag_dao.dart`;Modify `lib/core/localdb/daos/transaction_dao.dart`;Modify `lib/binding/data/bound_mirror.dart`(`_refreshTransactions` L128-145、`_refreshTags` L299-312;新增私有方法 `_restoreTagLinks`)。Test:Create `test/binding/data/bound_mirror_tag_links_test.dart`(内存库,仓库用替身登记进 getIt,挂法照 `bound_mirror_pending_test.dart`)。

**Interfaces** — Consumes:任务 3 的 `listFromServer`。Produces:

```dart
// tag_dao.dart
Future<List<TransactionTag>> getAllTransactionTags()
Future<void> insertTransactionTagsIgnoringConflicts(Iterable<TransactionTagsCompanion> rows)   // 空集合时不做任何事
Future<Set<String>> getAllTagIds()
// transaction_dao.dart
Future<Set<String>> getAllTransactionIds()
```

两个重建都是三步,在现有的同一个数据库事务里(ADR-15):

1. 删表之前读出本机全部的标签关联。
2. 删表、重建(现状不变,含标签模块那句兜底的删除)。
3. 写回:交易 id 还在交易表里、标签 id 还在标签表里,就插入这一对,忽略冲突。两个存在性各用一次查询取成集合,不逐对查库。

**Tests**

```dart
// bound_mirror_tag_links_test.dart
test('交易模块重建之后,已同步交易的标签关联还在', () async { /* 一笔已同步交易带「出差」标签;重建返回同一笔;按标签反查仍能查到它 */ });
test('服务端已经没有的交易,它的关联不写回', () async { /* 重建返回的页里没有这一笔 → 交易行与关联都没了 */ });
test('待上传的交易:行与关联都不动', () async { /* 一笔待上传交易带标签;重建之后行还在(sync_state = pending)、关联还在 */ });
test('标签模块重建之后关联还在;服务端已经没有的标签,关联不写回', () async { /* */ });
test('重建中途出错:整体回滚,关联原样还在', () async { /* 返回的页里有两笔同 id 的交易,第二笔插入时主键冲突 → 重建前后的头行、分录、关联逐行相同 */ });
test('写回忽略冲突:关联已经在时不报错', () async { /* */ });
```

---

## Task 5 — 镜像:应用一次远端写的结果;间接写之后刷新交易

- [x] 提交:`feat(binding): F81(5/12) 镜像 — 应用一次远端写的结果、间接写之后刷新交易`

**Files**:Modify `lib/binding/data/bound_mirror.dart`(`_inFlight` L59、`refreshModule` L68-96;新增两个公开方法与私有的 `_waitWhileRebuilding`);Modify `lib/core/localdb/daos/transaction_dao.dart`(新增 `upsertTransaction`)。Test:Create `test/binding/data/bound_mirror_remote_write_test.dart`。

**Interfaces** — Produces(任务 6 使用;签名照 design.md 的 L6):

```dart
// bound_mirror.dart
Future<void> applyRemoteTransactionWrite({Transaction? written, String? deletedId})
Future<void> refreshTransactionsAfterIndirectWrite()
// transaction_dao.dart
Future<void> upsertTransaction(TransactionsCompanion entry)   // insertOnConflictUpdate
```

- `_inFlight` 从「正在重建的模块集合」改成「每个模块一个进行中的重建的句柄」:`refreshModule` 进入时登记、结束时完成(抛错也走收尾);已经在重建时照旧立刻返回,不排队。`_waitWhileRebuilding(m)` 等它结束,没有重建时立刻通过。
- `applyRemoteTransactionWrite`:先等交易模块在途的重建结束;再在一个数据库事务里——`written` 不为空:本机这一行是待上传就跳过;否则头行只更新不删除(`upsertTransaction(mirrorTransactionToRow(written)` 加已同步的同步状态`)、分录整体替换(`deleteEntriesByTransaction` 后逐条 `mirrorEntryToRow`)。`deletedId` 不为空:`deleteTransactionById`,分录与标签关联随外键级联删除,不写墓碑。失败只记一条英文日志(`[mirror] apply remote transaction write failed: …`),不向调用方抛出。
- `refreshTransactionsAfterIndirectWrite`:等交易模块在途的重建结束,再 `refreshModule(MirrorModule.transaction)`。
- 不动账户余额。

**Tests**(远端替身用 `Completer` 卡住 `listFromServer` 来控制重建的先后):

```dart
// bound_mirror_remote_write_test.dart
test('回填创建:本机没有这一行 → 插入头行与分录,同步状态是已同步', () async { /* */ });
test('回填修改:头行更新、分录整体替换,标签关联还在', () async { /* 本机这一行带标签;回填之后关联仍在、头行的 version 与描述是新的 */ });
test('本机这一行是待上传:不覆盖', () async { /* 回填之后内容与 sync_state = pending 都没变 */ });
test('回填删除:硬删,分录与关联随之删除,不写墓碑', () async { /* */ });
test('重建进行中:回填等它结束之后再写入', () async {
  // 在途重建的快照里没有这一笔(返回空页);回填结束时行必须还在 —— 回填若先于重建完成,这一行会被重建删掉
  expect(await _db.transactionDao.getTransactionById('t1'), isNotNull);
});
test('间接写刷新:等在途的重建结束,再重建一次', () async {
  // 记录事件顺序:['rebuild-1-done', 'rebuild-2-requested', 'rebuild-2-done'];listFromServer 一共被调用两次
});
test('回填时出错:不向调用方抛出', () async { /* 分录主键冲突 */ });
test('回填只动目标行:库里其余交易的头行与分录逐位不变', () async { /* NFR-2 */ });
```

---

## Task 6 — 写路由:待上传的改删走本机;远端写后回填;三个模块的间接写

- [x] 提交:`feat(transaction): F81(6/12) 数据 — 待上传的改删走本机,远端写后回填镜像`

**Files**:Modify `lib/transaction/data/transaction_repository_impl.dart`(`update` L71-74、`delete` L77-79、`_routedWrite` L135-153、`_mirrored` L118-125);Modify `lib/debt/data/debt_repository_impl.dart`(`_mirrored` L369-376)、`lib/holding/data/holding_repository_impl.dart`(L315-322)、`lib/template/data/template_repository_impl.dart`(L187-194)。Test:Modify `test/transaction/data/offline_write_routing_test.dart`;Create `test/transaction/data/remote_write_backfill_test.dart`、`test/binding/data/indirect_write_refresh_test.dart`。

**Interfaces** — Consumes:任务 2 的 `isPending`,任务 5 的 `applyRemoteTransactionWrite`、`refreshTransactionsAfterIndirectWrite`。不新增对外接口。

- 绑定在线下的 `update`、`delete`:先问本机 `isPending(id)`。是 → 走 `local(true)`(与绑定离线同一条路,行保持待上传,删除照旧写墓碑)。不是 → 走原来的远端路径(ADR-4)。
- 远端写成功之后(创建、修改、删除):先 `await` 镜像的 `applyRemoteTransactionWrite`(创建与修改带上服务端返回的那一笔,删除带上 id),再照旧触发一次不等待的 `refreshModule(MirrorModule.transaction)`。网络错误降级本机写的分支不回填;游客与绑定离线下这一步本来就不执行。
- 债务、持仓、模板三个仓库的 `_mirrored`:在现有的不等待的本模块重建之后追加 `await _mirror.refreshTransactionsAfterIndirectWrite()`(ADR-16)。

**Tests**

```dart
// offline_write_routing_test.dart —— 改写一条、新增两条
test('boundRemote 远端成功 → 返回远端结果;本机镜像多了这一行(已同步)', () async { /* 原断言是「本地不动」,改写 */ });
test('boundRemote 编辑一笔待上传 → 走本机,行保持待上传,远端零调用', () async { /* */ });
test('boundRemote 删除一笔待上传 → 本机硬删加墓碑,远端零调用', () async { /* */ });
// remote_write_backfill_test.dart —— 仓库配一个镜像替身
test('创建、修改成功后:先等待回填,再触发不等待的重建', () async { /* 事件序列 ['apply', 'refreshModule'];verify(() => mirror.applyRemoteTransactionWrite(written: captured)) */ });
test('删除成功后:回填收到的是 deletedId', () async { /* */ });
test('网络错误降级本机写:不回填', () async { /* verifyNever */ });
test('游客与绑定离线:不回填', () async { /* verifyNever */ });
// indirect_write_refresh_test.dart —— 三个仓库各配一个镜像替身
for (final m in ['debt', 'holding', 'template']) {
  test('$m 远端写成功 → 等待一次交易模块刷新', () async { /* verify(() => mirror.refreshTransactionsAfterIndirectWrite()).called(1) */ });
  test('$m 游客、绑定离线:不刷新', () async { /* verifyNever */ });
}
```

---

## Task 7 — 范围钮与锚定浮层

- [x] 提交:`feat(design_kit): F81(7/12) 通用 — 锚定浮层;交易记录页的范围钮`

**Files**:Create `packages/design_kit/lib/src/anchored_panel.dart`;Modify `packages/design_kit/lib/src/anchored_menu.dart`、`packages/design_kit/lib/design_kit.dart`;Create `lib/transaction/presentation/widgets/txn_range_button.dart`。Test:Create `packages/design_kit/test/anchored_panel_test.dart`;`packages/design_kit/test/anchored_menu_test.dart` 与 `test/core/widgets/menu_shell_overlay_test.dart`(两张金图)不改,必须照旧全绿;Create `test/transaction/presentation/widgets/txn_range_button_test.dart`。

设计包的测试在这个工作树里还没解析依赖:进 `packages/design_kit` 先 `flutter pub get --offline`,再 `flutter test`;改动前实测 21 条全绿,改动后条数只多不少。

**Interfaces** — Consumes:任务 1 的 `TxnRange`。Produces(任务 8、12 使用):

```dart
// design_kit —— anchored_panel.dart
class AnchoredPanel extends StatefulWidget {
  const AnchoredPanel({super.key, required this.panelBuilder, required this.builder,
    this.offset = const Offset(0, 6), this.panelWidth = 180, this.estimatedHeight = 120});
  final Widget Function(BuildContext context, VoidCallback close) panelBuilder;
  final Widget Function(BuildContext context, VoidCallback toggle) builder;
}
// app —— txn_range_button.dart
class TxnRangeButton extends StatefulWidget {
  const TxnRangeButton({super.key, required this.value, required this.onChanged, this.now = DateTime.now});
}
class TxnRangeSections extends StatefulWidget {   // 桌面的面板与手机的筛选抽屉共用
  const TxnRangeSections({super.key, required this.value, required this.onChanged, this.now = DateTime.now});
}
```

- `AnchoredPanel`:「任意内容的锚定浮层」。把 `AnchoredMenu._open` / `_close` 的代码原样搬过来(锚点、放不下时翻转、全屏屏障、表面色底加阴影),面板内容交给 `panelBuilder`,`close` 供面板里的按钮关闭。`AnchoredMenu` 改成用它:面板内容是原来那一列菜单项,公开的构造参数、外观、行为都不变。不用 Flutter 自带的 `MenuAnchor`——壳层「侧栏 + 顶栏 + 分支 Navigator」的结构下它整体错位,`anchored_menu.dart` 的类注释记着这件事。
- `TxnRangeButton`:钮面写范围标签,带下拉箭头,提示文字(语义标签)是「范围」;点开的面板宽约 300,内容是 `TxnRangeSections`。面板里的选择一经上报就收起。
- `TxnRangeSections` 三段,各带小标题:
  - 「快捷范围」五枚胶囊:本月 / 上月 / 近 3 个月 / 今年 / 全部时间;当前项强调色淡底。键 `ValueKey('txn-range-preset-<枚举名>')`。
  - 「选择月份」:一行「‹ 年份 ›」(键 `txn-range-prev-year`、`txn-range-next-year`;当前范围是某年某月时停在那一年)加 12 个小格「1 月」到「12 月」,每行 6 格;当前月描边。键 `ValueKey('txn-range-month-<月>)`。
  - 「自定义起止」:「开始」「结束」两个日期框(`YYYY-MM-DD`;键 `txn-range-start`、`txn-range-end`)加一枚「应用」(键 `txn-range-apply`),两个日期都有才能点。点日期框用 `showDatePicker(useRootNavigator: true, firstDate: DateTime(2000), lastDate: DateTime(2100))`——根覆盖层里的面板在分支导航之上,选择器必须弹到根导航才会盖在面板上面。
  - 点快捷项、点月份格、点「应用」都调 `onChanged(范围)`;自定义段的两个日期框初值取当前范围换算出的起止(当前范围是全部时间时取本月)。
- 样式照原型与 components.md 的令牌说明:钮面表面色底、边框色描边;当前项强调色;不新增令牌。

**Tests**

```dart
// anchored_panel_test.dart
testWidgets('点触发器在它下方弹出面板;点面板外关闭', (t) async { /* */ });
testWidgets('面板里调 close 关闭', (t) async { /* */ });
// txn_range_button_test.dart —— now 固定在 2026-12-12
testWidgets('钮面写着当前范围;点开是三段', (t) async { /* find.text('本月') 至少两处;「快捷范围」「选择月份」「自定义起止」各一 */ });
testWidgets('点快捷项:上报并收起', (t) async { /* tap(tapAt(find.byKey(ValueKey('txn-range-preset-lastMonth')))) → changed.single == TxnRange.preset(TxnRangePreset.lastMonth);面板没了 */ });
testWidgets('点月份格:上报该年该月并收起', (t) async { /* 2026 年 10 月 */ });
testWidgets('自定义:点日期框弹出日期选择器,选完面板还在;点「应用」上报', (t) async { /* DatePickerDialog 出现 → 选 11-10、确定 → 面板还在 → 再选 11-20 → 应用 → TxnRange.custom */ });
testWidgets('起止选反:按对调后的区间上报(FR-17)', (t) async { /* 先 11-20 后 11-10 → asCustom 是 11-10 到 11-20 */ });
testWidgets('范围是某年某月时:年切换停在那一年,该月描边', (t) async { /* value = 2025 年 3 月 → find.text('2025');格 txn-range-month-3 有描边 */ });
```

---

## Task 8 — 状态层与筛选迁移(含手机页头与筛选抽屉)

- [x] 提交:`feat(transaction): F81(8/12) 表现 — 筛选状态换时间范围,状态层带总数与合计`

**Files**:Modify `lib/transaction/presentation/widgets/filter_bar.dart`(`TxnFilterState` L13-87、`TxnTagPicker` L375-376、`TxnFilterBar` L399-549);Modify `lib/transaction/presentation/bloc/transaction_bloc.dart`(`_onLoad` L62-93、`_onLoadMore` L204-240、`_onGoToPageRequested` L252-309、`_params` L319-344、`_flavourOf` L360-370、`summaryScope` L135-145);Modify `lib/transaction/presentation/bloc/transaction_state.dart`(`TransactionsLoaded` L44-74、`TransactionsLoadingMore` L78-103);Modify `lib/transaction/presentation/pages/transactions_page.dart`(`_requestSummary` 及它的调用 L97、L130-137、L141-146、L163-172;`_monthOptions` L627-638;`_currentMonthLabel` L641-651;`_showMobileFilterSheet` L566-591;`MobileFilterSheet` L1896-2116;`MobileHeader` L2161-2350);Modify `lib/app/router.dart`(L302 的缺省筛选);`integration_test/ui_list_filter_test.dart`(L171-216 的月份下拉步骤)。Test:Modify `test/transaction/presentation/bloc/transaction_bloc_test.dart`、`transaction_bloc_list_query_test.dart`、`transaction_bloc_tag_filter_test.dart`、`transaction_bloc_infinite_scroll_test.dart`、`test/transaction/presentation/widgets/list_query_widgets_test.dart`、`tag_filter_widgets_test.dart`、`test/transaction/presentation/pages/transactions_page_test.dart`、`transactions_page_f49_filter_test.dart`;Create `test/transaction/presentation/bloc/transaction_bloc_range_test.dart`。

**Interfaces** — Consumes:任务 2(`withTotals`、`totals`、类型),任务 7(`TxnRangeButton`、`TxnRangeSections`)。Produces(任务 9、10 使用):

```dart
// filter_bar.dart
class TxnFilterState { /* month 换成 */ final TxnRange range;          // 缺省 TxnRange.allTime
  static const listPageDefault = TxnFilterState(range: TxnRange.preset(TxnRangePreset.thisMonth));   // 交易记录页自己的缺省
  bool sameSelection(TxnFilterState other);   // 范围、类型、账户、分类、标签、搜索词、排序逐项相同
}
class TxnFilterBar { const TxnFilterBar({super.key, required this.state, required this.onChanged,
  this.accountOptions = const [], this.categoryOptions = const [], this.resetState = const TxnFilterState()}); }   // 去掉 monthOptions
// transaction_state.dart
TransactionsLoaded、TransactionsLoadingMore:  final int totalCount; final TxnTotals? totals;
```

- 状态层:`_params` 的日期区间取 `filter.range.resolve(DateTime.now())`;类型一一对应(全部 → 不筛,收入 → `TxnFlavour.income`,支出 → `TxnFlavour.expense`,转账 → `TxnFlavour.transfer`)。只有 `_onLoad`(第一页)带 `withTotals: true`,把结果里的 `totalCount`、`totals` 放进状态;滚动加载与翻页不带,原样携带这两个值(FR-18)。`summaryScope` 删掉(交易记录页不再派发汇总事件之后没有调用方;grep 确认)。
- 筛选状态与缺省:`TxnFilterState` 的缺省范围是全部时间——账户详情页「近期交易」面板、路由层给别的页面建的 bloc 都沿用这个缺省,行为不变。交易记录页的缺省、重置的目标都是 `listPageDefault`;`TxnFilterBar` 的重置钮在 `!state.sameSelection(widget.resetState)` 时可点,点了回到 `TxnFilterState(range: resetState.range)`。
- 筛选行:「月份」下拉换成 `TxnRangeButton`;标签下拉不再自己隐藏(删掉 `TxnTagPicker` 里的自隐藏和筛选行上的那一道判断)。报表页在自己那一层照旧用 `tagFilterAvailable()` 判断,不受影响。
- 页面:删掉 `_requestSummary`、`_monthOptions`、`_currentMonthLabel`;汇总卡与手机汇总条的数字改取状态里的 `totals`(收入、支出、净额、日均四个数;汇总卡组件的标题和小字任务 9 再改);页头副标题这一步先写成「范围标签 · 共 N 笔」,N 暂取已加载的条数(任务 9 换成总数)。路由层 `/transactions` 的缺省筛选改成 `TxnFilterState.listPageDefault`(从侧栏进入、本次运行第一次打开 → 本月)。
- 手机页头(ADR-17):去掉「上一月 / 下一月」箭头与 `_shift`;那一行写「范围标签 · 共 N 笔」;汇总条三格标题是「收入」「支出」「净额」;展开区保留,行名从「日均支出」改成「日均」。
- 手机筛选抽屉:「月份」一段换成 `TxnRangeSections`(改的是抽屉里的草稿);重置把范围回到 `listPageDefault` 的范围;「应用」照旧。(2026-12-23 更正:抽屉里不再画这枚「应用」钮——照原型手机稿与设计 L10,选好日期范围直接进草稿,底部的「应用筛选」统一应用,见 code-ledger.md 的「收口」⑨)

**Tests**

```dart
// transaction_bloc_range_test.dart
test('范围换算成日期区间;类型一一对应(FR-1、FR-3)', () async {
  // (2026-12-23 更正:类型一一对应是 FR-3,原写 FR-16)
  // 捕获 list 收到的参数:范围是本月、类型是支出 → typeFilter == TxnFlavour.expense;dateFrom 是本月 1 日,dateTo 是本月月末
  // 收入 → income;转账 → transfer;全部 → null;范围是全部时间 → dateFrom、dateTo 都是 null
});
test('搜索词、分类、标签、排序照旧透传', () async { /* */ });
test('第一页带 withTotals;totalCount 与 totals 进状态(FR-7、FR-8)', () async { /* 替身返回 totalCount 120 与一份合计 → 状态里是这两个值 */ });
test('滚动加载不带 withTotals,totalCount 与 totals 原样携带(FR-18)', () async { /* */ });
test('默认事件的范围是全部时间(账户详情页面板、首页不受影响)', () async { /* const LoadTransactionsRequested() → 参数不带日期区间 */ });
// widget tests —— filter bar 与页面
testWidgets('范围是全部时间的缺省筛选:重置钮不可点;改了范围之后可点,点了回到 resetState', (t) async { /* */ });
testWidgets('绑定在线:标签下拉照常显示(FR-2)', (t) async { /* 改写 tag_filter_widgets_test.dart 里「boundRemote → 隐藏」那条 */ });
testWidgets('页面缺省:范围是本月(FR-11)', (t) async { /* 路由层建的 bloc 第一页参数是本月 */ });
testWidgets('手机页头:范围标签与笔数,没有「上一月」「下一月」(FR-23)', (t) async { /* 宽 390;find.byTooltip('上一月')、find.byTooltip('下一月') 都是 findsNothing */ });
testWidgets('手机筛选抽屉:三段范围,应用后上报(FR-23)', (t) async { /* tap(find.byTooltip('筛选'));抽屉里有「快捷范围」「选择月份」「自定义起止」;选「全部时间」→ 应用 → onFilterChanged 收到的范围是全部时间 */ });
```

`transactions_page_test.dart` 里两条手机用例:「prev/next 切月」删除;「month-bar 文本 + sum-card 三列 + 展开日均」按新文字改写(`find.text('收入')`、展开后 `find.text('日均')`)。

---

## Task 9 — 列表与桌面页头:按月分段、合计、空状态、页面名称

- [x] 提交:`feat(transaction): F81(9/12) 表现 — 按月分段、页头与汇总卡、空状态、页面名称`

**Files**:Modify `lib/transaction/presentation/pages/transactions_page.dart`(`_Header` L715-756、汇总卡调用 L541-546、`_ContentState.build` L341-429、`_groupByMonth` L660-682、`_MonthRow` L911-965、`_DayRow` L1070-1096、`_DayHeader` L1757-1781、`_ListFooter` L1002-1033、`_EmptyListHint` L1786-1813、`_MobileAppBar` L2119-2149);Modify `lib/transaction/presentation/widgets/summary_card.dart`;Modify `lib/app/widgets/app_shell.dart`(L69);Modify `integration_test/ui_record_form_test.dart`(L84)、`integration_test/ui_list_unify_test.dart`(L474)——两处地标断言改成「交易记录」。Test:Modify `test/transaction/presentation/pages/transactions_page_test.dart`、`test/app/widgets/app_shell_breadcrumb_test.dart`(L638-642、L688-695);Create `test/transaction/presentation/pages/transactions_page_grouping_test.dart`。

**Interfaces** — Consumes:任务 8 的状态字段,任务 1 的键函数。Produces:`SummaryCard` 加一个参数 `this.activeDays = 0`(日均下面的小字要用)。不新增其他对外接口。

- 页头:标题「交易记录」;副标题「范围标签 · 共 N 笔」,N 是 `totalCount`。
- 汇总卡:四张卡的数取 `totals`(收入、支出、净额、日均);标题「收入」「支出」「净额」「日均」;日均下面一行小字「净额 ÷ 有收支的天数(N 天)」,没有符合条件的交易时写「(0 天)」、四张都是 0.00;没有合计可显示时(加载中)沿用现在的占位。
- 列表,按日期排序时:把已加载的行按 `txnMonthKey(txnCalendarDay(t))` 分段,段内按 `txnDayKey` 分段;月节头的月份来自这一段,笔数与收支小计取 `totals.byMonth[键]`(取不到按 0),日表头的笔数取 `totals.countByDay[键]`。按金额排序时不分段,没有月节头和日表头。
- 文案逐字:月节头左边「2026 年 12 月」,右边依次是「8 笔」「收入 8,000.00」「支出 3,419.00」三段文字,中间用「·」隔开——金额与汇总卡同一个格式(把 `summary_card.dart` 里现成的 `_formatAmount` 提成公开的顶层函数,月节头也用它;页面的 `_formatCents` 带货币符号、不分节,不用在这里);手机宽度的月节头只写「2026 年 12 月 · 8 笔」;桌面日表头「12 月 10 日 · 周四 · 2 笔」,手机「12 月 10 日 · 2 笔」;页脚没有更多时「已全部加载 · 共 120 笔」,还有更多时「已显示 50 笔 · 共 120 笔」。
- 月节头的样子照原型:全宽的强调色淡底色带,月份加粗,不吸附。
- 空状态(`totalCount` 是 0):图标、标题「范围标签还没有交易」、说明「可以换一个时间范围,或者直接看全部」、一枚描边钮「查看全部时间」——点了把范围换成全部时间,其余筛选不变。范围已经是全部时间时不显示这枚钮(显示了也是空操作)。
- 页面名称三处都是「交易记录」:`_Header` 的标题、`_MobileAppBar` 的标题、`app_shell.dart` 里这个分支的 `page`。

**Tests**(`transactions_page_grouping_test.dart` 用状态替身直接给 `TransactionsLoaded`,照该页现有测试的挂法):

```dart
testWidgets('1440×900、默认筛选:不滚动就能看到本月这一节,节上写着月份、笔数、收支小计(FR-5)', (t) async { /* 12 月 8 笔;月节头的底边在 900 以内 */ });
testWidgets('跨两个月:11 月一节在前、10 月一节在后;日表头写着日期和当天笔数(FR-5)', (t) async { /* 10 月 3 笔、11 月 2 笔;find.text('2026 年 11 月') 在 find.text('2026 年 10 月') 上方 */ });
testWidgets('月小计的数字;还款不计入(FR-5)', (t) async { /* 10 月是支出 100.00、120.00 与收入 8,000.00 → find.text('3 笔')、find.text('收入 8,000.00')、find.text('支出 220.00');另一个只有 2,000.00 还款的月份 → 「1 笔」「收入 0.00」「支出 0.00」 */ });
testWidgets('日期升序:仍按月分段,最早的月份在最上面(FR-5)', (t) async { /* */ });
testWidgets('按金额排序:没有月节头和日表头(FR-6)', (t) async { /* find.text('2026 年 11 月')、find.textContaining('笔') 的节头都是 findsNothing */ });
testWidgets('某月 60 笔只加载了 50:月节头写着整月的数(FR-5、FR-7)', (t) async { /* byMonth 给 60 */ });
testWidgets('页头笔数是总数;页脚(FR-7、FR-18)', (t) async { /* 120 笔、50 行:「… · 共 120 笔」;「已显示 50 笔 · 共 120 笔」;加载完是「已全部加载 · 共 120 笔」;没有上一页、下一页、页码一类的控件 */ });
testWidgets('筛选之后:页头是筛选后的总数(FR-7)', (t) async { /* totalCount 73 → 「… · 共 73 笔」 */ });
testWidgets('全部时间:页头是全部笔数,按月分段,最早的月份在最后(FR-16)', (t) async { /* */ });
testWidgets('汇总卡取合计;日均的小字(FR-8、FR-9、FR-10)', (t) async { /* find.text('收入') 等四个标题,都不带「本月」;find.text('净额 ÷ 有收支的天数(5 天)') */ });
testWidgets('没有符合条件的交易:页头 0 笔、四张 0.00、空状态(FR-7、FR-13)', (t) async { /* find.text('2026 年 10 月还没有交易');tap「查看全部时间」→ onFilterChanged 收到的范围是全部时间,其余筛选不变 */ });
testWidgets('范围已是全部时间:空状态没有「查看全部时间」', (t) async { /* */ });
testWidgets('页面名称:桌面页头与手机顶栏都是「交易记录」(FR-24)', (t) async { /* find.text('交易记录');find.text('交易管理') 是 findsNothing */ });
// app_shell_breadcrumb_test.dart
testWidgets('从账户详情页进入交易记录页:面包屑是「财务 › 交易记录」(FR-24)', (t) async { /* crumbOf('交易记录') findsOneWidget;crumbOf('交易管理') findsNothing */ });
```

`transactions_page_test.dart` 里「grouped by day with date headers」按新的日表头文字改写。

---

## Task 10 — 入口意图与文案

- [x] 提交:`feat(app): F81(10/12) 表现 — 入口意图与文案`

**Files**:Create `lib/transaction/presentation/txn_entry_intent.dart`;Modify `lib/app/router.dart`(L288-321)、`lib/transaction/presentation/pages/transactions_page.dart`(`TransactionsPage` L48-76 加参数;`_TransactionsViewState` L88-232 加 `didUpdateWidget`)、`lib/auth/presentation/pages/home_page.dart`(L1276-1278)、`lib/account/presentation/pages/account_detail_page.dart`(L1807-1818)、`lib/tag/presentation/pages/tag_page.dart`(L173-186)。Test:Modify `test/app/router_test.dart`(L1059-1087)、`test/app/widgets/app_shell_breadcrumb_test.dart`、`test/auth/presentation/pages/home_page_test.dart`、`test/account/presentation/pages/account_detail_page_test.dart`、`test/tag/presentation/pages/tag_page_test.dart`;Create `test/app/txn_entry_intent_test.dart`。

**Interfaces** — Consumes:任务 8 的 `TxnFilterState.listPageDefault`。Produces:

```dart
// txn_entry_intent.dart
enum TxnEntryKind { resetThisMonth, account, tag }
class TxnEntryIntent { final TxnEntryKind kind; final String? accountId; final String? tagId; final int nonce; }
const txnEntryKey = 'entry'; const txnNonceKey = 'nonce';
const txnEntryResetThisMonth = 'resetThisMonth'; const txnEntryAccount = 'account';
Map<String, Object?> txnEntryResetThisMonthExtra();           // {'entry': 'resetThisMonth', 'nonce': 新序号}
Map<String, Object?> txnEntryForAccountExtra(String accountId);   // {'entry': 'account', 'accountId': id, 'nonce': 新序号}
```

「entry」「nonce」的取值与两个构造函数只在这个文件里;新序号是文件里的一个自增计数。路由层把它们翻译成 `TxnEntryIntent`(ADR-9):

| `extra` | 意图 | 进入后的筛选 |
|---|---|---|
| 没有 `extra` | 没有意图 | `listPageDefault`(本月);页面已经挂载时不动 |
| `txnEntryResetThisMonthExtra()` | resetThisMonth | `listPageDefault`(本月,去掉其余筛选) |
| `txnEntryForAccountExtra(id)` | account | `TxnFilterState(accountId: id, range: 本月)` |
| `{'tagId': id}`(标签页,照旧 `push`) | tag | `TxnFilterState(tagId: id)`(范围全部时间) |

- 页面多一个参数 `this.entryIntent`。`initState` 记下它的序号;`didUpdateWidget` 里意图不为空、序号与上次应用过的不同,就记下新序号并派发 `LoadTransactionsRequested(filter: 该意图对应的筛选, pageSize: TransactionsPage.listPageSize)`。窗口缩放、主题切换这类上层重建送来的是同一个序号,不动。
- 文案:首页「近期交易」面板的入口是「查看本月交易」,`context.go('/transactions', extra: txnEntryResetThisMonthExtra())`;账户详情页是「查看本账户本月交易」,`context.go('/transactions', extra: txnEntryForAccountExtra(widget.id))`。标签页的入口不再按 `tagFilterAvailable()` 隐藏。
- `router.dart` 里「调用方须 push——go 复用 IndexedStack 已建分支会忽略 extra」那条注释改成实际情况(go 到已存在的分支时构建函数重跑,新参数经 `didUpdateWidget` 送达)。

**Tests**

```dart
// txn_entry_intent_test.dart —— 真路由 + 真壳,仓库用替身
testWidgets('侧栏进入:范围是本月;切走再切回保留改过的范围(FR-11、FR-12)', (t) async { /* 把范围改成全部时间 → 去别的页 → 点侧栏「交易记录」→ 仍是全部时间 */ });
testWidgets('首页入口:文案「查看本月交易」;之前改过范围,点进去是本月(FR-13)', (t) async { /* */ });
testWidgets('首页入口连点两次,每次都重置(FR-13)', (t) async { /* */ });
testWidgets('账户详情页入口:文案「查看本账户本月交易」;之前打开过并选了别的账户和范围,点进去是该账户加本月(FR-14)', (t) async { /* */ });
testWidgets('上层重建(同一个意图又送了一遍):筛选不变', (t) async { /* 触发一次上层 rebuild */ });
testWidgets('标签页入口:该标签加全部时间(FR-15);绑定在线时也能点(FR-2)', (t) async { /* 改写 router_test.dart 那条:captured.filter.tagId == 'tag-1',range == TxnRange.allTime */ });
```

---

## Task 11 — 行上的右键:选区菜单与「复制交易」

- [x] 提交:`feat(transaction): F81(11/12) 表现 — 行右键的选区菜单与复制交易`

**Files**:Modify `packages/design_kit/lib/src/context_menu_region.dart`(L24-96);Create `lib/transaction/presentation/widgets/txn_selection_menu.dart`;Modify `lib/transaction/presentation/pages/transactions_page.dart`(`_TxTableRow.build` L1172-1190)。Test:Modify `test/core/widgets/context_menu_region_test.dart`;Create `test/transaction/presentation/pages/transactions_page_row_menu_test.dart`。

**Interfaces** — Produces:

```dart
// design_kit
class ContextMenuRegion { const ContextMenuRegion({super.key, required this.child, required this.items, this.itemsOverrideFor});
  final List<MenuItemData>? Function(Offset globalPosition)? itemsOverrideFor; }
// app
List<MenuItemData>? txnSelectionMenuItemsAt({required BuildContext rowContext, required Offset globalPosition})
```

- `ContextMenuRegion`:右键落下时先调 `itemsOverrideFor`;返回非空列表就弹这一组,返回 null 或空列表就弹 `items`;不传时走现在的代码路径,行为不变。
- `txnSelectionMenuItemsAt` 只用框架的公开接口,三条同时成立才返回「复制」「全选」两项,否则返回 null:
  1. 从 `rowContext` 向上找到 `SelectableRegionState`(`context.findAncestorStateOfType<SelectableRegionState>()`);它的 `contextMenuButtonItems` 里没有「复制」→ null(没有选区)。
  2. 落点在选区起止点围成的范围里:`selectionEndpoints` 是相对选区组件的本地坐标、取在字的底边,用选区组件的 `RenderBox.localToGlobal` 换算到窗口坐标,向上各扩一个字高(`startGlyphHeight`、`endGlyphHeight`)。
  3. 落点做一次命中测试,路径里有文字段落(`RenderParagraph`)。
- 两个动作从行内的上下文调:复制执行 `Actions.maybeInvoke(rowContext, CopySelectionTextIntent.copy)`;全选执行 `Actions.maybeInvoke(rowContext, const SelectAllTextIntent(SelectionChangedCause.toolbar))`。
- 行菜单四项,自上而下:编辑、复制交易、复制备注、删除。原有的三项行为不变;「复制交易」是 `context.push('/transactions/new', extra: txn)`。

**Tests**(拖选照 `transactions_page_test.dart` 现有的拖选用例做):

```dart
// context_menu_region_test.dart
testWidgets('itemsOverrideFor 返回非空:弹这一组;返回 null 或空:弹 items;不传:行为不变', (t) async { /* */ });
// transactions_page_row_menu_test.dart
testWidgets('没有选中:行菜单四项,顺序是编辑、复制交易、复制备注、删除(FR-20、FR-21)', (t) async { /* */ });
testWidgets('拖选后右键点在选中的文字上:弹「复制」「全选」;点「复制」后剪贴板是选中的文字(FR-21)', (t) async { /* 拖选描述里的「午餐」两个字 */ });
testWidgets('选中一段后右键同一行的别的字:行菜单', (t) async { /* */ });
testWidgets('跨多行选区,右键中间行的文字:选区菜单', (t) async { /* */ });
testWidgets('点「全选」:整页文字被选中', (t) async { /* */ });
testWidgets('拖选后按 Ctrl+C:剪贴板是选中的文字;搜索框里按 Ctrl+V 出现这段文字(FR-22)', (t) async { /* */ });
testWidgets('「复制交易」:带着这一笔打开新建表单(FR-19)', (t) async { /* 断言 push 到 /transactions/new、extra 是这一笔;保存与取消由 transaction_form_page_test.dart 的复制用例证明 */ });
```

---

## Task 12 — 质量门与验收核对

- [x] 提交:`test(client): F81(12/12) 质量门与验收核对`(只在端到端需要改动时才有提交)

**Files**:Modify `integration_test/` 下因本票改动而失真的步骤(已在任务 8、9 改过的两处地标与月份下拉,这里只跑)。不动生产代码;发现问题回到对应的任务修。

1. 全量 `flutter test`:3696 过 / 1 跳过 / 3 条存量失败,不新增失败。跑完核对没有残留的 `flutter_tester.exe` 孤儿进程(有就按进程树杀,不碰 `yucai_client.exe`)。
2. `flutter analyze`:409 info + 39 warning + 20 error,三级分别不升,三级之和等于尾行的问题总数。
3. `packages/design_kit` 里 `flutter test` 全绿,不少于 21 条。
4. `git diff main -- yucai/server` 为空;`git diff main -- yucai/client/lib/core/localdb/app_database.dart yucai/client/lib/core/localdb/app_database.g.dart yucai/client/lib/transaction/data/transaction_remote_ds.dart` 为空。
5. 真壳端到端,逐个文件跑(先确认用户的开发版应用没在运行):`app_pages_test`、`full_audit_test`、`ui_list_unify_test`、`ui_list_filter_test`、`ui_record_form_test`、`ui_copy_tz_test`、`ui_tag_page_test`、`text_selection_drag_e2e_test`、`link_tag_report_test`、`link_bind_merge_e2e_test`、`link_offline_sync_e2e_test`。另走两条真壳路径并截图:「拖选 → 右键 → 复制 → 粘贴到搜索框」「行上右键 → 复制交易 → 保存」。
6. NFR-3:抄下任务 2 那条测试打印的九个耗时。(2026-12-23 更正:九个耗时是数据层查询的,不是整页的,见任务 2 那条测试下的注明。)
7. NFR-2:收口时照 F76、F79 的先例做——备份真库、启动开发版应用、核对交易笔数与金额合计不变(合并后的步骤,不在本任务里)。(2026-12-23 更正:这一步只比笔数与金额合计,规格 NFR-2 的场景要的是数量、金额、日期三项、在用户库的副本上比;副本上的核对 2026-12-13 已经做过——新构建启动一次,33 张表逐表比行数和整表哈希,见 code-ledger.md 的「收口」;真库上的这一步是合并后的抽查。)
8. 「绑定态验收在库的副本上做通」要用户的登录与服务端,由用户在合并前手动做(收口步骤)。本任务只备好:库副本三件套(`yucai.db`、`-wal`、`-shm`)、`YUCAI_DB_FILE` 指向副本的启动命令、五步清单(登录、记一笔、改这一笔、删这一笔、按标签筛选)。

**逐场景核对**——spec 的 70 个场景各走一遍,完成消息里一行一条(跑了什么、看到什么):

| 需求 | 场景 | 证明它的测试 |
|---|---|---|
| FR-1 | 绑定在线时搜索 | 任务 3「三种路由都读本机」+ 任务 8「搜索词、分类、标签、排序照旧透传」+ 任务 2 现有的「描述搜索」组 |
| FR-1 | 绑定在线时改排序 | 任务 3「三种路由都读本机」+ 任务 2 现有的「排序四态」组 |
| FR-1 | 绑定在线时选分类 | 任务 3「三种路由都读本机」+ 任务 2 现有的「分类过滤」组 |
| FR-1 | 绑定在线时默认顺序与日期一致 | 任务 3「三种路由都读本机」+ 任务 2 现有的「默认序不变」组 |
| FR-1 | 还没上传的交易也看得到 | 任务 3「待上传的行也在本机查询结果里」 |
| FR-2 | 绑定在线时标签下拉 | 任务 8「绑定在线:标签下拉照常显示」+ 任务 2 现有的「list tagId 过滤」组 |
| FR-2 | 镜像重建之后标签还在 | 任务 4「交易模块重建之后,已同步交易的标签关联还在」 |
| FR-2 | 绑定在线时标签页的入口 | 任务 10「标签页入口:该标签加全部时间;绑定在线时也能点」 |
| FR-3 | 选支出 | 任务 2「选支出、收入、转账、全部」 |
| FR-3 | 选收入 | 任务 2「选支出、收入、转账、全部」 |
| FR-3 | 选转账 | 任务 2「选支出、收入、转账、全部」 |
| FR-3 | 还款不属于任何一段 | 任务 2「还款不属于任何一段」 |
| FR-3 | 选全部 | 任务 2「选支出、收入、转账、全部」 |
| FR-3 | 结果与行的类型标识一致 | 任务 2「与行显示的判断出自同一个函数」 |
| FR-4 | 月末最后一天不漏 | 任务 2「月末最后一天不漏」 |
| FR-4 | 自定义区间的最后一天 | 任务 2「自定义区间的第一天与最后一天」 |
| FR-4 | 结束日是今天 | 任务 2「结束日是今天、起始日当天凌晨」 |
| FR-4 | 起始日当天凌晨 | 任务 2「结束日是今天、起始日当天凌晨」 |
| FR-5 | 桌面窗口里不滚动就能看到本月的分组 | 任务 9「1440×900、默认筛选」 |
| FR-5 | 跨越两个月 | 任务 9「跨两个月」 |
| FR-5 | 月小计的数字 | 任务 9「月小计的数字;还款不计入」 |
| FR-5 | 还款不计入月小计 | 任务 9「月小计的数字;还款不计入」+ 任务 2「合计与 summary() 逐位相同;月小计」 |
| FR-5 | 日期升序仍然分组 | 任务 9「日期升序」 |
| FR-6 | 金额降序 | 任务 9「按金额排序」 |
| FR-7 | 符合条件的超过一页 | 任务 9「页头笔数是总数;页脚」 |
| FR-7 | 筛选之后 | 任务 9「筛选之后:页头是筛选后的总数」 |
| FR-7 | 没有符合条件的交易 | 任务 9「没有符合条件的交易」 |
| FR-8 | 跟随区间 | 任务 2「合计与 summary() 逐位相同;月小计」+ 任务 9「汇总卡取合计」 |
| FR-8 | 跟随搜索 | 任务 2「合计跟随搜索词与类型」 |
| FR-8 | 选转账时三张卡都是零 | 任务 2「合计跟随搜索词与类型」 |
| FR-8 | 不只算已加载的那几页 | 任务 2「合计覆盖全部符合条件的交易,不止当前页」+ 任务 8「滚动加载不带 withTotals」 |
| FR-8 | 还款不计入 | 任务 2「合计与 summary() 逐位相同;月小计」 |
| FR-9 | 选了往月 | 任务 9「汇总卡取合计」(标题不带「本月」) |
| FR-10 | 只按有收支的天数除 | 任务 2「日均只按有收支的天数除;转账的日子不算」 |
| FR-10 | 只有转账的日子不算 | 任务 2「日均只按有收支的天数除;转账的日子不算」 |
| FR-10 | 没有交易 | 任务 2「没有符合条件的交易:全 0」 |
| FR-10 | 卡片上写明算法 | 任务 9「汇总卡取合计」 |
| FR-11 | 第一次进入 | 任务 8「页面缺省:范围是本月」 |
| FR-12 | 切走再切回 | 任务 10「侧栏进入」 |
| FR-13 | 之前改过范围 | 任务 10「首页入口」 |
| FR-13 | 入口文案 | 任务 10「首页入口」「账户详情页入口」 |
| FR-13 | 本月还没有交易 | 任务 9「没有符合条件的交易」(空状态带「查看全部时间」) |
| FR-14 | 第一次进入 | 任务 10「账户详情页入口」 |
| FR-14 | 之前打开过交易记录页 | 任务 10「账户详情页入口」 |
| FR-15 | 进入后显示该标签的全部交易 | 任务 10「标签页入口」 |
| FR-16 | 自定义起止日期 | 任务 1「某年某月;自定义起止」+ 任务 7 |
| FR-16 | 选一个月 | 任务 1「某年某月;自定义起止」+ 任务 7「点月份格」 |
| FR-16 | 一次看全部 | 任务 1「快捷项换算成闭区间」+ 任务 9「全部时间」 |
| FR-16 | 和其他筛选一起用 | 任务 2「区间、类型、搜索词一起用」+ 任务 8「搜索词、分类、标签、排序照旧透传」 |
| FR-16 | 起止是同一天 | 任务 1「某年某月;自定义起止」 |
| FR-17 | 起止选反了 | 任务 1「某年某月;自定义起止」+ 任务 7「起止选反」 |
| FR-18 | 分批加载 | 任务 8「滚动加载不带 withTotals」+ 现有的 `transaction_bloc_infinite_scroll_test.dart` |
| FR-18 | 没有页码控件 | 任务 9「页头笔数是总数;页脚」 |
| FR-19 | 打开表单 | 任务 11「复制交易:带着这一笔打开新建表单」 |
| FR-19 | 保存 | 现有的 `transaction_form_page_test.dart` 复制用例 |
| FR-19 | 取消 | 现有的 `transaction_form_page_test.dart` 复制用例 |
| FR-20 | 右键菜单的四项 | 任务 11「没有选中:行菜单四项」 |
| FR-21 | 选中后右键复制 | 任务 11「拖选后右键点在选中的文字上」 |
| FR-21 | 没有选中时右键 | 任务 11「没有选中:行菜单四项」 |
| FR-22 | Ctrl+C | 任务 11「拖选后按 Ctrl+C」 |
| FR-22 | 粘贴到搜索框 | 任务 11「拖选后按 Ctrl+C」 |
| FR-23 | 窄窗口 | 任务 8「手机筛选抽屉」 |
| FR-23 | 手机页头 | 任务 8「手机页头」 |
| FR-24 | 桌面页头 | 任务 9「页面名称」 |
| FR-24 | 手机顶栏 | 任务 9「页面名称」 |
| FR-24 | 面包屑 | 任务 9「从账户详情页进入交易记录页:面包屑是「财务 › 交易记录」」 |
| NFR-1 | 质量门核对 | 本任务第 1 至 5 步的实测输出 |
| NFR-1 | 绑定态验收在库的副本上做通 | 用户在合并前手动做(收口步骤,见第 8 步) |
| NFR-2 | 升级前后对照 | 任务 5「回填只动目标行」+ 本任务第 4 步 + 用户库副本上的升级核对(2026-12-13 已做)+ 收口时真库上的抽查(2026-12-23 更正:规格场景比的是数量、金额、日期三项,副本上做过了;真库那一步只比笔数与金额合计) |
| NFR-3 | 一万笔交易 | 任务 2「NFR-3」+ 本任务第 6 步 |
