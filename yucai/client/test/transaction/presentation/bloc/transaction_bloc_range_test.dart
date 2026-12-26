// F81 时间范围与合计进列表状态(bloc 层,spec FR-1、FR-3、FR-7、FR-8、FR-16、FR-18)。
//
// 契约(照 transaction_bloc_list_query_test.dart 既有模式):
//   - _params 映射:filter.range 按「现在」换算成 dateFrom/dateTo(闭区间);
//     类型一一对应(全部 → 不筛,收入 → income,支出 → expense,转账 → transfer)。
//   - 搜索词、分类、标签、排序照旧透传。
//   - 第一页(Load 事件)带 withTotals,结果里的 totalCount、totals 进状态;
//     滚动加载、翻页、月度汇总盖上来时(已加载、加载更多中)原样携带这两个值。
//   - 总数或合计不同就是不同的状态。
//   - 默认事件的范围是全部时间(账户详情页「近期交易」面板不受影响)。
import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:dartz/dartz.dart' as dartz;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:yucai_client/account/domain/value_objects.dart';
import 'package:yucai_client/core/error/failures.dart';
import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_repository.dart';
import 'package:yucai_client/transaction/domain/txn_range.dart';
import 'package:yucai_client/transaction/domain/value_objects.dart';
import 'package:yucai_client/transaction/presentation/bloc/transaction_bloc.dart';
import 'package:yucai_client/transaction/presentation/bloc/transaction_event.dart';
import 'package:yucai_client/transaction/presentation/bloc/transaction_state.dart';
import 'package:yucai_client/transaction/presentation/widgets/filter_bar.dart';

class _MockTxnRepo extends Mock implements TransactionRepository {}

Transaction _txn(String id) {
  return Transaction(
    id: id,
    transactionDate: DateTime(2026, 12, 10),
    description: '交易 $id',
    entries: const [
      TransactionEntry(accountId: 'a1', debitCents: 5000, creditCents: 0),
      TransactionEntry(accountId: 'a2', debitCents: 0, creditCents: 5000),
    ],
  );
}

const _totals = TxnTotals(
  incomeCents: 800000,
  expenseCents: 341900,
  activeDays: 5,
  dailyAvgCents: 91620,
  byMonth: {
    '2026-12': TxnMonthTotals(count: 8, incomeCents: 800000, expenseCents: 341900),
  },
  countByDay: {'2026-12-10': 2},
);

/// 一页:总数照给,合计只在请求要了的时候给——照真实数据源的约定
/// (`TransactionLocalDataSource.list`:没带 `withTotals` 的请求 `totals` 是
/// null)。替身要是不照这个来,「原样携带合计」与「取响应里的合计」在
/// 测试里就是同一个结果,把实现改成后者也不会红(整功能评审 C-Sp-2)。
dartz.Right<Failure, ListTransactionsResult> _page(List<Transaction> txns,
        {String nextToken = '', int totalCount = 120, bool withTotals = true}) =>
    dartz.Right(ListTransactionsResult(
      transactions: txns,
      nextPageToken: nextToken,
      totalCount: totalCount,
      totals: withTotals ? _totals : null,
    ));

/// 照请求的参数回一页:要不要合计跟着请求走。
dartz.Right<Failure, ListTransactionsResult> _pageFor(
        ListTransactionsParams p, List<Transaction> txns,
        {String nextToken = ''}) =>
    _page(txns, nextToken: nextToken, withTotals: p.withTotals);

/// 「某年某月的 1 日与月末」两段式判断,避开月末零点微秒差。
void _expectMonth(ListTransactionsParams p, int year, int month) {
  expect((p.dateFrom?.year, p.dateFrom?.month, p.dateFrom?.day), (year, month, 1),
      reason: 'dateFrom');
  expect((p.dateTo?.year, p.dateTo?.month, p.dateTo?.day),
      (year, month, DateTime(year, month + 1, 0).day),
      reason: 'dateTo');
}

ListTransactionsParams _singleParams(_MockTxnRepo repo) =>
    verify(() => repo.list(captureAny())).captured.single
        as ListTransactionsParams;

