// F81 列表按月分段、合计、页脚、空状态、页面名称(spec FR-5 到 FR-10、FR-13、
// FR-16、FR-18、FR-24;design L8)。
//
// 挂法照 transactions_page_test.dart:真 bloc + 仓库替身,替身按参数返回一页
// (带总数与合计)。断言的都是页面上逐字出现的文字与上下位置。
import 'package:dartz/dartz.dart' as dartz;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:yucai_client/account/domain/repositories/account_repository.dart';
import 'package:yucai_client/core/theme/app_design.dart' show YucaiTheme;
import 'package:yucai_client/core/selection/tracked_list_view.dart';
import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_repository.dart';
import 'package:yucai_client/transaction/domain/txn_range.dart';
import 'package:yucai_client/transaction/domain/value_objects.dart';
import 'package:yucai_client/transaction/presentation/bloc/transaction_bloc.dart';
import 'package:yucai_client/transaction/presentation/bloc/transaction_event.dart';
import 'package:yucai_client/transaction/presentation/pages/transactions_page.dart';
import 'package:yucai_client/transaction/presentation/widgets/filter_bar.dart';
import 'package:yucai_client/transaction/presentation/widgets/summary_card.dart';

class _FakeTxnRepo extends Mock implements TransactionRepository {}
class _FakeAccountRepo extends Mock implements AccountRepository {}

Transaction _txn(String id, DateTime date) {
  return Transaction(
    id: id,
    transactionDate: date,
    description: '交易 $id',
    entries: const [
      TransactionEntry(accountId: 'a1', debitCents: 5000, creditCents: 0),
      TransactionEntry(accountId: 'a2', debitCents: 0, creditCents: 5000),
    ],
  );
}

List<Transaction> _day(String prefix, DateTime day, int count) => [
      for (var i = 1; i <= count; i++)
        _txn('$prefix$i', DateTime(day.year, day.month, day.day, 12, i)),
    ];

const _desktop = Size(1440, 900);
const _mobile = Size(390, 844);

final _pageScrollable = find
    .descendant(
      of: find.byType(RefreshIndicator),
      matching: find.byType(Scrollable),
    )
    .first;

Finder _inSummary(String text) =>
    find.descendant(of: find.byType(SummaryCard), matching: find.text(text));

/// 月节头的底色:节头文字外面最近的那一层容器。
Color? _bandColor(WidgetTester t, String headerText) =>
    (t.widget<Container>(_band(headerText)).decoration as BoxDecoration).color;

/// 月节头的色带:节头文字外面最近的那一层容器。
Finder _band(String headerText) => find
    .ancestor(of: find.text(headerText), matching: find.byType(Container))
    .first;

/// 挂页面:真 bloc + 仓库替身。[answer] 按收到的参数回一页;返回仓库收到的
/// 每一次查询参数。画布按 [size] 设真实尺寸(只改 MediaQuery 的话真实画布
/// 还是 800×600,「不滚动就看得到」验不真)。
Future<List<ListTransactionsParams>> pumpList(
  WidgetTester t, {
  required Size size,
  required ListTransactionsResult Function(ListTransactionsParams p) answer,
  TxnFilterState filter = TxnFilterState.listPageDefault,
}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);

  final txnRepo = _FakeTxnRepo();
  final accountRepo = _FakeAccountRepo();
  final calls = <ListTransactionsParams>[];
  when(() => txnRepo.list(any())).thenAnswer((invocation) async {
    final p = invocation.positionalArguments.single as ListTransactionsParams;
    calls.add(p);
    return dartz.Right(answer(p));
  });
  when(() => accountRepo.list())
      .thenAnswer((_) async => const dartz.Right([]));

  await t.pumpWidget(MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(size: size),
      child: Scaffold(
        body: RepositoryProvider<AccountRepository>.value(
          value: accountRepo,
          child: BlocProvider<TransactionBloc>(
            create: (_) => TransactionBloc(txnRepo)
              ..add(LoadTransactionsRequested(
                  filter: filter,
                  pageSize: TransactionsPage.listPageSize)),
            child: const TransactionsPage(),
          ),
        ),
      ),
    ),
  ));
  await t.pumpAndSettle();
  return calls;
}

