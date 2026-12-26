// F84:公共列表——任务 1 的纯逻辑(分组、展开、日笔数、账户取值、行的形态按
// 栏宽),任务 2 的部件(整块的 TxnList、页脚)。
// 示例数据同 spec:演示储蓄卡上的四笔,日期降序——午饭 12-21、地铁 12-19、
// 工资 12-15、聚餐 11-28。
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:yucai_client/account/domain/entities/account_entity.dart';
import 'package:yucai_client/account/domain/value_objects.dart';
import 'package:yucai_client/core/theme/app_theme.dart';
import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/domain/value_objects.dart';
import 'package:yucai_client/transaction/presentation/widgets/txn_list.dart';
import 'package:yucai_client/transaction/presentation/widgets/txn_list_rows.dart';

const _cash = Account(
  id: 'a-cash',
  name: '演示储蓄卡',
  accountType: AccountType.asset,
  category: AccountCategory.savings,
  currencyCode: 'CNY',
  initialBalanceCents: 0,
  currentBalanceCents: 0,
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
  name: '工资',
  accountType: AccountType.income,
  category: AccountCategory.otherAsset,
  currencyCode: 'CNY',
  initialBalanceCents: 0,
  currentBalanceCents: 0,
  ownership: Ownership.personal,
  status: AccountStatus.active,
);

/// 借 [cat]、贷演示储蓄卡的一笔。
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
    TransactionEntry(accountId: 'a-cash', debitCents: 1200000, creditCents: 0),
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

const _totalsForCount = TxnTotals(countByDay: {'2026-12-21': 80});
const _oneDay = TxnTotals(countByDay: {'2026-12-21': 1});

List<Account> get _accounts => [_cash, _food, _traffic, _salaryAcct];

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

Widget _app(Widget child, {double? width}) => MaterialApp(
  theme: AppTheme.light(),
  home: Scaffold(
    body: SingleChildScrollView(
      child: Align(
        alignment: Alignment.topLeft,
        child: width == null ? child : SizedBox(width: width, child: child),
      ),
    ),
  ),
);

TxnList _list({
  bool byDate = true,
  double? width,
  String currencySymbol = '¥',
}) => TxnList(
  transactions: _sample,
  byDate: byDate,
  shape: width == null ? TxnListShape.mobile : TxnListShape.forWidth(width),
  totals: _totals,
  totalCount: 4,
  accountOf: (id) => txnAccountOf(_accounts, id),
  accountNameOf: (id) => txnAccountNameOf(_accounts, id),
  currencySymbol: currencySymbol,
);

