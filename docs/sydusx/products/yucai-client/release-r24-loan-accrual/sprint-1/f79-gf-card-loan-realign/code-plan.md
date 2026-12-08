# Code Plan — F79 广发财智金期表对齐银行

> 依据：[spec.md](./spec.md)（用户 2026-12-08 批准）+ [design.md](./design.md)（用户 2026-12-08 批准）。
> 本文件只写实现者无法独自决定的事：改动文件、精确签名、规格钉死的常量与真值、每个任务的测试名称与断言；不贴实现代码。

## Scope check

单一子系统（本地数据库启动修复管道 `yucai/client/lib/core/localdb/repairs.dart` 及其测试 `yucai/client/test/core/localdb/f79_gf_card_loan_realign_test.dart`），无独立子系统拆分，一份计划覆盖全部。

## Global constraints

- **改动面**：生产代码只改 `yucai/client/lib/core/localdb/repairs.dart`；不改表结构、不动 `debt/`、`backup/`、`yucai/server/`（`git diff main -- yucai/server` 为空）。
- **依赖边界**：`repairs.dart` 不 import `debt/` 或 `core/recurrence/`；日期计算在本文件内用按起始日重锚加月函数完成，绝不连调 `_plusOneMonthClamped`。
- **固定值与常量**：
  - 完成标记：`app_meta.key = 'gf_card_loan_realign_v1'`，`value = 'done'`，`InsertMode.insertOrIgnore`，五笔处理完后再写。
  - 五笔债务 ID 清单（硬编码，银行真值锚定）：
    - 五万：`8536192d-6c3a-4041-b61c-d35f8549dce4`（起始日 `2024-11-29`）
    - 一万二：`610bb714-6915-479c-9460-087750279dad`（起始日 `2025-05-20`）
    - 一万：`b4777e33-2d58-45b0-b976-6dfc0a5d00eb`（起始日 `2025-10-09`）
    - 九千：`d8a9a10d-f0a0-462f-876e-2ad4373f4db7`（起始日 `2026-01-12`）
    - 一万四：`f76679df-10fc-4506-919b-d2d14d59373d`（起始日 `2026-05-19`）
  - 并入交易描述：`信用卡分期 ${debt.counterparty}`；贷款利息账户：`name == '贷款利息' && accountType == 5`。
- **删除管道**：通过 `TransactionLocalDataSource(db, BalanceLocalUpdater(db)).delete(txnId)` 删除（`writeTombstone: false`，不写同步墓碑）。
- **零时钟依赖**：修复代码不调用 `DateTime.now()`；所有测试使用固定日期。
- **不新增日志**（ADR-10）；若因意外需日志，须为英文结构化日志。
- **无测试专用生产钩子**：原子性回滚测试用 SQLite `BEFORE UPDATE` 触发器制造中途失败，不在生产函数上加测试开关或回调。
- **质量门**：`flutter test` 失败数不多于基线 3 条（`accounts_list_tool_test.dart` ×2、`tools_caliber_test.dart` ×1），`flutter analyze` 问题数不高于基线。

## Review focus

规格隐含、一旦漏掉最容易伤到用户账目的 5 类输入/失效模式，每类都在归属任务里有对应测试：

1. **RF-1 零息两腿末期交易**：旧末期 `interestCents == 0` 时自动并入交易只有 2 腿（借债务账户 + 贷信用卡，无「贷款利息」腿）→ 必须识别并冲销；若此时多出第 3 腿则整笔跳过。（归属：Task 2）
2. **RF-2 解挂或细微偏差的末期交易**：债务 `collectionAccountId == null`、或末期交易任一腿金额差 1 分、或利息腿落在非支出类账户（`accountType != 5`）、或分录反方向非零 → 绝不删除，整笔债务原样不动，其余合规债照常修复。（归属：Task 2）
3. **RF-3 空字符串挂接与相邻两期差 1 分**：中间期 `transactionId == ''`（真库 10k 2026-10-09 实况）前移后归一为 `null`；旧末期 `transactionId == ''` 视作无交易照常前移；相邻两期应还差 1 分（真库 50k `218332 → 218331`）前移后 `paidCents` 取本行自己的 `totalCents`。（归属：Task 1）
4. **RF-4 乱序落库与非规则期表**：期表行按乱序插入数据库时仍按日期升序识别与前移；仅 1 期或中间跳月/偏移 1 天（如导入银行计划）的期表整笔跳过、零写入。（归属：Task 1）
5. **RF-5 标记门控与空库/缺债防御**：完成标记已存在时直接返回、不改动数据；空库或清单里只有部分债在场时不报错并写入标记。（归属：Task 1）

