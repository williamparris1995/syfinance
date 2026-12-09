# Code plan: F76 按日计息规则

依据:[spec.md](spec.md)(2026-12-09 用户批准,含对 F75 FR-3 的修改)、[design.md](design.md)(2026-12-09 用户批准)、原型 [prototype/v24](../../../prototype/v24/ui/f76-daily-accrual.html)(实现基准;四项选定记在 design.md 的 ADR-8、ADR-9、ADR-11)。工作树 `.claude/worktrees/r24-f76`,分支 `feature/r24-f76`;路径相对于 `yucai/client/`;行号是改动前的。

## Scope check

只涉及 Flutter 客户端:债务模块(领域、数据、表现三层)加共享内核里的一列存储及其迁移(结构版本 16 → 17)。服务端零改动、协议不动,不需要拆成多份计划。六个任务前后依赖同两个接口(`amortizationRows` 的签名、`InterestRule` 的编码),按顺序做。

## Global constraints

每个任务都隐含遵守:

- 只改 `yucai/client/`;全部完成后 `git diff main -- yucai/server` 必须为空。
- 按期的贷款逐位不变:四种还款方式、按到期日和按期数两种排期、编辑重排,结果与改动前逐位相同。三道证明:按期分支的表达式逐字保留、任务 1 的「与改动前算法对照」测试、任务 3 的真库副本差分。
- 金额计算只有 `debt/domain/amortization_schedule.dart` 一处;数据层和两张表单的预览都调它。依赖方向 domain ← data ← presentation;`core/` 被各层引用;表现层不直接读数据库。
- 新列 `debts.interest_rule` 是本机私有列:不进 proto;仓库实现只透传给本地数据层,远端数据源一行不改。
- 不写启动修复;不改用户真库。真库只读副本;合并后第一次启动开发版 app 之前先备份真库(那是收口步骤,不在本计划的任务里)。
- 界面照原型 v24:两张选择卡(与「摊还方法」同一种卡片)排在「年利率」和「摊还方法」之间;状态四种——默认「按期」、已选「按日计息」、周期不适用(灰显)、登录在线(灰显);卡贷和信用卡分期不显示;日息提示「日息 X% · 年利率 ÷ 360」;预览卡继续按元显示;详情页右侧信息卡在「摊还方法」下面加一行「计息规则」。文案逐字取 design.md 的 ADR-8、ADR-10 和原型的 components.md。
- 注释用中文,密度与周围代码一致,带 `F76` 标记;如新增日志,只用英文结构化日志(日志串里不能有中文)。
- 复用第一:字段外壳和单选卡用两张表单里现成的 `_ODField` / `_RadioCard` / `_ResponsiveRadioRow`;日期只用 `scheduleDatesFrom`;「是否适用」的写法照 `debt/domain/repayment_day.dart`;加列迁移、数据包、镜像重建照 `billing_day`(F75)的先例。
- 测试数据全部是合成数据,固定日期与时钟,不随运行当天变化。
- 质量门:全量 `flutter test` 不新增失败(基线 2026-12-09 改动前实测:3445 过 / 1 跳过 / 3 条已登记的存量失败,都在 `test/assistant/data/tools/` 下);`flutter analyze` 问题数不升(基线 468 条)。
- 每个任务的提交只包含该任务的文件;不要 `git add` 工作树里 `linux/`、`macos/`、`windows/` 下显示已修改的生成文件(换行符假差异)。`lib/core/localdb/app_database.g.dart` 用构建工具重新生成后提交,只应有债务表相关的差异。

## Review focus

spec 没有明写、但用户会先撞到的输入和情形,每条在归属任务里都有测试:

1. 表单里填了利息减免——现在的预览把「分」当「元」扣,利息被清成 0(改动前就有的错)。改成与保存同一个按分的扣减:减免只减利息、不动本金 → 任务 4。
2. 按期的存量贷款在非按月周期下(每周、每年、每 N 天、每月第几个星期几)——四条还款方式的表达式逐字保留,取一组网格参数与改动前的算法逐位对照 → 任务 1。
3. 期次日期的时区——表单给的是本地时区的日粒度日期,数据层给的是 UTC 日期:按日计息的天数只看年月日,两种输入结果相同 → 任务 1。
4. 期次被手工改过日期之后再编辑——重排首期的天数从「最后一个已还期次的实际还款日」算起,不从期次序号推 → 任务 3。
5. 日息提示遇到除不尽和 0 的利率——24% → 0.0667%,3.6% → 0.01%,0% → 0%;利率框空着时给换算关系 → 任务 4。

---

## Task 1 — 领域:计息规则值对象与金额计算

- [x] 提交:`feat(debt): F76(1/6) 领域 — 计息规则值对象与金额计算纯函数`

**Files**:Create `lib/debt/domain/interest_rule.dart`;Create `lib/debt/domain/amortization_schedule.dart`。Test:`test/debt/domain/interest_rule_test.dart`(Create)、`test/debt/domain/amortization_schedule_test.dart`(Create)。

**Interfaces** — Produces(任务 2 至 6 使用;签名照 design.md 的 L1、L2):

```dart
enum InterestRule { period, daily }   // 编码 = 下标:0 按期,1 按日计息;取值编码经 InterestRule.code
InterestRule interestRuleFromCode(int code)
bool interestRuleApplies({required String subtype, required RecurrenceRule rule})
String interestRuleLabel(InterestRule rule)
class AmortizationRow { final int principalCents; final int interestCents; }
List<AmortizationRow> amortizationRows({
  required AmortizationMethod method, required List<DateTime> dates, required int principalCents,
  required double annualRate, required RecurrenceRule rule, required InterestRule interestRule,
  required DateTime startDate, required DateTime? lastPaidDate});
List<int> waiveInterest(List<int> interestCents, int waiverCents);
```

