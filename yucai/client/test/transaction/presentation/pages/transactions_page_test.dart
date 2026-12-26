// TDD three-size widget test for TransactionsPage.
//
// Asserts the御财 responsive breakpoints drive distinct layouts:
//   - 390   → mobile  → card-stack rows (TxnRow mobile branch), SummaryCard grid
//   - 1024  → tablet  → table rows (TxnRow table branch)
//   - 1440  → desktop → table rows, SummaryCard single row
//
// Plus:
//   - transactions are grouped by day, each group shows a date header
//   - the FilterBar is rendered and selecting a type dispatches a reload
//   - a "load more" control appears when the bloc signals hasMore
//   - an empty list shows the empty state (F81 FR-13; the create entry lives
//     in the global top bar, not in the list)
//
// The bloc is wired via BlocProvider with a fake repo; no DI / no gRPC.
import 'dart:async';

import 'package:dartz/dartz.dart' as dartz;
import 'package:design_kit/design_kit.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind, kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';

import 'package:yucai_client/account/domain/entities/account_entity.dart';
import 'package:yucai_client/account/domain/repositories/account_repository.dart';
import 'package:yucai_client/account/domain/value_objects.dart';
import 'package:yucai_client/core/error/failures.dart';
import 'package:yucai_client/core/selection/tracked_list_view.dart';
import 'package:yucai_client/core/session_mode/session_mode_tracker.dart';
import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_repository.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_removal_listener.dart';
import 'package:yucai_client/transaction/domain/txn_range.dart';
import 'package:yucai_client/transaction/domain/value_objects.dart';
import 'package:yucai_client/transaction/presentation/bloc/transaction_bloc.dart';
import 'package:yucai_client/transaction/presentation/bloc/transaction_event.dart';
import 'package:yucai_client/transaction/presentation/pages/transactions_page.dart';
import 'package:yucai_client/transaction/presentation/widgets/filter_bar.dart';
import 'package:yucai_client/transaction/presentation/widgets/settlement_delete_confirm.dart';
import 'package:yucai_client/transaction/presentation/widgets/txn_range_button.dart';

import '../../../core/selection/selection_test_support.dart';

class _FakeTxnRepo extends Mock implements TransactionRepository {}
class _FakeAccountRepo extends Mock implements AccountRepository {}

/// F77:结清关联查询端口替身(任务 3 的接口,构造照定义)。
class _FakeLookup extends Mock implements SettlementTransactionLookup {}

/// F77 结清关联夹具:借入款「银行A」,结清时勾了 3 期。
const _settlementLink = SettlementLink(
  debtId: 'd1',
  debtName: '银行A',
  isReceivable: false,
  settledPeriodCount: 3,
);

/// 真实右键(secondary tap down;先例 context_menu_region_test)。
Future<void> _rightClick(WidgetTester tester, Finder target) async {
  final gesture = await tester.startGesture(
    tester.getCenter(target),
    kind: PointerDeviceKind.mouse,
    buttons: kSecondaryButton,
  );
  await gesture.up();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

Transaction _txn(String id, DateTime date, {int amount = 5000}) {
  return Transaction(
    id: id,
    transactionDate: date,
    description: '交易 $id',
    entries: [
      TransactionEntry(accountId: 'a1', debitCents: amount, creditCents: 0),
      TransactionEntry(accountId: 'a2', debitCents: 0, creditCents: amount),
    ],
  );
}

/// 默认桩带回来的合计:收入 ¥1,234.56 / 支出 ¥789.00 / 净额 ¥445.56 /
/// 日均 ¥89.11(5 天);都在 2026 年 6 月(19 日两笔、18 日一笔)。
const _totals = TxnTotals(
  incomeCents: 123456,
  expenseCents: 78900,
  activeDays: 5,
  dailyAvgCents: 8911,
  byMonth: {
    '2026-06': TxnMonthTotals(count: 3, incomeCents: 123456, expenseCents: 78900),
  },
  countByDay: {'2026-06-19': 2, '2026-06-18': 1},
);

/// 抽屉里的主滚动(内容比窗口高,按钮在底部)。
final _sheetScrollable = find
    .descendant(
      of: find.byType(SingleChildScrollView),
      matching: find.byType(Scrollable),
    )
    .first;

/// 手机汇总条里的文字(类型分段里也有「收入」「支出」,要限定范围)。
Finder _inMobileHeader(String text) =>
    find.descendant(of: find.byType(MobileHeader), matching: find.text(text));

/// 类型分段里的某一格(汇总卡的标题也叫「收入」「支出」,要限定范围)。
Finder _typeSeg(String label) =>
    find.descendant(of: find.byType(TxnTypeSeg), matching: find.text(label));

Widget _harness({required Widget child, required Size size}) {
  return MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(size: size),
      child: Scaffold(body: child),
    ),
  );
}

/// 页面主滚动(虚拟化 ListView 的 Scrollable;first 排除筛选输入框等
/// 内嵌 scrollable —— 树序在前)。
final _pageScrollable = find
    .descendant(
      of: find.byType(RefreshIndicator),
      matching: find.byType(Scrollable),
    )
    .first;

