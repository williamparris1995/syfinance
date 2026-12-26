import 'dart:async';

import 'package:dartz/dartz.dart';
import 'package:grpc/grpc.dart';
import 'package:injectable/injectable.dart';

import 'package:yucai_client/core/error/failures.dart';
import 'package:yucai_client/core/session_mode/bound_write_fallback.dart';
import 'package:yucai_client/core/session_mode/session_mode_tracker.dart';
import 'package:yucai_client/binding/data/bound_mirror.dart';
import 'package:yucai_client/debt/data/debt_local_ds.dart';
import 'package:yucai_client/debt/domain/bank_plan_parser.dart';
import 'package:yucai_client/debt/data/debt_remote_ds.dart';
import 'package:yucai_client/debt/domain/early_settlement.dart';
import 'package:yucai_client/debt/domain/entities/debt_entity.dart';
import 'package:yucai_client/debt/domain/interest_rule.dart';
import 'package:yucai_client/debt/domain/repositories/debt_repository.dart';
import 'package:yucai_client/debt/domain/value_objects.dart';

@LazySingleton(as: DebtRepository)
class DebtRepositoryImpl implements DebtRepository {
  DebtRepositoryImpl(this._remote, this._local, this._tracker, [this._mirror]);

  final DebtRemoteDataSource _remote;
  final DebtLocalDataSource _local;
  final SessionModeTracker _tracker;
  final BoundMirror? _mirror;

  /// F10 FR-1:三态数据路由(guestLocal / boundRemote / boundOfflineLocal)。
  /// guest 或 bound-offline 走本地;仅绑定在线走远端(在线行为与 R6 的
  /// `_useLocal => isGuest` 逐位一致)。
  bool get _useLocalDs {
    final route = _tracker.resolveDataRoute();
    return route == DataRoute.guestLocal || route == DataRoute.boundOfflineLocal;
  }

  @override
  Future<Either<Failure, List<Debt>>> list({DebtType? typeFilter}) async {
    await _catchupCardLoans();
    return _guard(() => _useLocalDs ? _local.list(typeFilter: typeFilter) : _remote.list(typeFilter: typeFilter));
  }

  @override
  Future<Either<Failure, DebtDetail>> get(String id) async {
    await _catchupCardLoans();
    return _guard(() => _useLocalDs ? _local.get(id) : _remote.get(id));
  }

  /// 卡贷并账 catchup(F48):到账单日未并入的期次自动 recordPayment 并入
  /// 挂接信用卡(幂等 = 期次 paid)。F61 B 模式:guestLocal 与
  /// boundOfflineLocal 均跑 —— 离线路由下写置 **pending** 随批上行
  /// (期次 paid 随债头行嵌套,PendingCollector 既有链路;pull 后 catchup
  /// 幂等重跑自愈,裁决冲突走既有 converge 分支);boundRemote 不跑
  /// (在线读远端真相,本地不写)。失败静默不阻断读。
  ///
  /// 单飞(2026-11-05 平安 11-02 双笔记账根因):本方法挂在 list/get 两条
  /// 读路径上,启动期多个 bloc 并发首读 → 并发双跑 catchup,双双在对方
  /// 提交前通过期次 paid 检查各落一笔(recordPayment 事务内复查兜底之外,
  /// 在调用侧先掐掉并发重扫)。in-flight Future 共享:并发调用等同一次
  /// 结果,结束后清引用放行下一轮。
  Future<void>? _catchupInFlight;
  Future<void> _catchupCardLoans() async {
    final route = _tracker.resolveDataRoute();
    if (route != DataRoute.guestLocal && route != DataRoute.boundOfflineLocal) {
      return;
    }
    final inFlight = _catchupInFlight;
    if (inFlight != null) return inFlight;
    final future = _local
        .catchupCardLoanMerges(
            markPending: route == DataRoute.boundOfflineLocal)
        .then<void>((_) {}, onError: (Object _) {});
    _catchupInFlight = future;
    try {
      await future;
    } finally {
      if (identical(_catchupInFlight, future)) _catchupInFlight = null;
    }
  }

