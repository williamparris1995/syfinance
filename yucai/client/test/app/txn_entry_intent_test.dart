// F81 入口意图(spec FR-11 到 FR-15;design ADR-9)。
//
// 两层:路由参数与意图是纯 Dart;页面在「又一次从入口进来」时应用意图是页面级
// 挂法(真 bloc + 仓库替身,改写挂载让已挂着的页面收到新的意图)。「真路由 +
// 真壳」的用例在 test/app/router_test.dart(那里已有整套壳的挂法)。
import 'dart:async';

import 'package:dartz/dartz.dart' as dartz;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:yucai_client/account/domain/entities/account_entity.dart';
import 'package:yucai_client/account/domain/repositories/account_repository.dart';
import 'package:yucai_client/account/domain/value_objects.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_repository.dart';
import 'package:yucai_client/transaction/domain/txn_range.dart';
import 'package:yucai_client/transaction/domain/value_objects.dart';
import 'package:yucai_client/transaction/presentation/bloc/transaction_bloc.dart';
import 'package:yucai_client/transaction/presentation/bloc/transaction_event.dart';
import 'package:yucai_client/transaction/presentation/pages/transactions_page.dart';
import 'package:yucai_client/transaction/presentation/txn_entry_intent.dart';
import 'package:yucai_client/transaction/presentation/widgets/filter_bar.dart';

class _FakeTxnRepo extends Mock implements TransactionRepository {}

class _FakeAccountRepo extends Mock implements AccountRepository {}

const _cash = Account(
  id: 'a1',
  name: '现金',
  accountType: AccountType.asset,
  category: AccountCategory.savings,
  currencyCode: 'CNY',
  initialBalanceCents: 0,
  currentBalanceCents: 0,
  ownership: Ownership.personal,
  status: AccountStatus.active,
);

/// 照路由层的挂法:bloc 先发首查(筛选取自意图),页面带着同一个意图挂上。
/// 记下仓库收到的每一次列表查询参数。[loadAccounts] 是账户仓库的回答(缺省
/// 只有「现金」一个账户),可以卡住不答来看选项没回来时的那一帧。
class _Rig {
  _Rig({Future<List<Account>> Function()? loadAccounts}) {
    when(() => repo.list(any())).thenAnswer((inv) async {
      calls.add(inv.positionalArguments.single as ListTransactionsParams);
      return const dartz.Right(
          ListTransactionsResult(transactions: [], nextPageToken: ''));
    });
    when(() => accountRepo.list()).thenAnswer((_) async =>
        dartz.Right(await (loadAccounts ?? () async => [_cash])()));
  }

  final repo = _FakeTxnRepo();
  final accountRepo = _FakeAccountRepo();
  final calls = <ListTransactionsParams>[];
  late final TransactionBloc bloc = TransactionBloc(repo);
}

Widget _host(_Rig rig, TxnEntryIntent? intent) => MaterialApp(
      home: Scaffold(
        body: RepositoryProvider<AccountRepository>.value(
          value: rig.accountRepo,
          child: BlocProvider<TransactionBloc>.value(
            value: rig.bloc,
            child: TransactionsPage(entryIntent: intent),
          ),
        ),
      ),
    );

Future<void> _settle(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 100));
  await t.pump();
}

/// [settle] 为 false 时只泵两帧就返回(选项还没回来时的那一帧要看)。
Future<_Rig> _mount(
  WidgetTester t,
  TxnEntryIntent? intent, {
  Future<List<Account>> Function()? loadAccounts,
  bool settle = true,
}) async {
  t.view.physicalSize = const Size(1440, 900);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);

  final rig = _Rig(loadAccounts: loadAccounts);
  rig.bloc.add(LoadTransactionsRequested(
      filter: intent?.filter ?? TxnFilterState.listPageDefault,
      pageSize: TransactionsPage.listPageSize));
  await t.pumpWidget(_host(rig, intent));
  if (settle) {
    await _settle(t);
  } else {
    await t.pump();
    await t.pump();
  }
  return rig;
}

/// 已挂着的页面收到新的意图(路由层的构建函数重跑一次)。
Future<void> _resent(WidgetTester t, _Rig rig, TxnEntryIntent? intent) async {
  await t.pumpWidget(_host(rig, intent));
  await _settle(t);
}

