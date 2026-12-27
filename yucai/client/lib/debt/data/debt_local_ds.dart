import 'package:drift/drift.dart' hide Column;
import 'package:injectable/injectable.dart';
import 'package:uuid/uuid.dart';

import 'package:yucai_client/account/data/account_local_ds.dart';
import 'package:yucai_client/account/domain/repositories/account_repository.dart'
    show AccountCloser, CreateAccountParams;
import 'package:yucai_client/account/domain/value_objects.dart' as acct_vo;
import 'package:yucai_client/core/error/failures.dart';
import 'package:yucai_client/core/recurrence/next_after.dart';
import 'package:yucai_client/core/recurrence/recurrence_rule.dart';

import 'package:yucai_client/core/localdb/app_database.dart' as db;
import 'package:yucai_client/core/localdb/daos/debt_dao.dart';
import 'package:yucai_client/core/localdb/sync_state.dart';
import 'package:yucai_client/debt/domain/debt_query.dart';
import 'package:yucai_client/debt/domain/early_settlement.dart';
import 'package:yucai_client/debt/domain/bank_plan_parser.dart';
import 'package:yucai_client/debt/domain/amortization_schedule.dart';
import 'package:yucai_client/debt/domain/entities/debt_entity.dart';
import 'package:yucai_client/debt/domain/interest_rule.dart';
import 'package:yucai_client/debt/domain/value_objects.dart';
import 'package:yucai_client/transaction/data/transaction_local_ds.dart';
import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_repository.dart';

/// 卡贷并账时机分化:挂接卡名以此前缀开头的债「出账日即到期并入」。
/// - 广发(2026-10-20 定案):从出账日起把期供计入卡账单(未出账单
///   5,612.55 = 已入账欠款 5,005.66 + 10/19 出账期供 606.89,严丝合缝)。
/// - 平安(2026-10-26 用户改定):银行 App 出账日(2/12/24/25 号)当天即把
///   期供计入卡账单可见,F58「下期出账日到期」晚一档导致当期记录缺失
///   (10-24/10-25 期次未生成)、自由窗口模型对平安退役。
/// 其余卡沿用 F58 到期并入。银行口径由用户逐卡给定(建卡贷先问口径),
/// 新银行先缺省 F58、实证后再入此分化。
const Set<String> _kPostDateMergeCardPrefixes = {'广发', '平安'};

/// 一次性利息减免(镜像 server domain.ApplyInterestWaiver):
/// 最早几期依次扣减、逐期触底、余量后移;total 重建保持本息一致。
/// F76:逐期扣减的算法收进领域层的 [waiveInterest](按分计算的纯函数,表单
/// 预览同源);这里的名字、参数、结果都不变。
void applyInterestWaiver(
    List<db.PaymentScheduleEntriesCompanion> entries, int waiver) {
  if (waiver <= 0) return;
  final waived = waiveInterest(
      [for (final e in entries) e.interestCents.value], waiver);
  for (var i = 0; i < entries.length; i++) {
    entries[i] = entries[i].copyWith(
      interestCents: Value(waived[i]),
      totalCents: Value(entries[i].principalCents.value + waived[i]),
    );
  }
}

/// Guest-mode data source for the debt module (R6, C-paradigm).
///
/// Double-entry linkage mirrors the server (debt_handler.go:450-462 and
/// buildCreateEntries): repayment borrowedIn = credit from + debit debt
/// account, repayment borrowedOut = debit from + credit debt account
/// (principal) + credit interest income (F86, local path only);
/// borrowedOut create = credit source (cash−) + debit receivable+.
@LazySingleton()
class DebtLocalDataSource {
  DebtLocalDataSource(this._database, this._txns,
      {Uuid? uuid,
      AccountLocalDataSource? accounts,
      AccountCloser? closer})
      : _uuid = uuid ?? const Uuid(),
        _accounts = accounts ?? AccountLocalDataSource(_database),
        _closer = closer; // ignore: prefer_initializing_formals

  final db.AppDatabase _database;
  final TransactionLocalDataSource _txns;
  final Uuid _uuid;
  final AccountLocalDataSource _accounts;

  /// F49 FR-5 债删自动关户 port(account data 层实现,getIt 注入)。null =
  /// no-op(旧调用方/测试零变化);debt 层只 import account domain 的 port,
  /// 不 import 实现(跨模块 port 模式)。
  final AccountCloser? _closer;

  DebtDao get _dao => _database.debtDao;

  /// F9 FR-4/ADR-3:可选查询参数(in-memory,默认零变化)。
  ///
  /// - [searchText]:对手方 counterparty contains 忽略大小写(trim 后非空才
  ///   生效,null/空白 = 不过滤)。
  /// - [sortKey]/[sortDir]:四态排序(金额/到期日 × 升/降)。**null = 不排序**
  ///   (保持 DAO 行序,与既有调用逐位一致,NFR-2);传入时复用 domain 纯函数
  ///   [debtCompareQuery](与债务/债权两页前端管道同口径,复用第一)。
  ///   sortDir 缺省 asc(与列表页控件默认态对齐)。
  Future<List<Debt>> list({
    DebtType? typeFilter,
    String? searchText,
    DebtSortKey? sortKey,
    DebtSortDir? sortDir,
  }) async {
    final rows = await _dao.watchAllDebts().first;
    var debts = <Debt>[];
    for (final r in rows) {
      if (typeFilter != null && r.debtType != typeFilter.index + 1) continue;
      debts.add(await _toEntity(r));
    }
    if (searchText != null && searchText.trim().isNotEmpty) {
      debts = debts.where((d) => debtSearchMatches(d, searchText)).toList();
    }
    if (sortKey != null) {
      final dir = sortDir ?? DebtSortDir.asc;
      debts = [...debts]..sort((a, b) => debtCompareQuery(a, b, sortKey, dir));
    }
    return debts;
  }

  Future<DebtDetail> get(String id) async {
    final row = await _require(id);
    final schedule = await _dao.watchScheduleByDebt(id).first;
    return DebtDetail(
      debt: await _toEntity(row),
      schedule: schedule.map(_paymentView).toList(),
    );
  }

