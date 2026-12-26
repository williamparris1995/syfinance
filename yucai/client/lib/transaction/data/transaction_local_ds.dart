import 'package:drift/drift.dart' hide Column;
import 'package:injectable/injectable.dart';
import 'package:uuid/uuid.dart';

import 'package:yucai_client/core/error/failures.dart';
import 'package:yucai_client/core/localdb/app_database.dart' as db;
import 'package:yucai_client/core/localdb/sync_state.dart';
import 'package:yucai_client/core/localdb/daos/account_dao.dart';
import 'package:yucai_client/core/localdb/daos/tag_dao.dart';
import 'package:yucai_client/core/localdb/daos/transaction_dao.dart';
import 'package:yucai_client/account/domain/value_objects.dart';
import 'package:yucai_client/transaction/data/balance_updater.dart';
import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_removal_listener.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_repository.dart';
import 'package:yucai_client/transaction/domain/txn_calendar.dart';
import 'package:yucai_client/transaction/domain/txn_flavour.dart';
import 'package:yucai_client/transaction/domain/value_objects.dart';

/// Guest-mode data source for the transaction module (R6, C-paradigm).
///
/// Server semantics mirrored verbatim (design.md header):
///  - Simple* entry directions: expense = debit expense/credit asset,
///    income = debit asset/credit income, transfer = debit to/credit from.
///  - summary amounts: income accounts contribute credit, expense accounts
///    contribute debit, everything else 0; dailyAvg = net / distinct active
///    days, month scope only (year scope buckets by day=month, day scope is
///    a single bucket — both leave dailyAvg 0).
@LazySingleton()
class TransactionLocalDataSource {
  TransactionLocalDataSource(this._database, this._balances,
      {Uuid? uuid, TransactionRemovalListener? removalListener})
      : _uuid = uuid ?? const Uuid(),
        _removalListener = removalListener; // ignore: prefer_initializing_formals

  final db.AppDatabase _database;
  final BalanceLocalUpdater _balances;
  final Uuid _uuid;

  /// F77 回看 port(跨模块:debt data 层实现,任务 5 getIt 注入)。null =
  /// no-op(旧调用方/测试零变化);删除交易时在删除事务内回调 —— 结清
  /// 交易则期次退回未还、债务行清标记,抛异常 = 整次删除回滚。
  final TransactionRemovalListener? _removalListener;

  TransactionDao get _dao => _database.transactionDao;
  AccountDao get _accounts => _database.accountDao;

  // F8 FR-1:标签反查走 AppDatabase 现有 DAO 挂载形态(与 _accounts 同),
  // junction 查询单点在 TagDao.transactionIdsForTag(ADR-1 单一事实源)。
  TagDao get _tags => _database.tagDao;

  // ---- writes ----
  //
  // 各写方法的 [markPending] 三态语义(F10 FR-3):guest 路由缺省 false →
  // 头行 synced;boundOfflineLocal / boundRemote 降级分支传 true → 头行
  // pending 待上行(repo `_routedWrite` 落点)。复合调用方(debt 还款 /
  // holding 买卖 / template record)透传同一旗标,整笔写统一待上行。

  Future<Transaction> recordExpense(RecordExpenseParams p,
          {bool markPending = false}) =>
      _insertWithEntries(
        p.transactionDate,
        p.description,
        p.transactionTime,
        _pair(p.expenseAccountId, p.assetAccountId, p.amountCents, p.note),
        markPending: markPending,
      );

  Future<Transaction> recordIncome(RecordIncomeParams p,
          {bool markPending = false}) =>
      _insertWithEntries(
        p.transactionDate,
        p.description,
        p.transactionTime,
        _pair(p.assetAccountId, p.incomeAccountId, p.amountCents, p.note),
        markPending: markPending,
      );

  Future<Transaction> recordTransfer(RecordTransferParams p,
          {bool markPending = false}) async {
    // 余额不足守卫（镜像 server SimpleTransfer；holding buy 同款）:
    // 转出账户余额须足额，信用卡还款"储蓄卡余额不足不能支付"的本地路径。
    final from = await _accounts.getAccountById(p.fromAccountId);
    if (from == null) throw const ServerFailure('转出账户不存在');
    if (from.currentBalanceCents < p.amountCents) {
      throw const ServerFailure('转出账户余额不足');
    }
    return _insertWithEntries(
      p.transactionDate,
      p.description,
      p.transactionTime,
      _pair(p.toAccountId, p.fromAccountId, p.amountCents, p.note),
      markPending: markPending,
    );
  }

