// F81 镜像重建保留标签关联(spec FR-2;design ADR-15):标签关联只存本机、
// 不在备份契约里;此前交易或标签模块每重建一次,已同步交易的关联就被级联
// 删光(登录一次、远端写一次就全没)。重建改成三步:删表之前读出本机全部
// 的关联 → 删表、重建 → 交易与标签都还在的写回。三步在同一个数据库事务里。
import 'package:dartz/dartz.dart' show Right;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:yucai_client/binding/data/bound_mirror.dart';
import 'package:yucai_client/core/localdb/app_database.dart' as db
    hide Account, Holding, Security, Transaction;
import 'package:yucai_client/core/localdb/sync_state.dart';
import 'package:yucai_client/tag/domain/entities/tag_entity.dart';

import 'bound_mirror_test_support.dart';

void main() {
  late db.AppDatabase database;
  late MockTxnRepo txns;

  setUp(() {
    database = newMemoryDb();
    txns = registerMirrorRepos();
  });

  tearDown(() => closeMirrorDb(database));

  group('交易模块重建保留标签关联(F81 / FR-2)', () {
    test('已同步交易的标签关联,重建之后还在', () async {
      await seedTxn(database, 't1');
      await seedTag(database, 'trip');
      await linkTag(database, 't1', 'trip');
      when(() => txns.listFromServer(any()))
          .thenAnswer((_) async => pageOf([serverTxn('t1')]));

      await BoundMirror(database).refreshModule(MirrorModule.transaction);

      // 重建确实发生过(头行是服务端的版本)。
      final head = await database.transactionDao.getTransactionById('t1');
      expect(head!.description, 'from-server');
      expect(await database.tagDao.transactionIdsForTag('trip'), {'t1'});
      expect(await database.tagDao.watchTagIdsForTransaction('t1').first,
          ['trip']);
    });

    test('服务端已经没有的交易,它的行与关联都没了', () async {
      await seedTxn(database, 't1');
      await seedTxn(database, 't2');
      await seedTag(database, 'trip');
      await linkTag(database, 't1', 'trip');
      await linkTag(database, 't2', 'trip');
      when(() => txns.listFromServer(any()))
          .thenAnswer((_) async => pageOf([serverTxn('t1')])); // 页里没有 t2

      await BoundMirror(database).refreshModule(MirrorModule.transaction);

      expect(await database.transactionDao.getTransactionById('t2'), isNull);
      expect(await database.tagDao.transactionIdsForTag('trip'), {'t1'});
    });

    test('待上传的交易:行与关联都不动', () async {
      await seedTxn(database, 't1', state: SyncState.pending);
      await seedTag(database, 'trip');
      await linkTag(database, 't1', 'trip');
      // 服务端的页里带着同一 id 的旧镜像——不能覆盖待上传的行。
      when(() => txns.listFromServer(any()))
          .thenAnswer((_) async => pageOf([serverTxn('t1')]));

      await BoundMirror(database).refreshModule(MirrorModule.transaction);

      final head = await database.transactionDao.getTransactionById('t1');
      expect(head!.syncState, SyncState.pending);
      expect(head.description, 'd-t1');
      expect(
        await database.transactionDao.watchEntriesByTransaction('t1').first,
        hasLength(2),
      );
      expect(await database.tagDao.transactionIdsForTag('trip'), {'t1'});
    });

    test('重建中途出错:整体回滚,关联原样还在', () async {
      await seedTxn(database, 't1');
      await seedTxn(database, 't2');
      await seedTag(database, 'trip');
      await linkTag(database, 't1', 'trip');
      await linkTag(database, 't2', 'trip');
      // 页里有两笔同 id 的交易:第二笔插入时主键冲突。
      when(() => txns.listFromServer(any()))
          .thenAnswer((_) async => pageOf([serverTxn('t1'), serverTxn('t1')]));
      final before = await snapshotTxns(database);

      await BoundMirror(database).refreshModule(MirrorModule.transaction);

      expect(await snapshotTxns(database), before);
    });
  });

  group('标签模块重建保留标签关联(F81 / FR-2)', () {
    test('重建之后关联还在;服务端已经没有的标签,它的关联不写回', () async {
      await seedTxn(database, 't1');
      await seedTag(database, 'trip');
      await seedTag(database, 'old-tag');
      await seedTag(database, 'offline-tag', state: SyncState.pending);
      await linkTag(database, 't1', 'trip');
      await linkTag(database, 't1', 'old-tag');
      await linkTag(database, 't1', 'offline-tag');
      when(() => tagRepo().list()).thenAnswer((_) async => const Right([
            Tag(id: 'trip', name: '出差', color: '#112233', version: 3),
          ]));

      await BoundMirror(database).refreshModule(MirrorModule.tag);

      // 重建确实发生过;服务端没有的标签被清掉;待上传的标签保留。
      expect((await database.tagDao.getTagById('trip'))!.name, '出差');
      expect(await database.tagDao.getTagById('old-tag'), isNull);
      expect(
        (await database.tagDao.getTagById('offline-tag'))!.syncState,
        SyncState.pending,
      );
      expect(await database.tagDao.watchTagIdsForTransaction('t1').first,
          unorderedEquals(['trip', 'offline-tag']));
    });
  });

  group('写回忽略冲突(F81 / FR-2)', () {
    test('关联已经在时不报错、不多出一行;空集合时不做任何事', () async {
      await seedTxn(database, 't1');
      await seedTag(database, 'trip');
      await linkTag(database, 't1', 'trip');

      await database.tagDao.insertTransactionTagsIgnoringConflicts([
        db.TransactionTagsCompanion.insert(transactionId: 't1', tagId: 'trip'),
      ]);
      await database.tagDao
          .insertTransactionTagsIgnoringConflicts(const []);

      expect(await database.tagDao.getAllTransactionTags(), hasLength(1));
    });
  });
}
