# F86 借出款利息记成收入 实现计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use sydusx-subagent-driven-development or sydusx-executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 本机路径上借出款的每期收款与提前结清记成三腿——本金冲减借出款账户、利息进「利息收入」;交易行的小字带「本金 · 利息」摘要。

**Architecture:** 只改数据层 `DebtLocalDataSource` 的两个记账函数和一个表现层纯函数 `txnSplitOf`;新增的找账户助手把四个同款函数收成一个。路由、服务端、proto、数据库结构都不动。

**Tech Stack:** Flutter / Dart、drift(内存库)、mocktail、flutter_test。

**Spec:** [spec.md](spec.md)、[design.md](design.md)(2026-12-27 用户批准)

工作树 `.claude/worktrees/r24-f86`,分支 `feature/r24-f86`(从本地 main `49d62a4a` 切出);路径相对于 `yucai/client/`(任务 4 的文档相对于仓库根目录);行号是改动前的。

## Scope check

只涉及 Flutter 客户端:债务数据层的两个函数、交易表现层的一个纯函数,加测试与文档。服务端零改动、通信协议和数据库结构不动,不需要拆成多份计划。五个任务按顺序做:任务 3 的结清用任务 2 建的 `_ensureInterestIncomeAccount`,任务 2 的新用例和任务 3 的新用例写在同一个测试文件里。

## Global constraints

每个任务都隐含遵守:

- 改动范围:`lib/debt/data/debt_local_ds.dart`、`lib/transaction/presentation/widgets/txn_split_summary.dart`、`test/` 与 `integration_test/` 下点名的文件、`docs/sydusx/products/yucai-client/release-r24-loan-accrual/` 下的文档。全部完成后 `git diff main -- yucai/server yucai/proto` 为空。
- flutter 命令:工作树里一律带 `--no-pub`(本工作树第一次跑真壳端到端之前,先跑一次不带 `--no-pub` 的 `flutter pub get`);同一时间同一检出只跑一个;真壳端到端共用测试库,先后跑,命令是 `MSYS_NO_PATHCONV=1 flutter test --no-pub <文件> -d windows --dart-define=YUCAI_DB_FILE=yucai_test.db`。不碰真库;主检出里跑着开发版,不在主检出跑 flutter 命令。
- 提交只暂存点名的路径,禁止 `git add -A` 和 `git add .`;提交说明经 `git commit -F <UTF-8 文件>`;改状态的 git 命令只写在带 `set -euo pipefail`、一次绝对 `cd` 的脚本里。不推送。
- 中文按字节改:用编辑工具或落盘的 Python 补丁脚本(锚点恰好命中一次、保留原行尾);不 `sed -i`,不用 heredoc 或内联 python 改文件。
- 注释用中文,带 `F86` 标记,密度与周围代码一致;不写日志。
- 文案逐字:交易说明「还款 ×××」「提前结清 ×××」不变;利息腿的说明是「利息」;账户名「利息收入」;摘要沿用 `txnSplitLabel` 的格式(无千分位),行部件与 `txnSplitLabel` 都不改;不新增字面视觉值。
- 测试数据全部合成、固定日期;「今天」一律经参数传入。
- 质量门:全量 `flutter test --no-pub`——开工前先跑一遍记下基线(失败只应是 `test/assistant/data/tools/` 下的三条存量红),完成后通过数 = 基线通过数 + 28,跳过与失败数不变;`dart analyze`(不是 `flutter analyze`)基线 466 = 20 error + 39 warning + 407 info,用 `an_compare_all.py` 三级逐消息对比;`dart run tool/ui_check.dart` 基线 2205(检查器只在主检出里,合并后在那儿跑)。

## Review focus

spec 没有明写、但用户会先撞到的情形,每条在归属任务里都有测试:

1. 期表的应还金额与本金、利息之和不等的借出款期次(手改过或导入过)——收款不该因为 F86 变成记不了账:利息腿的金额取「应还 − 本金」,分录仍然相平 → 任务 2。
2. 删除一笔普通的收款交易(不是结清交易)——三个账户回到收款前,期次仍算已还,与借入方向和 F77 的口径一致 → 任务 2。
3. 登录离线时收款——新建的「利息收入」账户、交易、债务行都带待上传标记,与借入方向相同 → 任务 2。
4. 两笔借出款共用一个借出款账户,结清其中一笔——账户余额只减这一笔的剩余本金,另一笔不动 → 任务 3。
5. 手记到「利息收入」的收入(比如银行存款利息,贷方没写说明)——行上不该冒出「本金 ¥0.00 · 利息」的摘要;借入方向的优惠腿(贷方、说明「贷款利息优惠」)也不被误认 → 任务 1。

---

## Task 1 — 交易行上的拆分摘要(FR-8)

- [x] 提交:`feat(transaction): F86(1/5) 交易行摘要 — 贷方的利息腿也算利息`

**Files**:Modify `lib/transaction/presentation/widgets/txn_split_summary.dart`。Modify `test/transaction/presentation/widgets/txn_split_summary_test.dart`。Create `test/transaction/presentation/widgets/txn_list_receivable_summary_test.dart`。

**Interfaces** — Produces(签名不变,行为变了):`({int principal, int interest, int discount, int subsidy})? txnSplitOf(Transaction txn, Account? Function(String accountId) accountOf)`——贷方、说明是「利息」的腿也算利息,金额取贷方数;本金 = 借方合计 − 利息。

- [x] **Step 0:记基线。** 在工作树里跑一遍全量 `flutter test --no-pub`,把尾行的过 / 跳过 / 失败数记进台账;失败应只有 `test/assistant/data/tools/` 下的三条。

- [x] **Step 1:在 `txn_split_summary_test.dart` 的 `accounts` 表里加两个账户,再加五条用例**