  Future<Debt> create({
    required String accountId,
    required String counterparty,
    required double interestRate,
    required int amortizationIndex,
    required DateTime startDate,
    required DateTime dueDate,
    required int totalPrincipalCents,
    required DebtType type,
    String subtype = '',
    String? sourceAccountId,
    String contact = '',
    String contractRef = '',
    String guarantorName = '',
    String guarantorContact = '',
    String? collectionAccountId,
    int cycle = 2,
    int interval = 1,
    int weekdayMask = 0,
    int monthlyMode = 0,
    int nth = 0,
    int termPeriods = 0,
    int interestWaivedCents = 0,
    // 卡贷(F48):billingDay = 月度账单日锚点(0=锚起始日);flatFeeCents
    // >0 时走银行现金分期口径(每期 = 本金/N + 固定手续费,忽略摊销方法)。
    int billingDay = 0,
    int flatFeeCents = 0,
    // F50 债级开关:剩余本金是否计入挂接卡额度占用(默认 true = 计入,
    // 既有调用点行为不变;备用金类独立额度置 false)。本地私有列,读侧
    // _toEntity 直传(Task A 已落)。
    bool countsTowardCardLimit = true,
    bool markPending = false,
    bool restructureOnly = false,
    // F57 首期锚点(仅卡贷 flat 路径消费):true = 放款当期起扣(平安口径,
    // 首期 = 放款日当天);false(默认)= 放款次月(现状)。生成期参数,
    // 物化进期表日期,不持久化为债字段(编辑不重排守卫既有)。
    bool firstPeriodFromDisbursement = false,
    // F76 计息规则:按期(默认,既有调用点行为不变)或按日计息。本机私有列,
    // 不透传 remote;生成期表时交给共用计算。
    InterestRule interestRule = InterestRule.period,
  }) async {
    final id = _uuid.v4();
    final now = DateTime.now().toUtc();
    final start = DateTime.utc(startDate.year, startDate.month, startDate.day);
    final rule = RecurrenceRule.fromInts(
        cycle: cycle,
        interval: interval,
        weekdayMask: weekdayMask,
        monthlyMode: monthlyMode,
        nth: nth,
        billingDay: billingDay);
    // 按期数模式:due 由末个发生日推导(镜像 server CreateDebt)。
    var due = DateTime.utc(dueDate.year, dueDate.month, dueDate.day);
    if (termPeriods > 0) {
      // 卡贷(flat):日期经 _cardLoanScheduleDates(同月账单日命中,银行
      // 「下个账单日前放款 → 首期落当期账单」语义;F57 当期锚点随同参);
      // 普通路径沿用引擎 scheduleDatesFrom(byDate 契约 = 从次月起跳,pinned)。
      due = flatFeeCents > 0
          ? _cardLoanScheduleDates(rule, start, termPeriods,
              currentPeriod: firstPeriodFromDisbursement).last
          : scheduleDatesFrom(rule, start, due, termPeriods).last;
    }
    await _database.transaction(() async {
      await _dao.insertDebt(db.DebtsCompanion.insert(
        id: id,
        accountId: accountId,
        counterparty: counterparty,
        interestRate: interestRate,
        amortizationMethod: amortizationIndex + 1,
        cycle: Value(cycle),
        interval: Value(interval),
        weekdayMask: Value(weekdayMask),
        monthlyMode: Value(monthlyMode),
        nth: Value(nth),
        billingDay: Value(billingDay),
        flatFeeCents: Value(flatFeeCents),
        interestRule: Value(interestRule.code),
        // F50 债级开关随创建落本地私有列(列带 DEFAULT 1,显式写保持透传一致)。
        countsTowardCardLimit: Value(countsTowardCardLimit),
        interestWaivedCents: Value(interestWaivedCents),
        startDate: start,
        dueDate: due,
        totalPrincipalCents: totalPrincipalCents,
        debtType: type.index + 1,
        subtype: subtype,
        contact: contact,
        contractRef: contractRef,
        guarantorName: Value(guarantorName),
        guarantorContact: Value(guarantorContact),
        collectionAccountId: Value(collectionAccountId),
        version: 1,
        createdAt: now,
        updatedAt: now,
        syncState: syncStateValue(markPending),
      ));
      // Amortization schedule at create (rule-driven;镜像 server 新
      // AmortizationCalculator:日期 = scheduleDatesFrom,金额 = 期利率公式,
      // 月度 interval=1 与旧算法逐位一致)。卡贷(flatFeeCents>0)走银行
      // 现金分期口径:每期 = 本金/N(末期吸收余数)+ 固定手续费,与银行
      // 账单逐分一致,忽略摊销方法。
      // F76:金额改由领域层的 amortizationRows 计算(四种还款方式 × 两种计息
      // 规则,与表单预览同一个来源);创建时没有已还期次。
      List<db.PaymentScheduleEntriesCompanion> amortized() {
        final dates = scheduleDatesFrom(rule, start, due, termPeriods);
        return _entries(
            id,
            dates,
            amortizationRows(
                method: _methodOf(amortizationIndex),
                dates: dates,
                principalCents: totalPrincipalCents,
                annualRate: interestRate,
                rule: rule,
                interestRule: interestRule,
                startDate: start,
                lastPaidDate: null));
      }

      final generated = flatFeeCents > 0
          ? _flatFeeSchedule(
              debtId: id,
              rule: rule,
              startDate: start,
              termPeriods: termPeriods,
              totalPrincipalCents: totalPrincipalCents,
              flatFeeCents: flatFeeCents,
              currentPeriod: firstPeriodFromDisbursement)
          : amortized();
      // 一次性利息减免(镜像 server ApplyInterestWaiver):最早几期依次扣减。
      applyInterestWaiver(generated, interestWaivedCents);
      for (final e in generated) {
        await _dao.insertScheduleEntry(e);
      }
      // borrowedIn create double-writes cash IN(user-acceptance 补齐;server
      // 现状借入创建不入账 → 净资产误降,经济学上缺现金侧 —— 本地先对齐
      // 用户语义,server 侧跟随为后续 ticket):
      //   debit 到账账户(资产 +本金)/ credit 关联债务账户(负债 +本金)。
      // F36 FR-2/ADR-4:无到账账户(API 边角)不再零分录 —— 债「从历史
      // 而来」语义,debit 权益户「历史还款结转」+P / credit 债务户 +P,
      // 使负债余额自创建起即满足北极星不变式(== −剩余)。
      // 信用卡分期重构:余额已含本金,跳过开账双写(镜像 server RestructureOnly)。
      if (type == DebtType.borrowedIn && !restructureOnly) {
        final hasSource = (sourceAccountId ?? '').isNotEmpty;
        String debitAccountId;
        if (hasSource) {
          final dst = await _database.accountDao.getAccountById(sourceAccountId!);
          if (dst == null) throw const ServerFailure('到账账户不存在');
          debitAccountId = sourceAccountId;
        } else {
          debitAccountId =
              await _ensureSettlementAccount(markPending: markPending);
        }
        await _txns.recordTransaction(
            RecordTransactionParams(
          transactionDate:
              DateTime.utc(startDate.year, startDate.month, startDate.day),
          description: hasSource
              ? '借入 $counterparty 到账'
              : '借入 $counterparty(无到账)',
          entries: [
            TransactionEntry(
                accountId: debitAccountId,
                debitCents: totalPrincipalCents,
                creditCents: 0),
            TransactionEntry(
                accountId: accountId,
                debitCents: 0,
                creditCents: totalPrincipalCents),
          ],
        ), markPending: markPending);
      }
      // borrowedOut create double-writes cash out (server buildCreateEntries):
      // credit source (cash−) + debit receivable account (+).
      if (type == DebtType.borrowedOut && (sourceAccountId ?? '').isNotEmpty) {
        final src = await _database.accountDao.getAccountById(sourceAccountId!);
        if (src == null) throw const ServerFailure('资金账户不存在');
        await _txns.recordTransaction(
            RecordTransactionParams(
          transactionDate:
              DateTime.utc(startDate.year, startDate.month, startDate.day),
          description: '借出 $counterparty',
          entries: [
            TransactionEntry(
                accountId: sourceAccountId,
                debitCents: 0,
                creditCents: totalPrincipalCents),
            TransactionEntry(
                accountId: accountId,
                debitCents: totalPrincipalCents,
                creditCents: 0),
          ],
        ), markPending: markPending);
      }
    });
    return _toEntity(await _require(id));
  }

