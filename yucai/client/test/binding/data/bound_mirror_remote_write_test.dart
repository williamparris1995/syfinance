// F81 镜像应用一次远端写的结果;间接写之后刷新交易(spec FR-2;design
// ADR-14、ADR-16 与 L6):绑定在线时远端写成功后,把服务端返回的那一笔回填
// 进本机镜像——只动这一行、不重建整表,未上行的本地行因此不会被抹掉。
// 债务、持仓、模板的写会间接产生交易,写完之后等在途的重建结束、再重建
// 一次交易模块。
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:yucai_client/binding/data/bound_mirror.dart';
import 'package:yucai_client/core/localdb/app_database.dart' as db
    hide Account, Holding, Security, Transaction;
import 'package:yucai_client/core/localdb/sync_state.dart';
import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';

import 'bound_mirror_test_support.dart';

void main() {
  late db.AppDatabase database;
  late MockTxnRepo txns;

  setUp(() {
    database = newMemoryDb();
    txns = registerMirrorRepos();
  });

  tearDown(() => closeMirrorDb(database));

  BoundMirror mirror() => BoundMirror(database);

  /// 某一笔交易的分录 id,按读出的顺序。
  Future<List<String>> entryIdsOf(String txnId) async => (await database
          .transactionDao
          .watchEntriesByTransaction(txnId)
          .first)
      .map((e) => e.id)
      .toList();

  group('回填一次远端写的结果(F81 / FR-2)', () {
    test('回填创建:本机没有这一行 → 插入头行与分录,同步状态是已同步', () async {
      await mirror().applyRemoteTransactionWrite(written: serverTxn('t1'));

      final head = await database.transactionDao.getTransactionById('t1');
      expect(head!.syncState, SyncState.synced);
      expect(head.description, 'from-server');
      expect(head.version, 2);
      expect(await entryIdsOf('t1'), unorderedEquals(['s-t1-out', 's-t1-in']));
    });

    test('回填修改:头行更新、分录整体替换,标签关联还在', () async {
      await seedTxn(database, 't1');
      await seedTag(database, 'trip');
      await linkTag(database, 't1', 'trip');

      await mirror().applyRemoteTransactionWrite(written: serverTxn('t1'));

      final head = await database.transactionDao.getTransactionById('t1');
      expect(head!.description, 'from-server');
      expect(head.version, 2);
      expect(await entryIdsOf('t1'), unorderedEquals(['s-t1-out', 's-t1-in']));
      expect(await database.tagDao.transactionIdsForTag('trip'), {'t1'});
    });

    test('本机这一行是待上传:不覆盖', () async {
      await seedTxn(database, 't1', state: SyncState.pending);

      await mirror().applyRemoteTransactionWrite(written: serverTxn('t1'));

      final head = await database.transactionDao.getTransactionById('t1');
      expect(head!.syncState, SyncState.pending);
      expect(head.description, 'd-t1');
      expect(head.version, 1);
      expect(await entryIdsOf('t1'), unorderedEquals(['e-t1-out', 'e-t1-in']));
    });

    test('回填删除:硬删,分录与关联随之删除,不写墓碑', () async {
      await seedTxn(database, 't1');
      await seedTag(database, 'trip');
      await linkTag(database, 't1', 'trip');

      await mirror().applyRemoteTransactionWrite(deletedId: 't1');

      expect(await database.transactionDao.getTransactionById('t1'), isNull);
      expect(await entryIdsOf('t1'), isEmpty);
      expect(await database.tagDao.transactionIdsForTag('trip'), isEmpty);
      expect(await database.syncTombstoneDao.getAllTombstones(), isEmpty);
    });

    test('回填只动目标行:库里其余交易的头行、分录与关联逐位不变', () async {
      await seedTxn(database, 't0');
      await seedTxn(database, 't1');
      await seedTxn(database, 'offline-1', state: SyncState.pending);
      await seedTag(database, 'trip');
      await linkTag(database, 't0', 'trip');
      await linkTag(database, 'offline-1', 'trip');
      // 目标行以外的头行、分录、关联。
      Future<List<Object?>> others() async => [
            (await database.transactionDao.getAllTransactions())
                .where((t) => t.id != 't1')
                .toList(),
            (await database.transactionDao.getAllEntries())
                .where((e) => e.transactionId != 't1')
                .toList(),
            await database.tagDao.getAllTransactionTags(),
          ];
      final before = await others();

      await mirror().applyRemoteTransactionWrite(written: serverTxn('t1'));

      expect(await others(), before);
    });

    test('回填出错时记的那一行日志是英文,不带出语句参数里的用户内容', () async {
      final logged = <String>[];
      final original = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) => logged.add(message ?? '');
      addTearDown(() => debugPrint = original);
      await seedTxn(database, 't0');
      // 另一笔交易占着一条同名分录:回填插入分录时主键冲突。数据库异常的文字
      // 会带着出错那一条语句和它的绑定参数——备注是用户填的内容。
      await database.transactionDao.insertEntry(
          db.TransactionEntriesCompanion.insert(
        id: 's-t1-out',
        transactionId: 't0',
        accountId: 'acc',
        chartOfAccountCode: '',
        debitCents: 1,
        creditCents: 0,
        note: '',
      ));
      final written = Transaction(
        id: 't1',
        transactionDate: seedTime,
        description: '午饭',
        version: 2,
        entries: [
          const TransactionEntry(
              id: 's-t1-out', accountId: 'acc',
              debitCents: 100, creditCents: 0, note: '食堂'),
          const TransactionEntry(
              id: 's-t1-in', accountId: 'acc',
              debitCents: 0, creditCents: 100),
        ],
      );

      await mirror().applyRemoteTransactionWrite(written: written);

      final line = logged.singleWhere((l) =>
          l.startsWith('[mirror] apply remote transaction write failed'));
      expect(line, matches(r'^[\x00-\x7F]+$'), reason: '日志串里只有英文');
    });

    test('回填时出错:不向调用方抛出', () async {
      await seedTxn(database, 't1');
      await seedTxn(database, 't0');
      // 另一笔交易占着一条同名分录:回填插入分录时主键冲突。
      await database.transactionDao.insertEntry(
          db.TransactionEntriesCompanion.insert(
        id: 's-t1-out',
        transactionId: 't0',
        accountId: 'acc',
        chartOfAccountCode: '',
        debitCents: 1,
        creditCents: 0,
        note: '',
      ));

      await mirror().applyRemoteTransactionWrite(written: serverTxn('t1'));

      // 整体回滚:目标行的头行与分录都没变。
      final head = await database.transactionDao.getTransactionById('t1');
      expect(head!.description, 'd-t1');
      expect(head.version, 1);
      expect(await entryIdsOf('t1'), unorderedEquals(['e-t1-out', 'e-t1-in']));
    });
  });

  group('与在途的重建的先后(F81 / FR-2)', () {
    test('重建进行中:回填等它结束之后再写入', () async {
      final gate = Completer<void>();
      when(() => txns.listFromServer(any())).thenAnswer((_) async {
        // 在途重建的快照里没有这一笔。
        await gate.future;
        return pageOf(const []);
      });
      final m = mirror();
      final rebuilding = m.refreshModule(MirrorModule.transaction);

      final applying =
          m.applyRemoteTransactionWrite(written: serverTxn('t1'));
      await Future<void>.delayed(Duration.zero);
      // 回填还在等:这一行还没写进去。
      expect(await database.transactionDao.getTransactionById('t1'), isNull);

      gate.complete();
      await rebuilding;
      await applying;

      // 回填若抢在重建完成之前写入,这一行会被重建删掉。
      expect(await database.transactionDao.getTransactionById('t1'), isNotNull);
    });

    test('间接写刷新:等在途的重建结束,再重建一次', () async {
      final events = <String>[];
      final gate = Completer<void>();
      var calls = 0;
      when(() => txns.listFromServer(any())).thenAnswer((_) async {
        calls++;
        if (calls == 1) {
          await gate.future;
          events.add('rebuild-1-done');
        } else {
          events.add('rebuild-2-requested');
        }
        return pageOf(const []);
      });
      final m = mirror();
      final rebuilding = m.refreshModule(MirrorModule.transaction);
      final refreshing = m.refreshTransactionsAfterIndirectWrite();
      await Future<void>.delayed(Duration.zero);
      expect(calls, 1, reason: '在途的重建没结束之前不发起第二次');

      gate.complete();
      await rebuilding;
      await refreshing;
      events.add('rebuild-2-done');

      expect(events,
          ['rebuild-1-done', 'rebuild-2-requested', 'rebuild-2-done']);
      expect(calls, 2);
    });
  });
}
