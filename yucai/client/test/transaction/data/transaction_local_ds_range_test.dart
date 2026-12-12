// F81 日期区间的两端按日历日比较、整天都算在内(spec FR-4,design ADR-6 /
// L4 第 2 步):同一笔记账日的几种存储形态(表单写入的 UTC 零点、带时间的
// 本地时间、镜像写入的 UTC 零点)必须归到同一天;上界是「YYYY-MM-DD」解析
// 出的本地零点时(AI 助手的工具就是这么传的),当天整天都算在内。
// 镜像写入的那几笔经真实的 TransactionMapper 种下(整功能评审 A-Sp-1):
// 直接给 UTC 零点的实体,镜像里的 .toUtc() 成了空操作,绕开了真实链路。
import 'package:fixnum/fixnum.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:yucai_client/account/domain/value_objects.dart';
import 'package:yucai_client/core/localdb/app_database.dart' as db;
import 'package:yucai_client/proto/transaction/v1/transaction.pb.dart' as pb;
import 'package:yucai_client/transaction/data/mappers/transaction_mapper.dart';
import 'package:yucai_client/transaction/data/transaction_local_ds.dart';
import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/domain/value_objects.dart';

import 'txn_ds_test_support.dart';

void main() {
  late db.AppDatabase database;
  late TransactionLocalDataSource ds;
  late String cash;
  late String food;
  late String debit;
  late String salary;

  setUp(() async {
    database = newMemoryDb();
    ds = newDs(database);
    final accounts = database.accountDao;
    cash = await seedAccount(accounts, 'cash', AccountType.asset);
    debit = await seedAccount(accounts, 'debit', AccountType.asset);
    salary = await seedAccount(accounts, 'salary', AccountType.income);
    food = await seedAccount(accounts, 'food', AccountType.expense);
  });

  tearDown(() => database.close());

  /// 这段时间里出现的交易描述。
  Future<Set<String>> descriptions(DateTime? from, DateTime? to,
          {TxnFlavour? type, String? search}) async =>
      (await ds.list(ListTransactionsParams(
        dateFrom: from,
        dateTo: to,
        typeFilter: type,
        searchText: search,
      )))
          .transactions
          .map((t) => t.description)
          .toSet();

  group('日期区间按日历日比较(F81 / FR-4)', () {
    test('月末最后一天不漏:UTC 零点、带时间的、镜像写入的都算在内', () async {
      await seedTxn(ds, DateTime.utc(2026, 9, 30), '九月三十日 UTC 零点', [
        (food, 100, 0),
        (cash, 0, 100),
      ]);
      await seedTxn(ds, DateTime(2026, 9, 30, 18), '九月三十日 十八点', [
        (food, 200, 0),
        (cash, 0, 200),
      ]);
      await seedMirrorTxn(
        database,
        Transaction(
          id: 'mirror-1',
          transactionDate: DateTime.utc(2026, 9, 30),
          description: '九月三十日 镜像写入',
          entries: [
            TransactionEntry(
                id: 'mirror-1-in',
                accountId: food,
                debitCents: 700,
                creditCents: 0),
            TransactionEntry(
                id: 'mirror-1-out',
                accountId: cash,
                debitCents: 0,
                creditCents: 700),
          ],
        ),
      );
      await seedTxn(ds, DateTime.utc(2026, 10, 1), '十月一日', [
        (food, 300, 0),
        (cash, 0, 300),
      ]);
      // 镜像写入的「十月一日」:服务端的纯日期经真实的 mapper 解析成本地零点,
      // 再由镜像落库——存得不对的话它会是前一天 16:00Z,漏进 9 月。
      await seedMirrorTxn(
        database,
        const TransactionMapper().toDomain(pb.TransactionDTO()
          ..id = 'mirror-2'
          ..transactionDate = '2026-10-01'
          ..description = '十月一日 镜像写入'
          ..entries.addAll([
            pb.EntryDTO()
              ..id = 'mirror-2-in'
              ..accountId = food
              ..debitCents = Int64(900)
              ..creditCents = Int64(0),
            pb.EntryDTO()
              ..id = 'mirror-2-out'
              ..accountId = cash
              ..debitCents = Int64(0)
              ..creditCents = Int64(900),
          ])),
      );

      expect(await descriptions(DateTime(2026, 9, 1), DateTime(2026, 9, 30)), {
        '九月三十日 UTC 零点',
        '九月三十日 十八点',
        '九月三十日 镜像写入',
      });
      expect(await descriptions(DateTime(2026, 10, 1), DateTime(2026, 10, 31)), {
        '十月一日',
        '十月一日 镜像写入',
      });
    });

    test('自定义区间的第一天与最后一天整天都算在内', () async {
      for (final (label, date) in [
        ('十一月九日', DateTime.utc(2026, 11, 9)),
        ('十一月二十日 二十三点半', DateTime(2026, 11, 20, 23, 30)),
        ('十一月二十一日', DateTime.utc(2026, 11, 21)),
      ]) {
        await seedTxn(ds, date, label, [
          (food, 100, 0),
          (cash, 0, 100),
        ]);
      }

      expect(
          await descriptions(DateTime(2026, 11, 10), DateTime(2026, 11, 20)),
          {'十一月二十日 二十三点半'});
    });

    test('起止是同一天:只显示这一天的交易(FR-16)', () async {
      await seedTxn(ds, DateTime.utc(2026, 11, 10, 23, 30), '十一十日 廿三点半', [
        (food, 100, 0),
        (cash, 0, 100),
      ]);
      await seedTxn(ds, DateTime.utc(2026, 11, 11), '十一十一日 零点', [
        (food, 200, 0),
        (cash, 0, 200),
      ]);
      await seedTxn(ds, DateTime.utc(2026, 11, 11, 23, 59), '十一十一日 廿三点五十九分', [
        (food, 300, 0),
        (cash, 0, 300),
      ]);
      await seedTxn(ds, DateTime.utc(2026, 11, 12), '十一十二日', [
        (food, 400, 0),
        (cash, 0, 400),
      ]);

      expect(await descriptions(DateTime(2026, 11, 11), DateTime(2026, 11, 11)), {
        '十一十一日 零点',
        '十一十一日 廿三点五十九分',
      });
    });

    test('结束日是今天、起始日是今天凌晨,当天的交易都算在内', () async {
      final today = DateTime(DateTime.now().year, DateTime.now().month,
          DateTime.now().day);
      await seedTxn(ds, today.add(const Duration(hours: 10, minutes: 54)),
          '今天 十点五十四分', [
        (food, 100, 0),
        (cash, 0, 100),
      ]);
      await seedTxn(ds, today.add(const Duration(minutes: 30)), '今天 凌晨半点',
          [
            (food, 200, 0),
            (cash, 0, 200),
          ]);
      await seedTxn(
          ds,
          today.subtract(const Duration(days: 1)).add(const Duration(hours: 23)),
          '昨天 二十三点', [
            (food, 300, 0),
            (cash, 0, 300),
          ]);

      expect(await descriptions(today, today), {'今天 十点五十四分', '今天 凌晨半点'});
    });

    test('上界是「YYYY-MM-DD」解析出的本地零点时,当天整天都算在内', () async {
      await seedTxn(ds, DateTime(2026, 8, 31, 23, 30), '八月三十一日 二十三点半',
          [
            (food, 100, 0),
            (cash, 0, 100),
          ]);
      await seedTxn(ds, DateTime.utc(2026, 9, 1), '九月一日', [
        (food, 200, 0),
        (cash, 0, 200),
      ]);

      expect(await descriptions(DateTime(2026, 8, 1), DateTime(2026, 8, 31)),
          {'八月三十一日 二十三点半'});
    });

    test('边界本身是 UTC 零点时也按日历日比,不按时刻', () async {
      await seedTxn(ds, DateTime(2026, 9, 30, 0, 30), '九月三十日 凌晨半点', [
        (food, 100, 0),
        (cash, 0, 100),
      ]);
      await seedTxn(ds, DateTime(2026, 9, 30, 18), '九月三十日 十八点', [
        (food, 200, 0),
        (cash, 0, 200),
      ]);

      // 本地凌晨半点比 UTC 零点早 8 小时:按时刻比会被「早于起始日」排除。
      expect(
          await descriptions(DateTime.utc(2026, 9, 30), DateTime.utc(2026, 9, 30)),
          {'九月三十日 凌晨半点', '九月三十日 十八点'});
    });

    test('区间、类型、搜索词一起用(FR-16)', () async {
      await seedTxn(ds, DateTime.utc(2026, 10, 3), '打车回家', [
        (food, 2850, 0),
        (cash, 0, 2850),
      ]);
      // 收入:描述含「打车」,但不是支出。
      await seedTxn(ds, DateTime.utc(2026, 10, 4), '打车补贴', [
        (cash, 500, 0),
        (salary, 0, 500),
      ]);
      // 转账:描述含「打车」,但不是支出。
      await seedTxn(ds, DateTime.utc(2026, 10, 5), '打车券', [
        (cash, 100, 0),
        (debit, 0, 100),
      ]);
      // 支出,但不在十月。
      await seedTxn(ds, DateTime.utc(2026, 11, 3), '打车上班', [
        (food, 2300, 0),
        (cash, 0, 2300),
      ]);
      // 十月的支出,但描述不含「打车」。
      await seedTxn(ds, DateTime.utc(2026, 10, 6), '午饭', [
        (food, 3500, 0),
        (cash, 0, 3500),
      ]);

      expect(
          await descriptions(DateTime(2026, 10, 1), DateTime(2026, 10, 31),
              type: TxnFlavour.expense, search: '打车'),
          {'打车回家'});
    });
  });
}
