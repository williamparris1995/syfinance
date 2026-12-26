import 'dart:async';

import 'dart:developer' as developer;

import 'package:dartz/dartz.dart';
import 'package:flutter/foundation.dart';
import 'package:grpc/grpc.dart';
import 'package:injectable/injectable.dart';

import 'package:yucai_client/core/error/failures.dart';
import 'package:yucai_client/core/session_mode/bound_write_fallback.dart';
import 'package:yucai_client/core/session_mode/session_mode_tracker.dart';
import 'package:yucai_client/binding/data/bound_mirror.dart';
import 'package:yucai_client/transaction/data/transaction_local_ds.dart';
import 'package:yucai_client/transaction/data/transaction_remote_ds.dart';
import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_repository.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_removal_listener.dart';
import 'package:yucai_client/transaction/domain/value_objects.dart';

/// 绑定在线下远端写成功之后、模块重建之前要做的事(F81 ADR-14:把这一次
/// 写的结果回填进本机镜像)。入参是远端返回的值。
typedef _AfterRemoteWrite<T> = Future<void> Function(T value);

@LazySingleton(as: TransactionRepository)
class TransactionRepositoryImpl implements TransactionRepository {
  TransactionRepositoryImpl(this._remote, this._local, this._tracker,
      [this._mirror, this.settlementLookup]);

  final TransactionRemoteDataSource _remote;
  final TransactionLocalDataSource _local;
  final SessionModeTracker _tracker;
  final BoundMirror? _mirror;

  /// F77 结清关联查询端口(可空,缺省空):登录在线删除时先回看这笔交易
  /// 是不是结清交易;替身仓库未注入时不查(行为逐位不变)。
  final SettlementTransactionLookup? settlementLookup;

  /// F10 FR-1:三态数据路由(guestLocal / boundRemote / boundOfflineLocal)。
  /// guest 或 bound-offline(断网 / 离线冷启动)走本地 drift;仅绑定在线走
  /// 远端 —— 在线场景与 R6 的 `_useLocal => isGuest` 行为逐位一致。
  /// F81 之后读写分流:列表与单笔读取一律走本机(见 [list]),这里只剩
  /// [summary] 与写路由在用。
  bool get _useLocalDs {
    final route = _tracker.resolveDataRoute();
    return route == DataRoute.guestLocal || route == DataRoute.boundOfflineLocal;
  }

  @override
  Future<Either<Failure, Transaction>> recordExpense(
          RecordExpenseParams params) =>
      _routedWrite(MirrorModule.transaction, () => _remote.recordExpense(params),
          (markPending) => _local.recordExpense(params, markPending: markPending),
          afterRemoteWrite: _backfillWritten);

  @override
  Future<Either<Failure, Transaction>> recordIncome(
          RecordIncomeParams params) =>
      _routedWrite(MirrorModule.transaction, () => _remote.recordIncome(params),
          (markPending) => _local.recordIncome(params, markPending: markPending),
          afterRemoteWrite: _backfillWritten);

  @override
  Future<Either<Failure, Transaction>> recordTransfer(
          RecordTransferParams params) =>
      _routedWrite(MirrorModule.transaction, () => _remote.recordTransfer(params),
          (markPending) => _local.recordTransfer(params, markPending: markPending),
          afterRemoteWrite: _backfillWritten);

  @override
  Future<Either<Failure, Transaction>> recordTransaction(
          RecordTransactionParams params) =>
      _routedWrite(MirrorModule.transaction, () => _remote.recordTransaction(params),
          (markPending) => _local.recordTransaction(params, markPending: markPending),
          afterRemoteWrite: _backfillWritten);

  /// F81 FR-1(design ADR-1):列表与单笔读取一律读本机——三种使用模式下
  /// 同一条路,筛选、搜索、排序因此不再在绑定在线时被丢掉;绑定在线时
  /// 远端的改动经镜像与本机同步。要读服务端用 [listFromServer]。
  @override
  Future<Either<Failure, ListTransactionsResult>> list(
          ListTransactionsParams params) =>
      _guard(() => _local.list(params));

  @override
  Future<Either<Failure, ListTransactionsResult>> listFromServer(
          ListTransactionsParams params) =>
      _guard(() => _remote.list(params));

  @override
  Future<Either<Failure, Transaction>> getById(String id) =>
      _guard(() => _local.getById(id));

