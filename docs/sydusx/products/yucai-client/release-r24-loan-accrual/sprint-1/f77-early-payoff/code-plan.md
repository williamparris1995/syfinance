# Code plan: F77 提前结清

依据:[spec.md](spec.md)(2026-12-10 用户批准)、[design.md](design.md)(2026-12-10 用户批准)、原型 [prototype/v25](../../../prototype/v25/ui/f77-early-payoff.html)(界面基准;四项选定记在 design.md 的 ADR-10,组件契约见同目录 `components.md`)。工作树 `.claude/worktrees/r24-f77`,分支 `feature/r24-f77`;路径相对于 `yucai/client/`(任务 6 相对于 `yucai/packages/design_kit/`);行号是改动前的。

## Scope check

只涉及 Flutter 客户端和它依赖的 design_kit 包:债务模块(领域、数据、表现三层)、交易模块(删除交易的三个入口、删除确认、状态层)、共享内核里的一列存储及其迁移(结构版本 17 → 18),外加悬浮簇组件的一个可选参数。服务端零改动、通信协议不动,不需要拆成多份计划。十个任务前后依赖同三个接口(估算函数 `estimateEarlySettlement`、回看端口 `TransactionRemovalListener` 与 `SettlementTransactionLookup`、债务行的 `settlementTransactionId`),按顺序做。

## Global constraints

每个任务都隐含遵守:

- 改动范围是 `yucai/client/` 和 `yucai/packages/design_kit/lib/src/floating_action_dock.dart`(只加「禁用原因」);全部完成后 `git diff main -- yucai/server` 必须为空。design_kit 包内不放宿主常量(ADR-007):原因句的颜色由宿主经参数传入。
- 没有做过提前结清的贷款、删的不是结清交易的场合,行为逐位不变(NFR-2):回看端口对不是结清交易的删除立刻返回;期表行、统计卡、确认框只对挂在这笔结清交易上的期次和结清交易改读、改文案。
- 依赖方向 domain ← data ← presentation;跨模块走抽象端口:交易模块不 import 债务模块,两个端口的实现类只持有 `AppDatabase`(design ADR-6)。
- 新列 `debts.settlement_txn_id` 是本机私有列:不进协议;远端数据源一行不改;备份数据包有值才带键、镜像重建回填(design ADR-9)。
- **生成文件。** `lib/core/localdb/app_database.g.dart` 用构建命令重新生成后提交(`dart run build_runner build --delete-conflicting-outputs`,约两分钟;末尾报「Failed to build」,但产物已写出)。重新生成会让 `lib/core/localdb/daos/*.g.dart` 显示已修改而 diff 为空,这些不提交;它还会改写下面说的注入配置。所以每次跑完构建命令,先执行 `git checkout -- lib/core/di/injection.config.dart lib/core/localdb/daos/`,再看待提交的改动。**`lib/core/di/injection.config.dart` 不重新生成、手工改**(任务 5):2026-12-10 实测,在没改代码的基线上重跑生成器,这个文件就会多出 33 行与本票无关的 R22 助手注册;F49 的 `AccountCloser` 也是手工补进去的(照它的写法)。
- **仓库接口与状态类的新依赖一律可空。** 全仓的 `DebtRepository`、`TransactionRepository` 替身都是 mocktail 的 `Mock`,没打桩的方法返回 null;所以新方法只由拿到新依赖的代码调用,依赖为空就不查。
- 不写启动修复;不改用户真库。真库只读副本;合并后第一次启动开发版 app 之前先备份真库(那是收口步骤,不在本计划的任务里)。
- 界面照原型 v25 和 design 的 L10 至 L14;文案逐字取各任务里的字符串,标点照原型(逗号、冒号、括号是半角)。两处原型与设计正文不同的地方按设计正文:拒绝文案里的日期写成「M月D日」(原型写的是 2027-02-05);借出款对话框的估算小字也写成「尾段 ××× × 日息% × N 天」(原型写的是「× 5% ÷ 360」)。统计卡的标题不改名(应用里现在叫「已还合计」「累计还息」「已收合计」「累计利息收入」),「比原计划少付」写在「累计还息」那张卡的脚注里。
- 注释用中文,密度与周围代码一致,带 `F77` 标记;如新增日志,只用英文结构化日志(日志串里不能有中文)。
- 复用第一:结清事务照 `repayBill` 的写法;分录的腿照 `recordPayment`;「确保账户存在」用现成的 `_ensureLoanInterestAccount` / `_ensureLoanDiscountAccount`;对话框的字段外壳、账户下拉照 `DebtRecordDialog`;在线判定与两张表单的 `_localFieldLocked` 同一个条件。
- 测试数据全部是合成数据,固定日期与时钟,不随运行当天变化:「今天」一律经参数传入。
- 质量门:全量 `flutter test` 不新增失败(基线 2026-12-09 23:22 实测,提交 a2692450:3692 过 / 1 跳过 / 3 条已登记的存量失败,都在 `test/assistant/data/tools/` 下);`flutter analyze` 问题数不升(基线 468 = 409 info + 39 warning + 20 error,三级都数)。终检时如与这两个数对不上,先在 main 上复测基线再比。
- 每个任务的提交只包含该任务的文件;不要 `git add` 显示已修改而 diff 为空的生成文件。

## Review focus

spec 没有明写、但用户会先撞到的输入和情形,每条在归属任务里都有测试:

1. 年利率是 0 的贷款(亲友无息借款)结清——记交易的地方会拒掉金额为 0 的分录:利息腿和优惠腿只在金额大于 0 时才有;手改利息大于 0 时利息腿出现 → 任务 4。
2. 今天刚建的贷款(起息日是明天)——结清日的下限晚于上限,对话框里没有可选的日子:估算照「借款次日起才能结清」拒绝,原因写在日期下面,确认钮禁用,不能崩 → 任务 8。
3. 回看的实现抛错(比如数据库只读)——整次删除连交易带余额一起回滚,不留下「交易没了、期次还是已还」 → 任务 3。
4. 期次被手工改过日期的贷款——「已到期」按改后的日期判断,不按期次序号 → 任务 1。
5. 期次日期的时区——对话框给的是本地时区的日粒度日期,数据层给的是 UTC 日期:天数只看年月日,两种输入结果相同 → 任务 1。

---

## Task 1 — 领域:结清估算、摊利息、实还与少付利息

- [ ] 提交:`feat(debt): F77(1/10) 领域 — 结清估算、摊利息、实还与少付利息的纯函数`

**Files**:Create `lib/debt/domain/early_settlement.dart`。Test:Create `test/debt/domain/early_settlement_test.dart`。

**Interfaces** — Produces(任务 4、8、9 使用;签名照 design L2):

```dart
enum EarlySettlementRejection { afterToday, beforeLastPaid, beforeValueDate, noUnpaid }
class EarlySettlementEstimate {
  final EarlySettlementRejection? rejection;   // 空 = 接受
  final String? rejectionMessage;              // 拒绝时给人看的一句;接受时空
  final int remainingPrincipalCents; final List<PaymentEntry> unpaidPeriods; final List<PaymentEntry> duePeriods;
  final int dueInterestCents; final DateTime? lastPaidDate; final DateTime interestStartDate; final int days;
  final int tailPrincipalCents; final int tailInterestCents; final int defaultInterestCents; final int settlementCents;
}
EarlySettlementEstimate estimateEarlySettlement({required List<PaymentEntry> schedule, required double annualRatePercent,
    required DateTime startDate, required DateTime settlementDate, required DateTime today});
List<int> allocateSettlementInterest({required List<PaymentEntry> unpaidPeriods, required DateTime settlementDate, required int interestCents});
int actualPaidCents(PaymentEntry e, {required String? settlementTransactionId});
int actualPaidInterestCents(PaymentEntry e, {required String? settlementTransactionId});
int? savedInterestCents({required List<PaymentEntry> schedule, required String? settlementTransactionId, required bool settled});
```

- `annualRatePercent` 是百分数(14.4 表示 14.4%)。债务实体和 F76 的引擎用的是小数(`Debt.interestRate` = 0.144),换算只在调用处做:任务 4 的数据层一处、任务 8 对话框的入参一处。
- 日期一律取年月日组成 `DateTime.utc(y, m, d)` 再比较和相减;期次先按还款日、再按期表顺序排好。被拒绝时,除 `rejection`、`rejectionMessage` 之外都是零值或空表。
- 估算的步骤照 design L2 的七步。尾段利息 = `(tailPrincipalCents × annualRatePercent / 100 / 360 × days).round()`。
- 拒绝文案四句:`结清日不能晚于今天(M月D日)`、`结清日不能早于最后一个已还期次的还款日(M月D日)`(M、D 不补零,如「2月5日」)、`借款次日起才能结清`、`没有未还的期次`。
- 摊利息:余数从 `interestCents` 起算,按顺序——已到期的期次取 `min(max(利息 − 优惠, 0), max(余数, 0))`;第一个未到期的期次取 `max(余数, 0)`;其余取 0。未还的期次全部已到期时,最后一个已到期的期次改成取 `max(余数, 0)`。返回的列表与 `unpaidPeriods` 等长、同序,各项之和恒等于 `interestCents`。
- 实还:没还的期次两个数都是 0;已还、且 `transactionId` 等于非空的 `settlementTransactionId` → 金额取 `paidCents`、利息取 `paidCents − principalCents`;其余已还期次 → 金额取 `totalCents − discountCents`、利息取 `interestCents − discountCents`。
- 少付利息:标记为空、或 `settled` 为假 → 空;否则 = Σ(利息 − 优惠) − Σ 实付利息,不大于 0 → 空。

