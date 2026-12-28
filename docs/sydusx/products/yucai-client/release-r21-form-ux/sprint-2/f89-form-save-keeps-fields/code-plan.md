# F89 表单保存不再丢字段 — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use sydusx-subagent-driven-development or sydusx-executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

依据:[spec.md](spec.md)、[feature.md](feature.md)(2026-12-28 用户批准)。工作树 `.claude/worktrees/r21-f89`,分支 `feature/r21-f89`,从本地 `main` 开(写计划时 HEAD 是 `50dbcf5e`,开工时以实际 HEAD 为准)。路径相对仓库根;行号是改动前的。事实笔记(仓库外):`%TEMP%\calends-research\findings\f89-plan-facts-go.md`、`f89-plan-facts-dart.md`。

**Goal:** 用户在表单里改了(或表单里根本没有)的某个字段,点保存后不再悄悄丢掉——修掉六处不动接口定义的静默丢失,并在「接口处理函数 → 应用层」「数据源参数 → 请求」两道接缝上各加一类全字段置位的往返测试。

**Architecture:** 服务端:新增一个测试辅助包 `internal/shared/testutil/protofields`(把请求的每个字段填上互不相同的值;逐字段核对应用层收到的对象),四个更新接口的处理函数把服务依赖从具体类型 `*application.Service` 声明成只列它实际调用的方法的接口(Go 隐式接口,调用处不改,行为零变化),测试用记录型的假实现接住应用层请求。客户端:三张表单在提交时带回表单看不见的原值,账户表单编辑态币种置灰,目标视图模型补上版本号;四个数据源把「参数 → 请求」的组装提成可测的方法,测试核对请求的每个字段。

**Tech Stack:** Go 1.x、`google.golang.org/protobuf` 的 `protoreflect`、`testing`;Flutter 3.50.4 / Dart 3.14.4、flutter_bloc、mocktail 1.0.5、protobuf 6.0.0、drift、flutter_test。

**Spec:** [spec.md](spec.md)(FR-1 到 FR-9);取证与做法见 [feature.md](feature.md)。

## Scope check

服务端四个处理函数加一个测试辅助包,客户端四个模块的表单与数据源加两个映射函数,都围绕同一件事(提交内容不丢字段),前后只共享两个辅助件(`protofields.Assert`、`expectAllFieldsSet`),不拆成多份计划。

## Global Constraints

每个任务都隐含遵守:

- **不动接口定义**(`yucai/proto/` 零改动;Go 与 Dart 的生成代码零改动)。不改表结构、不改 drift 版本。
- **服务端的业务改动只有两处**:`DebtHandler.UpdateDebt` 补 `InterestWaivedCents` 的映射、`protoToMethodKeepUnspecified` 补「先息后本」。把四个处理函数的 `service` 字段与构造函数参数声明成接口是零行为变化的类型声明改动,每个新接口的头注写明这一点。
- **开工先量基线**(任务 1 第一步):服务端 `go build ./... && go test ./... -count=1`(写计划时本地 main 上 67 个包全过、零失败);客户端全量 `flutter test --no-pub --reporter expanded` 的过 / 跳过 / 失败数、`dart analyze` 三级(已知的存量红是 `test/assistant/data/tools/` 的三条;静态检查 2026-12-27 升到 Flutter 3.50.4 后主检出实测 775 条,工作树里没有未入库的探针文件,数字会少一些,以量的为准)、`dart run tool/ui_check.dart` 的输出。基线数字记进 code-ledger.md,收尾时逐项对比。
- **flutter 命令**:工作树里一律带 `--no-pub`(开工时那一次 `flutter pub get --offline` 例外);同一时间同一检出只跑一个;不在主检出跑 flutter 命令(主检出里跑着开发版)。不碰真库。
- **提交**:只 `git add` 点名的路径;工作树里 `linux/`、`macos/`、`windows/` 下显示已修改的生成文件永远不暂存;不推送。集成方式(合回本地 main)由用户在收尾时选。
- **行尾**:本票改到的存量文件在新工作树里多为 CRLF;多行替换先试 Edit,匹配不到就用落盘的 Python 脚本按字节改并保持原行尾;别 `sed -i`。新文件用 LF。
- **mocktail 1.0.5 的命名参数键集合必须完全一致**:被测代码新传一个命名参数,所有 `when` / `verify` 桩都要补 `any(named: …)`。本票已知要补的九处列在任务 9。
- **表单测试的惯例**:文件内私有 `_harness` + 真 bloc + mocktail 假仓库;`AppToast` 是真实现,用例末尾 `await t.pump(const Duration(seconds: 4))` 排空计时器;getIt 用完 `await GetIt.instance.reset()`(异步写法);桌面用例头三行设 1400×900、`devicePixelRatio = 1.0`。
- **注释用中文,密度照周围,带 `F89` 标记**;新测试文件头注写明对应的需求编号。
- **测试数据全部合成**,日期固定(2026 年 1、2 月),不随运行当天变化。
- **`ui_check` 的基线文件不改**(`tool/ui_check_baseline.json`);本票不新增字面视觉值,只给币种下拉加 `enabled:`。

## Review Focus

规格没有明写、但用户会先撞到的情形,每条在归属的任务里有测试:

1. 新建一笔借款时联系人与合同编号必须是空——「带回原值」只发生在编辑态 → 任务 6。
2. 账户的「复制 / 另存」(传入的 `existing` 的 id 为空,不是编辑态)时币种下拉仍可选 → 任务 7。
3. 预算里删掉一行再保存,被删的那行不能随「带回备注」复活 → 任务 8。
4. 备注为空的目标(视图模型里是 null)编辑后仍是空,不能写成别的 → 任务 9。
5. 服务端请求没带利息减免(proto optional 未置位)时,应用层收到的必须是 nil(保持现状),不能变成 0 → 任务 2。

---

## Task 1 — 往返测试的公共辅助(服务端)