## Tasks

### Task 1：日期重锚、期表识别、前移规则与幂等/白名单守卫

覆盖规格：FR-1、FR-2、NFR-2（重复执行与中断重入）、NFR-3（非清单不动）、RF-3、RF-4、RF-5。

- **Files**
  - Modify: `yucai/client/lib/core/localdb/repairs.dart`（文末追加）
  - Create / Test: `yucai/client/test/core/localdb/f79_gf_card_loan_realign_test.dart`
- **Interfaces**
  - Consumes: `AppDatabase`、`db.debts`、`db.paymentScheduleEntries`、`db.transactions`、`db.appMeta`
  - Produces:
    - `Future<void> realignGfCardLoanSchedules(AppDatabase db)`（公开顶层函数，供 `runRepaymentHistoryRepairOnce` 与测试调用）
    - `DateTime _addMonthsClamped(DateTime base, int months)`（文件私有：每次从 `base` 的 UTC 年月日重锚加 `months` 个月，短月钳到月末，返回 UTC 零点）
    - 常量 `_f79MarkerKey = 'gf_card_loan_realign_v1'` 与 5 笔白名单 `_f79GfDebtIds`
- **行为约束（本任务边界）**
  - 日期比较统一归一到 UTC 零点（`DateTime.utc(d.toUtc().year, d.toUtc().month, d.toUtc().day)`）。
  - 对白名单内每笔债务：读取债务头行与期表（按 `paymentDate` 升序）。若债务不存在、期表为空或 `< 2` 期、首期已等于 `startDate`（已前移）、或任一期 `k`（`1..n`）不等于 `_addMonthsClamped(startDate, k)` → 跳过。
  - 若旧末期 `transactionId` 非空且对应交易行存在于 `transactions` 表，本任务先暂跳过该笔（留给 Task 2 的 L4 校验与冲销接管）。
  - 在单笔 `db.transaction` 内按原快照整体重算后写入：
    - 第 1 行：`paymentDate = startDate`、`paid = true`、`paidCents = old[0].totalCents`、`transactionId = null`；
    - 第 `i` 行（`1 <= i < n`）：`paymentDate = old[i-1].paymentDate`、`paid = old[i-1].paid`、`paidCents = old[i-1].paid ? old[i].totalCents : 0`、`transactionId = (old[i-1].transactionId?.isEmpty ?? true) ? null : old[i-1].transactionId`；
    - 每行的 `principalCents / interestCents / totalCents / discountCents` 不变；
    - 更新 `debts.dueDate = old[n-2].paymentDate`。
  - 五笔遍历完毕后，以 `InsertMode.insertOrIgnore` 写入 `app_meta('gf_card_loan_realign_v1', 'done')`。
- **Tests（先红后绿，全固定日期、手算字面量）**
  - `shifts50k24Periods_preservesFebClampAndAmountsAndDueDate`：种入 50k（起始 `2024-11-29`，24 期 `2024-12-29..2026-11-29`，含 `2025-02-28`、`2025-03-29`、`2026-02-28`，第 22/23/24 期应还 `218332 / 218332 / 218331`，末期无交易）→ 断言第 1 期 `2024-11-29`（`paid=true, paidCents=218328, txnId=null`）、第 4 期 `2025-02-28`、第 5 期 `2025-03-29`、第 16 期 `2026-02-28`、第 24 期 `2026-10-29`（`paid=true, paidCents=218331` — RF-3 差 1 分取本行）、`dueDate == 2026-10-29`、每行 `principal/interest/total` 与前移前逐位相等。
  - `paidAndTxnLinkFollowDates_futureRemainsUnpaid_emptyLinkNormalized`：种入 14k（起始 `2026-05-19`，前 6 期已还，第 5/6 期分别挂 `txn-oct` @ `2026-10-19`、`txn-nov` @ `2026-11-19`，第 7..24 期未还）与 10k（第 12 期 `2026-10-09` 挂 `''` 空串，第 13 期挂 `txn-10k-nov`，旧末期挂 `''` 空串 — RF-3）→ 断言 14k 的 `2026-11-19`（现第 7 期）挂 `txn-nov`、`2026-12-19..2028-04-19` 共 17 期未还且 `paidCents == 0`、`txn-oct`/`txn-nov` 本身日期金额不变且无孤儿/无双挂；10k 现第 13 期（`2026-10-09`）`transactionId == null`、现末期 `2027-09-09`、未还 10 期。
  - `outOfOrderRows_sortedBeforeShift_and_irregularOrSinglePeriod_skipped`（RF-4）：一笔白名单债按倒序/乱序插入 4 期 → 正确前移；另两笔白名单债分别只有 1 期、或第 3 期偏移 1 天 → 整笔零改动。
  - `nonWhitelistDebt_untouched_and_emptyDbWritesMarker`（NFR-3 + RF-5）：空库跑一次写入标记；非清单同形态债（含账户余额与交易）逐位不变。
  - `idempotent_markerGate_reentryWithoutMarker_and_interruptedResume`（NFR-2 + RF-5）：①标记已置时即使债未前移也不动；②五笔修完删标记再跑数据零变化；③首次仅种前两笔运行，再补后三笔并删标记重跑 → 前两笔不变、后三笔完成、标记写入。
