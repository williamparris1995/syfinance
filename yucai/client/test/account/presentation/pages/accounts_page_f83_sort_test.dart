// F83 任务 4 — 账户页排序的页面测试(FR-1、FR-2、FR-3、FR-6):搜索行右端的排序
// 控件;选了排序之后整张表平铺(没有组标题和小计);余额先换算到首选货币再比;
// 排序是页面自己的状态,和筛选、搜索一起用,页面重新建立时回到默认。
//
// harness、替身照 accounts_page_test.dart 抄,页面部件多一个 key 参数:同一个
// harness 再 pumpWidget 一次 State 会留着,换 key 才是「页面重新建立」。
// 排序控件、名称比较是任务 1、2 的产物,这里只经页面间接用到。
import 'package:dartz/dartz.dart' as dartz;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';

import 'package:yucai_client/account/domain/entities/account_entity.dart';
import 'package:yucai_client/account/domain/repositories/account_repository.dart';
import 'package:yucai_client/account/domain/usecases/create_account_usecase.dart';
import 'package:yucai_client/account/domain/usecases/delete_account_usecase.dart';
import 'package:yucai_client/account/domain/usecases/get_account_usecase.dart';
import 'package:yucai_client/account/domain/usecases/list_accounts_usecase.dart';
import 'package:yucai_client/account/domain/usecases/update_account_usecase.dart';
import 'package:yucai_client/account/domain/value_objects.dart';
import 'package:yucai_client/account/presentation/bloc/account_bloc.dart';
import 'package:yucai_client/account/presentation/pages/accounts_page.dart';
import 'package:yucai_client/core/data_refresh.dart';
import 'package:yucai_client/core/widgets/search_field.dart';
import 'package:yucai_client/currency/presentation/bloc/currency_bloc.dart';
import 'package:yucai_client/currency/presentation/bloc/currency_state.dart';

class _MockList extends Mock implements ListAccountsUseCase {}

class _MockCreate extends Mock implements CreateAccountUseCase {}

class _MockDelete extends Mock implements DeleteAccountUseCase {}

class _MockGet extends Mock implements GetAccountUseCase {}

class _MockUpdate extends Mock implements UpdateAccountUseCase {}

/// Fake CurrencyBloc that holds a fixed state (no async event dispatch needed).
class _FakeCurrencyBloc extends Fake implements CurrencyBloc {
  _FakeCurrencyBloc(this._state);
  final CurrencyState _state;
  @override
  CurrencyState get state => _state;
  @override
  Stream<CurrencyState> get stream => Stream.value(_state);
}

/// 夹具:资产账户。余额落在 currentBalanceCents —— 储蓄、投资、其他资产的卡面
/// 主数字在没有别的字段时都取它;投资账户可以另给市值([investMarketValueCents],
/// 填了正数卡面主数字就是它);货币默认 CNY。
Account _acct(
  String id,
  String name,
  AccountCategory cat,
  int cents, {
  String currency = 'CNY',
  int? investMarketValueCents,
}) => Account(
  id: id,
  name: name,
  accountType: AccountType.asset,
  category: cat,
  currencyCode: currency,
  initialBalanceCents: 0,
  currentBalanceCents: cents,
  investMarketValueCents: investMarketValueCents,
  ownership: Ownership.personal,
  status: AccountStatus.active,
);