  Future<Transaction> recordTransaction(RecordTransactionParams p,
          {bool markPending = false}) =>
      _insertWithEntries(
        p.transactionDate,
        p.description,
        '',
        p.entries,
        markPending: markPending,
      );

  /// Head + entries written inside ONE drift transaction: a mid-batch
  /// failure (e.g. unknown account id) rolls the whole packet back.
  Future<Transaction> _insertWithEntries(
    DateTime date,
    String description,
    String transactionTime,
    List<TransactionEntry> entries, {
    bool markPending = false,
  }) async {
    if (entries.isEmpty) {
      throw const ValidationFailure('至少需要一条分录');
    }
    var sumDebit = 0, sumCredit = 0;
    for (final e in entries) {
      final positive = (e.debitCents > 0) != (e.creditCents > 0);
      if (!positive || (e.debitCents == 0 && e.creditCents == 0)) {
        throw const ValidationFailure('分录借贷必须恰一方大于零');
      }
      sumDebit += e.debitCents;
      sumCredit += e.creditCents;
    }
    // DoubleEntryValidator mirror: Σdebit == Σcredit.
    if (sumDebit != sumCredit) {
      throw const ValidationFailure('分录借贷总额必须相等');
    }
    final id = _uuid.v4();
    final now = DateTime.now().toUtc();
    await _database.transaction(() async {
      await _dao.insertTransaction(db.TransactionsCompanion.insert(
        id: id,
        transactionDate: date,
        transactionTime: Value(_parseTime(transactionTime)),
        description: description,
        version: 1,
        createdAt: now,
        updatedAt: now,
        syncState: syncStateValue(markPending),
      ));
      for (final e in entries) {
        await _dao.insertEntry(db.TransactionEntriesCompanion.insert(
          id: e.id.isEmpty ? _uuid.v4() : e.id,
          transactionId: id,
          accountId: e.accountId,
          chartOfAccountCode: '',
          debitCents: e.debitCents,
          creditCents: e.creditCents,
          note: e.note,
        ));
      }
      // Balance linkage (design ADR-1): same tx; a missing account throws
      // and rolls the whole write back.
      final written =
          await _dao.watchEntriesByTransaction(id).first;
      await _balances.applyEntries(written, 1);
    });
    return await getById(id);
  }

  List<TransactionEntry> _pair(
      String debitAccountId, String creditAccountId, int amountCents,
      [String note = '']) => [
        TransactionEntry(
            accountId: debitAccountId,
            debitCents: amountCents,
            creditCents: 0,
            note: note),
        TransactionEntry(
            accountId: creditAccountId,
            debitCents: 0,
            creditCents: amountCents,
            note: note),
      ];

  // ---- reads ----

  /// 反馈⑦(表单历史填写票):distinct 近期描述(建议数据),查询单点在
  /// [TransactionDao.recentDistinctDescriptions](distinct/排序/空白过滤/缺省
  /// 200 数据面口径见其 doc)。
  Future<List<String>> recentDescriptions({int limit = 200}) =>
      _dao.recentDistinctDescriptions(limit);

