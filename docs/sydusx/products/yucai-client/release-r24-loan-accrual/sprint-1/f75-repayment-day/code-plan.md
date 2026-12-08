# Code plan: F75 独立还款日

依据:[spec.md](spec.md)(2026-12-07 用户批准,含 FR-3 一致范围的澄清)、[design.md](design.md)(2026-12-07 用户批准)、原型 [prototype/v23](../../../prototype/v23/ui/f75-repayment-day.html)(实现基准)。工作树 `.claude/worktrees/r24-f75`,分支 `feature/r24-f75`;路径相对于 `yucai/client/`。

## Scope check

只涉及 Flutter 客户端:债务模块,加共享内核里日期引擎的一个分支。服务端零改动、无数据库迁移、无协议改动,不需要拆成多份计划。

## Global constraints

每个任务都隐含遵守:

- 只改 `yucai/client/`;全部完成后 `git diff main -- yucai/server` 必须为空。
- 不新增数据列、不改表结构版本、不写启动修复。
- 存量零变化:固定日为 0 时所有分支走原来的代码路径,未填还款日的债务期表逐位一致。
- 依赖方向 domain ← data ← presentation;`core/` 被各层引用;表现层不直接读数据库。
- 界面照原型 v23:数字输入框(右侧后缀「日」),六种状态(空、已填、填 31、错误、不适用、登录在线);借款表单里与「起始日期」并排一行两列,借出款表单里单独一行紧跟在日期行下面。
- 注释用中文,密度与周围代码一致,带 `F75` 标记;如新增日志,只用英文结构化日志(日志串里不能有中文)。
- 复用第一:字段外壳、输入框装饰、两列布局用两张表单里现成的 `_ODField` / `_odDec` / `_ODGrid2`;日期计算只用 `scheduleDatesFrom`。
- 测试数据全部是合成数据,不出现真实姓名、账号。
- 质量门:全量 `flutter test` 不新增失败(基线 3360 过 / 1 跳过 / 3 条已登记的存量失败);`flutter analyze` 问题数不升。
- 每个任务的提交只包含该任务的文件;不要 `git add` 工作树里 `linux/`、`macos/`、`windows/` 下显示已修改的生成文件(换行符假差异)。

## Review focus

spec 没有明写、但用户会先撞到的输入和情形,每条在归属任务里都有测试:

1. 还款日的各种写法——全角「１０」、带号「+10」「-5」、小数「10.0」、前导零「010」:只有纯半角数字且在 1 到 31 之间才算合法(「010」算 10)→ 任务 2。
2. 最后一个已还期次被手工改过日期——未还期次从「那个日期之后一个月的还款日」起排,不按期次序号推算 → 任务 3。
3. 卡贷存量的账单日(例如 e招贷的 5)——编辑卡贷、以及数据层不带新参数的更新,都不能改动它 → 任务 3、4。
4. 还款日与起始日同号、起始日在月末——期次与不填时逐日相同,两种算法在短月的落点一致 → 任务 1。
5. 登录账号且在线时提交——输入框灰显;已有值照常回显并随保存原样提交,新建时提交的是 0 → 任务 4。

## 范围外(已向用户说明)

绑定账号模式下还有一条下行路径:服务端的增量拉取会按同步数据包整行覆盖本机行,本机的还款日和卡贷固定手续费会被改回服务端的值。本票按已批准的设计只处理镜像重建;这一条登记到 R24 待办。

---

## Task 1 — 日期引擎:按到期日排期时认固定日

- [x] 提交:`feat(debt): F75(1/6) 日期引擎 — 按到期日排期时认固定日`

**Files**:Modify `lib/core/recurrence/next_after.dart`(L103–128:`scheduleDatesFrom` 的注释与月度分支);Modify `lib/core/recurrence/recurrence_rule.dart`(L35–37:`billingDay` 的注释,现在写「仅订阅用;借贷按起始日对齐(恒 0)」,改成同时说明订阅固定日、借贷还款日、卡贷账单日);Test `test/core/recurrence/schedule_dates_repayment_day_test.dart`(Create)。

