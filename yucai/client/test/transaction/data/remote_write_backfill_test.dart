// F81 远端写成功之后回填镜像(spec FR-2;design ADR-6 的 L6、ADR-14):绑定
// 在线时创建、修改、删除成功后,先等镜像把这一次写的结果落到本机(只动这
// 一行、不重建整表——未上行的本地行不会被抹掉),再照旧触发一次不等待的
// 模块重建。网络错误降级本机写的分支不回填;游客与绑定离线下不执行。
import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grpc/grpc.dart';
import 'package:mocktail/mocktail.dart';

import 'package:yucai_client/account/domain/value_objects.dart';
import 'package:yucai_client/binding/data/bound_mirror.dart';
import 'package:yucai_client/core/localdb/app_database.dart' as db
    hide Transaction, TransactionEntry;
import 'package:yucai_client/core/session_mode/session_mode_tracker.dart';
import 'package:yucai_client/transaction/data/balance_updater.dart';
import 'package:yucai_client/transaction/data/transaction_local_ds.dart';
import 'package:yucai_client/transaction/data/transaction_remote_ds.dart';
import 'package:yucai_client/transaction/data/transaction_repository_impl.dart';
import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_repository.dart';

import 'txn_ds_test_support.dart';

class _MockRemote extends Mock implements TransactionRemoteDataSource {}

class _MockMirror extends Mock implements BoundMirror {}

void main() {
  late _MockRemote remote;
  late db.AppDatabase database;
  late SessionModeTracker tracker;
  late _MockMirror mirror;
  late TransactionRepositoryImpl repo;

  final sampleDate = DateTime(2026, 9, 3);
  final remoteTxn = Transaction(
    id: 'remote-t1',
    transactionDate: sampleDate,
    description: '远端午餐',
    entries: const <TransactionEntry>[
      TransactionEntry(
          id: 're1', accountId: 'acc-food', debitCents: 5000, creditCents: 0),
      TransactionEntry(
          id: 're2', accountId: 'acc-cash', debitCents: 0, creditCents: 5000),
    ],
    version: 3,
  );

  RecordExpenseParams expenseParams() => RecordExpenseParams(
        transactionDate: sampleDate,
        description: '午餐',
        expenseAccountId: 'acc-food',
        assetAccountId: 'acc-cash',
        amountCents: 5000,
      );

  setUp(() async {
    remote = _MockRemote();
    database = db.AppDatabase(NativeDatabase.memory());
    tracker = SessionModeTracker()..isGuest = false;
    mirror = _MockMirror();
    repo = TransactionRepositoryImpl(
        remote, TransactionLocalDataSource(database, BalanceLocalUpdater(database)), tracker, mirror);
    registerFallbackValue(remoteTxn);
    registerFallbackValue(expenseParams());
    registerFallbackValue(const UpdateTransactionParams(
        id: '', version: 0, entries: <TransactionEntry>[]));
    registerFallbackValue(MirrorModule.transaction);
    // 游客与绑定离线下写的是本机,要有两个账户。
    await seedAccount(database.accountDao, 'food', AccountType.expense);
    await seedAccount(database.accountDao, 'cash', AccountType.asset);
  });

  tearDown(() => database.close());

  /// 做一次远端写,回填用闸门卡住:断言「重建要等回填结束」;返回事件顺序。
  Future<List<String>> writeAndRecord(Future<void> Function() write) async {
    final events = <String>[];
    final gate = Completer<void>();
    when(() => mirror.applyRemoteTransactionWrite(
            written: any(named: 'written'),
            deletedId: any(named: 'deletedId')))
        .thenAnswer((_) async {
      await gate.future;
      events.add('apply');
    });
    when(() => mirror.refreshModule(any()))
        .thenAnswer((_) async => events.add('refreshModule'));

    final pending = write();
    await Future<void>.delayed(Duration.zero);
    verifyNever(() => mirror.refreshModule(any()));
    gate.complete();
    await pending;
    return events;
  }

  void stubApply() {
    when(() => mirror.applyRemoteTransactionWrite(
            written: any(named: 'written'),
            deletedId: any(named: 'deletedId')))
        .thenAnswer((_) async {});
    when(() => mirror.refreshModule(any())).thenAnswer((_) async {});
  }

  group('远端写成功之后(F81 / FR-2)', () {
    test('创建:先等待回填(带上服务端返回的那一笔),再触发不等待的重建', () async {
      when(() => remote.recordExpense(any()))
          .thenAnswer((_) async => remoteTxn);

      final events = await writeAndRecord(
          () async => repo.recordExpense(expenseParams()));

      expect(events, ['apply', 'refreshModule']);
      verify(() => mirror.applyRemoteTransactionWrite(
          written: remoteTxn, deletedId: null)).called(1);
      verify(() => mirror.refreshModule(MirrorModule.transaction)).called(1);
    });

    test('修改:先等待回填,再触发不等待的重建', () async {
      when(() => remote.update(any())).thenAnswer((_) async => remoteTxn);

      final events = await writeAndRecord(() async => repo.update(
          UpdateTransactionParams(
              id: 'remote-t1', version: 3, entries: remoteTxn.entries)));

      expect(events, ['apply', 'refreshModule']);
      verify(() => mirror.applyRemoteTransactionWrite(
          written: remoteTxn, deletedId: null)).called(1);
    });

    test('删除:回填收到的是 id', () async {
      when(() => remote.delete('remote-t1')).thenAnswer((_) async {});
      stubApply();

      final result = await repo.delete('remote-t1');

      expect(result.isRight(), isTrue);
      verify(() => mirror.applyRemoteTransactionWrite(
          written: null, deletedId: 'remote-t1')).called(1);
      verify(() => mirror.refreshModule(MirrorModule.transaction)).called(1);
    });
  });

  group('不回填的时候(F81 / FR-2)', () {
    test('网络错误降级本机写:不回填,也不重建', () async {
      when(() => remote.recordExpense(any()))
          .thenThrow(const GrpcError.unavailable('down'));

      final result = await repo.recordExpense(expenseParams());

      expect(result.isRight(), isTrue);
      verifyNever(() => mirror.applyRemoteTransactionWrite(
          written: any(named: 'written'),
          deletedId: any(named: 'deletedId')));
      verifyNever(() => mirror.refreshModule(any()));
    });

    test('游客与绑定离线:不回填,也不重建', () async {
      for (final (label, isGuest, online) in const [
        ('游客', true, true),
        ('绑定离线', false, false),
      ]) {
        tracker
          ..isGuest = isGuest
          ..online = online;
        final result = await repo.recordExpense(expenseParams());
        expect(result.isRight(), isTrue, reason: label);
      }
      verifyZeroInteractions(remote);
      verifyNever(() => mirror.applyRemoteTransactionWrite(
          written: any(named: 'written'),
          deletedId: any(named: 'deletedId')));
      verifyNever(() => mirror.refreshModule(any()));
    });
  });
}