**Files:**
- Create: `yucai/server/internal/shared/testutil/protofields/protofields.go`
- Test: `yucai/server/internal/shared/testutil/protofields/protofields_test.go`(Create)

**Interfaces:**
- Produces(任务 2 到 5 都用):

```go
package protofields

// Fill 把 msg 的每个字段填成互不相同的非零值,n 是字段在消息里的序号(从 1 起):
// string 写 "<字段名>_v<n>";整数写 n;浮点写 n + 0.5;bool 写 true;bytes 写字段名;
// 枚举取第一个非零取值;Timestamp 取 2026-01-01T00:00:00Z 加 n 分钟;repeated / map 放一个元素;
// 其他 message 递归(深度上限 8)。字符串字段其实是 UUID 或日期的,调用方在 Fill 之后自己覆盖。
func Fill(msg proto.Message) error

// Match 是对照规则,键都是请求里的字段路径(snake_case,嵌套用点号)。
type Match struct {
    Alias  map[string]string // 请求字段路径 → 应用层字段路径(CamelCase,嵌套用点号);缺省按名字转换
    Exempt map[string]string // 有意不映射的请求字段:路径 → 理由;理由为空直接判失败
    Custom map[string]func(want protoreflect.Value, got reflect.Value) bool // 特殊相等判定
}

// Assert 逐字段核对:req 的每个非豁免字段都必须已置为非零值(Fill 之后仍是零说明没填上),
// 且 got(指向应用层的请求结构体)里对应的字段与它相等。问题一次收集完再 t.Fatalf。
func Assert(t testing.TB, req proto.Message, got any, m Match)
```

相等的缺省判定(按应用层字段的 Go 类型):指针与接口先解引用(nil 对已置位的请求字段判不等);整数、浮点按数值;字符串相等;`uuid.UUID` 与请求的字符串按 `u.String()`;`time.Time` 与请求的字符串按 `2006-01-02` 解析后比到日;请求里的枚举号与应用层的整数常量按数值;repeated 对 slice 要长度相等、逐元素;message 对 struct 递归;其余组合判「不支持」,提示加 `Custom`。

- [ ] **Step 0: 开工作树、量基线**

按 sydusx-using-git-worktrees 开 `.claude/worktrees/r21-f89`(短名,分支 `feature/r21-f89`);`cd yucai/client && flutter pub get --offline` 一次。量 Global Constraints 里列的四项基线,数字写进 `docs/sydusx/products/yucai-client/release-r21-form-ux/sprint-2/f89-form-save-keeps-fields/code-ledger.md`(Create,只写「基线」一节)。

- [ ] **Step 1: 写辅助包自测**

用 `pb "github.com/yucai/server/internal/proto/debt/v1"` 的 `UpdateDebtRequest` 与测试内定义的镜像结构体 `mirrorDebtUpdate`(字段名、类型照 `application.UpdateDebtRequest`,只留 `Counterparty string`、`InterestRate float64`、`Version int64`、`Contact string`、`InterestWaivedCents *int64`、`CollectionAccountID *uuid.UUID`、`DueDate *time.Time`、`AmortizationMethod int`、`Cycle int`),其余请求字段放进 `Exempt`。用例名与断言:

```go
func TestFill_SetsEveryFieldNonZero(t *testing.T)          // 遍历 Descriptor().Fields():有 presence 的 Has 为真,repeated 非空,其余非零
func TestAssert_PassesOnFaithfulCopy(t *testing.T)         // 镜像字段逐一照请求填好 → 不失败
func TestAssert_NamesTheMissingField(t *testing.T)        // 镜像里 InterestWaivedCents 留 nil → 失败信息含 "interest_waived_cents"
func TestAssert_AliasAndExempt(t *testing.T)               // Alias{"id": "ID"} 生效;Exempt 里理由为空 → 失败
func TestAssert_Conversions(t *testing.T)                  // string→uuid.UUID、string→*time.Time、枚举号→int、nil 指针对已置位字段判不等
```

- [ ] **Step 2: 跑自测确认失败**

Run: `cd yucai/server && go test ./internal/shared/testutil/protofields/... -count=1`
Expected: 编译失败(包不存在)。

- [ ] **Step 3: 实现 `protofields.go`**

`Fill` 用 `msg.ProtoReflect().Set(fd, v)`;`Assert` 遍历 `req.ProtoReflect().Descriptor().Fields()`,应用层字段用 `reflect.ValueOf(got).Elem().FieldByName` 按路径逐级取。全部问题收集进一个切片,末尾一次 `t.Fatalf`。

- [ ] **Step 4: 跑自测确认通过**

Run: `cd yucai/server && go test ./internal/shared/testutil/protofields/... -count=1`
Expected: PASS。

- [ ] **Step 5: Commit**

```bash
git add -- yucai/server/internal/shared/testutil/protofields
git commit -m "test(server): F89 往返测试的公共辅助——全字段置位与逐字段核对" -- yucai/server/internal/shared/testutil/protofields
```

---

## Task 2 — 债务更新:利息减免与先息后本(FR-1、FR-2、FR-7)

**Files:**
- Modify: `yucai/server/internal/debt/adapter/driving/grpc/debt_handler.go`(`DebtHandler` 结构体 L23–29;`NewDebtHandler` L31–34;`UpdateDebt` L260–317;`protoToMethodKeepUnspecified` L776–787)
- Modify: `yucai/server/internal/debt/application/service_test.go`(加两条用例,钉住期表结果)
- Test: `yucai/server/internal/debt/adapter/driving/grpc/debt_handler_update_test.go`(Create)

**Interfaces:**
- Consumes: `protofields.Fill`、`protofields.Match`、`protofields.Assert`(任务 1)。
- Produces:

```go
// debtService 列出 DebtHandler 用到的应用服务方法。*application.Service 满足它;
// 声明成接口只为测试能换成记录型的假实现(F89),行为零变化。
type debtService interface {
    UpdateDebt(ctx context.Context, req application.UpdateDebtRequest) (*application.DebtDTO, error)
    // 处理函数里其余的 h.service 调用,逐个列出,签名照抄 application.Service 的方法
}
```