/// 七个资产账户,显示值照 spec FR-2:工资卡 ¥128,000.00、储蓄卡 ¥96,480.00、基金账户
/// ¥80,000.00、股票账户 ¥30,000.00、证券账户 ¥11,000.00、应收借款 ¥2,000.00、
/// 零花钱 ¥500.00 —— 卡面值从大到小正好是 a1…a7。基金账户的余额故意和卡面值不同
/// (余额 20,000 元、市值 80,000 元):它的卡面值是市值,不是余额 —— 余额排序按卡面值
/// 比([cardValueOf]),只看余额的话它会掉到股票账户后面。
final seven = [
  _acct('a1', '工资卡', AccountCategory.savings, 12800000),
  _acct('a2', '储蓄卡', AccountCategory.savings, 9648000),
  _acct(
    'a3',
    '基金账户',
    AccountCategory.investment,
    2000000,
    investMarketValueCents: 8000000,
  ),
  _acct('a4', '股票账户', AccountCategory.investment, 3000000),
  _acct('a5', '证券账户', AccountCategory.investment, 1100000),
  _acct('a6', '应收借款', AccountCategory.otherAsset, 200000),
  _acct('a7', '零花钱', AccountCategory.savings, 50000),
];
const names = ['工资卡', '储蓄卡', '基金账户', '股票账户', '证券账户', '应收借款', '零花钱'];

/// 夹具自己的卡面值(分):投资账户填了正数的市值就是市值,否则是余额。期望顺序
/// 都从这里算,不从页面的输出抄。
int cardValueOf(Account a) {
  final mv = a.investMarketValueCents;
  return a.category == AccountCategory.investment && mv != null && mv > 0
      ? mv
      : a.currentBalanceCents;
}

/// 夹具(或其中一部分)按卡面值排出来的名字顺序:[desc] 从大到小,否则从小到大
/// (值没有重复的)。
List<String> byBalance(Iterable<Account> accounts, {required bool desc}) {
  final sorted = [...accounts]
    ..sort(
      (p, q) => desc
          ? cardValueOf(q).compareTo(cardValueOf(p))
          : cardValueOf(p).compareTo(cardValueOf(q)),
    );
  return [for (final a in sorted) a.name];
}

/// 七个名字按拼音升序(照读音排:chu xu、gong zi、gu piao、ji jin、ling hua、
/// ying shou、zheng quan)。
const nameAsc = ['储蓄卡', '工资卡', '股票账户', '基金账户', '零花钱', '应收借款', '证券账户'];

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

Widget _harness(List<Account> accounts, {Key? key}) =>
    _harnessWithCurrency(accounts, const CurrencyState(), key: key);

/// Multi-currency variant: provides a CurrencyBloc pre-seeded with `cstate`
/// (rates/preferred) so the page's `context.watch<CurrencyBloc>()` resolves.
Widget _harnessWithCurrency(
  List<Account> accounts,
  CurrencyState cstate, {
  Key? key,
}) {
  final listUc = _MockList();
  final createUc = _MockCreate();
  final deleteUc = _MockDelete();
  final getUc = _MockGet();
  final updateUc = _MockUpdate();
  when(() => listUc.call()).thenAnswer((_) async => dartz.Right(accounts));
  registerFallbackValue(
    const CreateAccountParams(
      name: '',
      accountType: AccountType.asset,
      category: AccountCategory.savings,
      currencyCode: 'CNY',
      initialBalanceCents: 0,
      ownership: Ownership.personal,
    ),
  );
  registerFallbackValue(const UpdateAccountParams(id: '', version: 0));
  return MaterialApp(
    home: MultiBlocProvider(
      providers: [
        BlocProvider<AccountBloc>(
          create: (_) =>
              AccountBloc(listUc, createUc, deleteUc, getUc, updateUc),
        ),
        BlocProvider<CurrencyBloc>.value(value: _FakeCurrencyBloc(cstate)),
      ],
      child: AccountsPage(key: key),
    ),
  );
}

