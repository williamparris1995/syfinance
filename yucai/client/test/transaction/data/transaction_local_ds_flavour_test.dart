// F81 类型分段按行的显示类型过滤(spec FR-3,design ADR-5 / L4 第 2 步):
// 列表筛选改用与行显示同一个判断。四笔交易是规格 FR-3 的场景数据——
// 现金→餐饮 35.00、工资→现金 8,000.00、储蓄卡→理财卡 500.00、
// 储蓄卡→信用卡 2,000.00(还款)。
import 'package:flutter_test/flutter_test.dart';

import 'package:yucai_client/account/domain/value_objects.dart';
import 'package:yucai_client/core/localdb/app_database.dart' as db;
import 'package:yucai_client/transaction/data/transaction_local_ds.dart';
import 'package:yucai_client/transaction/domain/txn_flavour.dart';
import 'package:yucai_client/transaction/domain/value_objects.dart';

import 'txn_ds_test_support.dart';

void main() {
  late db.AppDatabase database;
  late TransactionLocalDataSource ds;
  late Map<String, AccountType> types;

  setUp(() async {
    database = newMemoryDb();
    ds = newDs(database);
    final accounts = database.accountDao;
    final cash = await seedAccount(accounts, 'cash', AccountType.asset);
    final debit = await seedAccount(accounts, 'debit', AccountType.asset);
    final wealth = await seedAccount(accounts, 'wealth', AccountType.asset);
    final food = await seedAccount(accounts, 'food', AccountType.expense);
    final salary = await seedAccount(accounts, 'salary', AccountType.income);
    final credit = await seedAccount(accounts, 'credit', AccountType.liability);
    types = {
      cash: AccountType.asset,
      debit: AccountType.asset,
      wealth: AccountType.asset,
      food: AccountType.expense,
      salary: AccountType.income,
      credit: AccountType.liability,
    };
    await seedTxn(ds, DateTime.utc(2026, 10, 1), '午饭', [
      (food, 3500, 0),
      (cash, 0, 3500),
    ]);
    await seedTxn(ds, DateTime.utc(2026, 10, 5), '工资', [
      (cash, 800000, 0),
      (salary, 0, 800000),
    ]);
    await seedTxn(ds, DateTime.utc(2026, 10, 6), '转理财', [
      (debit, 50000, 0),
      (wealth, 0, 50000),
    ]);
    await seedTxn(ds, DateTime.utc(2026, 10, 7), '还信用卡', [
      (debit, 200000, 0),
      (credit, 0, 200000),
    ]);
  });

  tearDown(() => database.close());

  /// 这一段下出现的交易描述。
  Future<Set<String>> descriptionsIn(TxnFlavour? segment) async =>
      (await ds.list(ListTransactionsParams(typeFilter: segment)))
          .transactions
          .map((t) => t.description)
          .toSet();

  group('类型分段(F81 / FR-3)', () {
    test('选支出、收入、转账,各自只剩对应的那一笔;选全部四笔都在', () async {
      expect(await descriptionsIn(TxnFlavour.expense), {'午饭'});
      expect(await descriptionsIn(TxnFlavour.income), {'工资'});
      expect(await descriptionsIn(TxnFlavour.transfer), {'转理财'});
      expect(await descriptionsIn(null), {'午饭', '工资', '转理财', '还信用卡'});
    });

    test('还款(资产→负债)不属于任何一段,只在「全部」下出现', () async {
      for (final segment in [
        TxnFlavour.expense,
        TxnFlavour.income,
        TxnFlavour.transfer,
      ]) {
        expect(await descriptionsIn(segment), isNot(contains('还信用卡')),
            reason: '$segment');
      }
    });

    test('每一行在不在某一段下,与它显示出来的类型一致', () async {
      final all =
          (await ds.list(const ListTransactionsParams())).transactions;
      expect(all, hasLength(4));
      for (final t in all) {
        final shown = txnFlavourOfTypes(t, (id) => types[id]);
        for (final segment in TxnFlavour.values) {
          final inSegment =
              (await descriptionsIn(segment)).contains(t.description);
          expect(inSegment, shown == segment,
              reason: '「${t.description}」显示为 $shown,却在 $segment 这一段下');
        }
      }
    });
  });
}