**Tests**

```dart
// DateTime d(String s) => DateTime.parse('${s}T00:00:00Z');
// PaymentEntry p(String id, DateTime date, int principal, int interest, {bool paid = false, int paidCents = 0, int discount = 0, String txn = ''});   // paidCents 缺省 = principal + interest
// 微粒贷期表(分),测试文件顶部抄成常量,手写、不经引擎:日期 2027-01-10 起每月 10 日到 2028-12-10,共 24 行:
//   [(34376,14000),(36402,11974),(37969,10407),(37324,11052),(38129,10247),(38260,10116),(39046,9330),(39219,9157),
//    (39705,8671),(40461,7915),(40699,7677),(41435,6941),(41718,6658),(42235,6141),(43121,5255),(43293,5083),
//    (43977,4399),(44375,4001),(45037,3339),(45484,2892),(46048,2328),(46676,1700),(47198,1178),(47813,574)]
//   本金合计 1000000,利息合计 161035。
// EarlySettlementEstimate est({int paid = 0, required String settle, String? today, double rate = 14.4}) => 上面 24 行,
//   前 paid 行标已还(交易 id 'tx-eN'),annualRatePercent: rate, startDate: d('2026-12-05'), settlementDate: d(settle),
//   today: d(today ?? settle);
group('估算:规格 FR-3、FR-4 的九组数字', () {
  test('第 1 期已还,2027-02-05 结清(FR-4 月中结清、FR-2 默认值)', () {
    final e = est(paid: 1, settle: '2027-02-05');
    expect(e.rejection, isNull);
    expect(e.remainingPrincipalCents, 965624);
    expect(e.interestStartDate, d('2027-01-10'));
    expect(e.days, 26);
    expect(e.tailPrincipalCents, 965624);
    expect((e.tailInterestCents, e.defaultInterestCents, e.settlementCents), (10042, 10042, 975666));
    expect(e.duePeriods, isEmpty);
    expect(e.unpaidPeriods, hasLength(23));
  });
  test('第 1 期逾期未还,2027-01-25 结清(FR-3、FR-4)', () {
    final e = est(settle: '2027-01-25');
    expect((e.duePeriods.length, e.dueInterestCents, e.days, e.tailPrincipalCents), (1, 14000, 15, 965624));
    expect((e.tailInterestCents, e.defaultInterestCents, e.settlementCents), (5794, 19794, 1019794));
    expect(e.interestStartDate, d('2027-01-10'));
  });
  test('结清日当天不计息(FR-4)', () {
    final a = est(settle: '2027-01-10');   // (days, tailInterestCents, defaultInterestCents, settlementCents) == (0, 0, 14000, 1014000)
    final b = est(settle: '2027-01-09');   // interestStartDate 2026-12-06;days 34;tailPrincipalCents 1000000;defaultInterestCents 13600;settlementCents 1013600
  });
  test('一期都没还,2026-12-25 结清(FR-4)', () {});   // 起点 2026-12-06、19 天、尾段本金 1000000、7600、结清金额 1007600
  test('还完一期的当天就结清(FR-15)', () {});   // paid 1、settle '2027-01-10' → 接受;0 天;0;965624
  test('按期的借款 3.6%、21 天(FR-4)', () {});   // 合成 4 期(各本金 250000,日期 2027-02-01 起每月 1 日),起始 2027-01-01,结清 2027-01-23 → 2100;结清金额 1002100
  test('到期一次还本付息 5%、365 天(FR-4)', () {});   // 一期(5000000,到期 2028-06-01),起始 2027-01-01,结清 2028-01-02 → 253472;结清金额 5253472
  test('借出款每 6 个月一期,2027-01-10 结清(FR-4、FR-6)', () {});   // 两期(2027-02-21、2027-08-21),起始 2026-08-21 → 141 天、195833、10195833
  test('年利率 0(FR-4)', () {});   // est(paid: 1, settle: '2027-02-05', rate: 0) → (0, 0, 965624)
});
group('结清日的合法性(FR-15、ADR-3)', () {
  test('晚于今天 → 拒绝', () {
    final e = est(paid: 1, settle: '2027-02-06', today: '2027-02-05');
    expect(e.rejection, EarlySettlementRejection.afterToday);
    expect(e.rejectionMessage, '结清日不能晚于今天(2月5日)');
  });
  test('早于最后一个已还期次的还款日 → 拒绝', () {});   // paid 1、settle '2027-01-09' → beforeLastPaid,'结清日不能早于最后一个已还期次的还款日(1月10日)'
  test('没有已还、也没有已到期的期次,早于起息日 → 拒绝', () {});   // settle '2026-12-05'、today '2026-12-10' → beforeValueDate,'借款次日起才能结清'
  test('全部还清 → 拒绝', () {});   // paid 24 → noUnpaid,'没有未还的期次'
  test('有已到期未还的期次时,还款日当天可以结清', () {});   // est(settle: '2027-01-10') 接受
});
group('摊利息(ADR-4)', () {
  test('默认:第一个未到期的期次带尾段利息,其余只有本金', () {});   // est(paid: 1, settle: '2027-02-05'):10042 → [10042, 0, 0, …],长度 23
  test('有已到期的期次:先按计划摊,余数给第一个未到期的期次', () {});   // est(settle: '2027-01-25'):19794 → [14000, 5794, 0, …];30000 → [14000, 16000, 0, …]
  test('手改低于已到期的计划利息:后面的期次摊到 0,不出负数', () {});   // 10000 → [10000, 0, 0, …]
  test('未还期次全部已到期、手改高于默认:多出的部分落在最后一个已到期的期次', () {});   // settle '2029-01-10'、today 同日,默认 161035;170000 → 最后一项 9539(574 + 8965),各项之和 170000
  test('已到期期次带优惠:按利息 − 优惠摊', () {});   // 第 1 期优惠 1000:默认 18794 → [13000, 5794, 0, …]
});
group('实还与少付利息(ADR-8、FR-9)', () {
  test('挂在结清交易上的期次按实还计,其余按计划', () {
    final settled = p('e2', d('2027-02-10'), 36402, 11974, paid: true, paidCents: 46444, txn: 't1');
    final plan = p('e1', d('2027-01-10'), 34376, 14000, paid: true, txn: 'tx-e1');
    expect((actualPaidCents(settled, settlementTransactionId: 't1'), actualPaidInterestCents(settled, settlementTransactionId: 't1')), (46444, 10042));
    expect((actualPaidCents(plan, settlementTransactionId: 't1'), actualPaidInterestCents(plan, settlementTransactionId: 't1')), (48376, 14000));
  });
  test('少付利息 = 计划利息合计 − 实付利息合计', () {});   // 全部已还的期表:第 1 期按计划(paidCents 48376,txn 'tx-e1'),第 2 期实还 46444(txn 't1'),第 3 至 24 期实还 = 本金(都挂 't1');
  //   savedInterestCents(schedule: …, settlementTransactionId: 't1', settled: true) == 136993
  test('没有结清标记、贷款没结清、或不大于 0 → 空', () {});   // settlementTransactionId: null → 空;settled: false → 空;
  //   把第 2 期的 paidCents 改成 36402 + 147035(实付利息合计 161035)→ 空;改成 36402 + 200042(合计 214042)→ 空
});
test('每周周期的期表照样能估算', () {});   // 7 期、每周四(2027-01-07 起)、各本金 100000 利息 2000,起始 2027-01-01,结清 2027-01-20 → 已到期 2 期、起点 2027-01-14、6 天、尾段本金 500000、尾段利息 1200
test('期次被手工改过日期:已到期按改后的日期判断', () {});   // 第 1 期日期改成 2027-03-10,结清 2027-01-25 → 已到期 0 期,起点 2026-12-06,50 天,尾段利息 20000
test('本地时区的日粒度日期与 UTC 日期结果相同', () {});   // 期次日期、startDate、settlementDate、today 都用 DateTime(2027, 2, 5) 式的本地时间,输出与全 UTC 的那次逐位相同
```