`accounts` 里加 `'inc': _acct('inc', '利息收入', AccountType.income),` 和 `'recv': _acct('recv', '借出款', AccountType.asset),`,然后:

```dart
  test('F86 借出款收款:贷方说明「利息」的腿算利息,本金 = 借方合计 − 利息', () {
    final s = txnSplitOf(
      _txn([
        TransactionEntry(accountId: 'sav', debitCents: 425000, creditCents: 0),
        TransactionEntry(accountId: 'recv', debitCents: 0, creditCents: 400000),
        TransactionEntry(
            accountId: 'inc', debitCents: 0, creditCents: 25000, note: '利息'),
      ]),
      accountOf,
    );
    expect((s!.principal, s.interest, s.discount, s.subsidy),
        (400000, 25000, 0, 0));
    expect(txnSplitLabel(s, '¥'), '本金 ¥4000.00 · 利息 ¥250.00');
  });

  test('F86 只付息的一期:本金 ¥0.00 · 利息 ¥250.00', () {
    final s = txnSplitOf(
      _txn([
        TransactionEntry(accountId: 'sav', debitCents: 25000, creditCents: 0),
        TransactionEntry(
            accountId: 'inc', debitCents: 0, creditCents: 25000, note: '利息'),
      ]),
      accountOf,
    );
    expect(txnSplitLabel(s!, '¥'), '本金 ¥0.00 · 利息 ¥250.00');
  });

  test('F86 无息的收款(两腿都是资产类账户)→ null', () {
    final s = txnSplitOf(
      _txn([
        TransactionEntry(accountId: 'sav', debitCents: 1000000, creditCents: 0),
        TransactionEntry(accountId: 'recv', debitCents: 0, creditCents: 1000000),
      ]),
      accountOf,
    );
    expect(s, isNull);
  });

  test('F86 带利息的提前结清:本金 ¥6000.00 · 利息 ¥200.00', () {
    final s = txnSplitOf(
      _txn([
        TransactionEntry(accountId: 'sav', debitCents: 620000, creditCents: 0),
        TransactionEntry(accountId: 'recv', debitCents: 0, creditCents: 600000),
        TransactionEntry(
            accountId: 'inc', debitCents: 0, creditCents: 20000, note: '利息'),
      ]),
      accountOf,
    );
    expect(txnSplitLabel(s!, '¥'), '本金 ¥6000.00 · 利息 ¥200.00');
  });

  test('F86 贷方只认说明「利息」,不按账户认:记到「利息收入」的存款利息不带摘要', () {
    final s = txnSplitOf(
      _txn([
        TransactionEntry(accountId: 'sav', debitCents: 500, creditCents: 0),
        TransactionEntry(accountId: 'inc', debitCents: 0, creditCents: 500),
      ]),
      accountOf,
    );
    expect(s, isNull);
  });
```

- [x] **Step 2:新建 `txn_list_receivable_summary_test.dart`(两种行各一条)**

夹具照 `txn_list_test.dart`(不加载字体,文字用默认测试字体):

```dart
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
      id: id, name: name, accountType: t, category: AccountCategory.otherAsset,
      currencyCode: 'CNY', initialBalanceCents: 0, currentBalanceCents: 0,
      ownership: Ownership.personal, status: AccountStatus.active);

final _accounts = [
  _acc('cash', '储蓄卡', AccountType.asset),
  _acc('recv', '借出款', AccountType.asset),
  _acc('income', '利息收入', AccountType.income),
  _acc('loan-int', '贷款利息', AccountType.expense),
  _acc('loan', '银行消费贷', AccountType.liability),
];

Transaction _t(String id, String desc, DateTime date,
        List<TransactionEntry> entries) =>
    Transaction(id: id, transactionDate: date, description: desc, entries: entries);

// 日期降序:贷款还款(今天的样子)、借出款只付息的一期、借出款本金利息都有的一期。
final _rows = [
  _t('l1', '还款 银行消费贷', DateTime(2027, 12, 31), [
    TransactionEntry(accountId: 'loan', debitCents: 600000, creditCents: 0),
    TransactionEntry(accountId: 'loan-int', debitCents: 30000, creditCents: 0, note: '利息'),
    TransactionEntry(accountId: 'cash', debitCents: 0, creditCents: 630000),
  ]),
  _t('r2', '还款 朋友', DateTime(2027, 9, 30), [
    TransactionEntry(accountId: 'cash', debitCents: 25000, creditCents: 0),
    TransactionEntry(accountId: 'income', debitCents: 0, creditCents: 25000, note: '利息'),
  ]),
  _t('r1', '还款 朋友', DateTime(2027, 6, 30), [
    TransactionEntry(accountId: 'cash', debitCents: 425000, creditCents: 0),
    TransactionEntry(accountId: 'recv', debitCents: 0, creditCents: 400000),
    TransactionEntry(accountId: 'income', debitCents: 0, creditCents: 25000, note: '利息'),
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
```

- [x] **Step 3:跑两个文件,确认是红的**

Run:`flutter test --no-pub test/transaction/presentation/widgets/txn_split_summary_test.dart test/transaction/presentation/widgets/txn_list_receivable_summary_test.dart`
Expected:五条纯函数用例里「无息」「贷方只认说明」两条是绿的,其余三条和两条部件用例失败(借出款行上找不到摘要)。

- [x] **Step 4:改 `txnSplitOf` 的识别规则**

在 `txn_split_summary.dart` 的循环里:`isInterest` 改成「(借方或贷方有金额)且说明是「利息」」或「借方有金额且账户是支出类的「贷款利息」」;累加时借方腿取 `debitCents`、贷方腿取 `creditCents`。其余识别(贴息、优惠)与 `txnSplitLabel` 不动。头注的「识别 = …」一句同步:利息腿在借入方向的借方、借出方向(F86)的贷方;贷方只认说明,不按账户认。

