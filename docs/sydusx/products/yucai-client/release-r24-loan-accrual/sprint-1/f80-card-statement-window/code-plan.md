# Code Plan — F80 信用卡账单周期改银行口径

> 依据：[spec.md](./spec.md)（用户 2026-12-08 批准）+ [design.md](./design.md)（用户 2026-12-08 批准）。
> 本文档只写实现者无法独自决定的事：改动文件、精确签名、规格钉死的数值、每个任务的测试名称与断言；不贴生产实现代码。

## Scope check

单一子系统（客户端 `core` 层的账单周期算术 `core/billing/billing_cycle.dart` 与账单拆解 `core/notifications/credit_card_statement.dart`，外加过渡覆盖注释与历史文档更正），无独立子系统拆分，一份计划覆盖全部。

## Global constraints

- **改动面**：生产代码只改 `yucai/client/lib/core/billing/billing_cycle.dart`、`yucai/client/lib/core/notifications/credit_card_statement.dart`，以及 `yucai/client/lib/core/localdb/tables/account_tables.dart`、`yucai/client/lib/core/localdb/repairs.dart` 的注释；零 UI、零表结构、零 proto、零服务端改动（`git diff main -- yucai/server` 为空）。
- **依赖边界**：`core/billing` 零 IO / 零 Flutter / 零 Drift 依赖；`core/notifications` → `core/billing` 方向不变；不新增日志。
- **日历算术**：日期加减一天一律用日历构造 `DateTime(y, m, d ± 1)`，不用 `Duration(days: ±1)`，保持本地 date-only（零时、非 UTC）且免疫夏令时。
- **固定时钟**：本票新增和改写的全部测试使用固定日期 / 注入 `clock`，不依赖 `DateTime.now()`。
- **质量门（NFR-1）**：全量 `flutter test` 不新增失败（基线 3 条已登记日期漂移：`accounts_list_tool_test.dart` ×2、`tools_caliber_test.dart` ×1）；`flutter analyze` 问题数不高于基线（469）；`git diff main -- yucai/server` 为空。
- **真库副本差分核对（NFR-2）**：改动后在冻结的 2026-12-08 真库副本上跑临时探针（不进仓库），与改动前快照 `.tmp_forensics/f80_probe_before.txt` 逐行比对，广发、招行、平安、工行四卡四值与出账日逐分一致；核对完删除临时探针。

## Review focus

规格隐含、一旦漏掉最容易伤到用户账目的 5 类输入 / 失效模式，每类都在归属任务里有对应测试：

1. **RF-1 账单日当天退款误入「上期已还」**：如果循环里把「描述含退款 && 交易日晚于 D」合在同一个 `if` 里，账单日当天的退款会掉进 `else` 被算进 `repaidSinceCents`，使上期账单与上期已还同时虚高。期望：账单日当天的退款既不进未出账也不进上期已还（`repaidSinceCents == 0`）。（归属：Task 2）
2. **RF-2 账单日当天带时分秒的交易**：真实分录常带 `HH:mm:ss`（如 `2026-12-06 23:59:59`）；若循环误用原时间戳 `t.transactionDate.isAfter(d)` 而非日历日 `date.isAfter(d)`，当天消费和退款会漏进未出账。期望：按日历日归属，`23:59:59` 仍算账单日当天。（归属：Task 2）
3. **RF-3 越界账单日（0 / 32 / 负数）防御**：`_billingDateOf` 对 `billingDay <= 0` 会静默退到上月末。期望：`latestBillingDateOnOrBefore` 只接受 `1..31`（越界抛 `RangeError`）；`breakdown` 对 `billingDay == null || billingDay < 1 || billingDay > 31` 一律返回 `null`（安全降级，不崩溃）。（归属：Task 1、Task 2）
4. **RF-4 跨年与平闰年二月末的 `billingDate` 与端点日历进位**：`31` 号卡平年二月（`end = 2026-03-01` → `billingDate = 2026-02-28`）、闰年二月（`end = 2028-03-01` → `billingDate = 2028-02-29`）、12 月 31 日跨年（`end = 2027-01-01` → `billingDate = 2026-12-31`）与 `1` 号卡跨年（`2026-12-02` → `2027-01-01` 账单）。期望：全年 365/366 天 × 典型账单日无间隙、无重叠、两函数恒自洽。（归属：Task 1）
5. **RF-5 过渡覆盖窗口的起点日与过期边界日**：覆盖生效时（`today < nextBillingDate`），起点当天（`9/19`）的消费和退款算进 9/19 账单（不进未出账、不进已还），起点当天还款仍进上期已还；`today == nextBillingDate`（`11/6` 当天）覆盖失效，回落固定日推导得 `D = 11/6`，当天消费不进未出账。（归属：Task 2）