  Future<ListTransactionsResult> list(ListTransactionsParams p) async {
    // 分类过滤(F7 FR-1)需要 accountId→category 映射:仅当带分类参数时才查
    // (默认路径零额外查询,保证 NFR-1 执行路径与现状一致)。
    // 备份契约:accounts.category int = AccountCategory.index + 1
    // (account_local_ds 写入口径,见其 create 中的映射)。
    Map<String, AccountCategory>? categoryByAccount;
    if (p.category != null) {
      categoryByAccount = {
        for (final a in await _accounts.getAllAccounts())
          if (a.category >= 1 && a.category <= AccountCategory.values.length)
            a.id: AccountCategory.values[a.category - 1],
      };
    }
    // 搜索词(F7 FR-2):trim 后非空才生效(null/空白 = 不过滤),匹配用同一
    // trim 后的小写词,与"非空非空白才生效"口径一致。
    final query = p.searchText?.trim() ?? '';
    final searchLower = query.isEmpty ? null : query.toLowerCase();
    // 标签反查集(F8 FR-1):仅当带 tagId 时查 junction(默认路径零额外查询,
    // NFR 默认逐位不变);复用 TagDao.transactionIdsForTag 单点方法。
    Set<String>? txnIdsForTag;
    if (p.tagId != null) {
      txnIdsForTag = await _tags.transactionIdsForTag(p.tagId!);
    }
    // F81(ADR-5、ADR-7):账户 id → 类型。类型分段与合计都要看账户类型;
    // 只在带了类型筛选或要算合计时读(默认路径零额外查询,与分类映射
    // 同一取舍)。
    Map<String, AccountType>? typeByAccount;
    if (p.typeFilter != null || p.withTotals) {
      typeByAccount = await _typeByAccount();
    }

    final all = await _assembleAll();
    var filtered = all.where((t) {
      if (p.accountId != null &&
          !t.entries.any((e) => e.accountId == p.accountId)) {
        return false;
      }
      // F81(ADR-6):区间两端按页面上显示的日历日比较,整天都算在内。此前
      // 按时刻比较,结束日当天带时间、或存成 UTC 的行会被排除。直接拿
      // 存储的日期比(calendarDayBefore 只读年月日):这里是一万笔的循环,
      // 不调 txnCalendarDay(构造日历日一次约 40 微秒)。
      if (p.dateFrom != null &&
          calendarDayBefore(t.transactionDate, p.dateFrom!)) {
        return false;
      }
      if (p.dateTo != null &&
          calendarDayBefore(p.dateTo!, t.transactionDate)) {
        return false;
      }
      // F81(ADR-5):与行显示用同一个判断——此前用不看账户类型的
      // inferFlavour,「支出」「收入」两段留下的是同一批多腿流水。
      if (p.typeFilter != null &&
          txnFlavourOfTypes(t, (id) => typeByAccount![id]) != p.typeFilter) {
        return false;
      }
      // 分类过滤(ADR-2:类型过滤之后):任一 entry 的账户 category == 参数,
      // 与 accountId 过滤的"任一 entry 涉及"口径对齐;未知账户(不在映射内)
      // 视为不命中。
      if (p.category != null &&
          !t.entries.any((e) => categoryByAccount![e.accountId] == p.category)) {
        return false;
      }
      // 描述搜索(ADR-2:分类之后、排序之前):contains + 大小写不敏感;
      // 实体 description 非空(缺省 ''),null description 视空串的口径天然满足。
      if (searchLower != null &&
          !t.description.toLowerCase().contains(searchLower)) {
        return false;
      }
      // 标签反查(F8 FR-1/ADR-2:F7 分类/搜索之后插入):交易 id ∈ 标签关联
      // 集(集合成员判定)。**空集 = 该标签无任何关联交易 → 全部不命中(空
      // 结果)**,与"未传 tagId(不过滤)"严格区分 —— txnIdsForTag 为 null
      // 才表示不过滤,绝不能把空集当 null 处理。
      if (txnIdsForTag != null && !txnIdsForTag.contains(t.id)) {
        return false;
      }
      return true;
    }).toList();

    // F81(FR-7):合计在排序、切页之前算——覆盖全部符合条件的交易,而不是
    // 当前页。不要合计时不算,结果里 totals 是 null。
    final totals =
        p.withTotals ? _totalsOf(filtered, typeByAccount!) : null;

    // 排序(F7 FR-3):键=日期/金额 × 方向=升/降 四态。
    // 按日期排序时,同一天里再比时间(2026-12-24 收尾裁定③):降序时晚的在上,
    // 升序时早的在上;没有记时间的交易排在有时间之后。
    // 其余 tie-break 恒定:transactionDate DESC → transactionTime DESC → id
    // DESC(ADR-2 稳定序),不随 sortDir 翻转。
    Map<String, int>? totalDebitById;
    if (p.sortKey == TxnSortKey.amount) {
      // 金额口径(ADR-3)= Σdebit(复式 invariant 下 Σdebit==Σcredit,
      // 转账/复合交易均为总额);预计算一次,避免比较器内重复 fold。
      totalDebitById = {
        for (final t in filtered) t.id: t.totalDebitCents,
      };
    }
    // 时间键预先算一次:比较器里不做 DateTime 运算(一万笔的排序要在 1 秒内,
    // F7 NFR-3)。没有时间的取最小值。
    final timeKeyById = {
      for (final t in filtered) t.id: _timeKey(t.transactionTime),
    };
    filtered.sort((a, b) {
      int primary;
      if (p.sortKey == TxnSortKey.amount) {
        final byAmount = totalDebitById![b.id]!.compareTo(totalDebitById[a.id]!);
        primary = p.sortDir == TxnSortDir.asc ? -byAmount : byAmount;
      } else {
        final byDate = b.transactionDate.compareTo(a.transactionDate);
        if (byDate != 0) {
          primary = p.sortDir == TxnSortDir.asc ? -byDate : byDate;
        } else {
          final byTime = timeKeyById[b.id]!.compareTo(timeKeyById[a.id]!);
          primary = p.sortDir == TxnSortDir.asc ? -byTime : byTime;
        }
      }
      if (primary != 0) return primary;
      // 恒定 tie-break:transactionDate DESC → transactionTime DESC → id DESC。
      final tieByDate = b.transactionDate.compareTo(a.transactionDate);
      if (tieByDate != 0) return tieByDate;
      final tieByTime = timeKeyById[b.id]!.compareTo(timeKeyById[a.id]!);
      return tieByTime != 0 ? tieByTime : b.id.compareTo(a.id);
    });

    final offset = int.tryParse(p.pageToken ?? '') ?? 0;
    final pageSize = p.pageSize <= 0 ? 100 : p.pageSize;
    final end = (offset + pageSize).clamp(0, filtered.length);
    final page = offset >= filtered.length ? <Transaction>[] : filtered.sublist(offset, end);
    return ListTransactionsResult(
      transactions: page,
      nextPageToken: end < filtered.length ? '$end' : '',
      totalCount: filtered.length,
      totals: totals,
    );
  }

