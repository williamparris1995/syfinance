# F81 交易记录列表交互补齐 — 调研与取证

调研日期:2026-12-11。证据规则:仅收录第一方来源(官方帮助中心、官方文档、官方手册、开源项目源码),每条附来源 URL、页面标题、章节与原文引用;无法溯源到第一方来源的结论标「未证实」。本文只报告事实,不做设计建议。

结构:第一至五节与第六、七节回答立项时的问题(区间筛选、汇总数字、月份分组、手机端,以及 Firefly III 和其余产品的排序筛选做法);第八节是范围扩大后的取证(绑定在线模式下各交互的真实行为、类型分段失真、月末漏单、文本复制粘贴实测);第九节是交易表格里复制、粘贴的常见做法。

本次实际核到第一方来源的产品:YNAB、Actual Budget(文档+源码)、Firefly III(文档+源码+issue)、Fava(beancount,文档+源码)、GnuCash(官方手册)、KMyMoney(官方手册,docs.kde.org + KDE/kmymoney 源码)、Wallet by BudgetBakers(官方帮助中心)、Money Lover(官方 Zendesk 帮助中心)、Money Manager by Realbyte(官方帮助中心)、钱迹(官方用户指南 docs.qianjiapp.com)。

**与团队预设不同的重要事实(先行报告)**: surveyed 的两款产品明确把默认范围设为「本月」而非「全部时间」——Firefly III 的视图范围偏好默认值为 `'1M'`(`Preferences::get('viewRange', '1M')`,见下文源码引用);钱迹「首页账单按【月】加载」且统计、预算、报表均跟随该月与自定义起始日。此外多款产品(KMyMoney、YNAB、Actual 桌面端)的交易列表本身不做按月分组,只是按日期排序的平铺列表。

---

## 一、区间筛选的形态(问题 a)

