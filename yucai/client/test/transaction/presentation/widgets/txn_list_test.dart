// F84 任务 1:公共列表的纯逻辑——分组、展开、日笔数、账户取值、行的形态按栏宽。
// 示例数据同 spec:演示储蓄卡上的四笔,日期降序——午饭 12-21、地铁 12-19、
// 工资 12-15、聚餐 11-28。
import 'package:flutter_test/flutter_test.dart';

import 'package:yucai_client/account/domain/entities/account_entity.dart';
import 'package:yucai_client/account/domain/value_objects.dart';
import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/domain/value_objects.dart';
import 'package:yucai_client/transaction/presentation/widgets/txn_list.dart';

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
    test('栏宽到 720 用宽表行,不到用卡片行', () {
      expect(TxnListShape.forWidth(720).rowForm, TxnRowForm.wide);
      expect(TxnListShape.forWidth(719.9).rowForm, TxnRowForm.card);
    });

    test('栏宽不到 560 月节头只写月份和笔数', () {
      expect(TxnListShape.forWidth(560).compactMonth, isFalse);
      expect(TxnListShape.forWidth(559.9).compactMonth, isTrue);
    });
  });
}
