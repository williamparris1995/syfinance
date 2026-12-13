// F81 镜像写进本机的交易,日期按记账日存(spec FR-1、FR-4;整功能评审发现
// A-Sp-1)。服务端的 transaction_date 是纯日期「YYYY-MM-DD」,TransactionMapper
// 把它解析成本地零点;镜像此前原样 .toUtc() 落库,在 UTC+8 上成了前一天的
// 16:00Z。本票的日历日直接读存储值的年月日,列表里每一笔就早一天——月初记的
// 那一笔落到上个月,缺省范围是「本月」,表现成「刚保存的那一笔不在列表里」。
//
// 别的镜像测试把 UTC 零点的实体直接交给 mirrorTransactionToRow,.toUtc() 成了
// 空操作,造出来的恰好是对的形态,所以此前发现不了;这里经真实的
// TransactionMapper 走一遍。只在时区偏移为正的机器上(用户的中国标准时间是)
// 这几条断言才分得出对错。
import 'package:fixnum/fixnum.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:yucai_client/binding/data/bound_mirror.dart';
import 'package:yucai_client/core/localdb/app_database.dart' as db
    hide Account, Holding, Security, Transaction;
import 'package:yucai_client/proto/transaction/v1/transaction.pb.dart' as pb;
import 'package:yucai_client/transaction/data/mappers/transaction_mapper.dart';
import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/domain/txn_calendar.dart';

import 'bound_mirror_test_support.dart';

/// 服务端返回的一笔交易,记账日 [date](`YYYY-MM-DD`),经真实的 mapper 解析。
Transaction serverTxnDated(String id, String date) =>
    const TransactionMapper().toDomain(pb.TransactionDTO()
      ..id = id
      ..transactionDate = date
      ..description = 'from-server'
      ..version = Int64(2)
      ..entries.addAll([
        pb.EntryDTO()
          ..id = 's-$id-out'
          ..accountId = 'acc'
          ..debitCents = Int64(100)
          ..creditCents = Int64(0),
        pb.EntryDTO()
          ..id = 's-$id-in'
          ..accountId = 'acc'
          ..debitCents = Int64(0)
          ..creditCents = Int64(100),
      ]));

void main() {
  late db.AppDatabase database;
  late MockTxnRepo txns;

  setUp(() {
    database = newMemoryDb();
    txns = registerMirrorRepos();
  });

  tearDown(() => closeMirrorDb(database));

  test('前提:服务端的纯日期经 mapper 解析出来是本地零点', () {
    final parsed = serverTxnDated('t1', '2026-10-01').transactionDate;
    expect(parsed, DateTime(2026, 10, 1));
    expect(parsed.isUtc, isFalse);
  });

  test('回填写进本机的那一笔:存成记账当天的 UTC 零点,日历日就是记账日', () async {
    await BoundMirror(database)
        .applyRemoteTransactionWrite(written: serverTxnDated('t1', '2026-10-01'));

    final head = (await database.transactionDao.getTransactionById('t1'))!;
    expect(head.transactionDate, DateTime.utc(2026, 10, 1));
    expect(txnDayKey(head.transactionDate), '2026-10-01');
  });

  test('登录重建写进本机的每一笔:日历日是记账日,月初那笔不落到上个月', () async {
    when(() => txns.listFromServer(any())).thenAnswer((_) async => pageOf([
          serverTxnDated('oct-1', '2026-10-01'),
          serverTxnDated('sep-1', '2026-09-01'),
          serverTxnDated('dec-31', '2026-12-31'),
        ]));

    await BoundMirror(database).refreshModule(MirrorModule.transaction);

    final rows = await database.transactionDao.getAllTransactions();
    expect(
      {for (final r in rows) txnDayKey(r.transactionDate)},
      {'2026-10-01', '2026-09-01', '2026-12-31'},
    );
  });
}