- `interestRuleFromCode`:编码在取值范围内按下标取;越界(负数、大于等于取值个数)当「按期」。design L1 的两句话对 2 及以上的编码各说一套(「0 以外一律按日」「越界当按期」);取值只有两个,这里定为越界当按期——未知编码回到列的缺省值,与存量行为一致。
- `interestRuleApplies`:`rule.cycle` 是月度 ∧ `rule.monthlyMode` 是按日期 ∧ `subtype` 不是 `DebtSubtypes.creditCard` ∧ 不是 `DebtSubtypes.cardLoan`。间隔不影响;到期一次还本付息也适用。
- `interestRuleLabel`:「按期」「按日计息」。
- `amortizationRows` 的步骤照 design L2,下面几处是本计划钉死的:
  - 锚 = `lastPaidDate`,没有就是 `startDate`;起息日 = `lastPaidDate`,没有就是起始日的次日(`DateTime.utc(年, 月, 日 + 1)`,按日历加一天,不加 24 小时)。
  - 每期计息年数:按期 → 每期都是 `periodYears(rule)`;按日 → 第 i 期 = (本期还款日 − 上一期还款日)的天数 ÷ 360,第 1 期的「上一期还款日」是起息日。按日的天数 = 两个日期各取年月日组成 `DateTime.utc` 后相减的 `inDays`(只取年月日,不做时区换算)。每期利率 = 年利率 × 该期计息年数。
  - 等额本息:各期计息年数都相同 → 现有闭式公式(幂用连乘;年数对应的利率为 0 时是本金 ÷ 期数);不同 → 固定还款额 = 本金 ÷ 各期折现因子之和(逐期累乘 1 ÷ (1 + 每期利率)),四舍五入到分。之后逐期:利息 = (剩余本金 × 该期利率) 取整,本金 = 还款额 − 利息,最后一期本金 = 剩余本金。
  - 到期一次还本付息只有一期,取最后一个日期。按期分支的表达式逐字保留:月度 `monthsBetween(锚, 到期日) / 12.0`;其余周期 `天数差 / 365`(照旧直接用两个日期相减,数据层的日期本来就是 UTC 零点),不大于 0 时 `periodYears(rule) * 期数`;利息 = (本金 × 年利率 × 年数) 取整。按日 → (到期日 − 起息日) ÷ 360,天数照上面化成 UTC 年月日再相减。
  - 「取整」是四舍五入到分(`round`);`dates` 为空 → 空表。
- `waiveInterest`:从最早一期起依次扣减、逐期触底、余量后移;返回新列表,不改入参;减免不大于 0 → 原样。

**Tests**

```dart
// interest_rule_test.dart
test('编码读写:0 按期、1 按日计息;越界当按期', () {
  expect(interestRuleFromCode(0), InterestRule.period);
  expect(interestRuleFromCode(1), InterestRule.daily);
  for (final c in [-1, 2, 99]) { expect(interestRuleFromCode(c), InterestRule.period, reason: '$c'); }
  for (final r in InterestRule.values) { expect(interestRuleFromCode(r.code), r); }
});
test('名称', () { expect(interestRuleLabel(InterestRule.period), '按期'); expect(interestRuleLabel(InterestRule.daily), '按日计息'); });
test('interestRuleApplies:月度按日期的普通借款与借出款为真(每 N 个月也是)', () {
  // subtype 取 DebtSubtypes.creditLoan 与 ReceivableSubtypes.business;interval 1 与 3
});
test('interestRuleApplies:这些情形为假', () {
  // 每周;每年;自定义每 N 天;月度第几个星期几;DebtSubtypes.creditCard;DebtSubtypes.cardLoan
});
```

