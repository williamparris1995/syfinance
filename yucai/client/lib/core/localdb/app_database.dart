import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path_provider/path_provider.dart';

import 'daos/account_dao.dart';
import 'daos/agent_audit_dao.dart';
import 'daos/budget_dao.dart';
import 'daos/debt_dao.dart';
import 'daos/derived_dao.dart';
import 'daos/goal_dao.dart';
import 'daos/holding_dao.dart';
import 'daos/reference_dao.dart';
import 'daos/sync_cursor_dao.dart';
import 'daos/sync_tombstone_dao.dart';
import 'daos/tag_dao.dart';
import 'daos/template_dao.dart';
import 'daos/transaction_dao.dart';
import 'sync_state.dart' show SyncState;
import 'tables/account_tables.dart';
import 'tables/agent_audit_table.dart';
import 'tables/budget_tables.dart';
import 'tables/debt_tables.dart';
import 'repairs.dart' show runRepaymentHistoryRepairOnce;
import 'tables/app_meta.dart';
import 'tables/reminder_tables.dart';
import 'tables/derived_tables.dart';
import 'tables/goal_tables.dart';
import 'tables/holding_tables.dart';
import 'tables/inbox_tables.dart';
import 'tables/reference_tables.dart';
import 'tables/sync_tables.dart';
import 'tables/tag_tables.dart';
import 'tables/template_tables.dart';
import 'tables/transaction_tables.dart';

part 'app_database.g.dart';

