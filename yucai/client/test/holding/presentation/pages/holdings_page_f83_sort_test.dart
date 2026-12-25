// F83 任务 5 — 持仓页排序的页面测试(FR-1、FR-2、FR-6):搜索行右端的排序控件;
// 排序作用在筛选、搜索之后、分页之前;换排序回第 1 页;说明行的文字跟着排序变。
//
// harness、替身照 holdings_page_test.dart 抄,页面部件多一个 key 参数:同一个
// harness 再 pumpWidget 一次 State 会留着,换 key 才是「页面重新建立」。
// 排序控件、名称比较是任务 1、2 的产物,这里只经页面间接用到。
import 'package:dartz/dartz.dart' as dartz;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';

import 'package:yucai_client/core/widgets/search_field.dart';
import 'package:yucai_client/currency/presentation/bloc/currency_bloc.dart';
import 'package:yucai_client/currency/presentation/bloc/currency_state.dart';
import 'package:yucai_client/holding/domain/entities/holding_entity.dart';
import 'package:yucai_client/holding/domain/repositories/holding_repository.dart';
import 'package:yucai_client/holding/domain/value_objects.dart';
import 'package:yucai_client/holding/presentation/bloc/holding_bloc.dart';
import 'package:yucai_client/holding/presentation/bloc/holding_event.dart';
import 'package:yucai_client/holding/presentation/pages/holdings_page.dart';

/// 包一层 GoRouter(holdings_page 其他部分仍可能用 GoRouterState.of,保留祖先)。
Widget _routed(Widget child) => MaterialApp.router(
  routerConfig: GoRouter(
    routes: [GoRoute(path: '/', builder: (_, __) => child)],
  ),
);

class _MockRepo extends Mock implements HoldingRepository {}

/// Fake CurrencyBloc(与 debts_page_test 同模式)。
class _FakeCurrencyBloc extends Fake implements CurrencyBloc {
  _FakeCurrencyBloc(this._state);
  final CurrencyState _state;
  @override
  CurrencyState get state => _state;
  @override
  Stream<CurrencyState> get stream => Stream.value(_state);
}

Holding _holding({
  required String id,
  required String symbol,
  required String name,
  required SecurityType type,
  required double quantity,
  required int avgCostCents,
  required int marketValueCents,
  required int unrealizedPnlCents,
  int? currentPriceCents,
  String currency = 'CNY',
}) => Holding(
  id: id,
  accountId: 'acc-$id',
  securityId: 'sec-$id',
  securityName: name,
  securitySymbol: symbol,
  quantity: quantity,
  avgCostCents: avgCostCents,
  marketValueCents: marketValueCents,
  unrealizedPnlCents: unrealizedPnlCents,
  version: 1,
  currentPriceCents: currentPriceCents,
  securityType: type,
  currency: currency,
);

Widget _harness(List<Holding> holdings, {Key? key}) {
  final repo = _MockRepo();
  registerFallbackValue(const LoadHoldingsRequested());
  when(
    () => repo.listHoldings(accountId: any(named: 'accountId')),
  ).thenAnswer((_) async => dartz.Right(holdings));
  return _routed(
    MultiBlocProvider(
      providers: [
        BlocProvider<HoldingBloc>(create: (_) => HoldingBloc(repo)),
        BlocProvider<CurrencyBloc>.value(
          value: _FakeCurrencyBloc(const CurrencyState()),
        ),
      ],
      child: HoldingsPage(key: key),
    ),
  );
}

final three = [
  _holding(
    id: 'h1',
    symbol: '600519',
    name: '贵州茅台',
    type: SecurityType.stock,
    quantity: 100,
    avgCostCents: 1350000,
    marketValueCents: 1500000,
    unrealizedPnlCents: 150000,
  ),
  _holding(
    id: 'h2',
    symbol: 'AAPL',
    name: '苹果',
    type: SecurityType.stock,
    quantity: 10,
    avgCostCents: 100000,
    marketValueCents: 1200000,
    unrealizedPnlCents: 200000,
  ),
  _holding(
    id: 'h3',
    symbol: '510300',
    name: '沪深300ETF',
    type: SecurityType.etf,
    quantity: 1000,
    avgCostCents: 84,
    marketValueCents: 800000,
    unrealizedPnlCents: -40000,
  ),
];
const byMv = ['600519', 'AAPL', '510300'];

/// 夹具自己排出来的代码顺序:按 [key] 排 [three],[desc] 从大到小(代码的键先转
/// 小写,不分大小写)。期望顺序都从这里算,不从页面的输出抄。
List<String> orderBy(
  Comparable<Object> Function(Holding h) key, {
  bool desc = false,
}) {
  final sorted = [
    ...three,
  ]..sort((p, q) => desc ? key(q).compareTo(key(p)) : key(p).compareTo(key(q)));
  return [for (final h in sorted) h.securitySymbol];
}

/// 25 只,代码 S01..S25、市值递增:默认(市值降序)第 2 页是 S05..S01。
List<Holding> many() => [
  for (var i = 1; i <= 25; i++)
    _holding(
      id: 'h$i',
      symbol: 'S${i.toString().padLeft(2, '0')}',
      name: '证券$i',
      type: SecurityType.stock,
      quantity: 1,
      avgCostCents: 100,
      marketValueCents: i * 1000,
      unrealizedPnlCents: 0,
    ),
];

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