```dart
// amortization_schedule_test.dart
// DateTime d(String s) => DateTime.parse('${s}T00:00:00Z');
// RecurrenceRule rule({int interval = 1, int billingDay = 0}) => 月度、按日期;
// List<DateTime> dates(String start, int n, {int billingDay = 0}) => scheduleDatesFrom(rule(billingDay: billingDay), d(start), d(start), n);
// 微粒贷参数:本金 1000000 分、年利率 0.144、起始 2026-12-05、24 期、每月 10 日还款
group('按日计息的金额(spec FR-2 至 FR-6、F75 FR-3 的修改)', () {
  test('等额本息·微粒贷:第 1 至 23 期各 483.76,首期 140.00 / 343.76,第 24 期 483.87', () {
    final r = amortizationRows(method: AmortizationMethod.equalPrincipalInterest, dates: dates('2026-12-05', 24, billingDay: 10),
        principalCents: 1000000, annualRate: 0.144, rule: rule(), interestRule: InterestRule.daily,
        startDate: d('2026-12-05'), lastPaidDate: null);
    expect(r, hasLength(24));
    expect((r[0].principalCents, r[0].interestCents), (34376, 14000));
    expect((r[1].principalCents, r[1].interestCents), (36402, 11974));
    expect((r[2].principalCents, r[2].interestCents), (37969, 10407));
    for (var i = 0; i < 23; i++) { expect(r[i].principalCents + r[i].interestCents, 48376, reason: '第 ${i + 1} 期'); }
    expect((r[23].principalCents, r[23].interestCents, r[23].principalCents + r[23].interestCents), (47813, 574, 48387));
    expect(r.fold(0, (a, e) => a + e.principalCents), 1000000);
    expect(r.fold(0, (a, e) => a + e.interestCents), 161035);
  });
  test('等额本息·还款日留空(每月 5 日,首期 30 天):每期 482.81,首期利息 120.00,第 24 期 482.83', () {
    // dates('2026-12-05', 24):第 1 至 23 期 本金 + 利息 == 48281;r[0].interestCents == 12000;末期 == 48283
  });
  test('等额本金:首期 416.67 / 140.00 / 556.67;第 24 期 421.59;利息合计 1,537.66', () {
    // (41667, 14000);(41667, 11883);(41667, 10267);(41659, 500);Σ利息 153766
  });
  test('先息后本:140.00、124.00、112.00、第 5 期 120.00;第 24 期 10,120.00;利息合计 2,940.00', () {
    // 前 23 期本金 0;利息 [14000, 12400, 11200, 12400, 12000];末期 (1000000, 12000);Σ利息 294000
  });
  test('到期一次还本付息:364 天,利息 1,456.00;同一笔按期是 1,440.00', () {
    // dates = [d('2027-12-05')]:按日 (1000000, 145600);按期 (1000000, 144000)
  });
  test('年利率 0:利息 0,本金 416.67,第 24 期 416.59', () {});
  test('还款日 31 遇到短月:日期落在月末,利息 43.00、31.00、30.00、31.00、30.00、31.00', () {
    // 2027-01-15 借、先息后本 6 期、3.6%:dates('2027-01-15', 6, billingDay: 31) == ['2027-02-28', '2027-03-31', '2027-04-30', '2027-05-31', '2027-06-30', '2027-07-31']
    // 利息 == [4300, 3100, 3000, 3100, 3000, 3100](天数 43、31、30、31、30、31)
  });
  test('月末借款、还款日 1 号:首期 0 天利息 0.00,第 2 期 28 天利息 112.00', () {
    // 2026-01-31 借、先息后本 3 期、14.4%:dates == ['2026-02-01', '2026-03-01', '2026-04-01'];利息 == [0, 11200, 12400]
  });
  test('闰年与天数合计:第 15 期(2028-03-10)29 天,24 期合计 735 天', () {
    // 先息后本:第 15 期利息 11600;Σ利息 294000 == 735 天 × 4.00
  });
  test('有已还期次:起息日是最后一个已还期次的还款日(spec FR-10 的两组数)', () {
    // 还过 1 期(按期建的,本金 36202)后改按日:dates 取第 2 至 24 期,principalCents 963798,lastPaidDate d('2027-01-10')
    //   → 第 1 行 (36334, 11951)、第 2 行利息 10388、末行 (47714, 573);本金合计 963798
    // 按日建的改利率 10.8%:principalCents 965624 → 第 1 行 (37748, 8980)、第 2 行利息 7794、末行 (46309, 417)
  });
});
group('按期计息与改动前逐位相同', () {
  // 参照:_oldEqualInstallment、_oldEqualPrincipal、_oldInterestFirst、_oldLumpSum 四个函数,把改动前
  // debt_local_ds.dart 里的四个私有算法原样抄进测试文件(只在这里用,不进 lib)。
  test('四种还款方式 × 网格参数,与改动前的算法逐位相同', () {
    // 周期:每月、每 3 个月、每周、每年、自定义每 45 天、每月第几个星期几;期数 1、3、24;本金 999999、1000000、1234567 分;
    // 年利率 0、0.036、0.144;到期一次还本付息另跑到期日与起始日相差不足一个月(月数至少为 1)与有已还期次(锚后移)两种情形
    // 逐期 expect(本金) 与 expect(利息) 相同
  });
  test('微粒贷参数按期:首期 362.02 / 120.00,第 24 期 482.03', () {
    // 首期 (36202, 12000);第 1 至 23 期合计 48202;末期 (47631, 572)
  });
});
test('本地时区的日粒度日期与 UTC 日期结果相同', () {
  // startDate: DateTime(2026, 12, 5)(非 UTC),dates 也用本地时区的 DateTime;按日计息,输出与全 UTC 的那次逐位相同
});
test('空日期返回空表', () {});   // 四种还款方式各一次
group('waiveInterest', () {
  test('从最早一期依次扣、逐期触底、余量后移;不改入参', () {
    final src = [100, 200, 300];
    expect(waiveInterest(src, 250), [0, 150, 300]);
    expect(src, [100, 200, 300]);
    expect(waiveInterest(src, 0), [100, 200, 300]);
  });
  test('减免超过利息总额:全部触底为 0', () { expect(waiveInterest([100, 200], 9999), [0, 0]); });
});
```

## Task 2 — 存储:列、迁移 v17、实体字段、数据包、镜像重建

- [x] 提交:`feat(debt): F76(2/6) 存储 — interest_rule 列、迁移 v17、实体字段、数据包与镜像重建`

**Files**:Modify `lib/core/localdb/tables/debt_tables.dart`(L21–22 之后加一列);Modify `lib/core/localdb/app_database.dart`(L150 `schemaVersion`;L301–304 之后加一步);重新生成 `lib/core/localdb/app_database.g.dart`;Modify `lib/debt/domain/entities/debt_entity.dart`(构造参数 L25 旁、字段 L71 旁、`props` L144);Modify `lib/debt/data/debt_local_ds.dart`(`_toEntity`,L1448 旁一行);Modify `lib/core/localdb/envelope_codec.dart`(L122–123)、`lib/core/localdb/envelope_row_codec.dart`(L126–127);Modify `lib/binding/data/mirror_mappers.dart`(L100–105、L131–135)、`lib/binding/data/bound_mirror.dart`(L165–181)。Test:Create `test/core/localdb/schema_v17_migration_test.dart`;Create `test/debt/data/debt_interest_rule_test.dart`(本任务只放第一条);Modify `test/core/localdb/envelope_codec_test.dart`(`debtRowToEnvelope` 组,L228;L230 的 `db.Debt(` 补 `interestRule:`)、`test/binding/data/debt_card_limit_flag_sync_test.dart`(`BoundMirror` 组;L164 的 `db.Debt(` 补 `interestRule:`)。

