// F81 绑定在线下挂、摘标签时,本机的关联表也要写(spec FR-2;整功能评审
// B-Sp-1)。标签关联只存本机:交易记录页的标签筛选、标签页的入口读本机的关联
// 表。绑定在线下挂、摘标签此前只写服务端——服务端有自己的关联表,但那份关联
// 不下行到本机——在线挂的标签因此筛不到。现在远端写成功之后把本机的那一份
// 也写上;本机缺行(交易或标签还没进镜像)时只记一条英文日志,写操作照常成功。
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grpc/grpc.dart';
import 'package:mocktail/mocktail.dart';

import 'package:yucai_client/core/localdb/app_database.dart' hide Tag;
import 'package:yucai_client/core/session_mode/session_mode_tracker.dart';
import 'package:yucai_client/tag/data/tag_remote_ds.dart';
import 'package:yucai_client/tag/data/tag_repository_impl.dart';
import 'package:yucai_client/tag/domain/entities/tag_entity.dart';

class _MockRemote extends Mock implements TagRemoteDataSource {}

void main() {
  late _MockRemote remote;
  late AppDatabase database;
  late SessionModeTracker tracker;
  late TagLocalDataSource local;
  late TagRepositoryImpl repo;

  setUp(() {
    remote = _MockRemote();
    database = AppDatabase(NativeDatabase.memory());
    local = TagLocalDataSource(database);
    tracker = SessionModeTracker();
    repo = TagRepositoryImpl(remote, local, tracker);
  });

  tearDown(() => database.close());

  /// 本机一笔已同步的交易头行(关联表的外键要它),与一个本机标签。
  Future<Tag> seed(String txnId) async {
    final at = DateTime.utc(2026, 9, 4);
    await database.transactionDao.insertTransaction(TransactionsCompanion.insert(
      id: txnId,
      transactionDate: at,
      description: 'd-$txnId',
      version: 1,
      createdAt: at,
      updatedAt: at,
    ));
    return local.create(name: '出差', color: '#112233');
  }

  /// 测试期间 debugPrint 的输出。
  List<String> captureLog() {
    final logged = <String>[];
    final original = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) => logged.add(message ?? '');
    addTearDown(() => debugPrint = original);
    return logged;
  }

  test('绑定在线:挂标签,远端成功之后本机的关联也在', () async {
    final tag = await seed('t1');
    tracker.isGuest = false;
    when(() => remote.addTagToTransaction(tagId: tag.id, transactionId: 't1'))
        .thenAnswer((_) async {});

    final result =
        await repo.addTagToTransaction(tagId: tag.id, transactionId: 't1');

    expect(result.isRight(), isTrue);
    verify(() => remote.addTagToTransaction(tagId: tag.id, transactionId: 't1'))
        .called(1);
    expect(await database.tagDao.transactionIdsForTag(tag.id), {'t1'});
  });

  test('绑定在线:摘标签,远端成功之后本机的关联也没了', () async {
    final tag = await seed('t1');
    await local.addTagToTransaction(tagId: tag.id, transactionId: 't1');
    tracker.isGuest = false;
    when(() =>
            remote.removeTagFromTransaction(
                tagId: tag.id, transactionId: 't1'))
        .thenAnswer((_) async {});

    final result = await repo.removeTagFromTransaction(
        tagId: tag.id, transactionId: 't1');

    expect(result.isRight(), isTrue);
    expect(await database.tagDao.transactionIdsForTag(tag.id), isEmpty);
  });

  test('绑定在线:远端没成功,本机不写关联', () async {
    final tag = await seed('t1');
    tracker.isGuest = false;
    when(() => remote.addTagToTransaction(tagId: tag.id, transactionId: 't1'))
        .thenThrow(const GrpcError.invalidArgument('no such transaction'));

    final result =
        await repo.addTagToTransaction(tagId: tag.id, transactionId: 't1');

    expect(result.isLeft(), isTrue);
    expect(await database.tagDao.transactionIdsForTag(tag.id), isEmpty);
  });

  test('绑定在线:网络错误降级本机,关联照旧写在本机(待上传那一路)', () async {
    final tag = await seed('t1');
    tracker.isGuest = false;
    when(() => remote.addTagToTransaction(tagId: tag.id, transactionId: 't1'))
        .thenThrow(const GrpcError.unavailable('down'));

    final result =
        await repo.addTagToTransaction(tagId: tag.id, transactionId: 't1');

    expect(result.isRight(), isTrue);
    expect(await database.tagDao.transactionIdsForTag(tag.id), {'t1'});
  });

  test('绑定在线:本机还没有这笔交易(回填没成),挂标签照常成功,只记一条英文日志',
      () async {
    final tag = await seed('t1');
    final logged = captureLog();
    tracker.isGuest = false;
    when(() =>
            remote.addTagToTransaction(
                tagId: tag.id, transactionId: 'not-in-mirror'))
        .thenAnswer((_) async {});

    final result = await repo.addTagToTransaction(
        tagId: tag.id, transactionId: 'not-in-mirror');

    expect(result.isRight(), isTrue);
    expect(await database.tagDao.transactionIdsForTag(tag.id), isEmpty);
    final lines = logged.where((l) => l.startsWith('[tag] ')).toList();
    expect(lines, isNotEmpty);
    expect(lines.every((l) => RegExp(r'^[\x00-\x7F]+$').hasMatch(l)), isTrue,
        reason: '日志是英文');
  });

  test('游客:只写本机,远端零调用', () async {
    final tag = await seed('t1');

    final result =
        await repo.addTagToTransaction(tagId: tag.id, transactionId: 't1');

    expect(result.isRight(), isTrue);
    verifyNoMoreInteractions(remote);
    expect(await database.tagDao.transactionIdsForTag(tag.id), {'t1'});
  });
}