  /// 影响期次的参数(摊销方法/到期日/期数/周期规则)可选传入:
  /// null/0 = 保持现状(旧调用方行为不变);任一变化即触发
  /// Google-Calendar 式重排 —— 已发生期次(paid/paidCents>0/关联交易)冻结,
  /// 未发生期次按新参数从剩余本金重排(镜像 server UpdateDebt)。
  Future<Debt> update({
    required String id,
    required String counterparty,
    required double interestRate,
    required int version,
    // F33-T4:空串 = 不修改(新旧 client 兼容),守卫在本 DS 层落
    // Value.absent;非空才替换行内 subtype 列。
    String subtype = '',
    String contact = '',
    String contractRef = '',
    String guarantorName = '',
    String guarantorContact = '',
    String? collectionAccountId,
    int? amortizationIndex,
    DateTime? dueDate,
    int termPeriods = 0,
    int? cycle,
    int? interval,
    int? weekdayMask,
    int? monthlyMode,
    int? nth,
    int? interestWaivedCents,
    // F75 独立还款日:空 = 不改这一列(卡贷编辑与旧调用方都不传);非空 =
    // 写入,0 = 清掉。与周期规则参数走同一个重排判定(见下 scheduleChanged)。
    int? billingDay,
    // F76 计息规则:空 = 不改这一列(卡贷编辑与旧调用方都不传);非空 =
    // 写入。与周期规则参数走同一个重排判定(见下 scheduleChanged)。
    InterestRule? interestRule,
    // F36 FR-2/ADR-5:改总额(null = 不修改,既有调用方零变化)。变化
    // Δ≠0 → 同事务调整分录(仅 borrowedIn;borrowedOut 维持现状)。
    int? totalPrincipalCents,
    // F50 债级开关:编辑表单随保存写入(默认 true;表单加载时已从既有债
    // 回填,非卡贷/未改即原值,不破坏既有调用点)。本地私有列,remote 无。
    bool countsTowardCardLimit = true,
    bool markPending = false,
  }) async {
    final row = await _require(id);
    if (row.version != version) {
      throw const ServerFailure('数据已过期，请刷新后重试');
    }
    final newMethod = amortizationIndex ?? row.amortizationMethod - 1;
    final newCycle = cycle ?? row.cycle;
    final newInterval = interval ?? row.interval;
    final newWeekdayMask = weekdayMask ?? row.weekdayMask;
    final newMonthlyMode = monthlyMode ?? row.monthlyMode;
    final newNth = nth ?? row.nth;
    final newWaiver = interestWaivedCents ?? row.interestWaivedCents;
    final newDue = dueDate == null
        ? row.dueDate
        : DateTime.utc(dueDate.year, dueDate.month, dueDate.day);
    // F75 独立还款日:没传就用库中现值。新旧规则都带上固定日,「新旧规则不
    // 相等」于是把还款日的变化也算了进去(重排步骤不变)。
    final newBillingDay = billingDay ?? row.billingDay;
    // F76 计息规则:没传就用库中现值;传了才写这一列(写库见下)。
    final newInterestRule = interestRule ?? interestRuleFromCode(row.interestRule);
    final rule = RecurrenceRule.fromInts(
        cycle: newCycle,
        interval: newInterval,
        weekdayMask: newWeekdayMask,
        monthlyMode: newMonthlyMode,
        nth: newNth,
        billingDay: newBillingDay);
    final scheduleChanged = row.subtype == DebtSubtypes.cardLoan
        // 卡贷(F48):排期创建时按银行口径(账单日锚定+固定手续费)生成,
        // 编辑不重排 —— 重排会退化为常规摊销丢失口径;改期/改费走删除重建。
        ? false
        : (newMethod != row.amortizationMethod - 1 ||
            interestRate != row.interestRate ||
            rule !=
                RecurrenceRule.fromInts(
                    cycle: row.cycle,
                    interval: row.interval,
                    weekdayMask: row.weekdayMask,
                    monthlyMode: row.monthlyMode,
                    nth: row.nth,
                    billingDay: row.billingDay) ||
            (dueDate != null && newDue != row.dueDate) ||
            termPeriods > 0 ||
            newWaiver != row.interestWaivedCents ||
            // F76:计息规则变了,未还期次按新规则重排。
            newInterestRule != interestRuleFromCode(row.interestRule));

    var effectiveDue = newDue;
    // F36 FR-2:capture 旧 totalPrincipalCents(row 于 update 前);Δ = 新−旧。
    final oldTotal = row.totalPrincipalCents;
    final newTotal = totalPrincipalCents ?? oldTotal;
    final deltaP = newTotal - oldTotal;
    await _database.transaction(() async {
      if (scheduleChanged) {
        // 一次性读(勿用 watch().first:流式查询在事务占用的单连接上会死锁)。
        final schedule = await _dao.getScheduleByDebt(id);
        final frozen = schedule
            .where((e) => e.paid || e.paidCents > 0 || (e.transactionId ?? '').isNotEmpty)
            .toList()
          ..sort((a, b) => a.paymentDate.compareTo(b.paymentDate));
        final anchor = frozen.isEmpty
            ? DateTime.utc(row.startDate.year, row.startDate.month, row.startDate.day)
            : frozen.last.paymentDate;
        var paidPrincipal = 0;
        for (final e in frozen) {
          paidPrincipal += e.principalCents;
        }
        final remaining =
            (row.totalPrincipalCents - paidPrincipal).clamp(0, row.totalPrincipalCents);
        final dates = scheduleDatesFrom(rule, anchor, newDue, termPeriods);
        effectiveDue = dates.last;
        // 删除未冻结期次,插入重排后的未来期次。
        // F76:按日计息的首期天数从最后一个已还期次的还款日算起(没有已还
        // 期次时为空,共用计算退回起始日次日);按期的贷款不读这两个参数。
        final futures = _entries(
            id,
            dates,
            amortizationRows(
                method: _methodOf(newMethod),
                dates: dates,
                principalCents: remaining,
                annualRate: interestRate,
                rule: rule,
                interestRule: newInterestRule,
                startDate: DateTime.utc(
                    row.startDate.year, row.startDate.month, row.startDate.day),
                lastPaidDate:
                    frozen.isEmpty ? null : frozen.last.paymentDate));
        applyInterestWaiver(futures, newWaiver);
        // 减免超剩余期次利息总额 → 拒绝(镜像 server)。
        final totalInterest =
            futures.fold(0, (a, e) => a + e.interestCents.value);
        if (newWaiver > totalInterest) {
          throw const ValidationFailure('利息减免不能超过利息总额');
        }
        // 删除未冻结期次(逐条;冻结判定与 server ReplaceFutureSchedule
        // 的 SQL 条件 paid=false AND paid_cents=0 AND transaction_id IS NULL 互补)。
        for (final e in schedule) {
          final isFrozen =
              e.paid || e.paidCents > 0 || (e.transactionId ?? '').isNotEmpty;
          if (!isFrozen) {
            await _dao.deleteScheduleEntry(e.id);
          }
        }
        for (final e in futures) {
          await _dao.insertScheduleEntry(e);
        }
      }
      await _dao.updateDebt(db.DebtsCompanion(
        id: Value(id),
        counterparty: Value(counterparty),
        interestRate: Value(interestRate),
        amortizationMethod: Value(newMethod + 1),
        cycle: Value(newCycle),
        interval: Value(newInterval),
        weekdayMask: Value(newWeekdayMask),
        monthlyMode: Value(newMonthlyMode),
        nth: Value(newNth),
        // F75 还款日:传了才写这一列(不传 = 不动,卡贷编辑的账单日由此保全)。
        billingDay: billingDay == null
            ? const Value<int>.absent()
            : Value(billingDay),
        // F76 计息规则:传了才写这一列(不传 = 不动,卡贷编辑由此保全)。
        interestRule: interestRule == null
            ? const Value<int>.absent()
            : Value(interestRule.code),
        interestWaivedCents: Value(newWaiver),
        dueDate: Value(effectiveDue),
        // F36 FR-2:仅变化时触碰该列(不变则 Value.absent,与现状逐位一致)。
        totalPrincipalCents: deltaP != 0
            ? Value(newTotal)
            : const Value<int>.absent(),
        // F33-T4:空串 = 不修改(Value.absent 不触碰该列)。
        subtype: subtype.isEmpty ? const Value<String>.absent() : Value(subtype),
        contact: Value(contact),
        contractRef: Value(contractRef),
        guarantorName: Value(guarantorName),
        guarantorContact: Value(guarantorContact),
        // F50 债级开关随编辑落列(表单回填原值或切换后的新值)。
        countsTowardCardLimit: Value(countsTowardCardLimit),
        collectionAccountId: Value(collectionAccountId),
        version: Value(row.version + 1),
        updatedAt: Value(DateTime.now().toUtc()),
        syncState: markPending
            ? const Value(SyncState.pending)
            : const Value.absent(),
      ));
      // F36 FR-2/ADR-5:改总额同事务调整分录(与 schedule 重生成同
      // _database.transaction,失败整体回滚)。仅 borrowedIn 入账,
      // borrowedOut 更新维持现状。ΔP>0 → 贷 负债 ΔP / 借 权益;
      // ΔP<0 → 借 负债 |ΔP| / 贷 权益。
      if (deltaP != 0 && row.debtType == DebtType.borrowedIn.index + 1) {
        final settlement =
            await _ensureSettlementAccount(markPending: markPending);
        final isGrowth = deltaP > 0;
        await _txns.recordTransaction(
            RecordTransactionParams(
          transactionDate: DateTime.now().toUtc(),
          description: '调整本金 $counterparty',
          entries: [
            TransactionEntry(
                accountId: isGrowth ? settlement : row.accountId,
                debitCents: deltaP.abs(),
                creditCents: 0),
            TransactionEntry(
                accountId: isGrowth ? row.accountId : settlement,
                debitCents: 0,
                creditCents: deltaP.abs()),
          ],
        ), markPending: markPending);
      }
    });
    return _toEntity(await _require(id));
  }

  /// 单期改日(Google-Calendar 式;镜像 server SetPaymentDate):
  /// 已还期次冻结;目标日期不得撞同一债务的其他期次;不得早于起始日。
  /// 头行版本 +1 并置 pending(期次整包随 T3 收集器上行)。
  Future<PaymentEntry> setPaymentDate({
    required String debtId,
    required String entryId,
    required DateTime paymentDate,
    bool markPending = false,
  }) async {
    final row = await _require(debtId);
    final schedule = await _dao.getScheduleByDebt(debtId);
    final entry = schedule.where((s) => s.id == entryId).firstOrNull;
    if (entry == null) throw const ServerFailure('还款期次不存在');
    if (entry.paid || entry.paidCents > 0 || (entry.transactionId ?? '').isNotEmpty) {
      throw const ServerFailure('该期次已还款，不可修改');
    }
    final newDate =
        DateTime.utc(paymentDate.year, paymentDate.month, paymentDate.day);
    if (!newDate.isAfter(DateTime.utc(row.startDate.year, row.startDate.month, row.startDate.day))) {
      throw const ValidationFailure('还款日期需晚于借出日期');
    }
    for (final other in schedule) {
      if (other.id != entryId &&
          other.paymentDate.year == newDate.year &&
          other.paymentDate.month == newDate.month &&
          other.paymentDate.day == newDate.day) {
        throw const ValidationFailure('该日期已有其他还款计划');
      }
    }
    await _database.transaction(() async {
      await _dao.updateScheduleEntry(db.PaymentScheduleEntriesCompanion(
        id: Value(entryId),
        paymentDate: Value(newDate),
      ));
      await _dao.updateDebt(db.DebtsCompanion(
        id: Value(debtId),
        version: Value(row.version + 1),
        updatedAt: Value(DateTime.now().toUtc()),
        syncState: markPending
            ? const Value(SyncState.pending)
            : const Value.absent(),
      ));
    });
    final updated = await _dao.getScheduleEntryById(entryId);
    return _paymentView(updated!);
  }

