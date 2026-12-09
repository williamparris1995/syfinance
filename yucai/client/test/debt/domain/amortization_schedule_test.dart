// F76 按日计息规则:逐期金额的纯计算(四种还款方式 × 两种计息规则)与利息减免。
//
// 期望值全部按 spec FR-2 至 FR-6、FR-10 与 F75 FR-3 的修改手写(单位:分),不经
// 被测函数推导。「按期与改动前逐位相同」一组把改动前 debt_local_ds.dart 里的
// 四个私有算法原样抄进测试文件当参照(只在这里用,不进 lib)。
import 'package:flutter_test/flutter_test.dart';

import 'package:yucai_client/core/recurrence/next_after.dart';
import 'package:yucai_client/core/recurrence/recurrence_rule.dart';
import 'package:yucai_client/debt/domain/amortization_schedule.dart';
import 'package:yucai_client/debt/domain/interest_rule.dart';
import 'package:yucai_client/debt/domain/value_objects.dart';

/// UTC 零点的日粒度日期。
DateTime d(String s) => DateTime.parse('${s}T00:00:00Z');

/// 月度按日期的规则;[billingDay] 大于 0 时是每月固定日还款(F75)。
RecurrenceRule rule({int interval = 1, int billingDay = 0}) =>
    RecurrenceRule(interval: interval, billingDay: billingDay);

/// 从 [start] 起排 [n] 期(与数据层同一个日期引擎)。
List<DateTime> dates(String start, int n, {int billingDay = 0}) =>
    scheduleDatesFrom(rule(billingDay: billingDay), d(start), d(start), n);

/// 一期的(本金, 利息),单位分。
typedef Row = (int principal, int interest);

// ---- 改动前 debt_local_ds.dart 的四个私有算法(参照) ----
// 原样抄录,只把「拼成期次行」换成返回 (本金, 利息)。F76 之后按期计息的贷款
// 必须与它们逐位相同。

List<Row> _oldInterestFirst(
    List<DateTime> dates, int principal, double rate, RecurrenceRule rule) {
  final n = dates.length;
  final periodRate = rate * periodYears(rule);
  final interest = (principal * periodRate).round();
  return [for (var i = 0; i < n; i++) (i == n - 1 ? principal : 0, interest)];
}

List<Row> _oldLumpSum(DateTime anchor, List<DateTime> dates, int principal,
    double rate, RecurrenceRule rule) {
  final last = dates.last;
  double years;
  if (rule.cycle == RecurrenceCycle.monthly) {
    years = monthsBetween(anchor, last) / 12.0;
  } else {
    years = last.difference(anchor).inDays / 365;
    if (years <= 0) years = periodYears(rule) * dates.length;
  }
  final interest = (principal * rate * years).round();
  return [(principal, interest)];
}

List<Row> _oldEqualPrincipal(
    List<DateTime> dates, int principal, double rate, RecurrenceRule rule) {
  final n = dates.length;
  final periodRate = rate * periodYears(rule);
  final perPeriod = principal / n;
  var remaining = principal.toDouble();
  final out = <Row>[];
  for (var i = 0; i < n; i++) {
    final interest = (remaining * periodRate).round();
    final principalPart = i == n - 1 ? remaining.round() : perPeriod.round();
    out.add((principalPart, interest));
    remaining -= principalPart;
  }
  return out;
}

double _oldPow(double base, int exp) {
  var r = 1.0;
  for (var i = 0; i < exp; i++) {
    r *= base;
  }
  return r;
}

List<Row> _oldEqualInstallment(
    List<DateTime> dates, int principal, double rate, RecurrenceRule rule) {
  final n = dates.length;
  final periodRate = rate * periodYears(rule);
  final p = principal.toDouble();
  double payment;
  if (periodRate == 0) {
    payment = p / n;
  } else {
    final factor = _oldPow(1 + periodRate, n);
    payment = p * periodRate * factor / (factor - 1);
  }
  var remaining = p;
  final out = <Row>[];
  for (var i = 0; i < n; i++) {
    final interest = (remaining * periodRate).round();
    final principalPart =
        i == n - 1 ? remaining.round() : payment.round() - interest;
    out.add((principalPart, interest));
    remaining -= principalPart;
  }
  return out;
}