- **结论**:Firefly III 同时提供「预设视图范围 + 自定义起止日」两套入口。预设是一个全局偏好(1D/1W/1M/3M/6M/1Y 六档,另有 last7/last30/last90/last365、YTD/QTD/MTD 等衍生值),默认 `'1M'`(本月);页面顶部的日期下拉另有 Today、最近 7 天、最近 30 天、MTD、YTD 等快捷项,并配有自定义日历起止日。
  / **来源**:[firefly-iii/firefly-iii `config/firefly.php`](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/config/firefly.php#L257) — `valid_view_ranges`;[`app/Support/Navigation.php`](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/app/Support/Navigation.php#L425-L441) — `getViewRange()`;[`resources/assets/v3/js/support/get-viewrange.js`](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/resources/assets/v3/js/support/get-viewrange.js) — `getViewRange()` 的 switch 分支;[`resources/assets/v3/js/pages/shared/dates.js`](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/resources/assets/v3/js/pages/shared/dates.js) — 顶部日期下拉的初始化。
  / **原文**:`'valid_view_ranges' => ['1D', '1W', '1M', '3M', '6M', '1Y'],`;`$range = Preferences::get('viewRange', '1M')->data ?? '1M';`;`case "last365": / case "last90": / case "last30": / case "last7": / case "YTD": / case "QTD": / case "MTD": / case "1D": / case "1W": / case "1M": / case "3M": / case "6M": / case "1Y":`;dates.js 中下拉含 `daterange-today`、`daterange-7d`、`daterange-30d`、`daterange-mtd`、`daterange-ytd` 等预设元素,并有 `customDateRangeCalendar` 与 `customStart`/`customEnd` 字段。
  / **对 F81 的意义**:涉及问题 (a)——预设区间与自定义起止日可以并存,且预设默认值可以不是「全部时间」。

- **结论**:Firefly III 的预设范围不是纯「相对今天」的,而是锚定当前页面正在查看的区间;官方 issue 记录了这一行为并已修复为按当前月计算。
  / **来源**:[Issue #12851 "Date selector Month to Date start date inaccurate month selection"](https://github.com/firefly-iii/firefly-iii/issues/12851) — 报告者描述与维护者确认。
  / **原文**:报告者写明选择 Month to Date 时「performs start date selection based on the start date of the month already in view and not based on the current month」;维护者 JC5 回复「Nice find, should be fixed in the next release!」并关闭为 completed。
  / **对 F81 的意义**:涉及问题 (a)——预设区间与「正在浏览的月份/区间」之间的耦合是一个真实存在、需要明确规则的交互点。

- **结论**:Firefly III 更换视图范围偏好时会把会话里已设置的自定义起止日清掉;自定义起止日是叠加在偏好之上的会话状态。
  / **来源**:[firefly-iii/firefly-iii `app/Http/Controllers/PreferencesController.php`](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/app/Http/Controllers/PreferencesController.php#L271-L276) — 保存偏好后的处理。
  / **原文**:`Preferences::set('viewRange', $request->input('viewRange'));` 之后 `session()->forget('start'); session()->forget('end'); session()->forget('range');`
  / **对 F81 的意义**:涉及问题 (a)——预设与自定义起止日的优先级关系在实现上是「自定义覆盖预设、切预设即清自定义」。

- **结论**:Actual Budget 的日期筛选是查询条件,支持 is between 起止日,两端日期均含;筛选条件可以命名保存复用。
  / **来源**:[Filtering Transactions | Actual Budget](https://actualbudget.org/docs/transactions/filters) — 官方文档 Transactions 章节。
  / **原文**:「Select is between instead and enter a start and an end date」;「Both dates you enter are included in the results. The Amount filter offers is between too.」;保存方式:「Save by clicking the "Unsaved filter" dropdown above the table and choosing "Save new filter," then name it and click "Add."」
  / **对 F81 的意义**:涉及问题 (a)——区间作为「筛选条件之一」而非页面整体状态,是另一种形态;且区间条件可保存为命名筛选。

- **结论**:YNAB 网页版在账户 register 的 View 菜单里提供时间范围限制,配图说明含「timeframe buttons, date range menus」;日期搜索条件(before/after/on)仅网页版提供。
  / **来源**:[Searching, Sorting, and Filtering Transactions in YNAB](https://support.ynab.com/en_us/searching-transactions-a-guide-r1gxyQryj) — 章节 "Search Criteria" 与 "How to Filter Transactions"。
  / **原文**:「(web app only) Dates: Search Before/After/On a particular date, using the date format set in your Plan Settings」;「From here, you can filter out reconciled transactions, elect to show the Running Balance, Flags, and Images. You can also limit the view to specific timeframes.」;配图 alt 文本:「View menu has timeframe buttons, date range menus, and checkboxes to show reconciled transactions, running balance, flags, and photos」。
  / **对 F81 的意义**:涉及问题 (a)——YNAB 把时间范围放在视图(View)选项里,与显示选项(是否显示 running balance 等)同层,而不是与搜索条件并列;文中未逐条列出预设项(见「五、未能证实的点」)。

- **结论**:KMyMoney 的交易搜索对话框有独立的 Date 条目页,提供「Range」下拉一次性设定 From/To,两者也可单独修改。
  / **来源**:[Searching for transactions — KMyMoney handbook (details.search.html)](https://docs.kde.org/trunk_kf6/en/kmymoney/kmymoney/details.search.html) — 章节 "Date"(源文件 `doc/details-search.docbook`,固定链接 [KDE/kmymoney `doc/details-search.docbook`](https://github.com/KDE/kmymoney/blob/a6f30f9ca87fece937c88e9a60b50f6511c3c5777/doc/details-search.docbook))。
  / **原文**:「This tab allows you to specify which dates should be searched. The date refers to the post date of the transaction.」「The "Range" dropdown provides a convenient way to set the From and To date controls. The From and To controls can be manipulated individually.」
  / **对 F81 的意义**:涉及问题 (a)——「预设 Range 下拉 + 可单独改的 From/To」是桌面财务软件的一种常见组合。

- **结论**:GnuCash 的查找对话框用 Date Posted 的比较条件(is before / is before or on / is on / is after / is on or after 等)构造日期过滤,需要组合两个条件才能形成区间。
  / **来源**:[8.1. Find Dialogs — GnuCash Manual (v5)](https://www.gnucash.org/docs/v5/C/gnucash-manual/tool-find.html) — 章节 8.1.1.1 "Explanations of the Criteria"。
  / **原文**:条件比较项原文逐字为 `is before`、`is before or on`、`is on`、`is after`、`is on or after`(作用于 "Date Posted" 字段;手册另注明「The Description, Number, Notes, and Date Posted fields belong to the transaction」)。
  / **对 F81 的意义**:涉及问题 (a)——完全没有预设区间、只有单边比较条件是最保守的形态。

- **结论**:Fava 的「时间筛选」是一个文本查询语法:可写单点(`2015`、`2012-Q1`、`2010-10`、`2016-W12`、`2015-06-12`)、区间(`2010 - 2012-10`)与相对表达式(`year - day`、`year-1 - year`、`month-10`),不是预设按钮列表。
  / **来源**:[Help — Filtering entries(Fava 官方帮助页,基于示例账本的运行实例)](https://fava.pythonanywhere.com/example-beancount-file/help/filters) — 章节 "Time";同一帮助文本的源文件:[beancount/fava `src/fava/help/filters.md`](https://github.com/beancount/fava/blob/bcf44b202dfcd693c2783dec69d02a626a46f67f/src/fava/help/filters.md)。
  / **原文**:「Filter entries by their date. You can specify dates and intervals like years, quarters, months, weeks, and days (for example `2015`, `2012-Q1`, `2010-10`, `2016-W12`, or `2015-06-12`). You can specify a range of dates like `2010 - 2012-10` which will display all entries between the start of 2010 and the end of October 2012.」「To refer to dates relative to the current day, you can use the variables `year`, `quarter`, `month`, `week`, and `day`. … you can write `year - day` for all entries in the current year up to today, or `year-1 - year` for all entries of the last and current year.」
  / **对 F81 的意义**:涉及问题 (a)——区间输入也可以统一成「能表达单月、单年、区间和相对式」的单一语法。

- **结论**:Wallet by BudgetBakers 的 Records 页面通过上滑呼出筛选面板,其中日期是一个可左右滑动的「date range bar」,也可以自定义日期范围。
  / **来源**:[Working with Filters – Wallet Help Center](https://support.budgetbakers.com/hc/en-us/articles/7076754432146-Working-with-Filters) — 章节 "Date range bar"(Features 分类,2026-09-08 更新)。
  / **原文**:「you have the flexibility to scroll the date range bar left or right, allowing you to explore various dates or customize the date range according to your preferences.」
  / **对 F81 的意义**:涉及问题 (a)(d)——移动端用滑动式月份条而非下拉预设。

- **结论**:钱迹首页列表按「月」加载,顶部有月份切换入口;并支持「自定义起始日」重新定义月份边界,且统计、预算、报表一并跟随。
  / **来源**:[自定义起始日 · 钱迹用户指南](https://docs.qianjiapp.com/home/custom_month_start.html);[主界面 · 钱迹用户指南](https://docs.qianjiapp.com/home)。
  / **原文**:「目前钱迹的首页,账单是按照【月】来加载的」「调整之后,首页账单将以新调整的日期范围加载,比如起始日改为每月的10号」「11.10~12.09 则算作 11 月的账单周期」「同理,统计、预算、报表等也会以新的起始日为准。」;操作入口:「在钱迹首页,点击顶部的月份切换入口,进入月份切换页面,再点击【自定义起始日】」。
  / **对 F81 的意义**:涉及问题 (a)(b)——中文个人记账产品的常规做法是「月份导航 + 可配置的月起算日」,区间筛选被月切换吸收。

- **结论**:Money Manager(Realbyte)不提供任意起止日,而是「周期设置」:按月或按周展示,且月的起始日可配置。
  / **来源**:[How to change period display – Money Manager Help Center](https://help.realbyteapps.com/hc/en-us/articles/360042989454-How-to-change-period-display);[How to customize monthly & weekly period – Money Manager Help Center](https://help.realbyteapps.com/hc/en-us/articles/360046346554-How-to-customize-monthly-weekly-period)。
  / **原文**:周期设置路径「More > Transaction Settings > Period Settings > Monthly / Weekly」,效果「In the Trans. tab, the amounts differ depending on the setting.」;自定义周期「You can configure the beginning of each calendar month and week.」「More > Configuration > Monthly Start Date」→「Type in the starting date of every month.」
  / **对 F81 的意义**:涉及问题 (a)——移动端也有产品只做「月/周」粒度而不做任意区间。

## 二、页头与汇总数字是否跟随区间、日均怎么算(问题 b)

- **结论**:Actual Budget 在账户页对筛选结果给出「filtered balance」,与账户余额并列显示在页首;没有文档化的记录条数统计。
  / **来源**:[Filtering Transactions | Actual Budget](https://actualbudget.org/docs/transactions/filters) — 章节 "Balance"。
  / **原文**:「This is shown as the filtered balance, next to the account balance at the top of the page.」另,勾选交易时「a revised total appears」。
  / **对 F81 的意义**:涉及问题 (b)——汇总随筛选变化,但展示的是余额/合计而不是笔数。

- **结论**:YNAB 的做法是「选中即汇总」:搜索出结果后全选,总额显示在 register 右上角;页头本身没有文档化的区间内笔数或合计。
  / **来源**:[Searching, Sorting, and Filtering Transactions in YNAB](https://support.ynab.com/en_us/searching-transactions-a-guide-r1gxyQryj) — 章节 "Selected Totals"。
  / **原文**:「select them all by clicking the checkbox at the far left of the account register header. That will select all transactions in the list, and the selected total will appear in the top right hand corner of the register.」
  / **对 F81 的意义**:涉及问题 (b)——另一种取舍:页头不随区间变化,汇总靠用户主动选中。

- **结论**:Firefly III 的视图范围是全局状态,作用于当前页面(包括交易列表页);更换预设会清空自定义起止日;日期选择器应重载当前页面而不是跳回首页(由官方 issue 标题可证这一预期行为)。
  / **来源**:[firefly-iii/firefly-iii `app/Http/Controllers/PreferencesController.php`](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/app/Http/Controllers/PreferencesController.php#L271-L276);[Issue #12951 "Date range selector redirects to home, instead of reloading current page"](https://github.com/firefly-iii/firefly-iii/issues/12951);[Issue #12851](https://github.com/firefly-iii/firefly-iii/issues/12851)。
  / **原文**:`session()->forget('start'); session()->forget('end'); session()->forget('range');`;issue 标题原文:「Date range selector redirects to home, instead of reloading current page」(即预期是重载当前页面)。
  / **对 F81 的意义**:涉及问题 (b)——「页头区间 → 全页数据跟随」是 Firefly III 的既有模型;文档未描述页头笔数统计。

- **结论**:钱迹首页的汇总数字(月收入/月支出/本月结余)与「当前月份」的列表绑定,而不是全部记录;月边界可被自定义起始日改变。
  / **来源**:[主界面 · 钱迹用户指南](https://docs.qianjiapp.com/home);[自定义起始日 · 钱迹用户指南](https://docs.qianjiapp.com/home/custom_month_start.html)。
  / **原文**:顶部主题图片区「月收入 当月收入账单金额总和」「月支出 当月支出账单金额总和」「本月结余 月收入减去月支出所得,负数代表该月份收入少于支出」;「同理,统计、预算、报表等也会以新的起始日为准。」
  / **对 F81 的意义**:涉及问题 (b)——页头汇总明确等于「当前所选月份区间」的汇总。

- **结论**:「跨区间的日均(daily average)如何计算」在本次调研的全部第一方来源中均未找到官方定义。
  / **来源**:见「五、未能证实的点」。
  / **原文**:无。
  / **对 F81 的意义**:涉及问题 (b)——日均口径(按区间天数?按有交易天数?)没有任何被调研产品给出官方规则,不能作为「业内通行做法」引用。

## 三、交易列表里月份分组的呈现(问题 c)

- **结论**:Actual Budget 桌面端交易表是按日期排序的平铺表格(逐行日期 + running balance 列),源码中未见按月分组的分节头;`groupTransaction` 只用于拆分交易父子行的归组,与日期无关。
  / **来源**:[actualbudget/actual `packages/desktop-client/src/components/transactions/TransactionsTable.tsx`](https://github.com/actualbudget/actual/blob/a2a764788e0c24718fdfa9c9847d9e213291c39a/packages/desktop-client/src/components/transactions/TransactionsTable.tsx);[actualbudget/actual `packages/loot-core/src/shared/transactions.ts`](https://github.com/actualbudget/actual/blob/a2a764788e0c24718fdfa9c9847d9e213291c39a/packages/loot-core/src/shared/transactions.ts) — `groupTransaction`。
  / **原文**:`export function groupTransaction(split: TransactionEntity[]): TransactionEntity { return { ...split[0], subtransactions: split.slice(1), } satisfies TransactionEntity; }`(入参是拆分交易序列);表中存在 runningBalance 逻辑:`const runningBalance = !isTemporaryId(id) ? balance : balance + amount;`
  / **对 F81 的意义**:涉及问题 (c)——桌面 register 类界面存在「不做月份分组」的成熟先例,月份感由 running balance 与列排序承担。

- **结论**:Actual Budget 移动端交易列表按「日」分节,每节一个日期头,而不是按月;源码注释明确写「Group by date」。
  / **来源**:[actualbudget/actual `packages/desktop-client/src/components/mobile/transactions/TransactionList.tsx`](https://github.com/actualbudget/actual/blob/a2a764788e0c24718fdfa9c9847d9e213291c39a/packages/desktop-client/src/components/mobile/transactions/TransactionList.tsx)。
  / **原文**:「`// Group by date. We can assume transactions is ordered`」,日期头渲染 `{monthUtils.format(section.date, 'MMMM dd, yyyy', locale)}`。
  / **对 F81 的意义**:涉及问题 (c)——移动端列表常见粒度是「日」而非「月」。

- **结论**:钱迹主界面账单列表按日分组、倒序,每天有小计;列表只展示当前月份的记录。
  / **来源**:[主界面 · 钱迹用户指南](https://docs.qianjiapp.com/home) — 章节「账单列表」。
  / **原文**:「账单列表按照日期分组,倒序展示,每一天的数据都有单独汇总。」「展示当前月份下的所有账单记录,每次新增一条账单,就会展示在此列表中。」
  / **对 F81 的意义**:涉及问题 (c)(b)——「日分组 + 日小计 + 月份范围固定」三者组合是中文记账 App 的代表形态。

- **结论**:KMyMoney 账簿默认按交易日期排序(最新在下);且当排序主键不是日期时,余额列会全部显示为「---」以避免误导。
  / **来源**:[Searching for transactions / Ledgers — KMyMoney handbook](https://docs.kde.org/trunk_kf6/en/kmymoney/kmymoney/details.ledgers.html)(源文件 [KDE/kmymoney `doc/details-ledgers.docbook`](https://github.com/KDE/kmymoney/blob/a6f30f9ca87fece937c88e9a60b50f6511c3c5777/doc/details-ledgers.docbook)) — 章节 "Transactions list"。
  / **原文**:「In the transactions list, the default order of transactions is sorted by transaction date, with the most recent transaction on the bottom.」「in such cases, the balance column will show all values as "---"」
  / **对 F81 的意义**:涉及问题 (c)——按月/区间筛选后如果保留 running balance,其正确性依赖日期排序,这一点有手册级背书。

- **结论**:YNAB register 默认按日期倒序,同一天内按金额排序(最大流出在上、最大流入在下);文档未描述任何月份分节。
  / **来源**:[Searching, Sorting, and Filtering Transactions in YNAB](https://support.ynab.com/en_us/searching-transactions-a-guide-r1gxyQryj) — 章节 "Transaction Sort Order"。
  / **原文**:「By default, transactions in the register are sorted by **date** in descending order: you'll find your most recent transactions at the top. Transactions on the **same** **date** are sorted by amount: the largest outflow will be at the top with the largest inflow at the bottom.」
  / **对 F81 的意义**:涉及问题 (c)——与 Actual/GnuCash/KMyMoney 一致,纯 register 形态不分组。

- **结论**:GnuCash 查找结果以 General Journal 类型标签页展示,手册未描述任何分组;register 视图按日期排序。
  / **来源**:[8.1. Find Dialogs — GnuCash Manual (v5)](https://www.gnucash.org/docs/v5/C/gnucash-manual/tool-find.html) — 章节 8.1.1。
  / **原文**:「Find Transaction is used to search for transactions in GnuCash and display the results in a General Journal type tab.」
  / **对 F81 的意义**:涉及问题 (c)——同上,确认「不分组」在桌面财务软件中普遍。

- **结论**:Fava 以「interval」为报表的分组粒度,默认值为月(month),可选年/财年/季/财季/月/周/日;这是报表表格的分组粒度,不是交易日志列表的分组。
  / **来源**:[beancount/fava `frontend/src/lib/interval.ts`](https://github.com/beancount/fava/blob/bcf44b202dfcd693c2783dec69d02a626a46f67f/frontend/src/lib/interval.ts) — `DEFAULT_INTERVAL`;帮助页 [Help — Filtering entries](https://fava.pythonanywhere.com/example-beancount-file/help/filters) — 章节 "Time"。
  / **原文**:`export const DEFAULT_INTERVAL: Interval = "month";`;可选值列表 `"year", "fiscal_year", "quarter", "fiscal_quarter", "month", "week", "day"`,标签 `_("Yearly") / _("Monthly") / _("Weekly") / _("Daily")` 等。
  / **对 F81 的意义**:涉及问题 (c)——「月」作为分组粒度的默认值在 Fava 中是显式写死的。

## 四、手机/窄屏上的区间筛选(问题 d)

- **结论**:Firefly III 曾专门把日期范围选择器开放到移动端布局(官方 issue 跟踪并实现),日期选择器在部分页面可通过 `enableDates` 开关控制显隐。
  / **来源**:[firefly-iii/firefly-iii Issue #435 "Change monthly Overview on mobile devices"](https://github.com/firefly-iii/firefly-iii/issues/435);[firefly-iii/firefly-iii `resources/assets/v3/js/pages/shared/dates.js`](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/resources/assets/v3/js/pages/shared/dates.js) — `init()` 中的 `enableDates` 判断。
  / **原文**:issue 标题「Change monthly Overview on mobile devices」;维护者 JC5:「It should be. I'll turn it on, and try it a few times.」次日提交「Experimental code for issue #435」,再一日确认「It works pretty well. I think the next release will have this.」;源码:`if (false === window.enableDates) { document.getElementById("date-dropdown").style.display = "none"; return; }`
  / **对 F81 的意义**:涉及问题 (d)——同一套日期选择器同时服务桌面与移动端,而不是移动端另做一套。

- **结论**:Actual Budget 的筛选按钮带 compact 变体:窄环境下用裸图标按钮替代文字按钮,弹出的仍是同一个筛选菜单。
  / **来源**:[actualbudget/actual `packages/desktop-client/src/components/filters/FiltersMenu.tsx`](https://github.com/actualbudget/actual/blob/a2a764788e0c24718fdfa9c9847d9e213291c39a/packages/desktop-client/src/components/filters/FiltersMenu.tsx) — `FilterButton`;[`CompactFiltersButton.tsx`](https://github.com/actualbudget/actual/blob/a2a764788e0c24718fdfa9c9847d9e213291c39a/packages/desktop-client/src/components/filters/CompactFiltersButton.tsx)。
  / **原文**:`{compact ? (<CompactFiltersButton onPress={() => dispatch({ type: 'select-field' })} />) : (<FiltersButton onPress={() => dispatch({ type: 'select-field' })} />)}`;CompactFiltersButton 是一个只含 15px 滤镜图标的 bare Button。
  / **对 F81 的意义**:涉及问题 (d)——窄屏「收窄为图标、菜单复用」是源码中可见的实现模式。

- **结论**:Wallet by BudgetBakers 在手机上的筛选入口是「在 Records/Statistics 页面上滑」,日期范围以可滑动条呈现(引用同问题 a)。
  / **来源**:[Working with Filters – Wallet Help Center](https://support.budgetbakers.com/hc/en-us/articles/7076754432146-Working-with-Filters) — 章节 "Date range bar"。
  / **原文**:「you have the flexibility to scroll the date range bar left or right, allowing you to explore various dates or customize the date range according to your preferences.」
  / **对 F81 的意义**:涉及问题 (d)——移动端把月份切换和区间合并成一个滑动条控件。

- **结论**:Money Lover 在手机上从「Transactions 页 → 放大镜 → 右上筛选图标」进入高级搜索,字段含钱包、金额、分类等;基础搜索可直接输入「transaction date」。
  / **来源**:[Search for transactions – MoneyLover Support](https://moneylover.zendesk.com/hc/en-us/articles/40818955866649-Search-for-transactions)。
  / **原文**:「Simply enter a category, amount, or transaction date into the search box, and the app will automatically filter and display the relevant transactions.」;高级搜索步骤:「In the search screen, tap the filter icon at the top right of the screen.」「Fill in the fields such as wallet, amount, category, etc., to find specific transactions.」
  / **对 F81 的意义**:涉及问题 (d)——移动端把日期过滤放在搜索/高级搜索流内。

- **结论**:Money Manager(Realbyte)手机端以「周期显示」代替区间筛选:Trans. 页金额随 Monthly/Weekly 设置变化;起始屏可切换 Daily/Calendar。
  / **来源**:[How to change period display – Money Manager Help Center](https://help.realbyteapps.com/hc/en-us/articles/360042989454-How-to-change-period-display);[How to change the start screen to Daily or Calendar – Money Manager Help Center](https://help.realbyteapps.com/hc/en-us/articles/6725959537049-How-to-change-the-start-screen-to-Daily-or-Calendar)。
  / **原文**:「In the Trans. tab, the amounts differ depending on the setting.」;起始屏路径「More > Transaction Settings > Start Screen (Daily / Calendar)」→「Choose between 'Daily' and 'Calendar'」。
  / **对 F81 的意义**:涉及问题 (d)——极简形态:移动端只给「月/周 + 日/日历」粒度切换。

- **结论**:YNAB 移动端以搜索为主要过滤方式(放大镜 + 建议词),文档未描述移动端的月份/区间控件。
  / **来源**:[Searching, Sorting, and Filtering Transactions in YNAB](https://support.ynab.com/en_us/searching-transactions-a-guide-r1gxyQryj) — 章节 "How to Search for Transactions" (iOS/Android);[Spaces in (and out of) the Mobile App](https://support.ynab.com/en_us/spaces-in-the-mobile-app-S1iIZQoqgg) — 章节 "Spending tab"。
  / **原文**:「Tap the magnifying glass at the top of the screen. Choose one of the listed suggestions, or just start typing.」;Spending tab「features a powerful, easy-to-use search that lets you find exactly what you need. … You can filter by specific criteria, look for exact matches, or simply type a word or phrase」。
  / **对 F81 的意义**:涉及问题 (d)——搜索优先也是移动端的一种合法形态;移动端月份/区间控件的细节此处无文档。

## 五、未能证实的点

- **随手记**:官方站 www.sui.com 可达页面仅为客服联系与隐私/条款页,未检索到任何功能帮助文档;其交易列表分组、日期筛选与汇总做法**未证实**。本环境为美国偏置搜索,中文产品帮助内容基本不可达。
- **MoneyWiz**:旧帮助域名 moneywizapp.com 已失效(停放页);现支持入口 www.wiz.money 指向 help.wiz.money,该帮助中心对抓取工具不渲染正文,未能取得任何文章原文;其筛选/日期范围功能细节**未证实**。开发者官方 App Store 商店页(MoneyWiz 2027,apps.apple.com)写有「- Filter account transactions using custom date ranges」,此为厂商第一方文字但非帮助文档,仅作弱佐证。
- **跨区间「日均/每日平均」的官方计算口径**(按区间自然日、按有记录日、还是按完整周/月折算):全部被调研产品的第一方来源中均未找到,全部相关说法**未证实**;F81 若需日均,没有可引用的业内官方规则。
- **粘性月份表头(sticky headers)、可折叠月份分节、月份行内小计**:被调研产品的官方文档与源码中均未出现此类描述;「这些产品都用了/没用」**均未证实**(Actual 移动端的日分节头是否 sticky,源码使用了 react-aria-components 的 Header,但其粘性行为未在文档中描述,未进一步核实)。
- **YNAB 网页版 View 菜单时间范围的完整预设清单**(文章正文只说「limit the view to specific timeframes」,配图 alt 证实存在「timeframe buttons, date range menus」,但未列出各预设名称):具体预设项**未证实**。
- **Quicken / Simplify、Monarch Money、Copilot Money、Wallet by BudgetBakers 之外其余候选**:本次未做或未能完成第一方来源核验,不列入结论。
- **Firefly III 官方文档 changelog 中「Date range picker now also available on mobile devices (see issue 435)」一句**:docs.firefly-iii.org 的 changelog 页面为动态渲染,curl 直接抓取被 Cloudflare 拦截、未能原文复读;该事实改以 GitHub issue #435 原文为准(见问题 d 引用)。

---

## 六、补充调研(2026-12-11):Firefly III 的列表筛选、排序与行分组

本节来源版本:源码固定在提交 37bd1f62(经 GitHub API 核实,该提交即 2026-12-11 合入 main 的自动合并提交,本次调研以浅克隆核对 HEAD 后逐行引用,行号与该提交一致);文档以 docs.firefly-iii.org 当前页面为准(已抽查 rules 页脚「Last updated October 26, 2026」,search 参考页内容与源码仓库 firefly-iii/docs 中的 markdown 逐字一致,与该提交基本同代,未发现版本错位)。

### 6a. 列表页上的筛选控件(问题 A)

- **结论**:列出交易组(transaction group)的页面有一组:①交易索引页 `/transactions/{objectType}[/{start_date}/{end_date}]`(objectType 取 withdrawal|deposit|transfers|transfer|all,侧边栏菜单的 Expenses / Income / Transfers / All transactions 四项都指向它,日期直接编在 URL 路径里);②「全部」变体 `/transactions/{objectType}/all`;③账户页 `/accounts/show/{account}[/{start_date}/{end_date}]`;④搜索结果页 `/search`;⑤预算、分类、无预算、无分类、标签、订阅(bill)、循环交易等 show 页复用同一列表组件。交易列表卡片本身没有任何快捷筛选按钮、类型下拉或页内过滤面板——能收窄内容的只有:全局页头日期范围下拉、按类型分页的菜单入口、「显示全部」切换链接、分页参数 `page`,以及(独立概念)搜索。
  / **来源**:[routes/web.php](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/routes/web.php#L1309-L1322) — transactions 路由组;[resources/views/components/layout/sidebar.blade.php](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/resources/views/components/layout/sidebar.blade.php#L74-L92) — 菜单项;[app/Http/Controllers/Transaction/IndexController.php](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/app/Http/Controllers/Transaction/IndexController.php#L89-L98) — 默认区间取自视图范围偏好;[resources/views/transactions/index.blade.php](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/resources/views/transactions/index.blade.php#L63-L104) — 列表卡片与「显示全部」链接;[resources/views/accounts/show.blade.php](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/resources/views/accounts/show.blade.php#L182) — 账户页同一列表组件。
  / **原文**:路由定义 `Route::get('{objectType}/all', [... 'as' => 'index.all'])->where(['objectType' => 'withdrawal|deposit|transfers|transfer|all'])`、`Route::get('{objectType}/{start_date?}/{end_date?}', [... 'as' => 'index'])`;IndexController::index() 中 `if (!$start instanceof Carbon) { $viewRange = Navigation::getViewRange(true); $start = Navigation::startOfPeriod(today(), $viewRange); $end = Navigation::endOfPeriod($start, $viewRange); }`;index 视图页脚链接文案 `__('firefly.show_all_no_filter')`(语言串原文:'Show all transactions without grouping them by date.')与 `__('firefly.show_the_current_period_and_overview')`;账户页 `<x-lists.groups-large :groups="$groups" :account="$account" :show-category="true" :show-budget="true" />`。
  / **对 F81 的意义**:涉及问题 A——Firefly III 的列表页把「日期区间」交给全局页头控件和 URL 路径参数,把「类型」交给独立页面,列表卡片内不设第二个筛选层。

- **结论**:「筛选」与「搜索」是两个分开的概念:搜索是侧边栏的独立表单(GET 提交到 `/search`,参数名 `search`),有自己的语法和结果页;官方文档原话是「You can search for transactions using the box in the left top of the page」。列表页上没有与搜索并列的「filter」控件;除搜索外唯一持续存在的收窄机制是页头的日期范围下拉。
  / **来源**:[resources/views/components/layout/sidebar.blade.php](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/resources/views/components/layout/sidebar.blade.php#L10-L24) — 侧边栏搜索表单;[How to use the search — Firefly III documentation](https://docs.firefly-iii.org/how-to/firefly-iii/features/search/) — 开头一段;[resources/views/layout/v3/session.blade.php](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/resources/views/layout/v3/session.blade.php#L121-L123) — 页头日期范围挂载点。
  / **原文**:侧边栏 `<form action="{{ route('search.index') }}" method="get" class="pb-2">` 内 `<input ... id="searchInput" name="search" ...>`;页头 `<!-- start: date range selector --> <x-layout.range/> <!-- end: date range selector -->`;文档:「You can search for transactions using the box in the left top of the page.」
  / **对 F81 的意义**:涉及问题 A——在 Firefly III 中「列表筛选」几乎完全等价于「日期区间 + 页面类型」,其余收窄一律走搜索语法。

- **结论**:页头日期范围下拉的预设项为:current / next / prev / today / Last 7 days / Last 30 days / Month to date / Year to date / Custom range(自定义起止日的日历弹窗);自定义起止日经 POST `/daterange`(route `daterange`)写入 session 的 `start`、`end`、`is_custom_range`,随后重定向到首页(与早前记录的 issue #12951 行为一致,当前代码仍是 `redirect(route('index'))`)。交易索引页的默认区间则来自全局偏好 viewRange(默认 '1M'),即第一章已引用的 `Preferences::get('viewRange', '1M')`。
  / **来源**:[resources/views/components/layout/range.blade.php](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/resources/views/components/layout/range.blade.php#L19-L52) — 下拉项;[resources/views/layout/v3/session.blade.php](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/resources/views/layout/v3/session.blade.php#L437-L439) — 自定义区间弹窗表单;[app/Http/Controllers/HomeController.php](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/app/Http/Controllers/HomeController.php#L65-L118) — dateRange()。
  / **原文**:下拉项依次为 `daterange-current`(文本 current)、`daterange-next`、`daterange-prev`、`daterange-today`、`daterange-7d`、`daterange-30d`、`daterange-mtd`、`daterange-ytd`、以及 `data-bs-target="#customDateRangeModal"` 的 Custom range 项;HomeController::dateRange() 末尾:`$request->session()->put('is_custom_range', $isCustomRange); $request->session()->put('start', $start); $request->session()->put('end', $end); if ('true' === $request->input('redirect')) { return redirect(route('index')...); }`。
  / **对 F81 的意义**:涉及问题 A——「页头全局区间 + 路径日期参数」双层结构在当前版本仍然成立,自定义区间提交后回首页是可从源码直接确认的行为。

### 6b. 搜索语法(问题 B)

- **结论**:搜索是「自由文本 + 运算符」的组合:自由词只搜交易描述;全部条件按 AND 连接,不支持 OR;运算符用 `operator:value` 形式,带空格的值加引号;任意运算符前加 `-` 即取反(不存在 dash/underscore 两套写法——运算符名一律用下划线,取反靠前缀 `-`,另有少量 `no_`/`has_no_` 开头的独立运算符)。查询最长 500 字符,无法解析的运算符会在结果页单独列出。
  / **来源**:[All search options — Firefly III documentation](https://docs.firefly-iii.org/references/firefly-iii/search/) — 开头两段与 "How it works";[How to use the search](https://docs.firefly-iii.org/how-to/firefly-iii/features/search/) — "A basic search";[app/Http/Controllers/SearchController.php](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/app/Http/Controllers/SearchController.php#L63-L64) — `substr($fullQuery, 0, 500)`;[resources/views/search/index.blade.php](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/resources/views/search/index.blade.php#L69-L76) — invalid operators 列表。
  / **原文**:「The search engine will search in the description of transactions only.」「The search does not support `OR`, all queries are joined as `AND` queries (A and B and C).」「`-example:value` for the negation of a search filter. It works on all previous examples too.」「Simply type in a word (or words), and Firefly III will search in the descriptions of transactions for what you're looking for.」
  / **对 F81 的意义**:涉及问题 B——查询语法是单一输入框里「文本 + 运算符」的形态,不提供结构化表单。

- **结论**:搜索框的提交链路:侧边栏表单与搜索页表单都 GET 到 `/search`(route `search.index`)展示「解析结果预览」(词、排除词、运算符逐条列出);真正的结果由页面 JS 以 POST `/search/search`(route `search.search`,参数 `query`)异步取回,服务端返回 JSON,内嵌的 HTML 复用与交易列表完全相同的 `x-lists.groups-large` 组件渲染。
  / **来源**:[resources/views/search/index.blade.php](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/resources/views/search/index.blade.php#L18) — 表单 action;[public/v1/js/ff/search/index.js](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/public/v1/js/ff/search/index.js#L29-L31) — `$.post(searchUrl, {query: query, _token: token, _from: from})`;[app/Http/Controllers/SearchController.php](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/app/Http/Controllers/SearchController.php#L116-L156) — search();[resources/views/search/search.blade.php](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/resources/views/search/search.blade.php#L11) — `<x-lists.groups-large :groups="$groups" :show-category="true" :show-budget="true" />`。
  / **原文**:`<form class="form-horizontal" action="{{ route('search.index') }}" method="get">`;SearchController::search() 返回 `response()->json(['count' => $groups->count(), 'html' => $html])`。
  / **对 F81 的意义**:涉及问题 B——搜索结果与普通列表共用同一渲染组件,两类入口在展示层是统一的。

- **结论**:官方文档列出的全部搜索运算符如下表(引号内为文档原话;文档未列全的别名以源码 `config/search.php` 的运算符注册表为准,该注册表共约 200 个键,含大量 `x` 与 `x_contains`、`from`→`source_account_contains` 之类的别名)。
  / **来源**:[All search options](https://docs.firefly-iii.org/references/firefly-iii/search/) — 各小节;[config/search.php](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/config/search.php#L27-L215) — `'operators'` 注册表。

  | 运算符(文档原文写法) | 含义(文档原文摘录) | 来源章节 |
  |---|---|---|
  | `description_is` / `description_contains` / `description_starts` / `description_ends` | 描述等于/包含/开头/结尾(未逐条给释义,列表式给出) | Description and content |
  | `notes_are` / `notes_contain` / `notes_start` / `notes_end` | 附注的四种匹配 | Description and content |
  | `attachment_name_*` / `attachment_notes_*`(同上四种) | 附件名与附件附注 | Description and content |
  | 取负:「To negate any of these, just add a `-`. The search would become (for example): "description does not start with".」 | 前缀 `-` 取反 | Description and content |
  | `type:withdrawal` | 「Type. Accepts English terms only: "withdrawal", "deposit" or "transfer"」 | Properties |
  | `reconciled:true`;`has_attachments:true`;`has_any_category/budget/subscription/tag/notes/external_url/external_id:true`;`id:123`;`journal_id:123`;`recurrence_id:123`;`exists:true` | 「If the transaction is reconciled」「If it has any attachments」…;「ID of the transaction」;「If the transaction exists. This particular trigger is always true, and when you inverse it, always false」 | Properties |
  | `amount:123.45`、`more:123.45`、`less:123.45`;`foreign_amount` / `foreign_amount_more` / `foreign_amount_less` | 「All amount search options can handle bigger than, less than, exactly, etc.」 | Amount |
  | `currency_is:EUR`;`foreign_currency_is:USD` | 「Currency is」「Foreign currency is」 | Amount |
  | `account_id`;`account_is` / `account_contains` / `account_starts` / `account_ends`;`account_is_cash:true`;`account_nr_is` / `account_nr_contains` / `account_nr_starts` / `account_nr_ends` | 「`account_id`, triggers on any account ID」「`account_is`, triggers on the exact name.」…「`account_is_cash:true`, triggers when any account is the cash account」;号码/IBAN 同型 | Account |
  | 用 `source_account_`、`destination_account_` 替换 `account_` 前缀 | 「All these search options also work for the source account when you use `source_account_` instead of `account_`.」(how-to 页另有示例 `from:`、`to:`;源码注册表证实 `from`/`to` 是 `source_account_contains`/`destination_account_contains` 的别名) | Account;how-to 页 "Finding specific accounts" |
  | `tag_is` / `tag_contains` / `tag_starts` / `tag_ends`;`sepa_ct_is`;`category_*`、`budget_*`、`subscription_*`、`external_id_*`、`internal_reference_*`、`external_url_*`(各含 starts/ends/contains/is) | 「A (any) tag」…「Meta-data includes all other data related to the transaction. All the following search options have varieties: starts with, ends on, contains, is exactly.」 | Meta-data |
  | `date_on` / `date_before` / `date_after`(别名 `date`、`date_is`、`on`、`before`、`after`);interest_date、book_date、process_date、due_date、payment_date、invoice_date、created_at、updated_at 各有 `_on`/`_before`/`_after` | 「All of these date and time search options can handle "on", "before" and "after" varieties」;「Transaction date: `date_on`, `date_before`, `date_after`」 | Date and time |
  | 日期关键词:`today`、`yesterday`、`tomorrow`;`start of this week/month/quarter/year`;`end of this …` | 「You can use several keywords for dates. It may make it easier to search for relative periods.」 | Date and time → Keywords |
  | 绝对日期 `YYYY-MM-DD` | 「You can use an absolute date, in this form: `YYYY-MM-DD`.」 | Date and time → Absolute date |
  | 相对日期 `"+3d"`、`"-2w"`,可组合(`d`/`w`/`m`/`y`),如 `date_is:"-1y -6m"` | 「You can use `d` for days, `w` for weeks, `m` for months and `y` for years. You can also combine them.」 | Date and time → Relative dates |
  | 半特定日期 `xxxx-xx-10`、`xxxx-04-xx`、`2018-xx-xx` 等 | 「Will search for transactions on the 10th day of any month.」等;并警告「The `xx`-values will be filled in by the date of the transaction.」 | Date and time → Semi specific dates |
  | 存在性/否定运算符(源码注册表):`exists`;`has_attachments`、`has_any_*`;`has_no_attachments`、`has_no_category`、`has_no_budget`、`has_no_bill`、`has_no_tag`、`no_notes`、`no_external_url`、`no_external_id`/`any_external_id` | 文档正文用「When you inverse these search options, they look for the opposite property.」概括;`no_*`/`has_no_*` 仅见于源码注册表 | Properties;config/search.php |

  / **对 F81 的意义**:涉及问题 B——日期运算符是单边比较(`date_on/date_before/date_after`),区间需两个运算符组合;完整运算符面以 `config/search.php` 注册表为权威。

### 6c. 「交易过滤器」规则组(问题 C)

- **结论**:官方文档与 UI 中该功能的名称是 rules(规则/规则引擎/rule groups),菜单挂在 Automation 下,语言串为 `'rules' => 'Rules'`、`'automation' => 'Automation'`;「transaction filters」这个名称在当前版本文档与 UI 语言文件里都不存在(全文档库 grep 只在一条很老的 changelog 行里出现过一次:「Many issues with the transaction filters which will fix reports」,所指并非规则功能)。若需求文档要「对齐 Firefly III 的 transaction filters」,对应的实体应是 rules。
  / **来源**:[How to use rules — Firefly III documentation](https://docs.firefly-iii.org/how-to/firefly-iii/features/rules/) — 标题与开头;[resources/lang/en_US/firefly.php](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/resources/lang/en_US/firefly.php#L784) — `'rules' => 'Rules'`;[resources/views/components/layout/sidebar.blade.php](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/resources/views/components/layout/sidebar.blade.php#L99-L112) — Automation 菜单;[docs 仓库 changelog.md](https://github.com/firefly-iii/docs/blob/main/docs/docs/references/firefly-iii/changelog.md) — 历史行。
  / **原文**:「Firefly III contains a powerful rule engine that can automatically update your transactions.」「Rules are divided in rule groups. Each rule group has rules in a specific order.」
  / **对 F81 的意义**:涉及问题 C——术语澄清:这不是列表页上的过滤器,而是自动化规则。

- **结论**:规则的用途与运行时机:在交易被创建或被修改时自动改写交易(触发器 triggers + 动作 actions);由事件监听器实现——新建走 `ProcessesNewTransactionGroup::processRules($journals, 'store-journal')`,更新走 `ProcessesUpdatedTransactionGroup` 的 `'update-journal'`,受 `applyRules` 开关控制(默认 true);另有手动入口:在 `/rules` 页对整组或单条规则「apply rules to your existing transactions」(路由 `rules/select/{rule}` → `SelectController@selectTransactions`,`rules/execute/{rule}` → execute),以及控制台 `apply-rules` 与 API 触发端点。它不是列表页的视图过滤器——全部交易列表页的数据都来自 GroupCollector 的固定查询,渲染路径上不调用规则引擎。
  / **来源**:[How to use rules](https://docs.firefly-iii.org/how-to/firefly-iii/features/rules/) — 开头、Triggers、Actions、"Apply rules" 节;[app/Listeners/Model/TransactionGroup/ProcessesNewTransactionGroup.php](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/app/Listeners/Model/TransactionGroup/ProcessesNewTransactionGroup.php#L63-L65) 与 [ProcessesUpdatedTransactionGroup.php](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/app/Listeners/Model/TransactionGroup/ProcessesUpdatedTransactionGroup.php#L60);[app/Events/Model/TransactionGroup/TransactionGroupEventFlags.php](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/app/Events/Model/TransactionGroup/TransactionGroupEventFlags.php#L29) — `public bool $applyRules = true;`;[routes/web.php](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/routes/web.php#L1244-L1248) — test/select/execute 路由。
  / **原文**:「It can do this when transactions are created or when they are changed. It works by combining "triggers" with "actions".」;「Rules can be set to be "strict" or not. If a rule is set to be strict, ALL triggers must match for the rule to fire. If a rule is not strict, ANY trigger is enough.」;「Triggers can be inverted, in which case they do the exact opposite.」;「You can apply your rules to existing transactions. On the rule-overview (page `/rules`), either use the "on/off"-icon or the ellipsis menu in a rule group to apply entire rule groups or individual rules to your transactions.」;「Can I use a rule (action) to create new transactions? No. Please use webhooks for that.」
  / **对 F81 的意义**:涉及问题 C——明确回答:规则在写路径(store/update/手动批量执行)生效,不是读路径(列表查询)的过滤器。

- **结论**:触发器与动作的清单都有官方参考页:触发器覆盖与搜索运算符几乎同构的字段面(描述/附注/附件、类型、reconciled、各类 has_any、金额、货币、账户、标签/分类/预算/订阅等,同样支持 NOT 反转),动作覆盖设置/清除元数据、改描述与附注、改账户、删除交易、转换交易类型等,并可与表达式引擎组合。
  / **来源**:[All rule triggers](https://docs.firefly-iii.org/references/firefly-iii/rule-triggers/) — 各节;[All rule actions](https://docs.firefly-iii.org/references/firefly-iii/rule-actions/) — 各节。
  / **原文**(rule-actions 页小节标题):「Set meta data」「Clear meta data」「Description and notes」「Accounts」「Delete transaction」「Converting to another transaction type」;「Rules, once triggered can do a bunch of stuff to your transactions.」
  / **对 F81 的意义**:涉及问题 C——触发器语法与搜索语法同源(搜索页还提供 "create rule from query" 按钮,把当前查询转成规则),两套条件体系在产品内是打通的。

### 6d. 排序(问题 D)

- **结论**:交易列表没有任何用户可见的排序能力(无可点表头、无排序下拉、无 `sort`/`order` URL 参数)。列表顺序由 GroupCollector 的固定 ORDER BY 决定:日期降序(新在上),同日内先按 journal 的 `order` 列升序、再按 journal id 降序、再按描述降序、最后按源端金额降序。分页由偏好 `listPageSize`(默认 50)控制。
  / **来源**:[app/Helpers/Collector/GroupCollector.php](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/app/Helpers/Collector/GroupCollector.php#L1142-L1146)(`startQuery()`,另一构造 `startQueryForGroup()` L1174-L1178 相同);[app/Http/Controllers/Transaction/IndexController.php](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/app/Http/Controllers/Transaction/IndexController.php#L86-L87) — `$pageSize = (int) Preferences::get('listPageSize', 50)->data;`。
  / **原文**:`->orderBy('transaction_journals.date', 'DESC') ->orderBy('transaction_journals.order', 'ASC') ->orderBy('transaction_journals.id', 'DESC') ->orderBy('transaction_journals.description', 'DESC') ->orderBy('source.amount', 'DESC')`。
  / **对 F81 的意义**:涉及问题 D——默认序是「日期降序、同日 id 降序」,文档化的排序自由度为零。

- **结论**:排序能力在代码里存在的痕迹都不作用于交易列表:①收集器有 `setSorting(array)` 接口,但全仓库(app/ 下)grep 只有定义、没有任何调用方;且 `sortCollection()` 实际只支持 `description` 一个字段,其余一律返回常量 `'zzz'`(等效于不排序)。②交易列表模板的表头是普通 `<th>`,没有 sortable 类或 `data-defaultsign` 属性;带可排序表头的是账户索引页、分类索引页、附件/账单/预算索引页与循环交易 show 页的「预期交易」预览表(两套机制:旧库 `public/v1/js/lib/bootstrap-sortable.js` 与 Alpine 组件 `resources/assets/v3/js/pages/shared/sortable-tables.js`)。③控制器里 `input('order')` 只出现在 bill/piggy bank/rule/object group 的 set-order 拖拽排序端点,`input('sort')` 无任何命中。④API 侧:`config/firefly.php` 的 `allowed_sort_parameters` 与 `allowed_db_sort_parameters` 白名单只含 Account、Category、Bill 三个模型,不含 Transaction。
  / **来源**:[GroupCollector.php](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/app/Helpers/Collector/GroupCollector.php#L707-L738) — sortCollection();[config/firefly.php](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/config/firefly.php#L883-L925) — 两个白名单;[app/Support/Http/Api/ChecksSortType.php](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/app/Support/Http/Api/ChecksSortType.php#L29-L46) — `isAllDatabaseSort()`;含 `sortable` 表格类的视图清单系在本提交浅克隆上 `grep -rln 'class="table[^"]*sortable' resources/views/` 所得(accounts/index、attachments/index、bills/index、budgets/index、categories/index、components/lists/{accounts,categories,piggy-banks,subscriptions}、recurring/show;transactions/index、accounts/show、search 均不在其中)。
  / **原文**(sortCollection 的兜底分支):`return 'zzz';`(注释之外的完整函数体只处理 `'description' === $field` 一种情况)。
  / **对 F81 的意义**:涉及问题 D——「不可排序」是当前版本可从源码逐点证实的事实,而非文档缺失。

### 6e. 列表里的行分组(问题 E)

- **结论**:本提交已不存在 twig 模板(全仓库无任何 .twig 文件,`resources/views/v2/` 目录亦不存在;任务提示中提到的 `groups.twig` 属于旧版本);列表行分组由 Blade 组件 `x-lists.groups-large`([resources/views/components/lists/groups-large.blade.php](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/resources/views/components/lists/groups-large.blade.php))渲染。分组的键是交易组(transaction group,即拆分交易的容器;GroupCollector 按 `transaction_group_id` 归组),不是日期:只有当一组包含多于一条 journal(count > 1)时,才在其行前插入一条组头行,组头显示组标题链接与该组各币种金额合计,不显示日期、也没有日小计;单 journal 的组只渲染一行普通行,没有组头。表格模板中不存在任何按日期分节或日合计的结构。
  / **来源**:[groups-large.blade.php](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/resources/views/components/lists/groups-large.blade.php#L63-L112) — 组头行;[GroupCollector.php](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/app/Helpers/Collector/GroupCollector.php#L842-L848) — `$groupId = (int) $augumentedJournal->transaction_group_id;` 归组;[What are split transactions? — Firefly III documentation](https://docs.firefly-iii.org/explanation/financial-concepts/transactions/) — 拆分交易概念。
  / **原文**:模板注释 `{{-- Total amount of all journals in the group. --}}` 之下按 `$group['sums']` 输出合计;组头行只含标题链接与金额:`<small><strong><a href="{{ route('transactions.show', [$group['id']]) }}" title="{{ $group['title'] }}">{{ $group['title'] }}</a></strong></small>`;多 journal 组的各行以 `&nbsp;&nbsp;&nbsp;&nbsp;` 缩进。概念页:「Firefly III stores each financial transaction in a journal.」「Any time you create a deposit, transfer or a withdrawal, Firefly III lets you **split** a transaction into multiple parts.」
  / **对 F81 的意义**:涉及问题 E——Firefly III 列表的「组」是拆分容器而非日期分节;语言串 `'show_all_no_filter' => 'Show all transactions without grouping them by date.'` 的措辞与当前模板行为不符,应视为遗留文案(其宣称的「按日期分组」在现模板中不存在)。

### 6f. 列与行内标记(问题 F)

- **结论**:列表表头依次为:类型图标列(空表头)、Description、Amount、Running balance(仅当应用配置 `use_running_balance` 为 true 时出现)、Date、Source account、Destination account、Category(可选,`showCategory`)、Budget(可选,`showBudget`)、操作列、复选框列。行内标记:每行首列是交易类型图标(`x-elements.transaction-type-icon`);描述前缀显示已核对(reconciled)的对勾图标 `bi bi-check` 与附件回形针图标 `bi bi-paperclip`;金额单元格用 `x-elements.transaction-amount` 组件(含外币金额);Running balance 列用 `x-elements.transaction-running-balance`;源/目的账户为链接,现金账户显示绿色 `(cash)` 文本;分类/预算为链接;操作下拉含编辑、删除、clone、clone and edit、create rule from transaction;行上有 `data-date`/`data-count`/`data-id` 属性;表头与表脚各有一组分页链接和全选复选框。
  / **来源**:[groups-large.blade.php](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/resources/views/components/lists/groups-large.blade.php#L42-L60)(表头)、[L118-L229](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/resources/views/components/lists/groups-large.blade.php#L118-L229)(行)。
  / **原文**:表头行引文见上方 6e/6f 来源文件 L42-L60:`<th>{{ trans('list.description') }}</th> <th class="text-end">{{ trans('list.amount') }}</th> @if(get_app_configuration('use_running_balance', true)) <th class="text-end">{{ trans('list.running_balance') }}</th> @endif <th>{{ trans('list.date') }}</th> <th>{{ trans('list.source_account') }}</th> <th>{{ trans('list.destination_account') }}</th> …`;行内图标:`@if($transaction['reconciled']) <span class="bi bi-check"></span> @endif @if(count($transaction['attachments']) > 0) <span class="bi bi-paperclip"></span> @endif`。
  / **对 F81 的意义**:涉及问题 F——列集合固定(日期列不承担分组职责),行内状态靠少量图标表达。

### 6g. 窄屏 / 手机(问题 G)

- **结论**:官方文档没有为列表、搜索或日期控件编写任何窄屏/移动端专门说明(在 docs 仓库全部 markdown 中检索未见相关章节;早前记录的 issue #435「把日期选择器开放到移动端」仍是最接近的官方表述)。源码可见的窄屏行为有四处:①页头日期下拉中的当前区间文字带 `d-none d-md-inline`(Bootstrap 响应式工具类,按其惯例 md 以下隐藏、md 及以上内联显示);②侧边栏搜索有一大一小两个形态——`search-xl` 的完整表单与 `search-xs` 的图标链接(初始 `style="display:none"`),当 `body` 带 `sidebar-collapse` 类时由 SCSS 互换显隐;③列表大量列(类型图标、分类、预算、操作、复选框等)标有 `d-xs-none` 类,但本提交的样式表(app.scss 及其引入的 bootstrap-icons、admin-lte 等)中不存在任何 `d-xs-none` 的 CSS 定义(仓库全量 grep 仅命中 Blade 模板),Bootstrap 5 的响应式显示工具类也没有 xs 档,因此该类在本提交中不起作用;④交易索引页用 `col-lg-10/col-md-10/col-sm-12` 响应式栅格,列表卡片容器随之伸缩,但表格本身没有 `table-responsive` 包裹(table-responsive 出现在附件列表等其他组件上)。
  / **来源**:[range.blade.php](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/resources/views/components/layout/range.blade.php#L10) — `<span class="daterange-holder d-none d-md-inline"></span>`;[sidebar.blade.php](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/resources/views/components/layout/sidebar.blade.php#L10-L30) — search-xl / search-xs;[resources/assets/v3/sass/app.scss](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/resources/assets/v3/sass/app.scss#L218-L230) — 显隐切换;[groups-large.blade.php](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/resources/views/components/lists/groups-large.blade.php#L43-L59) — d-xs-none 用例;[transactions/index.blade.php](https://github.com/firefly-iii/firefly-iii/blob/37bd1f624c17b86228906d2facac76040c11af2d/resources/views/transactions/index.blade.php#L64-L65) — 栅格列。
  / **原文**:`body.sidebar-collapse .search-xl { display: none; }` 与 `body.sidebar-collapse .search-xs { display: block !important; }`;侧边栏 `<li class="nav-item search-xs" style="display:none;">` 内是 `href="{{ route('search.index') }}"` 的图标链接。
  / **对 F81 的意义**:涉及问题 G——窄屏适配完全依赖 Bootstrap 工具类与侧边栏折叠状态,没有独立的移动端列表布局;`d-xs-none` 是否曾在旧依赖组合下生效未证实(见 6h)。

### 6h. 未能证实的点

- **「Transaction filters」作为规则功能的官方名称**:未证实。当前文档(全库 grep)与 UI 语言文件中均无此名称,仅有一条远古 changelog 行出现过该短语且所指并非规则功能;任务描述中的这一命名与当前源/文档不符。
- **`d-xs-none` 类在历史版本(或旧 Bootstrap/AdminLTE 组合)中是否有效**:未证实;仅可证实本提交无定义。
- **`transaction_journals.order` 列的确切赋值规则**(如拆分序号如何写入、单 journal 组是否恒为定值):本次仅引用了它在 ORDER BY 中的位置,未追溯其写入逻辑,其语义细节未证实。
- **搜索结果的默认排序**:`SearchInterface::searchTransactions()` 内部同样走 GroupCollector,本节未逐行复核其收集器参数组合(只确认结果复用同一列表组件渲染);搜索结果是否与索引页完全同序未逐字证实。
- **docs.firefly-iii.org 是否存在其他语言/旧版本存档描述移动端列表行为**:未检索到,不能断言「不存在」,只能断言「当前英文文档中未找到」。

---

## 七、补充调研(2026-12-11):排序与筛选的行业做法(回答「对齐到哪一层」)

起因:用户要求把交易记录页的筛选、排序对齐 Firefly III;第六节查明 Firefly III 的交易列表没有排序、筛选靠搜索语法。本节核对其余产品在这两点上的做法,判断 Firefly III 是主流还是少数派。

### 7a. 排序:用户能不能改变交易列表的顺序

- **结论**:GnuCash 的账户账本提供排序菜单,可按日期、录入日期、对账单日期、编号、金额、备注、描述、动作、附注排序,还能反向并保存排序;默认的「标准顺序」是过账日期、编号、录入日期、描述。
  / **来源**:[GnuCash Manual v5 — 4.3. Account Register](https://www.gnucash.org/docs/v5/C/gnucash-manual/gui-acct-reg.html) — 4.3.2.3. Account Register - View Menu(Table 4.13)
  / **原文**:「Sort by... Set the sort order of the transactions display.」;选项「Standard Order」「Date」「Date of Entry」「Statement Date」「Number」「Amount」「Memo」「Description」「Action」「Notes」「Reverse Order」「Save Sort Order」;「Keep normal order: date posted [day], number, date entered [second] , description.」
  / **对 F81 的意义**:涉及「排序是否对齐 Firefly III」——桌面账本软件让用户改排序。

- **结论**:KMyMoney 的账本左键点列头会弹出排序对话框;默认按交易日期排序;排序的第一关键字不是过账日期时,余额列一律显示「---」。
  / **来源**:[KMyMoney handbook — Ledgers](https://docs.kde.org/trunk_kf6/en/kmymoney/kmymoney/details.ledgers.html) — "The transaction list"、"Balance"
  / **原文**:「Left clicking the header of the transaction list brings up a dialog box that will allow the ability to change the sort order of the」transactions;「In the transactions list, the default order of transactions is sorted by transaction date」;「in such cases, the balance column will show all values as "---"」
  / **对 F81 的意义**:涉及「排序是否对齐 Firefly III」;并提示按非日期字段排序时,依赖日期的展示(余额、分节)要另行考虑。

- **结论**:Actual Budget 桌面端的交易表点列头排序;只有在按日期排序时才允许拖动调整顺序。
  / **来源**:[actualbudget/actual `packages/desktop-client/src/components/transactions/TransactionsTable.tsx`](https://github.com/actualbudget/actual/blob/a2a764788e0c24718fdfa9c9847d9e213291c39a/packages/desktop-client/src/components/transactions/TransactionsTable.tsx)
  / **原文**:`onClick={sortDirection ? () => onSort(columnId, selectAscDesc(field, ascDesc, columnId, sortDirection)) : undefined}`;`sortField: string; ascDesc: 'asc' | 'desc';`;`if (sortField && sortField !== 'date') return false;`
  / **对 F81 的意义**:涉及「排序是否对齐 Firefly III」。

- **结论**:YNAB 的登记簿默认按日期倒序(引文见第三章);它的帮助文章标题就是「搜索、排序与筛选」,但「用户怎样改排序」的段落本次没有取到全文,细节**未证实**。
  / **来源**:[Searching, Sorting, and Filtering Transactions in YNAB](https://support.ynab.com/en_us/searching-transactions-a-guide-r1gxyQryj)
  / **对 F81 的意义**:YNAB 把排序列为正式能力,但细节不作为本票依据。

- **结论**:合起来看,本次核到第一方来源的桌面产品里,GnuCash、KMyMoney、Actual Budget 三家都让用户改变交易列表的排序;Firefly III(见 6d)是其中唯一没有任何排序的。
  / **对 F81 的意义**:「排序对齐 Firefly III」等于去掉御财现有的排序控件,方向与被调研的桌面产品相反。

### 7b. 筛选:结构化条件,还是文本语法

- **结论**:KMyMoney 账本的筛选区用 Ctrl+F 呼出,是一个文本搜索框加一个状态下拉;另有一个分页签的搜索对话框,日期页是「Range 下拉 + 可单独修改的起止日」(引文见第一章)。
  / **来源**:[KMyMoney handbook — Ledgers](https://docs.kde.org/trunk_kf6/en/kmymoney/kmymoney/details.ledgers.html) — "The filter area"
  / **原文**:「is normally hidden, but can be displayed by typing Ctrl+F.」「Typing here will cause KMyMoney to display only transactions containing the text typed in the box.」「The default value is Any status, which does not apply any filter to the list.」
  / **对 F81 的意义**:涉及「筛选是否对齐 Firefly III」——桌面账本用结构化控件加文本搜索,不是纯运算符语法。

- **结论**:Actual Budget 的筛选是「字段 + 条件 + 值」的规则,可以命名保存,日期用 is between、两端都含(引文见第一章);GnuCash 的查找对话框是比较条件(引文见第一章)。Firefly III 是独立搜索页上的运算符语法(见 6b)。两种形态都有产品采用;在被调研的桌面产品里,结构化控件是多数。
  / **对 F81 的意义**:御财现有的类型分段与下拉属于结构化筛选,与桌面产品的做法一致;换成运算符语法不是行业共识。

### 7c. 默认显示范围(补充第一章)

- **结论**:「默认只显示本期」出现在网页记账应用 Firefly III(默认 1M)和手机记账应用(钱迹按月加载);桌面账本类产品的文档里没有默认日期筛选的描述——KMyMoney 账本的筛选默认是「Any status」,Actual Budget 与 YNAB 的筛选、排序都由用户主动发起。两类产品各有先例。
  / **来源**:[KMyMoney handbook — Ledgers](https://docs.kde.org/trunk_kf6/en/kmymoney/kmymoney/details.ledgers.html);[Actual Budget — Filtering Transactions](https://actualbudget.org/docs/transactions/filters);[Searching, Sorting, and Filtering Transactions in YNAB](https://support.ynab.com/en_us/searching-transactions-a-guide-r1gxyQryj);Firefly III 与钱迹的引文见第一章
  / **对 F81 的意义**:用户已定的「默认只显示本月」有 Firefly III 与钱迹为据,但不是桌面账本类产品的惯例;这是产品取舍,不是行业共识。

### 7d. 未能证实的点

- YNAB 用户改变排序方式的细节(帮助页正文本次未返回)。
- Monarch、Copilot、Quicken 等未核验,不列入结论。

---

## 八、补充取证(2026-12-11):绑定在线模式下各交互的真实行为

起因:用户澄清需求不是对齐 Firefly III,而是「增加一些边界交互操作,比如搜索、复制、粘贴、筛选、排序、分页等,这些都不支持」。本节逐项核对这些交互在代码里的真实行为,解释「不支持」是怎么来的。

### 8a. 根因:远端列表只传三个条件,且按随机 id 取页

- **结论**:列表的数据源按会话模式分流。游客、绑定但离线两种模式读本机数据库,全部筛选、搜索、排序在本机内存里完成;**绑定在线**走远端 gRPC,请求里只有 `page`、`account_id`、`date_from`、`date_to`,而 `searchText`、`category`、`tagId`、`sortKey`、`sortDir` 既不发往服务端,也不在客户端补做。
  / **来源**:`yucai/client/lib/transaction/data/transaction_repository_impl.dart` 的 `_useLocalDs`;`yucai/client/lib/transaction/data/transaction_remote_ds.dart` 的 `list()`;`yucai/client/lib/transaction/data/transaction_local_ds.dart` 的 `list()`;proto `ListTransactionsRequest`。
  / **对 F81 的意义**:搜索、分类、排序在页面上有控件,在绑定在线模式下点了没有任何效果。

- **结论**:服务端只按 `id` 升序取页(游标分页要求确定性顺序),而交易 id 由 `uuid.New()` 生成(v4 随机),与日期无关。
  / **来源**:`yucai/server/internal/transaction/adapter/driven/repository/transaction_repo.go` 的 `query.Order(transaction.ByID(entsql.OrderAsc()))` 与 `transaction.IDGT(cursorID)`;`yucai/server/internal/transaction/domain/entity.go:48` 的 `uuid.New()`。
  / **对 F81 的意义**:绑定在线时列表的先后顺序是随机的,与「日期降序」的默认排序不符。

- **结论**:用 2026-12-11 17:20 的真库副本按服务端的取页规则模拟(本机镜像里存的就是服务端 id):第一屏 50 条分属 **16 个月**,月表头按首次出现的顺序是「12月×2 | 9月×9 | 7月×2 | 8月×3 | 10月×10 | 11月×12 | 2025年3月×2 | …」;同一份数据按本机规则(日期降序)取 50 条只跨 2 个月。服务端数据库对 UUID 的字节序可能与字符串序不同,具体是哪些行会有出入,但「顺序与日期无关」这一点不变。
  / **对 F81 的意义**:这解释了「没有看到按月分组」——分组逻辑在,但第一屏就是十几个只有一两行的小月份。

- **结论**:`_groupByMonth` 不在组内排序(默认输入已排好),所以输入乱序时,月表头的先后和月内日表头的先后都是乱的。
  / **来源**:`yucai/client/lib/transaction/presentation/pages/transactions_page.dart` 的 `_groupByMonth`。

- **结论**:类型分段(收入 / 支出 / 转账)的失真与会话模式无关,三种模式下都存在。列表筛选用的是不看账户类型的粗分类(`inferFlavour`:恰好两条分录且平衡就算转账,否则算复式),而行渲染用的是看账户类型的分类(`txnFlavourOf`:两端都是资产账户才算转账,含支出腿算支出,含收入腿算收入)。结果是:点「转账」留下的是几乎所有两腿流水,点「支出」和「收入」留下的是同一批多腿流水。
  / **来源**:`yucai/client/lib/transaction/presentation/bloc/transaction_bloc.dart` 的 `_flavourOf`(收入、支出都映射到 `TxnFlavour.compound`);`yucai/client/lib/transaction/data/transaction_local_ds.dart` 与 `transaction_remote_ds.dart` 都按 `inferFlavour` 过滤;`yucai/client/lib/transaction/presentation/widgets/txn_view_calc.dart` 的 `txnFlavourOf`,文件头注释写明「2 entries + balanced → transfer 会把收支误判为转账;数据层分组仍用它」。
  / **实测**(2026-12-11 真库副本,共 528 笔):按列表筛选规则,488 笔算转账、40 笔算复式;按行渲染规则,支出 302、收入 11、转账 11、其余 204。也就是点「支出」只留下 38 笔支出(另混入 2 笔收入),点「转账」留下 488 笔,其中真正的转账只有 11 笔。
  / **对 F81 的意义**:这是「筛选不支持」的第三个原因,与前两个(远端丢参数、按随机 id 取页)相互独立;改成读本机镜像并不会自动修好它。

- **结论**:按行渲染规则,有 204 笔两腿流水不属于收入、支出、转账任何一段:不含收支腿的负债相关流水(资产与负债之间 96、负债与负债之间 96、权益与负债之间 12),例如还款。它们现在只在「全部」下出现;最近的月份里每月只有几笔(2026-12 有 3 笔,2026-11 有 4 笔)。
  / **对 F81 的意义**:类型筛选改成与行渲染一致后,这类流水点「支出」「收入」「转账」都看不到;它们该不该归进某一段,是需求要定的口径。

- **结论**:月份和日期区间的上界会漏掉月末最后一天,本机路径最严重。本机数据源把区间的上界取成「月末当天本地 00:00」,再用「晚于上界就排除」比较;而交易的日期字段并不是纯日期——同步下来的记录存成 UTC 零点,表单录入的记录常带时分秒。
  / **来源**:`yucai/client/lib/transaction/presentation/bloc/transaction_bloc.dart` 的 `_monthEnd`;`yucai/client/lib/transaction/data/transaction_local_ds.dart` 的 `t.transactionDate.isAfter(p.dateTo!)`;`yucai/client/lib/core/localdb/envelope_codec.dart:22`(`d.toUtc()`)。
  / **实测**(一次性测试,内存库 + 真实数据源,区间上下界照 bloc 的算法):「月末 UTC 零点」「月末 本地 18:00」「月末 UTC 14:00」三笔都没有返回,只有「月末 本地零点」返回。
  / **实测**(2026-12-11 真库副本,共 528 笔):日期字段的存储形式是 UTC 470 笔、带本地时区偏移 58 笔;落在月末的 16 笔(UTC 零点 10、UTC 带时间 1、本地偏移带时间 5)按现行规则全部被漏掉。
  / **对 F81 的意义**:日期区间和「默认显示本月」都依赖这个上界;不修的话,任何一个月的视图都缺最后一天。远端路径把结束日格式化成 `YYYY-MM-DD` 交给服务端比较(`yucai/client/lib/transaction/data/mappers/transaction_mapper.dart` 的 `formatTxnDate`),带时分秒的月末记录是否漏掉取决于服务端的比较方式,没有实测。

- **结论**:列表改读本机镜像后,筛选的工作从服务端挪到了客户端,实测数据量大时不慢。一次性测试(调试模式、内存库、真实数据源,灌入一万笔交易):默认排序取第一页平均 183 毫秒,带月份区间 189 毫秒,带搜索词 174 毫秒,按金额降序 193 毫秒(各跑 5 次取平均)。调试模式比发布构建慢,这组数字只能当上限看。
  / **对 F81 的意义**:这是规格里性能要求(NFR-3,一万笔交易时列表 1 秒内更新)的依据。

### 8b. 逐项现状

| 交互 | 页面上现在有什么 | 游客 / 绑定离线 | 绑定在线 |
| --- | --- | --- | --- |
| 搜索 | 搜索框(回车提交) | 生效 | 无效 |
| 类型分段(全部 / 支出 / 收入 / 转账) | 有 | 失真(见 8a):「支出」与「收入」结果相同,只留下多腿流水;「转账」留下几乎所有两腿流水 | 同左,另外只过滤已取回的那一页 |
| 账户下拉 | 有 | 生效 | 生效(服务端支持) |
| 分类下拉 | 有 | 生效 | 无效 |
| 标签下拉 | 有 | 生效 | 控件隐藏(F8 交付物 4:服务端不支持,选择隐藏而不是留一个无效控件) |
| 月份下拉 | 有 | 生效 | 生效(客户端转成日期区间) |
| 排序 | 弹出菜单四态(日期 / 金额 × 升序 / 降序) | 生效 | 无效 |
| 翻页 | 无限滚动,每页 50 条;没有页码控件 | 按日期倒序往下加载 | 顺序随机,往下滚动等于随机补齐;页脚「已全部加载 · 共 N 条」的 N 是累计已加载的条数 |
| 复制 | 鼠标拖选;Ctrl+C;行右键菜单只有「编辑 / 删除 / 复制备注」,选区自己的「复制 / 全选」菜单出不来 | 可用 | 可用(界面层,与模式无关) |
| 粘贴 | 只能贴进输入框(搜索框、表单),Ctrl+V 可用;表格没有可粘贴的格子 | 可用 | 可用;贴进搜索框后的搜索在绑定在线下无效(见「搜索」) |
| 快捷键 | 全应用只有 Ctrl+K | — | — |

- **结论**:标签下拉的处理方式与搜索、分类、排序不同——同一个原因(服务端不支持),标签选择了隐藏控件,另外三个保留了控件但静默无效。
  / **来源**:`yucai/client/lib/transaction/presentation/widgets/filter_bar.dart` 的 `tagFilterAvailable()`。
  / **对 F81 的意义**:绑定在线模式下,页面上的控件与实际效果不一致,是用户感知「不支持」的直接原因。

### 8c. 文本复制、粘贴实测(一次性 widget 探针,桌面宽度 1440×900)

用户把「复制、粘贴」答成「选中文本进行粘贴」,所以按步骤实测了页面上选中文字后的复制与粘贴。探针挂法照 `transactions_page_test`(mock 仓库 + BlocProvider),用真实鼠标按下-拖动-抬起序列;探针不入库。界面层与会话模式无关,结论对三种模式都成立。

- **结论**:鼠标拖选行内描述后,选区拿到主焦点;按 Ctrl+C,剪贴板里就是选中的文字。
- **结论**:在选中的文字上右键,只弹出行的菜单「编辑 / 删除 / 复制备注」;选区自己的「复制 / 全选」没有出现。原因:行外层的 `ContextMenuRegion` 在右键按下时就弹出 `showMenu`,抢在选区菜单之前。
  / **来源**:`yucai/packages/design_kit/lib/src/context_menu_region.dart`(`onSecondaryTapDown` → `showMenu`);Flutter SDK `packages/flutter/lib/src/widgets/selectable_region.dart` 的 `_handleRightClickDown`。
  / **对 F81 的意义**:习惯用右键复制的人,在交易行上找不到「复制」,会认为表格不支持复制。
- **结论**:往搜索框里 Ctrl+V 能贴进去,回车后列表查询带着搜索词发出。
  / **对 F81 的意义**:粘贴本身可用;绑定在线下「贴进去搜不到」的原因是搜索词被丢弃(见 8a),不是粘贴失败。
- **未测**:输入框里的右键「粘贴」菜单;从 Excel 等外部程序复制内容后粘贴;真窗口里的键盘焦点(探针是测试宿主,拖选后的焦点行为按 SDK 源码 `_startNewMouseSelectionGesture` 里的 `_focusNode.requestFocus()` 推得,与探针结果一致)。

### 8d. 顺带发现(不在本票范围,待另行登记)

- 真库里有 12 笔 `pending` 交易(创建于 2026-09-17 至 2026-10-08,版本均为 1),至今没有上行到服务端;绑定在线的列表里看不到它们。上行只在绑定态由同步协调器触发(`lib/binding/presentation/bloc/sync_coordinator_bloc.dart`、`lib/binding/data/pending_collector.dart`),这 12 笔为什么没上行**没有查**。
- 服务端列表按随机 id 排序,对任何远端消费方都是隐患:即使客户端在取回后补做排序,跨页也会漏行、重行。

### 8e. 未能证实的点

- 用户反馈时是否处于绑定在线模式:第八节原先写的是「由数据推断(真库里 516 笔 `synced`,且各项症状与绑定在线逐项吻合)」。**这个推断已被推翻**(2026-12-12):游客模式下写的行也是 `synced`,`synced` 说明不了使用模式;按落库特征看,这份库里 2026-10-08 以来记的交易都是游客模式下写的,镜像重建一次也没有成功过(见第十一节)。用户平时处于哪种模式没有直接证据,要问用户。
- 12 笔 `pending` 交易未上行的原因。
- 「复制」「粘贴」的确切所指:用户答「选中文本进行粘贴」,是要右键能复制选中的文字,还是要从外部粘贴内容进来记账,待用户澄清。
- 「分页」已澄清:用户要保留无限滚动,不要页码控件;顺序正确、搜索筛选排序生效即可(2026-12-11 用户作答)。

---

## 九、补充调研(2026-12-11):交易表格里复制、粘贴的常见做法(回答「常见的选项有哪些」)

起因:问用户「复制、粘贴」指哪一种,用户反问「常见的选项有哪些」。本节按「被复制的是什么」分三层核对同类产品与表格控件的做法。

### 9a. 文字级:选中表格里的文字,复制、粘贴

- **结论**:GnuCash 的账本窗口在编辑菜单里提供标准的剪切、复制、粘贴。
  / **来源**:[GnuCash v2.6 Help — 4.3. Account Register](https://code.gnucash.org/website/docs/v2.6/C/gnucash-help/ch04s03.html) — 4.3.2.2. Account Register - Edit Menu(Table 4.12)
  / **原文**:「Cut (Ctrl+X) Performs a standard Cut operation.」「Copy (Ctrl+C) Performs a standard Copy operation.」「Paste (Ctrl+V) Performs a standard Paste operation.」
  / **对 F81 的意义**:御财现状见 8c——拖选与 Ctrl+C 可用,右键没有「复制」。

### 9b. 交易级:把一笔交易复制、粘贴成新交易,或一键「复制副本」

- **结论**:GnuCash 在交易菜单里把交易本身当作可复制对象,另有「复制副本」菜单项和工具栏按钮。
  / **来源**:[GnuCash Manual v5 — 4.3. Account Register](https://www.gnucash.org/docs/v5/C/gnucash-manual/gui-acct-reg.html) — Transaction Menu(Table 4.14)、Toolbar(Table 4.17)
  / **原文**:「Cut Transaction Cut the selected transaction into the clipboard.」「Copy Transaction Copy the selected transaction into the clipboard.」「Paste Transaction Paste the selected transaction from the clipboard.」「Duplicate Transaction Insert in the register a copy of the selected transaction.」「Duplicate Make a copy of the current transaction.」
  / **对 F81 的意义**:涉及「行上能不能直接复制出一笔新交易」。

- **结论**:Actual Budget 全应用有右键菜单;交易可多选,选中后有「复制副本」「删除」以及批量改日期、收款方、备注、分类、金额等快捷操作。
  / **来源**:[Actual Budget — Tips & Tricks](https://actualbudget.org/docs/getting-started/tips-tricks) — "Keyboard Shortcuts" / "When Managing Transactions"
  / **原文**:「Context menus (right-click menus) are available throughout Actual.」「Transaction(s) must be selected for the following shortcuts」「Duplicate selected transactions.」「Delete selected transactions.」「Set category for selected transactions.」
  / **对 F81 的意义**:涉及「行上直接复制交易」和「多选后批量操作」。

- **结论**:Firefly III 列表行的操作菜单里有「克隆」,编辑页可以「另存为新交易」。出处是仓库的 issue 讨论,维护者在其中确认会加入,不是正式文档。
  / **来源**:[firefly-iii issue #8076 — Clone and Edit button](https://github.com/firefly-iii/firefly-iii/issues/8076)
  / **原文**:「In the search list, it adds a fifth choice to the Actions menu next to Edit, Delete, Clone and Create rule」;「make sure the FIRST thing I clicked on was "Store as new transaction instead of updating" so that was basically cloning」;维护者:「Actually, this was easy and will be part of the next release.」
  / **对 F81 的意义**:涉及「行上直接复制交易」。

- **结论**:御财现在只有详情页的「复制交易」按钮(含悬浮簇与快捷操作两处入口),进入预填的新建表单;列表行上没有直接入口,也没有多选。
  / **来源**:`yucai/client/lib/transaction/presentation/pages/transaction_detail_page.dart`(`tooltip: '复制交易'`,clone-to-new);`transactions_page.dart` 的行右键菜单。

### 9c. 表格与 Excel 互通:行复制成表格文本贴出去,或把 Excel 的行贴进来

- **结论**:表格控件 AG Grid 的惯例是 Ctrl+C 把选中区域以 Excel 兼容格式写入系统剪贴板,字段用制表符分隔;反向粘贴要求目标单元格可编辑,并且是付费版的功能。
  / **来源**:[AG Grid Docs — Clipboard](https://www.ag-grid.com/javascript-data-grid/clipboard/) — "How to copy" / "How to Paste"
  / **原文**:「To copy your selection to the system clipboard, you can use the keybind Ctrl+C」;「the contents will be copied in an Excel compatible format, with fields separated by a `\t` (tab) character.」;「Paste is enabled by default in the enterprise version and is possible as long as the cells you're pasting into are editable」;「You can paste using the keybind Ctrl+V while focus is on the grid.」
  / **对 F81 的意义**:「复制出去」是表格的常规能力;「粘贴进来」在表格控件里属于改数据的高级功能,御财的交易行不可直接编辑,粘贴进来等于批量记账。

- **结论**:KMyMoney 的手册只说账本视图支持「编辑、复制副本、删除、定时」已有交易;搜索摘要提到论坛帖说多选后可复制成制表符分隔,原帖本次取不到,**未证实**。
  / **来源**:[KMyMoney handbook — Ledgers](https://docs.kde.org/trunk_kf6/en/kmymoney/kmymoney/details.ledgers.html) — "The Ledgers View"
  / **原文**:「editing, duplicating, deleting, and scheduling existing transactions」
  / **对 F81 的意义**:KMyMoney 的复制副本可以作为「交易级」的第四个例子,制表符复制不作依据。

- **结论**:御财的交易的导入、导出入口都还没落地(入口隐藏),所以「从外部粘贴进来批量记账」没有可复用的现成流程。
  / **来源**:`transactions_page.dart` 与 `category_management_page.dart` 的 `onExport: null`(F63 FR-7)注释。

### 9d. 未能证实的点

- YNAB 的复制副本入口(搜索摘要称「More → Duplicate」,帮助页正文本次两次都没取到)。
- KMyMoney 多选后复制成制表符分隔(论坛帖 404;5.2.0 发布说明里只有与复制副本有关的缺陷修复)。
- Actual Budget 各快捷操作的具体按键(文档页的按键符号没有被抓取到)。

## 十、设计阶段取证(2026-12-11):改读本机镜像会碰到的四处,以及五个一次性探针

探针都是一次性的控件测试,跑完即移出测试目录,不提交;脚本留在取证目录 `.tmp_forensics/f81_txn_list/`。

### 10a. 两处调用方借仓库的 `list()` 读服务端

- `binding/data/bound_mirror.dart` 的 `_refreshTransactions`(第 123–147 行)用 `_transactions.list(ListTransactionsParams(pageSize: 10000))` 取服务端的全部交易,再「删掉已同步的行、重建」。
- `binding/presentation/bloc/binding_bloc.dart` 第 72 行的绑定向导守卫用 `_transactions.list(ListTransactionsParams(pageSize: 1))`,取的是返回值里的 `totalCount`,拼成确认卡上的「账户 N / 交易 N / 持仓 N」(`binding_page.dart` 第 130、189 行)。
- 两处今天能读到服务端,只是因为 `list()` 在绑定在线时恰好走远端。读路径改成本机之后,这两处必须有明确读服务端的通道。

### 10b. 远端写成功后镜像靠一次异步重建更新

- `transaction_repository_impl.dart` 的 `_mirrored`(第 118–125 行):远端写成功后 `unawaited(_mirror.refreshModule(m))`;`refreshModule` 遇到同一模块正在重建时直接返回(`bound_mirror.dart` 第 68–69 行)。
- 重建用的是「发请求那一刻」的服务端快照。请求发出之后才保存的那一笔不在快照里,重建会把本机已有的这一行删掉;而这次写触发的重建又因为「正在进行」被挡掉。列表读服务端时看不出来,改读本机镜像后会表现为「刚保存的那一笔不在列表里」。
- 全量重建是登录、登出、上传之后由认证状态与同步协调器等待完成的(`auth_bloc.dart` 第 78、120、134 行;`sync_coordinator_bloc.dart` 第 385 行),所以平时触发它的只有写操作之后的这一次。

### 10c. 待上传的交易

- 真库副本(2026-12-11):交易 528 笔,其中待上传 12 笔、已同步 516 笔;账户 49 个;标签关联 78 条。
- 绑定在线下的写路由(`_routedWrite`,第 135–152 行):先远端,只有网络错误才降级本机(`core/session_mode/bound_write_fallback.dart` 第 16–26 行)。待上传的行服务端没有,远端会返回「不存在」,这不是网络错误,不降级。
- 读路径改本机后,这 12 笔会出现在列表里;而点进去、编辑、删除现在都走远端,会失败。

### 10d. 共用同一个查询的其他调用方

- 账户详情页「近期交易」面板:路由层为它单独提供一个交易状态对象,初始筛选是「该账户、不限时间」(`app/router.dart` 第 251–258 行);面板有搜索、排序和上一页/下一页(`account_detail_page.dart` 第 1763–1905 行),走同一个 `TransactionRepository.list`。
- 首页「近期交易」:`list(ListTransactionsParams(pageSize: 5))`(`auth/presentation/pages/home_page.dart` 第 1249 行)。
- AI 助手写后回读:`assistant/data/write_executor_impl.dart` 第 158、237 行调 `getById`。

### 10e. 探针一:分支已存在时,新的路由参数能不能送到页面(能)

- 做法:用 go_router 14.6.2 搭一个两分支的 `StatefulShellRoute.indexedStack`,先后 `go('/t', extra: {'k': 'first'})`、切到别的分支、再 `go('/t', extra: {'k': 'second'})`、再 `go('/t')`(不带参数)。
- 结果:页面的 `initState` 只跑一次;之后每次 `go` 都触发页面的 `didUpdateWidget`,并带来新的参数(`update first->second`、`update second->null`)。
- 含义:`app/router.dart` 里「调用方须 push——go 复用 IndexedStack 已建分支会忽略 extra」这条注释只对了一半:参数送到了,是页面只在初始化时读了一次。

### 10f. 探针二到四:行上右键与文字选区(Windows 分支)

- 行结构照交易记录页:选区包着一行,行上依次是右键手势、点击手势、两段文字。把测试的平台设成 Windows。
- 快速右键(不到 100 毫秒)时,行上的手势总是赢过选区组件自己的右键处理:选区组件的处理函数不运行,框架自带的「复制 / 全选」菜单不出现。按住超过 100 毫秒时两边都触发,框架自带的菜单会出现。所以「让行菜单让位、靠框架自己弹菜单」在快速右键时什么都弹不出来,这条路不通。
- 选区在右键按下时、行菜单的回调时、松开后都还在,选中的文字没有被清掉。
- 行菜单的回调里可以只用公开接口判断落点:`contextMenuButtonItems` 含「复制」项,说明有选区;`selectionEndpoints` 给出选区的起止点(相对选区组件的本地坐标,取在字的底边,要换算到窗口坐标并向上扩一个字高);落点的命中路径里有文字段落。六种情形(没有选区、选区上快速右键、选区上慢按、选中一段后点同一行的别的字、跨段选区点后一段、跨段选区点选区外的留白)全部判对。
- 没有选区时取 `selectionEndpoints` 会抛空值错误,所以必须先看有没有「复制」项。
- 「复制」「全选」两个动作用 `Actions.maybeInvoke(行内上下文, CopySelectionTextIntent.copy)` 和 `SelectAllTextIntent(SelectionChangedCause.toolbar)`:剪贴板得到选中的文字(探针里是「hel」),全选后选区扩到整页内容。从选区组件自己的上下文调用找不到动作,要用它内部的上下文。
- 探针三(安卓分支):这个分支下右键松开后选区会被清掉。手机和平板没有右键,不影响本票。

### 10g. 探针五:右键菜单打开期间选区还在不在(在)

- 做法:同样的两分支壳结构,从分支页面用 `showMenu` 弹菜单(根导航与分支导航各试一次),监听页面路由的 `secondaryAnimation`。
- 结果:全程是 `dismissed`。`CurrentRouteSelectionArea` 靠这个动画判断「是否在过渡中」,所以菜单打开期间选区组件不会被摘掉,菜单项执行时选中的文字还在。
- 该组件注释里「弹层也会驱动 secondaryAnimation」的说法,在这个结构里没有复现。

### 10h. 未能证实的点

- 以上探针都是控件测试(测试环境、模拟平台),不是真机。合并前的真壳端到端里要再走一遍「拖选 → 右键 → 复制 → 粘贴到搜索框」。
- macOS 与 Linux 分支的右键行为只读了源码,没有跑探针。

---

## 十一、设计阶段取证(2026-12-12):本机的交易是谁写进去的,镜像重建成功过没有

起因:整份设计核对时追查「镜像重建会不会把标签关联级联删掉」,追到了更前面的一层:用户真库里,交易镜像从来没有被成功重建过。它直接关系到设计的第一条决策(绑定在线时列表改读本机)站不站得住。查询都在副本上做(`.tmp_forensics/brainstorm_20261211/yucai.db`,2026-12-11 17:20 拷贝;脚本 `mirror_rebuild_forensics3.py`、`module_clusters.py`、`pending_rows.py`,外键实验另在一份私有副本上做);一次性探针用内存库和真实的 `BoundMirror`,跑完已移出测试目录。

### 11a. 三条写入路径,各有一种落库特征

| 写入路径 | 代码位置 | 同步状态 | 创建时间与更新时间 |
|---|---|---|---|
| 本机记账(表单保存、修复脚本) | `transaction_local_ds.dart` 的 `_insertWithEntries` | 游客:已同步;绑定离线或网络降级:待上传(上传成功后由 `markTransactionsSynced` 只把状态改成已同步,不动时间戳) | 相同(同取一次当前时间) |
| 镜像全量重建 | `binding/data/bound_mirror.dart` 的 `_refreshTransactions`,映射在 `binding/data/mirror_mappers.dart` | 已同步;待上传的行原样保留 | 创建时间取服务端返回的值,更新时间是重建那一刻 |
| 增量下行 | `binding/data/pull_applier.dart`,映射在 `core/localdb/envelope_row_codec.dart` | 已同步 | 同上 |

  / **来源**:`core/session_mode/session_mode_tracker.dart` 的 `resolveDataRoute`;`transaction_repository_impl.dart` 的 `_routedWrite`(只有 `guestLocal` 分支调 `local(false)`);`core/localdb/daos/transaction_dao.dart` 的 `markTransactionsSynced`。
  / **对 F81 的意义**:按时间戳就能判断每一行是谁写的,进而判断绑定态的同步链路在这份库上有没有运转过。

### 11b. 真库副本上的结果:一次成功的重建都没有

- **结论**:528 笔里 504 笔(已同步 493、待上传 11)的创建时间与更新时间逐微秒相同;其余 24 笔的更新时间晚几分钟到几个月,是事后编辑或批量修复。**没有一笔带重建或增量下行的特征。**
  / **来源**:`mirror_rebuild_forensics3.py` 第 4、5 节的输出。
- **结论**:已同步行的更新时间分散在 291 个不同的秒上。最大的几簇(2026-09-30 09:42:22 共 111 行、10:39:03 共 58 行;2026-10-19 12:06:58 共 34 行)整簇都是「创建等于更新」,是当天的批量修复,不是重建。一次成功的重建会把全部已同步行写进同一两秒里。
- **结论**:账户(49 行分布在 44 个秒上)、债务、标签、预算、目标、持仓、模板,同样没有任何一次整模块重写的痕迹。
  / **来源**:`module_clusters.py`。
- **结论**:重建机制本身没有坏。一次性探针(2026-12-12,内存库、真实的 `BoundMirror`、模拟的服务端返回,请求数量 10000):数据正常时重建成功——重建出来的行创建时间等于服务端的值、更新时间是当前、分录 id 换成服务端的;待上传的行不动。所以是这份库上重建从来没有成功过,不是代码一跑就错。
  / **对 F81 的意义**:设计的 ADR-1 把绑定在线的列表交给本机镜像,而用户这份库上的镜像从来没有被验证过能与服务端对齐。

### 11c. 2026-10-08 以来记的账都是游客模式下写的

- **结论**:2026-11-01 之后创建的 130 笔,全部是「本机记账」的特征,并且状态是已同步。
- **结论**:「本机写入 + 已同步」只有一条路能产生:游客模式。绑定离线或网络降级写出来的行是待上传,要靠上传成功才变成已同步;而上传成功之后会跟着一次交易模块重建(第 11b 节:没有发生过),同一批还会把库里那 12 笔旧的待上传一起推走(它们还在)。
  / **来源**:`sync_coordinator_bloc.dart` 的 `_onTriggered`(上传成功后 `_writeBack`、`_refreshMirror`)与 `pending_collector.dart` 的 `collect`(全部待上传行都进批次)。
- **结论**:同一时刻账户表的余额也被更新(2026-12-10 11:42:05 UTC 两行,与最后一笔交易的创建时间相同),与 `BalanceLocalUpdater` 在本机记账时联动余额相符。
  / **对 F81 的意义**:用户反馈「搜索、筛选、排序这些交互不支持」时所处的模式,不能从 `synced` 推出来(第八节 8e 的推断因此被推翻)。游客模式下这三样在本机数据层是生效的。
- **结论(用户确认,2026-12-12)**:用户平时打开御财记账时是**游客模式(没有登录)**,与上面的落库证据吻合。
  / **对 F81 的意义**:第八节 8a、8b 里「绑定在线时无效」的那些表现,不是用户日常遇到的。用户日常的列表一直读本机,搜索、分类、标签、排序本来就是生效的;FR-3 往后的各条(类型分段失真、月末漏一天、按月分组、汇总卡跟随筛选、复制交易、右键复制等)才是与日常直接相关的改进。FR-1、FR-2 仍然成立(三种模式一致是用户在分析阶段选定的),但绑定在线不是用户的日常场景。

### 11d. 同步链路在这份库上的状态

- 12 笔待上传(创建于 2026-09-17 至 2026-10-08)至今没有上传;`sync_cursors` 0 行。2026-10-08 之后没有新增过待上传的行。
- 为什么没上传:仍然没有查(spec 的 Out of scope)。

### 11e. 标签关联只存在本机,任何一次成功的重建都会把它删光

- **结论**:标签关联由标签仓库直接写本机数据库,不分使用模式;不在备份契约里。
  / **来源**:`tag/data/tag_repository_impl.dart` 第 107、117 行;`test/binding/data/bound_mirror_pending_test.dart` 第 691、717 行的注释(「联表不在备份契约,仅本地语义」)。
- **结论**:交易模块的重建先删掉全部已同步的交易,关联经外键级联删除,重建时不再写回(交易的实体里没有标签)。标签模块的重建用 `deleteTransactionTagsOfSyncedTags()` 显式删掉已同步标签的全部关联。
  / **来源**:`core/localdb/tables/tag_tables.dart` 第 28 行(`onDelete: KeyAction.cascade`);`core/localdb/app_database.dart` 第 314 行(外键开着);`bound_mirror.dart` 第 131–132、303 行。
- **实测**(副本上模拟交易模块重建,2026-12-12):78 条关联剩 0 条。探针(第 11b 节)里同样:已同步那一笔的关联剩 0 条,待上传那一笔的 1 条保留。
  / **对 F81 的意义**:用户库里的 78 条关联还在,只是因为重建从来没有成功过。在真库上以绑定态登录,如果服务端可达,这 78 条关联就会被删掉,而且没有地方能找回来。设计的 ADR-12(绑定在线时恢复标签筛选)靠的是本机关联,不先让重建保留关联,这条决策不成立;在真库上做绑定态的验收之前,也必须先把这一点修掉。

### 11f. 未能证实的点

- ~~用户平时记账时,应用是游客还是已登录(要问用户)。~~ 2026-12-12 用户已确认:游客模式(没有登录)。
- 绑定态的重建为什么一次都没有发生:是这份库从来没有在绑定在线下用过,还是触发过但每次都失败。没有日志可查:重建失败只 `debugPrint`,应用的 `error.log`(308 行)里没有 mirror、sync、auth 相关的记录。
- 服务端现在有哪些交易、与本机差多少,没有查。
- 12 笔待上传为什么没有上传。