- [x] **Step 5:跑两个文件,确认全绿**

Run:同 Step 3。Expected:全绿。

- [x] **Step 6:提交**(只暂存这三个文件)

## Task 2 — 每期收款三腿与「利息收入」账户(FR-1 到 FR-4、FR-7、NFR-2)

- [x] 提交:`feat(debt): F86(2/5) 每期收款三腿 + 「利息收入」账户(FR-1 到 FR-4、FR-7)`

**Files**:Modify `lib/debt/data/debt_local_ds.dart`(`recordPayment` 与找账户的四个函数)。Create `test/debt/data/receivable_interest_split_test.dart`。Modify `test/debt/data/offline_routing_test.dart`。

**Interfaces** — Produces(私有,任务 3 使用):

```dart
Future<String> _ensureNamedAccount(acct_vo.AccountType type, String name, {bool markPending = false});
Future<String> _ensureInterestIncomeAccount({bool markPending = false});
```

- [x] **Step 1:新建 `receivable_interest_split_test.dart`**

夹具与用例(断言值照规格手写):

```dart
// F86 借出款利息记成收入:债务数据层——每期收款的三腿分录、「利息收入」
// 账户的找与建、三个账户的余额、当月收支、升级前后、备份往返。
// 断言值照规格手写,不经被测代码推导;「今天」经参数传入。
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:yucai_client/backup/data/archive_importer.dart';
import 'package:yucai_client/backup/data/local_snapshot_exporter.dart';
import 'package:yucai_client/core/localdb/app_database.dart' as db;
import 'package:yucai_client/core/localdb/sync_state.dart';
import 'package:yucai_client/debt/data/debt_local_ds.dart';
import 'package:yucai_client/debt/data/settlement_revoker.dart';
import 'package:yucai_client/debt/domain/entities/debt_entity.dart';
import 'package:yucai_client/debt/domain/value_objects.dart';
import 'package:yucai_client/transaction/data/balance_updater.dart';
import 'package:yucai_client/transaction/data/transaction_local_ds.dart';
import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/domain/value_objects.dart' show SummaryScope;

// `seedAccount(on, id, name, type, balance)`:照 `debt_early_settlement_test.dart`
// L34–60 的同名夹具逐字拷贝(直接往账户表插一行)。

void main() {
  late db.AppDatabase database;
  late TransactionLocalDataSource txns;
  late DebtLocalDataSource debts;

  setUp(() async {
    database = db.AppDatabase(NativeDatabase.memory());
    txns = TransactionLocalDataSource(database, BalanceLocalUpdater(database));
    debts = DebtLocalDataSource(database, txns);
    // 收款卡 11,000.00(借出 10,000.00 之后是规格里的 1,000.00)、借出款户 0.00。
    await seedAccount(database, 'acc-recv', '收款卡', 1, 1100000);
    await seedAccount(database, 'acc-lent', '借出款', 1, 0);
  });
  tearDown(() => database.close());

  Future<int> balance(String id) async =>
      (await database.accountDao.getAccountById(id))!.currentBalanceCents;
  Future<List<db.Account>> accountsNamed(String name) async =>
      (await database.accountDao.getAllAccounts()).where((a) => a.name == name).toList();
  Future<int> accountCount() async =>
      (await database.accountDao.getAllAccounts()).length;
  // 自动找到或新建的那个「利息收入」收入户。
  Future<db.Account> interestAccount() async => (await database.accountDao.getAllAccounts())
      .singleWhere((a) => a.name == '利息收入' && a.accountType == 4);

  Future<List<db.PaymentScheduleEntry>> periods(String debtId) async {
    final rows = await database.debtDao.getScheduleByDebt(debtId);
    rows.sort((a, b) => a.paymentDate.compareTo(b.paymentDate));
    return rows;
  }

  Future<db.PaymentScheduleEntry> period(String debtId, int i) async =>
      (await periods(debtId))[i];

  // 期表改写成给定的数(还款日、本金、利息;应还 = 本金 + 利息)。
  Future<void> rewrite(String debtId, List<(DateTime, int, int)> spec) async {
    final rows = await periods(debtId);
    expect(rows, hasLength(spec.length));
    for (var i = 0; i < spec.length; i++) {
      final (date, principal, interest) = spec[i];
      await database.debtDao.updateScheduleEntry(db.PaymentScheduleEntriesCompanion(
        id: Value(rows[i].id),
        paymentDate: Value(date),
        principalCents: Value(principal),
        interestCents: Value(interest),
        totalCents: Value(principal + interest),
      ));
    }
  }

  // 借出 10,000.00 的借出款,建贷走真实管道(借 借出款户 / 贷 source)。
  // 单期用到期一次还,多期用等额本息;期表由 spec 改写。source 传空串
  // = 建贷不写资金腿(两笔共用账户的用例用)。
  Future<Debt> makeReceivable(List<(DateTime, int, int)> spec,
      {String source = 'acc-recv'}) async {
    final d = await debts.create(
      accountId: 'acc-lent',
      counterparty: '朋友',
      interestRate: 0.05,
      amortizationIndex: spec.length == 1 ? 2 : 0,
      startDate: DateTime.utc(2026, 12, 31),
      dueDate: DateTime.utc(2027, 12, 31),
      totalPrincipalCents: 1000000,
      type: DebtType.borrowedOut,
      sourceAccountId: source,
      termPeriods: spec.length,
      interval: 6,
      billingDay: 0,
    );
    await rewrite(d.id, spec);
    return d;
  }

  /// 规格的两期:2027-06-30 本金 4,000.00 利息 250.00;
  /// 2027-12-31 本金 6,000.00 利息 300.00。
  final twoPeriods = [
    (DateTime.utc(2027, 6, 30), 400000, 25000),
    (DateTime.utc(2027, 12, 31), 600000, 30000),
  ];

  Future<void> pay(String debtId, int i) async {
    await debts.recordPayment(
        debtId: debtId,
        scheduleEntryId: (await period(debtId, i)).id,
        fromAccountId: 'acc-recv');
  }

  // 某一期挂的那笔交易,分录按 (账户, 借, 贷, 说明) 列出。
  Future<({String id, String description, List<(String, int, int, String)> legs})>
      txnOf(String debtId, int i) async {
    final txn = await txns.getById((await period(debtId, i)).transactionId!);
    return (
      id: txn.id,
      description: txn.description,
      legs: [for (final e in txn.entries) (e.accountId, e.debitCents, e.creditCents, e.note)],
    );
  }
```