  @override
  Future<Either<Failure, Debt>> create({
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
    int billingDay = 0,
    int flatFeeCents = 0,
    // F50 债级开关(本地私有列,不在 proto 契约):仅透传本地 DS;remote
    // 不透传 —— bound 在线编辑后镜像重建走 keep-existing 保留本地值。
    bool countsTowardCardLimit = true,
    bool restructureOnly = false,
    // F57 首期锚点(本地私有生成期参数):仅透传本地 DS;remote 不透传 ——
    // proto CreateDebtRequest 无对应字段(照 billingDay/flatFeeCents 先例),
    // bound 在线创建卡贷沿用 guest-local v1 已知限制(退化为次月锚定)。
    bool firstPeriodFromDisbursement = false,
    // F76 计息规则(本地私有列):仅透传本地 DS;remote 不透传 —— proto
    // CreateDebtRequest 无对应字段,bound 在线创建按「按期」排期。
    InterestRule interestRule = InterestRule.period,
  }) =>
      _routedWrite(MirrorModule.debt,
          // 卡贷 billingDay/flatFeeCents 不透传 remote:proto CreateDebtRequest
          // 无对应字段(照 totalPrincipalCents 先例);bound 在线创建卡贷会
          // 退化为常规摊销 —— guest-local v1 已知限制。
          () => _remote.create(
            accountId: accountId,
            counterparty: counterparty,
            interestRate: interestRate,
            amortizationIndex: amortizationIndex,
            startDate: startDate,
            dueDate: dueDate,
            totalPrincipalCents: totalPrincipalCents,
            type: type,
            subtype: subtype,
            sourceAccountId: sourceAccountId,
            contact: contact,
            contractRef: contractRef,
            guarantorName: guarantorName,
            guarantorContact: guarantorContact,
            collectionAccountId: collectionAccountId,
            cycle: cycle,
            interval: interval,
            weekdayMask: weekdayMask,
            monthlyMode: monthlyMode,
            nth: nth,
            termPeriods: termPeriods,
            interestWaivedCents: interestWaivedCents,
            restructureOnly: restructureOnly,
          ),
          (markPending) => _local.create(
            markPending: markPending,
            accountId: accountId,
            counterparty: counterparty,
            interestRate: interestRate,
            amortizationIndex: amortizationIndex,
            startDate: startDate,
            dueDate: dueDate,
            totalPrincipalCents: totalPrincipalCents,
            type: type,
            subtype: subtype,
            sourceAccountId: sourceAccountId,
            contact: contact,
            contractRef: contractRef,
            guarantorName: guarantorName,
            guarantorContact: guarantorContact,
            collectionAccountId: collectionAccountId,
            cycle: cycle,
            interval: interval,
            weekdayMask: weekdayMask,
            monthlyMode: monthlyMode,
            nth: nth,
            termPeriods: termPeriods,
            interestWaivedCents: interestWaivedCents,
            billingDay: billingDay,
            flatFeeCents: flatFeeCents,
            countsTowardCardLimit: countsTowardCardLimit,
            restructureOnly: restructureOnly,
            firstPeriodFromDisbursement: firstPeriodFromDisbursement,
            interestRule: interestRule,
          ));

  @override
  Future<Either<Failure, Debt>> update({
    required String id,
    required String counterparty,
    required double interestRate,
    required int version,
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
    // F75 独立还款日(本机私有列):仅透传本地 DS;remote 不透传 —— bound
    // 在线编辑经 RPC 改不到该列,镜像重建 keep-existing 保留本地值。
    int? billingDay,
    // F36 FR-2/ADR-5:改总额透传本地 DS(null = 不修改)。**remote 不透传**:
    // proto UpdateDebtRequest 无该字段,bound 模式改总额本就不经 RPC;
    // proto 加字段后在此接入。当前编辑表单(UpdateDebtParams/debt_form_page)
    // 未携带金额 → 暂无调用方,参数 dormant(T1 的 DS 侧已就绪)。
    int? totalPrincipalCents,
    // F50 债级开关(本地私有列):仅透传本地 DS;remote 不透传 —— bound
    // 在线编辑经 RPC 改不到该列,镜像重建 keep-existing 保留本地值。
    bool countsTowardCardLimit = true,
    // F76 计息规则(本地私有列):仅透传本地 DS;remote 不透传 —— bound
    // 在线编辑经 RPC 改不到该列,镜像重建 keep-existing 保留本地值。
    InterestRule? interestRule,
  }) =>
      _routedWrite(MirrorModule.debt,
          () => _remote.update(
            id: id,
            counterparty: counterparty,
            interestRate: interestRate,
            version: version,
            subtype: subtype,
            contact: contact,
            contractRef: contractRef,
            guarantorName: guarantorName,
            guarantorContact: guarantorContact,
            collectionAccountId: collectionAccountId,
            amortizationIndex: amortizationIndex,
            dueDate: dueDate,
            termPeriods: termPeriods,
            cycle: cycle,
            interval: interval,
            weekdayMask: weekdayMask,
            monthlyMode: monthlyMode,
            nth: nth,
            interestWaivedCents: interestWaivedCents,
          ),
          (markPending) => _local.update(
            markPending: markPending,
            id: id,
            counterparty: counterparty,
            interestRate: interestRate,
            version: version,
            subtype: subtype,
            contact: contact,
            contractRef: contractRef,
            guarantorName: guarantorName,
            guarantorContact: guarantorContact,
            collectionAccountId: collectionAccountId,
            amortizationIndex: amortizationIndex,
            dueDate: dueDate,
            termPeriods: termPeriods,
            cycle: cycle,
            interval: interval,
            weekdayMask: weekdayMask,
            monthlyMode: monthlyMode,
            nth: nth,
            interestWaivedCents: interestWaivedCents,
            totalPrincipalCents: totalPrincipalCents,
            billingDay: billingDay,
            countsTowardCardLimit: countsTowardCardLimit,
            interestRule: interestRule,
          ));

