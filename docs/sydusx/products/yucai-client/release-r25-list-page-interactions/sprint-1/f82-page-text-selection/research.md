# F82 全页面文字选中与复制 — 调研与取证

调研日期:2026-12-13。证据规则:仅收录第一方来源(官方文档、规范原文、本机 Flutter SDK 源码、开源项目源码、本机实测),每条附出处与原文引用;无法溯源到第一方来源的结论标「未证实」。本文只报告事实,不做设计建议。文中 `SDK:` 指本机 Flutter SDK 的 `packages/flutter/lib/src/`(3.44.1)。

结构:第一节是代码盘点(路由、页面分类、现有选区怎么挂的、可能与选区冲突的交互、F81 留下的接缝);第二节是一次性探针的实测结果(跨格拖选复制出来是什么样);第三节是 Flutter 框架的行为;第四节是同类记账软件;第五节是网页标准与桌面应用惯例;第六节是 Flutter 官方指导;第七节是未能证实的点。

**先行报告(会改变需求写法的四件事)**:

1. 框架把多段被选中的文字直接首尾拼接,格与格之间、行与行之间没有任何分隔(第二节实测,第三节 3a 是源码)。相邻的两个金额会连成一串数字。
2. 「全选」在按需构建的列表里只能选到已经构建出来的行(实测 300 行里选到 22 行),没有任何提示;一次性全部构建的页面不受影响(第二节 2c)。按需构建的页身有 16 个页面(交易记录、分类管理、各详情页等),不只是交易记录页,见 1a 的表。上游记载的「全选后滚动会崩溃」在探针里没有复现,真壳里还要核。
3. 触摸长按几乎在每个位置都会选中手指下的那个字(第二节 2d 实测):一次性构建的滚动页、按需构建的列表(交易记录页也是)、并排的两个滚动区、横向的筛选条,都选;只有嵌在页面里的一次性铺开的网格里的文字不选(账户页的账户卡、首页的资产分解四卡这类)。保持框架默认,等于在每个内容页上都新增「长按选字」这一种触摸行为,需求里必须写明要不要。真机上还要再确认。
4. 一个选区里同时有多个滚动容器时拖选出问题,上游缺陷 #153004 仍未修(3g)。「选区按页挂」因此是硬约束,不是实现偏好。

---

## 一、代码盘点(2026-12-13,只读检索;基于 main `6c59e74c`)

### 1a. 路由与页面分类

- **结论**:应用一共 44 条路由:外壳之外 2 条(登录、绑定),外壳里 42 条。外壳是 `StatefulShellRoute.indexedStack`,11 个分支;分支页身统一挂在外壳的 `Expanded(child: navigationShell)`(宽屏)或 `body: navigationShell`(窄屏)。没有共享的页面脚手架,每页自己建 `Scaffold`。
  / **来源**:`yucai/client/lib/app/router.dart`(`buildRouter`,119 行起)、`yucai/client/lib/app/widgets/app_shell.dart`(268、287 行)。
- **结论**:按「能不能、要不要选中」分成四类。
  - 已支持选区 3 页:交易记录 `/transactions`、报表 `/reports`、财务报告 `/reports/full`。
  - 待补 26 页(27 条路由):首页;账户、账户详情、记账模板(`accounts/templates` 与 `settings/templates` 两条路由指向同一个页面类)、订阅中心;交易详情、分类管理;债务、债务详情、债权、债权详情;持仓、证券、持仓表现、持仓详情、目标关联;预算、预算详情;目标、目标详情;设置、备份、自动备份、标签、冲突面板;收件箱。
  - 目标关联 `/holdings/goals` 起初记为待定,2026-12-13 读代码后定为内容页:它是展示页(各投资账户关联的目标、进度、跨账户的合计),没有输入框,页身是 `ListView`(`goal_link_page.dart:146`)。
  - 不参与 14 条路由:交易、债务、债权、持仓交易、预算、目标六个表单页的新建与编辑共 12 条,加登录、绑定 2 条。账户表单没有路由,从账户页和账户详情页弹出;路由文件里还有一个内联的提示页(多腿交易的编辑提示)。
- **结论**:待补的 26 页里,10 页的页身一次性全部构建,16 页的页身按需构建。这两类页面在「全选」上的默认表现不同(第二节 2c)。
  / **来源**:各页的 `build`、`_content`、`_body` 方法,行号在括号里。
  - 一次性全部构建(`SingleChildScrollView` 里放一个 `Column`),10 页:首页(`home_page.dart:244`)、账户(`accounts_page.dart:746`,外面有一层 `RefreshIndicator`)、负债(`debts_page.dart:230`)、债权(`receivables_page.dart:217`)、持仓(`holdings_page.dart:264`)、证券(`security_page.dart:155`)、预算(`budget_list_page.dart:191`)、目标(`goal_list_page.dart:169`)、设置(`settings_page.dart:151`)、自动备份(`backup_settings_page.dart:142`)。已有的报表、财务报告也是这种结构。
  - 按需构建(`ListView` 系列),16 页:交易记录(`ListView.builder`,已有)、分类管理(`category_management_page.dart:883`,`ReorderableListView.builder`)、记账模板(`template_page.dart:220`)、订阅中心(`subscription_center_page.dart:171`)、账户详情(`account_detail_page.dart:551`)、债务详情(`debt_detail_page.dart:355`)、债权详情(`receivable_detail_page.dart:308`)、持仓表现(`performance_page.dart:173`)、目标关联(`goal_link_page.dart:146`)、持仓详情(`holding_detail_page.dart:224`)、预算详情(`budget_detail_page.dart:148`)、目标详情(`goal_detail_page.dart:273`)、备份(`backup_page.dart:303`)、标签(`tag_page.dart:165`)、冲突面板(`conflict_panel_page.dart:85`)、收件箱(`inbox_page.dart:208`)。
  - 随窗口宽度变的:交易详情在宽屏、中宽是一次性构建(`transaction_detail_page.dart:682、710`),手机宽度是 `ListView`(750);分类管理在手机宽度是 `ListView`(727),更宽时左边是按需构建的列表、右边是编辑面板,同一页里并排两个滚动区(883、1432);账户页的空状态是 `ListView`(634)。
  - 页身里还嵌着网格的:首页(资产分解四卡、快捷入口四格,`home_page.dart:954、1031`)、账户(账户卡在 `GridView.builder` 里,1700)、账户详情(三个 `GridView.count`,763、1422、1501)、债务详情和债权详情(公共部件 `debt_detail_widgets.dart:374、595`;债务详情另有 768)、证券(证券卡在 `GridView.builder` 里,`security_page.dart:617`)、持仓(手机宽度的统计网格,`holdings_page.dart:618`)、交易记录(汇总四格,`summary_card.dart:85`)。这些网格都是 `shrinkWrap: true` 加不可滚动。
  - 页身里还嵌着横向滚动条的:账户的筛选条(`accounts_page.dart:1385`)、持仓和证券的类型条(`holdings_page.dart:768`、`security_page.dart:428`)、持仓模块四页的标签条(`holding_module_tabs.dart:33`)、负债与债权页放不下时的统计卡(`debt_list_widgets.dart:652`)。
  - 内容不是一次全来的:交易记录页往下滚才加载;冲突面板要点「加载更多」;账户详情的近期交易、持仓页是上一页、下一页翻页,一次只显示一页。