## Task 2 — 存储:列、迁移 v18、查询、实体字段、数据包、镜像重建

- [ ] 提交:`feat(debt): F77(2/10) 存储 — settlement_txn_id 列、迁移 v18、按结清交易查债务、实体字段、数据包与镜像重建`

**Files**:Modify `lib/core/localdb/tables/debt_tables.dart`(L26 之后加一列);Modify `lib/core/localdb/app_database.dart`(L150 `schemaVersion`;L309 之后加一段);重新生成 `lib/core/localdb/app_database.g.dart`;Modify `lib/core/localdb/daos/debt_dao.dart`(L17 之后加一个查询);Modify `lib/debt/domain/entities/debt_entity.dart`(构造参数 L27 旁、字段 L77 旁、`props` L151 旁);Modify `lib/debt/data/debt_local_ds.dart`(`_toEntity`,L1332 旁一行);Modify `lib/core/localdb/envelope_codec.dart`(L125 旁)、`lib/core/localdb/envelope_row_codec.dart`(L134 旁);Modify `lib/binding/data/mirror_mappers.dart`(L102–107 签名、L140–142)、`lib/binding/data/bound_mirror.dart`(L184–185)。Test:Create `test/core/localdb/schema_v18_migration_test.dart`;Modify `test/core/localdb/envelope_codec_test.dart`(`debtRowToEnvelope` 组)、`test/binding/data/debt_card_limit_flag_sync_test.dart`(`BoundMirror` 组)、`test/debt/data/debt_early_settlement_test.dart`(文件新建:夹具按任务 4 的写法先搭好,本任务只放读回那一条)。

**Interfaces** — Produces:

```dart
// debts 表:结清交易 id;空 = 没有做过提前结清。本机私有列,不在协议里;备份数据包有值才带键,镜像重建回填。
TextColumn get settlementTxnId => text().nullable()();
// DebtDao
Future<Debt?> getDebtBySettlementTxnId(String txnId);
// Debt 实体:构造参数 String? settlementTransactionId(缺省空),加进 props
// 数据包导出:标记非空才写键 'SettlementTxnId'(字符串);导入:有键写值,没键不设这一列
db.DebtsCompanion mirrorDebtToRow(Debt d, {bool? countsTowardCardLimit, int? billingDay, int? flatFeeCents, InterestRule? interestRule, String? settlementTxnId});
```

- 迁移:`schemaVersion` 18;`if (from < 18) { await _addColumnIfAbsent(debts, debts.settlementTxnId); }`。存量行为空,不回填。
- `_refreshDebts` 传 `settlementTxnId: local?.settlementTxnId`(本机没有的行是空)。
- 重新生成后的数据类多了可空字段,既有构造点不用改。

**Tests**

```dart
// schema_v18_migration_test.dart(机制照 schema_v17_migration_test:当前结构建库并写入数据 → ALTER TABLE debts DROP COLUMN settlement_txn_id → 回拨 user_version 17 → 重开)
test('v17→v18 迁移:debts 多出 settlement_txn_id 列,存量行是空,期表零丢失', () {});
test('迁移幂等:重复启动无副作用', () {});
// envelope_codec_test.dart
test('债务行数据包:有结清交易 id 才带 SettlementTxnId,往返保留;导入有键写值、没键不设这一列', () {
  // final row = db.Debt(settlementTxnId: 't1', …);final back = debtRowFromEnvelope(debtRowToEnvelope(row, []));
  // expect(debtRowToEnvelope(row, [])['SettlementTxnId'], 't1');expect(back.settlementTxnId.value, 't1')
  // expect(debtRowToEnvelope(row.copyWith(settlementTxnId: null), []).containsKey('SettlementTxnId'), isFalse)
  // debtRowFromEnvelope({… 同一组键,去掉 SettlementTxnId}).settlementTxnId.present == false
});
// debt_card_limit_flag_sync_test.dart
test('重建行保留本机的结清交易 id;服务端新行是空', () {});
// debt_early_settlement_test.dart
test('列里有值的行,读出来 debt.settlementTransactionId 就是它', () {});   // 经 debtDao 写 settlement_txn_id 后 debts.get
```

## Task 3 — 回看端口:删除交易时撤销结清

- [ ] 提交:`feat(transaction,debt): F77(3/10) 回看端口 — 删除交易的回看与结清关联查询,挂进删除事务`

**Files**:Create `lib/transaction/domain/repositories/transaction_removal_listener.dart`;Create `lib/debt/data/settlement_revoker.dart`;Modify `lib/transaction/data/transaction_local_ds.dart`(构造 L28–33;`delete` L368 之后)。Test:Create `test/transaction/data/transaction_removal_listener_test.dart`(夹具:内存库;账户经 `accountDao.insertAccount` 种两行;债务行与期次行经 `debtDao` 直接写——`settlement_txn_id = 'txn-settle'`,期次两行已还并挂 `'txn-settle'`、一行已还挂 `'txn-other'`、一行未还;两笔交易经 `TransactionLocalDataSource.recordTransaction` 记,各动两个账户的余额)。

**Interfaces** — Produces(任务 5、6 使用):

```dart
/// 在删除交易的那个数据库事务里调用;抛异常等于整次删除回滚;不是结清交易时立刻返回。
abstract interface class TransactionRemovalListener {
  Future<void> onTransactionRemoved(String transactionId, {required bool markPending});
}
class SettlementLink { final String debtId; final String debtName; final bool isReceivable; final int settledPeriodCount; const SettlementLink({required this.debtId, required this.debtName, required this.isReceivable, required this.settledPeriodCount}); }
abstract interface class SettlementTransactionLookup { Future<SettlementLink?> settlementLinkFor(String transactionId); }
// TransactionLocalDataSource
TransactionLocalDataSource(this._database, this._balances, {Uuid? uuid, TransactionRemovalListener? removalListener});
```

- `debt/data/settlement_revoker.dart` 两个实现类,都只持有 `AppDatabase`,分别标 `@LazySingleton(as: TransactionRemovalListener)` 和 `@LazySingleton(as: SettlementTransactionLookup)`:`SettlementRemovalListener implements TransactionRemovalListener`、`SettlementLinkLookup implements SettlementTransactionLookup`。
- 回看的实现(design L3):`getDebtBySettlementTxnId` 查不到就返回;查到后把这笔债务下挂在该交易上的期次改成未还、已还金额 0、交易关联空,把债务行的标记清空,`markPending` 为真时把债务行标成待同步(`SyncState.pending`,与 `repayBill` 同一写法)。
- 查询的实现:同一句查询,有则数出挂在该交易上的期次,返回 `SettlementLink`;`isReceivable` 取债务行的类型。
- `delete`:在 `deleteTransactionById` 之后加一句 `await _removalListener?.onTransactionRemoved(id, markPending: writeTombstone);`。`update` 不调端口(规格 FR-11)。

**Tests**

```dart
test('删除结清交易:挂在上面的期次退回未还,标记清空,交易没了,两个账户的余额复原', () {
  // 结清前的余额先记下来;await txns.delete('txn-settle') 之后:
  // 两行 paid == false、paid_cents == 0、transaction_id == null;挂 'txn-other' 的那行与未还那行逐字段不变
  // 债务行 settlement_txn_id == null;transactionDao.getTransactionById('txn-settle') == null;两个账户余额 == 结清前
});
test('登录离线删除:期次退回,债务行标成待同步,写墓碑', () {});   // delete('txn-settle', writeTombstone: true) → 债务行 sync_state 是 pending;墓碑表有这一笔
test('删除的不是结清交易:期次和标记都不动', () {});   // delete('txn-other') → 全部期次逐字段不变;settlement_txn_id 仍是 'txn-settle'
test('回看的实现抛错:整次删除回滚', () {});   // 传一个抛 StateError 的假端口;delete 抛出后交易仍在,期次和余额都是删之前的样子
test('结清关联查询:是结清交易返回债务、名称、方向、期数;不是返回空', () {});   // ('d1', '银行', false, 2);'txn-other' → null;'nope' → null
```

## Task 4 — 债务数据层:结清事务、结清估算、导入银行计划的拒绝

- [ ] 提交:`feat(debt): F77(4/10) 数据层 — 结清事务、结清估算、导入银行计划拒绝已结清的贷款`

**Files**:Modify `lib/debt/data/debt_local_ds.dart`(`importBankSchedule` L1007 之后加一句拒绝;`repayBill` L1131 之后加两个方法)。Test:Modify `test/debt/data/debt_early_settlement_test.dart`(加四组;账户夹具照 `test/debt/data/debt_repayment_day_test.dart` 的 `seedAccount`,多一个余额参数,固定 id:`acc-cash` 储蓄卡 3048376、`acc-lent` 应收账款 0、`acc-loan` 贷款户 0)。