**Interfaces** — Consumes:任务 1 的 `InterestRule`、`interestRuleFromCode`。Produces:

```dart
IntColumn get interestRule => integer().withDefault(const Constant(0))();   // debts 表:0 按期,1 按日计息
// Debt 实体:构造参数 InterestRule interestRule = InterestRule.period,加进 props
// 数据包导出:'InterestRule': d.interestRule(整数编码)
// 数据包导入:有这个键 → Value(编码);没有键 → 不设这一列(与本机现值保留的既有做法一致)
db.DebtsCompanion mirrorDebtToRow(Debt d, {bool? countsTowardCardLimit, int? billingDay, int? flatFeeCents, InterestRule? interestRule});
```

- 迁移:`schemaVersion` 17;`if (from < 17) { await _addColumnIfAbsent(debts, debts.interestRule); }`。存量行取默认 0(按期),不回填。
- `_toEntity`:`interestRule: interestRuleFromCode(r.interestRule)`。
- `mirrorDebtToRow`:传了写编码,没传不设这一列;`_refreshDebts` 传 `interestRule: local == null ? null : interestRuleFromCode(local.interestRule)`(本机没有的行取列缺省)。
- 重新生成之后的数据类 `db.Debt` 把非空字段都列为必填,所以上面两个测试里的 `db.Debt(` 要补 `interestRule:`。

**Tests**

```dart
// schema_v17_migration_test.dart(机制照 schema_v13_migration_test:当前结构建库并写入数据 → ALTER TABLE debts DROP COLUMN interest_rule → 回拨 user_version 16 → 重开)
test('v16→v17 迁移:debts 多出 interest_rule 列,存量行是 0,期表零丢失', () {
  // 迁移前插入一行债务、两行期次;重开后 schemaVersion == 17,那一行的 interest_rule == 0,期次仍是两行
});
test('迁移幂等:重复启动无副作用', () {});
// debt_interest_rule_test.dart(夹具照 debt_repayment_day_test 的 setUp:内存库、DebtLocalDataSource、一个现金账户和一个贷款账户)
test('列里是 1 的行,读出来是「按日计息」;0 是「按期」', () {});   // 经 debtDao 写 interest_rule 后 get
// envelope_codec_test.dart
test('债务行数据包带 InterestRule,往返保留;导入有键写值、没键不设这一列', () {
  // final row = db.Debt(interestRule: 1, …);final back = debtRowFromEnvelope(debtRowToEnvelope(row, []));
  // expect(debtRowToEnvelope(row, [])['InterestRule'], 1);expect(back.interestRule.value, 1)
  // debtRowFromEnvelope({… 同一组键,去掉 InterestRule}).interestRule.present == false   // 旧备份、服务端下发的行
});
// debt_card_limit_flag_sync_test.dart
test('重建行保留本机的计息规则;服务端新行是 0', () {
  // 本机一行 interest_rule = 1;服务端实体不带这一项(缺省按期)→ 触发 BoundMirror 重建
  // expect(那一行.interest_rule, 1);本机没有的行重建后是 0
});
```

## Task 3 — 数据层、仓库、状态层

- [x] 提交:`feat(debt): F76(3/6) 数据层 — 期表金额改用共用计算,创建与编辑带上计息规则`

**Files**:Modify `lib/debt/data/debt_local_ds.dart`——`applyInterestWaiver` L36–50、`create` L119–301(签名;L179–209 写列;L215–233 生成期表)、`update` L307–497(签名 L331 之后;L350–380 新规则与重排判定;L395–416 起息日与重排;L436–470 写回)、引擎 L1114–1364(`_generateSchedule`、`_generateFutureSchedule`、`_buildEntries`、`_interestFirst`、`_lumpSum`、`_equalPrincipal`、`_equalInstallment`、`_pow` 收成「排日期 → `amortizationRows` → 拼成期次行」);Modify `lib/debt/domain/repositories/debt_repository.dart`(L37、L74 旁)、`lib/debt/data/debt_repository_impl.dart`(L103、L167、L197、L251)、`lib/debt/presentation/bloc/debt_event.dart`(`CreateDebtParams` L53 / L98 / L134;`UpdateDebtParams` L171 / L208 / L215)、`lib/debt/presentation/bloc/debt_bloc.dart`(L103、L146)。Test:Modify `test/debt/data/debt_interest_rule_test.dart`、`test/debt/data/debt_repository_impl_test.dart`、`test/debt/presentation/bloc/debt_bloc_test.dart`、`test/template/data/template_repository_impl_test.dart`、`test/template/data/offline_routing_test.dart`。

**Interfaces** — Consumes:任务 1 全部;任务 2 的列与 `interestRuleFromCode`。Produces(任务 4、5 使用):

- `DebtLocalDataSource.create({…, InterestRule interestRule = InterestRule.period})`:写入新列,并交给共用计算。
- `DebtLocalDataSource.update({…, InterestRule? interestRule})`:空 = 不改这一列,非空 = 写入。
- `DebtRepository.create({…, InterestRule interestRule = InterestRule.period})`、`DebtRepository.update({…, InterestRule? interestRule})`:实现里只透传本地数据层,远端调用不带它。
- `CreateDebtParams.interestRule`(`InterestRule`,缺省按期)、`UpdateDebtParams.interestRule`(`InterestRule?`,缺省空),各加进 `props`;`DebtBloc` 原样透传。

数据层的规则(design L4、ADR-6):