用例:

```dart
  group('FR-1 每期收款的分录', () {
    test('本金与利息都大于 0:借 收款卡 4,250.00 / 贷 借出款户 4,000.00 / 贷 利息收入 250.00', () async {
      final d = await makeReceivable(twoPeriods);
      expect((await balance('acc-lent'), await balance('acc-recv')), (1000000, 100000));
      await pay(d.id, 0);
      final income = await interestAccount();
      final txn = await txnOf(d.id, 0);
      expect(txn.description, '还款 朋友');
      expect(txn.legs, [
        ('acc-recv', 425000, 0, ''),
        ('acc-lent', 0, 400000, ''),
        (income.id, 0, 25000, '利息'),
      ]);
      expect((await balance('acc-lent'), await balance('acc-recv')), (600000, 525000));
    });

    test('只付息的期次:两腿,借出款账户不变', () async {
      final d = await makeReceivable([(DateTime.utc(2027, 6, 30), 0, 25000)]);
      await pay(d.id, 0);
      final income = await interestAccount();
      expect((await txnOf(d.id, 0)).legs, [
        ('acc-recv', 25000, 0, ''),
        (income.id, 0, 25000, '利息'),
      ]);
      expect(await balance('acc-lent'), 1000000);
    });

    test('无息的期次:两腿,与改之前逐字相同;不建利息收入账户', () async {
      final d = await makeReceivable([(DateTime.utc(2027, 6, 30), 1000000, 0)]);
      await pay(d.id, 0);
      expect((await txnOf(d.id, 0)).legs, [
        ('acc-recv', 1000000, 0, ''),
        ('acc-lent', 0, 1000000, ''),
      ]);
      expect(await accountsNamed('利息收入'), isEmpty);
      expect((await balance('acc-lent'), await balance('acc-recv')), (0, 1100000));
    });

    test('期次上的已还金额是 4,250.00(本金 + 利息),挂在这一笔交易上', () async {
      final d = await makeReceivable(twoPeriods);
      await pay(d.id, 0);
      final e = (await debts.get(d.id)).schedule[0];
      final txn = await txnOf(d.id, 0);
      expect((e.paid, e.paidCents, e.transactionId), (true, 425000, txn.id));
    });
  });

  group('FR-2 利息收入账户', () {
    test('库里已有收入类的「利息收入」:用它,不新建', () async {
      await seedAccount(database, 'acc-int', '利息收入', 4, 0);
      final d = await makeReceivable(twoPeriods);
      await pay(d.id, 0);
      expect((await txnOf(d.id, 0)).legs[2].$1, 'acc-int');
      expect(await accountCount(), 3);
      expect(await balance('acc-int'), 25000);
    });

    test('没有同名收入账户:新建收入类的「利息收入」', () async {
      final d = await makeReceivable(twoPeriods);
      await pay(d.id, 0);
      final income = await interestAccount();
      expect((income.name, income.accountType, income.initialBalanceCents),
          ('利息收入', 4, 0));
      expect(await balance(income.id), 25000);
    });

    test('同名但类型不是收入的账户不算', () async {
      await seedAccount(database, 'acc-x', '利息收入', 1, 0);
      final d = await makeReceivable(twoPeriods);
      await pay(d.id, 0);
      final income = await interestAccount();
      expect(income.id, isNot('acc-x'));
      expect((await balance('acc-x'), await accountCount()), (0, 4));
    });

    test('登录离线(markPending):新建的账户、交易、债务行都带待同步标记', () async {
      final d = await makeReceivable(twoPeriods);
      await debts.recordPayment(
          debtId: d.id, scheduleEntryId: (await period(d.id, 0)).id,
          fromAccountId: 'acc-recv', markPending: true);
      final income = await interestAccount();
      expect((await database.accountDao.getAccountById(income.id))!.syncState,
          SyncState.pending);
      expect((await database.debtDao.getDebtById(d.id))!.syncState, SyncState.pending);
      expect((await database.select(database.transactions).get()).single.syncState,
          SyncState.pending);
    });
  });

  group('FR-3 借出款账户余额', () {
    test('两期都收清:借出款户 0.00、收款卡 11,550.00、利息收入 550.00', () async {
      final d = await makeReceivable(twoPeriods);
      await pay(d.id, 0);
      await pay(d.id, 1);
      final income = await interestAccount();
      expect(
          (await balance('acc-lent'), await balance('acc-recv'), await balance(income.id)),
          (0, 1155000, 55000));
    });

    test('两笔借出款共用一个账户:其中一笔收了只付息的一期,这个账户的余额不变', () async {
      await makeReceivable(twoPeriods);
      final b = await makeReceivable([(DateTime.utc(2027, 6, 30), 0, 25000)], source: '');
      expect(await balance('acc-lent'), 2000000);
      await pay(b.id, 0);
      expect(await balance('acc-lent'), 2000000);
    });
  });

  group('FR-4 收支统计', () {
    test('当月与全年:2027-06 收入 250.00,2027-12 收入 300.00,全年 550.00', () async {
      final d = await makeReceivable(twoPeriods);
      await pay(d.id, 0);
      await pay(d.id, 1);
      expect((await txns.summary(2027, 6)).incomeCents, 25000);
      expect((await txns.summary(2027, 12)).incomeCents, 30000);
      expect((await txns.summary(2027, 1, scope: SummaryScope.year)).incomeCents, 55000);
    });

    test('无息的收款不计收入', () async {
      final d = await makeReceivable([(DateTime.utc(2027, 6, 30), 1000000, 0)]);
      await pay(d.id, 0);
      expect((await txns.summary(2027, 6)).incomeCents, 0);
    });
  });

  group('FR-7 历史不重写', () {
    test('改之前按两腿收过的第 1 期原样不动,第 2 期按三腿记', () async {
      final d = await makeReceivable(twoPeriods);
      // 改之前的记法:两腿、本息合记,期次挂在这一笔上。
      final old = await txns.recordTransaction(RecordTransactionParams(
        transactionDate: DateTime.utc(2027, 6, 30),
        description: '还款 朋友',
        entries: [
          TransactionEntry(accountId: 'acc-recv', debitCents: 425000, creditCents: 0),
          TransactionEntry(accountId: 'acc-lent', debitCents: 0, creditCents: 425000),
        ],
      ));
      await database.debtDao.updateScheduleEntry(db.PaymentScheduleEntriesCompanion(
        id: Value((await period(d.id, 0)).id),
        paid: const Value(true),
        paidCents: const Value(425000),
        transactionId: Value(old.id),
      ));
      await pay(d.id, 1);
      final oldAfter = await txns.getById(old.id);
      expect(
          [for (final e in oldAfter.entries) (e.accountId, e.debitCents, e.creditCents, e.note)],
          [('acc-recv', 425000, 0, ''), ('acc-lent', 0, 425000, '')]);
      expect((await txnOf(d.id, 1)).legs, hasLength(3));
      // 旧记法把利息也冲了借出款户:留下 −250.00。
      expect(await balance('acc-lent'), -25000);
      expect(await balance((await interestAccount()).id), 30000);
    });
  });

  group('NFR-2 备份往返', () {
    test('三腿的收款交易导出再导入后,分录、余额、期次关联逐位相同', () async {
      final d = await makeReceivable(twoPeriods);
      await pay(d.id, 0);
      final source = await txnOf(d.id, 0);
      final sourceTxn = await txns.getById(source.id);
      final income = await interestAccount();
      final sourceRows = [
        for (final e in (await debts.get(d.id)).schedule)
          (e.id, e.paid, e.paidCents, e.transactionId)
      ];
      final envelope = await LocalSnapshotExporter(database).exportAll();
      final target = db.AppDatabase(NativeDatabase.memory());
      addTearDown(target.close);
      await ArchiveImporter(target).importAll(envelope);
      final targetTxn =
          await TransactionLocalDataSource(target, BalanceLocalUpdater(target)).getById(source.id);
      expect(
          (targetTxn.description, targetTxn.totalDebitCents, targetTxn.totalCreditCents),
          (sourceTxn.description, sourceTxn.totalDebitCents, sourceTxn.totalCreditCents));
      expect(
          [for (final e in targetTxn.entries) (e.accountId, e.debitCents, e.creditCents, e.note)],
          [for (final e in sourceTxn.entries) (e.accountId, e.debitCents, e.creditCents, e.note)]);
      for (final id in ['acc-recv', 'acc-lent', income.id]) {
        expect((await target.accountDao.getAccountById(id))!.currentBalanceCents,
            await balance(id), reason: '账户 $id 的余额往返后相同');
      }
      final targetDebts = DebtLocalDataSource(
          target, TransactionLocalDataSource(target, BalanceLocalUpdater(target)));
      expect(
          [for (final e in (await targetDebts.get(d.id)).schedule)
            (e.id, e.paid, e.paidCents, e.transactionId)],
          sourceRows);
    });
  });

  group('Review focus', () {
    test('期表的应还与本金、利息之和不等的期次:收款照常成功,差额进利息收入', () async {
      final d = await makeReceivable(twoPeriods);
      // 应还改成 4,300.00(本金 4,000.00 + 利息 200.00 = 4,200.00,差 100.00)。
      await database.debtDao.updateScheduleEntry(db.PaymentScheduleEntriesCompanion(
        id: Value((await period(d.id, 0)).id),
        interestCents: const Value(20000),
        totalCents: const Value(430000),
      ));
      await pay(d.id, 0);
      final income = await interestAccount();
      expect((await txnOf(d.id, 0)).legs, [
        ('acc-recv', 430000, 0, ''),
        ('acc-lent', 0, 400000, ''),
        (income.id, 0, 30000, '利息'),
      ]);
    });

    test('删除一笔普通的收款交易:三个账户回到收款前,期次仍算已还', () async {
      final d = await makeReceivable(twoPeriods);
      await pay(d.id, 0);
      final txn = await txnOf(d.id, 0);
      final revoker = TransactionLocalDataSource(database, BalanceLocalUpdater(database),
          removalListener: SettlementRemovalListener(database));
      await revoker.delete(txn.id);
      expect(
          (await balance('acc-lent'), await balance('acc-recv'),
              await balance((await interestAccount()).id)),
          (1000000, 100000, 0));
      final e = (await debts.get(d.id)).schedule[0];
      expect((e.paid, e.paidCents), (true, 425000));
    });
  });
}
```