  /// 这一行在本机是不是待上传(F81 FR-1:写路由据此决定待上传的改删留在
  /// 本机)。本机没有这一行时是 false。
  Future<bool> isPending(String id) async =>
      (await _dao.getTransactionById(id))?.syncState == SyncState.pending;

  Future<Transaction> getById(String id) async {
    final head = await _dao.getTransactionById(id);
    if (head == null) throw const ServerFailure('交易不存在');
    final entries = (await _dao.watchEntriesByTransaction(id).first)
        .map((e) => TransactionEntry(
              id: e.id,
              accountId: e.accountId,
              debitCents: e.debitCents,
              creditCents: e.creditCents,
              note: e.note,
            ))
        .toList();
    return _toEntity(head, entries);
  }

  // ---- update / delete ----

  /// [markPending]:bound 路由对 synced 行的本地 update 置回 pending(整行
  /// 待上行,FR-3);guest 路由缺省不改动 syncState。
  Future<Transaction> update(UpdateTransactionParams p,
      {bool markPending = false}) async {
    final head = await _dao.getTransactionById(p.id);
    if (head == null) throw const ServerFailure('交易不存在');
    if (head.version != p.version) {
      throw const ServerFailure('数据已过期，请刷新后重试');
    }
    final entries = p.entries;
    if (entries.isEmpty) {
      throw const ValidationFailure('至少需要一条分录');
    }
    // Balance-linked update validates the NEW packet like the server's
    // DoubleEntryValidator (service.go:276) — balances are real now, an
    // unbalanced packet would move assets out of thin air.
    var sumDebit = 0, sumCredit = 0;
    for (final e in entries) {
      final positive = (e.debitCents > 0) != (e.creditCents > 0);
      if (!positive || (e.debitCents == 0 && e.creditCents == 0)) {
        throw const ValidationFailure('分录借贷必须恰一方大于零');
      }
      sumDebit += e.debitCents;
      sumCredit += e.creditCents;
    }
    if (sumDebit != sumCredit) {
      throw const ValidationFailure('分录借贷总额必须相等');
    }
    await _database.transaction(() async {
      // Reverse the OLD entries' balance effect first (server update =
      // ReverseBalances(old) + UpdateBalances(new), same tx).
      final oldEntries =
          await _dao.watchEntriesByTransaction(p.id).first;
      await _balances.applyEntries(oldEntries, -1);
      await _dao.updateTransaction(db.TransactionsCompanion(
        id: Value(p.id),
        transactionDate: Value(p.transactionDate ?? head.transactionDate),
        description: Value(p.description), // full-replace, mirrors remote
        version: Value(head.version + 1),
        updatedAt: Value(DateTime.now().toUtc()),
        syncState: markPending
            ? const Value(SyncState.pending)
            : const Value.absent(),
      ));
      // Whole-entry-set replacement (design ADR-1).
      await _dao.deleteEntriesByTransaction(p.id);
      for (final e in entries) {
        await _dao.insertEntry(db.TransactionEntriesCompanion.insert(
          id: e.id.isEmpty ? _uuid.v4() : e.id,
          transactionId: p.id,
          accountId: e.accountId,
          chartOfAccountCode: '',
          debitCents: e.debitCents,
          creditCents: e.creditCents,
          note: e.note,
        ));
      }
      final written = await _dao.watchEntriesByTransaction(p.id).first;
      await _balances.applyEntries(written, 1);
    });
    return (await getById(p.id));
  }