## Tasks

### Task 1：账单周期算术改银行口径并新增 `latestBillingDateOnOrBefore`

覆盖规格：FR-1（4 个场景）、ADR-1、ADR-2、ADR-3（新函数）、ADR-5（自然月回落不变）、ADR-6（`billing_cycle_test.dart`）、RF-3（越界抛错）、RF-4（跨年/平闰年/整年性质测试）。

- **Files**
  - Modify: `yucai/client/lib/core/billing/billing_cycle.dart`
  - Modify / Test: `yucai/client/test/core/billing/billing_cycle_test.dart`
- **Interfaces**
  - Consumes: 无（纯 Dart 日历算术）
  - Produces:
    - `class BillingCycle`（保留 `const BillingCycle({required this.start, required this.end})`、`contains(DateTime)`、`==`、`hashCode`、`toString`；新增 `DateTime get billingDate` = `DateTime(end.year, end.month, end.day - 1)`）
    - `BillingCycle billingCycleOf(DateTime date, {int? billingDay})`（`billingDay` 为 `null` 或 `∉ 1..31` 时仍返回自然月 `[d.year/d.month/1, d.year/d.month+1/1)`；否则按银行口径返回 `[上个账单日 + 1 天, 本次账单日 + 1 天)`，本地 date-only）
    - `DateTime latestBillingDateOnOrBefore(DateTime date, int billingDay)`（校验 `billingDay` 在 `1..31`，越界抛 `RangeError`；返回不晚于 `date` 日历日的最近一个实际账单日，短月钳制，本地 date-only）
- **行为约束**
  - 当月实际账单日 = `_billingDateOf(y, m, billingDay)`（超过当月天数取月末）。
  - `billingCycleOf`：`!d.isAfter(thisMonthBillingDay)` 时本次账单日 = `thisMonthBillingDay`、上个账单日 = 上月实际账单日；否则本次账单日 = 下月实际账单日、上个账单日 = `thisMonthBillingDay`。返回 `start = prevBill + 1 天`、`end = bill + 1 天`（日历加一）。
  - `latestBillingDateOnOrBefore`：`!thisMonthBillingDay.isAfter(d)` 返回 `thisMonthBillingDay`，否则返回上月实际账单日。
  - 更新库级注释与类/字段文档注释，明确银行口径与 `start` / `end` / `billingDate` 含义。
