// 交易记录页测试的共用夹具(F82):真页面 + 真 bloc + 用例替身,列表每五十笔一
// 页。选中与复制的用例(transactions_page_text_selection_test.dart)、拖选耗时
// (selection_update_perf_test.dart)、深浅色选中可见
// (selection_theme_visibility_test.dart)三个文件共用这一份。
//
// 鼠标、触摸的手势助手在 core/selection/selection_test_support.dart。
import 'dart:math' as math;

import 'package:dartz/dartz.dart' as dartz;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';

import 'package:yucai_client/account/domain/entities/account_entity.dart';
import 'package:yucai_client/account/domain/repositories/account_repository.dart';
import 'package:yucai_client/account/domain/value_objects.dart';
import 'package:yucai_client/core/theme/app_theme.dart';
import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_repository.dart';
import 'package:yucai_client/transaction/domain/value_objects.dart';
import 'package:yucai_client/transaction/presentation/bloc/transaction_bloc.dart';
import 'package:yucai_client/transaction/presentation/bloc/transaction_event.dart';
import 'package:yucai_client/transaction/presentation/pages/transactions_page.dart';

import '../../../core/selection/selection_test_support.dart';

class FakeTxnRepo extends Mock implements TransactionRepository {}

class FakeAccountRepo extends Mock implements AccountRepository {}

/// 示例数据的合计:两笔支出共 ¥63.00,12-12、12-13 各一笔(日表头上的笔数取它)。
const TxnTotals sampleTotals = TxnTotals(
  expenseCents: 6300,
  activeDays: 2,
  dailyAvgCents: -3150,
  byMonth: {
    '2026-12': TxnMonthTotals(count: 2, incomeCents: 0, expenseCents: 6300),
  },
  countByDay: {'2026-12-12': 1, '2026-12-13': 1},
);

/// 列表接口被调用的参数:数取了几页。
List<ListTransactionsParams> txnListCalls = <ListTransactionsParams>[];

/// 招行卡上的一笔支出,借 [expense]、贷招行卡;[time] 是手机卡片上显示的时分。
Transaction sampleExpense(
  String id,
  String desc,
  int day,
  int hour,
  String expense,
  int cents, {
  DateTime? time,
}) =>
    Transaction(
      id: id,
      transactionDate: DateTime(2026, 12, day, hour),
      transactionTime: time,
      description: desc,
      entries: [
        TransactionEntry(accountId: expense, debitCents: cents, creditCents: 0),
        TransactionEntry(accountId: 'a-cmb', debitCents: 0, creditCents: cents),
      ],
    );

/// 「午餐」:12-12 12:30,餐饮,¥35.00。
Transaction lunchTxn() => sampleExpense('t-lunch', '午餐', 12, 12, 'a-food', 3500,
    time: DateTime(2026, 12, 12, 12, 30));

/// 「打车」:12-13 08:00,交通,¥28.00。
Transaction taxiTxn() => sampleExpense('t-dache', '打车', 13, 8, 'a-traffic', 2800);

/// 第 [i] 笔(全选、分页用):12 月 1 + i ~/ 10 日,描述「第 i 笔」。
Transaction numberedTxn(int i) => Transaction(
      id: 'g-$i',
      transactionDate: DateTime(2026, 12, 1 + i ~/ 10, 8 + i % 10),
      description: '第 $i 笔',
      entries: const [
        TransactionEntry(accountId: 'a-food', debitCents: 1000, creditCents: 0),
        TransactionEntry(accountId: 'a-cmb', debitCents: 0, creditCents: 1000),
      ],
    );

/// 日期从早到晚的 [count] 笔(列表按日期倒序显示时交上去的次序无所谓,这里
/// 每页五十笔、页码小的在前面)。
List<Transaction> numberedTxns(int count) =>
    <Transaction>[for (int i = 1; i <= count; i++) numberedTxn(i)];

/// 挂交易记录页。[rows] 每页 [pageSize] 笔交给页面(缺省照页面的每页五十笔;一次
/// 交得多,就不用逐页滚动取回);之后从 [rows] 里删掉一行,页面重新取列表时就没有
/// 那一行了。[theme] 是应用主题,不给就是浅色。返回仓库替身(有的用例还要给它桩
/// 别的方法)。
Future<FakeTxnRepo> pumpTransactionsPage(
  WidgetTester t, {
  required List<Transaction> rows,
  Size window = const Size(1440, 1100),
  int pageSize = TransactionsPage.listPageSize,
  TxnTotals? totals,
  ThemeData? theme,
}) async {
  t.view.physicalSize = window;
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  installClipboardMock(t);
  resumeLifecycle(t);

  final txnRepo = FakeTxnRepo();
  final accountRepo = FakeAccountRepo();
  txnListCalls = <ListTransactionsParams>[];
  when(() => txnRepo.list(any())).thenAnswer((invocation) async {
    final p = invocation.positionalArguments.single as ListTransactionsParams;
    txnListCalls.add(p);
    final String token = p.pageToken ?? '';
    final int page = token.isEmpty ? 0 : int.parse(token.substring(1));
    final int start = page * pageSize;
    return dartz.Right(ListTransactionsResult(
      transactions:
          rows.sublist(start, math.min(start + pageSize, rows.length)),
      nextPageToken: start + pageSize < rows.length ? 'p${page + 1}' : '',
      totalCount: rows.length,
      totals: totals,
    ));
  });
  when(() => accountRepo.list()).thenAnswer((_) async => const dartz.Right(
        <Account>[
          Account(
            id: 'a-cmb',
            name: '招行卡',
            accountType: AccountType.asset,
            category: AccountCategory.savings,
            currencyCode: 'CNY',
            initialBalanceCents: 0,
            currentBalanceCents: 0,
            ownership: Ownership.personal,
            status: AccountStatus.active,
          ),
          Account(
            id: 'a-food',
            name: '餐饮',
            accountType: AccountType.expense,
            category: AccountCategory.otherAsset,
            currencyCode: 'CNY',
            initialBalanceCents: 0,
            currentBalanceCents: 0,
            ownership: Ownership.personal,
            status: AccountStatus.active,
          ),
          Account(
            id: 'a-traffic',
            name: '交通',
            accountType: AccountType.expense,
            category: AccountCategory.otherAsset,
            currencyCode: 'CNY',
            initialBalanceCents: 0,
            currentBalanceCents: 0,
            ownership: Ownership.personal,
            status: AccountStatus.active,
          ),
        ],
      ));
  GetIt.instance.allowReassignment = true;
  GetIt.instance.registerSingleton<TransactionRepository>(txnRepo);
  GetIt.instance.registerSingleton<AccountRepository>(accountRepo);
  addTearDown(GetIt.instance.reset);

  final router = GoRouter(initialLocation: '/transactions', routes: <RouteBase>[
    GoRoute(
      path: '/transactions',
      builder: (_, __) => BlocProvider<TransactionBloc>(
        create: (_) => TransactionBloc(txnRepo)
          ..add(const LoadTransactionsRequested(
              pageSize: TransactionsPage.listPageSize)),
        child: const TransactionsPage(),
      ),
      routes: <RouteBase>[
        GoRoute(
          path: ':id',
          builder: (_, __) =>
              const Scaffold(body: Center(child: Text('详情占位'))),
        ),
        GoRoute(
          path: ':id/edit',
          builder: (_, __) =>
              const Scaffold(body: Center(child: Text('编辑表单占位'))),
        ),
      ],
    ),
  ]);
  await t.pumpWidget(MaterialApp.router(
      routerConfig: router, theme: theme ?? AppTheme.light()));
  await t.pumpAndSettle();
  return txnRepo;
}