- [x] **Commit**：`feat(debt): F79-T1 广发财智金期表识别与前移一期核心修复及单测`

### Task 2：旧末期交易形态校验（L4）、嵌套事务冲销与逐笔原子性

覆盖规格：FR-3、NFR-2（逐笔原子与中断重入）、RF-1、RF-2。

- **Files**
  - Modify: `yucai/client/lib/core/localdb/repairs.dart`
  - Modify / Test: `yucai/client/test/core/localdb/f79_gf_card_loan_realign_test.dart`
- **Interfaces**
  - Consumes: Task 1 的 `realignGfCardLoanSchedules`、`TransactionLocalDataSource`、`BalanceLocalUpdater`
  - Produces:
    - 文件私有辅助 `Future<bool> _matchesGfAutoMergeLastEntry(AppDatabase db, Debt debt, PaymentScheduleEntry oldLast, Transaction txn)`（实现 L4 全部校验）
    - `realignGfCardLoanSchedules` 在单笔 `db.transaction` 内先 `await txns.delete(lastTxnId)`（不写墓碑）再更新期表与 `dueDate`；若 `lastTxnId` 指向的交易行已不存在，则不删、照常前移。
- **L4 精确校验项（均针对旧末期 `oldLast` 自身字段）**
  1. `debt.collectionAccountId != null && debt.collectionAccountId!.isNotEmpty`；
  2. `txn.transactionDate` 按 UTC 年月日等于 `oldLast.paymentDate`；
  3. `txn.description == '信用卡分期 ${debt.counterparty}'`；
  4. 读 `transactionEntries`：
     - 期望腿数：`oldLast.interestCents > 0 ? 3 : 2`；条目数必须严格相等；
     - 恰有 1 腿：`accountId == debt.accountId && debitCents == oldLast.principalCents && creditCents == 0`；
     - 若 `oldLast.interestCents > 0`：恰有 1 腿指向名称 `'贷款利息'` 且 `accountType == 5` 的账户，且 `debitCents == oldLast.interestCents && creditCents == 0`；
     - 恰有 1 腿：`accountId == debt.collectionAccountId && debitCents == 0 && creditCents == oldLast.totalCents`。
  5. 任一条不满足 → 该笔债务整笔跳过（不删交易、不移期表、不改到期日），继续处理白名单下一笔。
- **Tests（先红后绿，全固定日期、手算字面量）**
  - `reverses50kPhantomLastTxn_restoresThreeAccountBalances_noTombstone`（FR-3 真值）：种入广发卡（`581757`）、财智金（`1883330`）、贷款利息（`308594`）及 50k 末期 `2026-11-29`（`P=217508, I=823, T=218331`）与对应 3 腿交易 → 跑修复后断言：该交易与分录不存在、`sync_tombstones` 为空、广发卡 `363426`、财智金 `2100838`、贷款利息 `307771`、期表无行引用该交易且第 24 期日期 `2026-10-29`。
  - `zeroInterestLastTxn_twoLegsDeleted_extraLegSkipped`（RF-1）：旧末期 `interestCents == 0, principal == total == 50000`；两腿交易被删、卡减 `50000`、载体加 `50000`；多出第 3 腿时整笔不动。
  - `mismatchedLastTxn_leavesDebtUntouched_siblingStillRepaired`（FR-3 + RF-2）：分别验证 6 种不符（描述不对 / 多一腿 / 日期差一天 / 本金差 1 分 / `collectionAccountId == null` / 利息腿挂在 `accountType == 2` 非支出账户）→ 该笔期表、交易、余额零变化，同批另一笔合规债照常前移。
  - `danglingLastTxnLink_shiftsWithoutErrorOrBalanceChange`：旧末期挂接一个不存在的交易 ID → 照常前移，三账户余额不变。
  - `midDebtFailure_rollsBackTxnDeletionAndBalances_andRetrySucceeds`（NFR-2 / ADR-5 逐笔原子）：在 `payment_schedule_entries` 上建 `BEFORE UPDATE` 触发器 `RAISE(ABORT, 'boom')` → 断言调用抛异常、末期交易和分录仍在、三账户余额回滚为 `581757 / 1883330 / 308594`、期表与 `dueDate` 未改、无完成标记；删触发器后重跑成功落到 `363426 / 2100838 / 307771` 且写入标记。