- **Tests（先红后绿，全固定日期；本任务单元门跑 `test/core/billing/billing_cycle_test.dart`——`credit_card_statement.dart` 在 Task 2 切换后再跑通知层测试）**
  - `FR-1 广发卡(账单日 6 号)相邻几天归属`：
    - `2026-11-05`、`2026-11-06` → `start: 2026-10-07, end: 2026-11-07, billingDate: 2026-11-06`；
    - `2026-11-07`、`2026-12-06` → `start: 2026-11-07, end: 2026-12-07, billingDate: 2026-12-06`；
    - `2026-12-07` → `start: 2026-12-07, end: 2027-01-07, billingDate: 2027-01-06`。
  - `FR-1 账单日 1 号的卡(平安)`：
    - `2026-11-30`、`2026-12-01` → `start: 2026-11-02, end: 2026-12-02, billingDate: 2026-12-01`；
    - `2026-12-02` → `start: 2026-12-02, end: 2027-01-02, billingDate: 2027-01-01`。
  - `FR-1 账单日 31 号遇到短月`：
    - `2026-02-28` → `start: 2026-02-01, end: 2026-03-01, billingDate: 2026-02-28`；
    - `2026-03-01` → `start: 2026-03-01, end: 2026-04-01, billingDate: 2026-03-31`；
    - `2028-02-29` → `start: 2028-02-01, end: 2028-03-01, billingDate: 2028-02-29`；
    - `2026-04-30` → `start: 2026-04-01, end: 2026-05-01, billingDate: 2026-04-30`；
    - `2026-05-01` → `start: 2026-05-01, end: 2026-06-01, billingDate: 2026-05-31`。
  - `FR-1 跨年(20 号与 31 号)`：
    - `2026-12-20`（20 号）→ `start: 2026-11-21, end: 2026-12-21, billingDate: 2026-12-20`；
    - `2026-12-21`（20 号）→ `start: 2026-12-21, end: 2027-01-21, billingDate: 2027-01-20`；
    - `2026-12-31`（31 号）→ `start: 2026-12-01, end: 2027-01-01, billingDate: 2026-12-31`；
    - `2027-01-01`（31 号）→ `start: 2027-01-01, end: 2027-02-01, billingDate: 2027-01-31`。
  - 改写既有常规/短月/边界用例（20 号、12 号、28 号闰年 2/29、30 号、时间分量归一、`contains` 四边界、`==`/`hashCode`）全部改按新端点并同时断言 `billingDate`。
  - `自然月回落不变(null / 0 / 32)`：`billingCycleOf(2026-10-15)`、`billingDay: 0`、`billingDay: 32` 均返回 `[2026-10-01, 2026-11-01)`，且 `billingDate == 2026-10-31`；平年二月 `billingCycleOf(2026-02-15).billingDate == 2026-02-28`。
  - `latestBillingDateOnOrBefore 三位置、短月钳制、跨年与时间归一`：
    - 账单日前：`latestBillingDateOnOrBefore(2026-12-05, 6) == 2026-11-06`；
    - 账单日当天：`latestBillingDateOnOrBefore(2026-12-06, 6) == 2026-12-06`（含 `23:59:59` 时分秒）；
    - 账单日后：`latestBillingDateOnOrBefore(2026-12-08, 6) == 2026-12-06`；
    - 短月钳制：`latestBillingDateOnOrBefore(2026-03-20, 31) == 2026-02-28`、`latestBillingDateOnOrBefore(2026-02-28, 31) == 2026-02-28`、`latestBillingDateOnOrBefore(2028-02-29, 31) == 2028-02-29`；
    - 跨年：`latestBillingDateOnOrBefore(2026-01-05, 20) == 2025-12-20`、`latestBillingDateOnOrBefore(2027-01-01, 1) == 2027-01-01`。
  - `RF-3 latestBillingDateOnOrBefore 越界账单日抛 RangeError`：`billingDay = 0`、`-1`、`32` 均 `throwsRangeError`。
  - `RF-4 全年逐日性质测试(平年 2026 + 闰年 2028)`：遍历 2026 全年 365 天和 2028 全年 366 天 × `billingDay ∈ {1, 6, 15, 28, 30, 31}`，断言：
    - `latest = latestBillingDateOnOrBefore(d, day)` 满足 `!latest.isAfter(d)`；
    - `c = billingCycleOf(d, billingDay: day)` 满足 `c.contains(d)`、`!c.contains(DateTime(c.start.year, c.start.month, c.start.day - 1))`、`!c.contains(c.end)`；
    - `d == latest` 时 `c.billingDate == latest` 且 `c.end == DateTime(latest.year, latest.month, latest.day + 1)`；
    - `d != latest` 时 `c.start == DateTime(latest.year, latest.month, latest.day + 1)` 且 `c.billingDate.isAfter(d)`；
    - 相邻两天若周期变化，前一日周期的 `end ==` 后一日周期的 `start`（无间隙、无重叠）。
- [x] **Commit**：`feat(billing): F80-T1 账单周期算术改银行口径并新增 latestBillingDateOnOrBefore`

---

### Task 2：账单拆解按银行口径分流、提醒/面板测试补齐与注释更新

覆盖规格：FR-2（4 个场景）、FR-3（3 个场景）、FR-4（出账日标签）、NFR-3（未填账单日降级、应还≤0不提醒）、ADR-3、ADR-4、ADR-6、RF-1、RF-2、RF-3（`breakdown` 越界降级）、RF-5。

- **Files**
  - Modify: `yucai/client/lib/core/notifications/credit_card_statement.dart`
  - Modify（仅注释）: `yucai/client/lib/core/localdb/tables/account_tables.dart`（第 83–91 行，区间写法 `[9/19,11/6)` → `(9/19,11/6]`）、`yucai/client/lib/core/localdb/repairs.dart`（第 1352–1362 行同改）
  - Modify / Test: `yucai/client/test/core/notifications/credit_card_statement_test.dart`
  - Modify / Test: `yucai/client/test/core/notifications/credit_card_due_source_test.dart`
  - Modify / Test: `yucai/client/test/account/presentation/widgets/credit_card_statement_panel_test.dart`