`DebtHandler.service` 与 `NewDebtHandler` 的第一个参数类型改为 `debtService`;`wire_gen.go` 与既有测试传的是 `*application.Service`,不用改。

- [ ] **Step 1: 写失败的测试**

新文件 `package grpc`,复用同包 `debt_handler_test.go` 的 `ctxWithTenant`。记录型假实现(方法记下请求后返回错误,跳过响应映射):

```go
type recordingDebtService struct {
    debtService
    got application.UpdateDebtRequest
}

func (r *recordingDebtService) UpdateDebt(_ context.Context, req application.UpdateDebtRequest) (*application.DebtDTO, error) {
    r.got = req
    return nil, errors.New("stop after capture")
}

func newFilledUpdateDebtRequest(t *testing.T) *pb.UpdateDebtRequest {
    req := &pb.UpdateDebtRequest{}
    if err := protofields.Fill(req); err != nil {
        t.Fatal(err)
    }
    req.Id = uuid.NewString()
    req.CollectionAccountId = uuid.NewString()
    req.DueDate = "2026-02-03"
    return req
}

var debtUpdateMatch = protofields.Match{
    Alias: map[string]string{
        "id":                   "ID",
        "collection_account_id": "CollectionAccountID",
    },
}
```

用例:

```go
func TestUpdateDebt_RoundTrip_AllFieldsReachApplication(t *testing.T) // Fill → 调用 → protofields.Assert(t, req, &rec.got, debtUpdateMatch)
func TestUpdateDebt_InterestWaiverReachesApplication(t *testing.T)    // req.InterestWaivedCents = proto.Int64(2000) → rec.got.InterestWaivedCents 非 nil 且 *==2000(FR-1 调高)
func TestUpdateDebt_InterestWaiverClearReachesApplication(t *testing.T) // proto.Int64(0) → 非 nil 且 *==0(FR-1 清空)
func TestUpdateDebt_InterestWaiverAbsentKeepsNil(t *testing.T)        // 不置位 → rec.got.InterestWaivedCents == nil(Review Focus 5)
func TestUpdateDebt_InterestFirstAmortizationIsRecognized(t *testing.T) // AMORTIZATION_INTEREST_FIRST → rec.got.AmortizationMethod == domain.AmortizationInterestFirst(FR-2)
func TestUpdateDebt_UnspecifiedAmortizationKeepsCurrent(t *testing.T)   // AMORTIZATION_UNSPECIFIED → 0(FR-2 没选;钉现状)
```

往返用例里若 `amortization_method` 的领域常量数值与接口枚举号不相等,在该用例的 `Match.Custom` 里按名字对应,不放宽其他字段。

- [ ] **Step 2: 跑测试确认失败**

Run: `cd yucai/server && go test ./internal/debt/adapter/driving/grpc/... -count=1 -run 'TestUpdateDebt_' -v`
Expected: 编译失败(`debtService` 未定义)。

- [ ] **Step 3: 声明接口**

在 `debt_handler.go` 的 `DebtHandler` 定义前声明 `debtService`(方法清单用 `grep -n 'h\.service\.' debt_handler.go` 列全),改 `service` 字段类型与 `NewDebtHandler` 的参数类型。

Run: `cd yucai/server && go build ./... && go vet ./internal/debt/...`
Expected: 通过。

- [ ] **Step 4: 跑测试确认红**

Run: `cd yucai/server && go test ./internal/debt/adapter/driving/grpc/... -count=1 -run 'TestUpdateDebt_' -v`
Expected: `RoundTrip`、`InterestWaiver` 三条、`InterestFirst` 失败(字段为 nil / 0);`Unspecified…KeepsCurrent` 通过。

- [ ] **Step 5: 修两处**

`UpdateDebt` 的 `application.UpdateDebtRequest{…}` 字面量在 `Nth` 之后加一行 `InterestWaivedCents: req.InterestWaivedCents,`;`protoToMethodKeepUnspecified` 的 `switch` 加 `case pb.AmortizationMethod_AMORTIZATION_INTEREST_FIRST: return domain.AmortizationInterestFirst`。

- [ ] **Step 5b: 应用层钉住期表结果(FR-1、FR-2 场景里的 THEN)**

处理函数的测试停在应用层门口,场景里「保存后的期表」由应用层的两条用例钉住(现状已是如此,这两条应一开始就绿;若不绿,停下来记台账):

```go
// yucai/server/internal/debt/application/service_test.go
func TestUpdateDebt_InterestWaiverReschedulesSchedule(t *testing.T) // 一笔有期表的债务,req.InterestWaivedCents 指向 2000 → 重排后各期利息按减免后的值
func TestUpdateDebt_InterestFirstRegeneratesSchedule(t *testing.T)  // AmortizationMethod = domain.AmortizationInterestFirst → 各期利息相同、最后一期本金等于剩余本金
```

Run: `cd yucai/server && go test ./internal/debt/application/... -count=1 -run 'TestUpdateDebt_Interest' -v`
Expected: PASS。

- [ ] **Step 6: 跑测试确认绿**

Run: `cd yucai/server && go test ./internal/debt/adapter/driving/grpc/... -count=1 -v`
Expected: 全部 PASS(含同文件既有 24 条)。

- [ ] **Step 7: 变异核对(记进 code-ledger)**

逐个撤掉 Step 5 的两行各跑一次 `TestUpdateDebt_`,对应用例必须变红;恢复后再次全绿。

- [ ] **Step 8: Commit**

```bash
git add -- yucai/server/internal/debt/adapter/driving/grpc/debt_handler.go yucai/server/internal/debt/adapter/driving/grpc/debt_handler_update_test.go yucai/server/internal/debt/application/service_test.go
git commit -m "fix(server): F89 债务更新带上利息减免、识别先息后本;处理函数依赖声明成接口,补往返测试" -- yucai/server/internal/debt/adapter/driving/grpc/debt_handler.go yucai/server/internal/debt/adapter/driving/grpc/debt_handler_update_test.go yucai/server/internal/debt/application/service_test.go
```