  /// [writeTombstone]:bound 路由删除硬删行后补墓碑(FR-4);guest 删除不写
  /// 墓碑(绑定走全量首传)。
  Future<void> delete(String id, {bool writeTombstone = false}) async {
    if (await _dao.getTransactionById(id) == null) {
      throw const ServerFailure('交易不存在');
    }
    await _database.transaction(() async {
      // Reverse the balance effect before the rows cascade away (server
      // delete = ReverseBalances(old), same tx).
      final oldEntries = await _dao.watchEntriesByTransaction(id).first;
      await _balances.applyEntries(oldEntries, -1);
      await _dao.deleteTransactionById(id); // entries cascade via FK
      // F77 回看端口:同事务内回调(实现持有同一 AppDatabase 实例)——
      // 结清交易则期次退回未还、债务行清结清标记;抛异常 = 整次删除回滚;
      // 非结清交易实现内部立刻返回。markPending 跟随 writeTombstone(写
      // 墓碑 = 绑定离线路由,期次回看的本地事实同批待上行)。update 不调
      // 端口(规格 FR-11:改交易不动期次)。
      await _removalListener?.onTransactionRemoved(
          id, markPending: writeTombstone);
      if (writeTombstone) {
        await _database.syncTombstoneDao.upsertTombstone(
            db.SyncTombstonesCompanion.insert(
                module: SyncModule.transaction,
                entityId: id,
                deletedAt: DateTime.now().toUtc()));
      }
    });
  }

  // ---- summary (server CASE semantics mirrored) ----