- [x] **Commit**：`feat(debt): F79-T2 旧末期并入交易形态校验、嵌套事务冲销与原子性验证`

### Task 3：挂载启动修复链、修复先于自动并入（NFR-4）与全五笔验收回归

覆盖规格：FR-1 五笔验收真值、NFR-2 从旧备份恢复、NFR-4 修复先于自动并入、NFR-1 质量门 + 真库副本一次性核对（不入库）。

- **Files**
  - Modify: `yucai/client/lib/core/localdb/repairs.dart`（`runRepaymentHistoryRepairOnce` 末尾调用 `await realignGfCardLoanSchedules(db);`）
  - Modify / Test: `yucai/client/test/core/localdb/f79_gf_card_loan_realign_test.dart`
- **Interfaces**
  - Consumes: `runRepaymentHistoryRepairOnce(AppDatabase db)`、`realignGfCardLoanSchedules(AppDatabase db)`、`DebtLocalDataSource.catchupCardLoanMerges({DateTime? now, bool markPending})`
  - Produces: `runRepaymentHistoryRepairOnce` 链尾挂载点（无需新接口）
- **Tests（先红后绿，全固定日期、手算字面量）**
  - `pipelineInvocation_runsRealignAndSetsMarker_backupRestoreScenario`（NFR-2 旧备份恢复）：清空 `gf_card_loan_realign_v1` 标记模拟旧库文件恢复，调用 `runRepaymentHistoryRepairOnce(db)`（其余标记预置 done 隔离无关修复）→ 断言修复执行且标记写入。
  - `repairBeforeCatchup_fiveDebtsEndState_andNoNewMergeOn20261208`（FR-1 五笔验收真值 + NFR-4）：种入与真库同形态的五笔广发财智金（含 50k 11-29 幻影交易及 12k/10k/9k/14k 真实期次）、初始余额 `581757 / 1883330 / 308594` → 先跑 `runRepaymentHistoryRepairOnce(db)` 再跑 `DebtLocalDataSource(db, txns).catchupCardLoanMerges(now: DateTime.utc(2026, 12, 8))` → 断言：
    - 零新增交易，三账户余额保持 `363426 / 2100838 / 307771`；
    - 五笔新到期日与未还期数精确等于：50k `2026-10-29` / `0` 期、12k `2027-04-20` / `5` 期、10k `2027-09-09` / `10` 期、9k `2027-12-12` / `13` 期、14k `2028-04-19` / `17` 期。
- **收尾核对（不入库）**
  - 拷贝真库（`yucai.db` + `-wal` + `-shm`）至 `.tmp_forensics/gf1208_verify/`，用临时测试打开该副本触发真实 `beforeOpen` 修复链 + `catchupCardLoanMerges(now: DateTime.utc(2026, 12, 8))`，核对卡 `3,634.26`、财智金 `21,008.38`、贷款利息 `3,077.71`、五笔剩余 `0/5/10/13/17`；核对完删除临时测试文件。
  - 全量 `flutter test`、`flutter analyze`、`git diff main -- yucai/server` 为空。
- [x] **Commit**：`feat(debt): F79-T3 挂载启动修复链并补齐五笔验收与先于自动并入回归`

## Plan check（确认门前自查）

1. **需求覆盖**：FR-1（T1+T3）、FR-2（T1）、FR-3（T2）、NFR-1（全局约束+T3 收尾）、NFR-2（T1+T2+T3）、NFR-3（T1）、NFR-4（T3）、真库副本一次性核对（T3）全部落位，无遗漏。
2. **任务无歧义**：精确到文件路径、函数签名、常量、L4 逐条校验条件、测试名称与字面量断言，无「TBD」「处理边界」空话；原子性测试明确用 SQLite 触发器，不污染生产接口。
3. **名字一致**：`realignGfCardLoanSchedules`、`_addMonthsClamped`、`gf_card_loan_realign_v1`、5 个 UUID 与 `design.md` 逐字一致。
4. **评审重点全有测试**：RF-1→T2、RF-2→T2、RF-3→T1、RF-4→T1、RF-5→T1，无悬空条目。
5. **篇幅相称**：无实现代码正文，只含签名、规则与测试断言，篇幅与 `spec.md`（145 行）相称。