  @override
  Future<Either<Failure, Transaction>> update(
      UpdateTransactionParams params) async {
    if (await _isPendingInBoundOnline(params.id)) {
      return _guard(() => _local.update(params, markPending: true));
    }
    return _routedWrite(MirrorModule.transaction, () => _remote.update(params),
        (markPending) => _local.update(params, markPending: markPending),
        afterRemoteWrite: _backfillWritten);
  }

  @override
  Future<Either<Failure, void>> delete(String id) async {
    // F77(ADR-7):登录在线删除结清交易被拒 —— 路由判定在线时先查回看
    // 端口,是结清交易就直接拒绝,不碰远端也不碰本机(走不到 FR-1b 降级
    // 那一步;判定离线时本来就走本机)。端口为空(替身仓库)不查。
    if (_tracker.resolveDataRoute() == DataRoute.boundRemote &&
        settlementLookup != null) {
      // F77 整体评审修复:回看这一问本身也会抛(两笔债务指向同一结清
      // 交易 id 时 getSingleOrNull 的 StateError、数据库级故障等),与
      // 方法其余路径同一口径经 _guard 包住 —— 抛错按删除失败返回 Left
      // (Failure 原样透传,其它异常 UnexpectedFailure + 英文日志),不碰
      // 远端也不碰本机;绝不能当成「不是结清交易」放行,查不到就放行会
      // 在不确定的情况下删掉服务端的交易而本机的结清没有撤销。
      final answer =
          await _guard(() => settlementLookup!.settlementLinkFor(id));
      if (answer.isLeft()) {
        // Left 时 map 恒等,只是把右侧类型收窄到 void 后原样返回。
        return answer.map((_) {});
      }
      if (answer.getOrElse(() => null) != null) {
        return const Left(ServerFailure('登录在线模式下暂不支持撤销提前结清'));
      }
    }
    if (await _isPendingInBoundOnline(id)) {
      return _guard(() => _local.delete(id, writeTombstone: true));
    }
    return _routedWrite(MirrorModule.transaction, () => _remote.delete(id),
        (markPending) => _local.delete(id, writeTombstone: markPending),
        afterRemoteWrite: (_) => _backfillDeleted(id));
  }

  /// F81(ADR-4):绑定在线下,本机这一行若还是待上传(离线时记下、还没上
  /// 行),改动与删除留在本机——发给远端会被当成改、删一笔远端不存在的
  /// 交易。与绑定离线同一条路:行保持待上传,删除照旧写墓碑。
  Future<bool> _isPendingInBoundOnline(String id) async {
    if (_tracker.resolveDataRoute() != DataRoute.boundRemote) return false;
    // 问不出本机有没有这一行时,按原来的路走。
    final pending = await _guard(() => _local.isPending(id));
    return pending.fold((_) => false, (isPending) => isPending);
  }

  /// F81(ADR-14):远端写成功之后,把服务端返回的那一笔回填进本机镜像。
  Future<void> _backfillWritten(Transaction written) async =>
      _mirror?.applyRemoteTransactionWrite(written: written);

  Future<void> _backfillDeleted(String id) async =>
      _mirror?.applyRemoteTransactionWrite(deletedId: id);

  /// 反馈⑦(表单历史填写票):描述建议恒读本地 drift —— 无对应服务端 RPC,
  /// 且 bound 在线时远端写成功后 [BoundMirror.refreshModule] 已同步本地镜像
  /// (guest/boundOffline 本地即真相),故不走 [_useLocalDs] 三态路由;
  /// 建议只是输入辅助,读陈旧一拍可接受。失败经 [_guard] 转 Left(调用方
  /// 静默降级为空建议)。
  @override
  Future<Either<Failure, List<String>>> recentDescriptions({int limit = 8}) =>
      _guard(() => _local.recentDescriptions(limit: limit));

  @override
  Future<Either<Failure, MonthlySummary>> summary(
    int year,
    int month, {
    String? accountId,
    SummaryScope scope = SummaryScope.month,
    int? day,
    String? tagId,
  }) =>
      // tagId 仅透传本地聚合分支(F8 FR-4):junction 联表本地私有且
      // TransactionSummary proto 尚无标签维度,远端分支不传 —— 与 F7
      // category/searchText 客户端侧过滤同口径。
      _guard(() => _useLocalDs
          ? _local.summary(year, month,
              accountId: accountId, scope: scope, day: day, tagId: tagId)
          : _remote.summary(year, month,
              accountId: accountId, scope: scope, day: day));