### 1b. 现有选区怎么挂的

- **结论**:三个页面都是在页身包一层 `CurrentRouteSelectionArea`。这个组件只在页面过渡完成后(进入动画完成、上面的页面已退场)才真正包上 `SelectionArea`,过渡期间不包。
  / **来源**:`yucai/client/lib/core/widgets/current_route_selection_area.dart`(30–91 行);挂载处 `transactions_page.dart:427`、`report_page.dart:154`、`financial_report_page.dart:351`。
- **结论**:外壳层不挂选区是有意为之,并且有测试钉着:外壳内容区不得出现 `SelectionArea`,应用最外层(builder)也不得出现。
  / **来源**:`yucai/client/test/app/widgets/app_shell_test.dart:560–572`(「反馈1a 回归锚:AppShell 内容区无 SelectionArea(scope 在页身)」)、`yucai/client/test/app/widgets/app_chrome_test.dart`;`yucai/client/lib/core/widgets/app_chrome.dart:9–24` 的注释。
- **结论**:财务报告里的分析者备注单独是 `SelectableText`,与页身选区无关。
  / **来源**:`yucai/client/lib/report/presentation/widgets/analyst_note.dart:136`。

### 1c. 可能与选区冲突的交互

- **结论**:拖拽排序只有一处:分类管理页,用的是 `ReorderableListView.builder`,拖动只能从手柄开始(`ReorderableDragStartListener`)。全库没有侧滑删除、`DataTable`、`TableView`、裸的指针监听。
  / **来源**:`yucai/client/lib/transaction/presentation/pages/category_management_page.dart`(883、900 行)。
- **结论**:行上的右键菜单只有两处:交易行(已带「落在选中文字上就换成选区菜单」的回调)和账户卡(固定两项,没有这个回调)。债务、预算、目标卡片上是左键的「更多」按钮(`AnchoredMenu` / `MenuAnchor`)。
  / **来源**:`yucai/client/lib/transaction/presentation/pages/transactions_page.dart:1285`、`yucai/client/lib/account/presentation/pages/accounts_page.dart:1961`、`yucai/client/lib/core/widgets/debt_list_widgets.dart:2024–2072`。
- **结论**:多数列表页的整行或整卡可点(`InkWell`,或 `MouseRegion` + `GestureDetector`);首页、持仓页、持仓详情页、目标详情页、持仓表现页里有 fl_chart 图表;债务详情里有文件链接(`launchUrl`)。
- **结论**:输入框混在内容页里的有三处:设置页(`TextField`、`DropdownButton`)、证券页(行内编辑)、账户详情页(账单周期下拉、账单面板里的可编辑控件)。其余页面上的输入框都在对话框里(标签页的颜色与名称、目标详情的出资额、备份页)。
- **结论**:外壳里位于页面之上的浮层:提示条(`AppToast`,根覆盖层)、右键菜单与确认对话框(根导航)、卡片「更多」菜单(分支覆盖层)、助手悬浮钮与对话面板、命令面板(外壳层的 `Stack`)。
  / **来源**:`yucai/client/lib/app/widgets/app_shell.dart:384–398`、`yucai/client/lib/core/widgets/app_toast.dart:30–31`。

### 1d. F81 留下的接缝

- **结论**:设计包的 `ContextMenuRegion` 有三个参数:`child`、`items`、`itemsOverrideFor`。右键按下时先问 `itemsOverrideFor(全局坐标)`,返回非空就用那一组菜单,否则用 `items`;两组都空就不挂手势。菜单经根导航弹出。没有键盘快捷键,也没有计时逻辑。
  / **来源**:`yucai/packages/design_kit/lib/src/context_menu_region.dart`(27–43、95–111 行)。
- **结论**:交易记录页的 `txnSelectionMenuItemsAt` 用三条公开接口判断右键有没有落在选中的文字上:选区里有「复制」这一项(说明有选区)、落点在选区起止点围成的范围里、落点的命中路径里有文字段落。命中就给「复制」「全选」。
  / **来源**:`yucai/client/lib/transaction/presentation/widgets/txn_selection_menu.dart`(29–78 行)。