**Interfaces** — Produces:没有新签名。`scheduleDatesFrom(RecurrenceRule rule, DateTime anchor, DateTime due, int termPeriods) → List<DateTime>` 的行为扩展:月度、按日期、固定日大于 0、按到期日排期(`termPeriods` 为 0)时返回 `occurrences(anchor, rule, n)`,n 的算法不变;「每月第几个星期几」的分支仍在前面。`monthlyDates` 不动。

**Tests**

```dart
// RecurrenceRule rule(int billingDay, {int interval = 1}) => RecurrenceRule(cycle: RecurrenceCycle.monthly, interval: interval, billingDay: billingDay);
// DateTime d(String s) => DateTime.parse('${s}T00:00:00Z');
// String iso(DateTime t) => t.toIso8601String().substring(0, 10);

test('按到期日排期 + 还款日 10:微粒贷这笔 24 期', () {
  final dates = scheduleDatesFrom(rule(10), d('2026-12-05'), d('2028-12-10'), 0);
  expect(dates, hasLength(24));
  expect(iso(dates.first), '2027-01-10');
  expect(iso(dates[22]), '2028-11-10');
  expect(iso(dates.last), '2028-12-10');
});
test('到期日不在还款日:期数按月数,末期落在到期月的还款日', () {
  final dates = scheduleDatesFrom(rule(10), d('2026-12-05'), d('2028-12-05'), 0);
  expect(dates, hasLength(24));
  expect(iso(dates.last), '2028-12-10');
});
test('还款日 31:短月落月末,下个月回到 31', () {
  expect(scheduleDatesFrom(rule(31), d('2027-01-15'), d('2027-07-31'), 0).map(iso),
      ['2027-02-28', '2027-03-31', '2027-04-30', '2027-05-31', '2027-06-30', '2027-07-31']);
});
test('还款日早于起始日的日号:首期在起始日次月', () {
  final dates = scheduleDatesFrom(rule(10), d('2027-01-15'), d('2027-07-15'), 0);
  expect(dates, hasLength(6));
  expect(iso(dates.first), '2027-02-10');
});
test('每 3 个月:每期在起始月加 3k 个月的还款日', () {
  expect(scheduleDatesFrom(rule(10, interval: 3), d('2026-12-05'), d('2027-12-05'), 0).map(iso),
      ['2027-03-10', '2027-06-10', '2027-09-10', '2027-12-10']);
});
test('还款日与起始日同号:与不填时逐日相同(含月末)', () {
  expect(scheduleDatesFrom(rule(5), d('2026-12-05'), d('2028-12-05'), 0),
      scheduleDatesFrom(rule(0), d('2026-12-05'), d('2028-12-05'), 0));
  expect(scheduleDatesFrom(rule(31), d('2027-01-31'), d('2027-12-31'), 0),
      scheduleDatesFrom(rule(0), d('2027-01-31'), d('2027-12-31'), 0));
});
test('不填还款日:原路径的日期不变', () {
  final dates = scheduleDatesFrom(rule(0), d('2026-12-05'), d('2028-12-05'), 0);
  expect(dates, hasLength(24));
  expect(iso(dates.first), '2027-01-05');
  expect(iso(dates.last), '2028-12-05');
});
test('按期数 + 还款日:既有行为不变', () {
  expect(scheduleDatesFrom(rule(10), d('2026-12-05'), d('2026-12-05'), 3).map(iso),
      ['2027-01-10', '2027-02-10', '2027-03-10']);
});
```

## Task 2 — 领域规则与实体字段

- [x] 提交:`feat(debt): F75(2/6) 领域规则与实体 — 还款日是否适用、解析输入、Debt.billingDay`

**Files**:Create `lib/debt/domain/repayment_day.dart`;Modify `lib/debt/domain/entities/debt_entity.dart`(构造参数、字段、`rule`、`props`);Test `test/debt/domain/repayment_day_test.dart`(Create)。

**Interfaces** — Produces(任务 4、5 使用):

```dart
/// 还款日是否适用于这笔债务。
bool repaymentDayApplies({required String subtype, required RecurrenceRule rule, required AmortizationMethod amortization});
/// 解析输入:空串(含纯空白)返回 0;1 到 31 的整数返回它;其余返回 null。
int? parseRepaymentDay(String text);
const String kRepaymentDayError = '还款日需为 1–31 的整数';
```