---

## Task 3 — 账户更新:往返测试(FR-7)

**Files:**
- Modify: `yucai/server/internal/account/adapter/driving/grpc/account_handler.go`(`AccountHandler` L67–76;`UpdateAccount` L230–294)
- Test: `yucai/server/internal/account/adapter/driving/grpc/account_handler_update_test.go`(Create;该目录此前没有测试文件,`ctxWithTenant`、`mapError` 用法照 debt 包的测试文件抄一份)

**Interfaces:**
- Consumes: 任务 1。
- Produces: `accountService` 接口(声明方式同任务 2 的 `debtService`),`AccountHandler.service` 与 `NewAccountHandler` 的参数类型改为它。

- [ ] **Step 1: 写测试**

`recordingAccountService`(记 `application.UpdateAccountRequest`)、`newFilledUpdateAccountRequest(t)`(Fill 后把 `Id` 改成 `uuid.NewString()`,其余需要合法格式的字符串字段按处理函数的解析规则覆盖)、`accountUpdateMatch`。用例:

```go
func TestUpdateAccount_RoundTrip_AllFieldsReachApplication(t *testing.T)
```

- [ ] **Step 2: 跑测试确认失败**

Run: `cd yucai/server && go test ./internal/account/adapter/driving/grpc/... -count=1 -v`
Expected: 编译失败。

- [ ] **Step 3: 声明接口并归类差异**

声明 `accountService`;跑测试,把 `Assert` 报出的每一项归入三类,写进 `accountUpdateMatch`:名称不同 → `Alias`;有意不映射(处理函数把它当「不改」的信号、或应用层另有来源)→ `Exempt` 并写理由;其余 → 是真缺口,记进 code-ledger 的「往返测试查出的缺口」(本票不修,范围只在六处),并在 `Exempt` 里以「F89 查出、待立票」为理由豁免,让测试能绿。

- [ ] **Step 4: 跑测试确认通过**

Run: `cd yucai/server && go test ./internal/account/adapter/driving/grpc/... -count=1 -v && go build ./...`
Expected: PASS。

- [ ] **Step 5: Commit**

```bash
git add -- yucai/server/internal/account/adapter/driving/grpc
git commit -m "test(server): F89 账户更新处理函数的往返测试;依赖声明成接口" -- yucai/server/internal/account/adapter/driving/grpc
```

---

## Task 4 — 预算更新:往返测试(FR-7)

**Files:**
- Modify: `yucai/server/internal/budget/adapter/driving/grpc/budget_handler.go`(`BudgetHandler`;`UpdateBudget` L145–178)
- Test: `yucai/server/internal/budget/adapter/driving/grpc/budget_handler_update_test.go`(Create)

**Interfaces:**
- Consumes: 任务 1。Produces: `budgetService` 接口。

- [ ] **Step 1: 写测试**

同任务 3 的写法;嵌套的条目(`items` 里的 `account_id`、`planned_amount_cents`、`notes`)按「repeated 对 slice 逐元素、message 对 struct 递归」核对,条目结构体字段名不同就写 `Alias`(键用点号路径,如 `items.account_id`)。用例:`TestUpdateBudget_RoundTrip_AllFieldsReachApplication`。

- [ ] **Step 2: 跑测试确认失败**

Run: `cd yucai/server && go test ./internal/budget/adapter/driving/grpc/... -count=1 -v`
Expected: 编译失败。

- [ ] **Step 3: 声明接口并归类差异**

同任务 3 Step 3 的三类归法。

- [ ] **Step 4: 跑测试确认通过**

Run: `cd yucai/server && go test ./internal/budget/adapter/driving/grpc/... -count=1 -v && go build ./...`
Expected: PASS。

- [ ] **Step 5: Commit**

```bash
git add -- yucai/server/internal/budget/adapter/driving/grpc
git commit -m "test(server): F89 预算更新处理函数的往返测试;依赖声明成接口" -- yucai/server/internal/budget/adapter/driving/grpc
```

---

## Task 5 — 目标更新:往返测试(FR-7)

**Files:**
- Modify: `yucai/server/internal/goal/adapter/driving/grpc/goal_handler.go`(`GoalHandler`;`UpdateGoal` L72–125)
- Test: `yucai/server/internal/goal/adapter/driving/grpc/goal_handler_update_test.go`(Create;`goal_handler_test.go` 里已有测试辅助可复用的就复用)

**Interfaces:**
- Consumes: 任务 1。Produces: `goalService` 接口。

- [ ] **Step 1: 写测试**

用例:`TestUpdateGoal_RoundTrip_AllFieldsReachApplication`(请求 8 个字段:`id`、`name`、`target_amount_cents`、`deadline`、`notes`、`version`、`linked_account_ids`、`linked_debt_ids`;`Alias{"id": "ID"}`,`deadline` 若处理函数解析成 `*time.Time` 走缺省的日期判定)。

- [ ] **Step 2: 跑测试确认失败**

Run: `cd yucai/server && go test ./internal/goal/adapter/driving/grpc/... -count=1 -v`
Expected: 编译失败。

- [ ] **Step 3: 声明接口并归类差异**

同任务 3 Step 3。另跑一次变异核对:把处理函数里 `Version:` 一行临时删掉,测试必须变红;恢复。

- [ ] **Step 4: 跑服务端全量**

Run: `cd yucai/server && go build ./... && go test ./... -count=1`
Expected: 全部 ok(比基线多一个包 `internal/shared/testutil/protofields`)。

- [ ] **Step 5: Commit**

```bash
git add -- yucai/server/internal/goal/adapter/driving/grpc
git commit -m "test(server): F89 目标更新处理函数的往返测试;依赖声明成接口" -- yucai/server/internal/goal/adapter/driving/grpc
```