  Future<MonthlySummary> summary(
    int year,
    int month, {
    String? accountId,
    SummaryScope scope = SummaryScope.month,
    int? day,
    String? tagId,
  }) async {
    final window = _windowFor(year, month, scope, day);
    final accounts = {
      for (final a in await _accounts.getAllAccounts())
        a.id: a.accountType, // contract int: 1 asset .. 4 income 5 expense
    };
    // 标签口径(F8 FR-4):聚合前按 junction 关联集过滤,复用 list() 同一
    // TagDao.transactionIdsForTag 单点方法(ADR-1 单一事实源);仅当带
    // tagId 时才查(默认路径零额外查询)。**空集 = 无关联交易 → 空聚合**,
    // 与"未传 tagId(不过滤)"严格区分(见下方过滤链注释)。
    Set<String>? txnIdsForTag;
    if (tagId != null) {
      txnIdsForTag = await _tags.transactionIdsForTag(tagId);
    }
    final all = await _assembleAll();
    final scoped = all.where((t) {
      if (t.transactionDate.isBefore(window.$1) ||
          !t.transactionDate.isBefore(window.$2)) {
        return false;
      }
      if (accountId != null &&
          !t.entries.any((e) => e.accountId == accountId)) {
        return false;
      }
      // 标签反查(F8 FR-4):交易 id ∈ 标签关联集才计入聚合;空集 → 全部
      // 剔出(income/expense/byDay 全零);null = 不过滤(默认口径不变)。
      if (txnIdsForTag != null && !txnIdsForTag.contains(t.id)) {
        return false;
      }
      return true;
    });

    var income = 0, expense = 0;
    final dayBuckets = <String, Map<String, int>>{}; // date -> {accountId: amt}
    final catNames = <String, (String, int)>{};

    for (final t in scoped) {
      for (final e in t.entries) {
        final type = accounts[e.accountId];
        int amount;
        if (type == 4) {
          amount = e.creditCents; // income accounts: credit side counts
        } else if (type == 5) {
          amount = e.debitCents; // expense accounts: debit side counts
        } else {
          continue;
        }
        if (type == 4) {
          income += amount;
        } else {
          expense += amount;
        }
        final key = _bucketKey(t.transactionDate, scope);
        dayBuckets.putIfAbsent(key, () => {});
        dayBuckets[key]![e.accountId] =
            (dayBuckets[key]![e.accountId] ?? 0) + amount;
        catNames.putIfAbsent(
            e.accountId, () => ('', type ?? 0));
      }
    }
    // Account display names for the category buckets.
    for (final a in await _accounts.getAllAccounts()) {
      if (catNames.containsKey(a.id)) catNames[a.id] = (a.name, catNames[a.id]!.$2);
    }

    final byDay = dayBuckets.entries.map((d) {
      final cats = d.value.entries.map((c) => CategoryTotal(
            categoryId: c.key,
            name: catNames[c.key]?.$1 ?? '',
            accountType: catNames[c.key]?.$2 == 4 ? 'income' : 'expense',
            amountCents: c.value,
          )).toList()
        ..sort((a, b) => b.amountCents.compareTo(a.amountCents));
      return DailySummary(
        date: d.key,
        totalIncomeCents:
            d.value.entries.where((c) => catNames[c.key]?.$2 == 4).map((c) => c.value).fold(0, (a, b) => a + b),
        byCategory: cats,
      );
    }).toList()
      ..sort((a, b) => a.date.compareTo(b.date));

    final net = income - expense;
    // dailyAvg: net / distinct active days, month scope only (server rule).
    var dailyAvg = 0;
    if (scope == SummaryScope.month && byDay.isNotEmpty) {
      dailyAvg = net ~/ byDay.length;
    }
    return MonthlySummary(
      year: year,
      month: month,
      incomeCents: income,
      expenseCents: expense,
      netCents: net,
      dailyAvgCents: dailyAvg,
      byDay: byDay,
      scope: scope,
    );
  }

  (DateTime, DateTime) _windowFor(
      int year, int month, SummaryScope scope, int? day) {
    // 本地时区月界(user-acceptance 修复):此前 UTC 月界使 UTC+8 用户在
    // 每月 1 日 08:00 前记录的交易落入上月窗口(收入/支出消失)。
    // drift 存 UTC 瞬间,与本地月界的瞬间比较语义正确。
    if (scope == SummaryScope.day) {
      final start = DateTime(year, month, day ?? 1);
      return (start, start.add(const Duration(days: 1)));
    }
    if (scope == SummaryScope.year) {
      return (DateTime(year), DateTime(year + 1));
    }
    final start = DateTime(year, month);
    return (start, DateTime(year, month + 1));
  }

  String _bucketKey(DateTime date, SummaryScope scope) {
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    // Year scope buckets per month; 'YYYY-MM-01' keeps the key parseable by
    // DateTime.parse like the server's daily keys.
    return scope == SummaryScope.year
        ? '${date.year}-$m-01'
        : '${date.year}-$m-$d';
  }

  // ---- helpers ----

  Future<List<Transaction>> _assembleAll() async {
    final heads = await _dao.getAllTransactions();
    if (heads.isEmpty) return [];
    final entriesByTxn = <String, List<TransactionEntry>>{};
    for (final e in await _dao.getAllEntries()) {
      entriesByTxn.putIfAbsent(e.transactionId, () => []).add(TransactionEntry(
            id: e.id,
            accountId: e.accountId,
            debitCents: e.debitCents,
            creditCents: e.creditCents,
            note: e.note,
          ));
    }
    return heads
        .map((h) => _toEntity(h, entriesByTxn[h.id] ?? []))
        .toList();
  }