- `create`:卡贷的固定手续费排期(`flatFeeCents > 0`)不走共用计算,原样保留。
- `update`:新规则 = 传入值,没传取库中现值;重排判定在现有各项之外加「新规则与库中不同」;传了才写这一列。重排时 `lastPaidDate` = 冻结期次里最晚的还款日(冻结判定与排序沿用现有代码;没有冻结期次传空),`startDate` = 起始日的 UTC 年月日。
- 引擎收拢后行为不变的部分:摊销方式下标越界仍按等额本息(现有 `default` 分支);期次行的 `paidCents: 0`、`paid: false` 照旧。
- `applyInterestWaiver` 对外的名字、参数、结果不变,内部改为「取各期利息 → `waiveInterest` → 写回」。
- 替身:替身按命名参数的完整集合匹配。实现里显式传了 `interestRule:` 的调用,它对应的 `when` / `verify` 都要补 `interestRule: any(named: 'interestRule')`,用到 `any` 的测试文件在 `setUpAll` 里 `registerFallbackValue(InterestRule.period)`。本任务涉及:`debt_repository_impl_test.dart`(用 `_MockLocal` 的那条)、`debt_bloc_test.dart`、`template_repository_impl_test.dart`、`offline_routing_test.dart`——都加在 `billingDay` 那一项旁边。两张表单的测试在本任务里不动(表单到任务 4、5 才传这一项)。

**真库副本差分(NFR-2;一次性,不进仓库)**

1. **改引擎之前**先取基线:拷贝真库(连同 `-wal`、`-shm`)到 `syfinance/.tmp_forensics/f76_loan_survey/realdb/`,留一份原样副本。写临时测试 `test/_tmp_f76_realdb_diff_test.dart`:从原样副本复制出一份数据库并打开;对每一笔债务与债权读出参数(分类、本金、年利率、摊销方式、周期五项、还款日、减免、固定手续费、期数 = 期表行数),在一个内存库里逐笔调 `DebtLocalDataSource.create`(`restructureOnly: true`、不带到账账户;按期数与按到期日各跑一遍;卡贷固定手续费的两种首期锚点各跑一遍),再把副本上每一笔非卡贷债务用同样的参数走一遍 `update` 触发重排;把新建的期表和重排后的期表(日期、本金、利息、应还金额)写成 `old.json`。某一笔抛错就把错误文字记进去。
2. 引擎改完后同一份测试再跑一遍得 `new.json`,脚本比对 `old.json` 与 `new.json`,差异必须是 0。
3. 比对完删除临时测试和两份 JSON。临时测试只用两个版本都有的参数,不传 `interestRule`。

**Tests**(`debt_interest_rule_test.dart`;`makeLoan` 照下面)

```dart
// Future<Debt> makeLoan({InterestRule interestRule = InterestRule.period, int billingDay = 0, required DateTime due}) => debts.create(
//     accountId: 'acc-loan', counterparty: '微粒贷', interestRate: 0.144, amortizationIndex: 0,
//     startDate: DateTime.utc(2026, 12, 5), dueDate: due, totalPrincipalCents: 1000000,
//     type: DebtType.borrowedIn, billingDay: billingDay, interestRule: interestRule);
test('create 带按日计息、还款日 10:落库期表就是微粒贷验收数字', () {
  // due 2028-12-10:首期 2027-01-10 (34376, 14000, 48376);第 2 期 (36402, 11974, 48376);第 24 期 2028-12-10 (47813, 574, 48387)
  // 本金合计 1000000、利息合计 161035;返回的实体 interestRule == InterestRule.daily
});
test('关闭后重新打开:计息规则仍是按日计息', () {});   // 临时文件库
test('按期的贷款期表不变:每期 482.02,第 24 期 482.03', () {});   // makeLoan(billingDay: 10, due: 2028-12-10)
test('update 改成按日计息(没有已还期次):整表重排', () {});   // 按期建的 → update(interestRule: daily):结果与上一条 create 的一样
test('还过一期后从按期改成按日:第 1 期原样,未还 23 期按新规则重排(FR-10)', () {
  // 按期建(还款日 10),第 1 期标已还;update(interestRule: InterestRule.daily)
  // 第 1 期 (36202, 12000, 48202) 的 id、日期、金额不变;第 2 期 2027-02-10 (36334, 11951, 48285);第 3 期利息 10388;第 24 期 (47714, 573, 48287)
  // 23 期本金合计 963798
});
test('按日计息的贷款改利率 10.8%,第 1 期已还:第 2 期 467.28,第 3 期利息 77.94,第 24 期 467.26', () {});
test('规则没变只改名称:期表各行的 id 与金额都不变(已还 3 期)', () {});   // 按日的贷款;update(interestRule: InterestRule.daily, counterparty: …)
test('update 不传 interestRule:这一列不变,期表不重排', () {});   // 按日的贷款只改 counterparty:列仍是 1,行 id 不变
test('最后一个已还期次被手工改过日期:重排首期的天数从它算起', () {
  // 按日、还款日 10;把第 1 期的日期改成 2027-01-20 并标已还;update(interestRate: 0.108)
  // 第 2 期 2027-02-10 的利息 6083(21 天);要是按期次序号推会得到 8980
});
test('卡贷编辑只改名称:账单日、固定手续费和期表都不变(NFR-3)', () {});   // 夹具照 debt_local_ds_test 的「卡贷 F48」组
test('普通贷款改成卡贷分类并传按期:规则清成按期,未还期次按普通摊销重排', () {});   // 列是 0;首期 2027-01-05 (36202, 12000)
test('卡贷改成普通分类并选按日:规则存下来,期表不重排', () {});   // 列是 1;期表各行的 id 与金额不变
// debt_repository_impl_test.dart
test('F76:create / update 的 interestRule 只透传到本地 DS', () {});   // 游客路由:本地库里的列是传入值;绑定且在线:远端数据源的签名上没有这一项
// debt_bloc_test.dart
test('CreateDebtRequested / UpdateDebtRequested 带的 interestRule 原样传给仓库', () {});
```

## Task 4 — 共用文案与借款表单