---

## Task 6 — 借款表单编辑带上联系人与合同编号(FR-3)

**Files:**
- Modify: `yucai/client/lib/debt/presentation/pages/debt_form_page.dart`(编辑分支的 `UpdateDebtParams(...)` L946–982)
- Test: `yucai/client/test/debt/presentation/pages/debt_form_page_test.dart`(`group('编辑模式（existing）'` L555–738)

**Interfaces:**
- Consumes: `Debt` 实体现有的 `contact` / `contractRef` 字段(`lib/debt/domain/entities/debt_entity.dart:107-108`);`DebtRepository.update` 现有的 `contact` / `contractRef` 命名参数。
- Produces: 无(表单内部)。

- [ ] **Step 1: 写失败的测试**

在编辑模式组里加两条;桩照同组第一条(L595–662)的写法,`when` 的命名参数键集合保持原样(接口没变),在 `thenAnswer((inv) { … })` 里从 `inv.namedArguments` 取值:

```dart
    testWidgets('编辑提交带上原有的联系人与合同编号(F89 FR-3)', (t) async {
      // existing 用现有夹具构造,补 contact: '张三'、contractRef: 'HT-001'(夹具构造函数不收这两项就加两项)
      // 进入编辑态 → 改年利率 → 点 find.text('保存修改') → pumpAndSettle
      expect(named[#contact], '张三');
      expect(named[#contractRef], 'HT-001');
    });

    testWidgets('新建提交的联系人与合同编号为空(F89 FR-3)', (t) async {
      // 不传 existing → 填必填项 → 点保存
      expect(named[#contact], '');
      expect(named[#contractRef], '');
    });
```

- [ ] **Step 2: 跑测试确认失败**

Run: `cd yucai/client && flutter test --no-pub test/debt/presentation/pages/debt_form_page_test.dart --plain-name 'F89 FR-3'`
Expected: 第一条失败(实际是 `''`);第二条通过。

- [ ] **Step 3: 改表单**

编辑分支的 `UpdateDebtParams(...)` 在 `subtype: _subtypeKey,` 之后加两行 `contact: e.contact,`、`contractRef: e.contractRef,`;新建分支不动。

- [ ] **Step 4: 跑测试确认通过**

Run: `cd yucai/client && flutter test --no-pub test/debt/presentation/pages/debt_form_page_test.dart`
Expected: 全部通过(含既有用例);`dart analyze lib/debt/presentation/pages/debt_form_page.dart` 零新增。

- [ ] **Step 5: Commit**

```bash
git add -- yucai/client/lib/debt/presentation/pages/debt_form_page.dart yucai/client/test/debt/presentation/pages/debt_form_page_test.dart
git commit -m "fix(client): F89 借款编辑提交带上原有的联系人与合同编号" -- yucai/client/lib/debt/presentation/pages/debt_form_page.dart yucai/client/test/debt/presentation/pages/debt_form_page_test.dart
```

---

## Task 7 — 账户表单编辑态币种置灰(FR-4)

**Files:**
- Modify: `yucai/client/lib/account/presentation/pages/account_form_page.dart`(币种下拉 L776–791;`_isEdit` L110)
- Test: `yucai/client/test/account/presentation/pages/account_form_degraded_test.dart`(编辑态宿主 `harness({Account? existing, …})` L159;新建态用 `account_form_page_test.dart` 的 `wrapFormPage`)

**Interfaces:**
- Produces: 无。保存路径不改(`UpdateAccountParams` 本来就没有币种字段)。

- [ ] **Step 1: 写失败的测试**

```dart
    testWidgets('编辑态币种下拉禁用(F89 FR-4)', (t) async {
      // harness(existing: 一个币种 USD 的账户)
      final dd = t.widget<DropdownButtonFormField<String>>(
          find.byType(DropdownButtonFormField<String>));
      expect(dd.enabled, isFalse);
      expect(dd.value, 'USD');
    });

    testWidgets('传入 existing 但 id 为空(复制/另存)时币种下拉可选(F89 FR-4)', (t) async {
      // existing 的 id 是 ''
      expect(t.widget<DropdownButtonFormField<String>>(
          find.byType<DropdownButtonFormField<String>>()).enabled, isNot(isFalse));
    });
```

并在 `account_form_page_test.dart` 加一条「新建态币种下拉可选」,断言同上。

- [ ] **Step 2: 跑测试确认失败**

Run: `cd yucai/client && flutter test --no-pub test/account/presentation/pages/account_form_degraded_test.dart --plain-name 'F89 FR-4'`
Expected: 第一条失败(`enabled` 是 null);第二条通过。

- [ ] **Step 3: 改表单**

币种的 `DropdownButtonFormField<String>` 加一个入参 `enabled: !_isEdit,`。

- [ ] **Step 4: 跑测试与 UI 门**

Run: `cd yucai/client && flutter test --no-pub test/account/presentation/pages && dart run tool/ui_check.dart`
Expected: 测试全过;`ui_check` 的输出与基线逐字相同(本票零新增)。

- [ ] **Step 5: Commit**

```bash
git add -- yucai/client/lib/account/presentation/pages/account_form_page.dart yucai/client/test/account/presentation/pages/account_form_degraded_test.dart yucai/client/test/account/presentation/pages/account_form_page_test.dart
git commit -m "fix(client): F89 账户编辑态币种下拉置灰" -- yucai/client/lib/account/presentation/pages/account_form_page.dart yucai/client/test/account/presentation/pages/account_form_degraded_test.dart yucai/client/test/account/presentation/pages/account_form_page_test.dart
```

---

## Task 8 — 预算表单带回条目备注(FR-5)

**Files:**
- Modify: `yucai/client/lib/budget/presentation/pages/budget_form_page.dart`(`_ItemRow` L62–70;回填 L1370–1375;提交 L296–304)
- Test: `yucai/client/test/budget/presentation/pages/budget_form_page_test.dart`

