// F81 行上的右键菜单:四项与「复制交易」(spec FR-19、FR-20;design ADR-11)。
//
// 挂法照 context_menu_region_test.dart 的「交易行面」:真页面 + 真 bloc + 仓库
// 替身,路由用占位页(new / :id/edit / :id)。右键用次键按下-抬起。
//
// F82 起这一页接到了页面级组件上:右键落在选中的文字上出选区菜单、落在行上
// 出行菜单,相关的用例在 transactions_page_text_selection_test.dart;这里只
// 留没有选区时的行菜单和「复制交易」。
//
// 这里的测试跑在 Windows 分支上(本机),与设计取证探针同一个分支。

import 'package:dartz/dartz.dart' as dartz;
import 'package:flutter/gestures.dart';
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

class _FakeTxnRepo extends Mock implements TransactionRepository {}

class _FakeAccountRepo extends Mock implements AccountRepository {}

/// 午饭 35.00(现金 → 餐饮),描述里带「午餐」两个字。
Transaction _lunch() => Transaction(
      id: 't-lunch',
      transactionDate: DateTime(2026, 9, 18, 12, 30),
      description: '午餐面条',
      entries: const [
        TransactionEntry(accountId: 'a-food', debitCents: 3500, creditCents: 0),
        TransactionEntry(accountId: 'a-cash', debitCents: 0, creditCents: 3500),
      ],
    );

/// 挂页面,列表里是 [txns]。[onNew] 收到新建表单路由拿到的路由参数。
Future<void> _pumpRows(
  WidgetTester t,
  List<Transaction> txns, {
  void Function(Object? extra)? onNew,
}) async {
  t.view.physicalSize = const Size(1600, 1200);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);

  final txnRepo = _FakeTxnRepo();
  final accountRepo = _FakeAccountRepo();
  when(() => txnRepo.list(any())).thenAnswer(
      (_) async => dartz.Right(ListTransactionsResult(transactions: txns, nextPageToken: '')));
  when(() => accountRepo.list()).thenAnswer((_) async => const dartz.Right([
        Account(
          id: 'a-cash',
          name: '现金',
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
      ]));
  GetIt.instance.allowReassignment = true;
  GetIt.instance.registerSingleton<TransactionRepository>(txnRepo);
  GetIt.instance.registerSingleton<AccountRepository>(accountRepo);
  addTearDown(GetIt.instance.reset);

  final router = GoRouter(initialLocation: '/transactions', routes: [
    GoRoute(
      path: '/transactions',
      builder: (_, __) => BlocProvider<TransactionBloc>(
        create: (_) => TransactionBloc(txnRepo)
          ..add(const LoadTransactionsRequested()),
        child: const TransactionsPage(),
      ),
      routes: [
        GoRoute(
          path: 'new',
          builder: (_, state) {
            onNew?.call(state.extra);
            return const Scaffold(body: Center(child: Text('新建表单占位')));
          },
        ),
        GoRoute(
          path: ':id/edit',
          builder: (_, __) =>
              const Scaffold(body: Center(child: Text('编辑表单占位'))),
        ),
      ],
    ),
  ]);
  await t.pumpWidget(MaterialApp.router(routerConfig: router, theme: AppTheme.light()));
  await t.pumpAndSettle();
}

/// 在 [at] 快速右键(按下就抬起)。
Future<void> _rightClick(WidgetTester t, Offset at) async {
  final gesture = await t.startGesture(at,
      kind: PointerDeviceKind.mouse, buttons: kSecondaryButton);
  await gesture.up();
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
}

Finder _menuItem(String label) => find.text(label);

void main() {
  setUp(() {
    registerFallbackValue(const ListTransactionsParams());
  });

  testWidgets('没有选中:行菜单四项,自上而下是编辑、复制交易、复制备注、删除(FR-20)', (t) async {
    await _pumpRows(t, [_lunch()]);

    await _rightClick(t, t.getRect(find.text('午餐面条')).center);

    for (final label in ['编辑', '复制交易', '复制备注', '删除']) {
      expect(_menuItem(label), findsOneWidget, reason: '行菜单里有「$label」');
    }
    expect(_menuItem('复制'), findsNothing, reason: '没有选区,不弹选区菜单');
    expect(_menuItem('全选'), findsNothing);
    // 顺序。
    final ys = ['编辑', '复制交易', '复制备注', '删除']
        .map((l) => t.getTopLeft(_menuItem(l)).dy)
        .toList();
    expect(ys, orderedEquals(ys.toList()..sort()),
        reason: '四项自上而下:编辑、复制交易、复制备注、删除');
    await t.pumpAndSettle(const Duration(seconds: 5));
  });

  testWidgets('「复制交易」:带着这一笔打开新建表单(FR-19)', (t) async {
    final lunch = _lunch();
    Object? openedWith;
    await _pumpRows(t, [lunch], onNew: (extra) => openedWith = extra);

    await _rightClick(t, t.getRect(find.text('午餐面条')).center);
    await t.tap(_menuItem('复制交易'));
    await t.pumpAndSettle();

    expect(find.text('新建表单占位'), findsOneWidget, reason: '打开的是「记一笔」的新建表单');
    expect(openedWith, same(lunch), reason: '带着这一笔');
  });
}
