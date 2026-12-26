// F84 — 账户详情页「近期交易」换成交易记录页的公共列表(widget 测试,先红后绿)。
//
// 断言口径(spec FR-2 到 FR-8):
//   - 默认首屏:日期降序、按月按日分段,月节头写着整月的笔数与收支小计;取数是
//     列表一次、收支统计一次(NFR-2);
//   - 搜索、排序走 Load 事件(重置第 1 页);按金额排序平铺;
//   - 往下滚接着取(FR-4):列表底沿离视口下沿 400 像素以内取下一批,每批
//     50 笔;搜索、排序、数据刷新回到第一批;
//   - 行上的操作(FR-6):宽表行右键四项,单击与「复制交易」走路由;删除之后
//     本页重取列表、收支统计和账户(FR-7);卡片行只有单击。
//   - 行按栏宽选形态。栏宽是「近期交易」卡片的外宽——与设计实测的 946 / 658 /
//     562 同一把尺。测试夹具里没有侧栏:窗口宽 900 以上(不含 900)左右排,栏宽 =
//     (窗口宽 − 88) × 3 ÷ 5;900 及以下上下排。所以 1440 宽栏宽 811(宽表行),
//     1120 宽 619(卡片行、月节头带小计),1000 宽 547(卡片行、月节头不带小计),
//     390 宽 358。
//
// harness 照 account_detail_page_test.dart(与路由层 `/accounts/:id` 的
// MultiBlocProvider 同款初始化)。示例数据同 spec:演示储蓄卡(a1)上的四笔,
// 日期降序——午饭 12-21、地铁 12-19、工资 12-15、聚餐 11-28。
import 'dart:async';

import 'package:design_kit/design_kit.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';

import 'package:dartz/dartz.dart' as dartz;

import 'package:yucai_client/account/domain/entities/account_entity.dart';
import 'package:yucai_client/account/domain/repositories/account_repository.dart';
import 'package:yucai_client/account/domain/usecases/create_account_usecase.dart';
import 'package:yucai_client/account/domain/usecases/delete_account_usecase.dart';
import 'package:yucai_client/account/domain/usecases/get_account_usecase.dart';
import 'package:yucai_client/account/domain/usecases/list_accounts_usecase.dart';
import 'package:yucai_client/account/domain/usecases/update_account_usecase.dart';
import 'package:yucai_client/account/domain/value_objects.dart';
import 'package:yucai_client/account/presentation/bloc/account_bloc.dart';
import 'package:yucai_client/account/presentation/bloc/account_event.dart';
import 'package:yucai_client/account/presentation/pages/account_detail_page.dart';
import 'package:yucai_client/app/route_observer.dart';
import 'package:yucai_client/core/data_refresh.dart';
import 'package:yucai_client/core/error/failures.dart';
import 'package:yucai_client/core/session_mode/session_mode_tracker.dart';
import 'package:yucai_client/core/widgets/pager_bar.dart';
import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_removal_listener.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_repository.dart';
import 'package:yucai_client/transaction/domain/value_objects.dart';
import 'package:yucai_client/transaction/presentation/bloc/transaction_bloc.dart';
import 'package:yucai_client/transaction/presentation/bloc/transaction_event.dart';
import 'package:yucai_client/transaction/presentation/widgets/filter_bar.dart';
import 'package:yucai_client/transaction/presentation/widgets/settlement_delete_confirm.dart';
import 'package:yucai_client/transaction/presentation/widgets/txn_list.dart';
import 'package:yucai_client/transaction/presentation/widgets/txn_list_rows.dart';

class _MockAccountRepo extends Mock implements AccountRepository {}

class _MockTxnRepo extends Mock implements TransactionRepository {}

/// F77:结清关联查询端口替身(构造照 transactions_page_test.dart 的同名类)。
class _FakeLookup extends Mock implements SettlementTransactionLookup {}

/// F77 结清关联夹具:借入款「银行A」,结清时勾了 3 期。
const _settlementLink = SettlementLink(
  debtId: 'd1',
  debtName: '银行A',
  isReceivable: false,
  settledPeriodCount: 3,
);

class _MockList extends Mock implements ListAccountsUseCase {}

class _MockCreate extends Mock implements CreateAccountUseCase {}

class _MockDelete extends Mock implements DeleteAccountUseCase {}

class _MockGet extends Mock implements GetAccountUseCase {}

class _MockUpdate extends Mock implements UpdateAccountUseCase {}

const _cash = Account(
  id: 'a1',
  name: '演示储蓄卡',
  accountType: AccountType.asset,
  category: AccountCategory.savings,
  currencyCode: 'CNY',
  initialBalanceCents: 0,
  currentBalanceCents: 100000,
  ownership: Ownership.personal,
  status: AccountStatus.active,
);
const _food = Account(
  id: 'a-food',
  name: '餐饮',
  accountType: AccountType.expense,
  category: AccountCategory.otherAsset,
  currencyCode: 'CNY',
  initialBalanceCents: 0,
  currentBalanceCents: 0,
  ownership: Ownership.personal,
  status: AccountStatus.active,
);
const _traffic = Account(
  id: 'a-traffic',
  name: '交通',
  accountType: AccountType.expense,
  category: AccountCategory.otherAsset,
  currencyCode: 'CNY',
  initialBalanceCents: 0,
  currentBalanceCents: 0,
  ownership: Ownership.personal,
  status: AccountStatus.active,
);
const _salaryAcct = Account(
  id: 'a-salary',
  name: '薪水',
  accountType: AccountType.income,
  category: AccountCategory.otherAsset,
  currencyCode: 'CNY',
  initialBalanceCents: 0,
  currentBalanceCents: 0,
  ownership: Ownership.personal,
  status: AccountStatus.active,
);

List<Account> get _accounts => [_cash, _food, _traffic, _salaryAcct];

/// 借 [cat]、贷演示储蓄卡的一笔支出。
Transaction _expense(
  String id,
  String desc,
  DateTime date,
  Account cat,
  int cents,
) => Transaction(
  id: id,
  transactionDate: date,
  description: desc,
  entries: [
    TransactionEntry(accountId: cat.id, debitCents: cents, creditCents: 0),
    TransactionEntry(accountId: _cash.id, debitCents: 0, creditCents: cents),
  ],
);

