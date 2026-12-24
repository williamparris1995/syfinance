// F84 — 账户详情页「近期交易」换成交易记录页的公共列表(widget 测试,先红后绿)。
//
// 断言口径(spec FR-2 到 FR-8):
//   - 默认首屏:日期降序、按月按日分段,月节头写着整月的笔数与收支小计;取数是
//     列表一次、收支统计一次(NFR-2);
//   - 搜索、排序走 Load 事件(重置第 1 页);按金额排序平铺;
//   - 往下滚接着取(FR-4):列表底沿离视口下沿 400 像素以内取下一批,每批
//     50 笔;搜索、排序、数据刷新回到第一批;
//   - 行按栏宽选形态。测试夹具里没有侧栏:窗口宽 900 以上左右排,栏宽 =
//     (窗口宽 − 88) × 3 ÷ 5 − 42;900 以下上下排。所以 1440 宽栏宽 769(宽表行),
//     1120 宽 577(卡片行、月节头带小计),1000 宽 505(卡片行、月节头不带小计),
//     390 宽 316。
//
// harness 照 account_detail_page_test.dart(与路由层 `/accounts/:id` 的
// MultiBlocProvider 同款初始化)。示例数据同 spec:演示储蓄卡(a1)上的四笔,
// 日期降序——午饭 12-21、地铁 12-19、工资 12-15、聚餐 11-28。
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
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
import 'package:yucai_client/core/data_refresh.dart';
import 'package:yucai_client/core/widgets/pager_bar.dart';
import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_repository.dart';
import 'package:yucai_client/transaction/domain/value_objects.dart';
import 'package:yucai_client/transaction/presentation/bloc/transaction_bloc.dart';
import 'package:yucai_client/transaction/presentation/bloc/transaction_event.dart';
import 'package:yucai_client/transaction/presentation/widgets/filter_bar.dart';
import 'package:yucai_client/transaction/presentation/widgets/txn_list.dart';
import 'package:yucai_client/transaction/presentation/widgets/txn_list_rows.dart';

class _MockAccountRepo extends Mock implements AccountRepository {}

class _MockTxnRepo extends Mock implements TransactionRepository {}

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

/// 12 月 8 日到 28 日、每天 4 笔的 80 笔(日期降序)。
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
    (i) => _expense('t${i.toString().padLeft(3, '0')}', '交易 $i',
        DateTime(2026, 6, 30 - i ~/ 4), _food, 1000));

/// 按页交货的回答函数:偏移 = pageToken,按 pageSize 切,token 是下一批的偏移。
ListTransactionsResult Function(ListTransactionsParams) _paged(int total) =>
    (p) {
      final offset = int.tryParse(p.pageToken ?? '') ?? 0;
      final last = offset + p.pageSize;
      final end = last < total ? last : total;
      return _result(_pagedRows(total).sublist(offset, end),
          token: end < total ? '$end' : '',
          totalCount: total,
          totals: TxnTotals(
              byMonth: {'2026-06': TxnMonthTotals(count: total)},
              countByDay: const {'2026-06-30': 4}));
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

void main() {
  late _MockAccountRepo accountRepo;
  late _MockTxnRepo txnRepo;
  late List<ListTransactionsParams> listParams;

  setUpAll(() {
    registerFallbackValue(const ListTransactionsParams());
    registerFallbackValue(SummaryScope.month);
  });

  setUp(() {
    listParams = [];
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
  Future<void> pumpSuite(
    WidgetTester t, {
    ListTransactionsResult Function(ListTransactionsParams p)? onList,
    Size window = const Size(1120, 2400),
    Account Function()? account,
    MonthlySummary Function()? summary,
    Future<void> Function(ListTransactionsParams p, int call)? hold,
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
    ).thenAnswer(
      (_) async => dartz.Right(
        summary?.call() ?? const MonthlySummary(year: 2026, month: 12),
      ),
    );
    final respond = onList ?? _sampleAnswer;
    when(() => txnRepo.list(any())).thenAnswer((inv) async {
      final p = inv.positionalArguments.first as ListTransactionsParams;
      listParams.add(p);
      // [hold]:第 [call] 次调用(1 起)先等它——把某一次查询挂在闸上。
      if (hold != null) await hold(p, listParams.length);
      return dartz.Right(respond(p));
    });

    final listUc = _MockList();
    final createUc = _MockCreate();
    final deleteUc = _MockDelete();
    final getUc = _MockGet();
    final updateUc = _MockUpdate();
    when(
      () => getUc.call(any()),
    ).thenAnswer((_) async => dartz.Right(account?.call() ?? _cash));
    when(() => listUc.call()).thenAnswer((_) async => dartz.Right(_accounts));

    await t.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<AccountBloc>(
              create: (_) {
                final b = AccountBloc(
                  listUc,
                  createUc,
                  deleteUc,
                  getUc,
                  updateUc,
                );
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
        ),
      ),
    );
    await t.pumpAndSettle();
  }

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
    expect(t.takeException(), isNull, reason: '卡片行与紧凑月节头在 505 宽不溢出');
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

  testWidgets('没有交易:只有搜索框、排序控件和「暂无交易」(FR-8)', (t) async {
    await pumpSuite(t, onList: (_) => _result(const [], totalCount: 0));
    expect(find.text('暂无交易'), findsOneWidget);
    expect(find.byType(TxnListFooter), findsNothing);
    expect(find.byType(TxnTableHeaderBand), findsNothing);
    expect(find.byType(TxnMonthBand), findsNothing);
    expect(find.byType(TxnSearchField), findsOneWidget);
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

  testWidgets('往下滚自动加载:50 → 100 → 120,页脚跟着变;每批 50 笔,带着上一批的 token(FR-4)',
      (t) async {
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

  testWidgets('跳过列表尾、停在账户信息那一屏不取数;往回滚近列表尾才接着取(FR-4)',
      (t) async {
    await pumpSuite(t, onList: _paged(120));
    await parkListEnd(t, -600);
    expect(find.text('账户信息'), findsOneWidget);
    expect(listCalls(), hasLength(1), reason: '一步跳过去、列表底沿已经在视口下沿 400 以上');
    await parkListEnd(t, -300);
    expect(listCalls(), hasLength(2), reason: '刚滚过列表尾不到 400,接着取');
  });

  testWidgets('拖着页面往下滚:列表尾到了视口下沿 400 像素以内就接着加载,不用拖到页脚(FR-4)',
      (t) async {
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

    await pumpSuite(t, onList: _paged(120), hold: (p, call) async {
      if (call >= 2) await gate.future;
    });
    await park(300);
    expect(listCalls(), hasLength(2));
    await park(250);
    expect(listCalls(), hasLength(2), reason: '加载途中再滚,不重复取数');
    gate.complete();
    await t.pumpAndSettle();
    expect(find.text('已显示 100 笔 · 共 120 笔'), findsOneWidget);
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
    await pumpSuite(t,
        onList: (p) => p.searchText == '交易 11'
            ? _result(
                _pagedRows(120)
                    .where((x) => x.description.startsWith('交易 11'))
                    .toList(),
                totalCount: 11)
            : _paged(120)(p));
    await parkListEnd(t, 300);
    expect(find.byType(TxnCardRow), findsNWidgets(100));
    final before = listCalls().length;
    await search(t, '交易 11');
    expect(find.text('已全部加载 · 共 11 笔'), findsOneWidget);
    expect(find.byType(TxnCardRow), findsNWidgets(11));
    expect(listCalls().length, before + 1);
  });

  testWidgets('搜索、排序、数据刷新都按每批 50 笔要,刷新回到第一批(FR-4、FR-7)',
      (t) async {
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
}