- [x] **Step 2:在 `offline_routing_test.dart` 末尾加一条钉住路由的用例(改前就是绿的)**

```dart
  test('F86:登录在线收借出款的一期 → 仍走远端,本机不记', () async {
    tracker.isGuest = false; // 绑定且在线 → boundRemote
    when(() => remote.recordPayment(
          debtId: any(named: 'debtId'),
          scheduleEntryId: any(named: 'scheduleEntryId'),
          fromAccountId: any(named: 'fromAccountId'),
        )).thenAnswer((_) async => PaymentEntry(
            id: 'e1',
            paymentDate: DateTime(2027, 6, 30),
            principalCents: 400000,
            interestCents: 25000,
            totalCents: 425000,
            paid: true,
            paidCents: 425000,
            transactionId: 't-remote',
          ));
    final result = await repo.recordPayment(
        debtId: 'd1', scheduleEntryId: 'e1', fromAccountId: 'acc-recv');
    expect(result.isRight(), isTrue);
    verify(() => remote.recordPayment(
        debtId: 'd1', scheduleEntryId: 'e1', fromAccountId: 'acc-recv')).called(1);
    expect(await database.select(database.transactions).get(), isEmpty);
  });
```

- [x] **Step 3:跑新文件,确认是红的**

Run:`flutter test --no-pub test/debt/data/receivable_interest_split_test.dart`
Expected:16 条里三条改前就是绿的(「无息的期次」「期次上的已还金额」「无息的收款不计收入」——两腿的记法本来就对),其余 13 条红(借出款户的余额里混着利息、找不到「利息收入」账户)。