- `repaymentDayApplies` 为真 = 周期是月度 ∧ 取日方式是按日期 ∧ `subtype` 不是 `DebtSubtypes.cardLoan`、不是 `DebtSubtypes.creditCard` ∧ `amortization` 不是 `AmortizationMethod.lumpSum`。间隔不影响。
- `parseRepaymentDay`:去掉首尾空白;空 → 0;剩下的必须全是半角数字(`RegExp(r'^[0-9]+$')`),否则 null;`int.parse` 后不在 1 到 31 → null。
- `Debt`:新增 `final int billingDay`(构造参数默认 0,加进 `props`);`rule` 带上 `billingDay: billingDay`。注释写明这一列对卡贷是账单日、对其余债务是还款日。

**Tests**

```dart
test('parseRepaymentDay:空与纯空白返回 0', () { expect(parseRepaymentDay(''), 0); expect(parseRepaymentDay('   '), 0); });
test('parseRepaymentDay:合法输入', () { expect(parseRepaymentDay('10'), 10); expect(parseRepaymentDay(' 10 '), 10); expect(parseRepaymentDay('31'), 31); expect(parseRepaymentDay('010'), 10); });
test('parseRepaymentDay:不合法输入返回 null', () {
  for (final s in ['0', '32', '-5', '+10', '10.0', '十', '１０', '1 0']) {
    expect(parseRepaymentDay(s), isNull, reason: s);
  }
});
test('repaymentDayApplies:借款与借出款的月度按日期为真(间隔 1 与 3 都是)', () {
  // subtype 取 DebtSubtypes.creditLoan 与 ReceivableSubtypes.business;等额本息
});
test('repaymentDayApplies:这些情形为假', () {
  // 每周;每年;月度第几个星期几;卡贷;信用卡分期;一次性还本付息
});
test('Debt.rule 带上还款日;缺省为 0;只有还款日不同的两个实体不相等', () {
  // Debt(billingDay: 10).rule.billingDay == 10;缺省构造 rule.billingDay == 0
});
test('错误文案', () { expect(kRepaymentDayError, '还款日需为 1–31 的整数'); });
```

## Task 3 — 数据层、仓库、状态层:更新链路带上还款日

- [x] 提交:`feat(debt): F75(3/6) 更新链路 — 数据层 / 仓库 / 状态层带上还款日`

**Files**:Modify `lib/debt/data/debt_local_ds.dart`(L307–335 `update` 签名;L348–372 规则构造与重排判定;L437–465 写回的 `DebtsCompanion`;`_toEntity` 补 `billingDay: r.billingDay`);Modify `lib/debt/domain/repositories/debt_repository.dart`(L51–75)、`lib/debt/data/debt_repository_impl.dart`(L175–249);Modify `lib/debt/presentation/bloc/debt_event.dart`(`UpdateDebtParams` 的构造参数、字段、`props`)与 `lib/debt/presentation/bloc/debt_bloc.dart`(`_onUpdate` 透传)。Test `test/debt/data/debt_repayment_day_test.dart`(Create);Modify `test/debt/data/debt_repository_impl_test.dart`(照 L186 的 F50 用例加一条)、`test/debt/presentation/bloc/debt_bloc_test.dart`(加一条)。

**Interfaces** — Consumes:任务 2 的 `Debt.billingDay`。Produces(任务 4、5 使用):

- `DebtLocalDataSource.update(..., int? billingDay)`:空 = 不改这一列,非空 = 写入。
- `DebtRepository.update(..., int? billingDay)`:实现里只透传本地数据层,远端调用不带它。
- `UpdateDebtParams.billingDay`(`int?`,缺省 null)。`create` 签名不变。

数据层 `update` 的规则:新固定日 = 传入值,没传取库中现值;新规则用新固定日构造、旧规则用库中现值构造;重排判定不变,只是「新旧规则不相等」现在包含固定日变化(库中原分类是卡贷的仍恒不重排);写回时传了才写这一列;重排步骤不变。

**Tests**(数据层;夹具照 `test/debt/data/debt_local_ds_test.dart` 的 setUp:内存库、`DebtLocalDataSource`、一个现金账户和一个贷款账户)