  /// 账户 id → 账户类型。库里的 accountType 是协议约定整数(1 asset …
  /// 4 income 5 expense),越界的行跳过、当作类型未知(与
  /// AccountLocalDataSource 同一取法)。
  Future<Map<String, AccountType>> _typeByAccount() async => {
        for (final a in await _accounts.getAllAccounts())
          if (a.accountType >= 1 && a.accountType <= AccountType.values.length)
            a.id: AccountType.values[a.accountType - 1],
      };

  /// 一批交易上的合计(F81 FR-5、FR-8、FR-10),口径与 [summary] 相同:
  /// 收入账户分录的贷方计入收入、支出账户分录的借方计入支出,转账与还款
  /// 不计入。天数只数有收入或支出分录的日历日;月小计与按日笔数把转账
  /// 与还款也计一笔。日期一律按日历日(存储值的年月日),与列表分段归到
  /// 同一天;键直接拿存储的日期拼(txnDayKey / txnMonthKey 只读年月日),
  /// 不在循环里构造日历日。
  TxnTotals _totalsOf(
      List<Transaction> txns, Map<String, AccountType> typeByAccount) {
    var income = 0, expense = 0;
    final activeDays = <String>{};
    final byMonth = <String, TxnMonthTotals>{};
    final countByDay = <String, int>{};

    for (final t in txns) {
      var txnIncome = 0, txnExpense = 0;
      var countsTowardDays = false;
      for (final e in t.entries) {
        final type = typeByAccount[e.accountId];
        if (type == AccountType.income) {
          txnIncome += e.creditCents;
          countsTowardDays = true;
        } else if (type == AccountType.expense) {
          txnExpense += e.debitCents;
          countsTowardDays = true;
        }
      }
      income += txnIncome;
      expense += txnExpense;

      final dayKey = txnDayKey(t.transactionDate);
      if (countsTowardDays) activeDays.add(dayKey);
      final monthKey = txnMonthKey(t.transactionDate);
      byMonth[monthKey] = TxnMonthTotals(
        count: (byMonth[monthKey]?.count ?? 0) + 1,
        incomeCents: (byMonth[monthKey]?.incomeCents ?? 0) + txnIncome,
        expenseCents: (byMonth[monthKey]?.expenseCents ?? 0) + txnExpense,
      );
      countByDay[dayKey] = (countByDay[dayKey] ?? 0) + 1;
    }

    return TxnTotals(
      incomeCents: income,
      expenseCents: expense,
      activeDays: activeDays.length,
      // 整除(负数向零取整),与 summary() 的 dailyAvg 相同。
      dailyAvgCents: activeDays.isEmpty
          ? 0
          : (income - expense) ~/ activeDays.length,
      byMonth: byMonth,
      countByDay: countByDay,
    );
  }

  Transaction _toEntity(db.Transaction head, List<TransactionEntry> entries) =>
      Transaction(
        id: head.id,
        transactionDate: head.transactionDate,
        description: head.description,
        entries: entries,
        version: head.version,
        // Wall-clock invariant: rows written before the timezone fix carry
        // `Z`-suffixed drift text, which drift reads back as UTC; rows written
        // after carry a `+hh:mm` offset and already come back local. `toLocal`
        // is a no-op for the latter and repairs the former.
        transactionTime: head.transactionTime?.toLocal(),
        createdAt: head.createdAt,
        updatedAt: head.updatedAt,
      );

  /// 排序用的时间键:有时间的取微秒数;没有时间的取比任何时间都小的数,
  /// 同一天里排在有时间的交易之后(见 list 的排序注释)。
  static const int _noTimeKey = -1 << 62;

  int _timeKey(DateTime? time) =>
      time == null ? _noTimeKey : time.microsecondsSinceEpoch;

  DateTime? _parseTime(String rfc3339) => rfc3339.isEmpty
      ? null
      // toLocal: keep the entity on wall-clock time (drift stores the local
      // offset alongside, so the drift round trip is zone-stable).
      : DateTime.tryParse(rfc3339)?.toLocal();
}