- [x] **Step 4:加找账户的助手与「利息收入」账户**

在 `debt_local_ds.dart` 里加私有方法 `_ensureNamedAccount(acct_vo.AccountType type, String name, {bool markPending = false})`:在 `_database.accounts` 里按「名字 = `name` 且 `accountType == type.index + 1`」找,找不到就用 `_accounts.create(CreateAccountParams(name:, accountType: type, category: otherAsset, currencyCode: 'CNY', initialBalanceCents: 0, ownership: personal), markPending:)` 新建,返回账户 id。再加 `_ensureInterestIncomeAccount({bool markPending = false})`,它只是 `_ensureNamedAccount(acct_vo.AccountType.income, '利息收入', markPending: markPending)` 的一行委托,头注写明是 F86 借出款的利息腿。`_ensureSettlementAccount`、`_ensureLoanInterestAccount`、`_ensureLoanDiscountAccount` 三个函数的名字、头注、调用处都不动,函数体各改成一行委托(equity / '历史还款结转'、expense / '贷款利息'、income / '贷款利息优惠')。

- [x] **Step 5:改 `recordPayment` 的借出分支**

`interestAcct` 的解析扩成两个方向:借入且 `entry.interestCents > 0` → `_ensureLoanInterestAccount`;借出且 `entry.interestCents > 0` → `_ensureInterestIncomeAccount`;否则空。分录列表的借出分支(`else` 那一支)改成三条,顺序固定:借 `fromAccountId` `entry.totalCents`;贷 `row.accountId` `entry.principalCents`(本金大于 0 才写);贷 `interestAcct` `entry.totalCents - entry.principalCents`、说明「利息」(利息大于 0 才写)。借入分支与优惠腿、贴息腿一个字符不动。L925–927 的注释里「借出方向暂保持本息合记」那一句改成新的记法(带 `F86`)。

- [x] **Step 6:跑新文件和债务数据层的全部测试,确认全绿**

Run:`flutter test --no-pub test/debt/data/receivable_interest_split_test.dart test/debt/data/offline_routing_test.dart test/debt/data/debt_local_ds_test.dart`
Expected:全绿(三个旧账户的创建与幂等由 `debt_local_ds_test.dart` 原样通过守着)。

- [x] **Step 7:提交**(只暂存这三个文件)

## Task 3 — 提前结清三腿与撤销(FR-5;改写 F77 的 FR-6)

- [x] 提交:`feat(debt): F86(3/5) 提前结清三腿(FR-5;改写 F77 的 FR-6)`

**Files**:Modify `lib/debt/data/debt_local_ds.dart`(`settleDebt`)。Modify `test/debt/data/receivable_interest_split_test.dart`。Modify `test/debt/data/debt_early_settlement_test.dart`。Modify `test/debt/integration/early_settlement_chain_test.dart`。

**Interfaces** — Consumes:任务 2 的 `_ensureInterestIncomeAccount({bool markPending = false})`。

- [x] **Step 1:在 `receivable_interest_split_test.dart` 加一组用例**

```dart
  group('FR-5 提前结清与撤销', () {
    Future<String> settle(Debt d, {int interestCents = 20000}) => debts.settleDebt(
        debtId: d.id,
        settlementDate: DateTime.utc(2027, 9, 15),
        counterAccountId: 'acc-recv',
        interestCents: interestCents,
        now: DateTime(2027, 9, 15));

    test('带利息的提前结清:借 收款卡 6,200.00 / 贷 借出款户 6,000.00 / 贷 利息收入 200.00', () async {
      final d = await makeReceivable(twoPeriods);
      await pay(d.id, 0);
      final txnId = await settle(d);
      final income = await interestAccount();
      final txn = await txns.getById(txnId);
      expect((txn.description, txn.totalDebitCents), ('提前结清 朋友', 620000));
      expect(
          [for (final e in txn.entries) (e.accountId, e.debitCents, e.creditCents, e.note)],
          [('acc-recv', 620000, 0, ''), ('acc-lent', 0, 600000, ''), (income.id, 0, 20000, '利息')]);
      final second = (await debts.get(d.id)).schedule[1];
      expect((second.paid, second.paidCents, second.transactionId), (true, 620000, txnId));
      expect((await debts.get(d.id)).debt.settlementTransactionId, txnId);
      expect(
          (await balance('acc-lent'), await balance('acc-recv'), await balance(income.id)),
          (0, 1145000, 45000));
    });

    test('撤销:删除结清交易后,三个账户与期次回到结清之前', () async {
      final d = await makeReceivable(twoPeriods);
      await pay(d.id, 0);
      final txnId = await settle(d);
      final revoker = TransactionLocalDataSource(database, BalanceLocalUpdater(database),
          removalListener: SettlementRemovalListener(database));
      await revoker.delete(txnId);
      final income = await interestAccount();
      expect(
          (await balance('acc-lent'), await balance('acc-recv'), await balance(income.id)),
          (600000, 525000, 25000));
      final detail = await debts.get(d.id);
      expect((detail.schedule[1].paid, detail.schedule[1].paidCents, detail.schedule[1].transactionId),
          (false, 0, ''));
      expect(detail.debt.settlementTransactionId, isNull);
    });

    test('结清利息为 0:两腿,借 收款卡 6,000.00 / 贷 借出款户 6,000.00', () async {
      final d = await makeReceivable(twoPeriods);
      await pay(d.id, 0);
      final txnId = await settle(d, interestCents: 0);
      final income = await interestAccount();
      expect(
          [for (final e in (await txns.getById(txnId)).entries)
            (e.accountId, e.debitCents, e.creditCents, e.note)],
          [('acc-recv', 600000, 0, ''), ('acc-lent', 0, 600000, '')]);
      expect((await balance('acc-recv'), await balance(income.id)), (1125000, 25000));
    });

    test('Review focus:两笔借出款共用账户,结清其中一笔,另一笔的余额不动', () async {
      await makeReceivable(twoPeriods);
      final b = await makeReceivable(twoPeriods, source: '');
      await settle(b, interestCents: 0);
      expect((await balance('acc-lent'), await balance('acc-recv')), (1000000, 1100000));
    });
  });
```