  /// Maps thrown GrpcError / exceptions to [Failure], wrapping the op in
  /// Either. Mirrors [AccountRepositoryImpl._guard].
  ///
  /// Logs every exception with the runtime type + message so a crash that the
  /// static DI/proto wiring can't surface shows up in the console as
  /// `[TXN] _guard(...)`. This was added during the post-4643811 investigation:
  /// DI was confirmed correct but users still reported list/detail crashes, so
  /// the actual exception needed to be observable at runtime.
  /// Bound-state mirror hook (R6 H): after a SUCCESSFUL REMOTE
  /// write, refresh this module's local mirror (fire-and-forget).
  /// F81(ADR-14):先等 [afterRemoteWrite]——把这一次写的结果回填进本机
  /// 镜像,只动这一行、不重建整表,未上行的本地行不会被抹掉——再触发
  /// 不等待的重建。
  Future<Either<Failure, T>> _mirrored<T>(MirrorModule m,
      Future<Either<Failure, T>> Function() body,
      [_AfterRemoteWrite<T>? afterRemoteWrite]) async {
    final r = await body();
    if (r.isRight() && !_useLocalDs && _mirror != null) {
      if (afterRemoteWrite != null) {
        await afterRemoteWrite(r.toIterable().single);
      }
      unawaited(_mirror.refreshModule(m));
    }
    return r;
  }

  /// F10 FR-1/FR-1b:三态写路由 + 远端失败降级(8 repo 统一模式)。
  /// - guestLocal / boundOfflineLocal:直接本地写(`_mirrored` 的刷新条件
  ///   `!_useLocalDs` 不成立,不触发镜像,与 R6 guest 语义一致);
  /// - boundRemote:先远端,Right 直返并触发模块镜像刷新(与 R6 在线路径
  ///   逐位一致);NetworkFailure(grpc unavailable / 断网)→ 降级本地写
  ///   落库(FR-1b 双保险:connectivity 误报在线的兜底),降级成功**不**
  ///   触发镜像刷新 —— delete-all+rebuild 的镜像重建会抹掉未上行的本地行;
  /// - 其他失败(校验 / 权限 / 服务端错误)不降级,原样 Left 上抛。
  ///
  /// [afterRemoteWrite](F81)只在远端写成功的那条路上生效。
  Future<Either<Failure, T>> _routedWrite<T>(MirrorModule m,
      Future<T> Function() remote,
      Future<T> Function(bool markPending) local,
      {_AfterRemoteWrite<T>? afterRemoteWrite}) async {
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
          () => _mirrored(m, () => _guard(remote), afterRemoteWrite),
          () => _guard(() => local(true)),
        );
    }
  }

  Future<Either<Failure, T>> _guard<T>(Future<T> Function() op) async {
    try {
      return Right(await op());
    } on GrpcError catch (e, st) {
      debugPrint('[TXN] _guard GrpcError: code=${e.code} '
          'name=${e.codeName} msg=${e.message}');
      developer.log('[TXN] _guard GrpcError', name: 'txn.repo',
          error: e, stackTrace: st);
      return Left(_mapGrpcError(e));
    } on Failure catch (f) {
      // Local data source failures pass through untouched.
      return Left(f);
    } catch (e, st) {
      debugPrint('[TXN] _guard ${e.runtimeType}: $e');
      developer.log('[TXN] _guard ${e.runtimeType}', name: 'txn.repo',
          error: e, stackTrace: st);
      return Left(UnexpectedFailure(e.toString()));
    }
  }

  Failure _mapGrpcError(GrpcError e) {
    switch (e.code) {
      case StatusCode.unauthenticated:
        return AuthFailure(e.message ?? '凭证无效');
      case StatusCode.unavailable:
        return NetworkFailure(e.message ?? '无法连接服务器');
      case StatusCode.invalidArgument:
        return ValidationFailure(e.message ?? '参数错误');
      case StatusCode.failedPrecondition:
        return ServerFailure(e.message?.isNotEmpty == true ? e.message! : '操作无法完成');
      default:
        return ServerFailure(e.message ?? e.codeName);
    }
  }
}
