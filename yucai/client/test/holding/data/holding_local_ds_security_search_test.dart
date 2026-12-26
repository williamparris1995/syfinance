// TDD RED → GREEN:F83 任务 3 游客模式的证券搜索匹配任意位置(F83 FR-5)。
//
// 规则:代码或名称包含搜索词即命中,不分大小写,匹配任意位置 —— 与联网时
// 服务端的口径一致。改动前本地数据源只匹配开头,所以「名称中间的字」「名称
// 末尾」两类查询查不到。
//
// 夹具:内存 drift 库 + 3 只证券,照 holding_local_ds_query_test 的建库方式。
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:yucai_client/core/localdb/app_database.dart' as db;
import 'package:yucai_client/holding/data/holding_local_ds.dart';
import 'package:yucai_client/holding/domain/value_objects.dart';
import 'package:yucai_client/transaction/data/balance_updater.dart';
import 'package:yucai_client/transaction/data/transaction_local_ds.dart';

void main() {
  late db.AppDatabase database;
  late HoldingLocalDataSource holding;

  setUp(() async {
    database = db.AppDatabase(NativeDatabase.memory());
    final txns = TransactionLocalDataSource(
      database,
      BalanceLocalUpdater(database),
    );
    holding = HoldingLocalDataSource(database, txns);

    Future<void> seed(String symbol, String name, SecurityType type) async {
      await holding.createSecurity(
        symbol: symbol,
        name: name,
        type: type,
        currency: 'CNY',
      );
    }

    await seed('600519', '贵州茅台', SecurityType.stock);
    await seed('510300', '沪深300ETF', SecurityType.etf);
    await seed('AAPL', 'Apple Inc.', SecurityType.stock);
  });

  tearDown(() async {
    await database.close();
  });

  Future<List<String>> symbolsOf(String q) async =>
      (await holding.searchSecurities(q)).map((s) => s.symbol).toList();

  test('搜名称中间的字:茅台 → 600519', () async {
    expect(await symbolsOf('茅台'), ['600519']);
  });
  test('搜代码的一段:开头 6005、中间 005 → 都是 600519', () async {
    // 005 只出现在代码 600519 里:只把代码那一行改回「匹配开头」,这条就变红。
    expect(await symbolsOf('005'), ['600519']);
    expect(await symbolsOf('6005'), ['600519']);
  });
  test('不分大小写,名称末尾也命中:etf → 510300', () async {
    expect(await symbolsOf('etf'), ['510300']);
  });
  test('代码不分大小写:apple → AAPL;查询也写成大写仍查得到', () async {
    expect(await symbolsOf('apple'), ['AAPL']);
    // 查询是大写、库里也是大写:查询侧、代码侧的小写折叠缺一个,这一句就红。
    expect(await symbolsOf('AAPL'), ['AAPL']);
  });
  test('不命中 → 空列表', () async {
    expect(await symbolsOf('zzz'), isEmpty);
  });
}