  @override
  Future<Either<Failure, void>> delete(String id) =>
      _routedWrite(MirrorModule.debt, () => _remote.delete(id),
          (markPending) => _local.delete(id, writeTombstone: markPending));

  @override
  Future<Either<Failure, PaymentEntry>> markEntryPaid({
    required String debtId,
    required String entryId,
  }) =>
      _routedWrite(MirrorModule.debt,
          () => _remote.markEntryPaid(debtId: debtId, entryId: entryId),
          (markPending) => _local.markEntryPaid(
            debtId: debtId,
            entryId: entryId,
            markPending: markPending,
          ));

  Future<Either<Failure, PaymentEntry>> setPaymentDate({
    required String debtId,
    required String entryId,
    required DateTime paymentDate,
  }) =>
      _routedWrite(MirrorModule.debt,
          () => _remote.setPaymentDate(
            debtId: debtId,
            entryId: entryId,
            paymentDate: paymentDate,
          ),
          (markPending) => _local.setPaymentDate(
            debtId: debtId,
            entryId: entryId,
            paymentDate: paymentDate,
            markPending: markPending,
          ));

  @override
  Future<Either<Failure, PaymentEntry>> recordPayment({
    required String debtId,
    required String scheduleEntryId,
    required String fromAccountId,
    int subsidyCents = 0,
    String? subsidyAccountId,
  }) =>
      _routedWrite(MirrorModule.debt,
          // 远端 proto 无贴息字段:subsidy>0 显式拒绝 —— 勿静默丢弃贴息
          // 腿降级两腿(金额口径失真)。离线回写的 local 分支不受影响。
          () => subsidyCents > 0
              ? (throw const ServerFailure('远端模式暂不支持贴息记账'))
              : _remote.recordPayment(
                  debtId: debtId,
                  scheduleEntryId: scheduleEntryId,
                  fromAccountId: fromAccountId,
                ),
          (markPending) => _local.recordPayment(
            markPending: markPending,
            debtId: debtId,
            scheduleEntryId: scheduleEntryId,
            fromAccountId: fromAccountId,
            subsidyCents: subsidyCents,
            subsidyAccountId: subsidyAccountId,
          ));

  @override
  Future<Either<Failure, ({int applied, List<DateTime> noMatch, int skippedPaid})>>
      importBankSchedule({
    required String debtId,
    required List<BankPlanRow> rows,
  }) =>
          _routedWrite(
              MirrorModule.debt,
              // 远端 proto 无期表优惠字段(v15 本地口径),显式拒绝。
              () => throw const ServerFailure('远端模式暂不支持计划表导入'),
              (markPending) => _local.importBankSchedule(
                  debtId: debtId, rows: rows, markPending: markPending));

  @override
  Future<Either<Failure, void>> repayBill({
    required String loanAccountId,
    required List<({String debtId, String entryId})> items,
    required String fromAccountId,
    String? description,
  }) =>
      _routedWrite(MirrorModule.debt,
          () => _remote.repayBill(
            loanAccountId: loanAccountId,
            items: items,
            fromAccountId: fromAccountId,
            description: description,
          ),
          (markPending) => _local.repayBill(
            markPending: markPending,
            loanAccountId: loanAccountId,
            items: items,
            fromAccountId: fromAccountId,
            description: description,
          ));