```dart
// Future<Debt> makeLoan({int billingDay = 0, required DateTime due}) => debts.create(
//     accountId: 'acc-loan', counterparty: '微粒贷', interestRate: 0, amortizationIndex: 1,
//     startDate: DateTime.utc(2026, 12, 5), dueDate: due, totalPrincipalCents: 1000000,
//     type: DebtType.borrowedIn, billingDay: billingDay);
// Future<void> payFirst(DebtDetail detail, int n):前 n 期直接落「已还」标记(照 debt_local_ds_test.dart 的做法)
// String iso(PaymentEntry e) => e.paymentDate 的 'yyyy-MM-dd'

test('create 带还款日 10:24 期,首期 2027-01-10,末期 2028-12-10,到期日等于末期', () async {
  final d = await makeLoan(billingDay: 10, due: DateTime.utc(2028, 12, 10));
  final detail = await debts.get(d.id);
  expect(detail.schedule, hasLength(24));
  expect(iso(detail.schedule.first), '2027-01-10');
  expect(iso(detail.schedule[22]), '2028-11-10');
  expect(iso(detail.schedule.last), '2028-12-10');
  expect(d.dueDate, DateTime.utc(2028, 12, 10));
  expect(d.billingDay, 10);
});
test('还款日不改变每期金额', () async {
  final a = await debts.get((await makeLoan(due: DateTime.utc(2028, 12, 5))).id);
  final b = await debts.get((await makeLoan(billingDay: 10, due: DateTime.utc(2028, 12, 10))).id);
  expect(b.schedule.map((e) => e.totalCents), a.schedule.map((e) => e.totalCents));
});
test('关闭后重新打开:还款日仍是 10', () async {
  // 临时文件库(不是内存库):建一笔还款日 10 → 关库 → 重新打开 → get → billingDay == 10
});
test('update 改还款日 10 → 15:前 3 期不动,未还 21 期从 2027-04-15 起,到期 2028-12-15', () async {
  final d = await makeLoan(billingDay: 10, due: DateTime.utc(2028, 12, 10));
  await payFirst(await debts.get(d.id), 3);
  final updated = await debts.update(
      id: d.id, counterparty: '微粒贷', interestRate: 0, version: d.version,
      dueDate: DateTime.utc(2028, 12, 15), billingDay: 15);
  final detail = await debts.get(d.id);
  expect(detail.schedule.take(3).map(iso), ['2027-01-10', '2027-02-10', '2027-03-10']);
  expect(detail.schedule.skip(3), hasLength(21));
  expect(iso(detail.schedule[3]), '2027-04-15');
  expect(iso(detail.schedule.last), '2028-12-15');
  expect(updated.dueDate, DateTime.utc(2028, 12, 15));
  expect(updated.billingDay, 15);
  final paidPrincipal = detail.schedule.take(3).fold<int>(0, (a, e) => a + e.principalCents);
  expect(detail.schedule.skip(3).fold<int>(0, (a, e) => a + e.principalCents), 1000000 - paidPrincipal);
});
test('update 清空还款日:第 4 期 2027-04-10,此后每月 10 日,到期 2028-12-10', () async {
  // 同上一条的前置;update(billingDay: 0, dueDate: DateTime.utc(2028, 12, 10))
  // expect(iso(detail.schedule[3]), '2027-04-10');expect(iso(detail.schedule.last), '2028-12-10');expect(updated.billingDay, 0);
});
test('update 不传 billingDay:这一列不变,期表不重排', () async {
  // 只改 counterparty;期表各行的 id 与日期与更新前相同;库里 billing_day 仍是 10
});
test('update 传入与现值相同的还款日:不重排', () async {
  // billingDay: 10;期表各行的 id 不变
});
test('最后一个已还期次被手工改过日期:从它之后一个月的还款日起排', () async {
  // 把第 3 期的日期改成 2027-04-10 并标记已还;update(billingDay: 15, dueDate: DateTime.utc(2028, 12, 15))
  // expect(iso(detail.schedule[3]), '2027-05-15');
});
test('编辑卡贷不传 billingDay:账单日仍是 5,期表不变', () async {
  // 建一笔卡贷(billingDay: 5、flatFeeCents 大于 0;夹具照 debt_local_ds_test.dart 的「卡贷 F48」组)
  // update 只改 counterparty → 库里 billing_day == 5;期表各行的 id 与日期不变
});
test('普通债务改成卡贷分类并传 0:还款日清掉,未还期次按普通摊销重排', () async {
  // makeLoan(billingDay: 10, due: 2028-12-10) → update(billingDay: 0, subtype: DebtSubtypes.cardLoan, dueDate: DateTime.utc(2028, 12, 5))
  // 库里 billing_day == 0;expect(iso(detail.schedule.first), '2027-01-05');
});
// debt_repository_impl_test.dart
test('F75:update 透传 billingDay 到本地 DS(remote 不透传)', () async {
  // 游客路由:verify(() => local.update(billingDay: 15, …));
  // 绑定且在线路由:verify(() => remote.update(…)) 且 verifyNever(() => remote.update(billingDay: any(named: 'billingDay'), …))
});
// debt_bloc_test.dart
test('UpdateDebtRequested 带的 billingDay 原样传给仓库', () async {
  // bloc.add(UpdateDebtRequested(UpdateDebtParams(id: …, version: …, billingDay: 15, …)))
  // verify(() => repo.update(billingDay: 15, …)).called(1);
});
```