- [x] 提交:`feat(debt): F76(4/6) 借款表单 — 计息规则选择卡、日息提示、预览同源`

**Files**:Create `lib/debt/presentation/widgets/interest_rule_field.dart`;Modify `lib/debt/presentation/pages/debt_form_page.dart`——状态(L109–119)、initState(L208 `_amortization` 回填之后)、`_repaymentDayLocked` L403、`_computePreview` L693–847 与 `_applyWaiver` L850、`_pow` L860、`_submit`(L1007–1009 旁、L1111 旁)、`_advancedChildren`(L1865–1901)。Test:Create `test/debt/presentation/widgets/interest_rule_field_test.dart`;Modify `test/debt/presentation/pages/debt_form_page_test.dart`(末尾加一组 `F76 计息规则`;既有的 11 处 `any(named: 'billingDay')` 旁边补 `interestRule: any(named: 'interestRule')`,并登记兜底值)。

**Interfaces** — Consumes:任务 1 的 `InterestRule`、`interestRuleApplies`、`amortizationRows`、`waiveInterest`;任务 3 的两个参数类的 `interestRule`;`Debt.interestRule`。Produces(任务 5 复用):

```dart
class InterestRuleOption { final InterestRule rule; final IconData icon; final String label; final String desc; }
const List<InterestRuleOption> kInterestRuleOptions;
const String kInterestRuleNotApplyNote = '仅每月周期支持按日计息,当前按「按期」计算';
const String kInterestRuleOnlineNote = '登录在线模式下暂不支持设置计息规则';
/// 「年利率」框下的小字提示。daily 为真 → 「日息 X% · 年利率 ÷ 360」(X = 年利率 ÷ 360,至多 4 位小数、去掉末尾的 0;
/// rateText 空着或不是数字 → 「日息 = 年利率 ÷ 360」);否则 → fallbackHint。
String interestRateHint({required bool daily, required String rateText, required String fallbackHint});
```

- 两个选项:`(rule: period, label: '按期', desc: '年利率 ÷ 12 · 每期相同')`、`(rule: daily, label: '按日计息', desc: '年利率 ÷ 360 · 按实际天数')`。图标照原型 v24 的图标语义(按期是日历,按日计息是太阳),与 `_amortizationIcon` 取同一个包:`LucideIcons.calendar`、`LucideIcons.sun`。

借款表单的改动(design L5、ADR-5、ADR-8、ADR-10):

- 新状态 `InterestRule _interestRule = InterestRule.period`;编辑时预填 `e.interestRule`。
- 每帧三个值:`_interestRuleApplies` = `interestRuleApplies(subtype: _subtypeKey, rule: _rule)`;`_effectiveInterestRule` = 适用时取 `_interestRule`,否则 `InterestRule.period`;`_repaymentDayLocked` 改名 `_localFieldLocked`,还款日与计息规则共用。
- 预览的非卡贷分支:`amortizationRows(…, lastPaidDate: null)` → `waiveInterest(各期利息, _waiverCents())` → 金额由分转成元。标签不变。等额本息的标题数 = 首期本金 + 首期减免前的利息;等额本息与先息后本的行里利息是减免后的;等额本金的标题数 = 首期本金 + 首期减免后的利息;一次性的利息是减免后的;行里的本金是算出来的本金(减免只减利息,与保存后的期表同一做法);总利息 = 减免后合计,总还款 = 本金 + 总利息。`_applyWaiver`、`_pow` 从表单里删掉。
- 位置与形态:`_advancedChildren` 的非卡贷分支,「年利率」之后插一个 `_ODField(label: '计息规则', required: true, hint: …)`,里面是 `_ResponsiveRadioRow` + 两张 `_RadioCard`(`key: ValueKey('interestRule-${rule.name}')`)。灰显 = 两张卡的 `onTap` 传空、外层 `Opacity(0.55)`:周期不适用时两张都灰显、按「按期」显示选中、提示 `kInterestRuleNotApplyNote`;登录在线时显示已有的值、提示 `kInterestRuleOnlineNote`;两者同时成立时提示不适用原因句;都不成立时没有提示。`_interestRuleApplies` 为假且原因是分类(卡贷、信用卡分期)时整个不显示。
- 「年利率」的 hint 换成 `interestRateHint(daily: _effectiveInterestRule == InterestRule.daily, rateText: _rateCtrl.text, fallbackHint: '亲友无息借款可填 0')`。
- 改选择:`_markDirty()` + `setState`。
- 提交(ADR-6 的表):新建 → `interestRule: _effectiveInterestRule`;编辑 → 现在是卡贷时,原分类也是卡贷就不传(null),否则传「按期」;现在不是卡贷 → 传生效规则。

**Tests**

```dart
// interest_rule_field_test.dart
test('两个选项的文案', () {
  expect(kInterestRuleOptions.map((o) => '${o.label} · ${o.desc}'), ['按期 · 年利率 ÷ 12 · 每期相同', '按日计息 · 年利率 ÷ 360 · 按实际天数']);
});
test('两串原因句', () {
  expect(kInterestRuleNotApplyNote, '仅每月周期支持按日计息,当前按「按期」计算');
  expect(kInterestRuleOnlineNote, '登录在线模式下暂不支持设置计息规则');
});
test('interestRateHint:按日计息时给日息', () {
  expect(interestRateHint(daily: true, rateText: '14.4', fallbackHint: 'F'), '日息 0.04% · 年利率 ÷ 360');
  expect(interestRateHint(daily: true, rateText: '7.2', fallbackHint: 'F'), '日息 0.02% · 年利率 ÷ 360');
  expect(interestRateHint(daily: true, rateText: '24', fallbackHint: 'F'), '日息 0.0667% · 年利率 ÷ 360');
  expect(interestRateHint(daily: true, rateText: '3.6', fallbackHint: 'F'), '日息 0.01% · 年利率 ÷ 360');
  expect(interestRateHint(daily: true, rateText: '0', fallbackHint: 'F'), '日息 0% · 年利率 ÷ 360');
  expect(interestRateHint(daily: true, rateText: '', fallbackHint: 'F'), '日息 = 年利率 ÷ 360');
  expect(interestRateHint(daily: true, rateText: 'abc', fallbackHint: 'F'), '日息 = 年利率 ÷ 360');
  expect(interestRateHint(daily: false, rateText: '14.4', fallbackHint: 'F'), 'F');
});
```

