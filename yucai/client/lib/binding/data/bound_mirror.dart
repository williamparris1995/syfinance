import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:injectable/injectable.dart';

import 'package:yucai_client/account/domain/repositories/account_repository.dart';
import 'package:yucai_client/budget/domain/entities/budget_entity.dart';
import 'package:yucai_client/budget/domain/repositories/budget_repository.dart';
import 'package:yucai_client/core/di/injection.dart';
import 'package:yucai_client/core/localdb/app_database.dart' as db;
import 'package:yucai_client/core/localdb/sync_state.dart';
import 'package:yucai_client/binding/data/mirror_mappers.dart';
import 'package:yucai_client/debt/domain/entities/debt_entity.dart';
import 'package:yucai_client/debt/domain/interest_rule.dart';
import 'package:yucai_client/debt/domain/repositories/debt_repository.dart';
import 'package:yucai_client/goal/domain/repositories/goal_repository.dart';
import 'package:yucai_client/holding/domain/repositories/holding_repository.dart';
import 'package:yucai_client/tag/domain/repositories/tag_repository.dart';
import 'package:yucai_client/template/domain/repositories/template_repository.dart';
import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/domain/value_objects.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_repository.dart';

/// Module granularity for the bound-state mirror (design ADR-1).
enum MirrorModule {
  account,
  transaction,
  debt,
  budget,
  goal,
  holding,
  tag,
  template,
}

/// Bound-state local mirror (R6 feature H, design ADR-1): after a successful
/// remote write (or on login / before logout), refresh whole module tables
/// from the remote so the local store always holds the last mirror — the
/// logout-into-guest experience then works fully offline.
///
/// 刷新失败只记一条日志,下一次触发再试。同一个模块正在重建时再来的刷新
/// 立刻返回、不排队。F81 之后写路径上有两个入口会等在途的重建结束——
/// 回填([applyRemoteTransactionWrite])与间接写之后的刷新
/// ([refreshTransactionsAfterIndirectWrite]),见 [_waitWhileRebuilding]。
@LazySingleton()
class BoundMirror {
  /// Repos are resolved LAZILY from getIt at first refresh: the mirror is
  /// constructor-injected into every dual-source repo, and those same repos
  /// back the mirror — eager constructor injection creates a resolution
  /// cycle that overflows the stack on first resolve (review H-H2).
  BoundMirror(this._db);

  final db.AppDatabase _db;

  AccountRepository get _accounts => getIt<AccountRepository>();
  TransactionRepository get _transactions => getIt<TransactionRepository>();
  DebtRepository get _debts => getIt<DebtRepository>();
  BudgetRepository get _budgets => getIt<BudgetRepository>();
  GoalRepository get _goals => getIt<GoalRepository>();
  HoldingRepository get _holdings => getIt<HoldingRepository>();
  TagRepository get _tags => getIt<TagRepository>();
  TemplateRepository get _templates => getIt<TemplateRepository>();

  /// 每个模块进行中的重建。此前是「正在重建的模块集合」;F81 改成句柄,
  /// 回填与间接写之后的刷新据此等它结束(见 [_waitWhileRebuilding])。
  final _rebuilding = <MirrorModule, Future<void>>{};

  /// Refreshes every module (login / pre-logout terminal refresh).
  Future<void> refreshAll() async {
    for (final m in MirrorModule.values) {
      await refreshModule(m);
    }
  }

  /// 重建一个模块。已经在重建时再来的调用照旧立刻返回、不排队。
  Future<void> refreshModule(MirrorModule m) async {
    if (_rebuilding.containsKey(m)) return;
    final done = _refreshModule(m);
    _rebuilding[m] = done;
    try {
      await done;
    } finally {
      _rebuilding.remove(m);
    }
  }

  Future<void> _refreshModule(MirrorModule m) async {
    try {
      switch (m) {
        case MirrorModule.account:
          await _refreshAccounts();
        case MirrorModule.transaction:
          await _refreshTransactions();
        case MirrorModule.debt:
          await _refreshDebts();
        case MirrorModule.budget:
          await _refreshBudgets();
        case MirrorModule.goal:
          await _refreshGoals();
        case MirrorModule.holding:
          await _refreshHoldings();
        case MirrorModule.tag:
          await _refreshTags();
        case MirrorModule.template:
          await _refreshTemplates();
      }
    } catch (e) {
      // Silent retry semantics: the next trigger re-runs the refresh.
      debugPrint('[mirror] refresh $m failed: $e');
    }
  }