**Interfaces** — Consumes:任务 1 全部;任务 2 的列。Produces(任务 5 使用):

```dart
Future<EarlySettlementEstimate> estimateSettlement({required String debtId, required DateTime settlementDate, DateTime? now});
Future<String> settleDebt({required String debtId, required DateTime settlementDate, required String counterAccountId,
    required int interestCents, bool markPending = false, DateTime? now});   // 返回结清交易的 id;now 缺省取当前时间
```

- `estimateSettlement`:读债务行(不存在照 `_require` 抛)和期表,调任务 1 的估算;今天 = `now` 的年月日;`annualRatePercent: row.interestRate * 100`。
- 拒绝分两类:输入的问题(结清日不合法、利息为负)抛 `ValidationFailure`,界面显示时带「输入有误：」;状态的问题(已经结清过、分类不支持、已结清后导入银行计划)抛 `ServerFailure`,与现有「该期次已还款」同一做法。
- `settleDebt` 在一个数据库事务里(design L5):
  1. 读债务行。有结清标记 → `ServerFailure('这笔贷款已经提前结清')`;分类是 `DebtSubtypes.creditCard` 或 `DebtSubtypes.cardLoan` → `ServerFailure('信用卡分期和卡贷不支持提前结清')`。
  2. 调估算;被拒绝就 `ValidationFailure(拒绝文案)`。
  3. `interestCents < 0` → `ValidationFailure('利息不能是负数')`。
  4. 记一笔交易:日期是结清日的 UTC 零点,说明是 `'提前结清 ' + row.counterparty`,待同步标记照传。借入的分录(design ADR-5)——借贷款账户(剩余本金);毛息 = 结清利息 + 已到期期次的优惠合计,大于 0 时借「贷款利息」(毛息);贷还款账户(结清金额全额);优惠合计大于 0 时贷「贷款利息优惠」。借出的分录——借收款账户(结清金额)/ 贷借出款账户(结清金额)。
  5. 摊利息,把未还期次逐个置为已还、已还金额记实还、挂上这笔交易。
  6. 债务行写下结清交易 id;`markPending` 为真时把债务行标成待同步。
- `importBankSchedule`:读完债务行之后,有结清标记 → `ServerFailure('已结清的贷款不能再导入银行计划')`。

**Tests**(`test/debt/data/debt_early_settlement_test.dart`)

```dart
// Future<Debt> makeLoan({DebtType type = DebtType.borrowedIn, double interestRate = 0.144, int principalCents = 1000000,
//     int billingDay = 10, int interval = 1, int termPeriods = 0, DateTime? start, DateTime? due, String counterparty = '微粒贷',
//     String sourceAccountId = 'acc-cash'}) => debts.create(
//     accountId: type == DebtType.borrowedIn ? 'acc-loan' : 'acc-lent', counterparty: counterparty, interestRate: interestRate,
//     amortizationIndex: 0, startDate: start ?? DateTime.utc(2026, 12, 5), dueDate: due ?? DateTime.utc(2028, 12, 10),
//     totalPrincipalCents: principalCents, type: type, subtype: type == DebtType.borrowedOut ? ReceivableSubtypes.business : '',
//     billingDay: billingDay, interval: interval, termPeriods: termPeriods, interestRule: InterestRule.daily, sourceAccountId: sourceAccountId);
// txns = TransactionLocalDataSource(database, BalanceLocalUpdater(database));debts = DebtLocalDataSource(database, txns)。
// 微粒贷夹具:建贷(从储蓄卡转出 1000000)→ 还第 1 期(48376)→ 储蓄卡 2000000、贷款户 965624。
// Future<Debt> payFirst(Debt d) async { final e = (await debts.get(d.id)).schedule.first; await debts.recordPayment(debtId: d.id, scheduleEntryId: e.id, fromAccountId: 'acc-cash'); return d; }
// Future<int> balance(String id) async => (await database.accountDao.getAccountById(id))!.currentBalanceCents;
// Future<int> balanceByName(String name) async => (await database.accountDao.getAllAccounts()).firstWhere((a) => a.name == name).currentBalanceCents;
group('结清事务(FR-5、FR-7、FR-8、NFR-3)', () {
  test('微粒贷第 1 期已还,2027-02-05 以默认利息结清:交易、两个账户、利息支出', () async {
    final loan = await payFirst(await makeLoan());
    final txnId = await debts.settleDebt(debtId: loan.id, settlementDate: DateTime.utc(2027, 2, 5), counterAccountId: 'acc-cash',
        interestCents: 10042, now: DateTime(2027, 2, 5));
    expect(await balance('acc-cash'), 1024334);
    expect(await balance('acc-loan'), 0);
    expect(await balanceByName('贷款利息'), 24042);   // 「贷款利息」费用户:140.00 + 100.42
    final txn = await txns.getById(txnId);
    expect((txn.description, txn.transactionDate), ('提前结清 微粒贷', DateTime.utc(2027, 2, 5)));
    expect(txn.totalDebitCents, 975666);
  });
  test('未还的 23 期全部转为已还,已还金额记实还,挂的是这笔交易;标记指向它', () {
    // 重读详情:schedule 里 paid 的 24 期;第 2 期 paidCents == 46444、transactionId == txnId;第 3 期 == 37969
    // 各期 paidCents 之和 == 1024042(FR-7);detail.debt.settlementTransactionId == txnId;remainingPrincipalCents == 0;unpaidInterestCents == 0
  });
  test('结清之后不再进入还款提醒(FR-7)', () {});   // makeLoan(counterparty: '提醒用借款', interestRate: 0, billingDay: 0, start: DateTime.utc(2026, 1, 5),
  //   due: DateTime.utc(2027, 1, 5)):期次都在过去,DriftDueSource(database).unpaidDueCandidates() 里有它的期次;
  //   settleDebt(settlementDate: DateTime.utc(2026, 12, 10), now: DateTime(2026, 12, 10), …) 之后,它的期次一条都没有
  test('结清之后待还和未付利息是 0(FR-8)', () {});   // (await debts.get(loan.id)).debt 的 unpaidInterestCents == 0;remainingPrincipalCents == 0
  test('结清再撤销:两个账户的余额和全部期次与结清前逐位相同(NFR-3)', () {
    // 结清前记下 (id, 日期, paid, paidCents, transactionId) 列表和两个余额 → settleDebt
    // → 另建一个带回看实现的交易数据源(removalListener: SettlementRemovalListener(database))删除这笔交易 → 逐项相同
  });
  test('修改结清交易的金额:只改交易,期次和少付利息都不变(FR-11)', () {});   // 经 txns.update 把利息腿与还款腿各减 500:交易金额变了;
  //   24 期仍全部已还、paidCents 不变;贷款仍是已结清;savedInterestCents(…) == 136993
});
group('分录(ADR-5)', () {
  test('第 1 期逾期未还、2027-01-25 结清:默认利息 197.94,贷款户归零', () {});   // 不还第 1 期:储蓄卡 2048376 − 1019794 == 1028582;贷款户 0;利息支出 19794
  test('已到期期次带优惠:借贷两边相等,还款账户减少的是结清金额全额', () {
    // 经 debtDao 把第 1 期的 discount_cents 改成 1000;2027-01-25 结清、利息 18794
    // 分录四条:贷款户 借 1000000;贷款利息 借 19794;储蓄卡 贷 1018794;贷款利息优惠 贷 1000
    // 储蓄卡余额 == 2048376 − 1018794;优惠账户余额 == 1000
  });
  test('年利率 0:只有本金两腿;手改利息 500 时多出利息腿', () {});   // makeLoan(interestRate: 0):默认利息 0 → 分录两条;interestCents: 500 → 三条,利息支出 500
  test('借出款结清:收款账户增加结清金额,借出款账户归零,本金和利息合记(FR-6)', () async {
    // 另种收款卡 acc-recv(资产,余额 10500000);makeLoan(type: DebtType.borrowedOut, interestRate: 0.05, principalCents: 10000000,
    //   termPeriods: 2, interval: 6, start: DateTime.utc(2026, 8, 21), due: DateTime.utc(2027, 8, 21), billingDay: 0, sourceAccountId: 'acc-recv')
    // 结清前:acc-recv 500000、acc-lent 10000000。2027-01-10 结清、利息 195833、counterAccountId 是 acc-recv:
    expect(await balance('acc-recv'), 10695833);
    expect(await balance('acc-lent'), 0);
    // 交易两条分录,合计 10195833
  });
});
group('估算读(FR-2、FR-4)', () {
  test('数据层的估算与规格数字相同;年利率从小数换成百分数', () {});   // 第 1 期已还、2027-02-05 → 10042 / 975666;未还期次 23 期
  test('期表与 F76 落库的那份相同', () {});   // makeLoan():前两期 (34376, 14000, 48376)、(36402, 11974, 48376)
});
group('各项拒绝', () {
  test('已经结清过 → 拒绝', () {});   // 结清后再 settleDebt:throwsA(isA<ServerFailure>()),(e as ServerFailure).message == '这笔贷款已经提前结清'
  test('信用卡分期、卡贷 → 拒绝', () {});   // 两种分类各一次;库里没有多出交易
  test('结清日不合法、利息为负 → 拒绝,库里没有任何改动', () {});   // 2027-02-06(今天 2027-02-05)→ '结清日不能晚于今天(2月5日)';interestCents: -1 → '利息不能是负数';期次、余额、标记都不变
  test('登录离线结清:债务行和交易都是待同步', () {});   // markPending: true → 债务行 sync_state 是 pending;交易的 sync_state 是 pending
});
group('结清之后不能再做的操作(FR-14)', () {
  test('记一笔、标记已还、改期都被拒', () {});   // 对原第 2 期各调一次:recordPayment、markEntryPaid、setPaymentDate 都抛出;期次不变
  test('导入银行计划被拒,没有任何期次被改动', () {});   // throwsA ServerFailure,message == '已结清的贷款不能再导入银行计划'
  test('编辑名称成功,期表不变', () {});   // update(counterparty: '新名称', …) 成功;期次各行的 id、日期、金额、paid、paidCents、transactionId 不变
  test('删除贷款成功,不产生清账分录', () {});   // 交易里没有说明以「删除清账」开头的
});
```