- **Interfaces**
  - Consumes: Task 1 的 `latestBillingDateOnOrBefore(DateTime date, int billingDay)`（`package:yucai_client/core/billing/billing_cycle.dart`）
  - Produces: `CreditCardStatementDue.breakdown`、`CreditCardStatementDue.compute`（方法签名与返回类型不变）
- **行为约束**
  - 入口守卫：`if (billingDay == null || billingDay < 1 || billingDay > 31) return null;`。
  - 取最近账单日 `d`：查 `cardBillingCycleOverrides`，若存在且 `today.isBefore(next)` 则 `d = DateTime(override.cycleStart.year, override.cycleStart.month, override.cycleStart.day)`；否则 `d = latestBillingDateOnOrBefore(today, billingDay)`。不再构造也不再使用 `BillingCycle`。
  - SQL 粗筛保持 `transactionDate >= d && < tomorrow`。
  - 循环内先按日历日复核 `if (date.isBefore(d) || date.isAfter(today)) continue;`，再令 `final inUnbilled = date.isAfter(d);`：
    - `entryDelta > 0`：仅 `inUnbilled` 时 `cycleNew += entryDelta`；
    - `entryDelta < 0`：若 `t.description.contains('退款')`（先判退款，绝不落入 `else`），仅 `inUnbilled` 时 `cycleNew += entryDelta`；否则 `repaidSince += -entryDelta`（当天与之后均计）。
  - 返回 `CreditCardStatementBreakdown(billingDate: d, statementCents: currentBalanceCents - cycleNew + repaidSince, repaidSinceCents: repaidSince, cycleNewCents: cycleNew, remainingCents: remainingUnclamped < 0 ? 0 : remainingUnclamped)`。
  - 更新 `credit_card_statement.dart` 库注释、字段注释与分支注释（与银行口径一致）。