/// 12 月 8 笔:10 日 2 笔、12 日 6 笔;收入 8,000.00、支出 3,419.00。
const _decTotals = TxnTotals(
  incomeCents: 800000,
  expenseCents: 341900,
  activeDays: 5,
  dailyAvgCents: 91620,
  byMonth: {
    '2026-12': TxnMonthTotals(count: 8, incomeCents: 800000, expenseCents: 341900),
  },
  countByDay: {'2026-12-10': 2, '2026-12-12': 6},
);

List<Transaction> _decRows() => [
      ..._day('a', DateTime(2026, 12, 12), 6),
      ..._day('b', DateTime(2026, 12, 10), 2),
    ];

void main() {
  setUp(() {
    registerFallbackValue(const ListTransactionsParams());
  });

  group('按月分段(FR-5、FR-6、FR-16)', () {
    testWidgets('1440×900、默认筛选:不滚动就能看到本月这一节,节上写着月份、笔数、收支小计',
        (t) async {
      await pumpList(
        t,
        size: _desktop,
        answer: (_) => ListTransactionsResult(
            transactions: _decRows(), nextPageToken: '', totalCount: 8, totals: _decTotals),
      );

      expect(find.text('2026 年 12 月'), findsOneWidget);
      expect(find.text('8 笔'), findsOneWidget);
      expect(find.text('收入 8,000.00'), findsOneWidget);
      expect(find.text('支出 3,419.00'), findsOneWidget);
      // 三段文字中间用「·」隔开:与「8 笔」同在一行里的「·」有两个。
      final headerRow =
          find.ancestor(of: find.text('8 笔'), matching: find.byType(Row)).first;
      expect(find.descendant(of: headerRow, matching: find.text('·')),
          findsNWidgets(2));
      // 没滚动就看得见:月节头的底边在窗口里。
      expect(t.getBottomLeft(find.text('2026 年 12 月')).dy,
          lessThanOrEqualTo(_desktop.height));
      // 样式照原型:全宽的强调色淡底色带。
      expect(_bandColor(t, '2026 年 12 月'), YucaiTheme.light().accentSoft);
    });

    testWidgets('跨两个月:11 月一节在前、10 月一节在后;日表头写着日期、星期和当天笔数',
        (t) async {
      await pumpList(
        t,
        size: _desktop,
        answer: (_) => ListTransactionsResult(
          transactions: [
            ..._day('n', DateTime(2026, 11, 20), 1),
            ..._day('m', DateTime(2026, 11, 3), 1),
            ..._day('o', DateTime(2026, 10, 5), 3),
          ],
          nextPageToken: '',
          totalCount: 5,
          totals: const TxnTotals(
            byMonth: {
              '2026-11': TxnMonthTotals(count: 2, incomeCents: 0, expenseCents: 10000),
              '2026-10': TxnMonthTotals(count: 3, incomeCents: 0, expenseCents: 15000),
            },
            countByDay: {'2026-11-20': 1, '2026-11-03': 1, '2026-10-05': 3},
          ),
        ),
      );

      final nov = find.text('2026 年 11 月');
      final oct = find.text('2026 年 10 月');
      expect(nov, findsOneWidget);
      expect(oct, findsOneWidget);
      expect(t.getTopLeft(nov).dy, lessThan(t.getTopLeft(oct).dy),
          reason: '日期降序:近的月份在上');
      // 各节的笔数是整月的数。
      expect(find.text('2 笔'), findsOneWidget);
      expect(find.text('3 笔'), findsOneWidget);
      // 日表头:日期 · 星期 · 当天笔数。
      expect(find.text('11 月 20 日 · 周五 · 1 笔'), findsOneWidget);
      expect(find.text('11 月 3 日 · 周二 · 1 笔'), findsOneWidget);
      expect(find.text('10 月 5 日 · 周一 · 3 笔'), findsOneWidget);
    });

    testWidgets('手机宽度:月节头只写月份和笔数,日表头不写星期', (t) async {
      await pumpList(
        t,
        size: _mobile,
        answer: (_) => ListTransactionsResult(
          transactions: _decRows(),
          nextPageToken: '',
          totalCount: 8,
          totals: _decTotals,
        ),
      );

      expect(find.text('2026 年 12 月 · 8 笔'), findsOneWidget);
      expect(find.text('12 月 12 日 · 6 笔'), findsOneWidget);
      expect(find.textContaining('周'), findsNothing);
      expect(_bandColor(t, '2026 年 12 月 · 8 笔'), YucaiTheme.light().accentSoft);
    });

    // F81 收尾裁定⑦⑧(2026-12-23):月节头的高度照原型 v26(整条最少 36,加
    // 两条线 38;原先沿用旧节头的内边距,49);手机上照原型是通栏的色带、文字
    // 靠左(原先列表项外面有一层居中,色带按文字宽度收缩,成了居中的一小块)。
    testWidgets('桌面:月节头连上下两条线约 38 高,撑满列表宽度(F81 收尾裁定⑦)',
        (t) async {
      await pumpList(
        t,
        size: _desktop,
        answer: (_) => ListTransactionsResult(
            transactions: _decRows(), nextPageToken: '', totalCount: 8, totals: _decTotals),
      );

      final band = t.getRect(_band('2026 年 12 月'));
      expect(band.height, closeTo(38, 1.5), reason: '文字约 19,上下各留 8,加两条线');
      // 2026-12-12 是周六。
      final day = t.getRect(find.text('12 月 12 日 · 周六 · 6 笔'));
      expect(band.left, lessThanOrEqualTo(day.left));
      expect(band.right, greaterThanOrEqualTo(day.right));
    });

    testWidgets('手机:月节头是通栏的色带,文字靠左(F81 收尾裁定⑧)', (t) async {
      await pumpList(
        t,
        size: _mobile,
        answer: (_) => ListTransactionsResult(
            transactions: _decRows(), nextPageToken: '', totalCount: 8, totals: _decTotals),
      );

      const title = '2026 年 12 月 · 8 笔';
      final band = t.getRect(_band(title));
      final text = t.getRect(find.text(title));
      // 原先色带按文字宽度收缩(约 262),外面那层居中让它成了一小块。
      expect(band.width, greaterThan(_mobile.width * 0.85), reason: '通栏');
      expect(text.left - band.left, lessThan(24), reason: '文字靠左');
      expect(band.height, closeTo(38, 1.5), reason: '高度与桌面同一种画法');
    });

    testWidgets('月小计的数字;还款不计入', (t) async {
      await pumpList(
        t,
        size: _desktop,
        answer: (_) => ListTransactionsResult(
          transactions: [
            ..._day('n', DateTime(2026, 11, 20), 1),
            ..._day('o', DateTime(2026, 10, 5), 3),
          ],
          nextPageToken: '',
          totalCount: 4,
          // 10 月:收入 8,000.00、支出 100.00 + 120.00;11 月只有一笔 2,000.00 的还款。
          totals: const TxnTotals(
            byMonth: {
              '2026-11': TxnMonthTotals(count: 1, incomeCents: 0, expenseCents: 0),
              '2026-10': TxnMonthTotals(count: 3, incomeCents: 800000, expenseCents: 22000),
            },
          ),
        ),
      );

      expect(find.text('3 笔'), findsOneWidget);
      expect(find.text('收入 8,000.00'), findsOneWidget);
      expect(find.text('支出 220.00'), findsOneWidget);
      expect(find.text('1 笔'), findsOneWidget);
      expect(find.text('收入 0.00'), findsOneWidget);
      expect(find.text('支出 0.00'), findsOneWidget);
    });

    testWidgets('日期升序:仍按月分段,最早的月份在最上面', (t) async {
      await pumpList(
        t,
        size: _desktop,
        filter: TxnFilterState.listPageDefault.copyWith(sortDir: TxnSortDir.asc),
        answer: (_) => ListTransactionsResult(
          transactions: [
            ..._day('o', DateTime(2026, 10, 5), 1),
            ..._day('n', DateTime(2026, 11, 20), 1),
          ],
          nextPageToken: '',
          totalCount: 2,
          totals: const TxnTotals(byMonth: {
            '2026-11': TxnMonthTotals(count: 1),
            '2026-10': TxnMonthTotals(count: 1),
          }),
        ),
      );

      expect(
          t.getTopLeft(find.text('2026 年 10 月')).dy,
          lessThan(t.getTopLeft(find.text('2026 年 11 月')).dy),
          reason: '升序:早的月份在上');
    });

    testWidgets('按金额排序:没有月节头和日表头,行照常', (t) async {
      await pumpList(
        t,
        size: _desktop,
        filter: TxnFilterState.listPageDefault
            .copyWith(sortKey: TxnSortKey.amount),
        answer: (_) => ListTransactionsResult(
          transactions: [
            ..._day('n', DateTime(2026, 11, 20), 1),
            ..._day('o', DateTime(2026, 10, 5), 1),
          ],
          nextPageToken: '',
          totalCount: 2,
          totals: _decTotals,
        ),
      );

      expect(find.text('2026 年 11 月'), findsNothing);
      expect(find.text('2026 年 10 月'), findsNothing);
      expect(find.textContaining(RegExp(r'\d+ 月 \d+ 日')), findsNothing);
      expect(find.text('1 笔'), findsNothing);
      expect(find.text('交易 n1'), findsOneWidget);
      expect(find.text('交易 o1'), findsOneWidget);
    });

    testWidgets('某月 60 笔只加载了 50:月节头与日表头写着整月的数', (t) async {
      await pumpList(
        t,
        size: _desktop,
        answer: (_) => ListTransactionsResult(
          transactions: _day('p', DateTime(2026, 12, 15), 50),
          nextPageToken: 'c1',
          totalCount: 60,
          // 当天其实有 60 笔(同一天),只加载了 50 笔。
          totals: const TxnTotals(
            byMonth: {
              '2026-12': TxnMonthTotals(count: 60, incomeCents: 1, expenseCents: 2),
            },
            countByDay: {'2026-12-15': 60},
          ),
        ),
      );

      expect(find.text('2026 年 12 月'), findsOneWidget);
      expect(find.text('60 笔'), findsOneWidget, reason: '整月的笔数,不是已加载的 50');
      expect(find.text('收入 0.01'), findsOneWidget);
      expect(find.text('支出 0.02'), findsOneWidget);
      expect(find.text('12 月 15 日 · 周二 · 60 笔'), findsOneWidget,
          reason: '当天的笔数也是合计里的数,不是已加载的 50');
    });

    testWidgets('全部时间:页头是全部笔数,按月分段,最早的月份在最后(FR-16)', (t) async {
      await pumpList(
        t,
        size: _desktop,
        filter: const TxnFilterState(range: TxnRange.allTime),
        answer: (_) => ListTransactionsResult(
          transactions: [
            ..._day('d', DateTime(2026, 12, 2), 1),
            ..._day('n', DateTime(2026, 11, 20), 1),
            ..._day('o', DateTime(2026, 10, 5), 1),
          ],
          nextPageToken: '',
          totalCount: 3,
          totals: _decTotals,
        ),
      );

      expect(find.text('全部时间 · 共 3 笔'), findsOneWidget);
      final dec = t.getTopLeft(find.text('2026 年 12 月')).dy;
      final nov = t.getTopLeft(find.text('2026 年 11 月')).dy;
      final oct = t.getTopLeft(find.text('2026 年 10 月')).dy;
      expect(dec, lessThan(nov));
      expect(nov, lessThan(oct), reason: '日期降序:最早的月份在最后');
    });
  });

  group('页头与页脚(FR-7、FR-18)', () {
    testWidgets('页头笔数是总数;还有更多时页脚写「已显示 N 笔 · 共 M 笔」,加载完换一句',
        (t) async {
      // 第一页只有 3 行(比一屏短):不滚动就看得到页脚,也不会触发加载更多。
      await pumpList(
        t,
        size: _desktop,
        answer: (p) => p.pageToken == null
            // 「共 120 笔」是总数;已显示的是已加载的 3 笔。
            ? ListTransactionsResult(
                transactions: _day('p', DateTime(2026, 12, 15), 3),
                nextPageToken: 'c1',
                totalCount: 120,
                totals: _decTotals)
            : ListTransactionsResult(
                transactions: _day('q', DateTime(2026, 12, 10), 2),
                nextPageToken: '',
                totalCount: 120,
                totals: _decTotals),
      );

      expect(find.text('本月 · 共 120 笔'), findsOneWidget);
      expect(find.text('已显示 3 笔 · 共 120 笔'), findsOneWidget);
      // 没有上一页、下一页、页码一类的控件。
      expect(find.byTooltip('上一页'), findsNothing);
      expect(find.byTooltip('下一页'), findsNothing);
      expect(find.textContaining(RegExp(r'第 \d+ 页')), findsNothing);

      // 拖一下(列表比一屏短,拖动照样发滚动结束通知)→ 加载下一页;这一页
      // 是最后一页 → 页脚换成「已全部加载 · 共 120 笔」。
      await t.drag(find.byType(TrackedListView), const Offset(0, -200));
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('交易 q1'), findsOneWidget, reason: '第二页追加进来');
      expect(find.text('已全部加载 · 共 120 笔'), findsOneWidget);
      expect(find.text('已显示 3 笔 · 共 120 笔'), findsNothing);
    });

    testWidgets('全部加载完:页脚写「已全部加载 · 共 M 笔」', (t) async {
      await pumpList(
        t,
        size: _desktop,
        answer: (_) => ListTransactionsResult(
          transactions: _decRows(),
          nextPageToken: '',
          totalCount: 120,
          totals: _decTotals,
        ),
      );

      await t.scrollUntilVisible(find.text('已全部加载 · 共 120 笔'), 200,
          scrollable: _pageScrollable);
      expect(find.text('已全部加载 · 共 120 笔'), findsOneWidget);
      expect(find.textContaining('已显示 '), findsNothing);
    });

    testWidgets('筛选之后:页头是筛选后的总数', (t) async {
      await pumpList(
        t,
        size: _desktop,
        filter: TxnFilterState.listPageDefault.copyWith(searchText: '午餐'),
        answer: (_) => ListTransactionsResult(
          transactions: _day('s', DateTime(2026, 12, 8), 2),
          nextPageToken: '',
          totalCount: 73,
          totals: _decTotals,
        ),
      );

      expect(find.text('本月 · 共 73 笔'), findsOneWidget);
      expect(find.text('已全部加载 · 共 73 笔'), findsOneWidget);
    });
  });

  // ───────── 整功能评审 G2-St-2、G2-Sp-3:月节头的取色 ─────────
  group('月节头的取色(照原型登记的令牌)', () {
    testWidgets('收入小计用正数色,支出小计用默认前景色', (t) async {
      await pumpList(
        t,
        size: _desktop,
        answer: (_) => ListTransactionsResult(
          transactions: _decRows(),
          nextPageToken: '',
          totalCount: 8,
          totals: _decTotals,
        ),
      );

      final theme = YucaiTheme.light();
      Color colorOf(String text) =>
          t.widget<Text>(find.text(text)).style!.color!;
      expect(colorOf('收入 8,000.00'), theme.positive);
      expect(colorOf('支出 3,419.00'), theme.fg,
          reason: '浅色主题下默认前景色压在淡底上约 17 比 1,负数色只有 4.46');
    });
  });

  group('汇总卡(FR-8、FR-9、FR-10)', () {
    testWidgets('净额为负时:净额卡与日均卡都带负号——日均就是净额 ÷ 天数(FR-10)',
        (t) async {
      // 收入 1,000.00、支出 3,419.00:净额 −2,419.00;3 天有收支,日均 −806.33。
      await pumpList(
        t,
        size: _desktop,
        answer: (_) => const ListTransactionsResult(
          transactions: [],
          nextPageToken: '',
          totals: TxnTotals(
            incomeCents: 100000,
            expenseCents: 341900,
            activeDays: 3,
            dailyAvgCents: -80633,
          ),
        ),
      );

      expect(find.text('-¥2,419.00'), findsOneWidget, reason: '净额');
      expect(_inSummary('-¥806.33'), findsOneWidget,
          reason: '日均带负号:与净额同号,小字写的就是净额 ÷ 天数');
      expect(find.text('¥806.33'), findsNothing);
      expect(find.text('净额 ÷ 有收支的天数(3 天)'), findsOneWidget);
    });

    testWidgets('四张卡取合计;标题不带「本月」;日均下面写着算法与天数', (t) async {
      await pumpList(
        t,
        size: _desktop,
        answer: (_) => ListTransactionsResult(
          transactions: _decRows(),
          nextPageToken: '',
          totalCount: 8,
          totals: _decTotals,
        ),
      );

      for (final title in ['收入', '支出', '净额', '日均']) {
        expect(_inSummary(title), findsOneWidget, reason: title);
      }
      expect(find.descendant(of: find.byType(SummaryCard), matching: find.textContaining('本月')),
          findsNothing);
      expect(find.text('¥8,000.00'), findsOneWidget);
      expect(find.text('¥3,419.00'), findsOneWidget);
      // 净额 = 收入 − 支出。
      expect(find.text('¥4,581.00'), findsOneWidget);
      // 日均 = 4,581.00 ÷ 5 天。
      expect(find.text('¥916.20'), findsOneWidget);
      expect(find.text('净额 ÷ 有收支的天数(5 天)'), findsOneWidget);
    });

    testWidgets('选了往月:四张卡的数取那个月的合计,标题不写「本月」(FR-9)', (t) async {
      // 替身只对「2025 年 10 月」这个区间给出收支;区间不对就是 0。
      await pumpList(
        t,
        size: _desktop,
        filter: const TxnFilterState(range: TxnRange.month(2025, 10)),
        answer: (p) => ListTransactionsResult(
          transactions: _day('o', DateTime(2025, 10, 6), 1),
          nextPageToken: '',
          totalCount: 1,
          totals: p.dateFrom == DateTime(2025, 10, 1) &&
                  p.dateTo == DateTime(2025, 10, 31)
              ? const TxnTotals(
                  incomeCents: 500000,
                  expenseCents: 80000,
                  activeDays: 1,
                  dailyAvgCents: 420000)
              : const TxnTotals(),
        ),
      );

      expect(find.text('2025 年 10 月 · 共 1 笔'), findsOneWidget,
          reason: '范围写在页头');
      expect(find.text('¥5,000.00'), findsOneWidget, reason: '收入是 2025 年 10 月的');
      expect(find.text('¥800.00'), findsOneWidget, reason: '支出是 2025 年 10 月的');
      expect(find.text('¥4,200.00'), findsNWidgets(2),
          reason: '净额与日均都是 4,200.00(那个月只有一天有收支)');
      expect(
          find.descendant(
              of: find.byType(SummaryCard), matching: find.textContaining('本月')),
          findsNothing,
          reason: '选了往月,标题不写「本月」');
    });

    testWidgets('没有符合条件的交易:四张都是 0.00,小字写「0 天」', (t) async {
      await pumpList(
        t,
        size: _desktop,
        answer: (_) => const ListTransactionsResult(transactions: [], nextPageToken: ''),
      );

      expect(_inSummary('¥0.00'), findsNWidgets(4));
      expect(find.text('净额 ÷ 有收支的天数(0 天)'), findsOneWidget);
    });
  });

  group('空状态(FR-13)', () {
    testWidgets('没有符合条件的交易:页头 0 笔,空状态里的「查看全部时间」只换范围', (t) async {
      const filter = TxnFilterState(
        range: TxnRange.month(2026, 10),
        type: TxnTypeFilter.expense,
        searchText: '打车',
        sortDir: TxnSortDir.asc,
      );
      final calls = await pumpList(
        t,
        size: _desktop,
        filter: filter,
        answer: (_) => const ListTransactionsResult(transactions: [], nextPageToken: ''),
      );

      expect(find.text('2026 年 10 月 · 共 0 笔'), findsOneWidget);
      expect(find.text('2026 年 10 月还没有交易'), findsOneWidget);
      expect(find.text('可以换一个时间范围,或者直接看全部'), findsOneWidget);
      expect(find.text('本月暂无交易'), findsNothing);

      await t.tap(find.text('查看全部时间'));
      await t.pumpAndSettle();

      expect(calls, hasLength(2));
      expect(calls.last.dateFrom, isNull, reason: '范围换成全部时间');
      expect(calls.last.dateTo, isNull);
      expect(calls.last.typeFilter, TxnFlavour.expense, reason: '其余筛选不变');
      expect(calls.last.searchText, '打车');
      expect(calls.last.sortDir, TxnSortDir.asc);
    });

    // 整功能评审 G2-St-2、G2-Sp-4:按钮沿用原型的描边钮。
    testWidgets('「查看全部时间」的文字是默认前景色、描边是边框色', (t) async {
      await pumpList(
        t,
        size: _desktop,
        filter: const TxnFilterState(range: TxnRange.month(2026, 10)),
        answer: (_) =>
            const ListTransactionsResult(transactions: [], nextPageToken: ''),
      );

      final theme = YucaiTheme.light();
      final text = t.renderObject<RenderParagraph>(find.descendant(
          of: find.text('查看全部时间'), matching: find.byType(RichText)));
      expect(text.text.style?.color, theme.fg,
          reason: '缺省的描边钮文字是主题主色,浅色下只有 3.6 比 1');
      final button =
          t.widget<OutlinedButton>(find.widgetWithText(
              OutlinedButton, '查看全部时间'));
      expect(button.style?.side?.resolve({})?.color, theme.border);
      expect(button.style?.foregroundColor?.resolve({}), theme.fg);
    });

    testWidgets('范围已是全部时间:空状态没有「查看全部时间」', (t) async {
      await pumpList(
        t,
        size: _desktop,
        filter: const TxnFilterState(range: TxnRange.allTime),
        answer: (_) => const ListTransactionsResult(transactions: [], nextPageToken: ''),
      );

      expect(find.text('全部时间还没有交易'), findsOneWidget);
      expect(find.text('查看全部时间'), findsNothing);
    });
  });

  testWidgets('页面名称:桌面页头与手机顶栏都是「交易记录」(FR-24)', (t) async {
    await pumpList(
      t,
      size: _desktop,
      answer: (_) => ListTransactionsResult(
          transactions: _decRows(), nextPageToken: '', totalCount: 8, totals: _decTotals),
    );
    expect(find.text('交易记录'), findsOneWidget, reason: '桌面页头主标题');
    expect(find.text('交易管理'), findsNothing);

    await pumpList(
      t,
      size: _mobile,
      answer: (_) => ListTransactionsResult(
          transactions: _decRows(), nextPageToken: '', totalCount: 8, totals: _decTotals),
    );
    expect(find.text('交易记录'), findsOneWidget, reason: '手机顶栏标题');
    expect(find.text('交易管理'), findsNothing);
  });
}