  /// 标记已还(历史还款,不记账;镜像 server MarkEntryPaid):
  /// paid/paidCents 落库,TransactionID 保持 null(区别于真实记账还款);
  /// 头行版本 +1 并置 pending。再标记 → 拒绝(冻结)。
  Future<PaymentEntry> markEntryPaid({
    required String debtId,
    required String entryId,
    bool markPending = false,
  }) async {
    final row = await _require(debtId);
    final schedule = await _dao.getScheduleByDebt(debtId);
    final entry = schedule.where((s) => s.id == entryId).firstOrNull;
    if (entry == null) throw const ServerFailure('还款期次不存在');
    if (entry.paid || entry.paidCents > 0 || (entry.transactionId ?? '').isNotEmpty) {
      throw const ServerFailure('该期次已还款，不可重复标记');
    }
    await _database.transaction(() async {
      await _dao.updateScheduleEntry(db.PaymentScheduleEntriesCompanion(
        id: Value(entryId),
        paid: const Value(true),
        paidCents: Value(entry.totalCents),
      ));
      await _dao.updateDebt(db.DebtsCompanion(
        id: Value(debtId),
        version: Value(row.version + 1),
        updatedAt: Value(DateTime.now().toUtc()),
        syncState: markPending
            ? const Value(SyncState.pending)
            : const Value.absent(),
      ));
      // 结转平衡分录:标记已还虽然当年没有走账,但债务账户余额必须与剩余
      // 同步下降,否则「个人待还款」等账户与债务模块永久对不上。对方科目 =
      // 系统权益户「历史还款结转」(期初调整的会计惯例),自动兜底补建。
      final isBorrowedIn = row.debtType == DebtType.borrowedIn.index + 1;
      final settlement = await _ensureSettlementAccount(markPending: markPending);
      await _txns.recordTransaction(
          RecordTransactionParams(
        transactionDate: entry.paymentDate,
        description: '标记已还 ${row.counterparty}',
        entries: [
          // borrowedIn:负债下降 = 借记债务户;borrowedOut(债权):资产下降 = 贷记。
          TransactionEntry(
              accountId: row.accountId,
              debitCents: isBorrowedIn ? entry.totalCents : 0,
              creditCents: isBorrowedIn ? 0 : entry.totalCents),
          TransactionEntry(
              accountId: settlement,
              debitCents: isBorrowedIn ? 0 : entry.totalCents,
              creditCents: isBorrowedIn ? entry.totalCents : 0),
        ],
      ), markPending: markPending);
    });
    final updated = await _dao.getScheduleEntryById(entryId);
    return _paymentView(updated!);
  }

  /// 兜底补建系统权益户「历史还款结转」(幂等:同名+同类型复用)。
  Future<String> _ensureSettlementAccount({bool markPending = false}) async {
    return _ensureNamedAccount(acct_vo.AccountType.equity, '历史还款结转',
        markPending: markPending);
  }

  /// 「贷款利息」费用户(本金/利息分腿,2026-10-26 用户定案):还款借方
  /// 的利息腿统一入此账户,便于对账定位期表与银行实扣的偏差。find-or-
  /// create 口径照 [_ensureSettlementAccount](名字+账户类型匹配;历史库
  /// 由数据补丁预建,代码兜底新建,幂等)。
  Future<String> _ensureLoanInterestAccount({bool markPending = false}) async {
    return _ensureNamedAccount(acct_vo.AccountType.expense, '贷款利息',
        markPending: markPending);
  }

  /// 「贷款利息优惠」收入户(v15 银行计划表口径):期表优惠/银行利率券
  /// 的减免收入腿(与政策性「财政贴息」分列)。find-or-create 同
  /// [_ensureLoanInterestAccount] 口径。
  Future<String> _ensureLoanDiscountAccount({bool markPending = false}) async {
    return _ensureNamedAccount(acct_vo.AccountType.income, '贷款利息优惠',
        markPending: markPending);
  }

  /// 按名字加账户类型找账户,找不到才建(四个自动账户共用;幂等)。账户表里
  /// 的类型列存的是枚举下标加一,与 [AccountLocalDataSource] 的写法一致。
  Future<String> _ensureNamedAccount(
    acct_vo.AccountType type,
    String name, {
    bool markPending = false,
  }) async {
    final existing = await _database.select(_database.accounts).get();
    final match = existing
        .where((a) => a.name == name && a.accountType == type.index + 1)
        .firstOrNull;
    if (match != null) return match.id;
    final created = await _accounts.create(
      CreateAccountParams(
        name: name,
        accountType: type,
        category: acct_vo.AccountCategory.otherAsset,
        currencyCode: 'CNY',
        initialBalanceCents: 0,
        ownership: acct_vo.Ownership.personal,
      ),
      markPending: markPending,
    );
    return created.id;
  }

  /// 「利息收入」收入户(F86):借出款每期收款与提前结清的利息腿入此账户
  /// (与借入方向的「贷款利息」支出户对称)。find-or-create 同
  /// [_ensureLoanInterestAccount] 口径。
  Future<String> _ensureInterestIncomeAccount({bool markPending = false}) =>
      _ensureNamedAccount(acct_vo.AccountType.income, '利息收入',
          markPending: markPending);

  /// [writeTombstone]:bound 路由删除硬删行后补墓碑(FR-4);guest 删除不写
  /// 墓碑(绑定走全量首传)。
  ///
  /// F36 FR-2/ADR-1(终止清账):borrowedIn 删除时剩余
  /// remaining = totalPrincipalCents − Σ(entry.paidCents)(与 _toEntity
  /// 同式)≠ 0 → 清账分录,使负债账户余额归零贡献、北极星不变式在删除后
  /// 仍成立;历史现金流分录不冲回。remaining>0 → 借 债务户 remaining /
  /// 贷 权益;remaining<0(含息超还)→ 反向。borrowedOut 维持现状。
  Future<void> delete(String id, {bool writeTombstone = false}) async {
    final row = await _dao.getDebtById(id);
    if (row == null) throw const ServerFailure('债务不存在');
    await _database.transaction(() async {
      if (row.debtType == DebtType.borrowedIn.index + 1) {
        final schedule = await _dao.getScheduleByDebt(id);
        // 分腿后不变式(2026-10-26):载体余额 = 总额 − Σ已还期次本金
        // (利息腿已分流至「贷款利息」费用户,不再冲减载体)。
        final paidPrincipal =
            schedule.fold(0, (a, e) => a + (e.paid ? e.principalCents : 0));
        final remaining = row.totalPrincipalCents - paidPrincipal;
        if (remaining != 0) {
          final settlement = await _ensureSettlementAccount();
          final isLiabilityLeft = remaining > 0;
          await _txns.recordTransaction(RecordTransactionParams(
            transactionDate: DateTime.now().toUtc(),
            description: '删除清账 ${row.counterparty}',
            entries: [
              TransactionEntry(
                  accountId:
                      isLiabilityLeft ? row.accountId : settlement,
                  debitCents: remaining.abs(),
                  creditCents: 0),
              TransactionEntry(
                  accountId:
                      isLiabilityLeft ? settlement : row.accountId,
                  debitCents: 0,
                  creditCents: remaining.abs()),
            ],
          ));
        }
      }
      await _dao.deleteDebtById(id); // schedule cascades
      if (writeTombstone) {
        await _database.syncTombstoneDao.upsertTombstone(
            db.SyncTombstonesCompanion.insert(
                module: SyncModule.debt,
                entityId: id,
                deletedAt: DateTime.now().toUtc()));
      }
      // F49 FR-5(债删自动关户):card_loan 删除清账后,载体户若 isSystem
      // 且余额 0 且名下无其他借入债 → port 关户。**同一事务**内调用(port
      // 实现持有同一 AppDatabase 实例,一次性查询自然加入本事务,关户与
      // 债删/清账分录同生共死);被删债已出表,port 的「无其他 debt_type=1
      // 债」检查天然排除本债。非 card_loan 或任一条件不满足 = port no-op,
      // 与既有删除路径逐位一致。
      if (row.subtype == DebtSubtypes.cardLoan && _closer != null) {
        await _closer.closeIfEmptyCarrier(row.accountId);
      }
    });
  }

