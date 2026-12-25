// F83 任务 6 — 证券页排序的页面测试(FR-2、FR-5、FR-6):搜索行右端的排序控件;
// 排序作用在类型筛选之后的列表上(搜索走后端,搜出来的就是这份列表,所以排序也
// 作用在搜索结果上);页面重新建立回到默认;窄窗口下搜索行放得下。
//
// harness、替身照 security_page_test.dart 抄,页面部件多一个 key 参数:同一个
// harness 再 pumpWidget 一次 State 会留着,换 key 才是「页面重新建立」。
// 排序控件、名称比较是任务 1、2 的产物,这里只经页面间接用到。
import 'package:dartz/dartz.dart' as dartz;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';

import 'package:yucai_client/holding/domain/entities/holding_entity.dart';
import 'package:yucai_client/holding/domain/repositories/holding_repository.dart';
import 'package:yucai_client/holding/domain/value_objects.dart';
import 'package:yucai_client/holding/presentation/bloc/holding_bloc.dart';
import 'package:yucai_client/holding/presentation/pages/security_page.dart';

/// 包一层 GoRouter(security_page 其他部分仍可能用 GoRouterState.of,保留祖先)。
Widget _routed(Widget child) => MaterialApp.router(
  routerConfig: GoRouter(
    routes: [GoRoute(path: '/', builder: (_, __) => child)],
  ),
);

class _MockRepo extends Mock implements HoldingRepository {}

Security _sec({
  required String id,
  required String symbol,
  required String name,
  SecurityType type = SecurityType.stock,
  String currency = 'CNY',
  String? exchange,
  int priceCents = 10000, // ¥100.00
}) => Security(
  id: id,
  symbol: symbol,
  name: name,
  securityType: type,
  exchange: exchange,
  currency: currency,
  currentPriceCents: priceCents,
);

/// harness:注入 HoldingBloc(mock repo)。页面带 [key]:换一个 key 才是「页面
/// 重新建立」。
Widget _harness({required _MockRepo repo, Key? key}) {
  return _routed(
    BlocProvider<HoldingBloc>(
      create: (_) => HoldingBloc(repo),
      child: SecurityPage(key: key),
    ),
  );
}

/// 公用 repo stub:listSecurities / searchSecurities / 业务事件成功路径。
void _stubRepo(
  _MockRepo repo, {
  List<Security> securities = const [],
  List<Security> searchResult = const [],
  Security? created,
}) {
  registerFallbackValue(SecurityType.stock);
  when(
    () => repo.listSecurities(type: any(named: 'type')),
  ).thenAnswer((_) async => dartz.Right(securities));
  when(
    () => repo.searchSecurities(any()),
  ).thenAnswer((_) async => dartz.Right(searchResult));
  when(
    () => repo.listHoldings(accountId: any(named: 'accountId')),
  ).thenAnswer((_) async => const dartz.Right([]));
  when(
    () => repo.createSecurity(
      symbol: any(named: 'symbol'),
      name: any(named: 'name'),
      type: any(named: 'type'),
      exchange: any(named: 'exchange'),
      currency: any(named: 'currency'),
    ),
  ).thenAnswer(
    (_) async => dartz.Right(
      created ??
          securities.firstOrNull ??
          _sec(id: 'new', symbol: 'NEW', name: 'New'),
    ),
  );
  when(
    () => repo.updateSecurityPrice(
      id: any(named: 'id'),
      priceCents: any(named: 'priceCents'),
    ),
  ).thenAnswer((_) async => const dartz.Right(null));
  // provider bar 手动刷新价格(RefreshPricesRequested → repo.syncPrices)。
  when(() => repo.syncPrices()).thenAnswer(
    (_) async => dartz.Right(
      SyncPricesResult(syncedCount: 2, syncedAt: DateTime(2026, 7, 9, 15, 7)),
    ),
  );
}

final three = [
  _sec(id: 's1', symbol: '600519', name: '贵州茅台'),
  _sec(id: 's2', symbol: '510300', name: '沪深300ETF'),
  _sec(id: 's3', symbol: 'AAPL', name: '苹果'),
];
const byCreation = ['600519', '510300', 'AAPL'];