```dart
// debt_form_page_test.dart —— group('F76 计息规则');夹具照 F75 那一组(loan(…)、stubCommon、pumpForm);
// 预览金额读 AmortizationPreview 的 preview 数据(单位是元),不读界面上的取整文字
testWidgets('新建信用贷款:计息规则排在年利率与摊还方法之间,默认选「按期」,年利率提示是原文', () {
  // interestRule-period、interestRule-daily 各一处;find.text('计息规则') 一处
  // dy(rateField) < dy(计息规则 标签) < dy(amortization-equalPrincipalInterest);find.text('亲友无息借款可填 0') 一处
});
testWidgets('选「按日计息」:年利率下出现「日息 0.04% · 年利率 ÷ 360」;利率改成 7.2 变 0.02%', () {});
testWidgets('预览联动:按期月供 482;选按日计息并填还款日 10 → 月供 484、首期利息 140', () {});
testWidgets('保存:interestRule 传按日计息', () {});   // verify(() => debtRepo.create(…, interestRule: InterestRule.daily, …)).called(1)
testWidgets('选卡贷或信用卡分期:不出现计息规则的选择,保存传按期', () {});   // tapScenario(t, 'cc') 之后、pickMore(t, 'credit_card') 之后
testWidgets('周期是每周(编辑态):两张卡灰显、按「按期」显示选中、原因句出现;保存传按期', () {});   // existing 的规则是每周
testWidgets('先选按日计息再把周期改成每周:两张卡灰显、按「按期」显示选中、原因句出现,预览回到按期;改回每月,按日计息还在', () {
  // 经 ValueKey('debtRuleEntry') 打开周期编辑器 → 选「每周」→「确定」(点落空时用 tapAt);保存 → debtRepo.create(interestRule: InterestRule.period, billingDay: 0, …)
});
testWidgets('先选按日计息再把分类改成卡贷:选择不出现,保存传按期', () {});
testWidgets('编辑回显:库里是按日计息,打开就是选中状态,带日息提示', () {});
testWidgets('编辑:按期改成按日并保存 → repo.update 收到 interestRule 按日计息', () {});
testWidgets('编辑卡贷:不传 interestRule', () {});   // 卡贷 → 卡贷
testWidgets('编辑时把普通债务改成卡贷:interestRule 传按期', () {});
testWidgets('登录在线:两张卡灰显并写明原因;已有值照常提交;游客态可改', () {
  // GetIt 注册 SessionModeTracker()..isGuest = false:新建 → 原因句一处,保存 → create(interestRule: InterestRule.period, …)
  //   编辑一笔按日计息的贷款 → 保存 → update(interestRule: InterestRule.daily, …);isGuest = true → 原因句不存在
});
testWidgets('利息减免:预览只减利息、不动本金,与保存后的期表同一做法', () {
  // 年利率 14.4、按期、减免 200:首期行 362.02 / 0;第 2 期利息 35.66;第 3 期利息 111.26;总利息 1368.49
});
```

## Task 5 — 借出款表单

- [x] 提交:`feat(debt): F76(5/6) 借出款表单 — 计息规则选择卡与预览同源`

**Files**:Modify `lib/debt/presentation/pages/receivable_form_page.dart`——initState(L183 `_amortization` 回填之后)、`_repaymentDayLocked` L313、`_computePreview` L350–471 与 `_pow` L473、`_submit`(L543 旁、L573 旁)、`_amountRateFields` L1069–1128。Test:Modify `test/debt/presentation/pages/receivable_form_page_test.dart`(末尾加一组 `F76 计息规则`;既有的 5 处 `any(named: 'billingDay')` 旁边补 `interestRule: any(named: 'interestRule')`,并登记兜底值)。

**Interfaces** — Consumes:任务 1;任务 3 的参数;任务 4 的 `kInterestRuleOptions`、两串原因句、`interestRateHint`。做法与任务 4 相同,只有三处不同:

- 没有卡贷分支:`_effectiveInterestRule` 一处;预览不过减免;新建和编辑都传 `interestRule: _effectiveInterestRule`。
- 位置:`_ODGrid2([借出本金, 年利率])` 那一行之后、「摊还方法」之前,单独一行。
- `applies` 同样用 `interestRuleApplies(subtype: _subtypeKey, rule: _rule)`(借出款的分类不会是卡贷或信用卡分期,判断照做,保持两张表单同一套写法)。

**Tests**(夹具照该文件 F75 那一组:借出日 2027-01-15 的 `receivable(…)`,`receivableRuleEntry`)

```dart
testWidgets('新建借出款:计息规则在「借出本金 / 年利率」那一行下面、摊还方法上面,默认按期', () {});
testWidgets('选按日计息:日息提示出现,预览跟着变', () {});   // 借出日 2026-12-05、24 期、年利率 14.4、还款日 10:首期收款 483.76
testWidgets('保存:interestRule 传按日计息', () {});
testWidgets('周期是每周(编辑态):两张卡灰显、按「按期」显示选中、原因句出现;保存传按期', () {});
testWidgets('编辑回显按日计息;改回按期并保存:repo.update 收到按期', () {});
testWidgets('登录在线:灰显并写明原因', () {});
```