final _lunch = _expense('t-lunch', '午饭', DateTime(2026, 12, 21), _food, 3500);
final _subway = _expense(
  't-subway',
  '地铁',
  DateTime(2026, 12, 19),
  _traffic,
  600,
);
final _salary = Transaction(
  id: 't-salary',
  transactionDate: DateTime(2026, 12, 15),
  description: '工资',
  entries: const [
    TransactionEntry(accountId: 'a1', debitCents: 1200000, creditCents: 0),
    TransactionEntry(
      accountId: 'a-salary',
      debitCents: 0,
      creditCents: 1200000,
    ),
  ],
);
final _dinner = _expense('t-dinner', '聚餐', DateTime(2026, 11, 28), _food, 4200);

/// 日期降序的四笔。
List<Transaction> get _sample => [_lunch, _subway, _salary, _dinner];

/// 示例数据的合计:12 月 3 笔、收入 12,000.00、支出 41.00;11 月 1 笔、支出 42.00。
const _totals = TxnTotals(
  byMonth: {
    '2026-12': TxnMonthTotals(
      count: 3,
      incomeCents: 1200000,
      expenseCents: 4100,
    ),
    '2026-11': TxnMonthTotals(count: 1, incomeCents: 0, expenseCents: 4200),
  },
  countByDay: {
    '2026-12-21': 1,
    '2026-12-19': 1,
    '2026-12-15': 1,
    '2026-11-28': 1,
  },
);

/// 12 月 9 日到 28 日、每天 4 笔的 80 笔(日期降序;第 0 笔在最晚的 28 日)。
final _eighty = List.generate(
  80,
  (i) => _expense('m$i', '交易 $i', DateTime(2026, 12, 28 - i ~/ 4), _food, 1000),
);

/// 交出去的一页:[token] 是下一页的凭据(没有了是空串)。
ListTransactionsResult _result(
  List<Transaction> rows, {
  String token = '',
  int totalCount = 0,
  TxnTotals? totals,
}) => ListTransactionsResult(
  transactions: rows,
  nextPageToken: token,
  totalCount: totalCount,
  totals: totals,
);

ListTransactionsResult _sampleAnswer(ListTransactionsParams p) =>
    _result(_sample, totalCount: 4, totals: _totals);

double _y(WidgetTester t, String text) => t.getTopLeft(find.text(text)).dy;

/// 自上而下的次序。
List<double> _ys(WidgetTester t, List<String> texts) => [
  for (final s in texts) _y(t, s),
];

/// 第 0 到 [total] - 1 笔:id 是 `t` 加三位序号,描述「交易 i」(不补零),
/// 2026-06-30 起每天 4 笔往前排;借餐饮、贷演示储蓄卡。
List<Transaction> _pagedRows(int total) => List.generate(
  total,
  (i) => _expense(
    't${i.toString().padLeft(3, '0')}',
    '交易 $i',
    DateTime(2026, 6, 30 - i ~/ 4),
    _food,
    1000,
  ),
);

/// 按页交货的回答函数:偏移 = pageToken,按 pageSize 切,token 是下一批的偏移。
ListTransactionsResult Function(ListTransactionsParams) _paged(int total) =>
    (p) {
      final offset = int.tryParse(p.pageToken ?? '') ?? 0;
      final last = offset + p.pageSize;
      final end = last < total ? last : total;
      return _result(
        _pagedRows(total).sublist(offset, end),
        token: end < total ? '$end' : '',
        totalCount: total,
        totals: TxnTotals(
          byMonth: {'2026-06': TxnMonthTotals(count: total)},
          countByDay: const {'2026-06-30': 4},
        ),
      );
    };

/// 装着近期交易的整页滚动区。
Finder _bodyScrollable() => find
    .ancestor(of: find.byType(TxnList), matching: find.byType(Scrollable))
    .first;

/// 列表底沿到视口下沿的距离(逻辑像素):正数 = 列表尾还在视口下面。按全局
/// 坐标量,与页面里 `_gapToListEnd` 同一个口径(列表底沿 − 视口下沿)。
double _gapNow(WidgetTester t) =>
    t.getBottomLeft(find.byType(TxnList)).dy -
    t.getBottomLeft(_bodyScrollable()).dy;

/// 把页面滚到「列表底沿离视口下沿 [gap] 像素」的位置。一次跳到位:滚动途中
/// 量到的是跳之前的位置,只靠停下后的那一次补量触发。
Future<void> parkListEnd(WidgetTester t, double gap) async {
  final pos = t.state<ScrollableState>(_bodyScrollable()).position;
  pos.jumpTo(pos.pixels + (_gapNow(t) - gap));
  await t.pumpAndSettle();
}

/// 在 [at] 快速右键(按下就抬起)。
Future<void> _rightClick(WidgetTester t, Offset at) async {
  final gesture = await t.startGesture(
    at,
    kind: PointerDeviceKind.mouse,
    buttons: kSecondaryButton,
  );
  await gesture.up();
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
}

/// 在 [at] 鼠标左键单击(按下就抬起,不拖动)。
Future<void> _click(WidgetTester t, Offset at) async {
  final gesture = await t.startGesture(
    at,
    kind: PointerDeviceKind.mouse,
    buttons: kPrimaryButton,
  );
  await gesture.up();
  await t.pumpAndSettle();
}