**Interfaces:**
- Consumes: 预算条目视图的 `notes`(`lib/budget/domain/entities/`,L15、L23)。
- Produces: `_ItemRow` 多一个 `String? notes`(文件内私有类)。

- [ ] **Step 1: 写失败的测试**

```dart
    testWidgets('保存时带回既有条目的备注(F89 FR-5)', (t) async {
      // 既有预算两条条目,第二条 notes: '双十一';仓库 update 的桩在 thenAnswer 里记下 inv.namedArguments[#items]
      // 进入编辑态 → 改第一行金额(key 'itemAmount-0')→ 点 find.text('保存修改')
      expect(items[1].notes, '双十一');
    });

    testWidgets('新增一行的备注为空(F89 FR-5)', (t) async {
      expect(items.last.notes, isNull);
    });

    testWidgets('删掉一行后保存,被删的条目不再提交(F89 FR-5)', (t) async {
      expect(items, hasLength(1));
    });
```

条目输入类里 `notes` 的类型以仓库接口为准(可空字符串或非空)。

- [ ] **Step 2: 跑测试确认失败**

Run: `cd yucai/client && flutter test --no-pub test/budget/presentation/pages/budget_form_page_test.dart --plain-name 'F89 FR-5'`
Expected: 第一条失败(实际是 null);后两条通过。

- [ ] **Step 3: 改表单**

`_ItemRow` 加 `this.notes` 与字段 `String? notes;`;回填处加 `notes: it.notes,`;提交处 `notes: null as String?` 改成 `notes: r.notes`。

- [ ] **Step 4: 跑测试确认通过**

Run: `cd yucai/client && flutter test --no-pub test/budget/presentation/pages/budget_form_page_test.dart`
Expected: 全部通过;`dart analyze lib/budget/presentation/pages/budget_form_page.dart` 零新增。

- [ ] **Step 5: Commit**

```bash
git add -- yucai/client/lib/budget/presentation/pages/budget_form_page.dart yucai/client/test/budget/presentation/pages/budget_form_page_test.dart
git commit -m "fix(client): F89 预算保存时带回条目备注" -- yucai/client/lib/budget/presentation/pages/budget_form_page.dart yucai/client/test/budget/presentation/pages/budget_form_page_test.dart
```

---

## Task 9 — 目标编辑带版本号与备注(FR-6)

**Files:**
- Modify: `yucai/client/lib/goal/domain/entities/goal_entity.dart`(`GoalView` L5–51)
- Modify: `yucai/client/lib/goal/data/goal_remote_ds.dart`(`goalDtoToView` L184–196)
- Modify: `yucai/client/lib/goal/data/goal_local_ds.dart`(行 → 视图的私有方法;`updateGoal` L93–125)
- Modify: `yucai/client/lib/binding/data/mirror_mappers.dart`(`mirrorGoalToRow`,版本号写死为 1 处)
- Modify: `yucai/client/lib/goal/presentation/bloc/goal_event.dart`(`UpdateGoalRequested` L53–71)
- Modify: `yucai/client/lib/goal/presentation/bloc/goal_bloc.dart`(`_onUpdate` L57–71)
- Modify: `yucai/client/lib/goal/presentation/pages/goal_form_page.dart`(预填处 `_onGoalStateChanged` L161–203;提交 L304–312)
- Test: `yucai/client/test/goal/data/goal_remote_ds_test.dart`、`yucai/client/test/goal/data/goal_local_ds_update_test.dart`(Create)、`yucai/client/test/binding/data/mirror_goal_version_test.dart`(Create)、`yucai/client/test/goal/presentation/bloc/goal_bloc_test.dart`、`yucai/client/test/goal/presentation/pages/goal_form_page_test.dart`

**Interfaces:**
- Produces:

```dart
class GoalView extends Equatable {
  const GoalView({
    required this.id,
    required this.name,
    required this.type,
    required this.targetAmountCents,
    this.currentAmountCents = 0,
    this.currencyCode = 'CNY',
    this.deadline,
    this.linkedAccountIds = const [],
    this.linkedDebtIds = const [],
    this.notes,
    this.isCompleted = false,
    this.version = 0, // F89:乐观锁版本号;0 = 未知(没接上版本号的来源)
  });
  final int version; // 也加进 props
}

class UpdateGoalRequested extends GoalEvent {
  const UpdateGoalRequested({
    required this.id,
    this.name,
    this.target,
    this.deadline,
    this.linkedAccountIds,
    this.linkedDebtIds,
    this.notes,   // F89
    this.version, // F89
  });
  final String? notes;
  final int? version; // 也加进 props
}
```

`GoalBloc._onUpdate` 调 `_repo.updateGoal` 时多传 `notes: event.notes, version: event.version`(仓库接口本来就有这两个参数)。表单在预填时记下整个目标(`GoalView? _loaded`),提交时传 `notes: _loaded?.notes, version: _loaded?.version`。`goalDtoToView` 加 `version: dto.version.toInt()`;本地数据源的行 → 视图加 `version: row.version`;`mirrorGoalToRow` 的 `version: 1` 改成取 `src.version`。

- [ ] **Step 0: 先读上行写入**

读同步上行里目标的 writer(`yucai/server` 对应 `internal/sync/.../goal`,客户端 `lib/binding/` 里 pending 目标的上行)怎么用本机 `version`。若它依赖镜像写死的 1,停下来把发现记进 code-ledger,`mirrorGoalToRow` 那一处暂不改,其余照做。

- [ ] **Step 1: 补九处桩(先让既有测试继续编译)**

`test/goal/presentation/bloc/goal_bloc_test.dart` L216、236、252、276、290 与 `test/goal/presentation/pages/goal_form_page_test.dart` L764、800、917、984 的 `goalRepo.updateGoal(...)` 桩各补 `notes: any(named: 'notes'), version: any(named: 'version')`。