- [x] **Step 2:改两个既有用例里钉着旧记法的期望值**

`debt_early_settlement_test.dart` L437–470 的用例改名为「借出款结清:收款账户增加结清金额,借出款账户只减本金,利息进「利息收入」(F86 改写 FR-6)」, arrange 不动,断言与注释改成:

```dart
      // 收款卡 500000 + 结清 10195833 = 10695833;借出款户只减剩余本金 10000000 → 0;
      // 利息 195833 进「利息收入」(F86)。
      expect(await balance('acc-recv'), 10695833);
      expect(await balance('acc-lent'), 0);
      expect(await balanceByName('利息收入'), 195833);
      // 交易三条分录,合计 10195833。
      final txn = await txns.getById(txnId);
      expect(txn.entries, hasLength(3));
      expect(txn.totalDebitCents, 10195833);
```

`early_settlement_chain_test.dart` L539–578:注释里的「借出款户本息合记 −195833、结清交易两条分录」改成「借出款户只减本金 0、利息 195833 进「利息收入」、结清交易三条分录」;L563 的 `-195833` 改成 `0`,并在它后面加三行:

```dart
    final interestId = (await io(t, () => rig.database.accountDao.getAllAccounts()))
        .firstWhere((a) => a.name == '利息收入')
        .id;
    expect(await io(t, () => rig.balance(interestId)), 195833);
```

L577 的 `('提前结清 王五', 2, 10195833)` 改成 `('提前结清 王五', 3, 10195833)`。

- [x] **Step 3:跑这三个文件,确认是红的**

Run:`flutter test --no-pub test/debt/data/receivable_interest_split_test.dart test/debt/data/debt_early_settlement_test.dart test/debt/integration/early_settlement_chain_test.dart`
Expected:新加的四条里只有「带利息的提前结清」红(结清仍是两腿、没有利息腿);其余三条改前就是绿的(钉住结清利息为 0、撤销、共用账户的记法不变);两个既有用例红在借出款户的余额、分录条数与「利息收入」上;别的绿。

- [x] **Step 4:改 `settleDebt` 的借出分支**

`interestAcct` 的解析扩成两个方向:借入且 `grossInterestCents > 0` → `_ensureLoanInterestAccount`;借出且 `interestCents > 0` → `_ensureInterestIncomeAccount`;否则空。分录列表的借出分支(`else ...[` 那一支)改成三条,顺序固定:借 `counterAccountId` `settleAmountCents`;贷 `row.accountId` `estimate.remainingPrincipalCents`(大于 0 才写);贷 `interestAcct` `interestCents`、说明「利息」(大于 0 才写)。借入分支一个字符不动。L1204–1205 的注释里「借出 = 借 收款账户 / 贷 借出款户,本息合记」改成新的记法(带 `F86`)。

- [x] **Step 5:跑这三个文件,确认全绿**

Run:同 Step 3。Expected:全绿。

- [x] **Step 6:提交**(只暂存这四个文件)

## Task 4 — 真壳端到端的期望值与文档

- [x] 提交:`test(e2e) + docs: F86(4/5) 真壳端到端的期望值 + F77 规格勘误`

**Files**:Modify `integration_test/link_receivable_collect_test.dart`。Modify `integration_test/ui_collect_form_test.dart`。Modify(仓库根目录下)`docs/sydusx/products/yucai-client/release-r24-loan-accrual/sprint-1/f77-early-payoff/spec.md`、`…/sprint-2/f86-receivable-interest-income/design.md`。

- [x] **Step 1:改两个端到端文件里的余额断言**

`link_receivable_collect_test.dart` L116–118 与 `ui_collect_form_test.dart` L139–141 的「应收核销」断言,把 `- first.totalCents` / `- firstTotal` 改成 `- first.principalCents`,理由句改成「应收核销:应收 −本金(F86)」,并在它后面加:

```dart
    final interestId = (await db.accountDao.getAllAccounts())
        .firstWhere((a) => a.name == '利息收入')
        .id;
    expect(await balanceOf(db, interestId), first.interestCents,
        reason: 'F86:利息进「利息收入」');
```

(`ui_collect_form_test.dart` 里那一期也叫 `first`。)`link_receivable_collect_test.dart` L113 的注释「debit 资金(+) + credit 应收(−)」改成「debit 资金(+) / credit 应收本金(−) / credit 利息收入(利息)」。