  /// 卡贷并账 catchup(F48,guest-local v1;F58 时机改到期日):subtype==
  /// card_loan 且经 collectionAccountId 挂接信用卡的借入债,已**到期**未并入
  /// 的期次自动 recordPayment(from: 挂接卡)—— 分录 = 借卡贷负债 / 贷信用卡,
  /// 使该期并入账单应还、债务余额同额递减。幂等 = 期次 paid;单期失败不阻断
  /// 其余(缺卡/账户异常静默跳过,下轮重试)。F59:**跳过
  /// countsTowardCardLimit == false 的债**(专项池分期不走卡账单,见下)。
  ///
  /// F58 到期触发(平安口径,2026-10-12 用户定案):银行现金分期每期独立
  /// 出账(paymentDate = 出账日),到期日 = **下一期的出账日**(末期 = 自身
  /// +1 月,月钳);卡待还只含已到期未还。故并入条件不是「已出账」而是
  /// 「已到期」—— 期次按日期升序,entry k 的到期日 = dates[k+1],到期日
  /// ≤ todayStart 才并入;已出账未到期 = 自由窗口(不并,银行分期剩余也
  /// 不含它,见 debt_query F58 未出账口径)。
  ///
  /// F61 两轴解耦(2026-10-14 用户走查定案,订正 F59 专项池口径):专项
  /// 额度(countsTowardCardLimit == false)只是**不占卡循环额度**,期供
  /// 仍随卡账单(平安备用金/广发财智金实证);F59 的 skip 与 unmerge
  /// 回退已退役。占用统计侧(debt_query Σ)照旧排除专项池,两轴互不影响。
  ///
  /// 并账时机按挂接卡分化(2026-10-20 广发定案):挂接卡名以「广发」开头
  /// 的债**出账日即到期并入**([_kPostDateMergeCardPrefix] 注释),其余卡
  /// 沿用 F58 到期触发(平安口径)。
  ///
  /// [now] 测试注入「当前时刻」(缺省 DateTime.now();UTC 日界对齐,与
  /// 期表存储口径一致)。
  Future<void> catchupCardLoanMerges({DateTime? now, bool markPending = false}) async {
    final rows = await _dao.watchAllDebts().first;
    final today = (now ?? DateTime.now()).toUtc();
    final todayStart = DateTime.utc(today.year, today.month, today.day);
    // 并账时机分化:一次查出全部挂接卡名称(广发/平安 → 出账日即并)。
    final linkedCardIds = <String>{
      for (final row in rows)
        if (row.subtype == DebtSubtypes.cardLoan &&
            row.debtType == DebtType.borrowedIn.index + 1 &&
            row.collectionAccountId != null &&
            row.collectionAccountId!.isNotEmpty)
          row.collectionAccountId!
    };
    final linkedCardNames = {
      for (final a in await (_database.select(_database.accounts)
            ..where((t) => t.id.isIn(linkedCardIds)))
          .get())
        a.id: a.name
    };
    for (final row in rows) {
      if (row.subtype != DebtSubtypes.cardLoan) continue;
      if (row.debtType != DebtType.borrowedIn.index + 1) continue;
      final card = row.collectionAccountId;
      if (card == null || card.isEmpty) continue;
      // F61(2026-10-14 用户走查定案):「占用」与「并账」两轴解耦 —— 专项池
      // (countsTowardCardLimit=false)只影响卡额度占用统计,期供仍随卡账单
      // (平安备用金/广发财智金均随卡还,实证推翻 F59「独立结算不并卡」);
      // F59 的 skip 分支与 runF59SpecialQuotaUnmerge 回退退役。
      final mergeAtPost = _kPostDateMergeCardPrefixes
          .any((p) => linkedCardNames[card]?.startsWith(p) ?? false);
      final entries = await _dao.getScheduleByDebt(row.id);
      // 期次按日期升序(F58 到期日 = dates[k+1])。
      final sorted = [...entries]
        ..sort((a, b) => a.paymentDate.compareTo(b.paymentDate));
      final due = <db.PaymentScheduleEntry>[];
      for (var k = 0; k < sorted.length; k++) {
        final e = sorted[k];
        if (e.paid) continue;
        final dueDate = mergeAtPost
            ? e.paymentDate // 广发/平安口径:出账日即到期并入
            : (k + 1 < sorted.length
                ? sorted[k + 1].paymentDate // 其余卡(F58 缺省):到期 = 下一期出账日
                : plusOneMonthClamped(e.paymentDate)); // 末期 = 自身 +1 月(月钳)
        if (!dueDate.isAfter(todayStart)) due.add(e); // 到期日 ≤ 今日
      }
      for (final e in due) {
        try {
          await recordPayment(
            debtId: row.id,
            scheduleEntryId: e.id,
            fromAccountId: card,
            description: '信用卡分期 ${row.counterparty}',
            // F61 B 模式:绑定离线路由下并账写置 pending,回网经
            // PendingCollector 随批上行(期次 paid 随债头行嵌套上行,
            // 他设备 pull 一致);guest 维持缺省 synced。
            markPending: markPending,
          );
        } on Failure catch (_) {
          // 单期失败(账户冻结等)不阻断其余期次,下一轮 catchup 重试。
        }
      }
    }
  }

  /// 同日号 +1 个月,月末钳制(31 → 2 月取 28/29;照 runF57Ts4PingAnRedate
  /// 的月钳式)。F58:卡贷末期到期日推导用。
  static DateTime plusOneMonthClamped(DateTime d) {
    final m = DateTime.utc(d.year, d.month + 1, 1);
    final lastDay = DateTime.utc(m.year, m.month + 1, 0).day;
    return DateTime.utc(m.year, m.month, d.day > lastDay ? lastDay : d.day);
  }

  /// [markPending]:复合写(FR-3)—— 还款双分录交易头行与债务头行在同一
  /// 事务内置 pending(债务头行本身未变字段,但期次已还的本地事实须由
  /// pending 状态保护,镜像刷新不得抹掉;T3 收集器按头行收集整包)。
  Future<PaymentEntry> recordPayment({
    required String debtId,
    required String scheduleEntryId,
    required String fromAccountId,
    bool markPending = false,
    // 卡贷并账复用本入口:分录语义 = 借债务/贷信用卡(账单 +),描述区别
    // 于手工还款;缺省维持既有「还款 X」。
    String? description,
    // 财政贴息(政策性利息补贴,dev 2026-10-25):应还全额中由补贴承担的
    // 部分。>0 时分录三腿 = 借债务(全额) / 贷还款账户(净额) / 贷补贴
    // 收入账户(贴息),paidCents 仍记全额(现金+补贴合计清偿该期)。
    int subsidyCents = 0,
    String? subsidyAccountId,
  }) async {
    final row = await _require(debtId);
    final schedule = await _dao.watchScheduleByDebt(debtId).first;
    final entry = schedule.where((s) => s.id == scheduleEntryId).firstOrNull;
    if (entry == null) throw const ServerFailure('还款期次不存在');
    if (entry.paid) throw const ServerFailure('该期次已还款');
    if (subsidyCents < 0) throw const ServerFailure('贴息金额不能为负');
    if (subsidyCents > 0 &&
        (subsidyAccountId == null || subsidyAccountId.isEmpty)) {
      throw const ServerFailure('贴息记账需选择补贴收入账户');
    }
    if (subsidyCents >= entry.totalCents && entry.totalCents > 0) {
      throw const ServerFailure('贴息金额须小于该期应还');
    }
    // 期表优惠(v15 银行计划口径):与手工贴息同为减免,叠加后不得吃空
    // 应还(实付 > 0)。
    if (entry.discountCents < 0) {
      throw const ServerFailure('期次优惠金额不能为负');
    }
    if (entry.discountCents + subsidyCents >= entry.totalCents &&
        entry.totalCents > 0) {
      throw const ServerFailure('优惠+贴息须小于该期应还');
    }

    late PaymentEntry paid;
    await _database.transaction(() async {
      // 双发防御(2026-11-05 平安 11-02 双笔记账根因):上方 paid 检查是
      // 事务外纯读,并发 catchup 双进均在对方提交前通过 → 各落一笔、期表
      // 后写者胜出,先落的一笔成无人挂接的重复账(F60 广发 150ms 双发同
      // 根因)。drift 事务按连接串行,事务内重读必见前一并发方已提交的
      // paid;复查不过整笔回滚,单期双发在此关死。
      final fresh = await _dao.getScheduleEntryById(scheduleEntryId);
      if (fresh == null) throw const ServerFailure('还款期次不存在');
      if (fresh.paid) throw const ServerFailure('该期次已还款');
      // Double-entry repayment (server debt_handler.go:450-462):
      // borrowedIn = credit from + debit debt (liability−);
      // borrowedOut = debit from + credit debt (principal, receivable−)
      // + credit interest income (F86).
      // 贴息仅借入语义(政策性补贴冲利息,应收收款无此形态):三腿中
      // 补贴腿恒为贷(收入)。
      final isBorrowedIn = row.debtType == DebtType.borrowedIn.index + 1;
      if (subsidyCents > 0 && !isBorrowedIn) {
        throw const ServerFailure('贴息记账仅支持借入债务');
      }
      // 实付 = 毛口径应还 − 期表优惠(v15) − 手工贴息;优惠/贴息同为
      // 减免收入腿。本金/利息分腿(2026-10-26):借方拆「借债务户(本金)+
      // 借贷款利息(毛息)」—— 载体余额收敛纯本金口径,利息集中进费用
      // 账户;利息 0(无息期次)不产生利息腿。借出方向(F86)同样分腿,
      // 利息在贷方:借出款户只减本金、利息进「利息收入」。
      final discountCents = isBorrowedIn ? entry.discountCents : 0;
      final cashCents = entry.totalCents - discountCents - subsidyCents;
      // F86:借出方向把「应还」拆成本金段与利息段,两段相加恒等于应还——利息
      // 段 = max(应还 − 本金, 0),本金段 = 应还 − 利息段。期表自洽时就是这一
      // 期的本金与利息;期表被改得不自洽(利息是 0 而应还大于本金,或应还小于
      // 本金)时分录仍然相平,收款照常成功。
      final receivableInterest = entry.totalCents > entry.principalCents
          ? entry.totalCents - entry.principalCents
          : 0;
      final interestAcct = isBorrowedIn
          ? (entry.interestCents > 0
              ? await _ensureLoanInterestAccount(markPending: markPending)
              : null)
          : (receivableInterest > 0
              ? await _ensureInterestIncomeAccount(markPending: markPending)
              : null);
      final discountAcct = discountCents > 0
          ? await _ensureLoanDiscountAccount(markPending: markPending)
          : null;
      final entries = <TransactionEntry>[
        if (isBorrowedIn) ...[
          TransactionEntry(
              accountId: row.accountId,
              debitCents: entry.principalCents,
              creditCents: 0),
          if (entry.interestCents > 0)
            TransactionEntry(
                accountId: interestAcct!,
                debitCents: entry.interestCents,
                creditCents: 0,
                note: '利息'),
          TransactionEntry(
              accountId: fromAccountId,
              debitCents: 0,
              creditCents: cashCents),
        ] else ...[
          // F86:借出方向——借 收款账户(应还全额)/ 贷 借出款户(本金段)/
          // 贷 利息收入(利息段,说明「利息」),0 元的腿不写。
          TransactionEntry(
              accountId: fromAccountId,
              debitCents: entry.totalCents,
              creditCents: 0),
          if (entry.totalCents - receivableInterest > 0)
            TransactionEntry(
                accountId: row.accountId,
                debitCents: 0,
                creditCents: entry.totalCents - receivableInterest),
          if (receivableInterest > 0)
            TransactionEntry(
                accountId: interestAcct!,
                debitCents: 0,
                creditCents: receivableInterest,
                note: '利息'),
        ],
        if (discountCents > 0)
          TransactionEntry(
              accountId: discountAcct!,
              debitCents: 0,
              creditCents: discountCents,
              note: '贷款利息优惠'),
        if (subsidyCents > 0)
          TransactionEntry(
              accountId: subsidyAccountId!,
              debitCents: 0,
              creditCents: subsidyCents),
      ];
      final txn = await _txns.recordTransaction(
          RecordTransactionParams(
        transactionDate: entry.paymentDate,
        description: description ?? '还款 ${row.counterparty}',
        entries: entries,
      ), markPending: markPending);
      await _dao.updateScheduleEntry(db.PaymentScheduleEntriesCompanion(
        id: Value(scheduleEntryId),
        paid: const Value(true),
        paidCents: Value(entry.totalCents),
        transactionId: Value(txn.id),
      ));
      if (markPending) {
        // 债务头行置 pending:期次已还的本地事实随头行被镜像协调保护。
        await _dao.updateDebt(db.DebtsCompanion(
          id: Value(debtId),
          syncState: const Value(SyncState.pending),
        ));
      }
      paid = _paymentView(
          (await _dao.getScheduleEntryById(scheduleEntryId))!);
    });
    return paid;
  }