  /// 等模块 [m] 在途的重建结束;没有重建时立刻通过。等的时候又有新的重建
  /// 开始,就接着等——回填与重建必须一先一后,交错的话回填的那一行会被
  /// 重建删掉。
  Future<void> _waitWhileRebuilding(MirrorModule m) async {
    Future<void>? inFlight;
    while ((inFlight = _rebuilding[m]) != null) {
      await inFlight;
    }
  }

  Future<void> _refreshAccounts() async {
    final result = await _accounts.list();
    // 已知行为(F10 T2 注释缺口,review fix round 1):离线交易经
    // BalanceLocalUpdater 联动的账户余额为派生值,不置账户行 pending;
    // 上行前若账户模块镜像刷新,本地余额暂回 server 值(pending 交易仍
    // 可见),T3 上行成功后随镜像刷新自愈 —— 非缺陷,语义如此钉死。
    await result.fold((_) async {}, (list) async {
      await _db.transaction(() async {
        // F10 ADR-3 镜像协调:delete-all 排除 pending(在线全 synced 场景无
        // pending 行,与 delete-all 逐位等价);rebuild 遇同 id pending 行
        // 跳过 —— 单设备语义下 server 行 = pending 前镜像,跳过安全
        //(本地内容与存在性保住,待 T3 上行后恢复同步)。
        await _db.accountDao.deleteAllSyncedAccounts();
        final pendingIds = (await _db.accountDao.getPendingAccounts())
            .map((a) => a.id)
            .toSet();
        for (final e in list) {
          if (pendingIds.contains(e.id)) continue;
          await _db.accountDao
              .insertAccount(mirrorAccountToRow(e, DateTime.now().toUtc()));
        }
      });
    });
  }

  Future<void> _refreshTransactions() async {
    // F81(ADR-1):读服务端用 listFromServer——list 一律读本机,重建的来源
    // 必须是服务端。
    //
    // F81(整功能评审 B-Sp-3):请求发出之前先把此刻待上传的 id 记下来。
    // 请求在途时,待上传的行可能刚好上传成功、被标成已同步,而这一次的页
    // 是上传之前的快照——只看「此刻是不是待上传」来决定删不删,刚上传的行
    // 会被删掉;写回时交易已经不在,它的标签关联也就回不来。请求发出时
    // 待上传的行这次一律不删:还待上传的照旧保留;刚上传的带着本机内容
    // 留着,下一次重建再换成服务端的那一笔。
    final guardedIds = (await _db.transactionDao.getPendingTransactions())
        .map((t) => t.id)
        .toSet();
    final result = await _transactions.listFromServer(const ListTransactionsParams(
      pageSize: 10000,
    ));
    await result.fold((_) async {}, (page) async {
      await _db.transaction(() async {
        // F81(ADR-15):标签关联只存本机,下面删已同步的交易会把它级联删掉;
        // 先读出来,重建之后写回(见 _restoreTagLinks)。
        final tagLinks = await _db.tagDao.getAllTransactionTags();
        // F10 ADR-3:pending 头行及其分录保留(内容与存在性不变),其余
        // delete-all + rebuild(在线全 synced 与旧行为逐位等价)。
        final pendingIds = {
          ...guardedIds,
          ...(await _db.transactionDao.getPendingTransactions())
              .map((t) => t.id),
        };
        if (guardedIds.isEmpty) {
          // 没有要保住的行:整表删除,与改动之前逐条相同。
          await _db.transactionDao.deleteEntriesOfSyncedTransactions();
          await _db.transactionDao.deleteAllSyncedTransactions();
        } else {
          // 有要保住的行(其中有的已经是已同步):逐行删,分录与标签关联
          // 随外键级联删除。
          for (final id in await _db.transactionDao.getAllTransactionIds()) {
            if (!pendingIds.contains(id)) {
              await _db.transactionDao.deleteTransactionById(id);
            }
          }
        }
        for (final t in page.transactions) {
          if (pendingIds.contains(t.id)) continue;
          await _db.transactionDao
              .insertTransaction(mirrorTransactionToRow(t));
          for (final e in t.entries) {
            await _db.transactionDao
                .insertEntry(mirrorEntryToRow(t.id, e));
          }
        }
        await _restoreTagLinks(tagLinks);
      });
    });
  }