## Task 4 — 共用输入组件与借款表单

- [x] 提交:`feat(debt): F75(4/6) 借款表单 — 还款日数字输入框(含共用输入组件)`

**Files**:Create `lib/debt/presentation/widgets/repayment_day_field.dart`;Modify `lib/debt/presentation/pages/debt_form_page.dart`(initState L191–262、dispose L265–284、`_effectiveRule` L376–381、`_canSubmit` L838–867、`_submit` 的编辑参数 L942–967 与创建参数 L1041–1071、`_settlementFields` 的「起始日期」L1543–1553、周期入口文字 L2010 的 `recurrenceRuleText(_rule)`)。Test `test/debt/presentation/widgets/repayment_day_field_test.dart`(Create);Modify `test/debt/presentation/pages/debt_form_page_test.dart`(末尾加一组 `F75 独立还款日`)。

**Interfaces** — Consumes:任务 1(经 `_effectiveDates`,不用改);任务 2 的 `repaymentDayApplies` / `parseRepaymentDay` / `kRepaymentDayError` / `Debt.billingDay`;任务 3 的 `UpdateDebtParams.billingDay`(创建参数 `billingDay` 已有)。Produces(任务 5 复用):

```dart
class RepaymentDayField extends StatelessWidget {
  const RepaymentDayField({super.key, required this.controller, required this.decoration, this.enabled = true, this.onChanged});
  final TextEditingController controller; // 输入的事实源
  final InputDecoration decoration;        // 由表单用自己的 _odDec 生成(suffix: '日')
  final bool enabled;                      // false = 登录在线,不可编辑
  final ValueChanged<String>? onChanged;
}
/// 输入框下方的提示文字;返回空串 = 不显示提示(错误由输入框自己的红字承担)。
String repaymentDayHint({required String text, required String startLabel, DateTime? startDate});
const String kRepaymentDayOnlineNote = '登录在线模式下暂不支持设置还款日';
```

- 组件是一个 `TextFormField`:key `ValueKey('repaymentDayField')`,键盘 `TextInputType.number`,不合法时 `errorText: kRepaymentDayError`。
- `repaymentDayHint`:输入为空 → `'留空则跟$startLabel同一天'`;是 31 → `'短月自动落在月末'`;是 1 到 30 且 `startDate` 有值 → `'首期 yyyy-MM-dd · 每月 N 日'`(首期 = `nextAfter(startDate, RecurrenceRule(billingDay: N))`);`startDate` 为空 → `'每月 N 日'`;不合法 → `''`。

借款表单的改动(照 design.md 的 L4、ADR-7、ADR-11):