## Task 6 — 详情页信息栏一行;全链路测试

- [x] 提交:`feat(debt): F76(6/6) 详情页 — 借款信息显示计息规则;全链路测试`

**Files**:Modify `lib/core/widgets/debt_detail_widgets.dart`(`loanRows`,L1541 之后)。Test:Modify `test/debt/presentation/pages/debt_detail_page_test.dart`、`test/debt/presentation/pages/receivable_detail_page_test.dart`(各加几条);Create `test/debt/integration/interest_rule_chain_test.dart`(夹具照 `repayment_day_chain_test.dart` 的 `Rig`、`seedAccounts`、`io`;凡碰数据库的步骤放进 `runAsync`)。

**Interfaces** — Consumes:任务 1 的 `interestRuleLabel`;`Debt.interestRule`。Produces:没有新签名。`loanRows` 在「摊还方法」之后加 `DebtSideRowData(k: '计息规则', v: interestRuleLabel(debt.interestRule))`,条件是 `debt.subtype` 不是 `DebtSubtypes.creditCard`、不是 `DebtSubtypes.cardLoan`。顶部概要行不变。

**Tests**

```dart
// debt_detail_page_test.dart
testWidgets('信息栏在「摊还方法」下面显示「计息规则」:按日计息', () {});   // ValueKey('sideLoanCard') 里 find.text('计息规则')、find.text('按日计息')
testWidgets('按期的贷款显示「按期」;周期是每周的普通贷款也显示「按期」', () {});
testWidgets('信用卡分期和卡贷的详情页没有这一行', () {});
// receivable_detail_page_test.dart
testWidgets('借出款详情页同样有这一行(FR-13 的债权一侧)', () {});   // 借出款(subtype 取 ReceivableSubtypes.business)带 interestRule 按日计息 → 「计息规则」「按日计息」
// interest_rule_chain_test.dart
testWidgets('新建按日计息的贷款:预览前 5 期与保存后的期表逐位相同,合计也相同(FR-9)', () {
  // 本金 10000、起始 2026-12-05、24 期、等额本息、年利率 14.4、还款日 10、按日计息
  // preview 前 5 行的本金、利息(化成分)与 headline(化成分)== schedule 对应期;totalInterest == 1610.35,totalPayment == 11610.35
});
testWidgets('编辑库里那笔微粒贷:还款日填 10、选按日计息,预览与保存后的期表相同,结果就是验收数字', () {
  // 种一笔按期建的微粒贷(起始 2026-12-05、到期 2028-12-05、24 期、14.4%)→ 打开编辑 → 还款日 10、按日计息 → 预览首行 343.76 / 140.00 → 保存
  // 保存后 schedule[0] == (34376, 14000, 48376)、schedule[23] == 2028-12-10 的 (47813, 574, 48387);库里的 interest_rule == 1
});
testWidgets('新建按日计息的借出款(U-3):预览与保存一致', () {});
```

---

## 任务做完之后

1. 注释检查:新文件、新函数都有中文注释。
2. 行为不变的小整理:只做与既有约定对齐的改动;同一约定在多个任务里都被违反时,先停下报告,不自行扩大改动。
3. F75 规格([../f75-repayment-day/spec.md](../f75-repayment-day/spec.md))的 FR-3 标题下加一行日期注记,指向本票 spec 的 MODIFIED Requirements(随文档提交)。
4. 终检并各留一次输出:全量 `flutter test`(失败数不多于基线的 3 条存量失败,且仍是那 3 条)、`flutter analyze`(不高于 468)、`git diff main -- yucai/server` 为空。
5. 文档提交:`code-plan.md` 的勾选与 `code-ledger.md`。
6. 合并之后(收口时做,不是本计划的任务):备份真库 → 重启开发版 app(结构版本升到 17)→ 用户在应用里把微粒贷编辑为「还款日 10 + 按日计息」,核对第 1 至 23 期各 483.76。

## 需求 ↔ 任务 ↔ 测试

| 需求 | 任务 | 证明测试 |
|---|---|---|
| F75 FR-3 的修改(金额是否随还款日变化) | 1、3、4 | 领域「还款日留空 482.81」;数据层「create 带按日计息、还款日 10」;表单「预览联动」 |
| FR-1 取值与默认值 | 1、2、3 | `interestRuleFromCode` 两条;迁移「存量行是 0」;数据层「关闭后重新打开」 |
| FR-2 当期天数 | 1 | 领域组里的短月、月末借款、闰年三条 |
| FR-3 至 FR-6 四种还款方式 | 1、3 | 领域组五条;数据层「create 带按日计息」 |
| FR-7 适用范围 | 1、4 | `interestRuleApplies` 两条;表单「选卡贷或信用卡分期」「周期是每周(编辑态)」「改成每周」三条 |
| FR-8 选择与日息提示 | 4 | `interestRateHint` 一条;表单「选按日计息」一条 |
| FR-9 预览与保存一致 | 3、4、6 | 全链路三条 |
| FR-10 编辑时修改计息规则 | 3 | 数据层「还过一期后改按日」「改利率」「规则没变」三条 |
| FR-11 不丢失 | 2、3 | 迁移、数据包往返、镜像重建各一条;数据层「关闭后重新打开」 |
| FR-12 登录在线不可修改 | 4、5 | 两张表单各一条 |
| FR-13 详情页显示 | 6 | 详情页四条(借款三条、借出款一条) |
| NFR-1 质量门 | 收尾 | 全量测试、analyze、服务端零改动 |
| NFR-2 按期逐位不变 | 1、3 | 「与改动前的算法逐位相同」;真库副本差分 |
| NFR-3 范围外的行为不变 | 2、3 | 迁移零丢失;「卡贷编辑只改名称」;固定手续费排期不走共用计算 |