  Future<void> _refreshDebts() async {
    final listResult = await _debts.list();
    await listResult.fold((_) async {}, (list) async {
      // Schedule rows need per-debt detail (list omits them).
      final details = <DebtDetail>[];
      for (final d in list) {
        final detail = await _debts.get(d.id);
        detail.fold((_) {}, details.add);
      }
      await _db.transaction(() async {
        // F50 keep-existing:counts_toward_card_limit 是本地私有列(不在
        // proto 契约),delete-all + rebuild 会把它抹回 proto 重建实体的缺省
        // true —— 重建前先快照本地现值(one-shot select,事务内勿用 watch
        // 流式查询),重建行经 mirrorDebtToRow 显式回填;服务端新行(本地
        // 无)取列 DEFAULT 1 = true。proto 化后本快照与透传一并移除。
        // F75:同一处的快照扩到三列 —— 再加 billing_day(还款日;卡贷是账单日)
        // 与 flat_fee_cents(卡贷固定手续费,F48),同样是本地私有列。
        // F76:再加 interest_rule(计息规则)。
        // F77:再加 settlement_txn_id(结清交易 id;本机没有的行是空)。
        final localRows = {
          for (final r in await _db.select(_db.debts).get()) r.id: r
        };
        // F10 ADR-3:pending 债务及其期次(含离线还款事实)保留。
        await _db.debtDao.deleteScheduleOfSyncedDebts();
        await _db.debtDao.deleteAllSyncedDebts();
        final pendingIds = (await _db.debtDao.getPendingDebts())
            .map((d) => d.id)
            .toSet();
        for (final detail in details) {
          if (pendingIds.contains(detail.debt.id)) continue;
          // 本机已有的行带上五个本机值;服务端新行取列缺省(true / 0 / 0 / 0 / 空)。
          final local = localRows[detail.debt.id];
          await _db.debtDao.insertDebt(mirrorDebtToRow(detail.debt,
              countsTowardCardLimit: local?.countsTowardCardLimit ?? true,
              billingDay: local?.billingDay ?? 0,
              flatFeeCents: local?.flatFeeCents ?? 0,
              interestRule:
                  local == null ? null : interestRuleFromCode(local.interestRule),
              settlementTxnId: local?.settlementTxnId));
          for (final s in detail.schedule) {
            await _db.debtDao
                .insertScheduleEntry(mirrorScheduleToRow(detail.debt.id, s));
          }
        }
      });
    });
  }

  Future<void> _refreshBudgets() async {
    final listResult = await _budgets.listBudgets();
    await listResult.fold((_) async {}, (list) async {
      // Items need per-budget detail (list omits them).
      final details = <BudgetView>[];
      for (final b in list) {
        final detail = await _budgets.getBudget(b.id);
        detail.fold((_) {}, details.add);
      }
      await _db.transaction(() async {
        // F10 ADR-3:pending 预算及其预算项保留。
        await _db.budgetDao.deleteItemsOfSyncedBudgets();
        await _db.budgetDao.deleteAllSyncedBudgets();
        final pendingIds = (await _db.budgetDao.getPendingBudgets())
            .map((b) => b.id)
            .toSet();
        for (final d in details) {
          if (pendingIds.contains(d.id)) continue;
          await _db.budgetDao.insertBudget(mirrorBudgetToRow(d));
          for (final i in d.items) {
            await _db.budgetDao
                .insertItem(mirrorBudgetItemToRow(d.id, i));
          }
        }
      });
    });
  }