void main() {
  // 桌面视口:卡片走网格,同一行里的卡片 dy 相同,visualOrder 先比行再比左。
  const size = Size(1400, 900);

  setUp(() {
    // 本页 initState 订阅 DataRefreshNotifier(交易跨 branch 变更后重拉)。
    GetIt.instance.registerLazySingleton<DataRefreshNotifier>(
      DataRefreshNotifier.new,
    );
  });

  tearDown(() {
    GetIt.instance.reset();
  });

  testWidgets('默认:按类别分组,带组标题和小计;控件面写「默认顺序」(F83 FR-1)', (t) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(_harness(seven));
    await t.pumpAndSettle();
    expect(find.text('默认顺序'), findsOneWidget);
    // 「储蓄」「投资」「其他资产」各出现两次:筛选片一次、组标题一次。
    for (final label in ['储蓄', '投资', '其他资产']) {
      expect(find.text(label), findsNWidgets(2), reason: label);
    }
    expect(find.text('3 个账户'), findsNWidgets(2));
    expect(find.text('1 个账户'), findsOneWidget);
    expect(visualOrder(t, names), [
      '工资卡',
      '储蓄卡',
      '零花钱',
      '基金账户',
      '股票账户',
      '证券账户',
      '应收借款',
    ]);
  });

  testWidgets('菜单顺序:「默认顺序」在最前,其后余额、名称各先降后升(F83 design ADR-3)', (t) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(_harness(seven));
    await t.pumpAndSettle();
    await expectMenuOrder(t, ['默认顺序', '余额降序', '余额升序', '名称降序', '名称升序']);
    // Esc 只是关掉菜单:没选东西,面上还是「默认顺序」。
    expect(find.text('默认顺序'), findsOneWidget);
  });

  testWidgets('选「余额降序」:平铺,从大到小,没有组标题;换个排序卡片就换位(F83 FR-1、FR-2)', (t) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(_harness(seven));
    await t.pumpAndSettle();
    await pickSort(t, '余额降序');
    expect(visualOrder(t, names), byBalance(seven, desc: true));
    expect(find.text('3 个账户'), findsNothing);
    expect(find.text('1 个账户'), findsNothing);
    expect(find.text('储蓄'), findsOneWidget, reason: '只剩筛选片');
    // 「从小到大」是「从大到小」倒过来。
    await pickSort(t, '余额升序');
    expect(visualOrder(t, names), byBalance(seven, desc: false));
    // 同一批卡片换成按名称排就换了位置 —— 平铺的是排过的表,不是没排的。
    await pickSort(t, '名称升序');
    expect(visualOrder(t, names), nameAsc);
  });

  testWidgets('选「名称升序」「名称降序」:按拼音平铺(F83 FR-1、FR-3)', (t) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(_harness(seven));
    await t.pumpAndSettle();
    await pickSort(t, '名称升序');
    expect(visualOrder(t, names), nameAsc);
    await pickSort(t, '名称降序');
    expect(visualOrder(t, names), nameAsc.reversed.toList());
  });

  testWidgets('余额先换算到首选货币再排(F83 FR-2)', (t) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    // 汇率以 EUR 为基准:USD → CNY = 7.2 / 0.72 = 10。美元卡 $20,000 合 ¥200,000,大于储蓄卡 ¥96,480;
    // 不换算的话是 2,000,000 分 < 9,648,000 分,顺序反过来。
    await t.pumpWidget(
      _harnessWithCurrency([
        _acct('c1', '储蓄卡', AccountCategory.savings, 9648000),
        _acct('u1', '美元卡', AccountCategory.savings, 2000000, currency: 'USD'),
      ], const CurrencyState(rates: {'USD': 0.72, 'CNY': 7.2})),
    );
    await t.pumpAndSettle();
    await pickSort(t, '余额降序');
    expect(visualOrder(t, ['美元卡', '储蓄卡']), ['美元卡', '储蓄卡']);
  });

  testWidgets('排序和筛选、搜索一起用;排序是页面的状态(F83 FR-2、FR-6)', (t) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(_harness(seven));
    await t.pumpAndSettle();
    // 先记下默认(分组)的样子,下面的「平铺」断言才有得比:每组一个标题、一个计数、
    // 一个小计。
    expect(find.text('投资'), findsNWidgets(2)); // 筛选片 + 组标题
    expect(find.text('3 个账户'), findsNWidgets(2));
    expect(find.textContaining('小计'), findsNWidgets(3));
    // 照 spec FR-2 的场景走。选着「余额降序」,把分类筛选切到「投资」:列表是
    // 基金账户、股票账户、证券账户,仍是余额降序。
    await pickSort(t, '余额降序');
    await t.tap(find.text('投资'));
    await t.pumpAndSettle();
    final invest = byBalance(
      seven.where((a) => a.category == AccountCategory.investment),
      desc: true,
    );
    expect(visualOrder(t, invest), invest);
    // 余额降序下的这几张和默认分组里的先后一样,靠「平铺」区分:组标题、计数、小计
    // 都不在,「投资」只剩筛选片一个。筛选要是把排序冲掉了,分组就回来,这里就红。
    expect(find.text('3 个账户'), findsNothing);
    expect(find.textContaining('小计'), findsNothing);
    expect(find.text('投资'), findsOneWidget);
    // 切回「全部」,再在搜索框输入「卡」并提交:列表是 工资卡、储蓄卡两张,仍是
    // 余额降序。
    await t.tap(find.text('全部'));
    await t.pumpAndSettle();
    await search(t, '卡');
    final ka = byBalance(seven.where((a) => a.name.contains('卡')), desc: true);
    expect(visualOrder(t, ka), ka);
    expect(find.text('零花钱'), findsNothing);
    expect(find.text('2 个账户'), findsNothing);
    expect(find.textContaining('小计'), findsNothing);
    expect(find.text('储蓄'), findsOneWidget); // 只剩筛选片
    expect(find.text('余额降序'), findsOneWidget); // FR-6:换筛选、搜索之后排序还在
    // 清掉搜索:整张表平铺,余额从大到小;没有组标题回来。
    await t.tap(find.byTooltip('清除搜索'));
    await t.pumpAndSettle();
    expect(visualOrder(t, names), byBalance(seven, desc: true));
    for (final label in ['储蓄', '投资', '其他资产']) {
      expect(find.text(label), findsOneWidget, reason: '$label:只剩筛选片');
    }
    expect(find.text('3 个账户'), findsNothing);
    expect(find.text('1 个账户'), findsNothing);
    expect(find.textContaining('小计'), findsNothing);
    // 规格场景到此为止。排序还活着:再换成按名称排,同一批卡片按名称换位。
    await pickSort(t, '名称升序');
    expect(visualOrder(t, names), nameAsc);
  });

  testWidgets('排序选着、搜不到:仍是「该筛选下暂无账户」', (t) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(_harness(seven));
    await t.pumpAndSettle();
    await pickSort(t, '余额降序');
    await search(t, 'zzz');
    expect(find.text('该筛选下暂无账户'), findsOneWidget);
  });

  testWidgets('选回「默认顺序」:分组和小计回来(F83 FR-1)', (t) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(_harness(seven));
    await t.pumpAndSettle();
    await pickSort(t, '余额降序');
    await pickSort(t, '默认顺序');
    expect(find.text('1 个账户'), findsOneWidget);
    expect(visualOrder(t, names), [
      '工资卡',
      '储蓄卡',
      '零花钱',
      '基金账户',
      '股票账户',
      '证券账户',
      '应收借款',
    ]);
  });

  testWidgets('页面重新建立回到默认(F83 FR-6)', (t) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(_harness(seven));
    await t.pumpAndSettle();
    await pickSort(t, '余额降序');
    await t.pumpWidget(_harness(seven, key: const ValueKey('reborn')));
    await t.pumpAndSettle();
    expect(find.text('默认顺序'), findsOneWidget);
    expect(find.text('1 个账户'), findsOneWidget);
  });

  testWidgets('窄窗口:搜索行放得下', (t) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(_harness(seven));
    await t.pumpAndSettle();
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.resetPhysicalSize);
    // 改了视口只是排了一帧,得再推一下才真的按窄宽度布局;溢出的话异常在这里冒出来。
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.byType(SearchField), findsOneWidget);
    expect(find.byKey(const ValueKey('sortControl')), findsOneWidget);
  });
}