/// 往页面唯一的搜索框里输入并提交(回车)。
Future<void> search(WidgetTester t, String text) async {
  await t.enterText(find.byType(TextField), text);
  await t.testTextInput.receiveAction(TextInputAction.search);
  await t.pumpAndSettle();
}

void main() {
  // 桌面视口(1 逻辑像素 = 1 物理像素):饼图与持仓表并排。
  const size = Size(1400, 900);

  testWidgets('默认:市值从大到小;说明行「3 笔 · 按市值」;控件面「默认顺序」', (t) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(_harness(three));
    await t.pumpAndSettle();
    expect(visualOrder(t, byMv), byMv);
    expect(find.text('3 笔 · 按市值'), findsOneWidget);
    expect(find.text('默认顺序'), findsOneWidget);
  });
  testWidgets('菜单顺序:「默认顺序」在最前,其后市值、盈亏、代码(F83 design ADR-3)', (t) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(_harness(three));
    await t.pumpAndSettle();
    await expectMenuOrder(t, [
      '默认顺序',
      '市值降序',
      '市值升序',
      '盈亏降序',
      '盈亏升序',
      '代码升序',
      '代码降序',
    ]);
    // Esc 只是关掉菜单:没选东西,面上还是「默认顺序」。
    expect(find.text('默认顺序'), findsOneWidget);
  });
  testWidgets('六个排序项各选一次,说明行跟着变;选回「默认顺序」(F83 FR-1、FR-2)', (t) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(_harness(three));
    await t.pumpAndSettle();
    // 期望顺序都从夹具算:市值、盈亏看夹具的字段,代码不分大小写。
    final cases = [
      ('市值降序', orderBy((h) => h.marketValueCents, desc: true)),
      ('市值升序', orderBy((h) => h.marketValueCents)),
      ('盈亏降序', orderBy((h) => h.unrealizedPnlCents, desc: true)),
      ('盈亏升序', orderBy((h) => h.unrealizedPnlCents)),
      ('代码升序', orderBy((h) => h.securitySymbol.toLowerCase())),
      ('代码降序', orderBy((h) => h.securitySymbol.toLowerCase(), desc: true)),
    ];
    for (final (label, expected) in cases) {
      await pickSort(t, label);
      expect(visualOrder(t, byMv), expected, reason: label);
      expect(find.text('3 笔 · $label'), findsOneWidget, reason: label);
      expect(find.text('3 笔 · 按市值'), findsNothing, reason: label);
    }
    // 选回「默认顺序」:说明行又写「按市值」,面上写「默认顺序」,列表回到默认顺序。
    await pickSort(t, '默认顺序');
    expect(find.text('3 笔 · 按市值'), findsOneWidget);
    expect(find.text('默认顺序'), findsOneWidget);
    expect(
      visualOrder(t, byMv),
      orderBy((h) => h.marketValueCents, desc: true),
    );
  });
  testWidgets('换排序回到第 1 页;翻页接着排(F83 FR-2)', (t) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(_harness(many()));
    await t.pumpAndSettle();
    await t.ensureVisible(find.byTooltip('下一页'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('下一页'));
    await t.pumpAndSettle();
    expect(find.text('第 2 页'), findsOneWidget);
    await pickSort(t, '代码升序');
    expect(find.text('第 2 页'), findsNothing);
    expect(find.text('25 笔 · 代码升序'), findsOneWidget);
    for (var i = 1; i <= 20; i++) {
      expect(find.text('S${i.toString().padLeft(2, '0')}'), findsOneWidget);
    }
    expect(find.text('S21'), findsNothing);
    await t.ensureVisible(find.byTooltip('下一页'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('下一页'));
    await t.pumpAndSettle();
    expect(visualOrder(t, ['S21', 'S23', 'S25']), ['S21', 'S23', 'S25']);
    expect(find.text('S20'), findsNothing);
  });
  testWidgets('排序和搜索一起用,搜索词清掉后仍是这个排序(F83 FR-2、FR-6)', (t) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(_harness(three));
    await t.pumpAndSettle();
    await pickSort(t, '代码升序');
    await search(t, 'etf');
    expect(find.text('510300'), findsOneWidget);
    expect(find.text('600519'), findsNothing);
    await t.tap(find.byTooltip('清除搜索'));
    await t.pumpAndSettle();
    expect(visualOrder(t, byMv), ['510300', '600519', 'AAPL']);
    expect(find.text('代码升序'), findsOneWidget);
  });
  testWidgets('页面重新建立回到默认(F83 FR-6)', (t) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(_harness(three));
    await t.pumpAndSettle();
    await pickSort(t, '盈亏降序');
    await t.pumpWidget(_harness(three, key: const ValueKey('reborn')));
    await t.pumpAndSettle();
    expect(find.text('3 笔 · 按市值'), findsOneWidget);
    expect(visualOrder(t, byMv), byMv);
  });
  testWidgets('窄窗口:搜索行放得下', (t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(_harness(three));
    await t.pumpAndSettle();
    // 上面的统计四格在 390 宽下本来就竖向溢出几像素(改之前就有的版面问题,与本票无关,已登记候选 backlog):
    // 照 F82 窄窗口用例的办法把溢出异常取走,再查搜索行自己——清除钮出来、菜单开过之后都不报错。
    while (t.takeException() != null) {}
    await search(t, 'etf');
    await pickSort(t, '代码升序');
    expect(t.takeException(), isNull);
    expect(find.byType(SearchField), findsOneWidget);
    expect(find.byKey(const ValueKey('sortControl')), findsOneWidget);
  });
}