void main() {
  setUp(() {
    registerFallbackValue(const ListTransactionsParams());
  });

  group('路由参数', () {
    test('首页入口:entry 是 resetThisMonth,不带账户与标签;每次的序号都是新的',
        () {
      final first = txnEntryResetThisMonthExtra();
      final second = txnEntryResetThisMonthExtra();
      expect(first.keys.toSet(), {'entry', 'nonce'});
      expect(first['entry'], 'resetThisMonth');
      expect(second['nonce'], isNot(first['nonce']));
    });

    test('账户详情页入口:entry 是 account,带该账户;每次的序号都是新的', () {
      final first = txnEntryForAccountExtra('a1');
      final second = txnEntryForAccountExtra('a1');
      expect(first.keys.toSet(), {'entry', 'accountId', 'nonce'});
      expect(first['entry'], 'account');
      expect(first['accountId'], 'a1');
      expect(second['nonce'], isNot(first['nonce']));
    });
  });

  group('路由参数翻译成意图', () {
    test('没有参数、不是映射、映射里没有意图:没有意图', () {
      expect(txnEntryIntentOf(null), isNull);
      expect(txnEntryIntentOf('x'), isNull);
      expect(txnEntryIntentOf(<String, Object?>{}), isNull);
      // 只带 accountId 的映射不是入口意图(F81 起账户入口带 entry 标记)。
      expect(txnEntryIntentOf({'accountId': 'a1'}), isNull);
    });

    test('首页入口、账户入口、标签入口三种', () {
      final reset = txnEntryIntentOf(txnEntryResetThisMonthExtra())!;
      expect(reset.kind, TxnEntryKind.resetThisMonth);
      expect(reset.accountId, isNull);
      expect(reset.tagId, isNull);

      final account = txnEntryIntentOf(txnEntryForAccountExtra('a1'))!;
      expect(account.kind, TxnEntryKind.account);
      expect(account.accountId, 'a1');
      expect(account.tagId, isNull);

      final tag = txnEntryIntentOf({'tagId': 'tag-1'})!;
      expect(tag.kind, TxnEntryKind.tag);
      expect(tag.tagId, 'tag-1');
      expect(tag.accountId, isNull);
    });

    test('序号从路由参数里带过来;没有序号或不是整数:按 0', () {
      expect(txnEntryIntentOf({'entry': 'resetThisMonth', 'nonce': 9})!.nonce, 9);
      expect(txnEntryIntentOf({'entry': 'resetThisMonth'})!.nonce, 0);
      expect(txnEntryIntentOf({'entry': 'resetThisMonth', 'nonce': '9'})!.nonce, 0);
    });

    test('账户入口不带账户、entry 是不认识的值:没有意图', () {
      expect(txnEntryIntentOf({'entry': 'account'}), isNull);
      expect(txnEntryIntentOf({'entry': 'account', 'accountId': ''}), isNull);
      expect(txnEntryIntentOf({'entry': 'whatever', 'nonce': 3}), isNull);
      expect(txnEntryIntentOf({'tagId': ''}), isNull);
    });
  });

  group('意图对应的筛选', () {
    test('重置为本月:就是交易记录页自己的缺省', () {
      final filter = txnEntryIntentOf(txnEntryResetThisMonthExtra())!.filter;
      expect(filter.sameSelection(TxnFilterState.listPageDefault), isTrue);
      expect(filter.range, const TxnRange.preset(TxnRangePreset.thisMonth));
      expect(filter.accountId, isNull);
      expect(filter.tagId, isNull);
    });

    test('该账户加本月:其余不限', () {
      final filter = txnEntryIntentOf(txnEntryForAccountExtra('a1'))!.filter;
      expect(filter.accountId, 'a1');
      expect(filter.range, const TxnRange.preset(TxnRangePreset.thisMonth));
      expect(filter.type, TxnTypeFilter.all);
      expect(filter.tagId, isNull);
      expect(filter.category, isNull);
      expect(filter.searchText, isNull);
      expect(filter.sortKey, TxnSortKey.date);
      expect(filter.sortDir, TxnSortDir.desc);
    });

    test('该标签加全部时间:其余不限', () {
      final filter = txnEntryIntentOf({'tagId': 'tag-1'})!.filter;
      expect(filter.tagId, 'tag-1');
      expect(filter.range, TxnRange.allTime);
      expect(filter.accountId, isNull);
      expect(filter.type, TxnTypeFilter.all);
    });
  });

  group('页面应用意图', () {
    testWidgets('挂载:只记下序号,不另发查询(首查由路由层发)', (t) async {
      final rig = await _mount(
          t, const TxnEntryIntent(kind: TxnEntryKind.account, accountId: 'a1'));
      expect(rig.calls, hasLength(1));
      expect(rig.calls.single.accountId, 'a1');
      // 账户选项是异步取的:带着账户筛选挂载的那一帧下拉不出错,取回来后显示
      // 账户名。
      expect(find.text('现金'), findsOneWidget);
    });

    testWidgets('同一个意图又送一遍(序号相同):不发查询', (t) async {
      final rig = await _mount(
          t, const TxnEntryIntent(kind: TxnEntryKind.resetThisMonth, nonce: 7));
      await _resent(
          t, rig, const TxnEntryIntent(kind: TxnEntryKind.resetThisMonth, nonce: 7));
      expect(rig.calls, hasLength(1));
    });

    testWidgets('又从入口进来一次(序号不同):按新意图的筛选重新加载', (t) async {
      final rig = await _mount(
          t, const TxnEntryIntent(kind: TxnEntryKind.resetThisMonth, nonce: 7));
      // 期间用户在页面上改过筛选。
      rig.bloc.add(const LoadTransactionsRequested(
          filter: TxnFilterState(
              range: TxnRange.allTime,
              type: TxnTypeFilter.expense,
              tagId: 't9'),
          pageSize: TransactionsPage.listPageSize));
      await _settle(t);
      expect(rig.calls, hasLength(2));

      await _resent(
          t,
          rig,
          const TxnEntryIntent(
              kind: TxnEntryKind.account, accountId: 'a1', nonce: 8));

      expect(rig.calls, hasLength(3));
      final now = DateTime.now();
      final last = rig.calls.last;
      expect(last.accountId, 'a1');
      expect(last.dateFrom, DateTime(now.year, now.month, 1));
      expect(last.dateTo, DateTime(now.year, now.month + 1, 0));
      expect(last.typeFilter, isNull, reason: '去掉其余筛选:类型回到全部');
      expect(last.tagId, isNull, reason: '去掉其余筛选:标签清空');
      expect(last.searchText, isNull);
      expect(last.withTotals, isTrue, reason: '重载与首查同口径,带合计');
      expect(last.pageSize, TransactionsPage.listPageSize);
      expect(find.text('本月 · 共 0 笔'), findsOneWidget,
          reason: '页面跟着新状态走');

      // 这个新意图再送一遍(序号还是 8):不发查询。
      await _resent(
          t,
          rig,
          const TxnEntryIntent(
              kind: TxnEntryKind.account, accountId: 'a1', nonce: 8));
      expect(rig.calls, hasLength(3));
    });

    testWidgets('没有意图(侧栏进入、命令面板):不发查询', (t) async {
      final rig = await _mount(
          t, const TxnEntryIntent(kind: TxnEntryKind.account, accountId: 'a1'));
      await _resent(t, rig, null);
      expect(rig.calls, hasLength(1));
    });

    testWidgets('挂载时没有意图,之后从入口进来:按意图加载', (t) async {
      final rig = await _mount(t, null);
      await _resent(
          t, rig, const TxnEntryIntent(kind: TxnEntryKind.tag, tagId: 'tag-1'));
      expect(rig.calls, hasLength(2));
      expect(rig.calls.last.tagId, 'tag-1');
      expect(rig.calls.last.dateFrom, isNull, reason: '标签入口的范围是全部时间');
      expect(rig.calls.last.dateTo, isNull);
    });
  });

  // 账户入口带来的筛选里有账户;账户下拉要求选中的值在选项里,而选项是异步
  // 取的。
  group('带着账户筛选挂载时的账户下拉', () {
    testWidgets('账户选项还没回来:下拉先写占位,不出错;回来后写账户名', (t) async {
      final gate = Completer<void>();
      await _mount(
          t,
          const TxnEntryIntent(kind: TxnEntryKind.account, accountId: 'a1'),
          loadAccounts: () async {
            await gate.future;
            return [_cash];
          },
          settle: false);

      expect(find.text('…'), findsOneWidget, reason: '选项没回来之前先写占位');
      expect(t.takeException(), isNull);

      gate.complete();
      await _settle(t);
      expect(find.text('现金'), findsOneWidget);
      expect(find.text('…'), findsNothing);
    });

    testWidgets('选中的账户不在可选范围里(载体户):下拉写它的账户名', (t) async {
      final carrier =
          _cash.copyWith(id: 'c9', name: '卡贷载体', isSystem: true);
      await _mount(
          t,
          const TxnEntryIntent(
              kind: TxnEntryKind.account, accountId: 'c9'),
          loadAccounts: () async => [_cash, carrier]);

      expect(find.text('卡贷载体'), findsOneWidget);
      expect(find.text('…'), findsNothing);
    });
  });
}