  /// F77 结清估算(读侧):恒读本机(与 recentDescriptions 同一做法 —— 无
  /// 对应服务端 RPC,且估算只是输入辅助,bound 在线时远端写成功后镜像已
  /// 同步本地;不走 [_useLocalDs] 三态路由)。失败经 [_guard] 转 Left。
  @override
  Future<Either<Failure, EarlySettlementEstimate>> estimateSettlement({
    required String debtId,
    required DateTime settlementDate,
    DateTime? now,
  }) =>
      _guard(() => _local.estimateSettlement(
            debtId: debtId,
            settlementDate: settlementDate,
            now: now,
          ));

  /// F77 提前结清(写侧):三态写路由。远端 proto 无对应 RPC(照导入银行
  /// 计划的写法)—— 在线分支显式拒绝,不静默降级。
  @override
  Future<Either<Failure, String>> settleDebt({
    required String debtId,
    required DateTime settlementDate,
    required String counterAccountId,
    required int interestCents,
    DateTime? now,
  }) =>
      _routedWrite(
          MirrorModule.debt,
          () => throw const ServerFailure('远端模式暂不支持提前结清'),
          (markPending) => _local.settleDebt(
            debtId: debtId,
            settlementDate: settlementDate,
            counterAccountId: counterAccountId,
            interestCents: interestCents,
            markPending: markPending,
            now: now,
          ));

  @override
  Future<Either<Failure, List<Debt>>> upcomingPayments(int daysAhead) =>
      _guard(() => _useLocalDs ? _local.upcomingPayments(daysAhead) : _remote.upcomingPayments(daysAhead));

  // Maps thrown GrpcError/exceptions to Failure, wrapping the op in Either.
  /// Bound-state mirror hook (R6 H): after a SUCCESSFUL REMOTE
  /// write, refresh this module's local mirror (fire-and-forget).
  Future<Either<Failure, T>> _mirrored<T>(MirrorModule m,
      Future<Either<Failure, T>> Function() body) async {
    final r = await body();
    if (r.isRight() && !_useLocalDs && _mirror != null) {
      unawaited(_mirror.refreshModule(m));
      // F81(ADR-16):还款这类写会在服务端顺带产生交易,而列表读的是本机
      // 镜像——等交易模块刷新完,列表里才看得到那几笔。
      await _mirror.refreshTransactionsAfterIndirectWrite();
    }
    return r;
  }

  /// F10 FR-1/FR-1b:三态写路由 + 远端失败降级(照 transaction 范式)。
  /// guest/bound-offline 直接本地;boundRemote 先远端(Right 触发镜像刷新,
  /// 与 R6 逐位一致),NetworkFailure 降级本地落库(FR-1b 双保险)且不触发
  /// 镜像刷新(防 delete-all+rebuild 抹掉未上行本地行);其他失败原样 Left。
  Future<Either<Failure, T>> _routedWrite<T>(MirrorModule m,
      Future<T> Function() remote,
      Future<T> Function(bool markPending) local) async {
    switch (_tracker.resolveDataRoute()) {
      case DataRoute.guestLocal:
        // guest 行 synced(无上行语义,R6 行为不变;缺省不传 = false)。
        return _mirrored(m, () => _guard(() => local(false)));
      case DataRoute.boundOfflineLocal:
        // 离线写本地,行 pending 待回网上行(FR-3,T2 落地)。
        return _mirrored(m, () => _guard(() => local(true)));
      case DataRoute.boundRemote:
        // 在线先远端(Right 触发镜像刷新,与 R6 逐位一致);NetworkFailure
        // 降级本地落库置 pending(FR-1b 双保险,同为 bound 路由)。
        return writeWithFallback(
          () => _mirrored(m, () => _guard(remote)),
          () => _guard(() => local(true)),
        );
    }
  }

  Future<Either<Failure, T>> _guard<T>(Future<T> Function() op) async {
    try {
      return Right(await op());
    } on GrpcError catch (e) {
      return Left(_mapGrpcError(e));
    } on Failure catch (f) {
      // Local data source failures pass through untouched.
      return Left(f);
    } catch (e) {
      return Left(ServerFailure(e.toString()));
    }
  }

  /// F10 FR-1b:unavailable → NetworkFailure 是写降级判定的前提(照
  /// holding 范式);仅取 unavailable 分支以最小化行为变化(holding 另有
  /// unauthenticated 映射,刻意不抄),其余错误保持既有 ServerFailure
  /// 分类,行为不变。
  Failure _mapGrpcError(GrpcError e) {
    if (e.code == StatusCode.unavailable) {
      return NetworkFailure(e.message ?? '无法连接服务器');
    }
    return ServerFailure(e.message ?? 'gRPC error');
  }
}