/// 夹具自己排出来的代码顺序:按 [key] 排 [three],[desc] 从大到小(代码的键先转
/// 小写,不分大小写)。期望顺序都从这里算,不从页面的输出抄。
List<String> orderBy(
  Comparable<Object> Function(Security s) key, {
  bool desc = false,
}) {
  final sorted = [
    ...three,
  ]..sort((p, q) => desc ? key(q).compareTo(key(p)) : key(p).compareTo(key(q)));
  return [for (final s in sorted) s.symbol];
}

/// 三个名称按拼音升序(照读音排:贵州 gui、沪深 hu、苹果 ping),写成代码。
const nameAsc = ['600519', '510300', 'AAPL'];

/// 每个名字在屏幕上的位置(先上后左)排出阅读顺序;列表和网格都适用。
List<String> visualOrder(WidgetTester t, List<String> names) {
  final at = [for (final n in names) (n, t.getTopLeft(find.text(n)))];
  at.sort((p, q) {
    final row = p.$2.dy.compareTo(q.$2.dy);
    return row != 0 ? row : p.$2.dx.compareTo(q.$2.dx);
  });
  return [for (final e in at) e.$1];
}

/// 打开排序菜单选一项。先把控件滚进视口(页面可能停在下面);菜单开着的项排在按钮面之后,所以取最后一个。
Future<void> pickSort(WidgetTester t, String label) async {
  await t.ensureVisible(find.byKey(const ValueKey('sortControl')));
  await t.pumpAndSettle();
  await t.tap(find.byKey(const ValueKey('sortControl')));
  await t.pumpAndSettle();
  await t.tap(find.text(label).last);
  await t.pumpAndSettle();
}

/// 菜单从上到下的顺序(F83 design ADR-3):打开控件,各项的 dy 严格递增;再按 Esc
/// 关掉。菜单开着时它的项排在按钮面之后,所以每一项取最后一个。
Future<void> expectMenuOrder(WidgetTester t, List<String> labels) async {
  await t.ensureVisible(find.byKey(const ValueKey('sortControl')));
  await t.pumpAndSettle();
  await t.tap(find.byKey(const ValueKey('sortControl')));
  await t.pumpAndSettle();
  final dys = [for (final l in labels) t.getTopLeft(find.text(l).last).dy];
  for (var i = 1; i < dys.length; i++) {
    expect(
      dys[i],
      greaterThan(dys[i - 1]),
      reason: '「${labels[i]}」应排在「${labels[i - 1]}」下面',
    );
  }
  await t.sendKeyEvent(LogicalKeyboardKey.escape);
  await t.pumpAndSettle();
}

/// 往页面自己的搜索框里输入,等过 300 毫秒防抖(即时筛,不靠回车提交)。
Future<void> search300(WidgetTester t, String text) async {
  await t.enterText(find.byKey(const ValueKey('searchField')), text);
  await t.pump(const Duration(milliseconds: 350));
  await t.pumpAndSettle();
}