- 新状态 `_repaymentDayCtrl`。预填只在编辑时:原债务不是卡贷且 `e.billingDay > 0` → 写入 `'${e.billingDay}'`,否则留空;同时 `_rule = e.rule.copyWith(billingDay: 0)`。控制器在 initState 预填之后加入既有的「脏标记 + 重建」监听列表,在 dispose 释放。
- 每帧三个值:`_repaymentDayApplies` = `repaymentDayApplies(subtype: _subtypeKey, rule: _rule, amortization: _amortization)`;`_effectiveBillingDay` = 适用时 `parseRepaymentDay(_repaymentDayCtrl.text) ?? 0`,否则 0;`_effectiveRule` = 卡贷仍是原来那条固定规则,否则 `_rule.copyWith(billingDay: _effectiveBillingDay)`。
- `_canSubmit`:适用且解析结果为空 → 不可提交。周期入口文字、预览、提交的到期日都用 `_effectiveRule`。
- 布局:适用时「起始日期」与「还款日」放进 `_ODGrid2`(还款日在右,外壳 `_ODField(label: '还款日', hint: …, child: RepaymentDayField(…))`);不适用时「起始日期」保持现状。提示文字:登录在线 → `kRepaymentDayOnlineNote`;否则 `repaymentDayHint(text: _repaymentDayCtrl.text, startLabel: '起始日', startDate: _startDate)`,空串时不显示。
- 登录在线:`_repaymentDayLocked` = `GetIt.instance.isRegistered<SessionModeTracker>()` 且 `GetIt.instance<SessionModeTracker>().resolveDataRoute() == DataRoute.boundRemote`;为真时输入框 `enabled: false`,外层透明度 0.55。
- 提交时还款日这一项:新建 → `billingDay: _effectiveBillingDay`;编辑 → 新分类是卡贷时,原分类也是卡贷就不传(null),否则传 0;新分类不是卡贷 → `billingDay: _effectiveBillingDay`。「原分类」= `e.subtype == DebtSubtypes.cardLoan`。

**Tests**(组件)

```dart
testWidgets('显示后缀「日」,数字键盘', (t) async {
  // TextFormField.keyboardType == TextInputType.number;decoration.suffixText == '日'
});
testWidgets('enabled 为假时不能输入', (t) async {
  // enterText 之后 controller.text 仍是原值
});
test('repaymentDayHint:各状态', () {
  expect(repaymentDayHint(text: '', startLabel: '起始日'), '留空则跟起始日同一天');
  expect(repaymentDayHint(text: '10', startLabel: '起始日', startDate: DateTime.utc(2026, 12, 5)), '首期 2027-01-10 · 每月 10 日');
  expect(repaymentDayHint(text: '10', startLabel: '起始日'), '每月 10 日');
  expect(repaymentDayHint(text: '31', startLabel: '起始日', startDate: DateTime.utc(2027, 1, 15)), '短月自动落在月末');
  expect(repaymentDayHint(text: '32', startLabel: '起始日'), '');
});
test('登录在线的原因句', () { expect(kRepaymentDayOnlineNote, '登录在线模式下暂不支持设置还款日'); });
```

**Tests**(表单;夹具用该文件既有的 `_harness` / `_MockDebtRepo`,桌面尺寸,填写方式照既有用例)