void main() {
  late _MockAccountRepo accountRepo;
  late _MockTxnRepo txnRepo;
  late List<ListTransactionsParams> listParams;
  // 账户、收支统计各被取了几次(桩里记;同一个用例里第二次 verify 会找不到
  // 已经核过的调用)。
  late int accountGets;
  late int summaryGets;

  setUpAll(() {
    registerFallbackValue(const ListTransactionsParams());
    registerFallbackValue(SummaryScope.month);
  });

  setUp(() {
    listParams = [];
    accountGets = 0;
    summaryGets = 0;
    accountRepo = _MockAccountRepo();
    txnRepo = _MockTxnRepo();
    // 详情页 initState 的 _loadAccounts 经 getIt 解析 AccountRepository;
    // 宽表行里右键删除直连仓库也走它。
    GetIt.instance.registerSingleton<AccountRepository>(accountRepo);
    GetIt.instance.registerSingleton<TransactionRepository>(txnRepo);
    // 本页 initState 订阅 DataRefreshNotifier(交易跨 branch 变更后重拉)。
    GetIt.instance.registerLazySingleton<DataRefreshNotifier>(
      DataRefreshNotifier.new,
    );
  });

  tearDown(() {
    GetIt.instance.reset();
  });

  /// 泵页:与路由层 `/accounts/:id` 同款 bloc 初始化(账户详情页自身不发
  /// 初始 list —— 由 provide 方发,页面只读状态 + 驱动筛选事件)。
  /// [routed] 用 MaterialApp.router 代替 MaterialApp(home:),行上的操作
  /// 才有路由可走;细节见 [pumpSuiteRouter]。
  Future<void> pumpSuite(
    WidgetTester t, {
    ListTransactionsResult Function(ListTransactionsParams p)? onList,
    Size window = const Size(1120, 2400),
    Account Function()? account,
    MonthlySummary Function()? summary,
    Future<void> Function(ListTransactionsParams p, int call)? hold,
    bool routed = false,
    void Function(Object? extra)? onNew,
    dartz.Either<Failure, ListTransactionsResult> Function(
      ListTransactionsParams p,
    )?
    onListEither,
  }) async {
    t.view.physicalSize = window;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);

    when(
      () => accountRepo.getById(any()),
    ).thenAnswer((_) async => dartz.Right(account?.call() ?? _cash));
    when(
      () => accountRepo.list(),
    ).thenAnswer((_) async => dartz.Right(_accounts));
    when(
      () => txnRepo.summary(
        any(),
        any(),
        accountId: any(named: 'accountId'),
        scope: any(named: 'scope'),
        day: any(named: 'day'),
      ),
    ).thenAnswer((_) async {
      summaryGets++;
      return dartz.Right(
        summary?.call() ?? const MonthlySummary(year: 2026, month: 12),
      );
    });
    final respond = onList ?? _sampleAnswer;
    when(() => txnRepo.list(any())).thenAnswer((inv) async {
      final p = inv.positionalArguments.first as ListTransactionsParams;
      listParams.add(p);
      // [hold]:第 [call] 次调用(1 起)先等它——把某一次查询挂在闸上。
      if (hold != null) await hold(p, listParams.length);
      // [onListEither]:整份回答自己给(可以让某一次查询失败)。
      return onListEither != null ? onListEither(p) : dartz.Right(respond(p));
    });

    final listUc = _MockList();
    final createUc = _MockCreate();
    final deleteUc = _MockDelete();
    final getUc = _MockGet();
    final updateUc = _MockUpdate();
    when(() => getUc.call(any())).thenAnswer((_) async {
      accountGets++;
      return dartz.Right(account?.call() ?? _cash);
    });
    when(() => listUc.call()).thenAnswer((_) async => dartz.Right(_accounts));

    final providers = MultiBlocProvider(
      providers: [
        BlocProvider<AccountBloc>(
          create: (_) {
            final b = AccountBloc(listUc, createUc, deleteUc, getUc, updateUc);
            b.add(const GetAccountRequested('a1'));
            return b;
          },
        ),
        BlocProvider<TransactionBloc>(
          create: (_) {
            final b = TransactionBloc(txnRepo);
            b.add(
              const LoadTransactionsRequested(
                filter: TxnFilterState(accountId: 'a1'),
                pageSize: txnListPageSize,
              ),
            );
            b.add(
              LoadSummaryRequested(
                year: DateTime.now().year,
                month: DateTime.now().month,
                accountId: 'a1',
              ),
            );
            return b;
          },
        ),
      ],
      child: const AccountDetailPage(id: 'a1'),
    );
    await t.pumpWidget(
      routed
          ? MaterialApp.router(
              routerConfig: GoRouter(
                initialLocation: '/accounts/a1',
                // 与真应用一样挂着账户分支的路由观察者:确认框关掉时
                // 本页会重取一次账户(didPopNext)。
                observers: [accountsRouteObserver],
                routes: [
                  GoRoute(path: '/accounts/:id', builder: (_, __) => providers),
                  GoRoute(
                    path: '/transactions',
                    builder: (_, __) =>
                        const Scaffold(body: Center(child: Text('交易记录页占位'))),
                    routes: [
                      GoRoute(
                        path: 'new',
                        builder: (_, state) {
                          onNew?.call(state.extra);
                          return const Scaffold(
                            body: Center(child: Text('新建表单占位')),
                          );
                        },
                      ),
                      GoRoute(
                        path: ':id',
                        builder: (_, __) =>
                            const Scaffold(body: Center(child: Text('详情占位'))),
                        routes: [
                          GoRoute(
                            path: 'edit',
                            builder: (_, __) => const Scaffold(
                              body: Center(child: Text('编辑表单占位')),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            )
          : MaterialApp(home: providers),
    );
    await t.pumpAndSettle();
  }

  /// 行上的操作要走路由(详情、编辑、新建表单在别的分支上):窗口缺省
  /// 1440 × 1100,这一栏 811 宽,是宽表行。
  Future<void> pumpSuiteRouter(
    WidgetTester t, {
    ListTransactionsResult Function(ListTransactionsParams p)? onList,
    Size window = const Size(1440, 1100),
    Account Function()? account,
    MonthlySummary Function()? summary,
    void Function(Object? extra)? onNew,
  }) => pumpSuite(
    t,
    onList: onList,
    window: window,
    account: account,
    summary: summary,
    onNew: onNew,
    routed: true,
  );

  List<ListTransactionsParams> listCalls() => List.of(listParams);

  /// 在搜索框输入并提交(提交制)。
  Future<void> search(WidgetTester t, String text) async {
    final field = find.descendant(
      of: find.byType(TxnSearchField),
      matching: find.byType(EditableText),
    );
    await t.enterText(field, text);
    await t.testTextInput.receiveAction(TextInputAction.search);
    await t.pumpAndSettle();
  }

  /// 点排序控件(现在显示 [from]),在菜单里选 [to]。
  Future<void> pickSort(
    WidgetTester t,
    String to, {
    String from = '日期降序',
  }) async {
    await t.ensureVisible(find.text(from));
    await t.pumpAndSettle();
    await t.tap(find.text(from));
    await t.pumpAndSettle();
    await t.tap(find.text(to).last);
    await t.pumpAndSettle();
  }

  testWidgets('默认首屏:按日期降序,按月、按日分段;月节头写着整月的笔数与收支小计;页脚写总数', (t) async {
    await pumpSuite(t);
    // 取数:列表一次、收支统计一次(NFR-2)。
    verify(() => txnRepo.list(any())).called(1);
    verify(
      () => txnRepo.summary(
        any(),
        any(),
        accountId: any(named: 'accountId'),
        scope: any(named: 'scope'),
        day: any(named: 'day'),
      ),
    ).called(1);
    const order = [
      '2026 年 12 月',
      '12 月 21 日 · 1 笔',
      '午饭',
      '12 月 19 日 · 1 笔',
      '地铁',
      '12 月 15 日 · 1 笔',
      '工资',
      '2026 年 11 月',
      '11 月 28 日 · 1 笔',
      '聚餐',
    ];
    final ys = _ys(t, order);
    expect(ys, orderedEquals([...ys]..sort()), reason: '自上而下的次序(FR-2)');
    expect(find.text('3 笔'), findsOneWidget);
    expect(find.text('收入 12,000.00'), findsOneWidget);
    expect(find.text('支出 41.00'), findsOneWidget);
    expect(find.text('1 笔'), findsOneWidget);
    expect(find.text('收入 0.00'), findsOneWidget);
    expect(find.text('支出 42.00'), findsOneWidget);
    expect(find.text('已全部加载 · 共 4 笔'), findsOneWidget, reason: '不足一批(FR-4)');
    // 页码条与「本页 N 笔」不再出现。
    expect(find.byType(PagerBar), findsNothing);
    expect(find.textContaining('本页'), findsNothing);
    expect(find.text('第 1 页'), findsNothing);
  });

  testWidgets('日期升序:最早的月份在最上面(FR-2)', (t) async {
    await pumpSuite(
      t,
      onList: (p) => _result(
        p.sortDir == TxnSortDir.asc ? _sample.reversed.toList() : _sample,
        totalCount: 4,
        totals: _totals,
      ),
    );
    await pickSort(t, '日期升序');
    expect(_y(t, '2026 年 11 月'), lessThan(_y(t, '2026 年 12 月')));
  });

  testWidgets('某月 80 笔只加载了 50:月节头写着 80 笔和整月的小计;页脚「已显示 50 笔 · 共 80 笔」', (
    t,
  ) async {
    await pumpSuite(
      t,
      onList: (_) => _result(
        _eighty.take(50).toList(),
        token: 'p2',
        totalCount: 80,
        totals: TxnTotals(
          byMonth: const {
            '2026-12': TxnMonthTotals(
              count: 80,
              incomeCents: 0,
              expenseCents: 80000,
            ),
          },
          countByDay: {
            for (var d = 8; d <= 28; d++)
              '2026-12-${d.toString().padLeft(2, '0')}': 4,
          },
        ),
      ),
    );
    expect(find.text('2026 年 12 月'), findsOneWidget);
    expect(find.text('80 笔'), findsOneWidget);
    expect(find.text('支出 800.00'), findsOneWidget);
    expect(find.text('12 月 28 日 · 4 笔'), findsOneWidget);
    // 16 日只加载到两笔(第 49、50 笔):日表头照样写整月的 4 笔。
    expect(
      find.text('12 月 16 日 · 4 笔'),
      findsOneWidget,
      reason: '笔数取合计,不从已加载的行里数',
    );
    expect(find.byType(TxnCardRow), findsNWidgets(50));
    expect(find.text('已显示 50 笔 · 共 80 笔'), findsOneWidget);
  });

  testWidgets('搜索之后:只剩命中的,月节头的小计跟着变(FR-2)', (t) async {
    await pumpSuite(
      t,
      onList: (p) => p.searchText == '饭'
          ? _result(
              [_lunch],
              totalCount: 1,
              totals: const TxnTotals(
                byMonth: {
                  '2026-12': TxnMonthTotals(
                    count: 1,
                    incomeCents: 0,
                    expenseCents: 3500,
                  ),
                },
                countByDay: {'2026-12-21': 1},
              ),
            )
          : _sampleAnswer(p),
    );
    await search(t, '饭');
    expect(find.text('午饭'), findsOneWidget);
    expect(find.text('地铁'), findsNothing);
    expect(find.text('2026 年 12 月'), findsOneWidget);
    expect(find.text('2026 年 11 月'), findsNothing);
    expect(find.text('1 笔'), findsOneWidget);
    expect(find.text('收入 0.00'), findsOneWidget);
    expect(find.text('支出 35.00'), findsOneWidget);
  });

  testWidgets('按金额排序:没有月节头和日表头,自上而下是工资、聚餐、午饭、地铁(FR-3)', (t) async {
    await pumpSuite(
      t,
      onList: (p) => p.sortKey == TxnSortKey.amount
          ? _result([_salary, _dinner, _lunch, _subway], totalCount: 4)
          : _sampleAnswer(p),
    );
    await pickSort(t, '金额降序');
    expect(find.byType(TxnMonthBand), findsNothing);
    expect(find.byType(TxnDayHeader), findsNothing);
    expect(find.byType(TxnDayBand), findsNothing);
    expect(find.byType(TxnCardRow), findsNWidgets(4));
    final ys = _ys(t, ['工资', '聚餐', '午饭', '地铁']);
    expect(ys, orderedEquals([...ys]..sort()));
  });

  testWidgets('按金额排序(平铺、没有日表头):卡片行上写日期(整功能评审 B-Sp-2)', (t) async {
    final lunchAt = _lunch.copyWith(
      transactionTime: DateTime(2026, 12, 21, 12, 30),
    );
    List<Transaction> bySort(ListTransactionsParams p) =>
        p.sortKey == TxnSortKey.amount
        ? [_salary, _dinner, lunchAt, _subway]
        : [lunchAt, _subway, _salary, _dinner];
    await pumpSuite(
      t,
      onList: (p) => _result(bySort(p), totalCount: 4, totals: _totals),
    );
    // 按日期排序:日期在日表头里,行上只有时间。
    expect(find.text('· 12:30'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(TxnCardRow),
        matching: find.textContaining('12-21'),
      ),
      findsNothing,
    );
    await pickSort(t, '金额降序');
    expect(find.byType(TxnDayHeader), findsNothing);
    expect(find.text('· 12-21 · 12:30'), findsOneWidget, reason: '有时间:日期和时间都写');
    expect(find.text('· 12-15'), findsOneWidget, reason: '没有时间:只写日期');
    expect(find.text('· 12-19'), findsOneWidget);
    expect(find.text('· 11-28'), findsOneWidget);
  });

  testWidgets('外币账户:近期交易的金额跟着账户的币种,列表里没有写死的 ¥(整功能评审 A-Sp-1、B-Sp-1)', (t) async {
    await pumpSuite(t, account: () => _cash.copyWith(currencyCode: 'USD'));
    expect(find.text(r'$35.00'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(TxnList),
        matching: find.textContaining('¥'),
      ),
      findsNothing,
    );
    // 宽表行同样。
    t.view.physicalSize = const Size(1440, 1100);
    await t.pumpAndSettle();
    expect(find.byType(TxnWideRow), findsNWidgets(4));
    expect(find.text(r'$35.00'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(TxnList),
        matching: find.textContaining('¥'),
      ),
      findsNothing,
    );
  });

  testWidgets('行按栏宽走(FR-5):1440 宽是宽表行带表头带;1120 宽是卡片行;1000 宽月节头只写月份和笔数', (
    t,
  ) async {
    await pumpSuite(t, window: const Size(1440, 1100));
    expect(find.byType(TxnTableHeaderBand), findsOneWidget);
    expect(find.byType(TxnWideRow), findsNWidgets(4));
    expect(find.text('12 月 21 日 · 周一 · 1 笔'), findsOneWidget);
    expect(t.takeException(), isNull, reason: '宽表行在这一栏不溢出');

    t.view.physicalSize = const Size(1120, 1100);
    await t.pumpAndSettle();
    expect(find.byType(TxnTableHeaderBand), findsNothing);
    expect(find.byType(TxnCardRow), findsNWidgets(4));
    expect(find.text('12 月 21 日 · 1 笔'), findsOneWidget);
    expect(find.text('收入 12,000.00'), findsOneWidget);
    expect(t.takeException(), isNull);

    t.view.physicalSize = const Size(1000, 1100);
    await t.pumpAndSettle();
    expect(find.text('2026 年 12 月 · 3 笔'), findsOneWidget);
    expect(find.text('收入 12,000.00'), findsNothing);
    expect(t.takeException(), isNull, reason: '卡片行与紧凑月节头在 547 宽不溢出');
  });

  testWidgets('手机宽度 390:卡片行占满一行、在收支统计上方,月节头只写月份和笔数(FR-5、FR-8)', (t) async {
    await pumpSuite(t, window: const Size(390, 2400));
    // 页头、统计行在手机宽度下有存量的溢出,与本票无关(同目录既有用例的做法)。
    t.takeException();
    expect(find.byType(TxnCardRow), findsNWidgets(4));
    expect(find.byType(TxnWideRow), findsNothing);
    expect(find.byType(TxnTableHeaderBand), findsNothing);
    expect(find.text('2026 年 12 月 · 3 笔'), findsOneWidget);
    expect(_y(t, '近期交易'), lessThan(_y(t, '收支统计')));
    final e = t.takeException();
    if (e != null) {
      expect(e.toString(), isNot(contains('txn_list')), reason: '列表自己不溢出');
    }
  });

  testWidgets('栏宽按卡片的外宽量:1080 宽月节头带小计,1320 宽是卡片行,1400 宽是宽表行(FR-5)', (t) async {
    // 卡片 595 宽:到 560,月节头带小计。卡片里面只有 553——按里面的宽度量会
    // 算成紧凑的(设计实测的 1280 窗口就是这样:卡片 562、里面 520)。
    await pumpSuite(t, window: const Size(1080, 2400));
    expect(find.byType(TxnCardRow), findsNWidgets(4));
    expect(find.text('收入 12,000.00'), findsOneWidget);
    expect(find.text('2026 年 12 月 · 3 笔'), findsNothing);
    expect(t.takeException(), isNull, reason: '完整的月节头在 595 宽不溢出');

    // 卡片 739 宽:不到 760(收尾裁定②把线从 720 提上来),卡片行、月节头带小计。
    t.view.physicalSize = const Size(1320, 1100);
    await t.pumpAndSettle();
    expect(find.byType(TxnTableHeaderBand), findsNothing);
    expect(find.byType(TxnCardRow), findsNWidgets(4));
    expect(find.text('收入 12,000.00'), findsOneWidget);
    expect(t.takeException(), isNull, reason: '卡片行在 739 宽不溢出');

    // 卡片 787 宽:到 760,宽表行(里面只有 745)。
    t.view.physicalSize = const Size(1400, 1100);
    await t.pumpAndSettle();
    expect(find.byType(TxnTableHeaderBand), findsOneWidget);
    expect(find.byType(TxnWideRow), findsNWidgets(4));
    expect(t.takeException(), isNull, reason: '宽表行在 787 宽不溢出');
  });

  testWidgets('没有交易:只有搜索框、排序控件和「暂无交易」(FR-8)', (t) async {
    await pumpSuite(t, onList: (_) => _result(const [], totalCount: 0));
    expect(find.text('暂无交易'), findsOneWidget);
    expect(find.byType(TxnListFooter), findsNothing);
    expect(find.byType(TxnTableHeaderBand), findsNothing);
    expect(find.byType(TxnMonthBand), findsNothing);
    expect(find.byType(TxnSearchField), findsOneWidget);
    expect(find.byType(TxnSortControl), findsOneWidget, reason: '排序控件照旧');
  });

  testWidgets('搜索:提交搜索词 → searchText 透传,列表跟着变,重置第 1 页', (t) async {
    await pumpSuite(
      t,
      onList: (p) => p.searchText == '饭'
          ? _result([_lunch], totalCount: 1)
          : _sampleAnswer(p),
    );
    await search(t, '饭');
    expect(find.text('午饭'), findsOneWidget);
    expect(find.text('地铁'), findsNothing);
    expect(listCalls().last.searchText, '饭');
    expect(listCalls().last.pageToken, isNull, reason: '筛选变化重置第 1 页');
  });

  testWidgets('排序:切「金额升序」→ sortKey=amount / sortDir=asc 透传 + 控件回显', (t) async {
    await pumpSuite(t);
    await pickSort(t, '金额升序');
    expect(listCalls().last.sortKey, TxnSortKey.amount);
    expect(listCalls().last.sortDir, TxnSortDir.asc);
    expect(listCalls().last.pageToken, isNull, reason: '排序变化重置第 1 页');
    expect(find.text('金额升序'), findsOneWidget);
  });

  testWidgets('往下滚自动加载:50 → 100 → 120,页脚跟着变;每批 50 笔,带着上一批的 token(FR-4)', (
    t,
  ) async {
    await pumpSuite(t, onList: _paged(120));
    expect(find.byType(TxnCardRow), findsNWidgets(50));
    expect(find.text('已显示 50 笔 · 共 120 笔'), findsOneWidget);
    expect(find.text('6 月 30 日 · 4 笔'), findsOneWidget, reason: '日表头写着整月的数');
    await parkListEnd(t, 450);
    expect(listCalls(), hasLength(1), reason: '列表尾还在 400 以外,不取数');
    await parkListEnd(t, 300);
    expect(listCalls(), hasLength(2));
    expect(listCalls().last.pageToken, '50');
    expect(listCalls().last.pageSize, txnListPageSize);
    expect(find.text('已显示 100 笔 · 共 120 笔'), findsOneWidget);
    await parkListEnd(t, 300);
    expect(listCalls(), hasLength(3));
    expect(listCalls().last.pageToken, '100');
    expect(find.text('已全部加载 · 共 120 笔'), findsOneWidget);
    expect(find.byType(TxnCardRow), findsNWidgets(120));
    await parkListEnd(t, 300);
    expect(listCalls(), hasLength(3), reason: '没有了就不再取');
  });

  testWidgets('跳过列表尾、停在账户信息那一屏不取数;往回滚近列表尾才接着取(FR-4)', (t) async {
    await pumpSuite(t, onList: _paged(120));
    await parkListEnd(t, -600);
    expect(find.text('账户信息'), findsOneWidget);
    expect(listCalls(), hasLength(1), reason: '一步跳过去、列表底沿已经在视口下沿 400 以上');
    await parkListEnd(t, -300);
    expect(listCalls(), hasLength(2), reason: '刚滚过列表尾不到 400,接着取');
  });

  testWidgets('拖着页面往下滚:列表尾到了视口下沿 400 像素以内就接着加载,不用拖到页脚(FR-4)', (t) async {
    await pumpSuite(t, window: const Size(1120, 1100), onList: _paged(60));
    var drags = 0;
    while (listCalls().length == 1 && drags < 40) {
      await t.drag(find.byType(Scrollable).first, const Offset(0, -300));
      await t.pumpAndSettle();
      drags++;
    }
    expect(listCalls(), hasLength(2), reason: '滚了 $drags 次接上了下一批(真指针事件走一遍监听)');
    expect(listCalls().last.pageToken, '50');
    expect(find.text('已全部加载 · 共 60 笔'), findsOneWidget);
  });

  testWidgets('拖着页面还没松手,滚近列表尾就接着取(滚动途中的那一次量)', (t) async {
    await pumpSuite(t, window: const Size(1120, 1100), onList: _paged(60));
    await parkListEnd(t, 450);
    expect(listCalls(), hasLength(1), reason: '列表尾还在 400 以外');
    final finger = await t.startGesture(
      t.getCenter(find.byType(Scrollable).first),
    );
    try {
      for (var i = 0; i < 20 && listCalls().length == 1; i++) {
        await finger.moveBy(const Offset(0, -30));
        await t.pump();
      }
      expect(listCalls(), hasLength(2), reason: '没松手就取了:靠的是滚动途中量的那一次');
    } finally {
      await finger.up();
    }
    await t.pumpAndSettle();
    expect(find.text('已全部加载 · 共 60 笔'), findsOneWidget);
  });

  testWidgets('加载中不重复发', (t) async {
    final gate = Completer<void>();
    // 第二次起的 list 调用挂在闸上:加载途中怎么滚,页面都还在「加载中」
    // (页脚的转圈一直动着,闸关着的时候不能 pumpAndSettle)。
    Future<void> park(double gap) async {
      final pos = t.state<ScrollableState>(_bodyScrollable()).position;
      pos.jumpTo(pos.pixels + (_gapNow(t) - gap));
      await t.pump();
      await t.pump();
    }

    await pumpSuite(
      t,
      onList: _paged(120),
      hold: (p, call) async {
        if (call >= 2) await gate.future;
      },
    );
    await park(300);
    expect(listCalls(), hasLength(2));
    await park(250);
    expect(listCalls(), hasLength(2), reason: '加载途中再滚,不重复取数');
    gate.complete();
    await t.pumpAndSettle();
    expect(find.text('已显示 100 笔 · 共 120 笔'), findsOneWidget);
  });

  testWidgets('接着取失败:写「加载失败」和「重试」,不写「暂无交易」;重试回到第一批(整功能评审 B-St-3)', (t) async {
    final good = _paged(120);
    await pumpSuite(
      t,
      onListEither: (p) => (p.pageToken ?? '').isEmpty
          ? dartz.Right(good(p))
          : const dartz.Left(ServerFailure('数据库不可用')),
    );
    await parkListEnd(t, 300);
    expect(listCalls(), hasLength(2), reason: '接着取的那一批失败');
    expect(find.text('加载失败'), findsOneWidget);
    expect(find.text('数据库不可用'), findsOneWidget);
    expect(find.text('暂无交易'), findsNothing, reason: '取数失败不是没有交易');
    expect(find.byType(TxnCardRow), findsNothing, reason: '状态层追加失败不保留已加载的行');
    await t.ensureVisible(find.text('重试'));
    await t.pumpAndSettle();
    await t.tap(find.text('重试'));
    await t.pumpAndSettle();
    expect(find.byType(TxnCardRow), findsNWidgets(50));
    expect(find.text('已显示 50 笔 · 共 120 笔'), findsOneWidget);
    expect(listCalls().last.pageToken, isNull, reason: '回到第一批');
    expect(listCalls().last.pageSize, txnListPageSize);
    expect(find.text('加载失败'), findsNothing);
  });

  testWidgets('改排序回到第一批(FR-4)', (t) async {
    await pumpSuite(t, onList: _paged(120));
    await parkListEnd(t, 300);
    expect(find.text('已显示 100 笔 · 共 120 笔'), findsOneWidget);
    await pickSort(t, '金额降序');
    expect(listCalls().last.pageToken, isNull);
    expect(listCalls().last.pageSize, txnListPageSize);
    expect(find.byType(TxnCardRow), findsNWidgets(50));
    expect(find.text('已显示 50 笔 · 共 120 笔'), findsOneWidget);
  });

  testWidgets('加载了两批之后改搜索、列表变短:只多取一次,页脚写搜索后的数', (t) async {
    await pumpSuite(
      t,
      onList: (p) => p.searchText == '交易 11'
          ? _result(
              _pagedRows(
                120,
              ).where((x) => x.description.startsWith('交易 11')).toList(),
              totalCount: 11,
            )
          : _paged(120)(p),
    );
    await parkListEnd(t, 300);
    expect(find.byType(TxnCardRow), findsNWidgets(100));
    final before = listCalls().length;
    await search(t, '交易 11');
    expect(find.text('已全部加载 · 共 11 笔'), findsOneWidget);
    expect(find.byType(TxnCardRow), findsNWidgets(11));
    expect(listCalls().length, before + 1);
  });

  testWidgets('搜索、排序、数据刷新都按每批 50 笔要,刷新回到第一批(FR-4、FR-7)', (t) async {
    await pumpSuite(t, onList: _paged(120));
    await search(t, '交易');
    expect(listCalls().last.pageSize, txnListPageSize);
    await pickSort(t, '金额降序');
    expect(listCalls().last.pageSize, txnListPageSize);
    await parkListEnd(t, 300);
    GetIt.instance<DataRefreshNotifier>().bump();
    await t.pumpAndSettle();
    expect(listCalls().last.pageSize, txnListPageSize);
    expect(listCalls().last.pageToken, isNull);
    expect(find.byType(TxnCardRow), findsNWidgets(50));
  });

  testWidgets('宽表行右键:四项,自上而下是编辑、复制交易、复制备注、删除(FR-6)', (t) async {
    await pumpSuiteRouter(t);
    await _rightClick(t, t.getRect(find.text('午饭')).center);
    for (final label in ['编辑', '复制交易', '复制备注', '删除']) {
      expect(find.text(label), findsOneWidget, reason: '行菜单里有「$label」');
    }
    final ys = [
      for (final l in ['编辑', '复制交易', '复制备注', '删除'])
        t.getTopLeft(find.text(l)).dy,
    ];
    expect(ys, orderedEquals([...ys]..sort()));
  });


  // ───────── F77(并入 main 之后):结清交易的行右键 ─────────
  // 账户详情页的「近期交易」与交易记录页共用 TxnWideRow,F77 的结清行为
  // (登录在线置灰、本机弹结清专用确认框)在这一页同样成立;交易记录页那边的
  // 同名用例见 transactions_page_test.dart。名字里的 F77/account 是给变异
  // 核对按名字单独跑用的。

  testWidgets('结清交易、登录在线:「删除」置灰,后面一行写明原因(F77/account-online)', (t) async {
    GetIt.instance.registerSingleton<SessionModeTracker>(
        SessionModeTracker()..isGuest = false);
    final lookup = _FakeLookup();
    GetIt.instance.registerSingleton<SettlementTransactionLookup>(lookup);
    // 只有午饭是结清交易;别的交易一律返回空。
    when(() => lookup.settlementLinkFor(any()))
        .thenAnswer((_) async => null);
    when(() => lookup.settlementLinkFor('t-lunch'))
        .thenAnswer((_) async => _settlementLink);

    await pumpSuiteRouter(t);
    // 在线:初始化每行查一次结清关联。
    verify(() => lookup.settlementLinkFor('t-lunch')).called(1);

    await _rightClick(t, t.getRect(find.text('午饭')).center);
    final region = t.widget<ContextMenuRegion>(find.ancestor(
        of: find.text('午饭'), matching: find.byType(ContextMenuRegion)));
    final deleteAt = region.items.indexWhere((i) => i.label == '删除');
    expect(deleteAt, region.items.length - 2, reason: '「删除」是倒数第二项');
    expect(region.items[deleteAt].enabled, isFalse,
        reason: '查到结清关联 → 置灰');
    expect(region.items[deleteAt + 1].label, kSettlementDeleteOnlineNote);
    expect(region.items[deleteAt + 1].enabled, isFalse, reason: '说明行不可点');
    expect(find.text(kSettlementDeleteOnlineNote), findsOneWidget);

    // 点「删除」不出确认框、不删除。
    await t.tap(find.text('删除').last);
    await t.pumpAndSettle();
    expect(find.text('删除交易'), findsNothing);
    expect(find.text('删除结清交易'), findsNothing);
    verifyNever(() => txnRepo.delete(any()));
  });

  testWidgets('结清交易、本机模式:右键「删除」弹结清专用确认框,确认后走仓库删除(F77/account-local)', (t) async {
    // 本机模式(无 tracker):初始化不查,点「删除」时现查一次。
    final lookup = _FakeLookup();
    GetIt.instance.registerSingleton<SettlementTransactionLookup>(lookup);
    when(() => lookup.settlementLinkFor('t-lunch'))
        .thenAnswer((_) async => _settlementLink);
    when(() => txnRepo.delete('t-lunch'))
        .thenAnswer((_) async => const dartz.Right(null));

    await pumpSuiteRouter(t);
    verifyNever(() => lookup.settlementLinkFor(any()));

    await _rightClick(t, t.getRect(find.text('午饭')).center);
    final region = t.widget<ContextMenuRegion>(find.ancestor(
        of: find.text('午饭'), matching: find.byType(ContextMenuRegion)));
    expect(region.items.where((i) => i.label == '删除').single.enabled, isTrue,
        reason: '本机模式:结清交易也能删(即撤销)');
    expect(region.items.any((i) => i.label == kSettlementDeleteOnlineNote), isFalse);

    await t.tap(find.text('删除'));
    await t.pumpAndSettle();
    verify(() => lookup.settlementLinkFor('t-lunch')).called(1);
    expect(find.text('删除结清交易'), findsOneWidget);
    expect(find.text('删除并撤销结清'), findsOneWidget);

    await t.tap(find.text('删除并撤销结清'));
    await t.pumpAndSettle();
    verify(() => txnRepo.delete('t-lunch')).called(1);
    // 删除成功的提示条有计时器:等它走完。
    await t.pump(const Duration(seconds: 6));
    await t.pumpAndSettle();
  });

  testWidgets('「复制交易」:带着这一笔打开新建表单(FR-6)', (t) async {
    Object? openedWith;
    await pumpSuiteRouter(t, onNew: (extra) => openedWith = extra);
    await _rightClick(t, t.getRect(find.text('午饭')).center);
    await t.tap(find.text('复制交易'));
    await t.pumpAndSettle();
    expect(find.text('新建表单占位'), findsOneWidget);
    expect(openedWith, same(_lunch));
  });

  testWidgets('宽表行单击打开这一笔的详情(FR-6)', (t) async {
    await pumpSuiteRouter(t);
    await _click(t, t.getRect(find.text('午饭')).center);
    expect(find.text('详情占位'), findsOneWidget);
  });

  testWidgets('从菜单删除:这一行消失、页脚更新;列表、收支统计、账户重取,余额和本月支出跟着变(FR-6、FR-7)', (t) async {
    var deleted = false;
    // 页头的余额不带千分位(_fmt):「¥ 1000.00」;删掉午饭后多出 35.00。
    var balance = 100000;
    when(
      () => txnRepo.delete(any()),
    ).thenAnswer((_) async => const dartz.Right(null));
    await pumpSuiteRouter(
      t,
      account: () => _cash.copyWith(currentBalanceCents: balance),
      summary: () => MonthlySummary(
        year: 2026,
        month: 12,
        incomeCents: 0,
        expenseCents: deleted ? 6500 : 10000,
        netCents: deleted ? -6500 : -10000,
      ),
      onList: (_) => deleted
          ? _result(
              [_subway, _salary, _dinner],
              totalCount: 3,
              totals: const TxnTotals(
                byMonth: {
                  '2026-12': TxnMonthTotals(
                    count: 2,
                    incomeCents: 1200000,
                    expenseCents: 600,
                  ),
                  '2026-11': TxnMonthTotals(
                    count: 1,
                    incomeCents: 0,
                    expenseCents: 4200,
                  ),
                },
              ),
            )
          : _result(_sample, totalCount: 4, totals: _totals),
    );
    expect(
      find.text('¥ 1000.00'),
      findsOneWidget,
      reason: '夹具前提:页头余额 1,000.00',
    );
    expect(find.text('¥100.00'), findsOneWidget, reason: '夹具前提:本月支出 100.00');
    final lists = listCalls().length;
    final getIds = accountGets;
    final summaries = summaryGets;

    await t.ensureVisible(find.text('午饭'));
    await t.pumpAndSettle();
    await _rightClick(t, t.getRect(find.text('午饭')).center);
    await t.tap(find.text('删除'));
    await t.pumpAndSettle();
    expect(find.text('删除交易'), findsOneWidget, reason: '同一个确认框');
    deleted = true;
    balance = 103500;
    await t.tap(find.widgetWithText(TextButton, '删除'));
    await t.pumpAndSettle();

    verify(() => txnRepo.delete('t-lunch')).called(1);
    expect(find.text('午饭'), findsNothing);
    expect(find.text('已全部加载 · 共 3 笔'), findsOneWidget);
    // 页头在页面最上面(前面为了让那一行进视口滚过页面):滚回去看。
    t.state<ScrollableState>(_bodyScrollable()).position.jumpTo(0);
    await t.pumpAndSettle();
    expect(find.text('¥ 1035.00'), findsOneWidget, reason: '页头余额跟着变');
    expect(find.text('¥65.00'), findsOneWidget, reason: '本月支出 65.00');
    expect(listCalls().length, lists + 1, reason: '列表重取一次');
    expect(summaryGets, summaries + 1, reason: '收支统计重取');
    // 确认框关掉时本页本来就会重取一次账户(路由观察者的 didPopNext),
    // 所以这里只断言「重取过」,次数不小于一次。
    expect(accountGets, greaterThan(getIds), reason: '账户重取');
    // 删除成功的提示条自己有计时器:等它走完,用例结束时不留下计时中的东西。
    await t.pump(const Duration(seconds: 6));
    await t.pumpAndSettle();
  });

  testWidgets('删到一笔不剩:「近期交易」写「暂无交易」,没有表头带、节头和页脚(FR-8)', (t) async {
    var deleted = false;
    when(
      () => txnRepo.delete(any()),
    ).thenAnswer((_) async => const dartz.Right(null));
    await pumpSuiteRouter(
      t,
      onList: (_) => deleted
          ? _result(const [], totalCount: 0)
          : _result([_lunch], totalCount: 1),
    );
    await _rightClick(t, t.getRect(find.text('午饭')).center);
    await t.tap(find.text('删除'));
    await t.pumpAndSettle();
    deleted = true;
    await t.tap(find.widgetWithText(TextButton, '删除'));
    await t.pumpAndSettle();
    expect(find.text('暂无交易'), findsOneWidget);
    expect(find.byType(TxnTableHeaderBand), findsNothing);
    expect(find.byType(TxnMonthBand), findsNothing);
    expect(find.byType(TxnListFooter), findsNothing);
    await t.pump(const Duration(seconds: 6));
    await t.pumpAndSettle();
  });

  testWidgets('卡片行:右键不出菜单;鼠标单击打开这一笔的详情(FR-6)', (t) async {
    // 这一栏 619 宽,是卡片行。
    await pumpSuiteRouter(t, window: const Size(1120, 2400));
    expect(find.byType(TxnCardRow), findsNWidgets(4), reason: '夹具前提:这一栏是卡片行');
    await _rightClick(t, t.getRect(find.text('午饭')).center);
    expect(find.text('删除'), findsNothing);
    expect(find.text('编辑'), findsNothing);
    expect(find.text('复制'), findsNothing, reason: '也没有选区菜单');
    await _click(t, t.getRect(find.text('午饭')).center);
    expect(find.text('详情占位'), findsOneWidget);
  });
}
