import 'package:drift/drift.dart';

import '../app_database.dart';
import '../sync_state.dart'
    show SyncState, chunked, syncWritebackChunkSize;
import '../tables/transaction_tables.dart';

part 'transaction_dao.g.dart';

@DriftAccessor(tables: [Transactions, TransactionEntries])
class TransactionDao extends DatabaseAccessor<AppDatabase>
    with _$TransactionDaoMixin {
  TransactionDao(super.db);

  Future<void> insertTransaction(TransactionsCompanion entry) =>
      into(transactions).insert(entry);

  Future<Transaction?> getTransactionById(String id) =>
      (select(transactions)..where((t) => t.id.equals(id))).getSingleOrNull();

  Stream<List<Transaction>> watchAllTransactions() =>
      select(transactions).watch();

  Future<int> updateTransaction(TransactionsCompanion entry) =>
      (update(transactions)..where((t) => t.id.equals(entry.id.value)))
          .write(entry);

  /// F81(ADR-14):按主键插入,已在则只更新传了值的列——头行不删除,它的
  /// 标签关联因此保住(镜像回填一次远端写的结果用)。
  Future<void> upsertTransaction(TransactionsCompanion entry) =>
      into(transactions).insertOnConflictUpdate(entry);


  Future<int> deleteAllTransactions() => delete(transactions).go();

  Future<int> deleteAllEntries() => delete(transactionEntries).go();
  Future<int> deleteTransactionById(String id) =>
      (delete(transactions)..where((t) => t.id.equals(id))).go();

  Future<void> insertEntry(TransactionEntriesCompanion entry) =>
      into(transactionEntries).insert(entry);

  Stream<List<TransactionEntry>> watchEntriesByTransaction(String transactionId) =>
      (select(transactionEntries)
            ..where((t) => t.transactionId.equals(transactionId)))
          .watch();

  /// One-shot reads for the seam's list/assembly paths.
  Future<List<Transaction>> getAllTransactions() => select(transactions).get();

  /// F81(ADR-15):本机全部交易的 id,一次查询取成集合(镜像重建后写回
  /// 标签关联时筛选用)。
  Future<Set<String>> getAllTransactionIds() async =>
      (await select(transactions).get()).map((t) => t.id).toSet();

  Future<List<TransactionEntry>> getAllEntries() =>
      select(transactionEntries).get();

  /// Whole-entry-set replacement for the update-in-place semantics (design
  /// ADR-1: old entries are deleted then re-inserted in one drift tx).
  Future<int> deleteEntriesByTransaction(String transactionId) =>
      (delete(transactionEntries)
            ..where((t) => t.transactionId.equals(transactionId)))
          .go();

  Future<int> deleteEntryById(String id) =>
      (delete(transactionEntries)..where((t) => t.id.equals(id))).go();

  // ---- F10 T2:syncState 支持(spec FR-3,design ADR-2/ADR-3) ----

  /// 镜像协调:delete-all 改为排除 pending(在线全 synced 等价 delete-all);
  /// 非 pending 头行删除时其分录经 FK 级联清除。
  Future<int> deleteAllSyncedTransactions() =>
      (delete(transactions)
            ..where((t) => t.syncState.equals(SyncState.pending).not()))
          .go();

  /// 兜底清非 pending 交易的分录(pending 头行的分录保留,内容与存在性
  /// 不变);正常路径由 FK 级联完成,悬挂行防御。
  Future<void> deleteEntriesOfSyncedTransactions() => customStatement(
      'DELETE FROM transaction_entries WHERE transaction_id NOT IN '
      '(SELECT id FROM transactions WHERE sync_state = ?)',
      [SyncState.pending]);

  /// T3 收集器:一次性读待上行交易头行。
  Future<List<Transaction>> getPendingTransactions() =>
      (select(transactions)..where((t) => t.syncState.equals(SyncState.pending)))
          .get();

  /// T3 状态流(待同步计数):监听待上行交易头行。
  Stream<List<Transaction>> watchPendingTransactions() =>
      (select(transactions)..where((t) => t.syncState.equals(SyncState.pending)))
          .watch();

  /// F10 T3(fix round 1):上行成功回写 —— 批内实体 pending → synced,带
  /// **版本守卫**(仅当行当前 version 仍等于批次快照版本才回写,在途
  /// FR-1b 降级更新的行保持 pending 留下次上行;core 层不能 import binding
  /// 域 DTO,以 id→版本 Map 承载;T2 无此方法,T3 补)。
  ///
  /// F19-T1:OR 守卫按 [syncWritebackChunkSize] 分片逐句执行(SQLite 深嵌套
  /// OR 解析器栈溢出,见常量 doc);净效果与单句等价,返回影响行数求和。
  Future<int> markTransactionsSynced(Map<String, int> versionsById) async {
    if (versionsById.isEmpty) return 0;
    var updated = 0;
    for (final chunk
        in chunked(versionsById.entries, syncWritebackChunkSize)) {
      final guard = chunk
          .map((e) => transactions.id.equals(e.key) &
              transactions.version.equals(e.value))
          .reduce((a, b) => a | b);
      updated += await (update(transactions)
            ..where((t) => guard & t.syncState.equals(SyncState.pending)))
          .write(
              const TransactionsCompanion(syncState: Value(SyncState.synced)));
    }
    return updated;
  }

  /// F19-T1(spec FR-2,design ADR-2):合并前全量标记 —— synced → pending,
  /// guest 期行由此进入 PendingCollector 通路(单条 UPDATE,非逐行)。仅动
  /// synced 行(pending 行原样),幂等;返回影响行数。guest 无墓碑(F10
  /// 语义:guest 删除不落墓碑),墓碑表无对应方法。
  Future<int> markAllPendingForSync() =>
      (update(transactions)..where((t) => t.syncState.equals(SyncState.synced)))
          .write(
              const TransactionsCompanion(syncState: Value(SyncState.pending)));

  /// 反馈⑦(表单历史填写票):近期交易的 distinct 描述 —— 表单「交易对象/
  /// 商户」字段的历史建议数据。
  ///
  /// 口径:GROUP BY description,组内按 MAX(created_at)(该描述最近一次
  /// 记录时间)倒序 —— 「最近使用」= 最近记录过;空串/纯空白行过滤
  /// (SQLite 裸 TRIM 只去空格,显式字符集覆盖 \t\n\r)。[limit] 缺省 200:
  /// 改版「输入全显」口径的内存过滤数据面(表单打开一次拉全,击键只过滤),
  /// 200 封顶防极端库(百万行 distinct 描述无截断直拉会拖垮表单)。
  /// 纯本地读,不参与三态数据路由。
  Future<List<String>> recentDistinctDescriptions([int limit = 200]) {
    final query = selectOnly(transactions)
      ..addColumns([transactions.description])
      ..where(const CustomExpression<bool>(
          "TRIM(description, ' \t\n\r') != ''"))
      ..groupBy([transactions.description])
      ..orderBy([OrderingTerm.desc(transactions.createdAt.max())])
      ..limit(limit);
    return query.map((row) => row.read(transactions.description)!).get();
  }
}