- **结论**:已知限制两条:跨多行的选区只用首末两点围成的范围判断;按住右键超过约 100 毫秒时,框架自带的选区菜单会和行菜单同时出现(机理见 3c)。
  / **来源**:同上(14–15 行);F81 设计 ADR-10。

### 1e. 会被改动波及的既有测试

- **结论**:直接相关的有:`context_menu_region_test`、`transactions_page_row_menu_test`、`transactions_page_test` 里的拖选用例、`app_chrome_test`、`app_shell_test:566`、`analyst_note_test`、`agent_audit_dialog_test`;真壳里有 `text_selection_drag_e2e_test`、`ui_txn_row_menu_test`。`full_audit_test` 走遍所有一级页面,页面结构一变它的地标断言就会受影响。
  / **来源**:`yucai/client/test/`、`yucai/client/integration_test/` 同名文件。

---

## 二、一次性探针:跨格拖选复制出来是什么样(2026-12-13)

做法:一个不入库的控件测试(探针文件留在仓库外的 `.tmp_forensics/f82_text_selection/`),一个 `SelectionArea` 里放几行 `Row`,每行三个各自独立的 `Text`;用真实的鼠标按下、拖动、抬起序列拖选,再发 Ctrl+C,读剪贴板。平台设定各跑一遍 Windows 和 Android,结果相同。局限:测试宿主、模拟指针,不是真机。

- **结论**:格与格之间、行与行之间都没有任何分隔。

  | 拖选范围 | 剪贴板里的文字 |
  |---|---|
  | 同一行里三个格子(「午餐」「-¥35.00」「12-12」) | `午餐-¥35.0012-12` |
  | 两行、每行三个格子 | `午餐-¥35.0012-12打车-¥28.0012-13` |
  | 从第一行的金额到第二行的金额 | `-¥35.0012-12打车-¥28.00` |
  | 详情页式的三对「标签 / 值」 | `账户招商银行信用卡本期欠款¥2,978.69` |

  / **对 F82 的意义**:相邻两个金额会连成一串数字(例如「¥2,978.69¥651.50」),贴出去分不清。分隔符必须由应用自己给(见 3a)。
- **结论**:鼠标单击文字不产生选区。

### 2b. 触摸长按(七个探针,2026-12-13)

做法:先后做了七次探针,都在测试宿主里用触摸指针按住不动 900 毫秒,读选中的文字。最后两次(`zz_touch_matrix_probe_test.dart`、`zz_touch_final_probe_test.dart`,日志 `probe_touch_matrix.log`、`probe_touch_final.log`)改成按在文字的第一个字上,每个用例只做一次手势,Windows、Android 两种平台设定各跑一遍,共 76 项全部通过。局限:测试宿主、模拟指针,按页面结构搭的页面,不是真实页面,也不是真机。

- **结论(定稿)**:触摸长按会选中手指下的那个字,几乎不受页面结构影响——一次性构建的滚动页、按需构建的列表(交易记录页的结构)、并排的两个滚动区、横向的筛选条,都选。唯一不选的是嵌在页面里的一次性铺开的网格里的文字。逐项结果见 2d。
- **结论**:选了一个字之后,按住不放再拖动会延伸选区。一次性构建的滚动页和按需构建的列表里都是:按住「行5」的「行」字,向右拖 30 像素后选中的是「行5」(`probe_touch_final.log`)。
- **结论**:手指按下后立刻上下拖动是滚动,不产生选区。一次性构建的滚动页和按需构建的列表里都是:拖 150 像素后页面滚动了 125 像素,没有选区(同上)。
- **结论**:平台设定不影响以上结果(Windows 与 Android 逐项相同;第一个探针里 iOS 也相同)。
- **更正说明**:前四个探针把手指按在文字控件的中心点上。列表项和网格项的宽度被撑满、文字靠左,中心点是文字右边的空白,按在空白上选不到字。于是先后写过两句错话——「在滚动区域里长按不选字」「`ListView` 里长按不选字,交易记录页是例外」——并且照第二句向用户重问过一次。第六个探针改按在第一个字上,得到上面的定稿。用户的决定(保持框架默认)两次都一样,不受更正影响;定稿的事实写在 spec 的 FR-16 里。

### 2c. 「全选」选到多少(第三个探针,2026-12-13)

做法:300 行、每行两个格子(「备注 N」「-¥N.00」),一段放在懒加载的 `ListView.builder` 里,一段放在一次性全部构建的 `SingleChildScrollView` 里。鼠标单击第一行的文字让选区拿到焦点,按 Ctrl+A,读选中的文字;再向下拖 12 屏、向上拖 6 屏,按 Ctrl+C,并记录过程中有没有抛出异常。Windows 平台设定。局限同上。

- **结论**:一次性全部构建的列表里,全选就是全部:300 行都选中了(选中文字的末尾是「备注 299-¥299.00」)。
- **结论**:懒加载的列表里,全选只选到当时已经构建出来的行:300 行里选中了前 22 行(选中文字的末尾是「备注 21-¥21.00」)。没有任何提示告诉用户这只是一部分。
  / **对 F82 的意义**:交易记录页是懒加载的。在那样的页面上,「全选」复制出去的可能只是前几十笔,用户会以为拷全了。