```dart
testWidgets('新建信用贷款:还款日输入与起始日期同排出现,且为空', (t) async {
  // find.byKey(ValueKey('repaymentDayField')) 一处;find.byKey(ValueKey('startDatePicker')) 一处;输入框文字为空
});
testWidgets('选卡贷或信用卡分期:不出现还款日输入', (t) async {
  // tapScenario(t, 'cc') 之后、pickMore(t, 'credit_card') 之后:repaymentDayField 不存在
});
testWidgets('周期是每周(编辑态):不出现还款日输入,保存时 billingDay 为 0', (t) async {
  // existing 的规则是每周且 billingDay 为 10:输入框不出现;保存 → debtRepo.update(billingDay: 0, …)
});
testWidgets('输入 32:输入框下方红字提示,保存按钮禁用;改回 10 恢复', (t) async {
  // find.text('还款日需为 1–31 的整数') 一处;保存按钮不可点;改回 10 之后提示消失、按钮可点
});
testWidgets('填 10:预览期次落在每月 10 日,月供金额不变', (t) async {
  // 本金 10000、初始起始日 2026-12-05、初始到期日 2028-12-05:
  // previewRow-01 里的日期由 '2027-01-05' 变成 '2027-01-10';标题里的月供数字填之前与填之后相同
});
testWidgets('保存:billingDay 10,到期日 2028-12-10', (t) async {
  // verify(() => debtRepo.create(…, billingDay: 10, dueDateOption: DateTime.utc(2028, 12, 10), termPeriods: 0, …)).called(1);
});
testWidgets('留空保存:billingDay 0', (t) async {
  // verify(() => debtRepo.create(…, billingDay: 0, dueDateOption: DateTime.utc(2028, 12, 5), …)).called(1);
});
testWidgets('编辑回显:输入框是 10,周期入口文字含「每月 10 日」', (t) async {
  // existing:起始日 2026-12-05、到期日 2028-12-10、billingDay 10
});
testWidgets('编辑改成 15 并保存:repo.update 收到 billingDay 15、到期日 2028-12-15', (t) async {});
testWidgets('编辑清空并保存:repo.update 收到 billingDay 0', (t) async {});
testWidgets('编辑卡贷:不传 billingDay,也不把账单日带出来', (t) async {
  // existing 是 billingDay 5 的卡贷:还款日输入不出现;verify(() => debtRepo.update(…, billingDay: null, …)).called(1);
});
testWidgets('编辑时把普通债务改成卡贷:billingDay 传 0', (t) async {
  // tapScenario(t, 'cc') 之后保存 → debtRepo.update(billingDay: 0, …)
});
testWidgets('登录在线:输入框灰显并写明原因;已有值照常提交;游客态可编辑', (t) async {
  // GetIt 注册 SessionModeTracker()..isGuest = false(在线):
  //   新建:输入框 enabled 为假,find.text(kRepaymentDayOnlineNote) 一处;保存 → debtRepo.create(billingDay: 0, …)
  //   编辑一笔 billingDay 10 的贷款:输入框里仍是 10、不可编辑;保存 → debtRepo.update(billingDay: 10, …)
  // isGuest = true:输入框可编辑,原因句不存在
});
```

## Task 5 — 借出款表单

- [x] 提交:`feat(debt): F75(5/6) 借出款表单 — 还款日数字输入框`

**Files**:Modify `lib/debt/presentation/pages/receivable_form_page.dart`(initState L163–224、dispose、`_effectiveDates` L291–300 与周期入口文字 L1104、`_canSubmit` L452–467、`_submit` L469–535、`_dateFields` L1090–1173);Modify `test/debt/presentation/pages/receivable_form_page_test.dart`(末尾加一组 `F75 独立还款日`)。

**Interfaces** — Consumes:任务 2 的三个函数与 `Debt.billingDay`;任务 3 的两个参数类的 `billingDay`;任务 4 的 `RepaymentDayField` / `repaymentDayHint` / `kRepaymentDayOnlineNote`。做法与任务 4 相同,只有四处不同:

- 提示语里起始日叫「借出日」:`startLabel: '借出日'`。
- 布局:还款日单独一行(一个 `_ODField`),放在 `_ODGrid2([借出日期, 期数或到期日期])` 那一行后面。
- `_effectiveRule` = `_rule.copyWith(billingDay: _effectiveBillingDay)`(没有卡贷分支);预填:编辑时 `e.billingDay > 0` 就写入。
- 提交:新建和编辑都传 `billingDay: _effectiveBillingDay`。

**Tests**(夹具用该文件既有的)

```dart
testWidgets('新建借出款:还款日单独一行,在「借出日期 / 到期日期」那一行下面', (t) async {});
testWidgets('留空时提示「留空则跟借出日同一天」', (t) async {});
testWidgets('填 20:预览首期是 2027-02-20(借出日 2027-01-15)', (t) async {});
testWidgets('输入 0:红字提示,保存按钮禁用', (t) async {});
testWidgets('保存:billingDay 20', (t) async {
  // verify(() => debtRepo.create(…, billingDay: 20, …)).called(1);
});
testWidgets('编辑回显 20;改成 25 并保存:repo.update 收到 billingDay 25', (t) async {});
testWidgets('周期是每周(编辑态):不出现还款日输入', (t) async {});
testWidgets('登录在线:输入框灰显并写明原因', (t) async {});
```

