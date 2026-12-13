// F81 本机查询带回合计(spec FR-5、FR-7、FR-8、FR-10,design ADR-7 / L4 第 3 步):
// 合计、月小计、按日笔数与列表出自同一次查询,覆盖全部符合条件的交易而不
// 只是当前页;口径与现有汇总相同——收入账户的贷方计入收入、支出账户的借方
// 计入支出,转账与还款不计入;日均 = 净额 ÷ 有收支的天数。
import 'package:flutter_test/flutter_test.dart';

import 'package:yucai_client/account/domain/value_objects.dart';
import 'package:yucai_client/core/localdb/app_database.dart' as db;
import 'package:yucai_client/transaction/data/transaction_local_ds.dart';
import 'package:yucai_client/transaction/domain/value_objects.dart';

import 'txn_ds_test_support.dart';

void main() {
  late db.AppDatabase database;
  late TransactionLocalDataSource ds;
  late String cash;
  late String debit;
  late String wealth;
  late String food;
  late String salary;
  late String credit;

  final oct = DateTime.utc(2026, 10, 15);

  setUp(() async {
    database = newMemoryDb();
    ds = newDs(database);
    final accounts = database.accountDao;
    cash = await seedAccount(accounts, 'cash', AccountType.asset);
    debit = await seedAccount(accounts, 'debit', AccountType.asset);
    wealth = await seedAccount(accounts, 'wealth', AccountType.asset);
    food = await seedAccount(accounts, 'food', AccountType.expense);
    salary = await seedAccount(accounts, 'salary', AccountType.income);
    credit = await seedAccount(accounts, 'credit', AccountType.liability);
  });

  tearDown(() => database.close());

  Future<void> expense(int cents,
      {DateTime? date, String description = '午饭'}) async {
    await seedTxn(ds, date ?? oct, description, [
      (food, cents, 0),
      (cash, 0, cents),
    ]);
  }

  Future<void> income(int cents, {DateTime? date}) async {
    await seedTxn(ds, date ?? oct, '工资', [
      (cash, cents, 0),
      (salary, 0, cents),
    ]);
  }

  Future<void> transfer(int cents, {DateTime? date}) async {
    await seedTxn(ds, date ?? oct, '转理财', [
      (cash, cents, 0),
      (wealth, 0, cents),
    ]);
  }

  Future<void> repay(int cents, {DateTime? date}) async {
    await seedTxn(ds, date ?? oct, '还信用卡', [
      (credit, cents, 0),
      (debit, 0, cents),
    ]);
  }

  /// 十月的合计;可以带搜索词或类型。
  Future<TxnTotals> october({String? search, TxnFlavour? type}) async =>
      (await ds.list(ListTransactionsParams(
        dateFrom: DateTime(2026, 10, 1),
        dateTo: DateTime(2026, 10, 31),
        searchText: search,
        typeFilter: type,
        withTotals: true,
      )))
          .totals!;

  group('合计与月小计(F81 / FR-5、FR-8)', () {
    test('收入、支出、净额、日均与 summary() 逐位相同;月小计把还款也计一笔', () async {
      await expense(10000, date: DateTime.utc(2026, 10, 2));
      await expense(12000, date: DateTime.utc(2026, 10, 9));
      await income(800000, date: DateTime.utc(2026, 10, 10));
      await repay(200000, date: DateTime.utc(2026, 10, 12));

      final t = await october();
      expect((t.incomeCents, t.expenseCents, t.netCents), (800000, 22000, 778000));
      expect(t.byMonth['2026-10'],
          const TxnMonthTotals(count: 4, incomeCents: 800000, expenseCents: 22000));

      final s = await ds.summary(2026, 10);
      expect(
        (t.incomeCents, t.expenseCents, t.netCents, t.dailyAvgCents),
        (s.incomeCents, s.expenseCents, s.netCents, s.dailyAvgCents),
      );
    });

    test('跨越两个月:每个月各有一条小计', () async {
      await expense(10000, date: DateTime.utc(2026, 10, 2));
      await income(800000, date: DateTime.utc(2026, 10, 10));
      await expense(5000, date: DateTime.utc(2026, 11, 3));

      final t = (await ds.list(ListTransactionsParams(
        dateFrom: DateTime(2026, 10, 1),
        dateTo: DateTime(2026, 11, 30),
        withTotals: true,
      )))
          .totals!;
      expect(
        t.byMonth,
        {
          '2026-10': const TxnMonthTotals(count: 2, incomeCents: 800000, expenseCents: 10000),
          '2026-11': const TxnMonthTotals(count: 1, incomeCents: 0, expenseCents: 5000),
        },
      );
      expect(t.countByDay, {'2026-10-02': 1, '2026-10-10': 1, '2026-11-03': 1});
    });
  });

  group('日均(F81 / FR-10)', () {
    test('只按有收支的天数除;只有转账的日子不算', () async {
      await expense(10000, date: DateTime.utc(2026, 10, 1));
      await expense(20000, date: DateTime.utc(2026, 10, 2));
      await income(120000, date: DateTime.utc(2026, 10, 3));
      await transfer(5000, date: DateTime.utc(2026, 10, 4));

      final t = await october();
      expect((t.incomeCents, t.expenseCents, t.netCents), (120000, 30000, 90000));
      expect(t.activeDays, 3);
      expect(t.dailyAvgCents, 30000);
    });

    test('净额为负时向零取整,与 summary() 相同', () async {
      await expense(34, date: DateTime.utc(2026, 10, 1));
      await expense(33, date: DateTime.utc(2026, 10, 2));
      await expense(33, date: DateTime.utc(2026, 10, 3));

      final t = await october();
      expect((t.netCents, t.activeDays, t.dailyAvgCents), (-100, 3, -33));
      expect(t.dailyAvgCents, (await ds.summary(2026, 10)).dailyAvgCents);
    });

    test('没有符合条件的交易:合计全 0', () async {
      await expense(10000);
      final t = await october(search: '没有任何交易包含的词');
      expect((t.incomeCents, t.expenseCents, t.netCents), (0, 0, 0));
      expect((t.activeDays, t.dailyAvgCents), (0, 0));
      expect(t.byMonth, isEmpty);
      expect(t.countByDay, isEmpty);
    });
  });

  group('合计覆盖全部符合条件的交易(F81 / FR-7、FR-8)', () {
    test('120 笔只加载了 50 笔:合计与月小计仍是全部 120 笔的', () async {
      for (var i = 0; i < 120; i++) {
        await expense(1000 + i, date: DateTime.utc(2026, 10, 1 + i % 28));
      }

      final r = await ds.list(ListTransactionsParams(
        dateFrom: DateTime(2026, 10, 1),
        dateTo: DateTime(2026, 10, 31),
        pageSize: 50,
        withTotals: true,
      ));
      expect(r.transactions, hasLength(50));
      expect(r.totalCount, 120);
      expect(r.totals!.byMonth['2026-10']!.count, 120);
      // 1000 + 1001 + … + 1119 = 120 × 1059.5 = 127140。
      expect(r.totals!.expenseCents, 127140);
      expect(r.totals!.countByDay['2026-10-01'], 5);
    });

    test('跟随搜索词与类型', () async {
      await expense(6350, description: '打车回家');
      await expense(6300, description: '打车上班');
      await expense(3500);
      await income(800000);

      final bySearch = await october(search: '打车');
      expect((bySearch.incomeCents, bySearch.expenseCents, bySearch.netCents),
          (0, 12650, -12650));
      expect(bySearch.byMonth['2026-10']!.count, 2);

      final transfersOnly = await october(type: TxnFlavour.transfer);
      expect(
        (transfersOnly.incomeCents, transfersOnly.expenseCents, transfersOnly.netCents),
        (0, 0, 0),
      );
      expect(transfersOnly.byMonth, isEmpty);
    });

    test('日历日的笔数:同一天里 UTC 零点与带时间的算同一天;转账与还款也计一笔',
        () async {
      await expense(1000, date: DateTime.utc(2026, 12, 10));
      await expense(2000, date: DateTime(2026, 12, 10, 10));
      await expense(3000, date: DateTime.utc(2026, 12, 9));
      await transfer(4000, date: DateTime.utc(2026, 12, 10));
      await repay(5000, date: DateTime.utc(2026, 12, 9));

      final t = (await ds.list(ListTransactionsParams(
        dateFrom: DateTime(2026, 12, 1),
        dateTo: DateTime(2026, 12, 31),
        withTotals: true,
      )))
          .totals!;
      expect(t.countByDay, {'2026-12-10': 3, '2026-12-09': 2});
      // 日节头写的是「这天有几笔」,转账与还款都在列表里,要计进去。
      expect(t.byMonth['2026-12'],
          const TxnMonthTotals(count: 5, incomeCents: 0, expenseCents: 6000));
      // 转账与还款不改变「有收支的天数」。
      expect(t.activeDays, 2);
    });

    test('不带 withTotals:totals 是 null,其余与带的时候逐项相同', () async {
      await expense(1000);
      await income(5000);

      final plain = await ds.list(const ListTransactionsParams());
      final withTotals =
          await ds.list(const ListTransactionsParams(withTotals: true));
      expect(plain.totals, isNull);
      expect(withTotals.totals, isNotNull);
      expect(plain.totalCount, withTotals.totalCount);
      expect(plain.nextPageToken, withTotals.nextPageToken);
      expect(plain.transactions.map((t) => t.id),
          withTotals.transactions.map((t) => t.id));
    });
  });

  test('NFR-3:一万笔交易,改排序、选月份、输入搜索词都在 1 秒内', () async {
    const count = 10000;
    final stamp = DateTime.utc(2026, 1, 1);
    await database.batch((b) {
      b.insertAll(database.transactions, [
        for (var i = 0; i < count; i++)
          db.TransactionsCompanion.insert(
            id: 'perf-$i',
            transactionDate: DateTime.utc(2024 + i ~/ 5000, i % 12 + 1, i % 28 + 1),
            description: i % 7 == 0 ? '打车 $i' : '消费 $i',
            version: 1,
            createdAt: stamp,
            updatedAt: stamp,
          ),
      ]);
      b.insertAll(database.transactionEntries, [
        for (var i = 0; i < count; i++) ...[
          db.TransactionEntriesCompanion.insert(
            id: 'perf-$i-out',
            transactionId: 'perf-$i',
            accountId: food,
            chartOfAccountCode: '',
            debitCents: 1000 + i,
            creditCents: 0,
            note: '',
          ),
          db.TransactionEntriesCompanion.insert(
            id: 'perf-$i-in',
            transactionId: 'perf-$i',
            accountId: cash,
            chartOfAccountCode: '',
            debitCents: 0,
            creditCents: 1000 + i,
            note: '',
          ),
        ],
      ]);
    });

    final cases = <(String, ListTransactionsParams)>[
      (
        '金额降序',
        const ListTransactionsParams(
          sortKey: TxnSortKey.amount,
          sortDir: TxnSortDir.desc,
          pageSize: 50,
          withTotals: true,
        ),
      ),
      (
        '选月份 2025 年 6 月',
        ListTransactionsParams(
          dateFrom: DateTime(2025, 6, 1),
          dateTo: DateTime(2025, 6, 30),
          pageSize: 50,
          withTotals: true,
        ),
      ),
      (
        '搜索「打车」',
        const ListTransactionsParams(searchText: '打车', pageSize: 50, withTotals: true),
      ),
    ];
    for (final (label, params) in cases) {
      final milliseconds = <int>[];
      for (var run = 0; run < 3; run++) {
        final stopwatch = Stopwatch()..start();
        final r = await ds.list(params);
        stopwatch.stop();
        milliseconds.add(stopwatch.elapsedMilliseconds);
        expect(r.transactions, hasLength(50));
        expect(r.totals, isNotNull);
      }
      // ignore: avoid_print
      print('NFR-3 $label:${milliseconds.join(' / ')} 毫秒');
      expect(milliseconds.reduce((a, b) => a < b ? a : b), lessThan(1000),
          reason: '$label 最快的一次');
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}