- [ ] **Step 2: 写失败的测试**

```dart
// goal_remote_ds_test.dart
test('goalDtoToView 带版本号(F89 FR-6)')            // dto.version = Int64(3) → view.version == 3
// goal_local_ds_update_test.dart(内存库的建法照 test/account/data/account_local_ds_test.dart)
test('本机库读出的目标带版本号(F89 FR-6)')
test('编辑目标带版本号与备注:本机备注不变、版本号加一(F89 FR-6)') // row.notes '年底'、version 3 → updateGoal(notes: '年底', version: 3) → notes 仍 '年底'、version 4
test('版本号不一致时拒绝并提示数据已过期(F89 FR-6)')            // updateGoal(version: 2) → throwsA(isA<ServerFailure>),行不变
test('备注为空的目标编辑后仍为空(F89 FR-6)')                     // Review Focus 4
// mirror_goal_version_test.dart
test('镜像带真实版本号(F89 FR-6)')                               // GoalView(version: 5) → 落库行的 version == 5
// goal_bloc_test.dart
blocTest('UpdateGoalRequested 把 notes 与 version 透传给仓库(F89 FR-6)')
// goal_form_page_test.dart(编辑态组,照 L744–809 的写法;getGoal 返回的 GoalView 带 version: 3、notes: '年底')
testWidgets('编辑提交带原版本号与原备注(F89 FR-6)')
```

- [ ] **Step 3: 跑测试确认失败**

Run: `cd yucai/client && flutter test --no-pub test/goal/data/goal_remote_ds_test.dart test/binding/data/mirror_goal_version_test.dart test/goal/presentation/bloc/goal_bloc_test.dart test/goal/presentation/pages/goal_form_page_test.dart --plain-name 'F89 FR-6'`
Expected: 编译失败(`version` 未定义)或断言失败。

- [ ] **Step 4: 实现**

按 Interfaces 改七个文件。`goalDtoToView` 是目标模块的(`lib/goal/data/goal_remote_ds.dart`);`lib/holding/data/goal_view_mapper.dart` 里的同名函数是持仓模块另一个 `GoalView` 的,不要改。

- [ ] **Step 5: 跑目标与镜像相关的测试**

Run: `cd yucai/client && flutter test --no-pub test/goal test/binding && dart analyze lib/goal lib/binding/data/mirror_mappers.dart`
Expected: 全部通过;静态检查零新增。

- [ ] **Step 6: 变异核对**

把 `_onUpdate` 里的 `version: event.version` 临时删掉,bloc 与表单的 FR-6 用例必须变红;恢复。

- [ ] **Step 7: Commit**

```bash
git add -- yucai/client/lib/goal yucai/client/lib/binding/data/mirror_mappers.dart yucai/client/test/goal yucai/client/test/binding/data/mirror_goal_version_test.dart
git commit -m "fix(client): F89 目标编辑带版本号与备注;视图模型与镜像接上版本号" -- yucai/client/lib/goal yucai/client/lib/binding/data/mirror_mappers.dart yucai/client/test/goal yucai/client/test/binding/data/mirror_goal_version_test.dart
```

---

## Task 10 — 四个数据源的全字段置位测试(FR-8)

**Files:**
- Create: `yucai/client/test/support/proto_fields_set.dart`、`yucai/client/test/support/proto_fields_set_test.dart`
- Modify: `yucai/client/lib/debt/data/debt_remote_ds.dart`(`update` L140–202)、`yucai/client/lib/account/data/account_remote_ds.dart`(`update`)、`yucai/client/lib/budget/data/budget_remote_ds.dart`(`update`)、`yucai/client/lib/goal/data/goal_remote_ds.dart`(`updateGoal` L~510–540)
- Test: `yucai/client/test/debt/data/debt_remote_ds_test.dart`、`yucai/client/test/account/data/account_remote_ds_test.dart`(Create)、`yucai/client/test/budget/data/budget_remote_ds_test.dart`、`yucai/client/test/goal/data/goal_remote_ds_test.dart`

**Interfaces:**
- Produces:

```dart
/// 断言 pb 消息的每个字段(除 exempt 里的)都被置成了非零值。
/// exempt:字段名 → 不置位的理由;理由为空直接判失败。
void expectAllFieldsSet(GeneratedMessage message, {Map<String, String> exempt = const {}})
```

字段清单从 `message.info_` 取(`fieldInfo` 或 `byName`,属性名以 protobuf 6.0.0 的源码为准):repeated 要非空,message 要非 null,标量要非默认值。

每个数据源加一个方法(名字不变、命名参数与现有的更新方法完全相同,只是把「组装请求」提成方法;更新方法改为调用它):

```dart
  /// F89:把更新参数组装成请求。提成方法只为能直接核对「参数 → 请求」这段不丢字段。
  @visibleForTesting
  pb.UpdateDebtRequest buildUpdateRequest({/* 与 update 的命名参数相同 */});
```

账户、预算、目标三个同理,分别返回 `pb.UpdateAccountRequest`、`pb.UpdateBudgetRequest`、`pb.UpdateGoalRequest`。数据源在构造体里自建 gRPC 客户端、没有可注入的缝,所以不换成假客户端,直接测这个方法。

- [ ] **Step 1: 写辅助件自测**

```dart
test('全部字段置位时通过')
test('有字段没置位时失败并点名该字段')
test('exempt 里的字段跳过;理由为空判失败')
```

- [ ] **Step 2: 实现辅助件并跑自测**

Run: `cd yucai/client && flutter test --no-pub test/support/proto_fields_set_test.dart`
Expected: PASS。

- [ ] **Step 3: 提请求构造方法,保持既有测试全绿**

四个数据源各提出 `buildUpdate…Request`;`update` / `updateGoal` 的行为不变。

Run: `cd yucai/client && flutter test --no-pub test/debt/data test/budget/data test/goal/data test/account/data && dart analyze lib/debt/data lib/account/data lib/budget/data lib/goal/data`
Expected: 既有测试全过;静态检查零新增。