  /// 账单制整单还款(独立账单卡贷,如 e招贷):账单周期内全部到期未还期次
  /// 合并为**一笔**还款交易(借贷款账户/贷还款来源;银行「X日出账、Y日前
  /// 一次还清」口径),期次批量标记已还并挂到同一交易。复合写语义照
  /// [recordPayment]:期次已还事实与债务头行 pending 同事务保护。
  /// 导入银行还款计划(v15,2026-10-27「抄一次银行计划」模式):按日期
  /// 匹配**未还**期次,覆写本金/利息/优惠/合计(毛口径 = 本金+利息);
  /// 已还期次冻结不动(历史以实记为准);无匹配日期的行计入返回值。
  /// total 语义对齐银行毛口径,记账实付 = total − discount。
  Future<({int applied, List<DateTime> noMatch, int skippedPaid})>
      importBankSchedule({
    required String debtId,
    required List<BankPlanRow> rows,
    bool markPending = false,
  }) async {
    final row = await _require(debtId); // 校验存在(不存在 → ServerFailure)
    // F77:已结清的贷款期表已整体落定(未还期次全部挂在结清交易上),再
    // 导入会改写历史 → 拒绝(与「该期次已还款」同一做法,状态问题)。
    if ((row.settlementTxnId ?? '').isNotEmpty) {
      throw const ServerFailure('已结清的贷款不能再导入银行计划');
    }
    final entries = await _dao.getScheduleByDebt(debtId);
    var applied = 0;
    var skippedPaid = 0;
    final noMatch = <DateTime>[];
    await _database.transaction(() async {
      for (final r in rows) {
        final matches = entries.where((e) =>
            e.paymentDate.year == r.date.year &&
            e.paymentDate.month == r.date.month &&
            e.paymentDate.day == r.date.day);
        if (matches.isEmpty) {
          noMatch.add(r.date);
          continue;
        }
        for (final e in matches) {
          if (e.paid) {
            skippedPaid++;
            continue;
          }
          await _dao.updateScheduleEntry(
              db.PaymentScheduleEntriesCompanion(
            id: Value(e.id),
            principalCents: Value(r.principalCents),
            interestCents: Value(r.interestCents),
            discountCents: Value(r.discountCents),
            totalCents: Value(r.principalCents + r.interestCents),
          ));
          applied++;
        }
      }
      if (markPending && applied > 0) {
        await _dao.updateDebt(db.DebtsCompanion(
          id: Value(debtId),
          syncState: const Value(SyncState.pending),
        ));
      }
    });
    return (applied: applied, noMatch: noMatch, skippedPaid: skippedPaid);
  }

  Future<void> repayBill({
    required String loanAccountId,
    required List<({String debtId, String entryId})> items,
    required String fromAccountId,
    bool markPending = false,
    String? description,
  }) async {
    if (items.isEmpty) throw const ValidationFailure('账单没有可还期次');
    await _database.transaction(() async {
      var total = 0;
      var principalSum = 0;
      var interestSum = 0;
      var discountSum = 0;
      final debtIds = <String>{};
      for (final it in items) {
        final row = await _require(it.debtId);
        if (row.accountId != loanAccountId) {
          throw const ValidationFailure('期次不属于该贷款账户');
        }
        final entry =
            (await _dao.getScheduleEntryById(it.entryId));
        if (entry == null) throw const ServerFailure('还款期次不存在');
        if (entry.paid) throw const ServerFailure('该期次已还款');
        total += entry.totalCents;
        principalSum += entry.principalCents;
        interestSum += entry.interestCents;
        discountSum += entry.discountCents;
        debtIds.add(it.debtId);
      }
      if (total <= 0) throw const ValidationFailure('账单金额必须大于零');
      // 本金/利息分腿(2026-10-26,同 recordPayment):贷款户借方只记本金
      // 合计,利息合计进「贷款利息」费用户;credit 侧 = 实付(账单全额 −
      // 期表优惠合计,v15)+ 优惠收入腿。
      final interestAcct = interestSum > 0
          ? await _ensureLoanInterestAccount(markPending: markPending)
          : null;
      final discountAcct = discountSum > 0
          ? await _ensureLoanDiscountAccount(markPending: markPending)
          : null;
      final now = DateTime.now();
      final txn = await _txns.recordTransaction(
          RecordTransactionParams(
        transactionDate: DateTime(now.year, now.month, now.day),
        description: description ?? '账单还款',
        entries: [
          TransactionEntry(
              accountId: loanAccountId, debitCents: principalSum, creditCents: 0),
          if (interestSum > 0)
            TransactionEntry(
                accountId: interestAcct!,
                debitCents: interestSum,
                creditCents: 0,
                note: '利息'),
          TransactionEntry(
              accountId: fromAccountId,
              debitCents: 0,
              creditCents: total - discountSum),
          if (discountSum > 0)
            TransactionEntry(
                accountId: discountAcct!,
                debitCents: 0,
                creditCents: discountSum,
                note: '贷款利息优惠'),
        ],
      ), markPending: markPending);
      for (final it in items) {
        final entry = (await _dao.getScheduleEntryById(it.entryId))!;
        await _dao.updateScheduleEntry(db.PaymentScheduleEntriesCompanion(
          id: Value(it.entryId),
          paid: const Value(true),
          paidCents: Value(entry.totalCents),
          transactionId: Value(txn.id),
        ));
      }
      if (markPending) {
        for (final id in debtIds) {
          await _dao.updateDebt(db.DebtsCompanion(
            id: Value(id),
            syncState: const Value(SyncState.pending),
          ));
        }
      }
    });
  }

  /// F77 提前结清估算(读侧):拒绝不抛(rejection 在返回值上,[settleDebt]
  /// 才转 ValidationFailure);债务不存在照 [_require] 抛。今天取 [now] 的
  /// 年月日;表行利率是小数(0.144),领域估算要百分数,×100 换算。
  Future<EarlySettlementEstimate> estimateSettlement({
    required String debtId,
    required DateTime settlementDate,
    DateTime? now,
  }) async {
    final row = await _require(debtId);
    return _estimateFor(debtId, row, settlementDate, now);
  }

