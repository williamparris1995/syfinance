// F77(8/10) 提前结清对话框:单栏三段、默认利息与拆解、手改、三类不能确认。
//
// 期望值全部按 task-brief-8 手写(与任务 1 的领域测试同一组数字):
// 默认情形利息 100.42 = 965,624 分 × 14.4% ÷ 360 × 26 天,结清金额 9,756.66;
// 已到期情形 140.00 + 57.94。不经被测组件推导。对话框用 showDialog + 裸
// MaterialApp 摆出来(主题回落亮色),「今天」经参数传入固定日期。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:yucai_client/account/domain/entities/account_entity.dart';
import 'package:yucai_client/account/domain/value_objects.dart';
import 'package:yucai_client/core/widgets/debt_view_semantics.dart';
import 'package:yucai_client/debt/domain/entities/debt_entity.dart';
import 'package:yucai_client/debt/domain/value_objects.dart';
import 'package:yucai_client/debt/presentation/widgets/early_settlement_dialog.dart';

/// 微粒贷期表(分):2027-01-10 起每月 10 日到 2028-12-10,共 24 行。
/// 本金合计 1000000,利息合计 161035(照任务 1 的测试手抄)。
const List<(int, int)> _weidai = [
  (34376, 14000),
  (36402, 11974),
  (37969, 10407),
  (37324, 11052),
  (38129, 10247),
  (38260, 10116),
  (39046, 9330),
  (39219, 9157),
  (39705, 8671),
  (40461, 7915),
  (40699, 7677),
  (41435, 6941),
  (41718, 6658),
  (42235, 6141),
  (43121, 5255),
  (43293, 5083),
  (43977, 4399),
  (44375, 4001),
  (45037, 3339),
  (45484, 2892),
  (46048, 2328),
  (46676, 1700),
  (47198, 1178),
  (47813, 574),
];

/// 期表:日期 2027-01-10 起每月 10 日;前 [paid] 行标已还(tx 'tx-eN')。
List<PaymentEntry> weidaiSchedule({int paid = 0}) {
  return [
    for (var i = 0; i < _weidai.length; i++)
      PaymentEntry(
        id: 'e${i + 1}',
        paymentDate: DateTime.utc(2027, 1 + i, 10),
        principalCents: _weidai[i].$1,
        interestCents: _weidai[i].$2,
        totalCents: _weidai[i].$1 + _weidai[i].$2,
        paid: i < paid,
        paidCents: i < paid ? _weidai[i].$1 + _weidai[i].$2 : 0,
        transactionId: i < paid ? 'tx-e${i + 1}' : '',
      ),
  ];
}

/// 贷款夹具(微粒贷镜像):起始日 2026-12-05,年利率 14.4%。
Debt _loan({
  DebtType type = DebtType.borrowedIn,
  double interestRate = 0.144,
  DateTime? startDate,
  int totalPrincipalCents = 1000000,
  int remainingPrincipalCents = 965624,
  String counterparty = '微粒贷',
  String? collectionAccountId,
}) => Debt(
  id: 'd1',
  accountId: 'a1',
  counterparty: counterparty,
  interestRate: interestRate,
  amortization: AmortizationMethod.equalPrincipalInterest,
  startDate: startDate ?? DateTime.utc(2026, 12, 5),
  dueDate: DateTime.utc(2028, 12, 10),
  totalPrincipalCents: totalPrincipalCents,
  remainingPrincipalCents: remainingPrincipalCents,
  version: 1,
  createdAt: DateTime.utc(2026, 12, 5),
  updatedAt: DateTime.utc(2027, 1, 10),
  type: type,
  collectionAccountId: collectionAccountId,
);

/// 两个资产账户:储蓄卡 acc-cash 余额 2000000、另一个随便(零钱通 500000)。
const List<Account> _twoAccounts = [
  Account(
    id: 'acc-cash',
    name: '储蓄卡',
    accountType: AccountType.asset,
    category: AccountCategory.savings,
    currencyCode: 'CNY',
    initialBalanceCents: 0,
    currentBalanceCents: 2000000,
    ownership: Ownership.personal,
    status: AccountStatus.active,
  ),
  Account(
    id: 'acc-2',
    name: '零钱通',
    accountType: AccountType.asset,
    category: AccountCategory.savings,
    currencyCode: 'CNY',
    initialBalanceCents: 0,
    currentBalanceCents: 500000,
    ownership: Ownership.personal,
    status: AccountStatus.active,
  ),
];