## Task 5 — 仓库、路由、依赖注入

- [ ] 提交:`feat(debt,transaction): F77(5/10) 仓库与接线 — 结清的路由、在线删除结清交易的拒绝、依赖注入手工补丁`

**Files**:Modify `lib/debt/domain/repositories/debt_repository.dart`(L120 之后加两个方法)、`lib/debt/data/debt_repository_impl.dart`(L360 之后);Modify `lib/transaction/data/transaction_repository_impl.dart`(构造 L22;`delete` L76–79);Modify `lib/core/di/injection.config.dart`(import 段 L63、L105 之后;注册段 L163 之后;`TransactionLocalDataSource` L224–229;`TransactionRepositoryImpl` L437–444);Create `lib/core/session_mode/online_mode.dart`(一个函数)。Test:Modify `test/debt/data/offline_routing_test.dart`、`test/transaction/data/transaction_repository_impl_test.dart`、`test/assistant/data/write_executor_impl_test.dart`。

**Interfaces** — Consumes:任务 3 的两个端口与实现类;任务 4 的两个方法。Produces(任务 7、8、9 使用):

```dart
// DebtRepository
Future<Either<Failure, EarlySettlementEstimate>> estimateSettlement({required String debtId, required DateTime settlementDate, DateTime? now});
Future<Either<Failure, String>> settleDebt({required String debtId, required DateTime settlementDate, required String counterAccountId, required int interestCents});
// TransactionRepositoryImpl:第 5 个位置参数(可空,缺省空),与第 4 个 [mirror] 同一种写法
TransactionRepositoryImpl(this._remote, this._local, this._tracker, [this._mirror, this.settlementLookup]);
// lib/core/session_mode/online_mode.dart
bool isBoundOnline();   // 登录账号且在线(写操作走服务端);没注册会话模式判定器时(测试环境)按否处理
```

- 「结清估算」恒读本机(与 `recentDescriptions` 同一做法,不路由);「提前结清」经 `_routedWrite`,远端分支直接 `throw const ServerFailure('远端模式暂不支持提前结清')`(与导入银行计划同一写法)。
- `TransactionRepositoryImpl.delete`:开头加一句——路由是 `boundRemote` 且 `settlementLookup` 非空时先查;是结清交易 → 返回 `Left(const ServerFailure('登录在线模式下暂不支持撤销提前结清'))`,不碰远端也不碰本机。
- `isBoundOnline()`:`GetIt.instance.isRegistered<SessionModeTracker>() && GetIt.instance<SessionModeTracker>().resolveDataRoute() == DataRoute.boundRemote`(与 `debt_form_page.dart` L411–414 的 `_localFieldLocked` 同一条件,四处共用)。
- 注入手工补丁(照 F49 `AccountCloser` 的写法,带一行注释写明「手工补齐,下次再生时由注解产出等价绑定」):两条 import(两个新文件,别名取文件里没用过的编号);两条 `gh.lazySingleton<…>`,分别注册 `SettlementRemovalListener` 和 `SettlementLinkLookup`,实参都是 `gh<_i581.AppDatabase>()`;`TransactionLocalDataSource(` 里加 `removalListener: gh<…TransactionRemovalListener>()`;`TransactionRepositoryImpl(` 里加第 5 个实参 `gh<…SettlementTransactionLookup>()`。
- design 边界情形表里「在线删除时服务端不可达、自动降级到本机 → 撤销生效」一行与 ADR-7 的裁定对不上:路由判定为在线时仓库先拒绝,走不到降级那一步;判定为离线时本来就走本机。按 ADR-7 实现,执行时记一条裁定。
- 核对手工补丁的办法(顺序不能乱):①把手改好的 `injection.config.dart` 复制一份到仓库之外;②跑构建命令,它会用生成结果覆盖手改版本;③拿生成结果与那份副本比——本票这四处必须逐字包含在生成结果里,多出来的只能是不相干的 R22 注册;④用副本覆盖回去;`git checkout -- lib/core/localdb/app_database.g.dart lib/core/localdb/daos/` 还原换行符假差异;`git status` 里只剩任务 5 的文件。

**Tests**

```dart
// offline_routing_test.dart(债务):夹具照该文件;另种一个储蓄卡账户(余额 5000000),建一笔微粒贷形状的贷款(年利率 0.144、还款日 10、按日计息、
//   sourceAccountId 是储蓄卡);结清日 2027-02-05、利息 24042(第 1 期已到期的 140.00 + 尾段 100.42)
test('游客结清 → 本机写,零远端调用,债务行是已同步', () {});
test('登录离线结清 → 本机写,债务行待同步', () {});   // tracker..isGuest = false..online = false
test('登录在线结清 → 失败「远端模式暂不支持提前结清」,零远端调用,库里没有结清', () {});   // tracker..isGuest = false..online = true
test('结清估算三种路由下都读本机', () {});   // 三次都 Right,默认利息 24042
// transaction_repository_impl_test.dart(夹具照该文件;本机的删除数据源带上真的回看实现)
test('登录在线删除结清交易 → 失败「登录在线模式下暂不支持撤销提前结清」,交易和期次都没动', () {});
test('游客、登录离线删除结清交易 → 撤销生效', () {});
test('登录在线删除普通交易 → 照旧走远端', () {});   // 既有行为的钉子:远端的 delete 被调一次
// write_executor_impl_test.dart(夹具照该文件;仓库换成真的 TransactionRepositoryImpl + 内存库)
test('AI 助手删除结清交易:本机 → 已执行,期次退回未还', () {});   // WriteExecuted
test('AI 助手删除结清交易:登录在线 → WriteFailed(\'ServerFailure\'),交易还在', () {});
```

## Task 6 — design_kit:悬浮簇的禁用原因

- [ ] 提交:`feat(design_kit): F77(6/10) 悬浮簇 — 禁用的钮可以在左边常显一句原因`

**Files**:Modify `yucai/packages/design_kit/lib/src/floating_action_dock.dart`(`DockAction` L6–18;`_tierButton` L100–117)。Test:Modify `test/design_kit/floating_action_dock_test.dart`。

**Interfaces** — Produces(任务 7、9 使用):

```dart
class DockAction {
  const DockAction({required this.icon, required this.tooltip, this.onTap, this.disabledReason, this.disabledReasonColor});
  final String? disabledReason;     // 非空且 onTap 为空时,常显在圆钮左边
  final Color? disabledReasonColor; // 原因句的颜色,宿主传入
}
```

- 只在 `onTap == null` 且 `disabledReason != null` 时渲染:那一行变成「原因句 + 8 的间距 + 圆钮」,原因句小字(12)、右对齐、可折行,整行最宽 280;圆钮落在 52 宽的槽位居中,与其他钮的中轴对齐。颜色取 `disabledReasonColor`,没传取 `tokens.muted`。
- 不传原因时,结构与现在逐字相同(禁用的主钮照旧没有原因句)。原因句只是显示,不进焦点顺序。

**Tests**

```dart
testWidgets('禁用且有原因:圆钮左边显示原因句,颜色是传入的', () {});   // find.text('登录在线模式下暂不支持提前结清') 一处
testWidgets('可点的钮带了原因也不显示;禁用但没原因时与现在相同', () {});   // 不出现文字;树里没有多出来的 Row
testWidgets('原因句进不了焦点顺序', () {});   // 连按 Tab,焦点不落在原因句上
```