  /// F77 结清估算的共用读:读期表(一次性读,事务内安全)后调领域纯函数
  /// [estimateEarlySettlement]。
  Future<EarlySettlementEstimate> _estimateFor(
      String debtId, db.Debt row, DateTime settlementDate, DateTime? now) async {
    final schedule = await _dao.getScheduleByDebt(debtId);
    return estimateEarlySettlement(
      schedule: schedule.map(_paymentView).toList(),
      annualRatePercent: row.interestRate * 100,
      startDate: row.startDate,
      settlementDate: settlementDate,
      today: now ?? DateTime.now(),
    );
  }

  /// F77 提前结清(design L5):一个数据库事务里完成 —— 重读债务行(连点
  /// 两次确认,事务外的读可能已过时)、估算、记结清交易、未还期次全部置为
  /// 已还并挂上这笔交易、债务行写下结清交易 id。返回结清交易 id。
  Future<String> settleDebt({
    required String debtId,
    required DateTime settlementDate,
    required String counterAccountId,
    required int interestCents,
    bool markPending = false,
    DateTime? now,
  }) async {
    late String txnId;
    await _database.transaction(() async {
      // 事务内重读债务行(事务外的读可能已过时 —— 「连点两次确认」防御):
      // 标记非空再进即拒,保住「一个结清交易 id 至多对应一笔债务」不变式。
      final row = await _require(debtId);
      if ((row.settlementTxnId ?? '').isNotEmpty) {
        throw const ServerFailure('这笔贷款已经提前结清');
      }
      if (row.subtype == DebtSubtypes.creditCard ||
          row.subtype == DebtSubtypes.cardLoan) {
        throw const ServerFailure('信用卡分期和卡贷不支持提前结清');
      }
      final estimate = await _estimateFor(debtId, row, settlementDate, now);
      final rejection = estimate.rejection;
      if (rejection != null) {
        throw ValidationFailure(estimate.rejectionMessage!);
      }
      if (interestCents < 0) {
        throw const ValidationFailure('利息不能是负数');
      }
      final isBorrowedIn = row.debtType == DebtType.borrowedIn.index + 1;
      // 结清金额 = 剩余本金 + 结清利息(手改利息照结,不取估算的默认息;
      // 期次实还合计同式,两边恒平)。
      final settleAmountCents =
          estimate.remainingPrincipalCents + interestCents;
      // 分录(ADR-5,照 recordPayment/repayBill 的分腿与条件腿写法;记账侧
      // 拒 0 元分录,0 元腿不写):借入 = 借 贷款户(剩余本金)+ 借 贷款利息
      // (毛息 = 结清利息 + 已到期期次的优惠合计,>0 才有)+ 贷 还款账户
      // (结清金额全额)+ 贷 贷款利息优惠(优惠合计 >0 才有);借出 = 借
      // 收款账户(结清金额)/ 贷 借出款户(剩余本金)/ 贷 利息收入(结清利息,
      // F86)。
      final dueDiscountCents =
          estimate.duePeriods.fold(0, (sum, e) => sum + e.discountCents);
      final grossInterestCents = interestCents + dueDiscountCents;
      final interestAcct = isBorrowedIn
          ? (grossInterestCents > 0
              ? await _ensureLoanInterestAccount(markPending: markPending)
              : null)
          : (interestCents > 0
              ? await _ensureInterestIncomeAccount(markPending: markPending)
              : null);
      final discountAcct = isBorrowedIn && dueDiscountCents > 0
          ? await _ensureLoanDiscountAccount(markPending: markPending)
          : null;
      final entries = <TransactionEntry>[
        if (isBorrowedIn) ...[
          TransactionEntry(
              accountId: row.accountId,
              debitCents: estimate.remainingPrincipalCents,
              creditCents: 0),
          if (grossInterestCents > 0)
            TransactionEntry(
                accountId: interestAcct!,
                debitCents: grossInterestCents,
                creditCents: 0,
                note: '利息'),
          TransactionEntry(
              accountId: counterAccountId,
              debitCents: 0,
              creditCents: settleAmountCents),
          if (dueDiscountCents > 0)
            TransactionEntry(
                accountId: discountAcct!,
                debitCents: 0,
                creditCents: dueDiscountCents,
                note: '贷款利息优惠'),
        ] else ...[
          // F86:借出方向三腿——借 收款账户(结清金额)/ 贷 借出款户(剩余
          // 本金)/ 贷 利息收入(结清利息),0 元的腿不写。
          TransactionEntry(
              accountId: counterAccountId,
              debitCents: settleAmountCents,
              creditCents: 0),
          if (estimate.remainingPrincipalCents > 0)
            TransactionEntry(
                accountId: row.accountId,
                debitCents: 0,
                creditCents: estimate.remainingPrincipalCents),
          if (interestCents > 0)
            TransactionEntry(
                accountId: interestAcct!,
                debitCents: 0,
                creditCents: interestCents,
                note: '利息'),
        ],
      ];
      final txn = await _txns.recordTransaction(
          RecordTransactionParams(
        transactionDate: DateTime.utc(settlementDate.year, settlementDate.month,
            settlementDate.day),
        description: '提前结清 ${row.counterparty}',
        entries: entries,
      ), markPending: markPending);
      txnId = txn.id;
      // 摊利息(ADR-4):未还期次逐个置为已还,已还金额记实还(本金 +
      // 摊到的利息),挂上这笔交易。
      final allocated = allocateSettlementInterest(
          unpaidPeriods: estimate.unpaidPeriods,
          settlementDate: settlementDate,
          interestCents: interestCents);
      for (var i = 0; i < estimate.unpaidPeriods.length; i++) {
        final e = estimate.unpaidPeriods[i];
        await _dao.updateScheduleEntry(db.PaymentScheduleEntriesCompanion(
          id: Value(e.id),
          paid: const Value(true),
          paidCents: Value(e.principalCents + allocated[i]),
          transactionId: Value(txn.id),
        ));
      }
      // 债务行写下结清交易 id;markPending 为真时标成待同步(结清的期次
      // 已还事实与交易随头行被镜像协调保护,repayBill 同款写法)。
      await _dao.updateDebt(db.DebtsCompanion(
        id: Value(debtId),
        settlementTxnId: Value(txn.id),
        syncState: markPending
            ? const Value(SyncState.pending)
            : const Value.absent(),
      ));
    });
    return txnId;
  }

  Future<List<Debt>> upcomingPayments(int daysAhead) async {
    final rows = await _dao.watchAllDebts().first;
    final deadline = DateTime.now().toUtc().add(Duration(days: daysAhead));
    final out = <Debt>[];
    for (final r in rows) {
      final e = await _toEntity(r);
      if (e.nextPaymentDate != null && !e.nextPaymentDate!.isAfter(deadline)) {
        out.add(e);
      }
    }
    return out;
  }

  // ---- amortization(rule-driven;镜像 server 新 AmortizationCalculator) ----

  /// 摊销方法下标(AmortizationMethod.index)→ 枚举;越界取值按等额本息(与
  /// server 一致)。
  AmortizationMethod _methodOf(int index) => index >= 0 &&
          index < AmortizationMethod.values.length
      ? AmortizationMethod.values[index]
      : AmortizationMethod.equalPrincipalInterest;

  /// 期次行 = [dates] 各期日期 + [rows] 逐期金额(共用计算 amortizationRows
  /// 的输出,按分)。创建与编辑重排共用;一次性还本付息只有一行,落在末个
  /// 日期上。
  List<db.PaymentScheduleEntriesCompanion> _entries(
      String debtId, List<DateTime> dates, List<AmortizationRow> rows) {
    final out = <db.PaymentScheduleEntriesCompanion>[];
    for (var i = 0; i < rows.length; i++) {
      out.add(db.PaymentScheduleEntriesCompanion.insert(
        id: _uuid.v4(),
        debtId: debtId,
        paymentDate: rows.length == 1 ? dates.last : dates[i],
        principalCents: rows[i].principalCents,
        interestCents: rows[i].interestCents,
        totalCents: rows[i].principalCents + rows[i].interestCents,
        paidCents: 0,
        paid: false,
      ));
    }
    return out;
  }