/// Local-first store (R6): drift is the primary storage while unbound and the
/// mirror after binding. Contract tables follow the server backup payload
/// (design.md ADR-3); timestamps persist as text (build.yaml) to keep the
/// RFC3339-compatible wire form.
@DriftDatabase(
  tables: [
    Accounts,
    ChartOfAccounts,
    CardBillingCycleOverrides,
    Transactions,
    TransactionEntries,
    Debts,
    PaymentScheduleEntries,
    ContractAttachments,
    ReminderLogs,
    ReminderDismissals,
    InboxEntries,
    Budgets,
    BudgetItems,
    Goals,
    GoalAccountLinks,
    GoalDebtLinks,
    Tags,
    TransactionTags,
    TransactionTemplates,
    AppMeta,
    Holdings,
    HoldingTransactions,
    Currencies,
    RateHistories,
    Securities,
    SecurityPriceHistories,
    DebtProgressSnapshots,
    GoalProgressSnapshots,
    HoldingSnapshots,
    HoldingLots,
    SyncTombstones,
    SyncCursors,
    AgentAudits,
  ],
  daos: [
    AccountDao,
    TransactionDao,
    DebtDao,
    BudgetDao,
    GoalDao,
    TagDao,
    TemplateDao,
    HoldingDao,
    ReferenceDao,
    DerivedDao,
    SyncTombstoneDao,
    SyncCursorDao,
    AgentAuditDao,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor]) : super(executor ?? _openConnection());

  /// 库文件名(E2E 隔离用 dart-define):--dart-define=YUCAI_DB_FILE=
  /// yucai_test.db → 集成测试在独立库上跑,用户真实库(yucai.db)永不被
  /// 测试触碰。F21-T1 抽为公共常量:清空重置(DataResetController)删库
  /// 文件时复用同一解析,保证删的就是当前打开的那个库(单一事实源)。
  static const dbFileName =
      String.fromEnvironment('YUCAI_DB_FILE', defaultValue: 'yucai.db');

  /// The file path resolves lazily on first query so DI registration stays
  /// synchronous (path_provider needs a live platform binding).
  static QueryExecutor _openConnection() => LazyDatabase(() async {
        final dir = await getApplicationSupportDirectory();
        final file = File('${dir.path}/$dbFileName');
        return NativeDatabase.createInBackground(file);
      });

  /// Lightweight startup self-check (R6 F): SQLite integrity plus dangling
  /// reference counts on the cross-module FK-by-convention columns.
  /// Returns (ok, detail); display-only — never repairs.
  Future<(bool, String)> integrityCheck() async {
    final integrity = await customSelect('PRAGMA integrity_check').get();
    final integrityOk =
        integrity.isNotEmpty && integrity.first.data.values.first == 'ok';
    if (!integrityOk) {
      return (false, '数据库完整性校验失败');
    }
    final dangling = <String, int>{};
    Future<void> count(String label, String sql) async {
      final rows = await customSelect(sql).get();
      final n = (rows.isNotEmpty ? rows.first.data.values.first : 0) as int;
      if (n > 0) dangling[label] = n;
    }
    await count('交易分录账户', '''
      SELECT COUNT(*) AS n FROM transaction_entries e
      WHERE NOT EXISTS (SELECT 1 FROM accounts a WHERE a.id = e.account_id)
    ''');
    await count('预算项账户', '''
      SELECT COUNT(*) AS n FROM budget_items i
      WHERE NOT EXISTS (SELECT 1 FROM accounts a WHERE a.id = i.account_id)
    ''');
    await count('目标关联账户', '''
      SELECT COUNT(*) AS n FROM goal_account_links l
      WHERE NOT EXISTS (SELECT 1 FROM accounts a WHERE a.id = l.linked_id)
    ''');
    if (dangling.isNotEmpty) {
      final parts = dangling.entries.map((e) => '${e.key}×${e.value}').join('、');
      return (false, '悬挂引用($parts)');
    }
    return (true, '');
  }

  @override
  int get schemaVersion => 18;

  /// 幂等加列:先查 PRAGMA table_info,列已存在则跳过。
  /// 背景:库文件可能被不同版本的 App 触碰(安装版/调试版/手工恢复备份),
  /// user_version 与真实列结构可能脱节,盲 ALTER 会撞 duplicate column。
  Future<void> _addColumnIfAbsent(TableInfo table, GeneratedColumn column) async {
    final cols =
        await customSelect('PRAGMA table_info(' + table.actualTableName + ')').get();
    final exists = cols.any((r) => r.data['name'] == column.name);
    if (!exists) {
      await createMigrator().addColumn(table, column);
    }
  }

  /// 幂等建索引:先查 sqlite_master,已存在则跳过。缘由:drift 的
  /// createIndex 生成裸 CREATE INDEX(无 IF NOT EXISTS),而旧迁移测试
  /// 伪造旧库只回拨 user_version 不清库,重放迁移会撞 duplicate index
  /// (v16 agent_audit 索引 = 全链首个建索引迁移)。
  Future<void> _createIndexIfAbsent(Index index) async {
    final rows = await customSelect(
        "SELECT name FROM sqlite_master WHERE type='index' "
        "AND name='${index.entityName}'").get();
    if (rows.isEmpty) {
      await createMigrator().createIndex(index);
    }
  }

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) => m.createAll(),
        // Mechanism only (spec FR-5): add per-version steps when the schema
        // evolves beyond v1.
        onUpgrade: (m, from, to) async {
          // v1→v2(B1 通知):新增 ReminderLogs(当日去重记录)。
          if (from < 2) {
            await m.createTable(reminderLogs);
          }
          // v2→v3(F10 FR-3/FR-4,design ADR-2/ADR-4):8 头表加 sync_state
          // 列(NOT NULL DEFAULT 'synced',ALTER TABLE 回填既有行 = synced)
          // + 增 SyncTombstones 墓碑表。仅加列/建表,既有数据无损。
          if (from < 3) {
            await _addColumnIfAbsent(accounts, accounts.syncState);
            await _addColumnIfAbsent(transactions, transactions.syncState);
            await _addColumnIfAbsent(debts, debts.syncState);
            await _addColumnIfAbsent(budgets, budgets.syncState);
            await _addColumnIfAbsent(goals, goals.syncState);
            await _addColumnIfAbsent(holdings, holdings.syncState);
            await _addColumnIfAbsent(tags, tags.syncState);
            await _addColumnIfAbsent(transactionTemplates, transactionTemplates.syncState);
            await m.createTable(syncTombstones);
          }
          // v3→v4(F17-T2 FR-3,design ADR-3):增 SyncCursors 拉取游标表
          // (单行;缺省 0 = since 从头拉,幂等无害)。仅建表,无损。
          if (from < 4) {
            await m.createTable(syncCursors);
          }
          // v4→v5(2026-09 担保人字段 + 合同附件):Debts 加 guarantor_name /
          // guarantor_contact 两列(text NOT NULL DEFAULT '',存量行回填空串,
          // 语义 = 无担保人)+ 增 ContractAttachments 附件表(本地 v1)。
          // 仅加列/建表,既有数据无损。
          if (from < 5) {
            await _addColumnIfAbsent(debts, debts.guarantorName);
            await _addColumnIfAbsent(debts, debts.guarantorContact);
            await m.createTable(contractAttachments);
          }
          // v5→v6(周期规则统一):TransactionTemplates 加 interval/weekday_mask/
          // monthly_mode/nth 四列,Debts 加 cycle/interval/weekday_mask/
          // monthly_mode/nth 五列(全部 NOT NULL 带默认 = 旧「按月/单间隔」
          // 行为,存量行零迁移)。仅加列,无损。
          if (from < 6) {
            await _addColumnIfAbsent(
                transactionTemplates, transactionTemplates.interval);
            await _addColumnIfAbsent(
                transactionTemplates, transactionTemplates.weekdayMask);
            await _addColumnIfAbsent(
                transactionTemplates, transactionTemplates.monthlyMode);
            await _addColumnIfAbsent(transactionTemplates, transactionTemplates.nth);
            await _addColumnIfAbsent(debts, debts.cycle);
            await _addColumnIfAbsent(debts, debts.interval);
            await _addColumnIfAbsent(debts, debts.weekdayMask);
            await _addColumnIfAbsent(debts, debts.monthlyMode);
            await _addColumnIfAbsent(debts, debts.nth);
          }
          // v6→v7(2026-09-17「上传卡住」修复):重建 contract_attachments 去掉
          // debt_id 对本地 debts 的外键 —— 在线创建的债务头行由镜像异步回填,
          // 先到的附件行命中 FK(constraint failed)打断表单 pop。SQLite 不能
          // ALTER 删 FK,走 rename→create→copy→drop 整表重建;本地 overlay 表
          // 必须容忍指向服务端 id,数据无损。
          if (from < 7) {
            // renameTable(table, oldName) 的参数序是「新表信息, 旧名」,不便
            // 表达「改名让位」,故重命名走原生 SQL:
            await customStatement(
                'ALTER TABLE contract_attachments RENAME TO contract_attachments_v6');
            await m.createTable(contractAttachments);
            await customStatement(
                'INSERT OR IGNORE INTO contract_attachments '
                '(id, debt_id, original_name, stored_name, size_bytes, attached_at) '
                'SELECT id, debt_id, original_name, stored_name, size_bytes, attached_at '
                'FROM contract_attachments_v6');
            await m.deleteTable('contract_attachments_v6');
          }
          // v7→v8(利息一次性减免):Debts 加 interest_waived_cents
          // (NOT NULL DEFAULT 0,存量行 = 无减免)。仅加列,无损。
          if (from < 8) {
            await _addColumnIfAbsent(debts, debts.interestWaivedCents);
          }
          // v8→v9:AppMeta 键值元数据表(一次性修复标记等)。
          if (from < 9) {
            await m.createTable(appMeta);
          }
          // v9→v10(2026-09 信用卡还款催办):增 ReminderDismissals
          // 「不再提醒」挂失表。仅建表,无损。
          if (from < 10) {
            await m.createTable(reminderDismissals);
          }
          // v10→v11(2026-09 到期常显提醒):增 InboxEntries 收件箱台账表
          // (design ADR-4)。仅建表,无损;无数据回填(候选入窗起记)。
          if (from < 11) {
            await m.createTable(inboxEntries);
          }
          // v11→v12(卡贷):Debts 加 billing_day(月度账单日锚点,0=锚起始
          // 日旧行为)与 flat_fee_cents(每期固定手续费,0=常规摊销)两列。
          // 仅加列,存量行零迁移;普通债务恒 0,行为不变。
          if (from < 12) {
            await _addColumnIfAbsent(debts, debts.billingDay);
            await _addColumnIfAbsent(debts, debts.flatFeeCents);
          }
          // v12→v13(F50 卡贷额度占用):Debts 加 counts_toward_card_limit
          // (INTEGER NOT NULL DEFAULT 1,存量行回填 = 计入,行为零变化;
          // 备用金类「独立额度不占卡」由用户置 false)。仅加列,无损。
          if (from < 13) {
            await _addColumnIfAbsent(debts, debts.countsTowardCardLimit);
          }
          // v13→v14(2026-10-20 广发账单日变更):增 CardBillingCycleOverrides
          // 账单周期过渡覆盖表(一行一卡,breakdown 消费;行由 repairs 按
          // 银行事实播种)。仅建表,无损。
          if (from < 14) {
            await m.createTable(cardBillingCycleOverrides);
          }
          // v14→v15(2026-10-27 银行计划表口径):PaymentScheduleEntries 加
          // discount_cents(每期优惠/贴息减免,NOT NULL DEFAULT 0,存量行 =
          // 无优惠)。仅加列,无损;total_cents 语义升为毛口径(本金+毛息),
          // 记账实付 = total − discount。
          if (from < 15) {
            await _addColumnIfAbsent(
                paymentScheduleEntries, paymentScheduleEntries.discountCents);
          }
          // v15→v16(F71 durable 审计):增 AgentAudits(agent_audit)本地
          // 审计表 + createdMillis 倒序索引(agent 写操作留痕,读调用不入
          // 表)。仅建表/建索引,既有数据零迁移;**不进 sync 序列化白名单
          // 与备份镜像**(表头注排除面,显式注册制下不注册即排除)。
          if (from < 16) {
            await m.createTable(agentAudits);
            await _createIndexIfAbsent(agentAuditCreatedMillisIdx);
          }
          // v16→v17(F76 按日计息规则):Debts 加 interest_rule(0 = 按期,
          // NOT NULL DEFAULT 0,存量行 = 按期,行为零变化)。仅加列,无损。
          if (from < 17) {
            await _addColumnIfAbsent(debts, debts.interestRule);
          }
          // v17→v18(F77 提前结清):Debts 加 settlement_txn_id(结清交易 id,
          // 可空,空 = 没有做过提前结清;存量行为空,不回填)。仅加列,无损。
          if (from < 18) {
            await _addColumnIfAbsent(debts, debts.settlementTxnId);
          }
        },
        // SQLite ships with foreign keys off; cascade deletes (design LLD)
        // need the pragma enabled per connection.
        beforeOpen: (details) async {
          await customStatement('PRAGMA foreign_keys = ON');

          // 历史还款记录一次性修复(只跑一次,AppMeta 标记门控;失败静默,
          // 下次打开重试)。详见 repairs.dart 头注释。
          try {
            await runRepaymentHistoryRepairOnce(this);
          } catch (_) {}
          // 一次性数据修复(2026-09-17):还款交易描述曾把函数对象插进字符串
          // ("还款 Closure: ... (row)"),真实对手方名从未写入。经
          // 期次表反查关联债务取回 counterparty;只命中含 Closure 残渣的行,
          // 幂等且查不到关联债务的行保持原样。
          await customStatement("""
            UPDATE transactions SET description =
              '还款 ' || (SELECT d.counterparty FROM debts d
                          JOIN payment_schedule_entries p
                            ON p.debt_id = d.id
                          WHERE p.transaction_id = transactions.id)
            WHERE description LIKE '%Closure:%'
              AND description LIKE '还款 %'
              AND EXISTS (SELECT 1 FROM debts d
                          JOIN payment_schedule_entries p
                            ON p.debt_id = d.id
                          WHERE p.transaction_id = transactions.id)
          """);
        },
      );
}