## Task 7 — 状态层与三个删除入口的确认

- [ ] 提交:`feat(transaction,debt): F77(7/10) 状态层与删除确认 — 结清事件、结清关联、三个删除入口的确认文案`

**Files**:Modify `lib/debt/presentation/bloc/debt_event.dart`(L288 之后)、`lib/debt/presentation/bloc/debt_bloc.dart`(L36 旁注册;L185 之后加处理函数);Modify `lib/transaction/presentation/bloc/transaction_state.dart`(L125–139)、`lib/transaction/presentation/bloc/transaction_bloc.dart`(构造 L28;`_onLoadDetail` L399–400);Modify `lib/app/router.dart`(L340–342 详情页那条路由的 `create`);Create `lib/transaction/presentation/widgets/settlement_delete_confirm.dart`;Modify `lib/transaction/presentation/pages/transaction_detail_page.dart`(L196–212 传参;`_dock` L263–266;`_confirmDelete` L277–302;`_DetailContent` 构造 L371–388、快捷项 L573–578、`_delete` L795–817)、`lib/transaction/presentation/pages/transactions_page.dart`(`_TxTableRow` L1098 起、`_delete` L1127–1157、菜单项 L1172–1193)。Test:Modify `test/debt/presentation/bloc/debt_bloc_test.dart`、`test/transaction/presentation/bloc/transaction_bloc_test.dart`、`test/transaction/presentation/pages/transaction_detail_page_test.dart`、`test/transaction/presentation/pages/transactions_page_test.dart`(各加一组 `F77 删除结清交易`)。

**Interfaces** — Consumes:任务 3 的 `SettlementLink`、`SettlementTransactionLookup`;任务 5 的 `isBoundOnline`;任务 6 的 `disabledReason`。Produces(任务 9 使用):

```dart
// debt_event.dart
class EarlySettlementRequested extends DebtEvent { const EarlySettlementRequested({required this.debtId, required this.settlementDate, required this.counterAccountId, required this.interestCents}); }
// DebtBloc:处理办法与「记一笔」相同——失败发一条错误,成功重新加载详情
// TransactionBloc:TransactionBloc(this._txnRepo, {SettlementTransactionLookup? settlementLookup});依赖为空就不查
// TransactionDetailLoaded:多一个可空字段 settlementLink,进 props
// lib/transaction/presentation/widgets/settlement_delete_confirm.dart
const String kSettlementDeleteOnlineNote = '登录在线模式下暂不支持撤销提前结清';
SettlementTransactionLookup? settlementLookupOrNull();   // 没注册时返回空
Future<bool> confirmDeleteTransaction(BuildContext context, {required String description, SettlementLink? link});   // 真 = 用户确认删除
```

- `confirmDeleteTransaction`:「结清关联」为空 → 标题、正文、按钮与现在的确认框逐字相同(标题「删除交易」,正文「删除「…」将生成一条冲销分录，撤销该笔借贷记录。此操作不可撤销。」,按钮「取消」「删除」),两个页面原来各自的确认框都改成调它。非空 → 标题「删除结清交易」,按钮「取消」「删除并撤销结清」,正文借入是 `这是「{名称}」的结清交易。删除后,{N} 期会退回未还,还款账户和贷款账户的余额回到结清之前。`,借出是 `这是「{名称}」的结清交易。删除后,{N} 期会退回未收,收款账户和借出款账户的余额回到结清之前。`
- 路由里详情页那条(`:id`)的 `create` 加 `settlementLookup: getIt.isRegistered<SettlementTransactionLookup>() ? getIt<SettlementTransactionLookup>() : null`。
- 交易详情页有两个删除钮:悬浮簇淡显的「删除交易」和内容卡里的快捷项「删除交易」(L573)。两处都改成先调 `confirmDeleteTransaction`;登录在线且「结清关联」非空时都不能点、都写原因——悬浮簇那枚用任务 6 的禁用原因,快捷项`onTap` 传空、副标题换成 `kSettlementDeleteOnlineNote`、外面套 `Opacity(0.55)`。
- 交易列表页:`_TxTableRow` 改成有状态的。路由是 `boundRemote` 时,初始化后经 `settlementLookupOrNull()` 查一次这笔交易的结清关联,存进状态(本机模式不多查);查到之后「删除」菜单项置灰,并在它后面加一项不可点的说明行,文字是 `kSettlementDeleteOnlineNote`。点「删除」时(`_delete`)先取结清关联(初始化查到的那份,没有就现查一次),再调 `confirmDeleteTransaction`;确认之后的删除、提示、回拉列表照旧。

**Tests**

```dart
// debt_bloc_test.dart
test('EarlySettlementRequested 原样传给仓库;成功后重新加载详情,失败发一条错误', () {});
// transaction_bloc_test.dart
test('加载交易详情时经查询端口取结清关联,放进状态;依赖为空时字段是空、不查询', () {});
// transaction_detail_page_test.dart(夹具照该文件;bloc 构造时传入假的查询端口)
testWidgets('结清交易:悬浮簇与快捷项的确认框都是「删除结清交易」,按钮是「删除并撤销结清」', () {});
testWidgets('结清交易、登录在线:两处删除钮都不能点,写明「登录在线模式下暂不支持撤销提前结清」', () {});
testWidgets('不是结清交易:确认框与现在逐字相同', () {});   // 标题「删除交易」,正文含「此操作不可撤销」
// transactions_page_test.dart(夹具照该文件)
testWidgets('右键删除结清交易:确认框标题「删除结清交易」,确认后走仓库删除', () {});
testWidgets('结清交易、登录在线:「删除」项置灰,后面一行写明原因', () {});
testWidgets('普通交易:右键菜单与确认框与现在逐字相同', () {});
```

## Task 8 — 结清对话框

- [ ] 提交:`feat(debt): F77(8/10) 结清对话框 — 单栏三段、默认利息与拆解、手改、三类不能确认`

**Files**:Create `lib/debt/presentation/widgets/early_settlement_dialog.dart`;Modify `lib/debt/presentation/widgets/interest_rule_field.dart`(L52–65:把日息的换算和写法抽成一个公开函数,`interestRateHint` 改调它,行为不变);Modify `lib/core/widgets/debt_view_semantics.dart`(字段 L256 旁;两个常量里各加对应的值)。Test:Create `test/debt/presentation/widgets/early_settlement_dialog_test.dart`;Modify `test/debt/presentation/widgets/interest_rule_field_test.dart`(加一条)。

**Interfaces** — Consumes:任务 1 的 `estimateEarlySettlement`。Produces(任务 9 使用):

```dart
// interest_rule_field.dart
String formatDailyRatePercent(double annualRatePercent);   // 年利率 ÷ 360,至多 4 位小数、去掉末尾的 0:14.4 → '0.04',3.6 → '0.01',5 → '0.0139'
// early_settlement_dialog.dart
class EarlySettlementDialog extends StatefulWidget {
  const EarlySettlementDialog({super.key, required this.debt, required this.schedule, required this.accounts, required this.preferred,
      required this.sem, required this.today, required this.onSubmit});
  final Debt debt; final List<PaymentEntry> schedule; final List<Account> accounts; final String preferred;
  final DebtViewSemantics sem; final DateTime today;
  final void Function({required DateTime settlementDate, required String counterAccountId, required int interestCents}) onSubmit;
}
```

- 语义对象加六个文案键,借入 / 借出两份值:`settleAccountLabel`(还款账户 / 收款账户)、`settleRemainingLabel`(剩余本金 / 剩余应收)、`settleAccountRequired`(请选择还款账户 / 请选择收款账户)、`settleDoneWord`(已还 / 已收)、`settleSavedPrefix`(比原计划少付 / 比原计划少收)、`settleEstimateBasis`(以银行实际扣款为准 / 以对方实际支付的为准)。
- 单栏对话框(`AlertDialog`,520 宽),自上而下(design L11):
  1. 标题「提前结清」,副行 `{对方名称} · 剩余 {N} 期`。
  2. 「结清日 *」:日期框,默认今天;可选范围上限是今天,下限是有已还期次时取最后一个已还期次的还款日本身、否则取起息日(ADR-3)。「{settleAccountLabel} *」:下拉,默认不选(借出款配置过收款账户且它在列表里时默认选它);下拉项与 `DebtRecordDialog` 同一写法「{名称}（余额 {金额}）」;选中后框下小字「余额 {金额}」。
  3. 只读行「{settleRemainingLabel} {金额}」;「结清利息 *」金额框;框下小字是估算的拆解——没有已到期的期次时 `估算:尾段 {尾段本金} × {日息}% × {天数} 天 = {尾段利息}`,有已到期的期次时 `估算:已到期 {N} 期的利息 {已到期利息} + 尾段 {尾段本金} × {日息}% × {天数} 天 = {尾段利息}`(尾段本金是 0 时省掉「+ 尾段」那一段);两种后面都跟 `(算到结清日的前一天)。{settleEstimateBasis},可以改。`。拆解里的金额不带货币符号。
  4. 浅底的金额块:「结清金额」、大字 `{金额}`(全对话框最大的字)、` = {settleRemainingLabel} + 结清利息`。
  5. 说明句 `确认后:剩余 {N} 期全部转为{settleDoneWord},记一笔「提前结清 {对方名称}」。记错了,删除那笔交易就能撤销。`
  6. 按钮「取消」「确认结清」。