  /// 卡贷期次日期(F48):首期 = 起始日所在月若命中账单日(严格晚于起始日)
  /// 则当月账单日,否则 nextAfter(下一账单日);此后逐月推进。引擎 nextAfter
  /// 的 byDate 分支按「from 的次月」推进(pinned 契约,月末钳制),同月命中
  /// 由本层补齐;起始日恰为账单日 → 本期账单已出,首期顺延下期(银行语义)。
  ///
  /// F57 首期锚点:[currentPeriod] = true(放款当期,平安口径)→ 首期取
  /// start 本身(放款日当天起扣);此后照既有逐月推进(nextAfter 链式 byDate
  /// 月末钳制 = 引擎 pinned 契约,不改引擎)。false(默认)= 上述现状路径
  /// 原样(nextAfter 语义 = 放款次月)。
  ///
  /// 抢先语义:currentPeriod 只决定 first,不动后续链 —— billingDay>0 ×
  /// currentPeriod 的混合形态 = 首期抢先取 start,后续仍按 rule 账单日锚定
  /// 链(平安卡 billingDay=1 真值形状:首期账单 = 放款日当天,此后随账单日
  /// 系列;表单并入路径恒 billingDay=0,混合形态由钉死测试锁住)。
  List<DateTime> _cardLoanScheduleDates(
      RecurrenceRule rule, DateTime start, int n,
      {bool currentPeriod = false}) {
    if (n <= 0) return const [];
    DateTime first;
    final day = rule.billingDay;
    if (currentPeriod) {
      first = start;
    } else if (day > 0) {
      final lastDay = DateTime.utc(start.year, start.month + 1, 0).day;
      final clamped = day > lastDay ? lastDay : day;
      final sameMonth = DateTime.utc(start.year, start.month, clamped);
      first = sameMonth.isAfter(start) ? sameMonth : nextAfter(start, rule);
    } else {
      first = nextAfter(start, rule);
    }
    final out = <DateTime>[first];
    for (var i = 1; i < n; i++) {
      out.add(nextAfter(out.last, rule));
    }
    return out;
  }

  /// 卡贷排期(银行现金分期口径):每期 = 本金/N + 固定手续费,末期本金
  /// 吸收取整余数(Σ本金 = 总额);手续费按全额本金计、逐期等额(银行
  /// 账单口径)。日期由 rule(账单日锚点)驱动;F57 [currentPeriod] 透传
  /// _cardLoanScheduleDates(首期锚点:当期 = 起始日本身/次月 = 现状)。
  List<db.PaymentScheduleEntriesCompanion> _flatFeeSchedule({
    required String debtId,
    required RecurrenceRule rule,
    required DateTime startDate,
    required int termPeriods,
    required int totalPrincipalCents,
    required int flatFeeCents,
    bool currentPeriod = false,
  }) {
    final dates = _cardLoanScheduleDates(rule, startDate, termPeriods,
        currentPeriod: currentPeriod);
    final n = dates.length;
    if (n == 0) return const [];
    final base = totalPrincipalCents ~/ n;
    final out = <db.PaymentScheduleEntriesCompanion>[];
    for (var i = 0; i < n; i++) {
      final principalPart = i == n - 1 ? totalPrincipalCents - base * (n - 1) : base;
      out.add(db.PaymentScheduleEntriesCompanion.insert(
        id: _uuid.v4(),
        debtId: debtId,
        paymentDate: dates[i],
        principalCents: principalPart,
        interestCents: flatFeeCents,
        totalCents: principalPart + flatFeeCents,
        paidCents: 0,
        paid: false,
      ));
    }
    return out;
  }

  Future<db.Debt> _require(String id) async {
    final row = await _dao.getDebtById(id);
    if (row == null) throw const ServerFailure('债务不存在');
    return row;
  }

  PaymentEntry _paymentView(db.PaymentScheduleEntry s) => PaymentEntry(
        id: s.id,
        paymentDate: s.paymentDate,
        principalCents: s.principalCents,
        interestCents: s.interestCents,
        totalCents: s.totalCents,
        discountCents: s.discountCents,
        paid: s.paid,
        paidCents: s.paidCents,
        transactionId: s.transactionId ?? '',
      );

  /// 下一期(出账日 [nextDate])的到期日:其后首个期次出账日;无后续
  /// 期次 = 自身 +1 月(月钳,F58 末期口径)。[nextDate] null → null。
  static DateTime? _nextPeriodDueDate(
      List<db.PaymentScheduleEntry> schedule, DateTime? nextDate) {
    if (nextDate == null) return null;
    final later = schedule
        .map((s) => s.paymentDate)
        .where((d) => d.isAfter(nextDate))
        .toList()
      ..sort();
    return later.isEmpty ? plusOneMonthClamped(nextDate) : later.first;
  }

  Future<Debt> _toEntity(db.Debt r) async {
    final schedule = await _dao.watchScheduleByDebt(r.id).first;
    // 委托收敛(F51):下一期选择删原「过滤 + 稳定排序 + firstOrNull」重复
    // 循环,改经 _paymentView 投影后委托 domain 纯函数 debtNextPeriod(唯一
    // 实现;口径同源:paid=false 中 paymentDate 最早者、含逾期未付,并列
    // 日期取期表序在前 —— 与原稳定排序 + firstOrNull 选同一行)。
    final next = debtNextPeriod(schedule.map(_paymentView).toList());
    // unpaid 仅剩本息/本金合计用(求和与顺序无关,原排序只为选下一期,删)。
    final unpaid = schedule.where((s) => !s.paid).toList();
    final paidCents = schedule.fold(0, (a, s) => a + s.paidCents);
    // 本息口径:未还期次实息合计(毛息−优惠,银行「共应还」同口径;server
    // RemainingInterest 无优惠列,远端模式仍毛息)。
    final unpaidInterest =
        unpaid.fold(0, (a, s) => a + s.interestCents - s.discountCents);
    // 剩余本金 = 未还期次本金部分合计(银行口径;排期自带 principal/interest
    // 拆分)。此前 = 总本金 − Σ已还全额(paidCents 含利息)——把利息混冲进
    // 本金,比银行口径少「已还期次的利息合计」(dev 2026-10-08 反馈:7-5 贷
    // 款 app 11,333.96 vs 银行 11,913.22,差 579.24 = 已还 4 期利息)。
    final unpaidPrincipal = unpaid.fold(0, (a, s) => a + s.principalCents);
    // 期数定位:DebtNextPeriod 投影刻意不含期数(字段最小),nextPaymentPeriodNo
    // 回期表按下标定位被选中期 —— 首个 !paid 且 paymentDate == next.date 的行
    // (debtNextPeriod 并列日期取期表序在前,故与原 schedule.indexOf(next)
    // 命中同一行,期数不变)。
    final nextIdx = next == null
        ? -1
        : schedule.indexWhere((s) => !s.paid && s.paymentDate == next.date);
    final nextPeriodNo = nextIdx + 1;
    // 下一期应还=本息毛额−优惠(银行「每期应还」口径,与实付一致)。
    final nextAmount = nextIdx >= 0
        ? schedule[nextIdx].totalCents - schedule[nextIdx].discountCents
        : 0;
    return Debt(
      id: r.id,
      accountId: r.accountId,
      counterparty: r.counterparty,
      interestRate: r.interestRate,
      amortization: AmortizationMethod.values[r.amortizationMethod - 1],
      startDate: r.startDate,
      dueDate: r.dueDate,
      totalPrincipalCents: r.totalPrincipalCents,
      remainingPrincipalCents: unpaidPrincipal,
      version: r.version,
      createdAt: r.createdAt,
      updatedAt: r.updatedAt,
      type: DebtType.values[r.debtType - 1],
      cycle: r.cycle,
      interval: r.interval,
      weekdayMask: r.weekdayMask,
      monthlyMode: r.monthlyMode,
      nth: r.nth,
      // F75 还款日(卡贷这一列是账单日,F48):本地列直传;远端映射保持 0。
      billingDay: r.billingDay,
      // F76 计息规则:本地列直传(越界编码当按期);远端映射保持缺省按期。
      interestRule: interestRuleFromCode(r.interestRule),
      // F77 结清交易 id:本地列直传(空 = 没有做过提前结清);远端映射保持空。
      settlementTransactionId: r.settlementTxnId,
      interestWaivedCents: r.interestWaivedCents,
      unpaidInterestCents: unpaidInterest,
      subtype: r.subtype,
      contact: r.contact,
      contractRef: r.contractRef,
      guarantorName: r.guarantorName,
      guarantorContact: r.guarantorContact,
      collectionAccountId: r.collectionAccountId,
      // F50 债级开关:本地私有列直传(列 NOT NULL DEFAULT 1,旧库迁移行
      // 已回填 true,无空值面)。
      countsTowardCardLimit: r.countsTowardCardLimit,
      nextPaymentDate: next?.date,
      // F61:card_loan 下一期到期日(F58:到期=下一期出账日,末期 +1 月钳)
      // —— 列表卡脚「已逾期 N 天」经此口径,自由窗口不红;普通债 null
      // (消费方回落 nextPaymentDate 自身)。
      nextPaymentDueDate: r.subtype == DebtSubtypes.cardLoan
          ? _nextPeriodDueDate(schedule, next?.date)
          : null,
      nextPaymentAmountCents: nextAmount,
      nextPaymentPeriodNo: nextPeriodNo,
      remainingTrendCents: r.totalPrincipalCents - paidCents,
    );
  }
}