/// 把对话框摆出来:showDialog + 裸 MaterialApp(主题回落亮色)。
Future<void> _pump(
  WidgetTester tester, {
  required Debt debt,
  required List<PaymentEntry> schedule,
  required DateTime today,
  DebtViewSemantics sem = DebtViewSemantics.debt,
  List<Account> accounts = _twoAccounts,
  void Function({
    required DateTime settlementDate,
    required String counterAccountId,
    required int interestCents,
  })?
  onSubmit,
}) async {
  tester.view.physicalSize = const Size(1280, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => showDialog(
                context: context,
                builder: (_) => EarlySettlementDialog(
                  debt: debt,
                  schedule: schedule,
                  accounts: accounts,
                  preferred: 'CNY',
                  sem: sem,
                  today: today,
                  onSubmit:
                      onSubmit ??
                      ({
                        required settlementDate,
                        required counterAccountId,
                        required interestCents,
                      }) {},
                ),
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开'));
  await tester.pumpAndSettle();
}

/// 「确认结清」钮是否可点。
bool _confirmEnabled(WidgetTester tester) =>
    tester
        .widget<ElevatedButton>(find.widgetWithText(ElevatedButton, '确认结清'))
        .onPressed !=
    null;

void main() {
  testWidgets('默认:结清日是今天,利息 100.42,结清金额 9,756.66,拆解小字', (tester) async {
    await _pump(
      tester,
      debt: _loan(),
      schedule: weidaiSchedule(paid: 1),
      today: DateTime.utc(2027, 2, 5),
    );
    expect(find.text('提前结清'), findsOneWidget);
    expect(find.text('微粒贷 · 剩余 23 期'), findsOneWidget);
    // 结清日默认今天(YYYY-MM-DD)。
    expect(find.text('2027-02-05'), findsOneWidget);
    // 利息框的文字是默认利息 100.42。
    expect(find.text('100.42'), findsOneWidget);
    // 只读行:剩余本金用债务自己的剩余本金。
    expect(find.text('剩余本金'), findsOneWidget);
    expect(find.text('¥9,656.24'), findsOneWidget);
    // 金额块:结清金额 = 剩余本金 + 结清利息。
    expect(find.text('¥9,756.66'), findsOneWidget);
    expect(find.text('= 剩余本金 + 结清利息'), findsOneWidget);
    // 拆解小字(无已到期期次的形态)。
    expect(
      find.text(
        '估算:尾段 9,656.24 × 0.04% × 26 天 = 100.42(算到结清日的前一天)。以银行实际扣款为准,可以改。',
      ),
      findsOneWidget,
    );
    // 说明句与按钮。
    expect(
      find.text('确认后:剩余 23 期全部转为已还,记一笔「提前结清 微粒贷」。记错了,删除那笔交易就能撤销。'),
      findsOneWidget,
    );
    expect(find.text('取消'), findsOneWidget);
    expect(find.text('确认结清'), findsOneWidget);
  });

  testWidgets('把利息改成 95.00:结清金额变成 9,751.24,小字变成「已手改」', (tester) async {
    await _pump(
      tester,
      debt: _loan(),
      schedule: weidaiSchedule(paid: 1),
      today: DateTime.utc(2027, 2, 5),
    );
    await tester.enterText(find.byType(TextField), '95.00');
    await tester.pumpAndSettle();
    expect(find.text('95.00'), findsOneWidget);
    expect(find.text('¥9,751.24'), findsOneWidget);
    expect(find.text('按结清日估算 100.42 · 已手改'), findsOneWidget);
    // 改回默认值就回到正常的拆解小字(裁定 2)。
    await tester.enterText(find.byType(TextField), '100.42');
    await tester.pumpAndSettle();
    expect(
      find.text(
        '估算:尾段 9,656.24 × 0.04% × 26 天 = 100.42(算到结清日的前一天)。以银行实际扣款为准,可以改。',
      ),
      findsOneWidget,
    );
  });

  testWidgets('没选账户:不能确认,字段下写「请选择还款账户」', (tester) async {
    await _pump(
      tester,
      debt: _loan(),
      schedule: weidaiSchedule(paid: 1),
      today: DateTime.utc(2027, 2, 5),
    );
    expect(find.text('请选择还款账户'), findsOneWidget);
    expect(_confirmEnabled(tester), isFalse);
  });

  testWidgets('利息填了负数:不能确认,写「利息不能是负数」', (tester) async {
    await _pump(
      tester,
      debt: _loan(),
      schedule: weidaiSchedule(paid: 1),
      today: DateTime.utc(2027, 2, 5),
    );
    await tester.enterText(find.byType(TextField), '-5');
    await tester.pumpAndSettle();
    expect(find.text('利息不能是负数'), findsOneWidget);
    expect(_confirmEnabled(tester), isFalse);
  });

  testWidgets('利息填了不是数字的东西:不能确认,写「利息必须是数字」', (tester) async {
    await _pump(
      tester,
      debt: _loan(),
      schedule: weidaiSchedule(paid: 1),
      today: DateTime.utc(2027, 2, 5),
    );
    await tester.enterText(find.byType(TextField), '1.2.3');
    await tester.pumpAndSettle();
    expect(find.text('利息必须是数字'), findsOneWidget);
    expect(_confirmEnabled(tester), isFalse);
  });

  testWidgets('确认:回调收到结清日、账户、利息(分);点「取消」不调回调', (tester) async {
    final calls =
        <
          ({
            DateTime settlementDate,
            String counterAccountId,
            int interestCents,
          })
        >[];
    await _pump(
      tester,
      debt: _loan(),
      schedule: weidaiSchedule(paid: 1),
      today: DateTime.utc(2027, 2, 5),
      onSubmit:
          ({
            required settlementDate,
            required counterAccountId,
            required interestCents,
          }) => calls.add((
            settlementDate: settlementDate,
            counterAccountId: counterAccountId,
            interestCents: interestCents,
          )),
    );
    // 点确认之前先选中储蓄卡。
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tapAt(tester.getCenter(find.text('储蓄卡（余额 ¥20,000.00）')));
    await tester.pumpAndSettle();
    // 选中之后框下的小字是「余额 {金额}」。
    expect(find.text('余额 ¥20,000.00'), findsOneWidget);
    expect(_confirmEnabled(tester), isTrue);
    await tester.tap(find.text('确认结清'));
    await tester.pumpAndSettle();
    expect(calls, hasLength(1));
    expect(calls.single.settlementDate, DateTime.utc(2027, 2, 5));
    expect(calls.single.counterAccountId, 'acc-cash');
    expect(calls.single.interestCents, 10042);
    // 取消:不调回调。
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(calls, hasLength(1));
  });

  testWidgets('结清日早于最后一个已还期次的还款日:不能确认,写「结清日不能早于最后一个已还期次的还款日(1月10日)」', (
    tester,
  ) async {
    // 第 1 期提前还款(计划还款日 2027-01-10),今天是 2027-01-05:结清日
    // 默认今天,早于最后已还期次的还款日 → 估算拒绝。
    await _pump(
      tester,
      debt: _loan(),
      schedule: weidaiSchedule(paid: 1),
      today: DateTime.utc(2027, 1, 5),
    );
    expect(find.text('结清日不能早于最后一个已还期次的还款日(1月10日)'), findsOneWidget);
    expect(_confirmEnabled(tester), isFalse);
    // 被拒绝时:剩余只读行用债务自己的剩余本金(不是 ¥0.00),结清金额「—」。
    expect(find.text('¥9,656.24'), findsOneWidget);
    expect(find.text('¥0.00'), findsNothing);
    expect(find.text('—'), findsOneWidget);
  });

  testWidgets('有已到期的期次:利息分两段显示', (tester) async {
    // 第 1 期逾期未还,today 2027-01-25:已到期利息 140.00 + 尾段 57.94。
    await _pump(
      tester,
      debt: _loan(remainingPrincipalCents: 1000000),
      schedule: weidaiSchedule(),
      today: DateTime.utc(2027, 1, 25),
    );
    expect(find.text('197.94'), findsOneWidget); // 140.00 + 57.94
    expect(find.text('¥10,197.94'), findsOneWidget);
    expect(
      find.text(
        '估算:已到期 1 期的利息 140.00 + 尾段 9,656.24 × 0.04% × 15 天 = 57.94(算到结清日的前一天)。以银行实际扣款为准,可以改。',
      ),
      findsOneWidget,
    );
  });

  /// 在日期框(当前显示 [fromDate])上选同月的 [day],选完等待对话框重建。
  Future<void> pickDay(
    WidgetTester tester,
    String fromDate,
    String day,
  ) async {
    await tester.tap(find.text(fromDate));
    await tester.pumpAndSettle();
    await tester.tapAt(tester.getCenter(find.text(day)));
    await tester.pumpAndSettle();
    await tester.tapAt(tester.getCenter(find.text('OK')));
    await tester.pumpAndSettle();
  }

  testWidgets('手改过利息再改结清日:保留手改的值', (tester) async {
    await _pump(
      tester,
      debt: _loan(),
      schedule: weidaiSchedule(paid: 1),
      today: DateTime.utc(2027, 2, 5),
    );
    await tester.enterText(find.byType(TextField), '95.00');
    await tester.pumpAndSettle();
    // 改结清日到 2027-02-03(可选范围是 2027-01-10 至今天):手改的 95.00
    // 保留,小字仍标「已手改」,默认利息换成新结清日的估算 92.70(24 天)。
    await pickDay(tester, '2027-02-05', '3');
    expect(find.text('2027-02-03'), findsOneWidget);
    expect(find.text('95.00'), findsOneWidget);
    expect(find.text('按结清日估算 92.70 · 已手改'), findsOneWidget);
  });

  testWidgets('没手改过利息就改结清日:利息框换成新的默认值(裁定 2 的另一半)', (tester) async {
    final calls = <({DateTime settlementDate, String counterAccountId, int interestCents})>[];
    await _pump(
      tester,
      debt: _loan(),
      schedule: weidaiSchedule(paid: 1),
      today: DateTime.utc(2027, 2, 5),
      onSubmit: ({
        required settlementDate,
        required counterAccountId,
        required interestCents,
      }) =>
          calls.add((
        settlementDate: settlementDate,
        counterAccountId: counterAccountId,
        interestCents: interestCents,
      )),
    );
    // 改结清日到 2027-02-03:利息框跟着换成 92.70,小字是正常拆解。
    await pickDay(tester, '2027-02-05', '3');
    expect(find.text('2027-02-03'), findsOneWidget);
    expect(find.text('92.70'), findsOneWidget);
    expect(
      find.text(
        '估算:尾段 9,656.24 × 0.04% × 24 天 = 92.70(算到结清日的前一天)。以银行实际扣款为准,可以改。',
      ),
      findsOneWidget,
    );
    // showDatePicker 返回的是本地时间;交回的结清日必须是 UTC 零点(裁定 5)。
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tapAt(tester.getCenter(find.text('储蓄卡（余额 ¥20,000.00）')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认结清'));
    await tester.pumpAndSettle();
    expect(calls.single.settlementDate, DateTime.utc(2027, 2, 3));
  });

  testWidgets('今天刚建的贷款:没有可选的日子,写「借款次日起才能结清」,不能确认;点日期框不出异常', (tester) async {
    // 起始日就是今天,期表全部在未来:可选范围只剩今天一天(下限被夹到
    // 今天),估算照常拒绝。
    final schedule = [
      for (var i = 0; i < 12; i++)
        PaymentEntry(
          id: 'f${i + 1}',
          paymentDate: DateTime.utc(2027, 3 + i, 5),
          principalCents: 50000,
          interestCents: 300,
          totalCents: 50300,
          paid: false,
          paidCents: 0,
          transactionId: '',
        ),
    ];
    await _pump(
      tester,
      debt: _loan(
        startDate: DateTime.utc(2027, 2, 5),
        totalPrincipalCents: 600000,
        remainingPrincipalCents: 600000,
      ),
      schedule: schedule,
      today: DateTime.utc(2027, 2, 5),
    );
    expect(find.text('借款次日起才能结清'), findsOneWidget);
    expect(_confirmEnabled(tester), isFalse);
    expect(find.text('—'), findsOneWidget);
    // 点日期框:范围只有今天一天,选择器的首日必须落在范围内,不许抛异常。
    await tester.tap(find.text('2027-02-05'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // 关掉选择器,别让路由悬着。
    await tester.tapAt(tester.getCenter(find.text('OK')));
    await tester.pumpAndSettle();
  });

  testWidgets('借出款:用词换成收款侧,收款账户默认选中', (tester) async {
    await _pump(
      tester,
      debt: _loan(type: DebtType.borrowedOut, collectionAccountId: 'acc-cash'),
      schedule: weidaiSchedule(paid: 1),
      today: DateTime.utc(2027, 2, 5),
      sem: DebtViewSemantics.receivable,
    );
    // 收款侧的用词全部来自语义对象。
    expect(find.text('收款账户 *'), findsOneWidget);
    expect(find.text('剩余应收'), findsOneWidget);
    expect(
      find.text(
        '估算:尾段 9,656.24 × 0.04% × 26 天 = 100.42(算到结清日的前一天)。以对方实际支付的为准,可以改。',
      ),
      findsOneWidget,
    );
    expect(find.text('= 剩余应收 + 结清利息'), findsOneWidget);
    expect(
      find.text('确认后:剩余 23 期全部转为已收,记一笔「提前结清 微粒贷」。记错了,删除那笔交易就能撤销。'),
      findsOneWidget,
    );
    // 配置过的收款账户默认选中,框下有小字余额。
    expect(find.text('储蓄卡（余额 ¥20,000.00）'), findsOneWidget);
    expect(find.text('余额 ¥20,000.00'), findsOneWidget);
    expect(find.text('请选择收款账户'), findsNothing);
  });

  testWidgets('未还的期次全部已到期(today 2029-01-10):小字只有「已到期」一段,没有「+ 尾段」', (
    tester,
  ) async {
    await _pump(
      tester,
      debt: _loan(remainingPrincipalCents: 1000000),
      schedule: weidaiSchedule(),
      today: DateTime.utc(2029, 1, 10),
    );
    // 利息框的文字不带千分位(要能被解析回来);拆解小字带千分位。
    expect(find.text('1610.35'), findsOneWidget);
    expect(find.text('¥11,610.35'), findsOneWidget);
    expect(
      find.text('估算:已到期 24 期的利息 1,610.35(算到结清日的前一天)。以银行实际扣款为准,可以改。'),
      findsOneWidget,
    );
  });

  testWidgets('「今天」传本地时间的日期(不是 UTC 零点):与传 UTC 时逐字相同', (tester) async {
    // 本地零点(Windows 测试机是 UTC+8,本地零点比 UTC 零点早 8 小时):
    // 结清日、传给估算的「今天」都取年月日规整后才与 UTC 期表比较。
    final calls = <({DateTime settlementDate, String counterAccountId, int interestCents})>[];
    await _pump(
      tester,
      debt: _loan(),
      schedule: weidaiSchedule(paid: 1),
      today: DateTime(2027, 2, 5),
      onSubmit: ({
        required settlementDate,
        required counterAccountId,
        required interestCents,
      }) =>
          calls.add((
        settlementDate: settlementDate,
        counterAccountId: counterAccountId,
        interestCents: interestCents,
      )),
    );
    expect(find.text('100.42'), findsOneWidget);
    expect(find.text('¥9,756.66'), findsOneWidget);
    expect(
      find.text(
        '估算:尾段 9,656.24 × 0.04% × 26 天 = 100.42(算到结清日的前一天)。以银行实际扣款为准,可以改。',
      ),
      findsOneWidget,
    );
    // 交回的结清日是 UTC 零点,不是本地零点(两者 epoch 相差 8 小时)。
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tapAt(tester.getCenter(find.text('储蓄卡（余额 ¥20,000.00）')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认结清'));
    await tester.pumpAndSettle();
    expect(calls.single.settlementDate, DateTime.utc(2027, 2, 5));
  });

  testWidgets('利息填了 NaN / Infinity / 1e999 / 超过上限:不崩溃,按「利息必须是数字」处理',
      (tester) async {
    await _pump(
        tester, debt: _loan(), schedule: weidaiSchedule(paid: 1), today: DateTime.utc(2027, 2, 5));
    // double.tryParse 接受这些字面量:.round() 对非有限数抛 UnsupportedError,
    // 超过上限的有限数转成分后会在结清金额的加法里溢出 —— 都走「不是数字」。
    for (final bad in ['NaN', 'Infinity', '1e999', '9999999999999']) {
      await tester.enterText(find.byType(TextField), bad);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '输入 $bad 不许抛异常');
      expect(find.text('利息必须是数字'), findsOneWidget, reason: '输入 $bad');
      expect(find.text('—'), findsOneWidget, reason: '输入 $bad 时金额块是「—」');
      expect(_confirmEnabled(tester), isFalse, reason: '输入 $bad 不能确认');
    }
  });

  testWidgets('利息框留空按 0:金额块是剩余本金,确认后利息 0(裁定 4 第一分句)',
      (tester) async {
    final calls = <({DateTime settlementDate, String counterAccountId, int interestCents})>[];
    await _pump(
      tester,
      debt: _loan(),
      schedule: weidaiSchedule(paid: 1),
      today: DateTime.utc(2027, 2, 5),
      onSubmit: ({
        required settlementDate,
        required counterAccountId,
        required interestCents,
      }) =>
          calls.add((
        settlementDate: settlementDate,
        counterAccountId: counterAccountId,
        interestCents: interestCents,
      )),
    );
    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // 留空不是「不是数字」,按 0:结清金额 = 剩余本金 + 0。
    expect(find.text('利息必须是数字'), findsNothing);
    expect(find.text('¥9,656.24'), findsNWidgets(2)); // 只读行 + 金额块
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tapAt(tester.getCenter(find.text('储蓄卡（余额 ¥20,000.00）')));
    await tester.pumpAndSettle();
    expect(_confirmEnabled(tester), isTrue);
    await tester.tap(find.text('确认结清'));
    await tester.pumpAndSettle();
    expect(calls.single.interestCents, 0);
    expect(calls.single.settlementDate, DateTime.utc(2027, 2, 5));
  });
}
