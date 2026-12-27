// F86:交易行上的拆分摘要(FR-8)——借出款的收款行在宽表行(栏宽 760)和
// 卡片行(栏宽 390)上都带「本金 · 利息」小字,与贷款还款行走同一个函数。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:yucai_client/account/domain/entities/account_entity.dart';
import 'package:yucai_client/account/domain/value_objects.dart';
import 'package:yucai_client/core/theme/app_theme.dart';
import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/domain/value_objects.dart';
import 'package:yucai_client/transaction/presentation/widgets/txn_list.dart';
import 'package:yucai_client/transaction/presentation/widgets/txn_list_rows.dart';

Account _acc(String id, String name, AccountType t) => Account(
      id: id,
      name: name,
      accountType: t,
      category: AccountCategory.otherAsset,
      currencyCode: 'CNY',
      initialBalanceCents: 0,
      currentBalanceCents: 0,
      ownership: Ownership.personal,
      status: AccountStatus.active,
    );

final _accounts = [
  _acc('cash', '储蓄卡', AccountType.asset),
  _acc('recv', '借出款', AccountType.asset),
  _acc('income', '利息收入', AccountType.income),
  _acc('loan-int', '贷款利息', AccountType.expense),
  _acc('loan', '银行消费贷', AccountType.liability),
];

Transaction _t(
        String id, String desc, DateTime date, List<TransactionEntry> entries) =>
    Transaction(
        id: id, transactionDate: date, description: desc, entries: entries);

// 日期降序:贷款还款(今天的样子)、借出款只付息的一期、借出款本金利息都有的一期。
final _rows = [
  _t('l1', '还款 银行消费贷', DateTime(2027, 12, 31), const [
    TransactionEntry(accountId: 'loan', debitCents: 600000, creditCents: 0),
    TransactionEntry(
        accountId: 'loan-int', debitCents: 30000, creditCents: 0, note: '利息'),
    TransactionEntry(accountId: 'cash', debitCents: 0, creditCents: 630000),
  ]),
  _t('r2', '还款 朋友', DateTime(2027, 9, 30), const [
    TransactionEntry(accountId: 'cash', debitCents: 25000, creditCents: 0),
    TransactionEntry(
        accountId: 'income', debitCents: 0, creditCents: 25000, note: '利息'),
  ]),
  _t('r1', '还款 朋友', DateTime(2027, 6, 30), const [
    TransactionEntry(accountId: 'cash', debitCents: 425000, creditCents: 0),
    TransactionEntry(accountId: 'recv', debitCents: 0, creditCents: 400000),
    TransactionEntry(
        accountId: 'income', debitCents: 0, creditCents: 25000, note: '利息'),
  ]),
];

const _totals = TxnTotals(
  byMonth: {
    '2027-12': TxnMonthTotals(count: 1, incomeCents: 0, expenseCents: 630000),
    '2027-09': TxnMonthTotals(count: 1, incomeCents: 25000, expenseCents: 0),
    '2027-06': TxnMonthTotals(count: 1, incomeCents: 25000, expenseCents: 0),
  },
  countByDay: {'2027-12-31': 1, '2027-09-30': 1, '2027-06-30': 1},
);

Widget _app(Widget child, double width) => MaterialApp(
      theme: AppTheme.light(),
      home: Scaffold(
        body: SingleChildScrollView(
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(width: width, child: child),
          ),
        ),
      ),
    );

Widget _list(double width) => TxnList(
      transactions: _rows,
      byDate: true,
      shape: TxnListShape.forWidth(width),
      totals: _totals,
      totalCount: 3,
      accountOf: (id) => txnAccountOf(_accounts, id),
      accountNameOf: (id) => txnAccountNameOf(_accounts, id),
    );

void main() {
  testWidgets('栏宽 760:宽表行的小字带「本金 · 利息」,贷款还款行不变', (t) async {
    await t.pumpWidget(_app(_list(760), 760));
    expect(find.byType(TxnWideRow), findsNWidgets(3));
    expect(find.textContaining('本金 ¥4000.00 · 利息 ¥250.00'), findsOneWidget);
    expect(find.textContaining('本金 ¥0.00 · 利息 ¥250.00'), findsOneWidget);
    expect(find.textContaining('本金 ¥6000.00 · 利息 ¥300.00'), findsOneWidget);
  });

  testWidgets('栏宽 390:卡片行带同一段小字,不溢出', (t) async {
    await t.pumpWidget(_app(_list(390), 390));
    expect(find.byType(TxnCardRow), findsNWidgets(3));
    expect(find.text('· 本金 ¥4000.00 · 利息 ¥250.00'), findsOneWidget);
    expect(find.text('· 本金 ¥0.00 · 利息 ¥250.00'), findsOneWidget);
    expect(t.takeException(), isNull, reason: '卡片行在 390 不溢出');
  });
}