- [x] **Step 2:跑这两个端到端文件(先后跑)**

先在工作树里跑一次 `flutter pub get`(不带 `--no-pub`;跑完看 `git status`,`pubspec.lock` 若被改了不提交)。然后:

Run:`MSYS_NO_PATHCONV=1 flutter test --no-pub integration_test/link_receivable_collect_test.dart -d windows --dart-define=YUCAI_DB_FILE=yucai_test.db`
Expected:全绿。跑完再跑 `ui_collect_form_test.dart`(同一条命令换文件)。Expected:全绿。

- [x] **Step 3:F77 的规格加勘误(原文不改)**

在 `sprint-1/f77-early-payoff/spec.md` 的 FR-6 下、2026-12-26 那段勘误(L139)之后另起一段:

> 2026-12-27 勘误（F86）：本条的记法自 F86 起改为「收款账户增加本金 + 利息，借出款账户只减少剩余本金，利息记进利息收入账户」，见 [F86 的规格](../../sprint-2/f86-receivable-interest-income/spec.md) 的 MODIFIED Requirements。场景结论相应变为：收款账户余额 106,958.33，借出款账户余额 0.00，利息收入账户余额 1,958.33。上面 2026-12-26 的勘误是按 F86 之前的实现写的，留着不改。

F77 的需求条文与场景原文都不动。这个文件在库里是 LF:用编辑工具加,或用落盘的补丁脚本,别改变已有行的行尾。

- [x] **Step 4:设计文档更正两句**

`design.md` 的「现状」最后一条里「`debt_local_ds_test.dart`、`portfolio_local_ds_test.dart`、`debt_repository_impl_test.dart` 里有借出方向的收款用例;真壳端到端里有五个文件带借出款(不在全量门里)。」改成「`debt_local_ds_test.dart`、`portfolio_local_ds_test.dart`、`debt_repository_impl_test.dart` 里只有借出方向的建贷、列表用例,没有收款,不用改;真壳端到端里钉着借出款收款余额的是 `link_receivable_collect_test.dart` 和 `ui_collect_form_test.dart`(不在全量门里)。」。「改动点」的测试一句里的文件名单同步(新文件 `test/debt/data/receivable_interest_split_test.dart`、`test/transaction/presentation/widgets/txn_list_receivable_summary_test.dart`,去掉 `debt_repository_impl_test.dart`,改成 `offline_routing_test.dart`)。D1 末尾加一句:「利息腿的金额取「应还 − 本金」——期表自洽时等于这一期的利息;期表被改得不自洽时收款照常成功、分录仍然相平(实现计划 Review focus 第 1 条)。」

- [x] **Step 5:提交**(只暂存这四个文件)

## Task 5 — 全门与渲染核对

- 无提交(这一任务只有验证步;这行是陈述不是步骤,不打勾——终审 C3 更正)。

- [x] **Step 1:全量测试。** Run:`flutter test --no-pub`。Expected:通过数 = 任务 1 记下的基线通过数 + 28,跳过与失败数不变(失败仍只有 `test/assistant/data/tools/` 的三条)。
- [x] **Step 2:静态检查。** Run:`dart analyze` 的输出存文件,用 `an_compare_all.py` 对基线 `an_head.txt` 三级逐消息对比。Expected:466 SAME(20 error + 39 warning + 407 info)。
- [x] **Step 3:范围。** Run:`git diff --stat main -- yucai/server yucai/proto`。Expected:空。
- [x] **Step 4:渲染核对(不进仓库)。** 用 `.tmp_forensics/f86_look/zz_f86_rows_probe_test.dart` 的做法,在真实字体下渲染交易记录页(亮、暗 × 1440 宽、390 宽),数据用规格的数(本金 4,000.00 / 利息 250.00 的一期、只付息的一期),截图存到 `.tmp_forensics/f86_look/`。逐张看:小字与 FR-8 逐字相同、窄窗口没有溢出。三张图(亮、暗、窄)在收尾时给用户看。
- [ ] **Step 5:`ui_check`。** 合并到 main 之后,在主检出跑 `dart run tool/ui_check.dart`。Expected:基线 2205 不升(本票没有新增字面视觉值)。(2026-12-27 合并后在主检出跑过,exit 1——本票改的两个文件零违规;工具报 2222 对基线 2205,多出的 17 条(字面字号 15、圆角 1、间距 1)全在 F77 的 `early_settlement_dialog.dart` 与 `debt_detail_widgets.dart` 里,基线取于 2026-12-26 13:33、F77 当天 23:53 才合并;基线要不要更新待用户定;这一步的「基线不升」要等基线更新后复跑通过才打勾。终审 C3 更正:原先提前打了勾。)
- 补记(2026-12-27):规格「验收方式」里的「真库副本一次性核对」没有列进这个任务,终审也没有点到;控制器在写完成记录之前核对「验收方式」时发现,合并后在真库的最新副本上补做,结果见 [code-ledger.md](code-ledger.md) 的收口记录。

---

## 需求覆盖

| 需求 | 任务 |
| --- | --- |
| FR-1 每期收款的分录 | 2 |
| FR-2 利息收入账户 | 2 |
| FR-3 借出款账户余额 | 2 |
| FR-4 收支统计 | 2 |
| FR-5 提前结清与撤销 | 3 |
| FR-6 登录在线时行为不变 | 2(`offline_routing_test.dart` 的钉;在线结清被拒由既有用例守着) |
| FR-7 历史不重写 | 2 |
| FR-8 交易行上的拆分摘要 | 1 |
| MODIFIED:F77 的 FR-6 | 3、4(勘误) |
| NFR-1 测试 | 各任务的先红后绿 |
| NFR-2 备份往返 | 2 |
| NFR-3 全门 | 5 |