- 规则:改结清日就重新估算(`annualRatePercent: debt.interestRate * 100`);利息框没被手改过就换成新的默认值,手改过就保留手改的值,小字换成 `按结清日估算 {默认利息} · 已手改`。不能确认的三种情形,原因写在字段下面、确认钮禁用:结清日不合法(估算的拒绝文案,日期框红描边)、利息是负数(`利息不能是负数`)、没选账户(`settleAccountRequired`)。利息框空着按 0 处理。
- 「今天」是必填参数:任务 9 的两个页面传 `DateTime.now()`,测试传固定日期。起息日晚于今天时(今天刚建的贷款),给日期控件的范围是下限不超过上限(下限按今天取),估算照常拒绝。

**Tests**

```dart
// interest_rule_field_test.dart
test('formatDailyRatePercent', () { expect(formatDailyRatePercent(14.4), '0.04'); expect(formatDailyRatePercent(3.6), '0.01'); expect(formatDailyRatePercent(5), '0.0139'); });
// early_settlement_dialog_test.dart(微粒贷夹具同任务 1:第 1 期已还;today 2027-02-05;两个资产账户,储蓄卡余额 2000000)
testWidgets('默认:结清日是今天,利息 100.42,结清金额 9,756.66,拆解小字', () {
  // find.text('提前结清') ;find.text('微粒贷 · 剩余 23 期');利息框文字 '100.42';find.textContaining('9,756.66')
  // find.text('估算:尾段 9,656.24 × 0.04% × 26 天 = 100.42(算到结清日的前一天)。以银行实际扣款为准,可以改。')
});
testWidgets('把利息改成 95.00:结清金额变成 9,751.24,小字变成「已手改」', () {});
testWidgets('确认:回调收到结清日、账户、利息(分)', () {});   // onSubmit(settlementDate: 2027-02-05 的 UTC 零点, counterAccountId: 'acc-cash', interestCents: 10042)
testWidgets('没选账户:不能确认,字段下写「请选择还款账户」', () {});
testWidgets('利息填了负数:不能确认,写「利息不能是负数」', () {});
testWidgets('结清日早于最后一个已还期次的还款日:不能确认,写「结清日不能早于最后一个已还期次的还款日(1月10日)」', () {});
testWidgets('有已到期的期次:利息分两段显示', () {});   // 第 1 期未还、today 2027-01-25 → '估算:已到期 1 期的利息 140.00 + 尾段 9,656.24 × 0.04% × 15 天 = 57.94(…)'
testWidgets('手改过利息再改结清日:保留手改的值', () {});
testWidgets('今天刚建的贷款:没有可选的日子,写「借款次日起才能结清」,不能确认;点日期框不出异常', () {});   // 起始日就是今天
testWidgets('借出款:用词换成收款侧,收款账户默认选中', () {});
```

## Task 9 — 两个详情页:入口、提交、结清后的显示

- [ ] 提交:`feat(debt): F77(9/10) 详情页 — 「提前结清」圆钮、提交、结清后的实还显示与少付利息`

**Files**:Modify `lib/debt/presentation/pages/debt_detail_page.dart`(状态 L63 旁;监听 L164–193;`_dock` L264–280;`_openRecordPayment` L647 之后加打开结清对话框的函数)、`lib/debt/presentation/pages/receivable_detail_page.dart`(L52 旁;L152–173;`_dock` L242–251;L391 之后);Modify `lib/core/widgets/debt_detail_widgets.dart`(`buildDebtDetailStats` L488–566;`DebtStatCardData` L568–581;`_StatCard` L639–645;`_scheduleRow` L1159–1165;`_scheduleCard` L1240–1256;`_statusBadge` L1333–1341)。Test:Modify `test/debt/presentation/pages/debt_detail_page_test.dart`、`test/debt/presentation/pages/receivable_detail_page_test.dart`;Create `test/core/widgets/debt_detail_settlement_display_test.dart`(夹具照 `debt_detail_page_test.dart` 的 `_debt` / `_entry`)。

**Interfaces** — Consumes:任务 1 的 `savedInterestCents`、`actualPaidCents`、`actualPaidInterestCents`;任务 6 的 `disabledReason`;任务 7 的 `EarlySettlementRequested`、`isBoundOnline`;任务 8 的 `EarlySettlementDialog`。Produces:`DebtStatCardData` 多一个可空字段 `subHighlight`(非空时脚注渲染成「`sub` · `subHighlight`」,后半句用 `context.yucai.accentDeep` 加粗)。

- 悬浮簇(design L10、L13):`secondary` 列表末项加一枚 `DockAction(icon: LucideIcons.badgeCheck, tooltip: '提前结清', …)`——列表是自下而上的,末项在页面上排最上,于是自上而下是 删除、提前结清、导入银行计划(仅借款)、编辑、主钮。出现条件:有未还期次,并且分类不是信用卡分期、不是卡贷;不满足时整枚不出现。登录在线(`isBoundOnline()`)时 `onTap` 传空,`disabledReason: '登录在线模式下暂不支持提前结清'`,`disabledReasonColor: context.yucai.warn`。
- 点它打开 `EarlySettlementDialog`(传 `debt`、`schedule`、页面的 `_accounts`、`preferred`、`_sem`、`today: DateTime.now()`)。确认后关对话框,置新的提交标记 `_settlePending`,发 `EarlySettlementRequested`。监听里:`_settlePending` 且 `DebtDetailLoaded` → 清标记、`_loadAccounts()`、通知其他页面刷新、提示 `已结清。记错了,删除那笔结清交易就能撤销。`;`DebtError` → 清标记、提示错误(提交期间再点不响应)。
- 期表(design L12、ADR-8):挂在这笔结清交易上的期次(`e.paid && e.transactionId == debt.settlementTransactionId`,标记非空),本金列照旧显示计划本金,利息列显示实还金额减本金,合计列显示实还金额(不带「·优」后缀);状态徽标后面加一枚小标签「结清」,行底色 `context.yucai.accent.withValues(alpha: 0.06)`。桌面表格和窄屏卡片两处都改。
- 统计卡:「已还合计」「累计还息」两张按实还计(任务 1的两个取法);其余三张不动。少付利息取 `savedInterestCents(schedule:, settlementTransactionId: debt.settlementTransactionId, settled: debt.remainingPrincipalCents <= 0)`,非空时「累计还息」那张卡的 `sub` 仍是 `年化 X%`、`subHighlight` 是 `{settleSavedPrefix} {金额}`。没做过提前结清的贷款,五张卡与现在逐位相同。

**Tests**

```dart
// debt_detail_page_test.dart(夹具照该文件;期表用微粒贷 24 行,第 1 期已还)
testWidgets('有未还期次:悬浮簇有「提前结清」,在「删除」下面、「导入银行计划」上面', () {});   // 按 tooltip 找四枚钮,比较纵坐标
testWidgets('信用卡分期、卡贷、期次全部还清:没有「提前结清」', () {});
testWidgets('登录在线:圆钮禁用,旁边常显「登录在线模式下暂不支持提前结清」', () {});   // GetIt 注册 SessionModeTracker()..isGuest = false..online = true
testWidgets('点开对话框、确认:发 EarlySettlementRequested;成功后提示「已结清。…」', () {});
// receivable_detail_page_test.dart
testWidgets('借出款详情页有同一枚钮;打开的对话框用收款侧的词', () {});
// debt_detail_settlement_display_test.dart
test('结清后的五张统计卡:已还合计 10,240.42,累计还息 240.42,脚注「年化 14.40% · 比原计划少付 1,369.93」', () {
  // final stats = buildDebtDetailStats(ctx, detail, 'CNY', DebtViewSemantics.debt);
  // stats[1].value == '¥10,240.42';stats[3].value == '¥240.42';stats[3].sub == '年化 14.40%';stats[3].subHighlight == '比原计划少付 1,369.93'
});
test('没做过提前结清的贷款:五张卡与现在逐位相同(没有 subHighlight)', () {});
test('期表行:结清期次显示实还并带「结清」小标签;其余行照旧', () {});
```

## Task 10 — 全链路测试与验收核对