void main() {
  late _MockRepo repo;

  setUp(() {
    repo = _MockRepo();
  });

  // 搜索 debounce 300ms:test 里需额外 wait 触发 SearchSecuritiesRequested。
  // 列表卡片较多,设高视口避免溢出。
  Future<void> setViewport(WidgetTester t) async {
    t.view.physicalSize = const Size(900, 1600);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
  }

  testWidgets('默认:按建立的先后;说明行「证券列表 共 3 个」;控件面「默认顺序」', (t) async {
    await setViewport(t);
    _stubRepo(repo, securities: three, searchResult: three);
    await t.pumpWidget(_harness(repo: repo));
    await t.pumpAndSettle();
    expect(visualOrder(t, byCreation), byCreation);
    expect(find.text('共 3 个'), findsOneWidget);
    expect(find.text('默认顺序'), findsOneWidget);
  });
  testWidgets('菜单顺序:「默认顺序」在最前,其后代码、名称(F83 design ADR-3)', (t) async {
    await setViewport(t);
    _stubRepo(repo, securities: three, searchResult: three);
    await t.pumpWidget(_harness(repo: repo));
    await t.pumpAndSettle();
    await expectMenuOrder(t, ['默认顺序', '代码升序', '代码降序', '名称降序', '名称升序']);
    // Esc 只是关掉菜单:没选东西,面上还是「默认顺序」。
    expect(find.text('默认顺序'), findsOneWidget);
  });
  testWidgets('名称降序、名称升序;代码升序、代码降序;选回「默认顺序」(F83 FR-1、FR-2)', (t) async {
    await setViewport(t);
    _stubRepo(repo, securities: three, searchResult: three);
    await t.pumpWidget(_harness(repo: repo));
    await t.pumpAndSettle();
    // 期望顺序都从夹具算:代码不分大小写([orderBy]),名称照读音([nameAsc])。
    final cases = [
      ('名称降序', nameAsc.reversed.toList()),
      ('名称升序', nameAsc),
      ('代码升序', orderBy((s) => s.symbol.toLowerCase())),
      ('代码降序', orderBy((s) => s.symbol.toLowerCase(), desc: true)),
    ];
    for (final (label, expected) in cases) {
      await pickSort(t, label);
      expect(visualOrder(t, byCreation), expected, reason: label);
      // 控件面回显选中的那一项(菜单已关,这个文字只有面上那一个)。
      expect(find.text(label), findsOneWidget, reason: label);
    }
    // 选回「默认顺序」:面上写「默认顺序」,列表回到仓库返回的先后。
    await pickSort(t, '默认顺序');
    expect(find.text('默认顺序'), findsOneWidget);
    expect(find.text('共 3 个'), findsOneWidget);
    expect(visualOrder(t, byCreation), byCreation);
  });
  testWidgets('代码不分大小写(F83 design ADR-3)', (t) async {
    await setViewport(t);
    final mixed = [
      _sec(id: 'x1', symbol: 'sh600000', name: '浦发银行'),
      _sec(id: 'x2', symbol: 'SH600519', name: '贵州茅台'),
      _sec(id: 'x3', symbol: 'SZ000001', name: '平安银行'),
    ];
    _stubRepo(repo, securities: mixed, searchResult: mixed);
    await t.pumpWidget(_harness(repo: repo));
    await t.pumpAndSettle();
    await pickSort(t, '代码升序');
    // 不分大小写:sh600000 < sh600519 < sz000001。区分大小写的话大写的 SH600519 排到最前。
    expect(visualOrder(t, ['sh600000', 'SH600519', 'SZ000001']), [
      'sh600000',
      'SH600519',
      'SZ000001',
    ]);
  });
  testWidgets('排序作用在搜索结果上;搜索词清掉后仍是这个排序(F83 FR-5、FR-6)', (t) async {
    await setViewport(t);
    _stubRepo(repo, securities: three, searchResult: [three[2], three[1]]);
    await t.pumpWidget(_harness(repo: repo));
    await t.pumpAndSettle();
    await pickSort(t, '代码升序');
    await search300(t, '沪深');
    expect(visualOrder(t, ['AAPL', '510300']), ['510300', 'AAPL']);
    // 搜索真的发出去过:600519 不在结果里(搜索词清掉之后它才回来)。搜索没发
    // 的话列表还是整份,这一句就红。
    expect(find.text('600519'), findsNothing);
    await search300(t, '');
    expect(visualOrder(t, byCreation), ['510300', '600519', 'AAPL']);
  });
  testWidgets('页面重新建立回到默认(F83 FR-6)', (t) async {
    await setViewport(t);
    _stubRepo(repo, securities: three, searchResult: three);
    await t.pumpWidget(_harness(repo: repo));
    await t.pumpAndSettle();
    await pickSort(t, '名称降序');
    await t.pumpWidget(_harness(repo: repo, key: const ValueKey('reborn')));
    await t.pumpAndSettle();
    expect(find.text('默认顺序'), findsOneWidget);
    expect(visualOrder(t, byCreation), byCreation);
  });
  testWidgets('窄窗口:搜索行放得下', (t) async {
    await setViewport(t);
    t.view.physicalSize = const Size(390, 1600);
    addTearDown(t.view.resetPhysicalSize);
    _stubRepo(repo, securities: three, searchResult: three);
    await t.pumpWidget(_harness(repo: repo));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.byKey(const ValueKey('searchField')), findsOneWidget);
    expect(find.byKey(const ValueKey('sortControl')), findsOneWidget);
  });
}