- **Tests（先红后绿，全固定日期与时钟）**
  - `credit_card_statement_test.dart` 改写与新增：
    - 改写 `跨月 clamp`（`2026-03-20`, billingDay `31`, current `500000`, `02-28` `50000`, `03-05` `70000`）：`compute == 430000`（原 `380000`）。
    - 改写 `账单日当天消费算应还,不算未出账`（`2026-09-23`, billingDay `15`, current `400000`, `09-15` `60000`, `09-16` `50000`）：`compute == 350000`（原 `290000`）。
    - 新增 `FR-2 账单日当天消费算应还,不算未出账(广发 12-08)`：current `300000`, 11-07~12-05 `150000`, 12-06 `50000`, 12-07 `100000` → `billingDate == 2026-12-06`, `cycleNewCents == 100000`, `remainingCents == 200000`, `statementCents == 200000`, `repaidSinceCents == 0`, `compute == 200000`。
    - 新增 `FR-2 今天就是账单日(广发 12-06)`：current `200000`, 11-07~12-05 `150000`, 12-06 `50000` → `billingDate == 2026-12-06`, `cycleNewCents == 0`, `remainingCents == 200000`, `statementCents == 200000`, `repaidSinceCents == 0`。
    - 新增 `FR-2 账单日当天退款冲减当天账单,不进未出账也不进已还(广发 12-08)`（覆盖 RF-1）：current `240000`, 11-07~12-05 `150000`, 12-06 消费 `50000`, 12-06 退款 `10000`（描述 `'商户退款'`）, 12-07 消费 `50000` → `cycleNewCents == 50000`, `remainingCents == 190000`, `statementCents == 190000`, `repaidSinceCents == 0`。
    - 新增 `FR-2 账单日之后的退款照旧冲减未出账(广发 12-08)`：current `190000`, 11-07~12-06 `150000`, 12-07 消费 `50000`, 12-07 退款 `10000`（描述 `'商户退款'`）→ `cycleNewCents == 40000`, `remainingCents == 150000`, `repaidSinceCents == 0`。
    - 新增 `FR-3 账单日之后还款(广发 12-08)`：current `140000`, 11-07~12-05 `150000`, 12-06 消费 `50000`, 12-07 消费 `100000`, 12-08 还款 `160000` → `cycleNewCents == 100000`, `statementCents == 200000`, `repaidSinceCents == 160000`, `remainingCents == 40000`。
    - 新增 `FR-3 账单日当天还款算上期已还(广发 12-08)`：current `120000`, 11-07~12-05 `50000`, 12-06 还款 `80000`, 12-06 消费 `50000`, 12-07 消费 `100000` → `cycleNewCents == 100000`, `statementCents == 100000`, `repaidSinceCents == 80000`, `remainingCents == 20000`。
    - 新增 `FR-3 应还不会是负数(广发 12-08)`：current `10000`, 12-07 消费 `30000` → `cycleNewCents == 30000`, `remainingCents == 0`。
    - 新增 `RF-2 账单日当天带时分秒的消费退款还款按日历日归属`：clock `2026-12-08 21:00`, billingDay `6`, current `200000`, `2026-12-06 23:59:59` 消费 `50000`、`2026-12-06 18:30:00` 退款 `10000`（`'退款'`）、`2026-12-06 22:00:00` 还款 `30000`、`2026-12-07 00:00:01` 消费 `40000` → `cycleNewCents == 40000`, `repaidSinceCents == 30000`, `remainingCents == 160000`, `statementCents == 190000`。
    - 新增 `RF-3 越界账单日(0/32)安全降级返回 null`：`breakdown(billingDay: 0)` / `breakdown(billingDay: 32)` → `null`，`compute` 回退 `currentBalanceCents`。
    - 更新 `过渡覆盖` 组（覆盖 RF-5）：
      - `命中`：在原有夹具基础上加入 `9/19` 当天消费 `40000` 与 `9/19` 当天退款 `10000`（总余额同步调整为 `330000`，即 9 月账单原额 `80000` 已还 `50000` 剩 `30000` + `9/20`、`10/19` 新消费 `300000`）→ 断言 `billingDate == 2026-09-19`, `cycleNewCents == 300000`（9/19 消费与退款均不进未出账）, `repaidSinceCents == 50000`（9/19 退款不进已还，还款进已还）, `statementCents == 80000`, `remainingCents == 30000`；另保留原「9 月账单已还清 → 应还 0」断言路径或拆成两条清晰用例。
      - 新增 `过期边界日(today == nextBillingDate)`：clock `2026-11-06 10:00`, current `90000`, `11/3` 消费 `40000`, `11/6` 消费 `50000` → `billingDate == 2026-11-06`, `cycleNewCents == 0`, `remainingCents == 90000`。
  - `credit_card_due_source_test.dart` 新增：
    - `F80/FR-2 账单日当天消费进应还,触发还款提醒`：clock `2026-12-23 10:00`（还款日 `26` 在 3 天提前窗口内，账单日 `6`），广发夹具 current `300000`, `11-20` `150000`, `12-06` `50000`, `12-07` `100000`；另种对照卡 `unbilled-only`（current `100000`, 仅 `12-07` 消费 `100000`）→ 仅广发产出候选，且 `totalCents == 200000`（对照卡应还 0 不产候选，兼守 NFR-3）。
  - `credit_card_statement_panel_test.dart` 新增：
    - `F80/FR-4 广发卡 12-08 出账日标签显示 12/6 出账 与 1/6 出账`：`billingDay: 6, repaymentDay: 26`, `breakdown(billingDate: 2026-12-06, statement: 200000, repaid: 0, cycleNew: 100000, remaining: 200000)`, clock `2026-12-08` → 断言 `(12/6 出账)`、`1/6 出账` 与 `¥2,000.00` 可见。
- **收尾核对（任务转绿后、整功能评审前）**
  - **历史文档更正（ADR-7，随文档提交落仓）**：
    - `docs/sydusx/products/yucai-client/release-r24-loan-accrual/sprint-1/f79-gf-card-loan-realign/spec.md`（Out of scope 第 1 条 + Grill record「账单里那 4.07 不在本票」后各加一句 2026-12-08 F80 更正）；
    - 同目录 `feature.md`（概述尾段 + 非目标首句后各加一句更正）与 `code-ledger.md`（质量门一节补一句更正）；
    - `docs/sydusx/products/yucai-client/release-r20-billing-cycle/release.md`（Decisions 首条后加一句：2026-12-08 被 R24 F80 推翻，见 F80 spec）。
  - **真库副本差分核对（NFR-2，不进仓库）**：跑 `zz_f80_realdb_probe_test.dart` 输出到 `.tmp_forensics/f80_probe_after.txt`，与 `f80_probe_before.txt` 逐字节 diff 为空；随后删除 `zz_f80_realdb_probe_test.dart`。
  - **全量质量门（NFR-1）**：`flutter test`（不新增失败）、`flutter analyze`（不高于基线 469）、`git diff main -- yucai/server` 为空。
- [x] **Commit**：`feat(billing): F80-T2 账单拆解按银行口径分流并补齐提醒与面板单测`