- [ ] **Step 4: 写四个数据源的往返测试**

每个测试文件各一组,参数全部传非默认值且互不相同,断言分两层:逐字段 `expect(req.x, 传入值)`;`expectAllFieldsSet(req, exempt: {...})`。

```dart
// debt_remote_ds_test.dart(数据源照「可构造性」用例的写法构造:_MockGrpcClient 的 channel 与 authInterceptor 各打一个桩)
test('update 的每个参数都进了请求(F89 FR-8)')
// account_remote_ds_test.dart(Create)
test('update 的每个参数都进了请求(F89 FR-8)')
// budget_remote_ds_test.dart
test('update 的每个参数都进了请求(F89 FR-8)')
// goal_remote_ds_test.dart
test('updateGoal 的每个参数都进了请求(F89 FR-8)')
```

`exempt` 的归类规则同任务 3 Step 3:接口定义里有、参数里没有的字段,要么是有意不发(写理由),要么是真缺口(记 code-ledger 的「往返测试查出的缺口」并以「F89 查出、待立票」为理由豁免)。

- [ ] **Step 5: 跑测试与变异核对**

Run: `cd yucai/client && flutter test --no-pub test/debt/data/debt_remote_ds_test.dart test/account/data/account_remote_ds_test.dart test/budget/data/budget_remote_ds_test.dart test/goal/data/goal_remote_ds_test.dart`
Expected: PASS。把目标数据源请求里的 `notes:` 一行临时删掉,FR-8 用例必须变红;恢复。

- [ ] **Step 6: Commit**

```bash
git add -- yucai/client/test/support yucai/client/lib/debt/data/debt_remote_ds.dart yucai/client/lib/account/data/account_remote_ds.dart yucai/client/lib/budget/data/budget_remote_ds.dart yucai/client/lib/goal/data/goal_remote_ds.dart yucai/client/test/debt/data/debt_remote_ds_test.dart yucai/client/test/account/data/account_remote_ds_test.dart yucai/client/test/budget/data/budget_remote_ds_test.dart yucai/client/test/goal/data/goal_remote_ds_test.dart
git commit -m "test(client): F89 四个数据源的全字段置位往返测试" -- yucai/client/test/support yucai/client/lib/debt/data/debt_remote_ds.dart yucai/client/lib/account/data/account_remote_ds.dart yucai/client/lib/budget/data/budget_remote_ds.dart yucai/client/lib/goal/data/goal_remote_ds.dart yucai/client/test/debt/data/debt_remote_ds_test.dart yucai/client/test/account/data/account_remote_ds_test.dart yucai/client/test/budget/data/budget_remote_ds_test.dart yucai/client/test/goal/data/goal_remote_ds_test.dart
```

---

## Task 11 — 质量门与收尾(FR-9)

**Files:**
- Modify: `docs/sydusx/products/yucai-client/release-r21-form-ux/sprint-2/f89-form-save-keeps-fields/code-ledger.md`、`spec.md`(勾选框)、`feature.md`(状态行)、`../sprint.md`、`../../release.md`、`docs/sydusx/portfolio/progress.md`

- [ ] **Step 1: 服务端全量**

Run: `cd yucai/server && go build ./... && go test ./... -count=1`
Expected: 全部 ok;`git diff main -- yucai/proto` 为空。

- [ ] **Step 2: 客户端全量与静态检查**

Run: `cd yucai/client && flutter test --no-pub --reporter expanded`
Expected: 过的数比基线多出本票新增的条数,失败仍只有基线里那三条;跳过的数与基线相同。

Run: `cd yucai/client && dart analyze`
Expected: 三级逐消息与基线对比零新增(对比脚本只认 `dart analyze` 的输出格式;主检出里 `.tmp_forensics/f83_table_sort/gate/an_compare_all.py` 可照用)。

- [ ] **Step 3: UI 门**

Run: `cd yucai/client && dart run tool/ui_check.dart`
Expected: 输出与基线逐字相同;`tool/ui_check_baseline.json` 没有改动。

- [ ] **Step 4: 整体评审**

按选定的执行方式做整条分支的评审;修复轮每条先红后绿。

- [ ] **Step 5: 写台账**

`code-ledger.md`:基线数字、每条需求的验收核对(点名的测试到文件里逐条核实存在)、「往返测试查出的缺口」清单(任务 3、4、10)、变异核对结果、顺带发现(账户备注经编辑清不掉——两路都把空串当「不改」,与本票无关,记下备查)。`spec.md` 的九个勾选框逐条勾;`feature.md`、`sprint.md`、`release.md`、`progress.md` 的状态行更新。

- [ ] **Step 6: 集成**

集成方式经选项卡由用户选(默认合回本地 main、不推送);合并后的门再跑一遍 Step 1 到 3。

---

## 自查(写完计划后对着 spec 过一遍)

- **覆盖**:FR-1、FR-2 → 任务 2;FR-3 → 任务 6;FR-4 → 任务 7;FR-5 → 任务 8;FR-6 → 任务 9(含「版本过期」「读出来带版本号」);FR-7 → 任务 1 到 5;FR-8 → 任务 10;FR-9 → 任务 11。spec 里「变异核对」三个场景分别在任务 2、5、10 的步骤里。
- **类型一致**:Go 侧 `protofields.Fill` / `Match` / `Assert` 在任务 1 定义,任务 2 到 5 按同名使用;Dart 侧 `GoalView.version`、`UpdateGoalRequested.notes` / `version`、`expectAllFieldsSet`、四个 `buildUpdate…Request` 的名字在任务 9、10 前后一致。
- **Review Focus**:五条各有归属任务里的测试。
- **留给执行者的**:各处理函数接口里的方法清单(grep 列全)、账户 / 预算 / 目标往返测试的别名与豁免表(跑出来归类)、各表单测试里夹具的具体构造——都由测试与编译结果定,计划不替他们猜。