void main() {
  group('groupTxnsByMonth', () {
    test('月份与日子都照输入的先后;键与合计同一个拼法', () {
      final months = groupTxnsByMonth(_sample);
      expect(months.map((m) => m.key), ['2026-12', '2026-11']);
      expect((months.first.year, months.first.month), (2026, 12));
      expect(months.first.days.keys, [
        '2026-12-21',
        '2026-12-19',
        '2026-12-15',
      ]);
      expect(months.first.days['2026-12-21'], [_lunch]);
      expect(months.last.days['2026-11-28'], [_dinner]);
    });

    test('同一天多笔进同一组,先后照输入', () {
      final supper = _expense(
        't-supper',
        '晚饭',
        DateTime(2026, 12, 21),
        _food,
        2000,
      );
      final months = groupTxnsByMonth([_lunch, supper, _subway]);
      expect(months.first.days.keys, ['2026-12-21', '2026-12-19']);
      expect(months.first.days['2026-12-21'], [_lunch, supper]);
    });

    test('日期升序的输入:最早的月份在最上面', () {
      final months = groupTxnsByMonth([_dinner, _salary, _subway, _lunch]);
      expect(months.map((m) => m.key), ['2026-11', '2026-12']);
    });
  });

  group('expandTxnList', () {
    String kind(TxnListEntry e) => switch (e) {
      TxnMonthItem() => 'm',
      TxnDayItem() => 'd',
      TxnRowItem() => 'r',
    };

    test('按日期排序:月份节头 → 日表头 → 行', () {
      final items = expandTxnList(_sample, byDate: true);
      expect(items.map(kind), [
        'm',
        'd',
        'r',
        'd',
        'r',
        'd',
        'r',
        'm',
        'd',
        'r',
      ]);
      expect((items[1] as TxnDayItem).day, DateTime(2026, 12, 21));
      expect((items[2] as TxnRowItem).txn, _lunch);
    });

    test('不按日期排序:只有行', () {
      expect(expandTxnList(_sample, byDate: false).map(kind), [
        'r',
        'r',
        'r',
        'r',
      ]);
    });

    test('没有交易:空列表', () {
      expect(expandTxnList(const [], byDate: true), isEmpty);
    });
  });

  group('txnDayCount', () {
    test('取合计里的按日笔数(整月的数);没有这一天或没有合计按 0', () {
      expect(txnDayCount(_totalsForCount, DateTime(2026, 12, 21)), 80);
      expect(txnDayCount(_oneDay, DateTime(2026, 12, 21)), 1);
      expect(txnDayCount(const TxnTotals(), DateTime(2026, 12, 21)), 0);
      expect(txnDayCount(null, DateTime(2026, 12, 21)), 0);
    });
  });

  group('账户取值', () {
    test('找得到写账户名;找不到写「#」加前六位', () {
      final accounts = [_cash, _food, _salaryAcct];
      expect(txnAccountNameOf(accounts, 'a-cash'), '演示储蓄卡');
      expect(txnAccountNameOf(accounts, 'a-salary'), '工资');
      expect(txnAccountOf(accounts, 'a-food'), _food);
      expect(txnAccountOf(accounts, 'a-ghost'), isNull);
      // 「#」加前六位:a-ghost 七个字符,截成前六个。
      expect(txnAccountNameOf(accounts, 'a-ghost'), '#a-ghos');
      expect(txnFallbackAccountName('abcdefgh'), '#abcdef');
    });
  });

  group('TxnListShape.forWidth', () {
    test('栏宽到 760 用宽表行,不到用卡片行;720 到 760 之间也是卡片行', () {
      expect(TxnListShape.forWidth(760).rowForm, TxnRowForm.wide);
      expect(TxnListShape.forWidth(759.9).rowForm, TxnRowForm.card);
      // 收尾裁定②:线从 720 提到 760——720 宽时描述格只放得下约八个字。
      expect(TxnListShape.forWidth(720).rowForm, TxnRowForm.card);
    });

    test('栏宽不到 560 月节头只写月份和笔数', () {
      expect(TxnListShape.forWidth(560).compactMonth, isFalse);
      expect(TxnListShape.forWidth(559.9).compactMonth, isTrue);
    });
  });

  group('TxnList(整块)', () {
    testWidgets('栏宽 760:表头带、带星期的日表头、宽表行', (t) async {
      await t.pumpWidget(_app(_list(width: 760), width: 760));
      expect(find.byType(TxnTableHeaderBand), findsOneWidget);
      expect(find.byType(TxnWideRow), findsNWidgets(4));
      expect(find.byType(TxnCardRow), findsNothing);
      expect(find.text('12 月 21 日 · 周一 · 1 笔'), findsOneWidget);
      expect(find.text('已全部加载 · 共 4 笔'), findsOneWidget);
      expect(t.takeException(), isNull, reason: '宽表行在 760 不溢出');
    });

    testWidgets('栏宽 759:没有表头带;卡片行和不带星期的日表头', (t) async {
      await t.pumpWidget(_app(_list(width: 759), width: 759));
      expect(find.byType(TxnTableHeaderBand), findsNothing);
      expect(find.byType(TxnCardRow), findsNWidgets(4));
      expect(find.byType(TxnDayBand), findsNothing);
      expect(find.text('12 月 21 日 · 1 笔'), findsOneWidget);
      expect(t.takeException(), isNull, reason: '卡片行在 759 不溢出');
    });

    testWidgets('栏宽 740(线从 720 提到 760 之后的一段):卡片行,月节头带小计', (t) async {
      await t.pumpWidget(_app(_list(width: 740), width: 740));
      expect(find.byType(TxnTableHeaderBand), findsNothing);
      expect(find.byType(TxnWideRow), findsNothing);
      expect(find.byType(TxnCardRow), findsNWidgets(4));
      expect(find.text('收入 12,000.00'), findsOneWidget);
      expect(t.takeException(), isNull, reason: '卡片行在 740 不溢出');
    });

    testWidgets('月节头:栏宽到 560 写笔数和收支小计,不到只写月份和笔数', (t) async {
      await t.pumpWidget(_app(_list(width: 560), width: 560));
      expect(find.text('2026 年 12 月'), findsOneWidget);
      expect(find.text('3 笔'), findsOneWidget);
      expect(find.text('收入 12,000.00'), findsOneWidget);
      expect(find.text('支出 41.00'), findsOneWidget);
      expect(t.takeException(), isNull, reason: '完整的月节头在 560 不溢出');
      await t.pumpWidget(_app(_list(width: 559), width: 559));
      expect(find.text('2026 年 12 月 · 3 笔'), findsOneWidget);
      expect(find.text('收入 12,000.00'), findsNothing);
    });

    testWidgets('按金额排序:没有月节头和日表头,只有行和页脚', (t) async {
      await t.pumpWidget(_app(_list(byDate: false, width: 560), width: 560));
      expect(find.byType(TxnMonthBand), findsNothing);
      expect(find.byType(TxnDayBand), findsNothing);
      expect(find.byType(TxnDayHeader), findsNothing);
      expect(find.byType(TxnCardRow), findsNWidgets(4));
      expect(find.byType(TxnListFooter), findsOneWidget);
    });

    testWidgets('点一张卡片、点一行宽表,都回调这一笔的 id', (t) async {
      final opened = <String>[];
      for (final width in [759.0, 760.0]) {
        await t.pumpWidget(
          _app(
            TxnList(
              transactions: _sample,
              byDate: true,
              shape: TxnListShape.forWidth(width),
              totals: _totals,
              totalCount: 4,
              accountOf: (id) => txnAccountOf(_accounts, id),
              accountNameOf: (id) => txnAccountNameOf(_accounts, id),
              onOpenDetail: opened.add,
            ),
            width: width,
          ),
        );
        await t.tap(find.text('午饭'));
        await t.pump();
      }
      expect(opened, ['t-lunch', 't-lunch']);
    });
  });

  group('TxnListFooter', () {
    testWidgets('加载中是转圈;还有更多「已显示 N 笔 · 共 M 笔」;没有了「已全部加载 · 共 M 笔」', (t) async {
      await t.pumpWidget(
        _app(
          const TxnListFooter(
            loadingMore: true,
            hasMore: true,
            shownCount: 50,
            totalCount: 120,
            surfaceBand: true,
          ),
        ),
      );
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.textContaining('笔'), findsNothing);
      await t.pumpWidget(
        _app(
          const TxnListFooter(
            loadingMore: false,
            hasMore: true,
            shownCount: 50,
            totalCount: 120,
            surfaceBand: true,
          ),
        ),
      );
      expect(find.text('已显示 50 笔 · 共 120 笔'), findsOneWidget);
      await t.pumpWidget(
        _app(
          const TxnListFooter(
            loadingMore: false,
            hasMore: false,
            shownCount: 120,
            totalCount: 120,
            surfaceBand: false,
          ),
        ),
      );
      expect(find.text('已全部加载 · 共 120 笔'), findsOneWidget);
    });

    testWidgets('卡片行上鼠标是手形(整功能评审 A-Sp-2)', (t) async {
      await t.pumpWidget(_app(_list(width: 619)));
      final mouse = TestPointer(1, PointerDeviceKind.mouse);
      await t.sendEventToBinding(mouse.hover(const Offset(1, 1)));
      addTearDown(() => t.sendEventToBinding(mouse.removePointer()));
      await t.pump();
      await t.sendEventToBinding(mouse.hover(t.getCenter(find.text('午饭'))));
      await t.pump();
      expect(
        t.binding.mouseTracker.debugDeviceActiveCursor(mouse.device),
        SystemMouseCursors.click,
        reason: '卡片能点,鼠标放上去要看得出来',
      );
    });

    testWidgets(r'金额的货币符号跟着调用方传的走:传 $ 就没有 ¥(整功能评审 A-Sp-1、B-Sp-1)', (t) async {
      await t.pumpWidget(_app(_list(width: 619, currencySymbol: r'$')));
      expect(find.text(r'$35.00'), findsOneWidget);
      expect(find.text(r'$42.00'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(TxnList),
          matching: find.textContaining('¥'),
        ),
        findsNothing,
      );
      // 缺省还是交易记录页一直以来的写法。
      await t.pumpWidget(_app(_list(width: 619)));
      expect(find.text('¥35.00'), findsOneWidget);
    });

    testWidgets('不按日期排序:卡片行上写日期;按日期排序只写时间(整功能评审 B-Sp-2)', (t) async {
      final lunchAt = _lunch.copyWith(
        transactionTime: DateTime(2026, 12, 21, 12, 30),
      );
      TxnList list(bool byDate) => TxnList(
        transactions: [lunchAt, _subway],
        byDate: byDate,
        shape: TxnListShape.forWidth(619),
        accountOf: (id) => txnAccountOf(_accounts, id),
        accountNameOf: (id) => txnAccountNameOf(_accounts, id),
      );
      await t.pumpWidget(_app(list(false)));
      expect(find.byType(TxnDayHeader), findsNothing);
      expect(
        find.text('· 12-21 · 12:30'),
        findsOneWidget,
        reason: '有时间的:日期和时间',
      );
      expect(find.text('· 12-19'), findsOneWidget, reason: '没有时间的:只写日期');

      await t.pumpWidget(_app(list(true)));
      expect(find.text('· 12:30'), findsOneWidget, reason: '日期在日表头里');
      expect(find.textContaining('12-19'), findsNothing);
    });
  });
}
