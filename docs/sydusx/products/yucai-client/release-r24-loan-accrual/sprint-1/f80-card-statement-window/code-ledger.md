# code-ledger — F80 信用卡账单周期改银行口径

> 执行方式：当前会话直做（Inline，用户 2026-12-08 确认 `code-plan.md` 时选定）；按任务严格先红后绿 TDD 并逐任务提交，结束后派本会话内的全新上下文子代理做整功能双轴评审（`sydusx-review`）。

## 任务记录

- 任务完成：Task 1 · 提交 `c798727e` · 任务评审：Inline（以单测 TDD 为任务门，整功能由结尾全新上下文子代理把关） · 修复轮 0
  - 证据：RED 编译缺 `BillingCycle.billingDate` 与 `latestBillingDateOnOrBefore` → GREEN `billing_cycle_test.dart` 16/16 通过（含 2026/2028 全年逐日性质测试与 RF-3/RF-4）、`dart analyze` 0 问题。
- 任务完成：Task 2 · 提交 `9e7c1d81` · 任务评审：Inline · 修复轮 0
  - 证据：RED 10 条边界/分流/越界测试按预期失败 → GREEN 跨文件 84/84 通过（`billing_cycle_test.dart`、`credit_card_statement_test.dart`、`credit_card_due_source_test.dart`、`credit_card_statement_panel_test.dart`、`credit_card_repay_dialog_test.dart`）、触及的 8 个文件 `dart analyze` 0 问题。

## 注释与重构自查（步骤 4–5）

- `billing_cycle.dart`、`credit_card_statement.dart`、`account_tables.dart`、`repairs.dart` 所有改动处及新增公开符号（`BillingCycle.billingDate`、`latestBillingDateOnOrBefore`）均有清晰中文文档注释；全仓检索确认无残留按旧「拍板 A」解释的注释，无需额外重构提交。
- 历史文档更正（ADR-7）已随文档提交落仓：F79 `spec.md`、`feature.md`、`code-ledger.md` 补注 4.07 真相指向 F80；R20 `release.md` 补注拍板 A 已被 F80 推翻。

## 质量门与真库副本核对

- **真库副本一次性核对（NFR-2）**（冻结副本 `.tmp_forensics/gf1208_user_update/yucai.db{,-wal,-shm}`，固定时钟 `2026-12-08 21:00`，临时探针 `zz_f80_realdb_probe_test.dart` 用完即删）：
  - `diff -u f80_probe_before.txt f80_probe_after.txt` 输出为空（`DIFF_EXIT=0`），四张在用信用卡的四个拆解数与出账日逐分一致：
    - 工商银行信用卡：`balance=0, statement=0, repaid=0, cycleNew=0, remaining=0, billingDate=2026-11-28`
    - 平安银行信用卡：`balance=31963, statement=347930, repaid=347930, cycleNew=31963, remaining=0, billingDate=2026-12-01`
    - 广发银行信用卡：`balance=366217, statement=299467, repaid=0, cycleNew=66750, remaining=299467, billingDate=2026-12-06`
    - 招商银行信用卡：`balance=19759, statement=121613, repaid=121613, cycleNew=19759, remaining=0, billingDate=2026-12-05`
- **全量 `flutter test`（NFR-1）**：`+3445 ~1 -3`（基线 `+3440 ~1 -3`，零新增失败；3 条失败均为已登记的基线存量日期漂移测试：`test/assistant/data/tools/accounts_list_tool_test.dart` ×2、`test/assistant/data/tools/tools_caliber_test.dart` ×1）。
- **全量 `flutter analyze`（NFR-1）**：468 条（基线 469 条，本票触及文件 0 问题）。
- **服务端改动（NFR-1）**：`git diff main -- yucai/server` = 0 行。

## 整功能评审记录

- 评审方式：全新上下文评审（子代理） · 评审包 `.sydusx/f80-card-statement-window/review-package.diff`（已按评审通过后清理规则删除，完整裁决已自包含记于本节） · 范围 `603e2810..4d0c11dc`（7 commits）
- 裁决：**PASS**（Standards：0 Critical / 0 Important / 1 Minor；Spec：0 Critical / 0 Important / 1 Minor；Worst：Minor；执行期无 `裁定：` 偏离）。
- 延后的轻微问题：上/下月日历进位三元表达式在文件内重复出现 3 次，可后续提取 `_billingDateOfMonthOffset` 辅助函数消除（yucai/client/lib/core/billing/billing_cycle.dart · latestBillingDateOnOrBefore / billingCycleOf）
- 延后的轻微问题：`spec.md` 7 条需求框与 `feature.md` 4 条故事框尚未置 `[x]`，待收口合并阶段统一勾选（docs/sydusx/products/yucai-client/release-r24-loan-accrual/sprint-1/f80-card-statement-window/spec.md · feature.md）
- 已处理的延后项：`spec.md` 7 条需求框与 `feature.md` 4 条故事框尚未置 `[x]` · 提交 随收口提交落仓 · 起因 合并后按 F79 先例在收口提交中统一勾选
- **合并树验证（`main` `9d9d2bde`）**：全量 `flutter test` `+3446 -3`（0 跳过、零新增失败，3 条仍为已登记基线日期漂移）；工作树 `.claude/worktrees/r24-f80` 已移除、`feature/r24-f80` 已删除。