void main() {
  late _MockTxnRepo txnRepo;

  setUp(() {
    txnRepo = _MockTxnRepo();
    registerFallbackValue(const ListTransactionsParams());
    registerFallbackValue(SummaryScope.month);
    when(() => txnRepo.list(any())).thenAnswer((invocation) async {
      final p = invocation.positionalArguments.single as ListTransactionsParams;
      return (p.pageToken ?? '').isEmpty
          ? _pageFor(p, [_txn('t1')], nextToken: 'c1')
          : _pageFor(p, [_txn('t2')]);
    });
  });

  group('范围换算成日期区间(FR-1、FR-16)', () {
    blocTest<TransactionBloc, TransactionState>(
      '某年某月:1 日到月末',
      build: () => TransactionBloc(txnRepo),
      act: (b) => b.add(const LoadTransactionsRequested(
          filter: TxnFilterState(range: TxnRange.month(2026, 10)))),
      wait: const Duration(milliseconds: 100),
      verify: (_) => _expectMonth(_singleParams(txnRepo), 2026, 10),
    );

    blocTest<TransactionBloc, TransactionState>(
      '本月:按「现在」换算成当月 1 日到月末',
      build: () => TransactionBloc(txnRepo),
      act: (b) => b.add(const LoadTransactionsRequested(
          filter: TxnFilterState(
              range: TxnRange.preset(TxnRangePreset.thisMonth)))),
      wait: const Duration(milliseconds: 100),
      verify: (_) {
        final now = DateTime.now();
        _expectMonth(_singleParams(txnRepo), now.year, now.month);
      },
    );

    blocTest<TransactionBloc, TransactionState>(
      '自定义起止:原样换算',
      build: () => TransactionBloc(txnRepo),
      act: (b) => b.add(LoadTransactionsRequested(
          filter: TxnFilterState(
              range: TxnRange.custom(
                  DateTime(2026, 11, 10), DateTime(2026, 11, 20))))),
      wait: const Duration(milliseconds: 100),
      verify: (_) {
        final p = _singleParams(txnRepo);
        expect(p.dateFrom, DateTime(2026, 11, 10));
        expect(p.dateTo, DateTime(2026, 11, 20));
      },
    );

    blocTest<TransactionBloc, TransactionState>(
      '全部时间:不带日期区间',
      build: () => TransactionBloc(txnRepo),
      act: (b) => b.add(const LoadTransactionsRequested(
          filter: TxnFilterState(range: TxnRange.allTime))),
      wait: const Duration(milliseconds: 100),
      verify: (_) {
        final p = _singleParams(txnRepo);
        expect(p.dateFrom, isNull);
        expect(p.dateTo, isNull);
      },
    );
  });

  group('类型一一对应(FR-1、FR-3)', () {
    for (final (type, flavour) in const [
      (TxnTypeFilter.all, null),
      (TxnTypeFilter.income, TxnFlavour.income),
      (TxnTypeFilter.expense, TxnFlavour.expense),
      (TxnTypeFilter.transfer, TxnFlavour.transfer),
    ]) {
      blocTest<TransactionBloc, TransactionState>(
        '${type.name} → ${flavour?.name ?? '不筛'}',
        build: () => TransactionBloc(txnRepo),
        act: (b) => b.add(LoadTransactionsRequested(
            filter: TxnFilterState(type: type))),
        wait: const Duration(milliseconds: 100),
        verify: (_) =>
            expect(_singleParams(txnRepo).typeFilter, flavour),
      );
    }
  });

  blocTest<TransactionBloc, TransactionState>(
    '搜索词、分类、标签、排序照旧透传',
    build: () => TransactionBloc(txnRepo),
    act: (b) => b.add(const LoadTransactionsRequested(
        filter: TxnFilterState(
            range: TxnRange.month(2026, 10),
            category: 'savings',
            tagId: 'tag-1',
            searchText: '午餐',
            sortKey: TxnSortKey.amount,
            sortDir: TxnSortDir.asc))),
    wait: const Duration(milliseconds: 100),
    verify: (_) {
      final p = _singleParams(txnRepo);
      expect(p.category, AccountCategory.savings);
      expect(p.tagId, 'tag-1');
      expect(p.searchText, '午餐');
      expect(p.sortKey, TxnSortKey.amount);
      expect(p.sortDir, TxnSortDir.asc);
    },
  );

  blocTest<TransactionBloc, TransactionState>(
    '第一页带 withTotals;totalCount 与 totals 进状态(FR-7、FR-8)',
    build: () => TransactionBloc(txnRepo),
    act: (b) => b.add(const LoadTransactionsRequested()),
    wait: const Duration(milliseconds: 100),
    verify: (b) {
      expect(_singleParams(txnRepo).withTotals, isTrue);
      final s = b.state as TransactionsLoaded;
      expect(s.totalCount, 120);
      expect(s.totals, _totals);
    },
  );

  blocTest<TransactionBloc, TransactionState>(
    '滚动加载不带 withTotals,totalCount 与 totals 原样携带(FR-18)',
    build: () => TransactionBloc(txnRepo),
    act: (b) async {
      b.add(const LoadTransactionsRequested());
      await Future<void>.delayed(const Duration(milliseconds: 50));
      b.add(const LoadMoreTransactionsRequested());
    },
    wait: const Duration(milliseconds: 200),
    verify: (b) {
      final calls = verify(() => txnRepo.list(captureAny())).captured
          .cast<ListTransactionsParams>();
      expect(calls[0].withTotals, isTrue, reason: '第一页要合计');
      expect(calls[1].withTotals, isFalse, reason: '追加页不重算合计');
      final s = b.state as TransactionsLoaded;
      expect(s.transactions.length, 2);
      expect(s.totalCount, 120);
      expect(s.totals, _totals);
    },
  );

  blocTest<TransactionBloc, TransactionState>(
    '分批加载:120 笔,首页 50 行,追加两次后 120 行,总数与合计不变(FR-18)',
    build: () => TransactionBloc(txnRepo),
    setUp: () {
      when(() => txnRepo.list(any())).thenAnswer((invocation) async {
        final p =
            invocation.positionalArguments.single as ListTransactionsParams;
        return switch (p.pageToken ?? '') {
          '' => _pageFor(p, [for (var i = 0; i < 50; i++) _txn('a$i')],
              nextToken: 'c1'),
          'c1' => _pageFor(p, [for (var i = 0; i < 50; i++) _txn('b$i')],
              nextToken: 'c2'),
          _ => _pageFor(p, [for (var i = 0; i < 20; i++) _txn('c$i')]),
        };
      });
    },
    act: (b) async {
      b.add(const LoadTransactionsRequested(pageSize: 50));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      b.add(const LoadMoreTransactionsRequested(pageSize: 50));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      b.add(const LoadMoreTransactionsRequested(pageSize: 50));
    },
    wait: const Duration(milliseconds: 300),
    verify: (b) {
      final calls = verify(() => txnRepo.list(captureAny())).captured
          .cast<ListTransactionsParams>();
      expect(calls.map((c) => c.pageToken ?? ''), ['', 'c1', 'c2'],
          reason: '每次加载 50 条,按上一批的游标接着取');
      expect(calls.every((c) => c.pageSize == 50), isTrue);
      final s = b.state as TransactionsLoaded;
      expect(s.transactions.length, 120, reason: '50 + 50 + 20');
      expect(s.hasMore, isFalse, reason: '全部加载完(页脚写「已全部加载」)');
      expect(s.totalCount, 120);
      expect(s.totals, _totals);
    },
  );

  blocTest<TransactionBloc, TransactionState>(
    '翻页不带 withTotals,totalCount 与 totals 原样携带(FR-18)',
    build: () => TransactionBloc(txnRepo),
    act: (b) async {
      b.add(const LoadTransactionsRequested());
      await Future<void>.delayed(const Duration(milliseconds: 50));
      b.add(const GoToTransactionsPageRequested(TxnPageDirection.next));
    },
    wait: const Duration(milliseconds: 200),
    verify: (b) {
      final calls = verify(() => txnRepo.list(captureAny())).captured
          .cast<ListTransactionsParams>();
      expect(calls[1].withTotals, isFalse, reason: '翻页只是换一段,不重算合计');
      final s = b.state as TransactionsLoaded;
      expect(s.pageIndex, 1);
      expect(s.totalCount, 120);
      expect(s.totals, _totals);
    },
  );

  blocTest<TransactionBloc, TransactionState>(
    '默认事件的范围是全部时间(账户详情页面板、首页不受影响)',
    build: () => TransactionBloc(txnRepo),
    act: (b) => b.add(const LoadTransactionsRequested()),
    wait: const Duration(milliseconds: 100),
    verify: (b) {
      final p = _singleParams(txnRepo);
      expect(p.dateFrom, isNull);
      expect(p.dateTo, isNull);
      expect((b.state as TransactionsLoaded).filter.range, TxnRange.allTime);
    },
  );

  blocTest<TransactionBloc, TransactionState>(
    '月度汇总回来时总数与合计不丢(账户详情页还会派发汇总事件)',
    build: () {
      when(() => txnRepo.summary(any(), any(),
              accountId: any(named: 'accountId'),
              scope: any(named: 'scope'),
              day: any(named: 'day')))
          .thenAnswer((_) async => const dartz.Right(
              MonthlySummary(year: 2026, month: 12, incomeCents: 1)));
      return TransactionBloc(txnRepo);
    },
    act: (b) async {
      b.add(const LoadTransactionsRequested());
      await Future<void>.delayed(const Duration(milliseconds: 50));
      b.add(const LoadSummaryRequested(year: 2026, month: 12));
    },
    wait: const Duration(milliseconds: 150),
    verify: (b) {
      final s = b.state as TransactionsLoaded;
      expect(s.summary, isNotNull, reason: '汇总照旧盖到状态上');
      expect(s.totalCount, 120);
      expect(s.totals, _totals);
    },
  );

  blocTest<TransactionBloc, TransactionState>(
    '追加在途时月度汇总回来:加载更多状态里的总数与合计不丢',
    build: () {
      // 第 2 页一直不返回:状态停在「加载更多中」。
      final page2 = Completer<dartz.Either<Failure, ListTransactionsResult>>();
      when(() => txnRepo.list(any())).thenAnswer((invocation) async {
        final p = invocation.positionalArguments.single as ListTransactionsParams;
        return (p.pageToken ?? '').isEmpty
            ? _pageFor(p, [_txn('t1')], nextToken: 'c1')
            : page2.future;
      });
      when(() => txnRepo.summary(any(), any(),
              accountId: any(named: 'accountId'),
              scope: any(named: 'scope'),
              day: any(named: 'day')))
          .thenAnswer((_) async => const dartz.Right(
              MonthlySummary(year: 2026, month: 12, incomeCents: 1)));
      return TransactionBloc(txnRepo);
    },
    act: (b) async {
      b.add(const LoadTransactionsRequested());
      await Future<void>.delayed(const Duration(milliseconds: 50));
      b.add(const LoadMoreTransactionsRequested());
      await Future<void>.delayed(const Duration(milliseconds: 20));
      b.add(const LoadSummaryRequested(year: 2026, month: 12));
    },
    wait: const Duration(milliseconds: 100),
    verify: (b) {
      final s = b.state as TransactionsLoadingMore;
      expect(s.summary, isNotNull, reason: '汇总盖到「加载更多中」的状态上');
      // 进到「加载更多中」时带着,汇总盖上来之后也还在。
      expect(s.totalCount, 120);
      expect(s.totals, _totals);
    },
  );

  test('总数或合计不同就是不同的状态(界面才会跟着重建)', () {
    const loaded = TransactionsLoaded(
        transactions: [], filter: TxnFilterState());
    const loadingMore = TransactionsLoadingMore(
        transactions: [], filter: TxnFilterState(), nextPageToken: '');
    // 同类相比:只差总数、只差合计,都不相等。
    expect(
        loaded,
        isNot(equals(const TransactionsLoaded(
            transactions: [], filter: TxnFilterState(), totalCount: 1))));
    expect(
        loaded,
        isNot(equals(const TransactionsLoaded(
            transactions: [], filter: TxnFilterState(), totals: _totals))));
    expect(
        loadingMore,
        isNot(equals(const TransactionsLoadingMore(
            transactions: [],
            filter: TxnFilterState(),
            nextPageToken: '',
            totalCount: 1))));
    expect(
        loadingMore,
        isNot(equals(const TransactionsLoadingMore(
            transactions: [],
            filter: TxnFilterState(),
            nextPageToken: '',
            totals: _totals))));
    // 什么都不差时相等(上一组断言不是因为别的原因才不等的)。
    expect(
        loaded,
        equals(const TransactionsLoaded(
            transactions: [], filter: TxnFilterState())));
    expect(
        loadingMore,
        equals(const TransactionsLoadingMore(
            transactions: [], filter: TxnFilterState(), nextPageToken: '')));
  });

  blocTest<TransactionBloc, TransactionState>(
    '加载中与出错时原样带着请求的范围(回来后按它重查)',
    build: () {
      when(() => txnRepo.list(any()))
          .thenAnswer((_) async => const dartz.Left(ServerFailure('boom')));
      return TransactionBloc(txnRepo);
    },
    act: (b) => b.add(const LoadTransactionsRequested(
        filter: TxnFilterState(range: TxnRange.month(2026, 10)))),
    wait: const Duration(milliseconds: 100),
    expect: () => [
      isA<TransactionsLoading>().having(
          (s) => s.filter.range, 'filter.range', const TxnRange.month(2026, 10)),
      isA<TransactionsError>().having(
          (s) => s.filter.range, 'filter.range', const TxnRange.month(2026, 10)),
    ],
  );
}