## Task 6 — 周期编辑器的说明句;镜像重建保留三个本机值

- [x] 提交:`feat(debt): F75(6/6) 周期编辑器说明句 + 镜像重建保留还款日`

**Files**:Modify `lib/core/recurrence/recurrence_rule_editor.dart`(L399–404);Modify `lib/binding/data/mirror_mappers.dart`(`mirrorDebtToRow` L99–127)与 `lib/binding/data/bound_mirror.dart`(`_refreshDebts` L148–184)。Test:Modify `test/core/recurrence/recurrence_rule_editor_test.dart`(L81 的断言换成新句子)、`test/binding/data/debt_card_limit_flag_sync_test.dart`(`BoundMirror` 组里加用例)。

**Interfaces** — Produces:

```dart
db.DebtsCompanion mirrorDebtToRow(Debt d, {bool? countsTowardCardLimit, int? billingDay, int? flatFeeCents});
```

- 编辑器:`anchor == RecurrenceAnchor.startDate` 时显示固定文字 `'每月的日期跟起始日同一天;如果在表单里填了还款日,则按还款日(短月自动落在月末)'`;参数不变。
- `_refreshDebts`:重建前的快照从一列扩到三列(`countsTowardCardLimit`、`billingDay`、`flatFeeCents`),重建时经 `mirrorDebtToRow` 回填;本机没有的行三个都取列的缺省值。

**Tests**

```dart
// recurrence_rule_editor_test.dart
testWidgets('与起始日对齐的模式:显示不依赖取值的说明句', (t) async {
  // find.text('每月的日期跟起始日同一天;如果在表单里填了还款日,则按还款日(短月自动落在月末)') 一处;
  // find.textContaining('与起始日期对齐') 不存在
});
// debt_card_limit_flag_sync_test.dart
test('重建行保留本机的还款日与卡贷固定手续费;服务端新行两列都是 0', () async {
  // 本机两行:A 普通债务 billing_day 10、flat_fee_cents 0;B 卡贷 billing_day 5、flat_fee_cents 1200
  // 服务端实体不带 billingDay / flatFeeCents(缺省 0)→ 触发 BoundMirror 重建
  // expect(A.billing_day, 10);expect(B.billing_day, 5);expect(B.flat_fee_cents, 1200);新行 C:两列都是 0
});
```

---

## 任务做完之后

1. 注释检查:新文件、新函数都有中文注释。
2. 行为不变的小整理:只做与既有约定对齐的改动;同一约定在多个任务里都被违反时,先停下报告,不自行扩大改动。
3. 终检并各留一次输出:全量 `flutter test`(失败数不多于基线的 3 条存量失败)、`flutter analyze`(问题数不高于基线)、`git diff main -- yucai/server` 为空。
4. 文档提交:`code-plan.md` 的勾选与 `code-ledger.md`。

## 需求 ↔ 任务 ↔ 测试

| 需求 | 任务 | 证明测试 |
|---|---|---|
| FR-1 显示条件 | 2、4、5 | `repaymentDayApplies` 两条;表单「出现 / 不出现」用例 |
| FR-2 校验 | 2、4、5 | `parseRepaymentDay` 三条;表单错误态用例 |
| FR-3 预览联动 | 1、3、4 | 引擎「微粒贷 24 期」;数据层「还款日不改变每期金额」;表单「填 10 预览」 |
| FR-4 保存后的日期 | 1、3 | 引擎五条;数据层「create 带还款日 10」 |
| FR-5 编辑回显、修改、清空 | 3、4 | 数据层 update 四条;表单回显 / 改 / 清空用例 |
| FR-6 不丢失 | 3、6 | 数据层「关闭后重新打开」;镜像重建用例 |
| FR-7 卡贷不受影响 | 3、4 | 数据层「编辑卡贷不传」;表单「编辑卡贷」 |
| FR-8 存量零变化 | 1、3 | 引擎「不填还款日原路径不变」;全量回归 |
| NFR-1 质量门 | 收尾 | 全量测试、analyze、服务端零改动 |
