# F89 code-ledger

> 执行记录。任务计划见 [code-plan.md](code-plan.md),需求见 [spec.md](spec.md)。执行方式是本会话逐任务做(用户 2026-12-28 选定),工作树 `.claude/worktrees/r21-f89`,分支 `feature/r21-f89`,基点本地 main `50dbcf5e`。终评之后做了一轮修复,提交 `88f70a2e`(目标表单保存失败提示 + 远端 `aborted` 映中文),经过见下面「终评与修复轮」。

## 基线(2026-12-28,工作树 r21-f89)

| 项 | 结果 |
|---|---|
| 服务端 | `go build ./...` 通过;`go test ./... -count=1` 67 个包全过、零失败(主检出与工作树各量一次,相同) |
| 客户端全量 | `flutter test --no-pub`:`+4499 ~1 -3`。3 条红是存量(`test/assistant/data/tools/` 的信用卡占用断言),与本票无关 |
| `dart analyze` | 767 条 = 20 error + 39 warning + 708 info(三级都数,解析条数 = 尾行总数)。注意 warning 顶格打在输出最前面、error 与 info 缩进,数的时候前导空白可有可无 |
| `ui_check` | 基点上就是 exit 1:基线文件早于 F77,实测 2222 对基线 2205,多出的 17 条是 F77 的(`core/widgets/debt_detail_widgets.dart` 字号 +3、圆角 +1、间距 +1;`debt/presentation/widgets/early_settlement_dialog.dart` 字号 +12)。本票的闸 = 输出与基点逐行相同 |