void main() {
  late _FakeTxnRepo txnRepo;

  setUp(() {
    txnRepo = _FakeTxnRepo();
    registerFallbackValue(const ListTransactionsParams());
    registerFallbackValue(SummaryScope.month);
    // F81:合计与总数跟着第一页列表一起回来(withTotals),页面不再单独请求
    // 月度汇总。默认桩给 3 条、总数 3 与一份合计,断言卡片数值的测试有东西
    // 可渲染;各测试按需覆盖。
    when(() => txnRepo.list(any())).thenAnswer((_) async => dartz.Right(
        ListTransactionsResult(transactions: [
          _txn('t1', DateTime(2026, 6, 19)),
          _txn('t2', DateTime(2026, 6, 19)),
          _txn('t3', DateTime(2026, 6, 18)),
        ], nextPageToken: '', totalCount: 3, totals: _totals)));
  });

  Future<void> pumpPage(WidgetTester tester, Size size) async {
    await tester.pumpWidget(_harness(
      size: size,
      child: BlocProvider<TransactionBloc>(
        create: (_) {
          final b = TransactionBloc(txnRepo);
          // 与路由层同口径:首页 50 条(#2-B 无限滚动)。
          b.add(const LoadTransactionsRequested(
              pageSize: TransactionsPage.listPageSize));
          return b;
        },
        child: const TransactionsPage(),
      ),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets(
      'mobile (390): renders card-stack rows (no table header), SummaryCard grid',
      (tester) async {
    await pumpPage(tester, const Size(390, 844));

    // No table header column labels on mobile.
    expect(find.text('日期'), findsNothing);
    // Card-stack rows render each txn description.
    expect(find.text('交易 t1'), findsOneWidget);
    expect(find.text('交易 t2'), findsOneWidget);
    // 汇总条三格在(收入 / 支出;标题不带「本月」,F81 ADR-13)。
    expect(_inMobileHeader('收入'), findsOneWidget);
    expect(_inMobileHeader('支出'), findsOneWidget);
    expect(_inMobileHeader('净额'), findsOneWidget);
    expect(find.text('本月收入'), findsNothing);
  });

  testWidgets(
      'tablet (1024): renders table header + table rows',
      (tester) async {
    await pumpPage(tester, const Size(1024, 768));

    // 虚拟化列表(#2-B):tablet 头块较高(SummaryCard 双列),表头/首行在
    // 折叠线下 —— 滚动到首行(表头在其上方,仍在构建区)。
    await tester.scrollUntilVisible(
      find.text('交易 t1'),
      300,
      scrollable: _pageScrollable,
    );
    expect(find.text('日期'), findsOneWidget);
    expect(find.text('交易 t1'), findsOneWidget);
  });

  testWidgets(
      'desktop (1440): renders table header + table rows + SummaryCard row',
      (tester) async {
    await pumpPage(tester, const Size(1440, 900));

    expect(find.text('日期'), findsOneWidget);
    expect(find.text('交易 t1'), findsOneWidget);
  });

  testWidgets('transactions are grouped by day with date headers',
      (tester) async {
    await pumpPage(tester, const Size(1440, 900));

    // Two distinct day groups: 06-19 (t1, t2) and 06-18 (t3). 日表头(F81
    // FR-5):日期 · 星期 · 当天笔数(笔数取合计里的按日笔数)。
    expect(find.text('6 月 19 日 · 周五 · 2 笔'), findsOneWidget);
    // 虚拟化:06-18 组在折叠线下,滚动到该组行(t3 唯一)。
    await tester.scrollUntilVisible(
      find.text('交易 t3'),
      200,
      scrollable: _pageScrollable,
    );
    expect(find.text('6 月 18 日 · 周四 · 1 笔'), findsOneWidget);
  });

  testWidgets('FilterBar type segment "支出" dispatches a reload',
      (tester) async {
    await pumpPage(tester, const Size(1440, 900));

    // Tap the 支出 segment in the type segment.
    await tester.tap(_typeSeg('支出'));
    await tester.pumpAndSettle();

    // repo.list called at least twice (initial + reload).
    verify(() => txnRepo.list(any())).called(greaterThanOrEqualTo(2));
  });

  testWidgets(
      '月份节头(F81 FR-5):跨月分段渲染「YYYY 年 M 月」节头 + 整月笔数与收支小计',
      (tester) async {
    // 账户元数据供行内归类(a3 income / a2 expense / a1 asset);节头的小计
    // 不在这里算,取第一页带回来的合计(F81:是整月的数,不受分页影响)。
    final accountRepo = _FakeAccountRepo();
    const cash = Account(
      id: 'a1', name: '现金', accountType: AccountType.asset,
      category: AccountCategory.savings, currencyCode: 'CNY',
      initialBalanceCents: 0, currentBalanceCents: 0,
      ownership: Ownership.personal, status: AccountStatus.active);
    const food = Account(
      id: 'a2', name: '餐饮', accountType: AccountType.expense,
      category: AccountCategory.otherAsset, currencyCode: 'CNY',
      initialBalanceCents: 0, currentBalanceCents: 0,
      ownership: Ownership.personal, status: AccountStatus.active);
    const salary = Account(
      id: 'a3', name: '工资', accountType: AccountType.income,
      category: AccountCategory.otherAsset, currencyCode: 'CNY',
      initialBalanceCents: 0, currentBalanceCents: 0,
      ownership: Ownership.personal, status: AccountStatus.active);
    when(() => accountRepo.list())
        .thenAnswer((_) async => const dartz.Right([cash, food, salary]));
    when(() => txnRepo.list(any())).thenAnswer((_) async => dartz.Right(
        ListTransactionsResult(transactions: [
          // 6 月:收入 ¥100.00(credit income 账户)。
          Transaction(
            id: 'i1',
            transactionDate: DateTime(2026, 6, 19),
            description: '工资入账',
            entries: const [
              TransactionEntry(
                  accountId: 'a1', debitCents: 10000, creditCents: 0),
              TransactionEntry(
                  accountId: 'a3', debitCents: 0, creditCents: 10000),
            ],
          ),
          // 6 月:支出 ¥42.00。腿向照 server 口径(SimpleExpense = debit
          // expense + credit asset):expense 账户记借方。
          Transaction(
            id: 'e1',
            transactionDate: DateTime(2026, 6, 18),
            description: '午餐',
            entries: const [
              TransactionEntry(
                  accountId: 'a2', debitCents: 4200, creditCents: 0),
              TransactionEntry(
                  accountId: 'a1', debitCents: 0, creditCents: 4200),
            ],
          ),
          // 5 月:支出 ¥10.00。
          Transaction(
            id: 'e2',
            transactionDate: DateTime(2026, 5, 20),
            description: '五月打车',
            entries: const [
              TransactionEntry(
                  accountId: 'a2', debitCents: 1000, creditCents: 0),
              TransactionEntry(
                  accountId: 'a1', debitCents: 0, creditCents: 1000),
            ],
          ),
        ], nextPageToken: '', totalCount: 3, totals: const TxnTotals(byMonth: {
          // 6 月:收入 ¥100.00、支出 ¥42.00;5 月:支出 ¥10.00。
          '2026-06': TxnMonthTotals(count: 2, incomeCents: 10000, expenseCents: 4200),
          '2026-05': TxnMonthTotals(count: 1, expenseCents: 1000),
        }))));

    await tester.pumpWidget(_harness(
      size: const Size(1440, 900),
      child: RepositoryProvider<AccountRepository>.value(
        value: accountRepo,
        child: BlocProvider<TransactionBloc>(
          create: (_) {
            final b = TransactionBloc(txnRepo);
            b.add(const LoadTransactionsRequested(
                pageSize: TransactionsPage.listPageSize));
            return b;
          },
          child: const TransactionsPage(),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    // 两个月 → 两个月份节头(先 6 月后 5 月,输入序保持)。虚拟化:节头
    // 随滚动离场即销毁 —— 6 月节头(含小计)在滚动前断言,5 月节滚动到位
    // 后断言。
    expect(find.text('2026 年 6 月'), findsOneWidget);
    // 节头小计(6 月):2 笔,收入 100.00 / 支出 42.00(与汇总卡同一个格式)。
    expect(find.text('2 笔'), findsOneWidget);
    expect(find.text('收入 100.00'), findsOneWidget);
    expect(find.text('支出 42.00'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('2026 年 5 月'),
      200,
      scrollable: _pageScrollable,
    );
    expect(find.text('2026 年 5 月'), findsOneWidget);
    // 节头小计(5 月):支出 10.00(无收入 → 0.00 不特判,小计恒展示)。
    expect(find.text('1 笔'), findsOneWidget);
    expect(find.text('收入 0.00'), findsOneWidget);
    expect(find.text('支出 10.00'), findsOneWidget);
  });

  testWidgets(
      '无限滚动(#2-B):滚到底(距底<400px)自动加载下一页 —— 追加不替换,'
      '加载中列表保留 + spinner,完成后页脚累计',
      (tester) async {
    // 记录式桩:收集每次 list 参数(首查 + 追加)。
    final calls = <ListTransactionsParams>[];
    final page2 =
        Completer<dartz.Either<Failure, ListTransactionsResult>>();
    when(() => txnRepo.list(any())).thenAnswer((invocation) async {
      final p = invocation.positionalArguments.single as ListTransactionsParams;
      calls.add(p);
      if ((p.pageToken ?? '').isEmpty) {
        // 首页 60 条(超 50/页阈值,撑出滚动距离),hasMore=true;总数 61。
        return dartz.Right(ListTransactionsResult(
            transactions: [
              for (var i = 0; i < 60; i++)
                _txn('p1-$i', DateTime(2026, 6, 19))
            ],
            nextPageToken: 'c1',
            totalCount: 61));
      }
      return page2.future; // 第 2 页挂起,便于断言 LoadingMore 中间态。
    });

    await pumpPage(tester, const Size(1440, 900));
    expect(calls.length, 1, reason: '初始只查首页');

    // 一大步滚到底(越过 400px 阈值)。拖动后的惯性收敛需要数帧,收尾
    // (ScrollEnd)通知在布局定形后才评估距底 —— 连续泵帧至收敛。
    await tester.drag(find.byType(TrackedListView), const Offset(0, -4000));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(calls.length, 2, reason: '距底<400px 应自动请求下一页');
    expect(calls[1].pageToken, 'c1', reason: '追加携带上一页游标');
    expect(calls[1].pageSize, TransactionsPage.listPageSize,
        reason: '追加沿用首页 pageSize');

    // LoadingMore 中间态:首页尾部行仍在列(虚拟化:断言视口内的尾部行,
    // 首行 p1-0 已随滚动离场销毁),页脚 spinner。
    expect(find.text('交易 p1-59'), findsOneWidget,
        reason: '加载中不替换已加载列表');
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    // 第 2 页返回(1 条 5 月数据,末页)→ 追加渲染 + 页脚写总数 61 笔(F81
    // FR-18:总数是第一页带回来的,追加页不重算)。
    page2.complete(dartz.Right(ListTransactionsResult(
        transactions: [_txn('p2-0', DateTime(2026, 5, 3))],
        nextPageToken: '')));
    await tester.pumpAndSettle();
    // 内容在尾部增长后,惰性布局需要再一次滚动展开新增区(虚拟化列表
    // 特性;此时 hasMore=false,该滚动不会再发请求)。
    await tester.drag(find.byType(TrackedListView), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(find.text('交易 p2-0'), findsOneWidget, reason: '追加不替换');
    expect(find.text('交易 p1-59'), findsWidgets, reason: '旧页保留');
    expect(find.text('已全部加载 · 共 61 笔'), findsOneWidget);
    expect(calls.length, 2, reason: '防抖:无重复请求');
  });

  testWidgets(
      '末页页脚(#2-B):hasMore=false 显示「已全部加载 · 共 N 笔」,PagerBar 退出本页',
      (tester) async {
    // 默认桩:3 条、nextPageToken 空 → 末页。虚拟化:页脚在折叠线下,
    // scrollUntilVisible 滚到位(即断言其存在)。
    await pumpPage(tester, const Size(1440, 900));
    await tester.scrollUntilVisible(
      find.text('已全部加载 · 共 3 笔'),
      200,
      scrollable: _pageScrollable,
    );
    expect(find.text('已全部加载 · 共 3 笔'), findsOneWidget,
        reason: '末页页脚显示总数');
    // 页条分页(F7 FR-4)已被无限滚动取代:PagerBar 不再出现在本页。
    expect(find.text('第 1 页'), findsNothing);
    expect(find.byTooltip('上一页'), findsNothing);
    expect(find.byTooltip('下一页'), findsNothing);
  });

  testWidgets(
      '搜索(FR-2):逐键输入不触发重载,提交(回车)才携带完整词重查(fix round 1)',
      (tester) async {
    // 记录式桩:直接收集每次 list 参数(避免 mocktail 二次 verify 排除已
    // 校验调用的坑),便于断言「逐键零重查、提交一次」。
    final calls = <ListTransactionsParams>[];
    when(() => txnRepo.list(any())).thenAnswer((invocation) async {
      calls.add(invocation.positionalArguments.single as ListTransactionsParams);
      return dartz.Right(ListTransactionsResult(
          transactions: [_txn('t1', DateTime(2026, 6, 19))],
          nextPageToken: ''));
    });

    await pumpPage(tester, const Size(1440, 900));
    final field = find.byType(TextField);

    // 连续两次输入(未提交):列表不重查 —— 修复前逐键提交 → 整页 Loading
    // 替换卸载 filter_bar,输入焦点被打断。
    await tester.enterText(field, '午');
    await tester.pump();
    await tester.enterText(field, '午餐');
    await tester.pump();
    expect(calls.length, 1, reason: '逐键输入不应触发列表重查');

    // 提交动作(回车/完成):携带完整词重查第 1 页。
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(calls.length, 2);
    expect(calls.last.searchText, '午餐');
    expect(calls.last.pageToken, isNull, reason: '搜索变化重置第 1 页');

    // 提交重载后仍可继续输入并再次提交(修复:焦点/控制器不被打断)。
    await tester.enterText(field, '工资');
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(calls.length, 3);
    expect(calls.last.searchText, '工资');
  });

  testWidgets('error state surfaces the message and a retry control',
      (tester) async {
    when(() => txnRepo.list(any())).thenAnswer(
        (_) async => const dartz.Left(ServerFailure('加载失败')));

    await pumpPage(tester, const Size(1440, 900));

    expect(find.text('加载失败'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
  });
  // F82:出错时页面上的错误文案也是页身上的文字——选得中、复制得到(FR-1)。
  testWidgets('F82 出错时错误文案能拖选并复制(FR-1)', (tester) async {
    when(() => txnRepo.list(any())).thenAnswer(
        (_) async => const dartz.Left(ServerFailure('加载失败')));
    await pumpPage(tester, const Size(1440, 900));
    await expectPageBodySelectable(tester, '加载失败');
  });

  testWidgets('空状态:范围标签 + 说明;范围已是全部时间时没有「查看全部时间」(F81 FR-13)',
      (tester) async {
    when(() => txnRepo.list(any())).thenAnswer(
        (_) async => const dartz.Right(ListTransactionsResult(transactions: [])));

    await pumpPage(tester, const Size(1440, 900));
    // 测试里首查的范围是全部时间 → 标题写「全部时间还没有交易」,不给那枚
    // 点了也是空操作的钮;记一笔的入口在顶栏,空状态里不再放。
    expect(find.text('全部时间还没有交易'), findsOneWidget);
    expect(find.text('可以换一个时间范围,或者直接看全部'), findsOneWidget);
    expect(find.text('查看全部时间'), findsNothing);
    expect(find.text('本月暂无交易'), findsNothing);
    // 空状态下面没有页脚。列表是懒构建的:页脚的位置在首屏之外,有的话
    // 也要滚过才被构建出来 —— 所以先滚一下再断言。
    await tester.drag(find.byType(TrackedListView), const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(find.textContaining('已全部加载'), findsNothing, reason: '空状态没有页脚');
  });

  // ───────────────────────── F81:合计跟着列表回来、范围进页头 ─────────────────────────

  testWidgets('汇总卡取列表带回来的合计(F81 FR-8)', (tester) async {
    await pumpPage(tester, const Size(1440, 900));

    // Default stub: income 123456 → ¥1,234.56 ; expense 78900 → ¥789.00.
    expect(find.text('¥1,234.56'), findsOneWidget);
    expect(find.text('¥789.00'), findsOneWidget);
    // net = income − expense = 44556 → ¥445.56.
    expect(find.text('¥445.56'), findsOneWidget);
    // dailyAvg 8911 → ¥89.11.
    expect(find.text('¥89.11'), findsOneWidget);
  });

  testWidgets('没带合计时(list 结果里 totals 是 null)四张卡都是 ¥0.00,列表照常',
      (tester) async {
    when(() => txnRepo.list(any())).thenAnswer((_) async => dartz.Right(
        ListTransactionsResult(
            transactions: [_txn('t1', DateTime(2026, 6, 19))],
            nextPageToken: '')));
    await pumpPage(tester, const Size(1440, 900));
    expect(find.text('¥0.00'), findsNWidgets(4));
    expect(find.text('交易 t1'), findsOneWidget);
  });

  testWidgets(
      '页面不单独请求月度汇总:第一页带 withTotals;改筛选后仍是只查列表(F81)',
      (tester) async {
    final calls = <ListTransactionsParams>[];
    when(() => txnRepo.list(any())).thenAnswer((invocation) async {
      calls.add(invocation.positionalArguments.single as ListTransactionsParams);
      return dartz.Right(ListTransactionsResult(
          transactions: [_txn('t1', DateTime(2026, 6, 19))],
          nextPageToken: '',
          totalCount: 7,
          totals: _totals));
    });

    await pumpPage(tester, const Size(1440, 900));
    expect(calls.single.withTotals, isTrue, reason: '第一页要合计');

    // 类型分段:支出 → 只查列表,类型一一对应。
    await tester.tap(_typeSeg('支出'));
    await tester.pumpAndSettle();

    expect(calls, hasLength(2));
    expect(calls.last.typeFilter, TxnFlavour.expense);
    expect(calls.last.withTotals, isTrue);
    expect(find.text('¥1,234.56'), findsOneWidget,
        reason: '汇总卡的数来自新一次列表查询的合计');
    verifyNever(() => txnRepo.summary(any(), any(),
        accountId: any(named: 'accountId'),
        scope: any(named: 'scope'),
        day: any(named: 'day')));
  });

  testWidgets('页头副标题:范围标签 · 共 N 笔,N 是总数;范围钮在筛选行里(F81 FR-7、FR-11)',
      (tester) async {
    // 只加载了 3 条:页头写的是当前筛选条件下的总数 120,不是已加载的 3。
    when(() => txnRepo.list(any())).thenAnswer((_) async => dartz.Right(
        ListTransactionsResult(transactions: [
          _txn('t1', DateTime(2026, 6, 19)),
          _txn('t2', DateTime(2026, 6, 19)),
          _txn('t3', DateTime(2026, 6, 18)),
        ], nextPageToken: 'c1', totalCount: 120, totals: _totals)));
    await pumpPage(tester, const Size(1440, 900));

    expect(find.text('全部时间 · 共 120 笔'), findsOneWidget);
    expect(find.text('月份'), findsNothing, reason: '月份下拉换成了范围钮');
    expect(find.byType(TxnRangeButton), findsOneWidget);
    expect(find.text('全部时间'), findsOneWidget, reason: '范围钮的面');

    // 面板里选「今年」→ 重新加载 → 页头与钮面都跟着变。
    await tester.tap(find.byTooltip('范围'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('txn-range-preset-thisYear')));
    await tester.pumpAndSettle();

    final now = DateTime.now();
    expect(find.text('今年 · 共 120 笔'), findsOneWidget);
    expect(find.text('今年'), findsOneWidget);
    final calls = verify(() => txnRepo.list(captureAny())).captured
        .cast<ListTransactionsParams>();
    expect(calls.last.dateFrom, DateTime(now.year, 1, 1));
    expect(calls.last.dateTo, DateTime(now.year, 12, 31));
  });

  testWidgets('重置:范围回到本月,其余筛选清空(F81 FR-11)', (tester) async {
    await pumpPage(tester, const Size(1440, 900));

    // 测试里首查的范围是全部时间,与本页的缺省(本月)不同 → 重置钮可点。
    await tester.tap(find.text('重置'));
    await tester.pumpAndSettle();

    final calls = verify(() => txnRepo.list(captureAny())).captured
        .cast<ListTransactionsParams>();
    final now = DateTime.now();
    expect(calls.last.dateFrom, DateTime(now.year, now.month, 1));
    expect(calls.last.typeFilter, isNull);
    expect(find.text('本月 · 共 3 笔'), findsOneWidget);
  });

  // ─────────── Task 1: _MobileTxnCard 副行(账户首字母方块 + HH:MM) + 右侧分类 chip ───────────

  testWidgets(
      'mobile txn card: 分类 chip + HH:MM + 账户首字母方块 (text assertions)',
      (tester) async {
    // 注入账户仓库:一个 expense(餐饮)账户 + 一个 asset(现金)账户,
    // 让 _CategoryChip / _AccountTag 有真实 account 可渲染。
    final accountRepo = _FakeAccountRepo();
    const expenseAcct = Account(
      id: 'a2',
      name: '餐饮',
      accountType: AccountType.expense,
      category: AccountCategory.otherAsset,
      currencyCode: 'CNY',
      initialBalanceCents: 0,
      currentBalanceCents: 0,
      ownership: Ownership.personal,
      status: AccountStatus.active,
    );
    const assetAcct = Account(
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
    when(() => accountRepo.list())
        .thenAnswer((_) async => const dartz.Right([expenseAcct, assetAcct]));

    // 交易带 transactionTime(HH:MM 来源)。
    when(() => txnRepo.list(any())).thenAnswer((_) async => dartz.Right(
        ListTransactionsResult(transactions: [
          Transaction(
            id: 'm1',
            transactionDate: DateTime(2026, 6, 19),
            transactionTime: DateTime(2026, 6, 19, 9, 5),
            description: '早餐',
            entries: const [
              TransactionEntry(
                  accountId: 'a1', debitCents: 1200, creditCents: 0),
              TransactionEntry(
                  accountId: 'a2', debitCents: 0, creditCents: 1200),
            ],
          ),
        ], nextPageToken: '')));

    // mobile viewport 375×900 触发 mobile 分支。
    tester.view.physicalSize = const Size(375, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // 包一层 RepositoryProvider<AccountRepository> 让页面 _loadAccounts 可解析。
    await tester.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(size: Size(375, 900)),
        child: Scaffold(
          body: RepositoryProvider<AccountRepository>.value(
            value: accountRepo,
            child: BlocProvider<TransactionBloc>(
              create: (_) {
                final b = TransactionBloc(txnRepo);
                b.add(const LoadTransactionsRequested());
                return b;
              },
              child: const TransactionsPage(),
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    // 分类 chip：显示账户名(餐饮)而非 category.label(其他资产)——对齐 OD
    // category name(account-as-category：expense 账户名即分类名)。
    expect(find.text('餐饮'), findsWidgets,
        reason: 'mobile 交易卡右侧应渲染分类 chip (账户名,对齐 OD category name)');
    // HH:MM 时间(transactionTime 09:05,副行显示「· 09:05」)
    expect(find.textContaining(RegExp(r'\d{2}:\d{2}')), findsWidgets,
        reason: 'mobile 副行应显示 HH:MM');
    // 账户首字母方块:_AccountTag 渲染 asset 账户名「现金」
    expect(find.text('现金'), findsWidgets,
        reason: 'mobile 副行应含账户首字母方块 + 账户名');
  });

  // ─────────── C1 fix regression: 非转账无 asset 账户不崩溃 ───────────
  //
  // _MobileTxnCard 非转账副行曾用 firstWhere(无 orElse)找 asset 账户;若交易
  // 全是 expense/income(无 asset)或 accountOf 全 null → StateError 崩溃。
  // 现加 orElse: () => txn.entries.first,本测试断言该场景渲染不崩溃。

  testWidgets(
      'mobile txn card: 非转账 entries 无 asset 账户渲染不崩溃 (C1 fix)',
      (tester) async {
    final accountRepo = _FakeAccountRepo();
    // 注入两个 expense 账户(非 asset),让 firstWhere(asset) 找不到匹配。
    const expenseAcct1 = Account(
      id: 'a1',
      name: '餐饮',
      accountType: AccountType.expense,
      category: AccountCategory.otherAsset,
      currencyCode: 'CNY',
      initialBalanceCents: 0,
      currentBalanceCents: 0,
      ownership: Ownership.personal,
      status: AccountStatus.active,
    );
    const expenseAcct2 = Account(
      id: 'a2',
      name: '交通',
      accountType: AccountType.expense,
      category: AccountCategory.otherAsset,
      currencyCode: 'CNY',
      initialBalanceCents: 0,
      currentBalanceCents: 0,
      ownership: Ownership.personal,
      status: AccountStatus.active,
    );
    when(() => accountRepo.list()).thenAnswer(
        (_) async => const dartz.Right([expenseAcct1, expenseAcct2]));

    // 非转账 compound:两条 entries 都是 expense 账户(无 asset)。
    when(() => txnRepo.list(any())).thenAnswer((_) async => dartz.Right(
        ListTransactionsResult(transactions: [
          Transaction(
            id: 'c1',
            transactionDate: DateTime(2026, 6, 19),
            transactionTime: DateTime(2026, 6, 19, 9, 5),
            description: '复合支出',
            entries: const [
              TransactionEntry(
                  accountId: 'a1', debitCents: 1200, creditCents: 0),
              TransactionEntry(
                  accountId: 'a2', debitCents: 0, creditCents: 1200),
            ],
          ),
        ], nextPageToken: '')));

    // mobile viewport 375×900 触发 mobile 分支。
    tester.view.physicalSize = const Size(375, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(size: Size(375, 900)),
        child: Scaffold(
          body: RepositoryProvider<AccountRepository>.value(
            value: accountRepo,
            child: BlocProvider<TransactionBloc>(
              create: (_) {
                final b = TransactionBloc(txnRepo);
                b.add(const LoadTransactionsRequested());
                return b;
              },
              child: const TransactionsPage(),
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    // 修复前:firstWhere 无 orElse → StateError: No element 崩溃,pumpAndSettle 抛错。
    // 修复后:回落到 entries.first,正常渲染描述文本。
    expect(find.text('复合支出'), findsOneWidget,
        reason: '无 asset 账户的非转账交易应正常渲染,不崩溃 (C1 fix)');
  });

  // ─────────── Task 2: _MobileFilterSheet 单元渲染 + 应用回调 ───────────
  //
  // sheet 在 Task 4 才组装进 _Content;此处直接 pump 单元 widget,
  // 验证渲染(标题/应用按钮) + 点击「应用筛选」回调 onApply。

  testWidgets('_MobileFilterSheet 渲染 + 应用回调', (tester) async {
    TxnFilterState? applied;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: MobileFilterSheet(
          initial: const TxnFilterState(),
          accountOptions: const [FilterOption('a1', '招商银行')],
          categoryOptions: const [FilterOption('food', '餐饮')],
          onApply: (s) => applied = s,
        ),
      ),
    ));

    expect(find.text('筛选交易'), findsOneWidget);
    expect(find.text('应用筛选'), findsOneWidget);

    // 时间范围三段进来后抽屉比窗口高:先把按钮滚进来再点。
    await tester.scrollUntilVisible(find.text('应用筛选'), 200,
        scrollable: _sheetScrollable);
    await tester.tap(find.text('应用筛选'));
    await tester.pumpAndSettle();

    expect(applied, isNotNull);
  });

  // ─────────── F81:手机页头与筛选抽屉 ───────────
  //
  // 单元 pump MobileHeader(公开 + @visibleForTesting),不依赖 _Content 组装。
  // 验证:范围标签与笔数(翻月箭头去掉了,ADR-17)+ 汇总条三格(收入/支出/净额)
  // + 展开后日均。

  testWidgets('MobileHeader:范围标签与笔数 + 汇总条三格 + 展开日均(F81 FR-23)',
      (t) async {
    await t.pumpWidget(MaterialApp(
      home: const Scaffold(
        body: MobileHeader(
          filter: TxnFilterState(range: TxnRange.month(2026, 6)),
          count: 12,
          totals: TxnTotals(
            incomeCents: 2480000,
            expenseCents: 1835000,
            activeDays: 30,
            dailyAvgCents: 61167,
          ),
        ),
      ),
    ));
    // 范围标签 · 共 N 笔
    expect(find.text('2026 年 6 月 · 共 12 笔'), findsOneWidget);
    // 汇总条三格(收入/支出/净额),数字取合计
    expect(find.text('收入'), findsOneWidget);
    expect(find.text('支出'), findsOneWidget);
    expect(find.text('净额'), findsOneWidget);
    expect(find.text('¥24800.00'), findsOneWidget);
    // 展开 toggle
    expect(find.text('查看月度明细'), findsOneWidget);
    await t.tap(find.text('查看月度明细'));
    await t.pumpAndSettle();
    // 展开后:日均(行名不再带「支出」)
    expect(find.text('日均'), findsOneWidget);
    expect(find.text('¥611.67'), findsOneWidget);
    // 展开区里的算法小字(design L10):与桌面日均卡下面那行同一个写法。
    expect(find.text('净额 ÷ 有收支的天数(30 天)'), findsOneWidget);
  });

  testWidgets('MobileHeader:净额为负时,展开区的日均带负号(FR-10:日均 = 净额 ÷ 天数)',
      (t) async {
    await t.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: MobileHeader(
          filter: TxnFilterState(range: TxnRange.month(2026, 6)),
          count: 12,
          totals: TxnTotals(
            incomeCents: 100000,
            expenseCents: 341900,
            activeDays: 3,
            dailyAvgCents: -80633,
          ),
        ),
      ),
    ));
    await t.tap(find.text('查看月度明细'));
    await t.pumpAndSettle();

    expect(find.text('日均'), findsOneWidget);
    expect(find.text('-¥806.33'), findsOneWidget,
        reason: '日均带负号:行名是「日均」,算的是净额的日均');
    expect(find.text('¥806.33'), findsNothing);
  });

  // ─────────── Task 4: _Content mobile 分支组装(_MobileAppBar + MobileHeader + _MobileList) ───────────
  //
  // mobile 分支显示 _MobileAppBar(标题) + MobileHeader(范围标签与笔数),
  // 隐藏 desktop _Header(标题「交易记录」) / SummaryCard / TxnFilterBar。
  //
  // 注:既有 mobile (390) test 用 _harness(MediaQuery size) 注入宽度,本 task 同样用
  // MediaQuery 包一层注入 mobile 宽度,与既有 mobile test 同源(Breakpoints 基于
  // MediaQuery.size.width),无需 tester.view.physicalSize。

  testWidgets(
      'mobile: _Content 显示 _MobileAppBar/_MobileHeader,隐藏 desktop _Header/TxnFilterBar',
      (t) async {
    // mobile viewport 375×900 触发 mobile 分支(Breakpoints mobileUpper=600)。
    await pumpPage(t, const Size(375, 900));

    // 手机顶栏标题(_MobileAppBar;F81 ADR-18:与桌面页头同名「交易记录」)。
    expect(find.text('交易记录'), findsOneWidget,
        reason: 'mobile 分支应渲染 _MobileAppBar');
    // 手机页头:范围标签与笔数(F81 ADR-17,取代原来的月份条)
    expect(find.text('全部时间 · 共 3 笔'), findsOneWidget,
        reason: 'mobile 分支应渲染 MobileHeader(范围标签 · 共 N 笔)');
    expect(find.text('交易管理'), findsNothing, reason: '旧页面名不再出现');
  });

  testWidgets('手机页头:范围标签与笔数,没有「上一月」「下一月」(F81 FR-23)', (t) async {
    await pumpPage(t, const Size(390, 900));

    expect(find.text('全部时间 · 共 3 笔'), findsOneWidget);
    expect(find.byTooltip('上一月'), findsNothing, reason: 'ADR-17:翻月箭头去掉');
    expect(find.byTooltip('下一月'), findsNothing, reason: 'ADR-17:翻月箭头去掉');
  });

  testWidgets('手机筛选抽屉:三段范围,应用后上报(F81 FR-23)', (t) async {
    final calls = <ListTransactionsParams>[];
    when(() => txnRepo.list(any())).thenAnswer((invocation) async {
      calls.add(invocation.positionalArguments.single as ListTransactionsParams);
      return dartz.Right(ListTransactionsResult(
          transactions: [_txn('t1', DateTime(2026, 6, 19))],
          nextPageToken: '',
          totalCount: 1));
    });

    await pumpPage(t, const Size(375, 900));
    await t.tap(find.byTooltip('筛选'));
    await t.pumpAndSettle();
    expect(find.text('时间范围'), findsOneWidget);
    expect(find.text('快捷范围'), findsOneWidget);
    expect(find.text('选择月份'), findsOneWidget);
    expect(find.text('自定义起止'), findsOneWidget);
    expect(find.text('月份'), findsNothing, reason: '原来的月份胶囊段没有了');

    // 快捷项选「上月」→ 应用。
    await t.tap(find.text('上月'));
    await t.pumpAndSettle();
    expect(calls, hasLength(1), reason: '选范围只动抽屉里的草稿');
    await t.scrollUntilVisible(find.text('应用筛选'), 200,
        scrollable: _sheetScrollable);
    await t.tap(find.text('应用筛选'));
    await t.pumpAndSettle();

    final now = DateTime.now();
    expect(calls, hasLength(2));
    expect(calls.last.dateFrom, DateTime(now.year, now.month - 1, 1),
        reason: '上报的范围是上月');
    expect(calls.last.dateTo, DateTime(now.year, now.month, 0));
    expect(find.text('筛选交易'), findsNothing, reason: '应用后抽屉关闭');
    expect(find.text('上月 · 共 1 笔'), findsOneWidget);

    // 再打开抽屉点「重置」→ 应用:范围回到本页的缺省(本月)。
    await t.tap(find.byTooltip('筛选'));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.text('重置'), 200, scrollable: _sheetScrollable);
    await t.tap(find.text('重置'));
    await t.pumpAndSettle();
    await t.tap(find.text('应用筛选'));
    await t.pumpAndSettle();

    expect(calls, hasLength(3));
    expect(calls.last.dateFrom, DateTime(now.year, now.month, 1),
        reason: '抽屉里的重置把范围回到本月');
    expect(find.text('本月 · 共 1 笔'), findsOneWidget);
  });

  testWidgets('手机筛选抽屉:自定义起止下面写明「两端都算在内」(design L10)',
      (t) async {
    await pumpPage(t, const Size(375, 900));
    await t.tap(find.byTooltip('筛选'));
    await t.pumpAndSettle();

    await t.scrollUntilVisible(find.text('两端都算在内'), 200,
        scrollable: _sheetScrollable);
    expect(find.text('两端都算在内'), findsOneWidget);
  });

  // F81 收尾裁定⑤(2026-12-23):手机筛选抽屉里的月份格照原型排成 4 列 × 3 行
  // (格子更宽、好点);桌面范围钮的面板照旧是 6 列 × 2 行,见
  // txn_range_button_test.dart。
  testWidgets('手机筛选抽屉:月份格 4 列 × 3 行(F81 收尾裁定⑤)', (t) async {
    await pumpPage(t, const Size(375, 900));
    await t.tap(find.byTooltip('筛选'));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.text('选择月份'), 200,
        scrollable: _sheetScrollable);

    Rect cell(int month) => t.getRect(find.byKey(ValueKey('txn-range-month-$month')));
    final lefts = <double>{for (var m = 1; m <= 12; m++) cell(m).left};
    final tops = <double>{for (var m = 1; m <= 12; m++) cell(m).top};
    expect(lefts.length, 4, reason: '一行四个月');
    expect(tops.length, 3, reason: '三行');

    // 排法照原型:1 月在左上,4 月在第一行末,5 月在 1 月正下方,12 月在右下。
    expect(cell(4).top, cell(1).top, reason: '1 到 4 月在同一行');
    expect(cell(5).left, cell(1).left, reason: '5 月换行,回到第一列');
    expect(cell(5).top, greaterThan(cell(1).top));
    expect(cell(12).left, cell(4).left, reason: '12 月在第四列');
    expect(cell(12).top, greaterThan(cell(8).top), reason: '12 月在第三行');
  });

  // F81 收尾裁定⑨(2026-12-23):手机筛选抽屉里不画「应用」钮(原型手机稿没有
  // 它,桌面面板才有)。选日期直接改抽屉里的时间范围,底部「应用筛选」统一应用
  // ——原先选好的日期要先点抽屉里那枚「应用」才进草稿,直接点「应用筛选」会
  // 丢掉。
  testWidgets('手机筛选抽屉:没有「应用」钮,选好的日期由「应用筛选」应用(F81 收尾裁定⑨)',
      (t) async {
    final calls = <ListTransactionsParams>[];
    when(() => txnRepo.list(any())).thenAnswer((invocation) async {
      calls.add(invocation.positionalArguments.single as ListTransactionsParams);
      return dartz.Right(ListTransactionsResult(
          transactions: [_txn('t1', DateTime(2026, 6, 19))],
          nextPageToken: '',
          totalCount: 1));
    });

    final now = DateTime.now();
    final endBox = find.byKey(const ValueKey('txn-range-end'));
    await pumpPage(t, const Size(375, 900));
    await t.tap(find.byTooltip('筛选'));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(endBox, 200, scrollable: _sheetScrollable);
    expect(find.byKey(const ValueKey('txn-range-apply')), findsNothing,
        reason: '抽屉里没有「应用」钮');
    expect(find.text('应用'), findsNothing);

    // 结束日期改成这个月的 15 号(日历格子上面补的日期不早于 23 号、下面
    // 补的不晚于 14 号,15 号只会有一格)。
    await t.tap(endBox);
    await t.pumpAndSettle();
    expect(find.byType(DatePickerDialog), findsOneWidget);
    await t.tap(find.text('15'));
    await t.pumpAndSettle();
    await t.tap(find.text('OK'));
    await t.pumpAndSettle();
    expect(find.byType(DatePickerDialog), findsNothing);
    expect(calls, hasLength(1), reason: '选日期只动抽屉里的草稿');
    final picked = DateTime(now.year, now.month, 15);
    final ymd =
        '${picked.year}-${picked.month.toString().padLeft(2, '0')}-${picked.day}';
    expect(find.text(ymd), findsOneWidget, reason: '结束框里是新选的日期');

    await t.scrollUntilVisible(find.text('应用筛选'), 200,
        scrollable: _sheetScrollable);
    await t.tap(find.text('应用筛选'));
    await t.pumpAndSettle();

    expect(calls, hasLength(2));
    expect(calls.last.dateFrom, DateTime(now.year, now.month, 1),
        reason: '开始还是框里的本月 1 号');
    expect(calls.last.dateTo, picked, reason: '应用的是选好的结束日期');
    expect(find.text('应用筛选'), findsNothing, reason: '应用后抽屉关闭');
  });

  // ─────────── Task 2 推迟的端到端 test: filterBtn tap → 筛选 sheet 弹 → 应用筛选 → 关 ───────────
  //
  // Task 2 reviewer 提醒:Task 2 仅单元 pump MobileFilterSheet;_MobileAppBar.filterBtn →
  // _showMobileFilterSheet → MobileFilterSheet 的端到端链路需在 Task 4 组装后验证。

  testWidgets(
      'mobile: filterBtn tap 弹出筛选 sheet,「应用筛选」关闭 sheet (端到端)',
      (t) async {
    await pumpPage(t, const Size(375, 900));

    // 1. _MobileAppBar 的筛选 IconButton(tooltip='筛选')
    final filterBtn = find.byTooltip('筛选');
    expect(filterBtn, findsOneWidget, reason: 'mobile appbar 应有筛选 btn');
    // 2. tap 弹出 MobileFilterSheet(标题「筛选交易」)
    await t.tap(filterBtn);
    await t.pumpAndSettle();
    expect(find.text('筛选交易'), findsOneWidget,
        reason: 'tap 筛选 btn 应弹出 MobileFilterSheet (标题「筛选交易」)');
    // F7:sheet 新增搜索+排序后内容变长,先把「应用筛选」滚进可视区再 tap。
    await t.scrollUntilVisible(
      find.text('应用筛选'),
      200,
      scrollable: _sheetScrollable,
    );
    // 3. tap「应用筛选」关闭 sheet
    await t.tap(find.text('应用筛选'));
    await t.pumpAndSettle();
    expect(find.text('筛选交易'), findsNothing,
        reason: 'tap 应用筛选 应关闭 sheet');
  });

  // ─────────── 反馈1a(反馈⑥ 回归):页身选区 scope 的真实鼠标拖选 ───────────
  // 根因:全局/路由层 scope 与多滚动容器并存 = 拖选边沿更新被静默丢弃
  // (Flutter #153004 家族);修法 = TransactionsPage 页身自包
  // 页面级组件 PageTextSelection(F82 起;过渡门在它里面)。本测用真实按下-拖动-抬起序列(完整手势
  // 竞技场)断言行内描述可选 —— 真机链路由 integration e2e 双面钉死。
  testWidgets('反馈1a:desktop 行内描述真实鼠标拖选 → 选区非空', (tester) async {
    await pumpPage(tester, const Size(1440, 900));

    final row = find.text('交易 t1');
    expect(row.evaluate(), isNotEmpty, reason: '夹具行在列');
    // 行文本落在页身 scope 内(层级自查:SelectionArea 祖先)。
    expect(
      find.descendant(of: find.byType(SelectionArea), matching: row),
      findsOneWidget,
      reason: '行文本应在页身的选区 scope 内(F82:页面级组件里的过渡门)',
    );

    final region = tester.state<SelectableRegionState>(
        find.byType(SelectableRegion).first);
    final center = tester.getCenter(row);
    final gesture = await tester.startGesture(center.translate(-6, 0),
        kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 100));
    for (var i = 0; i < 6; i++) {
      await gesture.moveBy(const Offset(8, 0));
      await tester.pump(const Duration(milliseconds: 30));
    }
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 200));

    expect(
      region.contextMenuButtonItems
          .any((i) => i.type == ContextMenuButtonType.copy),
      isTrue,
      reason: '反馈1a:拖选后选区非空(全局 scope 时代此处恒空)',
    );
    expect(region.selectionEndpoints.length, 2);
  });

  // ───────────────── F77(7/10):删除结清交易 ─────────────────

  group('F77 删除结清交易', () {
    test('settlementLookupOrNull:没注册时返回空,不抛', () {
      // 本组其余测试注册的端口都在 addTearDown 里注销干净了。
      expect(GetIt.instance.isRegistered<SettlementTransactionLookup>(), isFalse,
          reason: '前置:端口未注册(前面的测试须清干净)');
      expect(settlementLookupOrNull(), isNull);
    });

    testWidgets('本机模式(游客):初始化不查结清关联', (tester) async {
      final getIt = GetIt.instance;
      final lookup = _FakeLookup();
      getIt.registerSingleton<SettlementTransactionLookup>(lookup);
      addTearDown(() => getIt.unregister<SettlementTransactionLookup>());
      getIt.registerSingleton<SessionModeTracker>(
          SessionModeTracker()..isGuest = true);
      addTearDown(() => getIt.unregister<SessionModeTracker>());

      await pumpPage(tester, const Size(1440, 900));
      verifyZeroInteractions(lookup);
    });

    testWidgets('本机模式(登录离线):初始化不查结清关联', (tester) async {
      final getIt = GetIt.instance;
      final lookup = _FakeLookup();
      getIt.registerSingleton<SettlementTransactionLookup>(lookup);
      addTearDown(() => getIt.unregister<SettlementTransactionLookup>());
      getIt.registerSingleton<SessionModeTracker>(SessionModeTracker()
        ..isGuest = false
        ..online = false);
      addTearDown(() => getIt.unregister<SessionModeTracker>());

      await pumpPage(tester, const Size(1440, 900));
      verifyZeroInteractions(lookup);
    });

    testWidgets('右键删除结清交易:确认框标题「删除结清交易」,确认后走仓库删除',
        (tester) async {
      final getIt = GetIt.instance;
      // 本机模式(无 tracker):点「删除」时现查一次 → 结清专用确认框。
      final lookup = _FakeLookup();
      getIt.registerSingleton<SettlementTransactionLookup>(lookup);
      addTearDown(() => getIt.unregister<SettlementTransactionLookup>());
      when(() => lookup.settlementLinkFor('t1'))
          .thenAnswer((_) async => _settlementLink);
      // 右键删除直连 getIt 里的仓库。
      getIt.registerSingleton<TransactionRepository>(txnRepo);
      addTearDown(() => getIt.unregister<TransactionRepository>());
      when(() => txnRepo.delete('t1'))
          .thenAnswer((_) async => const dartz.Right(null));

      await pumpPage(tester, const Size(1440, 900));
      final row = find.text('交易 t1');

      await _rightClick(tester, row);
      await tester.tap(find.text('删除').last);
      await tester.pumpAndSettle();

      expect(find.text('删除结清交易'), findsOneWidget);
      expect(
          find.text(
              '这是「银行A」的结清交易。删除后,3 期会退回未还,还款账户和贷款账户的余额回到结清之前。'),
          findsOneWidget);
      expect(find.text('删除并撤销结清'), findsOneWidget);

      await tester.tap(find.text('删除并撤销结清'));
      await tester.pumpAndSettle();
      verify(() => txnRepo.delete('t1')).called(1);
      // toast 3s Timer 收尾(免悬挂)。
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
    });

    testWidgets('结清交易、登录在线:「删除」项置灰,后面一行写明原因',
        (tester) async {
      final getIt = GetIt.instance;
      getIt.registerSingleton<SessionModeTracker>(
          SessionModeTracker()..isGuest = false);
      addTearDown(() => getIt.unregister<SessionModeTracker>());
      final lookup = _FakeLookup();
      getIt.registerSingleton<SettlementTransactionLookup>(lookup);
      addTearDown(() => getIt.unregister<SettlementTransactionLookup>());
      // 单行夹具:初始化只查这一行一次,断言口径简单。
      when(() => txnRepo.list(any())).thenAnswer((_) async => dartz.Right(
          ListTransactionsResult(
              transactions: [_txn('t1', DateTime(2026, 6, 19))],
              nextPageToken: '')));
      when(() => lookup.settlementLinkFor('t1'))
          .thenAnswer((_) async => _settlementLink);

      await pumpPage(tester, const Size(1440, 900));
      // 在线:初始化每行查一次结清关联。
      verify(() => lookup.settlementLinkFor('t1')).called(1);

      final row = find.text('交易 t1');
      await _rightClick(tester, row);
      // 「删除」项灰显 + 后面一行说明。菜单次序是 F81 的(编辑、复制交易、
      // 复制备注、删除):按文案找项、不写下标,说明行紧跟在「删除」后面。
      final region =
          tester.widget<ContextMenuRegion>(find.byType(ContextMenuRegion));
      final deleteAt = region.items.indexWhere((i) => i.label == '删除');
      expect(deleteAt, region.items.length - 2, reason: '「删除」是倒数第二项');
      expect(region.items[deleteAt].enabled, isFalse,
          reason: '查到结清关联 → 置灰');
      expect(region.items[deleteAt + 1].label, kSettlementDeleteOnlineNote);
      expect(region.items[deleteAt + 1].enabled, isFalse, reason: '说明行不可点');
      expect(find.text(kSettlementDeleteOnlineNote), findsOneWidget);

      // 点「删除」不出确认框、不删除。
      await tester.tap(find.text('删除').last);
      await tester.pumpAndSettle();
      expect(find.text('删除交易'), findsNothing,
          reason: '在线:点「删除」不出确认框');
      expect(find.text('删除结清交易'), findsNothing);
      verifyNever(() => txnRepo.delete(any()));
    });

    testWidgets('普通交易:右键菜单与确认框与现在逐字相同', (tester) async {
      final getIt = GetIt.instance;
      // 本机模式、端口未注册:零查询,右键菜单/确认框与现在一致。
      getIt.registerSingleton<TransactionRepository>(txnRepo);
      addTearDown(() => getIt.unregister<TransactionRepository>());

      await pumpPage(tester, const Size(1440, 900));
      final row = find.text('交易 t1');

      await _rightClick(tester, row);
      expect(find.text('编辑'), findsOneWidget);
      expect(find.text('删除'), findsOneWidget);
      expect(find.text('复制备注'), findsOneWidget);
      expect(find.text(kSettlementDeleteOnlineNote), findsNothing);

      await tester.tap(find.text('删除').last);
      await tester.pumpAndSettle();
      expect(find.text('删除交易'), findsOneWidget);
      expect(
          find.text(
              '删除「交易 t1」将生成一条冲销分录，撤销该笔借贷记录。此操作不可撤销。'),
          findsOneWidget);
      expect(find.text('取消'), findsOneWidget);
      // 菜单已随点项关闭,只剩对话框的「删除」钮(红字)。
      expect(find.text('删除'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      verifyNever(() => txnRepo.delete(any()));
    });

    // 评审修复 1(State 缓存错挂):_settlementLink 是「某一笔交易」的属性;
    // ListView.builder 按下标复用元素,行不按交易 id 设 key 时,列表变动后
    // 旧交易的关联会被带到占这个行位的另一笔交易上。
    testWidgets('列表变动后行位复用,不把结清关联错挂到别的行(评审修复 1)',
        (tester) async {
      final getIt = GetIt.instance;
      getIt.registerSingleton<SessionModeTracker>(
          SessionModeTracker()..isGuest = false);
      addTearDown(() => getIt.unregister<SessionModeTracker>());
      final lookup = _FakeLookup();
      getIt.registerSingleton<SettlementTransactionLookup>(lookup);
      addTearDown(() => getIt.unregister<SettlementTransactionLookup>());
      // 只有 t1 是结清交易;别的交易(含 t2)一律返回空。
      when(() => lookup.settlementLinkFor(any()))
          .thenAnswer((_) async => null);
      when(() => lookup.settlementLinkFor('t1'))
          .thenAnswer((_) async => _settlementLink);
      when(() => txnRepo.list(any())).thenAnswer((_) async => dartz.Right(
          ListTransactionsResult(transactions: [
            _txn('t1', DateTime(2026, 6, 19)),
            _txn('t2', DateTime(2026, 6, 18)),
          ], nextPageToken: '')));

      await pumpPage(tester, const Size(1440, 900));

      // 起始:第一行是结清交易 t1 → 「删除」置灰 + 说明行。
      ContextMenuRegion regionOf(String desc) =>
          tester.widget<ContextMenuRegion>(find.ancestor(
              of: find.text(desc),
              matching: find.byType(ContextMenuRegion)));
      MenuItemData itemOf(ContextMenuRegion r, String label) =>
          r.items.firstWhere((i) => i.label == label);
      expect(itemOf(regionOf('交易 t1'), '删除').enabled, isFalse,
          reason: '夹具自检:t1 查到结清关联,删除置灰');
      expect(
          regionOf('交易 t1')
              .items
              .any((i) => i.label == kSettlementDeleteOnlineNote),
          isTrue);

      // 列表变动(换筛选重查):t1 退出列表,t2 占到第一个行位。
      when(() => txnRepo.list(any())).thenAnswer((_) async => dartz.Right(
          ListTransactionsResult(transactions: [
            _txn('t2', DateTime(2026, 6, 18)),
          ], nextPageToken: '')));
      // 汇总卡的标题也叫「支出」(F81):照本文件其余测试点类型分段。
      await tester.tap(_typeSeg('支出'));
      await tester.pumpAndSettle();

      // 该行现在承载的是普通交易 t2:删除可点、没有说明行。
      expect(itemOf(regionOf('交易 t2'), '删除').enabled, isTrue,
          reason: 't2 不是结清交易,不能带着 t1 的关联被置灰');
      expect(
          regionOf('交易 t2')
              .items
              .any((i) => i.label == kSettlementDeleteOnlineNote),
          isFalse,
          reason: 't2 行不应有说明行');

      // 右键删除 → 普通确认框(不是结清专用文案)。
      await _rightClick(tester, find.text('交易 t2'));
      expect(find.text(kSettlementDeleteOnlineNote), findsNothing);
      await tester.tap(find.text('删除').last);
      await tester.pumpAndSettle();
      expect(find.text('删除交易'), findsOneWidget,
          reason: '普通交易弹普通确认框');
      expect(find.text('删除结清交易'), findsNothing);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      verifyNever(() => txnRepo.delete(any()));
    });
  });
}