  Future<void> _refreshGoals() async {
    final result = await _goals.listGoals();
    await result.fold((_) async {}, (list) async {
      await _db.transaction(() async {
        // F10 ADR-3:pending 目标及其链接保留。
        await _db.goalDao.deleteLinksOfSyncedGoals();
        await _db.goalDao.deleteAllSyncedGoals();
        final pendingIds = (await _db.goalDao.getPendingGoals())
            .map((g) => g.id)
            .toSet();
        for (final g in list) {
          if (pendingIds.contains(g.id)) continue;
          await _db.goalDao.insertGoal(mirrorGoalToRow(g));
          for (final a in g.linkedAccountIds) {
            await _db.goalDao.insertAccountLink(
                db.GoalAccountLinksCompanion.insert(goalId: g.id, linkedId: a));
          }
          for (final d in g.linkedDebtIds) {
            await _db.goalDao.insertDebtLink(
                db.GoalDebtLinksCompanion.insert(goalId: g.id, linkedId: d));
          }
        }
      });
    });
  }

  Future<void> _refreshHoldings() async {
    final holdingsResult = await _holdings.listHoldings();
    final tradesResult = await _holdings.listHoldingTransactions();
    final securitiesResult = await _holdings.listSecurities();
    await holdingsResult.fold((_) async {}, (holdings) async {
      await tradesResult.fold((_) async {}, (trades) async {
        await securitiesResult.fold((_) async {}, (securities) async {
          await _db.transaction(() async {
            // F10 ADR-3:pending 持仓头行保留,其台账行(离线买/卖/分红)按
            // (accountId, securityId) 联动保留;pending 持仓引用的证券同样
            // 保留(否则离线建仓证券刷新后变「未知证券」)。
            await _db.holdingDao.deleteHoldingTransactionsOfSyncedHoldings();
            await _db.holdingDao.deleteAllSyncedHoldings();
            await _db.referenceDao
                .deleteSecuritiesNotReferencedByPendingHoldings();
            final pendingPairs = (await _db.holdingDao.getPendingHoldings())
                .map((h) => '${h.accountId}|${h.securityId}')
                .toSet();
            for (final s in securities) {
              // F10 T2 fix(round 1):pending 持仓引用的 server 证券已在保留
              // 集内,裸 insert 撞 UNIQUE 会回滚整事务 —— upsert 冲突覆盖
              //(server 对 server-id 行权威;本地 uuid 行永不冲突)。
              await _db.referenceDao
                  .upsertSecurity(mirrorSecurityToRow(s));
            }
            for (final h in holdings) {
              // 同 (account, security) 的 server 旧行跳过,防重复持仓行
              //(本地 pending 行即最新事实)。
              if (pendingPairs.contains('${h.accountId}|${h.securityId}')) {
                continue;
              }
              await _db.holdingDao.insertHolding(mirrorHoldingToRow(h));
            }
            // 台账 append-only。F10 T2 fix(round 1):pending pair 的保留集
            // 含上一轮镜像写入的 server 台账行(server id),裸 insert 撞
            // UNIQUE 会回滚整事务 —— upsert 冲突覆盖;离线 uuid 行 server
            // 不含、永不冲突,合集(保留行 ∪ server 行)即全量。
            for (final t in trades) {
              await _db.holdingDao
                  .upsertHoldingTransaction(mirrorHoldingTxnToRow(t));
            }
          });
        });
      });
    });
  }

  Future<void> _refreshTags() async {
    // F81(整功能评审 B-Sp-3):同交易模块——请求发出时待上传的标签这次不删。
    final guardedIds =
        (await _db.tagDao.getPendingTags()).map((t) => t.id).toSet();
    final result = await _tags.list();
    await result.fold((_) async {}, (list) async {
      await _db.transaction(() async {
        // F10 ADR-3:pending 标签及其本地联表保留(联表不在备份契约,属
        // 本地私有数据);其余 delete-all + rebuild。
        // F81(ADR-15):删已同步的标签会级联删掉它的关联——同交易模块,
        // 先读出来,重建之后写回。
        final tagLinks = await _db.tagDao.getAllTransactionTags();
        final pendingIds = {
          ...guardedIds,
          ...(await _db.tagDao.getPendingTags()).map((t) => t.id),
        };
        if (guardedIds.isEmpty) {
          // 没有要保住的标签:整表删除,与改动之前逐条相同。
          await _db.tagDao.deleteAllSyncedTags();
        } else {
          // 有要保住的标签(其中有的已经是已同步):逐个删。
          for (final id in await _db.tagDao.getAllTagIds()) {
            if (!pendingIds.contains(id)) await _db.tagDao.deleteTagById(id);
          }
        }
        await _db.tagDao.deleteTransactionTagsOfSyncedTags();
        for (final t in list) {
          if (pendingIds.contains(t.id)) continue;
          await _db.tagDao.insertTag(mirrorTagToRow(t));
        }
        await _restoreTagLinks(tagLinks);
      });
    });
  }