/// 改动前的算法按还款方式分派(对应原来的 `_buildEntries`)。
List<Row> oldRows(AmortizationMethod m, DateTime anchor, List<DateTime> ds,
        int principal, double rate, RecurrenceRule rule) =>
    switch (m) {
      AmortizationMethod.lumpSum => _oldLumpSum(anchor, ds, principal, rate, rule),
      AmortizationMethod.equalPrincipal => _oldEqualPrincipal(ds, principal, rate, rule),
      AmortizationMethod.interestFirst => _oldInterestFirst(ds, principal, rate, rule),
      AmortizationMethod.equalPrincipalInterest => _oldEqualInstallment(ds, principal, rate, rule),
    };

void main() {
  group('F76 waiveInterest', () {
    test('从最早一期依次扣、逐期触底、余量后移;不改入参', () {
      // 250 = 第一期 100 全扣 + 第二期扣 150(剩 50);第三期不动。
      final src = [100, 200, 300];
      expect(waiveInterest(src, 250), [0, 50, 300]);
      expect(src, [100, 200, 300]);
      expect(waiveInterest(src, 0), [100, 200, 300]);
    });

    test('减免超过利息总额:全部触底为 0', () {
      expect(waiveInterest([100, 200], 9999), [0, 0]);
    });
  });

  group('F76 按日计息的金额(spec FR-2 至 FR-6、F75 FR-3 的修改)', () {
    const ei = AmortizationMethod.equalPrincipalInterest;
    const ep = AmortizationMethod.equalPrincipal;
    const ifirst = AmortizationMethod.interestFirst;
    const lump = AmortizationMethod.lumpSum;
    final start = d('2026-12-05');

    /// 微粒贷参数的各期还款日(起始 2026-12-05、每月 10 日)。
    List<DateTime> wd(int n) => dates('2026-12-05', n, billingDay: 10);

    /// 微粒贷参数(本金 1,000,000 分、年利率 14.4%、起始 2026-12-05)下按日计息
    /// 的一次计算;[rate]、[principal]、[lastPaidDate] 可改。
    List<AmortizationRow> rows(AmortizationMethod m, List<DateTime> ds,
            {double rate = 0.144,
            int principal = 1000000,
            DateTime? lastPaidDate,
            DateTime? startDate}) =>
        amortizationRows(
            method: m,
            dates: ds,
            principalCents: principal,
            annualRate: rate,
            rule: rule(),
            interestRule: InterestRule.daily,
            startDate: startDate ?? start,
            lastPaidDate: lastPaidDate);

    test('等额本息·微粒贷:第 1 至 23 期各 483.76,首期 140.00 / 343.76,第 24 期 483.87', () {
      final r = amortizationRows(
          method: AmortizationMethod.equalPrincipalInterest,
          dates: dates('2026-12-05', 24, billingDay: 10),
          principalCents: 1000000,
          annualRate: 0.144,
          rule: rule(),
          interestRule: InterestRule.daily,
          startDate: d('2026-12-05'),
          lastPaidDate: null);
      expect(r, hasLength(24));
      expect((r[0].principalCents, r[0].interestCents), (34376, 14000));
      expect((r[1].principalCents, r[1].interestCents), (36402, 11974));
      expect((r[2].principalCents, r[2].interestCents), (37969, 10407));
      for (var i = 0; i < 23; i++) {
        expect(r[i].principalCents + r[i].interestCents, 48376, reason: '第 ${i + 1} 期');
      }
      expect(
          (r[23].principalCents, r[23].interestCents, r[23].principalCents + r[23].interestCents),
          (47813, 574, 48387));
      expect(r.fold(0, (a, e) => a + e.principalCents), 1000000);
      expect(r.fold(0, (a, e) => a + e.interestCents), 161035);
    });

    test('等额本息·还款日留空(每月 5 日,首期 30 天):每期 482.81,首期利息 120.00,第 24 期 482.83', () {
      final r = rows(ei, dates('2026-12-05', 24));
      expect(r, hasLength(24));
      expect(r[0].interestCents, 12000);
      for (var i = 0; i < 23; i++) {
        expect(r[i].principalCents + r[i].interestCents, 48281, reason: '第 ${i + 1} 期');
      }
      expect(r[23].principalCents + r[23].interestCents, 48283);
    });

    test('等额本金:首期 416.67 / 140.00,第 24 期 421.59,利息合计 1,537.66', () {
      final r = rows(ep, wd(24));
      expect((r[0].principalCents, r[0].interestCents), (41667, 14000));
      expect((r[1].principalCents, r[1].interestCents), (41667, 11883));
      expect((r[2].principalCents, r[2].interestCents), (41667, 10267));
      expect((r[23].principalCents, r[23].interestCents), (41659, 500));
      expect(r.fold(0, (a, e) => a + e.interestCents), 153766);
    });

    test('先息后本:140.00、124.00、112.00、第 5 期 120.00;第 24 期 10,120.00;利息合计 2,940.00', () {
      final r = rows(ifirst, wd(24));
      expect(r.take(5).map((e) => e.interestCents), [14000, 12400, 11200, 12400, 12000]);
      expect(r.take(23).every((e) => e.principalCents == 0), isTrue);
      expect((r[23].principalCents, r[23].interestCents), (1000000, 12000));
      expect(r.fold(0, (a, e) => a + e.interestCents), 294000);
    });

    test('到期一次还本付息:364 天,利息 1,456.00;同一笔按期是 1,440.00', () {
      expect(rows(lump, [d('2027-12-05')]).single, const AmortizationRow(principalCents: 1000000, interestCents: 145600));
      final period = amortizationRows(
          method: lump,
          dates: [d('2027-12-05')],
          principalCents: 1000000,
          annualRate: 0.144,
          rule: rule(),
          interestRule: InterestRule.period,
          startDate: start,
          lastPaidDate: null);
      expect(period.single.interestCents, 144000);
    });

    test('年利率 0:利息 0,本金 416.67,第 24 期 416.59', () {
      final r = rows(ei, wd(24), rate: 0);
      expect(r.every((e) => e.interestCents == 0), isTrue);
      expect(r.take(23).every((e) => e.principalCents == 41667), isTrue);
      expect(r[23].principalCents, 41659);
    });

    test('还款日 31 遇到短月:日期落在月末,利息 43.00、31.00、30.00、31.00、30.00、31.00', () {
      // 2027-01-15 借、先息后本 6 期、年利率 3.6%(每天 1.00)
      final ds = dates('2027-01-15', 6, billingDay: 31);
      expect(ds, [d('2027-02-28'), d('2027-03-31'), d('2027-04-30'), d('2027-05-31'), d('2027-06-30'), d('2027-07-31')]);
      expect(rows(ifirst, ds, rate: 0.036, startDate: d('2027-01-15')).map((e) => e.interestCents),
          [4300, 3100, 3000, 3100, 3000, 3100]);
    });

    test('月末借款、还款日 1 号:首期 0 天利息 0.00,第 2 期 28 天利息 112.00', () {
      // 2026-01-31 借、先息后本 3 期、14.4%(每天 4.00)
      final ds = dates('2026-01-31', 3, billingDay: 1);
      expect(ds, [d('2026-02-01'), d('2026-03-01'), d('2026-04-01')]);
      expect(rows(ifirst, ds, startDate: d('2026-01-31')).map((e) => e.interestCents), [0, 11200, 12400]);
    });

    test('闰年与天数合计:第 15 期(2028-03-10)29 天,24 期合计 735 天', () {
      final ds = wd(24);
      expect(ds[14], d('2028-03-10'));
      final r = rows(ifirst, ds);
      expect(r[14].interestCents, 11600);
      expect(r.fold(0, (a, e) => a + e.interestCents), 294000);
    });

    test('有已还期次:起息日是最后一个已还期次的还款日(spec FR-10 的两组数)', () {
      final ds = wd(24);
      // 还过 1 期(按期建的,本金 36202)后改按日
      final edit1 = rows(ei, ds.sublist(1), principal: 1000000 - 36202, lastPaidDate: ds[0]);
      expect((edit1[0].principalCents, edit1[0].interestCents), (36334, 11951));
      expect(edit1[1].interestCents, 10388);
      expect((edit1[22].principalCents, edit1[22].interestCents), (47714, 573));
      expect(edit1.fold(0, (a, e) => a + e.principalCents), 963798);
      // 按日建的改利率 10.8%
      final edit2 = rows(ei, ds.sublist(1), rate: 0.108, principal: 1000000 - 34376, lastPaidDate: ds[0]);
      expect((edit2[0].principalCents, edit2[0].interestCents), (37748, 8980));
      expect(edit2[1].interestCents, 7794);
      expect((edit2[22].principalCents, edit2[22].interestCents), (46309, 417));
    });

    test('日期带时区偏移也不影响天数:本地时区的日期与 UTC 日期结果相同', () {
      // 表单和测试夹具里的日期可能是本地时区的 DateTime,数据层给的是 UTC;混用
      // 时天数只看年月日。
      final utcDates = wd(24);
      final localDates = [
        for (final x in utcDates) DateTime(x.year, x.month, x.day),
      ];
      final expected = rows(ei, utcDates.sublist(1), principal: 963798, lastPaidDate: d('2027-01-10'));
      // 第 2 期是 31 天:利息 119.51。要是把 8 小时的偏移算进去会少一天。
      expect(expected.first.interestCents, 11951);
      for (final (ds, last, start) in [
        (utcDates, d('2027-01-10'), start),
        (localDates, d('2027-01-10'), start),
        (utcDates, DateTime(2027, 1, 10), DateTime(2026, 12, 5)),
        (localDates, DateTime(2027, 1, 10), DateTime(2026, 12, 5)),
      ]) {
        expect(
            amortizationRows(
                method: ei,
                dates: ds.sublist(1),
                principalCents: 963798,
                annualRate: 0.144,
                rule: rule(),
                interestRule: InterestRule.daily,
                startDate: start,
                lastPaidDate: last),
            expected);
      }
    });

    test('每 3 个月一期(设计「边界情形一览」):天数照两期还款日的实际差', () {
      // 借 2026-12-05、每 3 个月一期、先息后本、14.4%(每天 4.00)。起息日 12-06。
      // 还款日留空(与起始日同一天):12-06 → 03-05 是 89 天,其后 92、92、91 天。
      List<int> interest(List<DateTime> ds, RecurrenceRule r) =>
          amortizationRows(
                  method: ifirst,
                  dates: ds,
                  principalCents: 1000000,
                  annualRate: 0.144,
                  rule: r,
                  interestRule: InterestRule.daily,
                  startDate: start,
                  lastPaidDate: null)
              .take(4)
              .map((e) => e.interestCents)
              .toList();
      final every3 = rule(interval: 3);
      final same = scheduleDatesFrom(every3, start, start, 4);
      expect(same, [d('2027-03-05'), d('2027-06-05'), d('2027-09-05'), d('2027-12-05')]);
      expect(interest(same, every3), [35600, 36800, 36800, 36400]);
      // 还款日 10:12-06 → 03-10 是 94 天,其后 92、92、91 天。要是按「周期年化长度」
      // 算(每 3 个月一期、每期 36,000 分)就不是这些数。
      final tenthRule = rule(interval: 3, billingDay: 10);
      final tenth = scheduleDatesFrom(tenthRule, start, start, 4);
      expect(tenth, [d('2027-03-10'), d('2027-06-10'), d('2027-09-10'), d('2027-12-10')]);
      expect(interest(tenth, tenthRule), [37600, 36800, 36800, 36400]);
    });

    test('各期天数碰巧全相同(设计「边界情形一览」):固定还款额走闭式公式,与显式公式同值', () {
      // 每个月的周期里天数不会全相同(28 到 31 天),这里直接给一组等间隔的还款日:
      // 起息 2026-12-06,之后每 30 天一期,共 3 期。每期利率 = 14.4% × 30 ÷ 360 = 1.2%。
      final ds = [d('2027-01-05'), d('2027-02-04'), d('2027-03-06')];
      final r = amortizationRows(
          method: ei,
          dates: ds,
          principalCents: 1000000,
          annualRate: 0.144,
          rule: rule(),
          interestRule: InterestRule.daily,
          startDate: start,
          lastPaidDate: null);
      // 闭式公式(手写):本金 × 利率 × (1 + 利率)^期数 ÷ ((1 + 利率)^期数 − 1),幂用连乘。
      const p = 1000000.0;
      const first = 0.144 * (30 / 360);
      var factor = 1.0;
      for (var i = 0; i < 3; i++) {
        factor *= 1 + first;
      }
      final closedForm = p * first * factor / (factor - 1);
      // 显式公式(手写):本金 ÷ 各期折现因子之和(逐期累乘 1 ÷ (1 + 每期利率))。
      var factors = 0.0;
      var f = 1.0;
      for (var i = 0; i < 3; i++) {
        f *= 1 / (1 + first);
        factors += f;
      }
      final explicitForm = p / factors;
      expect(closedForm.round(), 341365);
      expect(explicitForm.round(), closedForm.round());
      // 首期利息 1,000,000 × 1.2% = 12,000;末期吸收舍入差,本金合计仍是 1,000,000。
      expect(r, const [
        AmortizationRow(principalCents: 329365, interestCents: 12000),
        AmortizationRow(principalCents: 333317, interestCents: 8048),
        AmortizationRow(principalCents: 337318, interestCents: 4048),
      ]);
    });

    test('空日期返回空表', () {
      for (final m in AmortizationMethod.values) {
        for (final ir in InterestRule.values) {
          expect(
              amortizationRows(
                  method: m,
                  dates: const [],
                  principalCents: 1000000,
                  annualRate: 0.144,
                  rule: rule(),
                  interestRule: ir,
                  startDate: start,
                  lastPaidDate: null),
              isEmpty,
              reason: '$m $ir');
        }
      }
    });
  });

  group('F76 按期计息与改动前逐位相同', () {
    final start = d('2026-12-05');
    final rules = <String, RecurrenceRule>{
      '每月': rule(),
      '每 3 个月': rule(interval: 3),
      '每周': const RecurrenceRule(cycle: RecurrenceCycle.weekly),
      '每年': const RecurrenceRule(cycle: RecurrenceCycle.yearly),
      '每 45 天':
          const RecurrenceRule(cycle: RecurrenceCycle.custom, cycleDays: 45),
      '每月第几个星期几': const RecurrenceRule(
          monthlyMode: RecurrenceMonthlyMode.byNthWeekday,
          weekdayMask: 1,
          nth: 2),
    };

    for (final entry in rules.entries) {
      for (final n in [1, 3, 24]) {
        for (final principal in [999999, 1000000, 1234567]) {
          for (final rate in [0.0, 0.036, 0.144]) {
            final ds = scheduleDatesFrom(entry.value, start, start, n);
            test('${entry.key} × $n 期 × $principal 分 × $rate', () {
              for (final m in AmortizationMethod.values) {
                final old = oldRows(m, start, ds, principal, rate, entry.value);
                final now = amortizationRows(
                    method: m,
                    dates: ds,
                    principalCents: principal,
                    annualRate: rate,
                    rule: entry.value,
                    interestRule: InterestRule.period,
                    startDate: start,
                    lastPaidDate: null);
                expect(
                    now.map((r) => (r.principalCents, r.interestCents)), old,
                    reason: '$m');
              }
            });
          }
        }
      }
    }

    test('到期一次还本付息:到期日与起始日相差不足一个月、锚后移、锚在最后一个日期之后,都与改动前相同', () {
      // 月度:到期日离起始日不到一个月(月数至少为 1)
      final short = [d('2026-12-20')];
      // 非月度(每 45 天):锚 = 最后一个已还期次的还款日;以及锚落在最后一个日期之后(年数不大于 0,退回周期年数 × 期数)
      const every45 = RecurrenceRule(cycle: RecurrenceCycle.custom, cycleDays: 45);
      final paid = d('2027-06-10');
      final late = [d('2027-06-01')];
      for (final (anchor, ds, r) in [
        (start, short, rule()),
        (paid, scheduleDatesFrom(every45, paid, paid, 3), every45),
        (paid, late, every45),
      ]) {
        final old = oldRows(AmortizationMethod.lumpSum, anchor, ds, 1000000, 0.144, r);
        final now = amortizationRows(
            method: AmortizationMethod.lumpSum,
            dates: ds,
            principalCents: 1000000,
            annualRate: 0.144,
            rule: r,
            interestRule: InterestRule.period,
            startDate: start,
            lastPaidDate: anchor == start ? null : anchor);
        expect(now.map((e) => (e.principalCents, e.interestCents)), old);
      }
    });

    test('到期一次还本付息:每月周期、锚是最后一个已还期次的还款日,与改动前相同', () {
      // 比如一笔贷款还过几期后,编辑改成到期一次还本付息:剩下的本金合成一期,整段
      // 月数从最后一个已还期次的还款日数到到期日。上面的对照网格锚恒是起始日,这里
      // 补上「锚不是起始日」的每月周期。
      final anchor = d('2027-03-10');
      final due = d('2028-12-10');
      List<Row> now(DateTime a, DateTime last, int principal, double rate) =>
          amortizationRows(
                  method: AmortizationMethod.lumpSum,
                  dates: [last],
                  principalCents: principal,
                  annualRate: rate,
                  rule: rule(),
                  interestRule: InterestRule.period,
                  startDate: start,
                  lastPaidDate: a)
              .map((e) => (e.principalCents, e.interestCents))
              .toList();
      // 2027-03-10 到 2028-12-10 是 21 个月:1,000,000 × 14.4% × 21 ÷ 12 = 252,000 分
      expect(now(anchor, due, 1000000, 0.144).single, (1000000, 252000));
      expect(now(anchor, due, 1000000, 0.144), oldRows(AmortizationMethod.lumpSum, anchor, [due], 1000000, 0.144, rule()));
      // 不足一个月(至少算 1 个月)、月末对闰年月末、恰好 22 个月:都与改动前逐位相同
      for (final (a, last) in [
        (d('2027-06-10'), d('2027-06-25')),
        (d('2027-03-31'), d('2028-02-29')),
        (d('2027-01-10'), d('2028-11-10')),
      ]) {
        expect(now(a, last, 999999, 0.036), oldRows(AmortizationMethod.lumpSum, a, [last], 999999, 0.036, rule()), reason: '$a → $last');
      }
    });

    test('微粒贷参数按期:首期 362.02 / 120.00,第 24 期 482.03', () {
      final r = amortizationRows(
          method: AmortizationMethod.equalPrincipalInterest,
          dates: dates('2026-12-05', 24, billingDay: 10),
          principalCents: 1000000,
          annualRate: 0.144,
          rule: rule(),
          interestRule: InterestRule.period,
          startDate: d('2026-12-05'),
          lastPaidDate: null);
      expect((r[0].principalCents, r[0].interestCents), (36202, 12000));
      for (var i = 0; i < 23; i++) {
        expect(r[i].principalCents + r[i].interestCents, 48202, reason: '第 ${i + 1} 期');
      }
      expect((r[23].principalCents, r[23].interestCents), (47631, 572));
    });
  });
}
