// F89 FR-6「版本过期」的绑定在线一半:服务端乐观锁冲突(codes.Aborted)
// 要映成与本机校验同一句「数据已过期，请刷新后重试」—— 以前兜成服务端
// 英文原话端给用户。
import 'package:dartz/dartz.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grpc/grpc.dart';
import 'package:mocktail/mocktail.dart';

import 'package:yucai_client/core/error/failures.dart';
import 'package:yucai_client/core/session_mode/session_mode_tracker.dart';
import 'package:yucai_client/goal/data/goal_local_ds.dart';
import 'package:yucai_client/goal/data/goal_remote_ds.dart';
import 'package:yucai_client/goal/data/goal_repository_impl.dart';
import 'package:yucai_client/goal/domain/entities/goal_entity.dart';

class _MockRemote extends Mock implements GoalRemoteDataSource {}
class _MockLocal extends Mock implements GoalLocalDataSource {}

void main() {
  setUpAll(() => registerFallbackValue(GoalType.savings));

  GoalRepositoryImpl boundRemoteRepo(_MockRemote remote, [_MockLocal? local]) =>
      GoalRepositoryImpl(
        remote,
        local ?? _MockLocal(),
        SessionModeTracker()..isGuest = false,
      );

  Future<Either<Failure, GoalView>> updateOnce(GoalRepositoryImpl repo) =>
      repo.updateGoal(
        id: 'g1',
        name: '新目标',
        targetAmountCents: 8000000,
        deadline: '2027-01-01',
        linkedAccountIds: const ['sav-1'],
        linkedDebtIds: const [],
        notes: '年底',
        version: 3,
      );

  Failure? failureOf(Either<Failure, GoalView> result) =>
      result.fold<Failure?>((f) => f, (_) => null);

  void stubUpdate(_MockRemote remote, GrpcError error) {
    when(() => remote.updateGoal(
          id: any(named: 'id'),
          name: any(named: 'name'),
          targetAmountCents: any(named: 'targetAmountCents'),
          deadline: any(named: 'deadline'),
          linkedAccountIds: any(named: 'linkedAccountIds'),
          linkedDebtIds: any(named: 'linkedDebtIds'),
          notes: any(named: 'notes'),
          version: any(named: 'version'),
        )).thenThrow(error);
  }

  test('绑定在线:服务端拒绝(aborted,乐观锁冲突)→ 提示数据已过期(F89 FR-6)',
      () async {
    final remote = _MockRemote();
    stubUpdate(
      remote,
      const GrpcError.aborted('optimistic lock conflict: expected version 3, got 4'),
    );

    final result = await updateOnce(boundRemoteRepo(remote));

    final failure = failureOf(result);
    expect(failure, isA<ServerFailure>());
    expect(failure!.displayMessage, '数据已过期，请刷新后重试');
  });

  test('绑定在线:网络不通仍降级到本地落库(F10 的降级判定不受影响)', () async {
    final remote = _MockRemote();
    final local = _MockLocal();
    stubUpdate(remote, const GrpcError.unavailable('down'));
    const fallenBack = GoalView(
      id: 'g1',
      name: '新目标',
      type: GoalType.savings,
      targetAmountCents: 8000000,
    );
    when(() => local.updateGoal(
          id: any(named: 'id'),
          name: any(named: 'name'),
          targetAmountCents: any(named: 'targetAmountCents'),
          deadline: any(named: 'deadline'),
          linkedAccountIds: any(named: 'linkedAccountIds'),
          linkedDebtIds: any(named: 'linkedDebtIds'),
          notes: any(named: 'notes'),
          version: any(named: 'version'),
          markPending: any(named: 'markPending'),
        )).thenAnswer((_) async => fallenBack);

    final result = await updateOnce(boundRemoteRepo(remote, local));

    expect(result.fold((_) => null, (g) => g), same(fallenBack));
  });

  test('绑定在线:别的 gRPC 错误原样进 ServerFailure,不改文案', () async {
    final remote = _MockRemote();
    stubUpdate(remote, const GrpcError.internal('boom'));

    final failure = failureOf(await updateOnce(boundRemoteRepo(remote)));

    expect(failure, isA<ServerFailure>());
    expect(failure!.displayMessage, 'boom');
  });
}