  /// 应用一次远端写的结果(F81;design ADR-3、L6):绑定在线时写远端成功
  /// 之后,把服务端返回的那一笔写进本机镜像。只动这一行、不重建整表,
  /// 未上行的本地行因此不会被抹掉。失败只记一条日志,不向调用方抛出。
  Future<void> applyRemoteTransactionWrite({
    Transaction? written,
    String? deletedId,
  }) async {
    try {
      // 重建的快照里未必有这一笔:先等在途的重建结束,否则回填的那一行会
      // 被它删掉。
      await _waitWhileRebuilding(MirrorModule.transaction);
      await _db.transaction(() async {
        if (written != null) {
          // 本机这一行是待上传:本地内容更新,不覆盖(上传后以服务端为准)。
          final local =
              await _db.transactionDao.getTransactionById(written.id);
          if (local?.syncState == SyncState.pending) return;
          await _db.transactionDao.upsertTransaction(
              mirrorTransactionToRow(written)
                  .copyWith(syncState: const Value(SyncState.synced)));
          await _db.transactionDao.deleteEntriesByTransaction(written.id);
          for (final e in written.entries) {
            await _db.transactionDao.insertEntry(mirrorEntryToRow(written.id, e));
          }
        }
        if (deletedId != null) {
          // 硬删:分录与标签关联随外键级联删除;不写墓碑(远端已经删了)。
          await _db.transactionDao.deleteTransactionById(deletedId);
        }
      });
    } catch (e) {
      // 只打异常的类型:数据库异常的文字带着出错那一条语句和它的绑定参数
      // (描述、备注是用户填的内容,通常是中文)。
      debugPrint(
          '[mirror] apply remote transaction write failed: ${e.runtimeType}');
    }
  }

  /// 间接写之后刷新交易(F81;design ADR-16):债务、持仓、模板的远端写会
  /// 在服务端顺带产生交易,写完之后重建一次交易模块。先等在途的重建
  /// 结束——否则这一次调用会撞上它、立刻返回,刷新就没有发生。
  Future<void> refreshTransactionsAfterIndirectWrite() async {
    await _waitWhileRebuilding(MirrorModule.transaction);
    await refreshModule(MirrorModule.transaction);
  }

  /// F81(ADR-15):把重建前读出的标签关联写回。交易与标签都还在的才写——
  /// 服务端已经没有的那一头,关联跟着消失;已经在的那一对忽略(待上传的
  /// 交易或标签的关联从没被删过)。两个存在性各用一次查询取成集合,不逐对
  /// 查库。
  Future<void> _restoreTagLinks(List<db.TransactionTag> links) async {
    if (links.isEmpty) return;
    final txnIds = await _db.transactionDao.getAllTransactionIds();
    final tagIds = await _db.tagDao.getAllTagIds();
    await _db.tagDao.insertTransactionTagsIgnoringConflicts([
      for (final l in links)
        if (txnIds.contains(l.transactionId) && tagIds.contains(l.tagId))
          db.TransactionTagsCompanion.insert(
              transactionId: l.transactionId, tagId: l.tagId),
    ]);
  }

  Future<void> _refreshTemplates() async {
    final result = await _templates.list();
    await result.fold((_) async {}, (list) async {
      await _db.transaction(() async {
        // F10 ADR-3:pending 模板保留(离线 record 推进的 nextDate/
        // lastTransactionId 不被镜像抹掉)。
        await _db.templateDao.deleteAllSyncedTemplates();
        final pendingIds = (await _db.templateDao.getPendingTemplates())
            .map((t) => t.id)
            .toSet();
        for (final t in list) {
          if (pendingIds.contains(t.id)) continue;
          await _db.templateDao.insertTemplate(mirrorTemplateToRow(t));
        }
      });
    });
  }
}