原始输出在 `%TEMP%\calends-research\findings\f89-baseline\`。

## 执行中的裁定

- 任务 1:`Assert` 对「有 presence 且未置位」的请求字段跳过(不要求置位、不核对)——proto optional 的未置位是合法的「不发」信号,处理函数把它映射成 nil 是对的。代价:Fill 若漏填某个 optional 字段,往返测试不会报;由辅助件自测 `TestFill_SetsEveryFieldNonZero` 守着 Fill 本身。
- 任务 1:Fill 给枚举字段都取第一个非零取值,两个枚举字段之间不保证互不相同(计划原文写「互不相同」)。代价:无——枚举的取值覆盖由各处理函数自己的用例管(例如 FR-2 的先息后本)。
- 任务 2:`debtService` 接口里列了 `SetCashRecorder`。它不在处理函数的调用路径上,但既有用例(`debt_handler_test.go:522`,F36)经 `h.service` 字段给服务接现金记录器,抽接口后不列就编译不过。代价:无,接口只为测试能换假实现,行为零变化。
- 任务 2:应用层用例的期表从 `repo.replacedFuture` 读,不从 repo 副本的 `Schedule` 读。`UpdateDebt` 重排后 repo 副本里只剩冻结期,未来期走 `ReplaceFutureSchedule`。用例「利息减免进期表」首跑红是我读错了容器,不是产品缺陷——应用层现状已满足 FR-1、FR-2(与计划预期一致)。

## 往返测试查出的缺口

本票不修这里查出的缺口(范围只在六处),记下来待立票;没有就写没有。

- 任务 3(账户更新处理函数,`AccountHandler.UpdateAccount`):没有查出缺口。37 个请求字段全部到达应用层请求,`id → AccountID`、`parent_id → ParentID` 两处只是名称不同(Alias),没有豁免项。
- 任务 2(债务更新处理函数):修复后没有查出缺口(修复前缺的 `interest_waived_cents` 就是 FR-1 本身)。
- 任务 4(预算更新处理函数,`BudgetHandler.UpdateBudget`):没有查出缺口。4 个请求字段(含条目里的 `account_id`、`planned_amount_cents`、`notes`)全部到达应用层请求;`id → BudgetID`、`items.account_id → AccountID` 两处只是名称不同(Alias),没有豁免项。
- 任务 5(目标更新处理函数,`GoalHandler.UpdateGoal`):没有查出缺口。8 个请求字段全部到达应用层请求;`id → ID`、`linked_account_ids → LinkedAccountIDs`、`linked_debt_ids → LinkedDebtIDs` 三处只是名称不同(Alias),没有豁免项。
- 任务 10(客户端四个远端数据源,参数 → 请求):没有查出缺口。债务 19 个、预算 4 个、目标 8 个请求字段全部由参数置位,没有豁免项;账户 37 个里只有 `chart_code` 豁免——`UpdateAccountParams` 没有这个参数,客户端没有任何改科目编码的入口(`lib` 里 `chartCode` 恒为空串,是休眠列),属于有意不发。`isSystem` / `clearCreditScheduleDays` 是本机专用参数,proto 里没有对应字段,不在核对范围。

服务端四个处理函数里,丢字段的只有 `DebtHandler.UpdateDebt`(即 FR-1、FR-2 本身,任务 2 已修);本票范围外的新缺口没有查出来。

## 变异核对

工具:`%TEMP%\calends-research\tools\f89_mutate.py`(先原样跑一遍基线,不绿不动;每个变异按字节替换单行锚点、锚点恰好命中一次才动;跑完恢复原字节并比对;编译不过的变异不算杀死)。日志在 `findings\f89-baseline\task-*-mutation.txt`。

### 任务 2

- 处理函数两处修复的「先红后绿」:修复前跑 `internal/debt/adapter/driving/grpc`,`TestUpdateDebt_RoundTrip_AllFieldsReachApplication` 只报一条 `interest_waived_cents: 应用层是空指针(请求里是 18)`,`InterestWaiverReachesApplication`、`InterestWaiverClearReachesApplication` 同因红,`InterestFirstAmortizationIsRecognized` 报「应用层应收到的摊还方法是「先息后本」(4),实际 0」;两条「保持现状」用例修复前就绿。修复后 30/30(`%TEMP%\f89_t2_red.txt`、`f89_t2_green.txt`)。
- 应用层两条用例一次就绿,做了四个变异,全部被点名的那条杀死(`task-2-mutation.txt`):

| 变异(`service.go`) | 杀死它的用例 |
|---|---|
| M1 `regenerateFuture` 不应用利息减免 | `TestUpdateDebt_InterestWaiverReschedulesSchedule` |
| M2 `UpdateDebt` 忽略请求里的摊还方法 | `TestUpdateDebt_InterestFirstRegeneratesSchedule` |
| M3 不把减免写回表头 | `TestUpdateDebt_InterestWaiverReschedulesSchedule` |
| M4 减免变了也不重排 | `TestUpdateDebt_InterestWaiverReschedulesSchedule` |

### 任务 3

- 往返测试一次就绿,做了四个变异(都在 `UpdateAccount` 里),全部被 `TestUpdateAccount_RoundTrip_AllFieldsReachApplication` 杀死(`task-3-mutation.txt`):丢掉备注(`Notes` 置 nil)、丢掉开户日期(`OpeningDate` 置 nil)、父分类换成别的 UUID、丢掉状态(`statusPtr(nil)`)。
- 辅助件两处修复是先补自测(红:`Timestamp 对 time.Time` 子用例失败、`TestIsSet_ZeroIntDoesNotPanic` panic)再修(绿),见提交 1f915161。

### 任务 4

- 往返测试一次就绿,做了三个变异(都在 `UpdateBudget` 里),全部被 `TestUpdateBudget_RoundTrip_AllFieldsReachApplication` 杀死(`task-4-mutation.txt`):丢掉条目备注、丢掉币种、丢掉条目计划金额。
- 辅助件再补一处(repeated 元素按单值逐个核对):先补自测(红:panic `cannot convert message to list`)再修(绿),见提交 e5a92991。

### 任务 5

- 往返测试一次就绿(声明接口后只报两处名称对不上,补 Alias 即绿)。做了四个变异(都在 `UpdateGoal` 里),全部被 `TestUpdateGoal_RoundTrip_AllFieldsReachApplication` 杀死(`task-5-mutation.txt`):不带版本号(计划点名的变异,`Version` 置 0——删掉那一行编译不过)、丢掉备注、截止日期换成别的日子、丢掉关联债务。
- 服务端全量(任务 5 第 4 步):`go build ./...` 通过,`go test ./... -count=1` 70 个包全过、零失败(基线 67 + `internal/shared/testutil/protofields`、账户与预算两个处理函数包这三处新增测试;目标处理函数包本来就有测试)。

### 任务 6

- 「编辑提交带上原有的联系人与合同编号」先红后绿:修复前 `contact` 实际是空串(期望「张三」),`%TEMP%\f89_t6_red.txt`;修复后全文件 107 条全过(105 既有 + 2 新增)。「新建提交的联系人与合同编号为空」修复前后都绿(钉现状)。
- 做了三个变异(`debt_form_page.dart`,`task-6-mutation.txt`):编辑不带联系人、编辑不带合同编号,都被编辑那条杀死;新建夹带联系人,被新建那条杀死。

### 任务 7

- 「编辑态币种下拉禁用」先红后绿:修复前下拉可选(`%TEMP%\f89_t7_red.txt`);修复后 `test/account/presentation/pages` 221 条全过。另两条(传入 existing 但 id 为空仍可选、新建态可选)钉现状。
- 做了两个变异(`account_form_page.dart`,`task-7-mutation.txt`):编辑态仍可选,被编辑那条杀死;一律禁用,被另两条杀死。
- `ui_check`:输出与基线逐字相同(基点上就是 exit 1,本票零新增);三个改动文件 `dart analyze` 5 条 info,与基线里这三个文件的条数相同。

### 任务 8

- 「保存时带回既有条目的备注」与「删掉一行后保存,被删的条目不再提交,留下那行的备注还在」先红后绿(修复前条目备注被写成空串);「新增一行的备注为空」修复前后都绿(钉现状)。修复后全文件 19 条全过。
- 做了三个变异(`budget_form_page.dart`,`task-8-mutation.txt`),全部被杀:

| 变异 | 杀死它的用例 |
|---|---|
| B8-1 回填时丢掉备注 | 「保存时带回既有条目的备注」(「删掉一行后保存…」同红) |
| B8-2 提交时按旧下标取备注(删行后错位) | 「删掉一行后保存,被删的条目不再提交,留下那行的备注还在」 |
| B8-3 新增的行夹带备注 | 「新增一行的备注为空」 |

### 任务 9

- 五个文件的新用例都是先红(编译失败:`GoalView` 没有 `version`、`UpdateGoalRequested` 没有 `notes` / `version`,`%TEMP%\f89_t9_red.txt`)后绿(`test/goal test/binding` 359 条全过)。
- 做了七个变异(`task-9-mutation-*.out`),全部被杀:
  - bloc 不把版本号交给仓库(计划点名的变异)→ bloc 的「透传 notes 与 version」与表单的「编辑提交带原版本号与原备注」两条都红;
  - bloc 不把备注交给仓库 → 同上两条红;
  - 表单提交不带备注 → 表单「带原版本号与原备注」红;
  - 表单把未知版本号(0)原样带出去 → 表单「未知时不带版本号」红;
  - 本机库读出的视图不带版本号 → 本机库「读出的目标带版本号」红;
  - 远端 DTO 映射不带版本号 → 远端「goalDtoToView 带版本号」红;
  - 镜像仍写死 1 → 「镜像带真实版本号」红。
- 静态检查:`dart analyze lib/goal lib/binding/data/mirror_mappers.dart test/goal …` 逐条对基线,本范围基线 39 条(0 error + 3 warning + 36 info)、现在 39 条,零新增(新 bloc 用例里两处 const 写法按分析器提示调整过)。

### 任务 10

- 辅助件 `expectAllFieldsSet` 先红(文件不存在、编译失败)后绿(4 条自测);自测顺手抓到样本把 `monthly_mode` 取成首枚举值。做了四个变异(不查默认值、不查 exempt 理由为空、不查 exempt 拼错、放过空 repeated),全部被自测杀死(`task-10-mutation-helper.out`;第四个一开始存活——没置位的 repeated 是 null、走不到「空列表」分支——补了「显式传空列表」的断言后才杀死)。
- 四个数据源各做一个变异,全部被点名的那条 FR-8 用例杀死(`task-10-mutation-*.out`):目标请求不带备注(计划点名的变异)、债务不带联系人、账户不带备注、预算条目不带备注。
- 第 3 步(只提请求构造方法、行为不变):四个数据目录既有 274 条全过;第 4 步后四个测试文件加辅助件自测共 58 条全过,`test/debt/data test/budget/data test/goal/data test/account/data test/support` 共 282 条全过;静态检查逐条对基线零新增。

## 顺带发现

前两条是任务 9 第 0 步读上行写入时查到的,后六条是终评前后查到的。都不是 F89 引入的,本票不修,建议立票或另议。

- **预算的镜像同样把版本号写死成 1**(`mirror_mappers.dart` 的 `mirrorBudgetToRow`;`BudgetView` 没有版本号)。目标这边同一条链路的后果已查清:上行按本机行的版本号分 CREATE / UPDATE(`grpc_offline_sync_port.dart`),服务端按上行载荷里的版本号裁决冲突(`internal/sync/application/service.go`,不高于服务端版本就判冲突);镜像来的行写死 1,离线编辑一次才到 2,服务端版本更高的就被判「版本冲突」。预算是否同病没有实测,本票范围外,建议立票核查。
- **修复前绑定态在线编辑目标恒被拒**:远端数据源 `updateGoal` 送 `version: 0`,服务端 `UpdateGoal` 的乐观锁要求相等(目标版本从 1 起)。用户平时是游客模式,所以没撞上;本票修掉了。
- **账户 / 预算表单保存失败同样没有提示**(终评之后补看):`budget_form_page.dart` 与 `account_form_page.dart` 的 `listenWhen` 都不放行错误状态,整页没有错误提示;存量,F89 没让它们变更糟。建议照目标表单的范式立一张票。
- **服务端 `tests/` 下多处命名内存库没有钉成单连接**(终评发现):`goal_integration_test.go` 的 `TestGoalCRUD` 在机器负载高时偶发失败(`ent: goal not found`),评审者点到 `goal` / `budget` / `account` / `transaction` / `debt` 五个文件同样写法;我在 `tests/` 里数到 18 个打开命名内存库的文件、只有 `networth_multicurrency_integration_test.go` 一个自己调了 `SetMaxOpenConns(1)`(别的可能经共用的辅助函数设了,没有逐个核)。F89 没碰 `tests/`。建议立票。
- **服务端 `SyncAllGoals` 每次进度同步都给未完成的目标加版本号**(终评发现):与本票接上的乐观锁叠加后,绑定在线用户表单开着跨过一次调度,保存就会被拒(本票修复后提示「数据已过期」),离线编辑一推可能被判冲突。同步设计问题,另议。
- **绑定在线远端写降级到本地时可能被本地校验拒绝**(终评发现):远端写遇网络失败降级到本地,而表单的版本号来自服务端、本地镜像行可能滞后一拍;窗口极窄,修复前同一条路径上行时同样冲突、只是晚一步。另议。
- **账户备注 / 卡号尾号 / 黄金品种绑定在线时经编辑清不掉**(终评发现):远端数据源 `_applyUpdateFields` 把空串当「不发」;游客模式走本机、能清。存量,建议立票。
- **账户币种不在 8 项列表里时下拉断言**(终评发现):存量,调试版里编辑这类账户会断言。建议立票。

## 验收核对

写之前逐条到测试文件里核实点名的用例与断言真的存在(`f89_accept_verify.py`,51 项全中)。

| 需求 | 钉住它的测试(文件里核实过) | 先红后绿 / 变异 |
|---|---|---|
| FR-1 债务编辑带的利息减免进到重排后的期表 | 服务端处理函数:`debt_handler_update_test.go` 的 `TestUpdateDebt_RoundTrip_AllFieldsReachApplication`、`TestUpdateDebt_InterestWaiverReachesApplication`、`TestUpdateDebt_InterestWaiverClearReachesApplication`;应用层:`service_test.go` 的 `TestUpdateDebt_InterestWaiverReschedulesSchedule`(总利息 327973 − 50000 = 277973,首期利息 0) | 处理函数三条修复前红;应用层用例 M1、M3、M4 三个变异杀死 |
| FR-2 编辑选「先息后本」按新方法重排 | `TestUpdateDebt_InterestFirstAmortizationIsRecognized`、`TestUpdateDebt_UnspecifiedAmortizationKeepsCurrent`(处理函数);`TestUpdateDebt_InterestFirstRegeneratesSchedule`(应用层:6 期各 6.00 元利息、末期本金 600.00 元) | 前者修复前红;应用层用例 M2 杀死 |
| FR-3 借款编辑带回联系人与合同编号;新建为空 | `debt_form_page_test.dart` 的「编辑提交带上原有的联系人与合同编号(F89 FR-3)」(断言 `named![#contact] == '张三'`、`[#contractRef] == 'HT-001'`)与「新建提交的联系人与合同编号为空(F89 FR-3)」(两项都是 `''`) | 编辑那条修复前红;D1–D3 三个变异杀死 |
| FR-4 账户编辑态币种置灰;复制 / 另存与新建态可选 | `account_form_degraded_test.dart` 的「⑥ 编辑态币种下拉禁用,显示原币种(F89 FR-4)」(`dd.onChanged` 为 null、`initialValue == 'USD'`)与「⑦ 传入 existing 但 id 为空(复制 / 另存)→ 币种下拉可选」;`account_form_page_test.dart` 的「新建态币种下拉可选(F89 FR-4)」 | ⑥ 修复前红;A7-1、A7-2 杀死 |
| FR-5 预算保存带回条目备注;删行不复活;新增行为空 | `budget_form_page_test.dart` 的「保存时带回既有条目的备注(F89 FR-5)」(`items![1].notes == '双十一'`)、「删掉一行后保存,被删的条目不再提交,留下那行的备注还在(F89 FR-5)」(`items!.single.notes == '双十一'`)、「新增一行的备注为空(F89 FR-5)」(`items![1].notes` 为 null) | 前两条修复前红;B8-1–B8-3 杀死 |
| FR-6 目标编辑带版本号与备注 | 远端映射 `goal_remote_ds_test.dart`「goalDtoToView 带版本号(F89 FR-6)」;本机库 `goal_local_ds_update_test.dart` 四条(读出带版本号、编辑后备注不变版本号加一、版本号不一致拒绝、空备注仍空);镜像 `mirror_goal_version_test.dart` 两条(真实版本号、未知仍写 1);bloc `goal_bloc_test.dart`「UpdateGoalRequested 把 notes 与 version 透传给仓库(F89 FR-6)」;表单 `goal_form_page_test.dart`「编辑提交带原版本号与原备注(F89 FR-6)」(`named![#version] == 3`、`[#notes] == '年底'`)与「加载到的目标没有版本号(0 = 未知)时编辑不带版本号」(`[#version]` 为 null);服务端应用层 `goal/application/service_test.go` 的 `TestUpdateGoal_KeepsNotesAndBumpsVersion`(请求的备注写回、版本号加一)与 `TestUpdateGoal_StaleVersionRejected`(版本号对不上就拒绝、不覆盖) | 客户端全部先红(编译失败)后绿;G9-1–G9-7 七个变异杀死;服务端两条一次就绿,S-1–S-3 三个变异杀死 |
| FR-6「版本过期」场景:提示数据已过期、不覆盖(终评补的) | 表单 `goal_form_page_test.dart` 的「保存被拒时提示「数据已过期」、留在表单、可再保存(F89 FR-6)」(错误文案出现、表单没有被 pop、输入还在、再点保存再发请求、成功后才 pop)与「保存失败后再收到 GoalDetailLoaded 不会 pop(F89 FR-6)」;仓库 `goal_repository_impl_test.dart` 三条(服务端 `aborted` →「数据已过期，请刷新后重试」、网络不通仍降级本地、别的 gRPC 错误不改文案);「不覆盖」由本机库「版本号不一致时拒绝并提示数据已过期(F89 FR-6)」与服务端应用层 `TestUpdateGoal_StaleVersionRejected` 钉住 | 表单两条与仓库「aborted」一条先红(文案没出现 / 英文原话)后绿;F-1–F-3、R-1–R-2 五个变异杀死 |
| FR-7 服务端四个更新接口的全字段置位往返测试 | `protofields_test.go` 自测(`TestFill_SetsEveryFieldNonZero`、`TestAssert_PassesOnFaithfulCopy`、`TestAssert_RepeatedElements`、`TestIsSet_ZeroIntDoesNotPanic` 等);`TestUpdateAccount_RoundTrip_AllFieldsReachApplication`(37 字段)、`TestUpdateBudget_RoundTrip_AllFieldsReachApplication`(4 字段含两条条目)、`TestUpdateGoal_RoundTrip_AllFieldsReachApplication`(8 字段) | 辅助件三处修复各自先红后绿;A1–A4、B1–B3、G1–G4 十一个变异杀死 |
| FR-8 客户端四个数据源的全字段置位往返测试 | `test/support/proto_fields_set_test.dart` 四条自测;`debt_remote_ds_test.dart`、`account_remote_ds_test.dart`、`budget_remote_ds_test.dart`、`goal_remote_ds_test.dart` 各一条「…的每个参数都进了请求(F89 FR-8)」 | 辅助件先红后绿,H-1–H-4 杀死;四个数据源 G10-1–G10-4 杀死;规格点名的「目标数据源丢掉版本号」另做 G10-5,被目标那条杀死(`Expected Int64(3)` / `Actual Int64(0)`) |
| FR-9 不动接口定义;质量门不退 | `git diff main -- yucai/proto` 为空(0 行);门的数字见下面「收尾的门」 | — |

## 终评与修复轮(2026-12-28)

全新上下文的评审者看了整条分支(`50dbcf5e..b5af6b77`,评审包之外自己补读了 a43900cd),结论「修完之后可以合并」:没有 Critical,一条 Important,十条 Minor,十三条「评审判不了、留给主会话定」的。原始报告在 `%TEMP%\calends-research\findings\f89-final\final-review.md`。按影响重新分级后只做一轮修复,提交 `88f70a2e`:

- **修了(Important)**:目标表单吞掉保存失败。`BlocConsumer` 的 `listenWhen` 只放行两种加载态,`GoalError` 进不了监听,整页没有提示:保存被拒(版本过期、网络等)时转一下圈就回到可编辑,`_submitted` 停在 true。规格 FR-6「版本过期」场景写的是「提示数据已过期,不覆盖」——「不覆盖」做到了,「提示」没有;对游客 / 离线用户这是本票新引入的可感知变化(以前不校验、直接存上)。修法照借款表单的范式(`debt_form_page.dart` 的错误分支):`listenWhen` 放行 `GoalError`,监听开头加错误分支(清 `_submitted` + `AppToast` 错误提示),留在表单可重试。两条表单用例先红(文案没出现)后绿;「保存失败后再收到 GoalDetailLoaded 不会 pop」专门钉住清 `_submitted` 那一行(变异 F-2 只被它杀死)。
- **改判后一并修了(评审定为 Minor,按影响改判 Important)**:仓库实现把服务端乐观锁冲突(`codes.Aborted`)兜成英文原话 `optimistic lock conflict: expected version N, got M`。FR-6「版本过期」场景括号里写明「服务端既有的乐观锁」,绑定在线正是这条场景的另一半;表单会提示之后,用户看到的就是这句英文。加一个 `aborted → ServerFailure('数据已过期，请刷新后重试')`,与本机校验同一句话。三条仓库用例先红后绿,另两条钉住「网络不通仍降级本地」「别的 gRPC 错误不改文案」。副作用:`goal_form_page.dart:28` 的 `app_toast` import 原是基线里的一条 unused_import 警告,现在用上了,`dart analyze` 少 1 条。
- **变异核对**(日志 `final-fix-mutation-form.txt`、`final-fix-mutation-repo.txt`):F-1 不放行 `GoalError`(两条表单用例杀)、F-2 失败分支不清 `_submitted`(「不会再 pop」那条杀)、F-3 不弹 toast(两条杀)、R-1 `aborted` 不映中文、R-2 映成的文案不是本机那句(都是仓库「aborted」那条杀),五个全部被杀。
- **没有修、记作延后小项的**(八条,与 SDD 台账的 `Final: minor (deferred)` 行一一对应,都不影响本票的六处修复;下一张接入往返测试的票之前先做两个辅助件的收紧):
  1. `protofields.Assert` 对「有 presence 但未置位」的字段一律跳过,只该放行真 oneof 的成员;Fill 的自测只拿债务请求当样本(四个请求实测触发数为 0)。
  2. `isSet` 对「显式置成零值」报的是「请求里未置位」,提示误导。
  3. `debtService` 接口为既有测试列入了不在调用路径上的 `SetCashRecorder`。
  4. `expectAllFieldsSet` 不递归进 message / repeated 元素(现在只影响 `BudgetItemInput` 的未来字段)。
  5. `goal_event.dart` 的类注释「全可选覆盖」对远端不成立(远端 null = 清空)。
  6. 预算行上的备注跟着分类 chip 走:既有条目换分类后带着原备注提交(规格沉默,建议立票)。
  7. 本机数据源「备注为空的目标编辑后仍为空」分不开「null = 保留」与「null = 写空」。
  8. 账户 ⑥「显示原币种」只断言 `initialValue`,没断言界面上渲染出 `USD`。
- **评审判不了、主会话定的**:十三条,逐条记在 SDD 台账的 `Final: Ruling:` 行;其中「账户 / 预算表单的保存失败提示路径」评审者没看,主会话补看了——两张表单同样没有提示(存量),现在顺手补还是另立票交给用户定。
- **台账**:评审指出「变异核对」缺任务 8 一节,已补。评审另指出计划里对 mocktail 机制的描述不准确:真实规则是桩里没写的命名参数按接口缺省值字面匹配(评审者读了 mocktail 1.0.5 的源码);本票把九处桩全补成 `any(named:)` 的处置仍然稳妥。

## 收尾的门(合并前,工作树 `r21-f89`;原始输出在 `%TEMP%\calends-research\findings\f89-final\`,修复前的四份另存为 `pre-fix-a43900c-*.txt`)

| 门 | 基线 | 终评修复前(`a43900c`) | 终评修复后(`88f70a2e`) | 结论 |
|---|---|---|---|---|
| 服务端 `go build ./...` | 通过 | 通过 | 没有改服务端,沿用左列 | 相同 |
| 服务端 `go test ./... -count=1` | 67 个包全过 | 70 个包全过、零失败 | 没有改服务端,沿用左列 | 多的 3 个是本票新增的测试包(辅助件、账户与预算两个处理函数包) |
| `git diff main -- yucai/proto` | — | 0 行 | 0 行 | 接口定义零改动 |
| 客户端 `flutter test --no-pub --reporter expanded` | `+4499 ~1 -3` | `+4525 ~1 -3` | `+4530 ~1 -3` | 多出的 31 条正是本票新增的用例(26 + 终评修复轮的 5);失败仍只有基线那三条(`test/assistant/data/tools/` 的 `accounts_list_tool_test.dart` 两条、`tools_caliber_test.dart` 一条,名字相同);跳过的数相同 |
| `dart analyze` | 767 = 20 error + 39 warning + 708 info | 767,逐消息相同 | 766 = 20 error + 38 warning + 708 info | 整份输出逐消息对比(`f89_an_compare.py`)对修复前只少 1 条:`goal_form_page.dart:28` 的 unused_import(app_toast)——修复后这个 import 用上了;零新增 |
| `ui_check` | exit 1(基线文件早于 F77) | exit 1,输出与基线逐字相同 | exit 1,输出与基线逐字相同 | 本票零新增;`tool/ui_check_baseline.json` 对 main 零差异 |

## 收口(2026-12-28)

- 集成方式用户经选项卡选「合回本地 main,不推送」(没选「保留分支,先不合并」与「合并并推送到远端」);选它即接受那三条存量红。同一张卡上的另三件都选了推荐项:账户 / 预算表单保存失败没有提示 → 另立票;执行与终评查出的九件存量问题全部登记进 R21 release 页的 backlog;合并之后照惯例做全(停开发版、主检出跑门、用合并后的 main 重启开发版并做真库快照比对、收口文档提交、清工作树)。
- `scripts/check-services.mjs`(合并前,仓库根目录):OK,2 个产品、2 个服务、14 个接口,与基线相同(本票没有增删服务或接口)。
- 合并:`git merge --no-ff`,本地合并提交 `9a8c24e4`(14 个提交、41 个文件),未推送。
- 合并后的门(主检出,开发版停着跑的;原始输出在 `%TEMP%\calends-research\findings\f89-final\main\`):服务端 `go build ./...` 通过、`go test ./... -count=1` 70 个包全过、零失败,`git diff 50dbcf5e HEAD -- yucai/proto` 为 0 行;客户端全量 `+4531 ~0 -3`——比分支尖端多 1 过、少 1 跳过,是主检出与工作树之间已知的那一处差别(主检出里真跑的「真引擎冒烟」),红的仍是基线那三条(名字相同);`dart analyze` 770 = 20 error + 39 warning + 711 info,对分支尖端(766)逐消息对比多的 4 条全来自主检出里未入库的三个探针文件(`integration_test/zz_hero_shot_test.dart`、`zz_probe_test.dart`、`zz_visual_shot_test.dart`),零新增;`ui_check` 输出与合并前逐字相同。
- 工作区去向:工作树 `.claude/worktrees/r21-f89` 与分支 `feature/r21-f89` 已清——7 个生成文件只是换行符差异(`git diff --ignore-cr-at-eol` 为空),还原后 `git worktree remove`(没加 `--force`)、`git branch -d`;清之前核过票面文档已拷回主检出(spec、code-ledger、code-plan 逐字节相同;feature、sprint 在主检出里改过状态行)。未跟踪的 `tool/ui_check.*`(与主检出里的相同)和 `.video_agent/`(插件残留)一并删掉;计划工作区 `.sydusx/sdd/code-plan/` 按技能要求删除,SDD 台账的副本在 `%TEMP%\calends-research\findings\f89-final\progress.md`。
- 真库比对:开发版 22:44 用合并后的 main 重启(22:31 停掉旧版之前先备份真库 `yucai.db.bak_f89_predev_20261228`);启动前(22:31)与启动后(22:48)各取一份快照,33 张表逐表比行数与哈希全部相同,交易笔数、分录条数与借贷合计前后一致,`user_version` 18 不变,完整性 ok(报告在 `%TEMP%\calends-research\findings\f89-final\db\db_compare_f89.txt`)。本票没有结构迁移,用的是整表哈希。游客模式没法从库里断言(登录态不在库里),照实记。
- 勾框依据:spec 的 9 个框(8 条条文 + 「门都过」)对到了上面「验收核对」里点名的测试(写之前逐条到测试文件里核实过)与「收尾的门」的数字才勾;`feature.md` 与 `sprint-2/sprint.md` 的票条目、`release.md` 的名册行、`portfolio/progress.md` 的产品表行与 R21 段落同步成完成。release 自己的状态只补了 F89 这一句(未推送、未发版)。
- backlog(用户 2026-12-28 裁定九条全部登记,已写进 `release.md`):账户 / 预算表单保存失败没有提示(另立票)、绑定在线时账户三项清不掉、预算镜像版本号写死 1、`SyncAllGoals` 加版本号、绑定在线降级写可能被拒、预算条目换分类带原备注、`tests/` 命名内存库偶发、两个往返测试辅助件收紧、账户币种不在列表时断言。
- 待用户裁:没有。留给用户亲手做的:在重启后的开发版里试一次目标编辑——改目标金额保存后回到详情页;这一行若在表单打开之后被别处改过版本,会弹「数据已过期，请刷新后重试」并留在表单。
- 2026-12-28 晚:用户说「提交并推送」,本地 main 推送到 origin(`46bc7bcb` → `ccfcd18d`,快进,19 个提交:lint 修复与 F89);没有推 tag,发版流水线只在 `v*` tag 上触发、这次没动。工作区里别的会话留下的未入库文件(`AGENTS.md` / `CLAUDE.md` 的 UI 规范入口、`ui-spec.md`、`ui-audit-2026-12-26.md`、`tool/ui_check.*`、Calends 调研报告与附件、`.tmp_forensics/`、探针文件)没有提交。
