// F81 镜像重建保留标签关联(spec FR-2;design ADR-15):标签关联只存本机、
// 不在备份契约里;此前交易或标签模块每重建一次,已同步交易的关联就被级联
// 删光(登录一次、远端写一次就全没)。重建改成三步:删表之前读出本机全部
// 的关联 → 删表、重建 → 交易与标签都还在的写回。三步在同一个数据库事务里。
import 'dart:async';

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

  group('重建撞上上传:请求发出时待上传的行不删(F81 / FR-2)', () {
    // 请求在途的那一会儿,待上传的行可能刚好上传成功、被标成已同步;这一次
    // 的页却是上传之前的快照。只看「此刻是不是待上传」来决定删不删,刚上传
    // 的行会被删掉,写回时交易已经不在,它的标签关联也就回不来(整功能评审
    // B-Sp-3)。
    Future<void> waitFor(bool Function() condition) async {
      for (var i = 0; !condition() && i < 200; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(condition(), isTrue, reason: '在途的请求已经发出');
    }

    test('交易模块:请求在途时这一笔上传成功,重建不删它,关联也在', () async {
      await seedTxn(database, 'p1', state: SyncState.pending);
      await seedTag(database, 'trip');
      await linkTag(database, 'p1', 'trip');
      final gate = Completer<void>();
      var requested = false;
      when(() => txns.listFromServer(any())).thenAnswer((_) async {
        requested = true;
        await gate.future;
        return pageOf(const []); // 上传之前的快照:页里没有这一笔
      });
      final m = BoundMirror(database);
      final rebuilding = m.refreshModule(MirrorModule.transaction);
      await waitFor(() => requested);

      // 上传成功:行标成已同步;协调器随后的刷新撞上在途的重建,立刻返回。
      await database.transactionDao.markTransactionsSynced({'p1': 1});
      await m.refreshModule(MirrorModule.transaction);

      gate.complete();
      await rebuilding;

      final head = await database.transactionDao.getTransactionById('p1');
      expect(head, isNotNull, reason: '刚上传的行不能被旧快照的重建删掉');
      expect(head!.description, 'd-p1', reason: '带着本机内容留着');
      expect(await database.tagDao.transactionIdsForTag('trip'), {'p1'});
    });

    test('交易模块:下一次重建再把它换成服务端的那一笔', () async {
      await seedTxn(database, 'p1', state: SyncState.pending);
      await seedTag(database, 'trip');
      await linkTag(database, 'p1', 'trip');
      final gate = Completer<void>();
      var requested = false;
      when(() => txns.listFromServer(any())).thenAnswer((_) async {
        if (requested) return pageOf([serverTxn('p1')]);
        requested = true;
        await gate.future;
        return pageOf(const []);
      });
      final m = BoundMirror(database);
      final rebuilding = m.refreshModule(MirrorModule.transaction);
      await waitFor(() => requested);
      await database.transactionDao.markTransactionsSynced({'p1': 1});
      gate.complete();
      await rebuilding;

      await m.refreshModule(MirrorModule.transaction);

      final p1 = await database.transactionDao.getTransactionById('p1');
      expect(p1!.description, 'from-server');
      expect(await database.tagDao.transactionIdsForTag('trip'), {'p1'});
    });

    test('标签模块:请求在途时这个标签上传成功,重建不删它,关联也在', () async {
      await seedTxn(database, 't1');
      await seedTag(database, 'offline-tag', state: SyncState.pending);
      await linkTag(database, 't1', 'offline-tag');
      final gate = Completer<void>();
      var requested = false;
      when(() => tagRepo().list()).thenAnswer((_) async {
        requested = true;
        await gate.future;
        return const Right([]); // 上传之前的快照:页里没有这个标签
      });
      final m = BoundMirror(database);
      final rebuilding = m.refreshModule(MirrorModule.tag);
      await waitFor(() => requested);

      await database.tagDao.markTagsSynced({'offline-tag': 1});
      await m.refreshModule(MirrorModule.tag);

      gate.complete();
      await rebuilding;

      expect(await database.tagDao.getTagById('offline-tag'), isNotNull,
          reason: '刚上传的标签不能被旧快照的重建删掉');
      expect(await database.tagDao.watchTagIdsForTransaction('t1').first,
          ['offline-tag']);
    });
  });

  group('读出、重建、写回在同一个事务里(F81 / FR-2)', () {
    // 只在「重建」那一步制造失败,钉不住「写回在事务里」:把写回挪到事务
    // 之外,那一步失败时写回根本执行不到,库里照样不变。这里让「写回」这一步
    // 本身出错——它要是在事务里,整次重建跟着回滚(整功能评审 B-Sp-4)。
    Future<void> failLinkWriteBack() => database.customStatement(
        "CREATE TRIGGER fail_link_write_back BEFORE INSERT ON transaction_tags "
        "WHEN NEW.tag_id = 'trip' BEGIN SELECT RAISE(ABORT, 'write back fails'); END");

    Future<List<Object?>> snapshotAll() async => [
          ...await snapshotTxns(database),
          await database.tagDao.watchAllTags().first,
        ];

    test('交易模块:写回出错,整次重建回滚,行与关联原样还在', () async {
      await seedTxn(database, 't1');
      await seedTag(database, 'trip');
      await linkTag(database, 't1', 'trip');
      await failLinkWriteBack();
      when(() => txns.listFromServer(any()))
          .thenAnswer((_) async => pageOf([serverTxn('t1')]));
      final before = await snapshotAll();

      await BoundMirror(database).refreshModule(MirrorModule.transaction);

      expect(await snapshotAll(), before);
    });

    test('标签模块:重建中途出错,整体回滚', () async {
      await seedTxn(database, 't1');
      await seedTag(database, 'trip');
      await linkTag(database, 't1', 'trip');
      // 页里有两个同 id 的标签:第二个插入时主键冲突。
      when(() => tagRepo().list()).thenAnswer((_) async => const Right([
            Tag(id: 'trip', name: '出差', color: '#112233', version: 3),
            Tag(id: 'trip', name: '出差', color: '#112233', version: 3),
          ]));
      final before = await snapshotAll();

      await BoundMirror(database).refreshModule(MirrorModule.tag);

      expect(await snapshotAll(), before);
    });

    test('标签模块:写回出错,整次重建回滚', () async {
      await seedTxn(database, 't1');
      await seedTag(database, 'trip');
      await linkTag(database, 't1', 'trip');
      await failLinkWriteBack();
      when(() => tagRepo().list()).thenAnswer((_) async => const Right([
            Tag(id: 'trip', name: '出差', color: '#112233', version: 3),
          ]));
      final before = await snapshotAll();

      await BoundMirror(database).refreshModule(MirrorModule.tag);

      expect(await snapshotAll(), before);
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