- [ ] 提交:`test(debt): F77(10/10) 全链路测试与验收核对`

**Files**:Create `test/debt/integration/early_settlement_chain_test.dart`(夹具照 `repayment_day_chain_test.dart` 的 `Rig`、`seedAccounts`;碰数据库的步骤和 bloc 都放进 `runAsync`)。**Interfaces**:没有新签名。

**Tests**

```dart
testWidgets('微粒贷还了一期后结清,再删除结清交易(U-1、U-7)', () {
  // 真库文件、真的仓库(回看与查询用真的实现)。打开借款详情页 → 点「提前结清」→ 对话框里是 100.42 与 9,756.66 → 确认
  // → 详情页有「已结清 ✓」和「比原计划少付 1,369.93」→ 关库重开仍是已结清、结清交易还在
  // → 用真的 TransactionRepositoryImpl 删除这笔结清交易(交易详情页的确认框走的就是这个调用;确认框本身在任务 7 测)
  // → 借款详情页没有「已结清 ✓」;23 期的日期与金额与结清前逐位相同;储蓄卡 2000000、贷款户 965624
});
testWidgets('借出款提前收回(U-6)', () {});
testWidgets('本机备份往返:贷款、结清交易、各期已还金额和交易关联逐位相同(FR-13)', () {});   // 导出与导入的用法照 test/backup/data/local_snapshot_exporter_test.dart、archive_importer_test.dart
```

**验收核对**(spec 的 39 个场景逐个跑,结果由实现者报告、控制器记进台账;「跑什么」一栏是证明它的测试所在的文件):

| spec 场景 | 跑什么 | THEN 的要点 |
|---|---|---|
| FR-1 有未还期次的借款 / 借出款同样有入口 / 不出现入口的三种情形 | `debt_detail_page_test`、`receivable_detail_page_test` 的「悬浮簇」四条 | 入口在悬浮簇里;三种情形没有 |
| FR-2 默认值与手改 / 不能确认的情形 | `early_settlement_dialog_test` 前五条 | 100.42、9,756.66;95.00 → 9,751.24;负数与没选账户不能确认 |
| FR-3 第 1 期逾期未还 | `early_settlement_test`「第 1 期逾期未还」 | 计入 140.00 |
| FR-4 八个场景 | `early_settlement_test`「九组数字」一组 | 26 天 100.42;15 天 57.94;当天 0 天、前一天 34 天 136.00;19 天 76.00;21.00;2,534.72;141 天 1,958.33;0.00 |
| FR-5 微粒贷结清后的两个账户 | `debt_early_settlement_test`「微粒贷第 1 期已还…」 | 交易「提前结清 微粒贷」9,756.66;10,243.34;0.00;利息支出 +100.42 |
| FR-6 借出款结清后的两个账户 | 同上「借出款结清」 | 106,958.33;0.00 |
| FR-7 全部转为已还 / 不再提醒 / 已还金额之和 | 同上「未还的 23 期…」「不再进入还款提醒」 | 未还 0 期、显示已结清、待还 0;没有候选;10,240.42 |
| FR-8 微粒贷结清后的未付利息 | 同上「待还和未付利息是 0」 | 0 |
| FR-9 微粒贷 / 按期还完的贷款不显示 / 手改后不低于计划的不显示 | `early_settlement_test`「少付利息」两条、`debt_detail_settlement_display_test` | 1,369.93;另两种没有这一行 |
| FR-10 从交易详情页删除 / 从 AI 助手删除 / 普通还款交易不受影响 | `early_settlement_chain_test` 第一条;`write_executor_impl_test` 的「本机 → 已执行」;`transaction_removal_listener_test`「删除的不是结清交易」 | 23 期回到未还、余额复原;结果相同;那一期仍算已还 |
| FR-11 改金额 | `debt_early_settlement_test`「修改结清交易的金额」 | 只改交易 |
| FR-12 在线置灰 / 登录离线可用 | `debt_detail_page_test`「登录在线」;`offline_routing_test`「登录离线结清」;`debt_card_limit_flag_sync_test`「重建行保留…」 | 不可点并写明原因;离线结清成功、重建后仍是已结清 |
| FR-13 重启后仍在 / 本机备份往返 / 镜像重建保留 | `early_settlement_chain_test` 第一条、第三条;`debt_card_limit_flag_sync_test` | 三种情形都保留 |
| FR-14 导入银行计划 / 编辑与删除 | `debt_early_settlement_test`「结清之后不能再做的操作」四条 | 没有期次被改动;保存成功;删除成功、无清账分录 |
| FR-15 不能选的日期 / 还完一期的当天就结清 | `early_settlement_test`「结清日的合法性」 | 02-06 与早于 01-10 不接受;01-10 接受、0.00、9,656.24 |
| NFR-1 质量门核对 | 终检:全量 `flutter test`、`flutter analyze` 三级计数、`git diff main -- yucai/server` | 不多于 3 条失败;不高于 468;为空 |
| NFR-2 没有结清交易时与现在相同 | 既有测试原样通过;`transaction_removal_listener_test`「删除的不是结清交易」;`debt_detail_settlement_display_test`「没做过提前结清」 | 逐位相同 |
| NFR-3 结清再撤销 | `debt_early_settlement_test`「结清再撤销」;真库副本一次性核对 | 两个账户的余额和全部期次逐位相同 |

**真库副本一次性核对(不进仓库)**:真库副本(连同预写日志文件)由控制器在派发本任务之前拷到 `syfinance/.tmp_forensics/f77_early_settlement/realdb/`,路径写进简报;实现者只碰副本。在副本上对微粒贷、一笔融e借、一笔借出款各做一次「结清再撤销」,核对三条硬门(显示已结清且不再提醒、储蓄账户的变动等于结清金额、贷款账户余额的减少等于剩余本金)和撤销后的逐位还原;用临时测试做,做完删掉临时测试和副本上导出的中间文件。三个数(每笔的结清金额、两个账户的前后余额)写进报告。

---

## 任务做完之后

1. 注释检查:新文件、新函数都有中文注释。
2. 行为不变的小整理:只做与既有约定对齐的改动;同一约定在多个任务里都被违反时,先停下报告,不自行扩大改动。
3. 终检并各留一次输出:全量 `flutter test`(失败数不多于基线的 3 条存量失败,且仍是那 3 条)、`flutter analyze`(三级都数,不高于 468 = 409 + 39 + 20)、`git diff main -- yucai/server` 为空、`git status` 里没有待提交的改动。
4. 文档提交:`code-plan.md` 的勾选与 `code-ledger.md`。
5. 合并之后(收口时做,不是本计划的任务):备份真库 → 重启开发版 app(结构版本升到 18;打开一笔贷款的详情页,确认悬浮簇里出现「提前结清」——这是依赖注入手工补丁的冒烟)→ 用户打开微粒贷的结清对话框,把默认利息与银行 App 当天显示的结清金额核对一次,是否真的结清由用户决定。

## 需求 ↔ 任务 ↔ 测试

| 需求 | 任务 | 证明测试 |
|---|---|---|
| FR-1 适用范围与入口 | 4、9 | 数据层「信用卡分期、卡贷 → 拒绝」;两个详情页「悬浮簇」四条 |
| FR-2 结清金额的组成、手改、不为负 | 1、4、8 | 估算九组数字;对话框「默认」「手改」「不能确认」 |
| FR-3、FR-4 默认利息 | 1、4 | 领域九组数字;数据层「估算读」 |
| FR-5、FR-6 结清交易 | 4 | 数据层「结清事务」「分录」两组 |
| FR-7、FR-8 结清之后的状态 | 4、9 | 「未还的 23 期…」「不再进入还款提醒」「待还和未付利息是 0」;显示测试 |
| FR-9 少付利息 | 1、9 | 领域「少付利息」;显示测试 |
| FR-10 删除即撤销 | 3、5、7 | 回看端口;仓库在线拒绝;两个页面的确认与置灰;AI 助手 |
| FR-11 结清交易可以修改 | 3、4 | `update` 不调端口;「修改结清交易的金额」 |
| FR-12 登录在线不可用 | 5、9 | 路由三条;详情页「登录在线」 |
| FR-13 结清状态不丢失 | 2、10 | 迁移、数据包、镜像重建;全链路三条 |
| FR-14 结清后不能再做的操作 | 4 | 「结清之后不能再做的操作」四条 |
| FR-15 结清日的范围 | 1、8 | 领域「结清日的合法性」;对话框两条 |
| NFR-1 质量门 | 终检 | 全量测试、analyze、服务端零改动 |
| NFR-2 范围外的行为不变 | 3、7、9 | 「删除的不是结清交易」;「普通交易」;「没做过提前结清」 |
| NFR-3 结清与撤销不破坏账 | 4、10 | 「结清再撤销」;真库副本核对 |