- **结论**:全选之后再滚动,在这个探针里没有抛出异常(上游缺陷 #124078 描述的崩溃没有复现)。真壳里要再核一次。
- **结论(容器矩阵,2026-12-13)**:按需构建的列表不分写法,全选都只选到已构建的部分。`ListView` 写死子项、`ListView.separated`、`ListView.builder`、`ReorderableListView.builder` 四种里,42 个列表项全选都只选中 22 个(首项加前 21 行),末项不在选区里;`ListView` 里再嵌一个网格时,选中的行更少(18 行)。一次性全部构建的页面全选就是全部,嵌在里面的网格和横向筛选条也在选区里。
  / **来源**:`zz_matrix2_probe_test.dart`(日志 `probe_matrix2.log`),以及更早的一次矩阵探针(日志 `probe_matrix.log`;那一次的用例在测试收尾时因为平台设定没有复位被测试框架记为失败,数据行在失败之前已经输出)。
- **各页用的是哪一种列表**:见 1a 的表(待补 26 页里 10 页一次性构建、16 页按需构建)。

### 2d. 触摸长按:容器矩阵(2026-12-13)

做法:把内容页用到的滚动结构各搭一个,按住在第一个字上 900 毫秒,读选中的文字。每个用例只做一次长按;Windows、Android 两种平台设定逐项相同。文件与日志见 2b。

| 按住的位置 | 选中的文字 |
|---|---|
| 不带网格的一次性构建滚动页;外面多包一层 `RefreshIndicator` | 首项「首」、第 5 行「行5」各选一个字 |
| `ListView`(写死子项)、`ListView.builder`、`ListView.separated`、`ReorderableListView.builder` | 「首」「行5」各选一个字 |
| 一次性构建的滚动页里嵌一个网格(写死子项的 `GridView.count`、按需构建的 `GridView.builder`) | 主流程的「首」「行5」选一个字;网格里的「格3」没有选区 |
| `ListView` 里嵌一个网格 | 主流程的「首」「行5」选一个字;网格里的「格3」没有选区 |
| 横向筛选条:`SingleChildScrollView`,或 `ListView.separated`(放得下、放不下两种) | 「片2」选一个字 |
| 并排的两个滚动区(左 `ListView.builder`,右一次性构建) | 「左0」「左10」「右0」「右10」各选一个字 |

/ **对 F82 的意义**:按各页的结构推算,内容页里长按选不了字的只有嵌在网格里的那些——首页的资产分解四卡和快捷入口四格、账户页的账户卡、证券页的证券卡、账户详情的三个信息格、债务详情和债权详情的信息格与统计格、交易记录的汇总四格。这是按结构推算的,真实页面没有逐页测,真壳或真机里要核。

### 2e. 设计阶段在真实交易页上的实测(2026-12-13)

做法:用测试夹具把交易记录页搭起来(账户「招行卡」「餐饮」「交通」,两笔支出「午餐」「打车」,列表里「午餐」在上),窗口调到 1440×1100 让两行都在屏内。每个手势单独一个用例,分 30 步移动,按下和松开都落在字的中间;读框架默认复制的结果。文件与日志在仓库外:`.tmp_forensics/f82_text_selection/zz_realrow2_probe_test.dart`、`probe_realrow2_final.log`、`probe_realrow4.log`。

| 手势 | 进了选区的文字(按屏序;图标字不显示) |
|---|---|
| 「午餐」行:日期格「1」的左上 → 金额格末字「0」的右下 | 12-12、午餐、餐饮、招、招行卡、¥35.00、招行卡。整行都在(末尾的「招行卡」是描述格下面的小字) |
| 「午餐」行:日期格首字 → 金额格末字,指针一直保持在日期那一行字的高度 | 12-12、午餐、餐饮、招、招行卡、¥35.00。小字不在内 |
| 「午餐」行:描述格开头(上沿) → 分类格结尾 | 午餐、餐饮 |
| 「午餐」行:描述「午」「餐」中间 → 同一行金额格右下 | 餐、招行卡(小字)、餐饮、招、招行卡、¥35.00 |
| 「午餐」行描述中间 → 「打车」行金额格末字 | 餐、招行卡(小字)、餐饮、招、招行卡、¥35.00;日期分隔「12 月 13 日 · 周日 · 0 笔」;12-13、打车、交通、招、招行卡、¥28.00 |
| 分类格 → 账户格 | 餐饮、招、招行卡 |
| 金额格内 | ¥35.00 |

/ **对 F82 的意义**:
- 拖选的范围由框架按指针扫过的矩形定:矩形碰到的文字段才进选区,两头的段按位置截取。所以指针一直保持在上面一行字的高度时,描述格下面的小字不进选区;「只拖描述格」而要选到小字,指针就得往下走,右边的格也就跟着进选区。
- 行里的金额不带正负号,支出行也是「¥35.00」,靠颜色区分收支。
  / **来源**:`yucai/client/lib/transaction/presentation/pages/transactions_page.dart`(`_TxTableRow.build` 里 `amount = txn.totalDebitCents`;`_formatCents`)。
- 账户格前面的头像字(账户名的第一个字)是真文字,会进选区、进复制结果。分类图标和行尾的按钮是图标字体,在复制结果里各占一个私有区字符。
- 列表项依次是:页头块、表头带(日期、交易详情、分类、账户、金额)、月份节头(年月、笔数、收入、支出)、日期分隔、行……页脚(「已全部加载 · 共 N 笔」)。全选或跨行拖选时它们都在选区里,复制出来各占行。
- 测试上的一处假象:预建区里已经构建的行,查找器默认找不到(`SliverMultiBoxAdaptorElement.debugVisitOnstageChildren` 只走可见范围),要用 `skipOffstage: false` 的查找器,或者把窗口调高。上一轮探针报「第二行找不到」是这个原因。
- 按钮上的文字、下拉里没打开的选项、搜索框的占位提示,今天都能被选中。拖过类型分段,复制得到「部收入支出转账」;按 Ctrl+A 再复制,结果里有没打开的下拉选项(「招行卡」「餐饮」「交通」「全部分类」「其他资产」「储蓄」这些)和占位提示「搜索描述…」。
  / **来源**:日志 `probe_buttons.log`。
  / **对 F82 的意义**:规格质询记录里「除按钮、输入框、下拉、图标、图表内部外全部可选」这句话,对按钮和下拉不成立。看不见的内容必须排除出选字;看得见的按钮文字怎么处理由用户裁定(设计 ADR-15)。
- 内容页及其共用部件里带文字与点击的操作件约 230 处:按钮约 80、下拉与菜单约 43、开关 13、输入框 15、分段 9、可点击的行与卡片约 50。其中不少在对话框里。框架的 Material 部件没有一个把自己排除在选区之外。
  / **来源**:脚本 `count_controls.py`(仓库外);`SDK:packages/flutter/lib/src/material` 下检索 `SelectionContainer.disabled`,没有命中。

---

## 三、Flutter 框架(本机 SDK 3.44.1 源码)

### 3a. 复制时怎么拼接文字

- **结论**:写进剪贴板的只有纯文本一种,没有富文本或表格格式。
  / **来源**:`SDK:widgets/selectable_region.dart:1575–1581`
  / **原文**:「await Clipboard.setData(ClipboardData(text: data.plainText));」
- **结论**:多段被选中的文字直接首尾拼接,不加任何分隔符。
  / **来源**:`SDK:widgets/selectable_region.dart:2814–2829`(`getSelectedContent`)
  / **原文**:「final buffer = StringBuffer(); for (final selection in selections) { buffer.write(selection.plainText); } return SelectedContent(plainText: buffer.toString());」
  / **对 F82 的意义**:格与格之间、行与行之间的分隔,应用必须自己实现。
- **结论**:每段文字只交出自己被选中的那一截;富文本里内嵌的图标或控件会变成一个占位字符(U+FFFC)。
  / **来源**:`SDK:rendering/paragraph.dart:1624–1631`、`SDK:painting/placeholder_span.dart:51`
  / **原文**:「SelectedContent(plainText: fullText.substring(start, end));」「static const int placeholderCodeUnit = 0xFFFC;」
  / **对 F82 的意义**:行里的图标被拖选进去时,复制出来的文字里会多一个看不见的字符。
- **结论**:框架的选区内容类型明确只支持纯文本。
  / **来源**:`SDK:rendering/selection.dart:196–207`
  / **原文**:「Only supports plain text.」

### 3b. 选区怎么开始

- **结论**:鼠标只有左键按下再拖动才开始选字;按下时会先清掉旧选区。拖动选字只对精确指针设备开启,触摸设备上拖动不会选字。
  / **来源**:`SDK:widgets/selectable_region.dart:647–667`、`805–811`
  / **原文**:「supportedDevices: <PointerDeviceKind>{PointerDeviceKind.mouse},」「// Drag to select is only enabled with a precise pointer device.」
- **结论**:触摸和触控笔上是长按选词,长按的时限是 500 毫秒;长按之后可以横向拖动延伸。鼠标不在长按选字的设备集合里。
  / **来源**:`SDK:widgets/selectable_region.dart:43–47`、`679–728`,`SDK:gestures/constants.dart:29`
  / **原文**:「const Set<PointerDeviceKind> _kLongPressSelectionDevices = <PointerDeviceKind>{PointerDeviceKind.touch, PointerDeviceKind.stylus, PointerDeviceKind.invertedStylus};」
  / **对 F82 的意义**:触摸屏设备上,长按页面文字会开始选字(只有嵌在页面里的一次性铺开的网格除外,见第二节 2d),这是新增的行为;需求里要不要它必须写明。
- **结论**:双击选中一个词,三击选中一段。
  / **来源**:`SDK:widgets/selectable_region.dart:763–800`
- **结论**:选区的手势区域是「半透明」的,不拦截子控件的点击;子控件的手势照常参与竞争。
  / **来源**:`SDK:widgets/selectable_region.dart:1964–1967`
  / **原文**:「behavior: HitTestBehavior.translucent」
- **结论**:`SelectionArea` 没有「只允许鼠标」的开关。
  / **来源**:`SDK:material/selection_area.dart:50–58`

### 3c. 右键菜单与那个 100 毫秒

- **结论**:Windows 上框架自带的选区菜单是「复制」「全选」两项;有选区时才有「复制」。
  / **来源**:`SDK:widgets/selectable_region.dart:298–336`
  / **原文**:「final canCopy = selectionGeometry.status == SelectionStatus.uncollapsed;」
- **结论**:右键按下就触发。落点在已有选区里,选区保留;落点在选区外,先把选区收起。
  / **来源**:`SDK:widgets/selectable_region.dart:1041–1094`
  / **原文**:「If _lastSecondaryTapDownPosition is within the current selection then keep the current selection, if not then collapse it.」
- **结论**:F81 观察到的「快速右键出行菜单、按住超过约 100 毫秒两个菜单一起出」的机理:右键的按下回调有 100 毫秒的时限。行上的手势先赢了,选区组件的回调不运行;按住超过时限,选区组件的回调照样触发,弹出它自己的菜单。
  / **来源**:`SDK:gestures/constants.dart:14`、`SDK:gestures/tap.dart:212,222`、`SDK:widgets/selectable_region.dart:453–459`
  / **原文**:「const Duration kPressTimeout = Duration(milliseconds: 100);」
- **结论**:选区菜单的按钮可以自定义:默认项从 `selectableRegionState.contextMenuButtonItems` 取,与自定义项合并后交给工具栏。
  / **来源**:`SDK:widgets/selectable_region.dart:1692–1698`

### 3d. 键盘:全选与复制

- **结论**:Ctrl+A、Ctrl+C 的快捷键是全局安装的,动作只在该选区的子树里生效;两个动作都可以被上层覆盖。
  / **来源**:`SDK:widgets/default_text_editing_shortcuts.dart:295–320`、`SDK:widgets/selectable_region.dart:348–350`
  / **原文**:「SelectAllTextIntent: _makeOverridable(_SelectAllAction(this)), CopySelectionTextIntent: _makeOverridable(_CopySelectionAction(this)),」
- **结论**:全选只能选到已经构建并且已经登记的文字。懒加载列表里还没构建的行不算在内。
  / **来源**:`SDK:widgets/text.dart:964–978`、`SDK:widgets/selectable_region.dart:2833–2837`
- **结论**:已知缺陷:在懒加载列表里按全选只选中已构建的部分,滚动之后再按会空值崩溃。缺陷单仍然开着。
  / **来源**:[flutter/flutter #124078](https://github.com/flutter/flutter/issues/124078)(#153478 被标为它的重复)
  / **原文**:「Ctrl+A selects only text within the cache range, not the whole list.」
  / **对 F82 的意义**:列表页上的「全选」要么只保证已构建的部分,要么由应用自己接管。

### 3e. 懒加载列表与滚动

- **结论**:拖到可滚动区域的边缘时,框架会一边滚动一边延伸选区。自动滚动只在选区起点落在这个滚动容器里时才启动;起点在外面、拖过容器边界时,会把容器里的内容整体选中。
  / **来源**:`SDK:widgets/selectable_region.dart:1399–1402`、`SDK:widgets/scrollable.dart:1264–1316`
  / **原文**:「If the selection starts outside of the scrollable, selecting across the scrollable boundary will act as selecting the entire content in the scrollable.」
- **结论(容器矩阵,2026-12-13)**:鼠标拖选穿过嵌在页面里的网格和横向筛选条时,选区连着过去;从网格里、筛选条里的文字上起拖也能开始选。
  / **来源**:日志 `probe_matrix.log`、`probe_matrix2.log`。
- **结论(容器矩阵,2026-12-13)**:并排的两个滚动区之间不能跨着拖选。起点在左边就只选左边,起点在右边就只选右边;全选时两边已经构建的文字都进选区。
  / **对 F82 的意义**:分类管理页在宽屏时左边是列表、右边是编辑面板,两个滚动区各选各的,拖不到对面不算缺陷。上游缺陷 #153004 描述的「有的文字要先双击才能拖选」在这组结构里没有出现。

### 3f. 页面里的输入框

- **结论**:输入框有自己独立的一套选区,页面级选区进不去它里面;输入框有焦点时 Ctrl+A 只作用于输入框。
  / **来源**:`SDK:widgets/selectable_region.dart:185–188`,框架测试 `test/widgets/selectable_region_test.dart:3618–3678`
  / **原文**:「The selection of the child selection area can not extend past its subtree, and the selection of the parent selection area can not extend inside the child selection area.」
- **结论**:要让选区里的某一块不参与选中,框架提供的办法是包一层 `SelectionContainer.disabled`。
  / **来源**:`SDK:widgets/text.dart:481–483`

### 3g. 上游缺陷:一个选区里有多个滚动容器

- **结论**:把 `SelectionArea` 放在 widget 树顶部、里面同时有 `ListView` 和别的滚动容器时,部分文字要先双击才能拖选。缺陷单开着(P2),维护者已定位根因,没有修复;社区的做法是每个可滚动的列各包一个选区。
  / **来源**:[flutter/flutter #153004](https://github.com/flutter/flutter/issues/153004)「SelectionArea with a multi-column layout does not work properly」
  / **原文**:「Place a SelectionArea at the top of the widget tree, then use a scrollable widget like ListView inside it.」「Some Text widgets need a double tap before dragging to select.」
  / **对 F82 的意义**:这是「选区按页挂」的来源;一页里如果自己就有并排的两个滚动区域,还要再细分。

### 3h. 鼠标指针与高亮

- **结论**:能被选中的文字,鼠标移上去自动变成 I 形光标;想换成别的光标,可以在页面上设 `DefaultSelectionStyle(mouseCursor: …)`。选区的高亮色也从这个样式里取。
  / **来源**:`SDK:widgets/text.dart:753–755`、`SDK:widgets/default_selection_style.dart:91–97`
  / **原文**:「The [MouseCursor] for mouse pointers hovering over selectable Text widgets. If this property is null, [SystemMouseCursors.text] will be used.」
### 3i. 设计阶段验证过的机制(2026-12-13,一次性探针)

探针与日志在仓库外:`.tmp_forensics/f82_text_selection/`,日志 `probe_design1.log` 到 `probe_design5.log`。

- **结论**:页面级的「复制」「全选」可以接管:在 `SelectionArea` 上方放一层 `Actions`,登记 `CopySelectionTextIntent`、`SelectAllTextIntent`,框架自带的两个动作就不再运行。
- **结论**:要看到每一段文字各自的选区,须在每个滚动区的里面放一个登记处(`SelectionRegistrarScope` 加一个透传的 `SelectionRegistrar`),把登记转手交给滚动区自己的处理器;放在滚动区外面只能看到滚动区合并后的一个整体。列表用 `ListView` 的子类改写 `buildSlivers` 最省事。滚动区整体那一份在拼装时剔除。
- **结论**:一次右键只出一个事件:页面级放一个只认鼠标右键、一按下就赢的手势识别器。框架自带的右键处理不再触发,左键和触摸不受影响。
- **结论**:这个识别器会压住输入框自己的右键菜单(剪切、复制、粘贴)。识别器加入手势竞争之前先看落点:命中路径里有可编辑的文本(`RenderEditable`)就不加入,输入框的菜单照旧出现。按住右键半秒,页面级仍然只有一个事件。
  / **来源**:日志 `probe_rightclick.log`(替身页面:选区里放一段文字和一个输入框)。
  / **原文**:「R15 no guard / field: grabs=1 toolbars=[]」「R15 guard / field: grabs=0 toolbars=[_SelectionToolbarWrapper,AdaptiveTextSelectionToolbar,DesktopTextSelectionToolbar,DesktopTextSelectionToolbarButton]」「R15 held: grabsWhileHeld=1 … grabsAfterUp=1」。
- **结论**:可点击的行(`InkWell`)里面的文字,第一下点击就触发了行的动作,双击、三击都不选字;不可点击的文字上,双击选中一个词,三击选中一段。上下叠着两行字的格里,三击只选中点中的那一行。
  / **来源**:日志 `probe_dblclick.log`(替身页面:选区里放一个可点击的行和一行不可点的说明)。
  / **原文**:「double click on 午饭 (inside the row): tapsAfterFirstClick=1 tapsAtEnd=2 hasSelection=false」「double click on plain text: tapsAfterFirstClick=0 tapsAtEnd=0 hasSelection=true」「triple click on plain text: tapsAfterFirstClick=0 tapsAtEnd=0 hasSelection=true」。
  / **对 F82 的意义**:规格 FR-2 原先写「页身的文字上双击选词、三击选中整个格」,在可点击的行上不成立。定为:可点击的行和卡片上单击优先,三击选中一段文字(设计 ADR-16)。
- **结论**:按需构建的列表上全选可以管到整页:全选期间把列表的缓存范围(`cacheExtent`)临时放大到一个有限的大数,所有已加载的行都会被构建,随后交给框架的全选一次选中;清掉选区后恢复。
  / **来源**:日志 `probe_design5.log`。
  / **原文**:「R8 n=2000 boost: tracked=2001 selected=2001 builtMs=1341 totalMs=1684 errors=0」「R8 n=10000 boost: tracked=10001 selected=10001 builtMs=5425 totalMs=6542 errors=0」。
  / **对 F82 的意义**:传无穷大会触发语义节点断言(「tried to set a non-finite rect」),必须用有限值。耗时与已加载的行数成正比,测试宿主里 2,000 行约 1.3 秒、10,000 行约 5.4 秒。
- **结论**:复制出来的文字可以这样拼:标记过的行(或卡片)出一行,格与格之间用制表符;标记过的格里叠着的小字用空格连接;表格式的行按横坐标排格,卡片按视觉行取格;没有标记的文字按视觉行分段,同一行里用制表符。图标字体字符(U+E000 到 U+F8FF)和 U+FFFC 剔除。表格行、卡片、详情页的标签值、标题加行四类版面逐项核对一致。
  / **来源**:日志 `probe_design5.log`(R9 各项)。
- **结论**:`RenderParagraph` 上按段读选区的接口标着「仅测试用」,产品代码不能用。
  / **来源**:`SDK:rendering/paragraph.dart:448–449`。
  / **原文**:「@visibleForTesting List<TextSelection> get selections」。
  / **对 F82 的意义**:读不到每段文字的选区,只能走登记处这条路。
- **结论**:全选期间建完行的开关可以收在 `ListView` 子类的内部(改写 `build`,以及缓存范围的取值),调用点只换一个类名;从滚动过的位置再全选,结果一样。
  / **来源**:日志 `probe_design6.log`。
  / **原文**:「R12 again from a scrolled position: pieces=300 selected=300 errors=0」。
- **结论**:全选之后又加载 50 行、滚到末尾、再全选一次、再清掉,全程零报错;新加载的行在第二次全选之前不在选区里。
  / **来源**:日志 `probe_design7.log`。
  / **原文**:「R13 after 50 more rows: pieces=350 selected=300 errors=0」「R13 after second select-all: pieces=350 selected=350 errors=0」。
  / **对 F82 的意义**:规格 FR-10 第三个场景之后的这条路,不会撞上 3d 里那个没修的缺陷。
- **结论**:把下拉按钮和输入框用 `SelectionContainer.disabled` 包起来之后,全选不再选到没打开的下拉选项和输入框的占位提示,页身上别的文字照常被选中。不包的时候,这两样都会被全选复制走。
  / **来源**:日志 `probe_dropdown.log`(替身页面:`DropdownButton` 加一个带占位提示的 `TextField`)。
  / **原文**:「R14 wrapped=false/false … hasOptionB=true hasOptionC=true hasHint=true hasBody=true」「R14 wrapped=true/true clipboard=“正文一行” hasOptionB=false hasOptionC=false hasHint=false hasBody=true」。

---

## 四、同类记账软件

### 4a. GnuCash

- **结论**:账户页的数值到 5.16 才可以选中复制;账户名可以用 Ctrl+C 复制。账本里的复制是把整笔交易(或一条分录)当作对象,不是把行上的文字拷出来。
  / **来源**:[GnuCash NEWS](https://github.com/Gnucash/gnucash/blob/stable/NEWS)(5.16、5.15 条目)、[GnuCash 指南附录 B](https://wiki.gnucash.org/docs/C/gnucash-guide/appendixb.html)
  / **原文**:「Numeric values may now be selected to copy in the Accounts page.」「first use Ctrl+C to copy the destination account name ("account B") to the clipboard.」
  / **未证实**:账本单元格里能不能自由拖选文字(官方手册没有记载)。

### 4b. Actual Budget(桌面版,Electron)

- **结论**:交易表的文字默认可以选中(只有两处斜体提示文字被显式设成不可选);右键出来的是它自己的操作菜单(复制副本、删除、关联计划等),作用于选中的交易行。
  / **来源**:[actualhq/actual `packages/desktop-client/src/components/transactions/TransactionsTable.tsx:744、1899`](https://github.com/actualbudget/actual)、`useTransactionRowContextActions.ts:19–58`
  / **原文**:「userSelect: 'none',」
  / **未证实**:侧栏等外壳部分是否设成不可选。

### 4c. Firefly III(网页)

- **结论**:自己的样式表里没有任何 `user-select` 覆盖,表格和正文保持浏览器原生的可选中;复制出来的形状就是浏览器的形状(见第五节)。
  / **来源**:[firefly-iii/firefly-iii `resources/assets/v3/sass/app.scss`](https://github.com/firefly-iii/firefly-iii)

### 4d. KMyMoney、MoneyManagerEx、Skrooge、HomeBank

- **结论**:官方手册里都没有「列表文字可拖选、可复制」的记载,只记载了右键操作菜单和导出(HTML、CSV 等)。
  / **来源**:[KMyMoney 手册](https://docs.kde.org/trunk_kf6/en/kmymoney/kmymoney/details.ledger.actions.html)、[MoneyManagerEx 手册](https://github.com/moneymanagerex/moneymanagerex/blob/master/docs/en_US/index.html)、[Skrooge 手册](https://docs.kde.org/trunk_kf6/en/skrooge/skrooge/main-concepts.html)、[HomeBank 快速指南](https://www.gethomebank.org/en/quickstart.php)
  / **原文**(Skrooge):「Export the table as a stand-alone file. Supported formats are .pdf, .csv, .html, .SVG, .odt or .txt.」
  / **未证实**:它们的单元格级复制行为。

---

## 五、网页标准与桌面应用惯例

### 5a. 跨表格选区的文字形状

- **结论**:网页标准规定:同一行的单元格之间是一个制表符(U+0009),行与行之间是一个换行(U+000A)。
  / **来源**:[WHATWG HTML Standard §3.2.7 innerText 的「rendered text collection steps」](https://html.spec.whatwg.org/multipage/dom.html#the-innertext-idl-attribute)
  / **原文**:「If node's computed value of 'display' is 'table-cell', and node's CSS box is not the last 'table-cell' box of its enclosing 'table-row' box, then append a string containing a single U+0009 TAB code point to items.」「If node's computed value of 'display' is 'table-row', and node's CSS box is not the last 'table-row' box of the nearest ancestor 'table' box, then append a string containing a single U+000A LF code point to items.」
  / **对 F82 的意义**:这是用户在浏览器里复制表格时习惯的形状;贴进 Excel 或其它表格软件时,每个格子各归各位。
  / **未证实**:浏览器复制时富文本格式的内部序列化源码(只核了纯文本的规范)。
- **结论**:Qt、GTK、wxWidgets 的表格与树控件文档里都没有内建的「整行复制成制表符分隔的文本」,工具包层面没有标准;唯一接近标准的是上面这条网页惯例。
  / **来源**:[Qt QTableView](https://doc.qt.io/qt-6/qtableview.html)、[GTK4 TreeView](https://docs.gtk.org/gtk4/class.TreeView.html)、[wxWidgets wxGrid](https://docs.wxwidgets.org/3.2/classwx_grid.html)

### 5b. 「外壳不可选、正文可选」

- **结论**:网页规范里默认是可选的,不可选要显式声明。
  / **来源**:[W3C CSS UI Level 4 §6.1](https://www.w3.org/TR/css-ui-4/#content-selection)
  / **原文**:「none The UA must not allow selections to be started in this element.」
- **结论**:有 Electron 桌面应用把标题栏设成不可选、正文保持可选的先例(VS Code 的标题栏样式)。只核到这一个例子,够不上「通行做法」。
  / **来源**:[microsoft/vscode `src/vs/workbench/browser/parts/titlebar/media/titlebarpart.css:25–26`](https://github.com/microsoft/vscode)
  / **原文**:「user-select: none; -webkit-user-select: none;」
  / **未证实**:Electron 官方文档里有没有这条建议(没找到条目)。

---

## 六、Flutter 官方指导

- **结论**:官方文档建议给「整个页面的正文」包一层选区。
  / **来源**:`SDK:material/selection_area.dart:26–28`、[api.flutter.dev SelectionArea](https://api.flutter.dev/flutter/material/SelectionArea-class.html)
  / **原文**:「To enable selection for a specific screen, consider wrapping the body of the [Route] with a [SelectionArea].」
- **结论**:官方承诺的选字入口只有两个:鼠标按住左键拖动;触摸设备上长按。
  / **来源**:`SDK:widgets/selectable_region.dart:59–62`、[api.flutter.dev SelectableRegion](https://api.flutter.dev/flutter/widgets/SelectableRegion-class.html)
  / **原文**:「users can select widgets by holding the mouse left-click and dragging across widgets, or they can use long press gestures to select words on touch devices.」
- **未证实**:官方 cookbook 或 Material 指南里没有找到专门讲 `SelectionArea` 的页面。

---

## 七、未能证实的点

- 触摸长按开始选字的行为只在测试宿主里、按结构搭的页面上核过(第二节 2d),真实页面和真机都没有核:各内容页在自己的真实结构下长按是否都选中一个字、嵌在网格里的文字是否都不选,要在真壳或真机里逐页确认;长按之后系统自带的选区手柄和工具栏长什么样没有看。
- `SelectionArea` 与拖拽排序、图表、侧滑控件同处一页时有没有官方记载的限制:没找到文档或权威缺陷单,只能从手势竞争类推。
- 「多段文字无分隔符拼接」有没有对应的官方缺陷单或修复计划:行为已由源码证实,缺陷单编号没有锁定。
- 浏览器复制时富文本格式的序列化源码;Electron 官方文档里「外壳不可选」的建议条目。
- GnuCash 账本、KMyMoney、MoneyManagerEx、Skrooge、HomeBank 的单元格级复制行为;Actual Budget 的侧栏是否不可选;Firefly III 的右键是否被自定义菜单拦截;Manager、Quicken Simplifi 没有找到一手资料。
