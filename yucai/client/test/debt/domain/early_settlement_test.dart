// F77 提前结清:领域层纯函数(结清估算、摊利息、实还金额、少付利息)。
//
// 期望值全部按 task-brief-1 的九组数字与四条裁定手写(单位:分),不经被测函数
// 推导。微粒贷期表手抄成常量,不经过期表引擎。
import 'package:flutter_test/flutter_test.dart';

import 'package:yucai_client/debt/domain/entities/debt_entity.dart';
import 'package:yucai_client/debt/domain/early_settlement.dart';

/// UTC 零点的日粒度日期。
DateTime d(String s) => DateTime.parse('${s}T00:00:00Z');

/// 一期期次。totalCents 是银行毛口径(本金 + 毛息);[paidCents] 缺省 =
/// 本金 + 利息(按计划足额还清)。
PaymentEntry p(String id, DateTime date, int principal, int interest,
    {bool paid = false, int? paidCents, int discount = 0, String txn = ''}) {
  return PaymentEntry(
    id: id,
    paymentDate: date,
    principalCents: principal,
    interestCents: interest,
    totalCents: principal + interest,
    paid: paid,
    paidCents: paidCents ?? principal + interest,
    discountCents: discount,
    transactionId: txn,
  );
}

/// 微粒贷期表(分):2027-01-10 起每月 10 日到 2028-12-10,共 24 行。
/// 本金合计 1000000,利息合计 161035。
const List<(int, int)> _weidai = [
  (34376, 14000), (36402, 11974), (37969, 10407), (37324, 11052),
  (38129, 10247), (38260, 10116), (39046, 9330), (39219, 9157),
  (39705, 8671), (40461, 7915), (40699, 7677), (41435, 6941),
  (41718, 6658), (42235, 6141), (43121, 5255), (43293, 5083),
  (43977, 4399), (44375, 4001), (45037, 3339), (45484, 2892),
  (46048, 2328), (46676, 1700), (47198, 1178), (47813, 574),
];

/// 期表:日期 2027-01-10 起每月 10 日;前 [paid] 行标已还(交易 id 'tx-eN')。
/// [firstDiscount] 给第 1 期加优惠;[firstDate] 覆盖第 1 期的还款日(手工改过
/// 日期的场景)。
List<PaymentEntry> weidaiSchedule(
    {int paid = 0, int firstDiscount = 0, DateTime? firstDate}) {
  return [
    for (var i = 0; i < _weidai.length; i++)
      p('e${i + 1}', i == 0 && firstDate != null ? firstDate : DateTime.utc(2027, 1 + i, 10),
          _weidai[i].$1, _weidai[i].$2,
          paid: i < paid,
          discount: i == 0 ? firstDiscount : 0,
          txn: i < paid ? 'tx-e${i + 1}' : ''),
  ];
}

/// 在微粒贷期表上做结清估算:起始日 2026-12-05,今天缺省同结清日。
/// [start] 给合成期表换起始日。
EarlySettlementEstimate est(
    {int paid = 0,
    required String settle,
    String? today,
    double rate = 14.4,
    String start = '2026-12-05',
    List<PaymentEntry>? schedule}) {
  return estimateEarlySettlement(
    schedule: schedule ?? weidaiSchedule(paid: paid),
    annualRatePercent: rate,
    startDate: d(start),
    settlementDate: d(settle),
    today: d(today ?? settle),
  );
}

void main() {
  group('估算:规格 FR-3、FR-4 的九组数字', () {
    test('第 1 期已还,2027-02-05 结清(FR-4 月中结清、FR-2 默认值)', () {
      final e = est(paid: 1, settle: '2027-02-05');
      expect(e.rejection, isNull);
      expect(e.remainingPrincipalCents, 965624);
      expect(e.interestStartDate, d('2027-01-10'));
      expect(e.days, 26);
      expect(e.tailPrincipalCents, 965624);
      expect(
          (e.tailInterestCents, e.defaultInterestCents, e.settlementCents),
          (10042, 10042, 975666));
      expect(e.duePeriods, isEmpty);
      expect(e.unpaidPeriods, hasLength(23));
    });
    test('结清日当天不计息(FR-4)', () {
      final a = est(settle: '2027-01-10');
      expect(
          (a.days, a.tailInterestCents, a.defaultInterestCents, a.settlementCents),
          (0, 0, 14000, 1014000));
      final b = est(settle: '2027-01-09');
      expect(b.interestStartDate, d('2026-12-06'));
      expect(b.days, 34);
      expect(b.tailPrincipalCents, 1000000);
      expect(
          (b.tailInterestCents, b.defaultInterestCents, b.settlementCents),
          (13600, 13600, 1013600));
    });
    test('第 1 期逾期未还,2027-01-25 结清(FR-3、FR-4)', () {
      final e = est(settle: '2027-01-25');
      expect(
          (e.duePeriods.length, e.dueInterestCents, e.days, e.tailPrincipalCents),
          (1, 14000, 15, 965624));
      expect(
          (e.tailInterestCents, e.defaultInterestCents, e.settlementCents),
          (5794, 19794, 1019794));
      expect(e.interestStartDate, d('2027-01-10'));
    });
    test('一期都没还,2026-12-25 结清(FR-4)', () {
      final e = est(settle: '2026-12-25');
      expect(e.interestStartDate, d('2026-12-06'));
      expect(e.days, 19);
      expect(e.tailPrincipalCents, 1000000);
      expect((e.tailInterestCents, e.settlementCents), (7600, 1007600));
    });
    test('还完一期的当天就结清(FR-15)', () {
      final e = est(paid: 1, settle: '2027-01-10');
      expect(e.rejection, isNull);
      expect(e.days, 0);
      expect(e.tailInterestCents, 0);
      expect(e.tailPrincipalCents, 965624);
    });
    test('按期的借款 3.6%、21 天(FR-4)', () {
      final schedule = [
        for (var i = 0; i < 4; i++)
          p('s${i + 1}', DateTime.utc(2027, 2 + i, 1), 250000, 0),
      ];
      final e = est(settle: '2027-01-23', rate: 3.6, start: '2027-01-01', schedule: schedule);
      expect(e.rejection, isNull);
      expect(e.days, 21);
      expect(e.tailInterestCents, 2100);
      expect(e.settlementCents, 1002100);
    });
    test('到期一次还本付息 5%、365 天(FR-4)', () {
      final schedule = [p('s1', d('2028-06-01'), 5000000, 0)];
      final e = estimateEarlySettlement(
        schedule: schedule,
        annualRatePercent: 5,
        startDate: d('2027-01-01'),
        settlementDate: d('2028-01-02'),
        today: d('2028-01-02'),
      );
      expect(e.rejection, isNull);
      expect(e.days, 365);
      expect(e.tailInterestCents, 253472);
      expect(e.settlementCents, 5253472);
    });
    test('借出款每 6 个月一期,2027-01-10 结清(FR-4、FR-6)', () {
      final schedule = [p('s1', d('2027-02-21'), 5000000, 0), p('s2', d('2027-08-21'), 5000000, 0)];
      final e = estimateEarlySettlement(
        schedule: schedule,
        annualRatePercent: 5,
        startDate: d('2026-08-21'),
        settlementDate: d('2027-01-10'),
        today: d('2027-01-10'),
      );
      expect(e.rejection, isNull);
      expect(e.days, 141);
      expect(e.tailPrincipalCents, 10000000);
      expect(e.tailInterestCents, 195833);
      expect(e.settlementCents, 10195833);
    });
    test('年利率 0(FR-4)', () {
      final e = est(paid: 1, settle: '2027-02-05', rate: 0);
      expect((e.tailInterestCents, e.defaultInterestCents, e.settlementCents),
          (0, 0, 965624));
    });
  });
  group('结清日的合法性(FR-15、ADR-3)', () {
    test('晚于今天 → 拒绝', () {
      final e = est(paid: 1, settle: '2027-02-06', today: '2027-02-05');
      expect(e.rejection, EarlySettlementRejection.afterToday);
      expect(e.rejectionMessage, '结清日不能晚于今天(2月5日)');
    });
    test('早于最后一个已还期次的还款日 → 拒绝', () {
      final e = est(paid: 1, settle: '2027-01-09');
      expect(e.rejection, EarlySettlementRejection.beforeLastPaid);
      expect(e.rejectionMessage, '结清日不能早于最后一个已还期次的还款日(1月10日)');
    });
    test('没有已还、也没有已到期的期次,早于起息日 → 拒绝', () {
      final e = est(settle: '2026-12-05', today: '2026-12-10');
      expect(e.rejection, EarlySettlementRejection.beforeValueDate);
      expect(e.rejectionMessage, '借款次日起才能结清');
    });
    test('有已到期未还的期次时,还款日当天可以结清', () {
      expect(est(settle: '2027-01-10').rejection, isNull);
    });
    test('全部还清 → 拒绝', () {
      final e = est(paid: 24, settle: '2028-12-10');
      expect(e.rejection, EarlySettlementRejection.noUnpaid);
      expect(e.rejectionMessage, '没有未还的期次');
      expect(e.unpaidPeriods, isEmpty);
      expect(e.settlementCents, 0);
      expect(e.interestStartDate, isNull);
    });
  });
  group('摊利息(ADR-4)', () {
    test('默认:第一个未到期的期次带尾段利息,其余只有本金', () {
      final e = est(paid: 1, settle: '2027-02-05');
      final out = allocateSettlementInterest(
          unpaidPeriods: e.unpaidPeriods,
          settlementDate: d('2027-02-05'),
          interestCents: 10042);
      expect(out, hasLength(23));
      expect(out.first, 10042);
      expect(out.skip(1), everyElement(0));
    });
    test('有已到期的期次:先按计划摊,余数给第一个未到期的期次', () {
      final e = est(settle: '2027-01-25');
      List<int> allocate(int interestCents) => allocateSettlementInterest(
          unpaidPeriods: e.unpaidPeriods,
          settlementDate: d('2027-01-25'),
          interestCents: interestCents);
      expect(allocate(19794), [14000, 5794, ...List<int>.filled(22, 0)]);
      expect(allocate(30000), [14000, 16000, ...List<int>.filled(22, 0)]);
    });
    test('未还期次全部已到期、手改高于默认:多出的部分落在最后一个已到期的期次', () {
      final e = est(settle: '2029-01-10', today: '2029-01-10');
      expect(e.defaultInterestCents, 161035);
      final out = allocateSettlementInterest(
          unpaidPeriods: e.unpaidPeriods,
          settlementDate: d('2029-01-10'),
          interestCents: 170000);
      expect(out.last, 9539); // 574 + 8965
      expect(out.fold<int>(0, (sum, v) => sum + v), 170000);
    });
    test('手改低于已到期的计划利息:后面的期次摊到 0,不出负数', () {
      final e = est(settle: '2027-01-25');
      final out = allocateSettlementInterest(
          unpaidPeriods: e.unpaidPeriods,
          settlementDate: d('2027-01-25'),
          interestCents: 10000);
      expect(out.first, 10000);
      expect(out.skip(1), everyElement(0));
    });
    test('已到期期次带优惠:按利息 − 优惠摊', () {
      final schedule = weidaiSchedule(firstDiscount: 1000);
      final e = est(settle: '2027-01-25', schedule: schedule);
      expect(e.defaultInterestCents, 18794);
      final out = allocateSettlementInterest(
          unpaidPeriods: e.unpaidPeriods,
          settlementDate: d('2027-01-25'),
          interestCents: 18794);
      expect(out, [13000, 5794, ...List<int>.filled(22, 0)]);
    });
  });
  group('实还与少付利息(ADR-8、FR-9)', () {
    test('挂在结清交易上的期次按实还计,其余按计划', () {
      final settled = p('e2', d('2027-02-10'), 36402, 11974,
          paid: true, paidCents: 46444, txn: 't1');
      final plan = p('e1', d('2027-01-10'), 34376, 14000,
          paid: true, txn: 'tx-e1');
      expect(
          (actualPaidCents(settled, settlementTransactionId: 't1'),
              actualPaidInterestCents(settled, settlementTransactionId: 't1')),
          (46444, 10042));
      expect(
          (actualPaidCents(plan, settlementTransactionId: 't1'),
              actualPaidInterestCents(plan, settlementTransactionId: 't1')),
          (48376, 14000));
    });
    test('少付利息 = 计划利息合计 − 实付利息合计', () {
      // 全部已还:第 1 期按计划(paidCents 48376,txn 'tx-e1'),第 2 期实还
      // 46444(txn 't1'),第 3 至 24 期实还 = 本金(都挂 't1')。
      final schedule = [
        p('e1', d('2027-01-10'), 34376, 14000, paid: true, txn: 'tx-e1'),
        p('e2', d('2027-02-10'), 36402, 11974,
            paid: true, paidCents: 46444, txn: 't1'),
        for (var i = 2; i < _weidai.length; i++)
          p('e${i + 1}', DateTime.utc(2027, 1 + i, 10), _weidai[i].$1,
              _weidai[i].$2,
              paid: true,
              paidCents: _weidai[i].$1,
              txn: 't1'),
      ];
      expect(
          savedInterestCents(
              schedule: schedule, settlementTransactionId: 't1', settled: true),
          136993);
    });
    test('没有结清标记、贷款没结清、或不大于 0 → 空', () {
      // 同上一组期表,第 2 期的实还利息可换:10042(默认)、147035(合计恰平)、
      // 200042(合计超过计划)。
      List<PaymentEntry> schedule({int row2Interest = 10042}) => [
            p('e1', d('2027-01-10'), 34376, 14000, paid: true, txn: 'tx-e1'),
            p('e2', d('2027-02-10'), 36402, 11974,
                paid: true, paidCents: 36402 + row2Interest, txn: 't1'),
            for (var i = 2; i < _weidai.length; i++)
              p('e${i + 1}', DateTime.utc(2027, 1 + i, 10), _weidai[i].$1,
                  _weidai[i].$2,
                  paid: true,
                  paidCents: _weidai[i].$1,
                  txn: 't1'),
          ];
      expect(
          savedInterestCents(
              schedule: schedule(), settlementTransactionId: null, settled: true),
          isNull);
      expect(
          savedInterestCents(
              schedule: schedule(), settlementTransactionId: 't1', settled: false),
          isNull);
      expect(
          savedInterestCents(
              schedule: schedule(row2Interest: 147035),
              settlementTransactionId: 't1',
              settled: true),
          isNull);
      expect(
          savedInterestCents(
              schedule: schedule(row2Interest: 200042),
              settlementTransactionId: 't1',
              settled: true),
          isNull);
    });
  });
  test('每周周期的期表照样能估算', () {
    // 7 期、每周四(2027-01-07 起)、各本金 100000 利息 2000。
    final schedule = [
      for (var i = 0; i < 7; i++)
        p('w${i + 1}', DateTime.utc(2027, 1, 7 + 7 * i), 100000, 2000),
    ];
    final e = estimateEarlySettlement(
      schedule: schedule,
      annualRatePercent: 14.4,
      startDate: d('2027-01-01'),
      settlementDate: d('2027-01-20'),
      today: d('2027-01-20'),
    );
    expect(e.rejection, isNull);
    expect(e.duePeriods, hasLength(2));
    expect(e.interestStartDate, d('2027-01-14'));
    expect(e.days, 6);
    expect(e.tailPrincipalCents, 500000);
    expect(e.tailInterestCents, 1200);
  });
  test('期次被手工改过日期:已到期按改后的日期判断', () {
    // 第 1 期改到 2027-03-10:结清日 2027-01-25 时它不算已到期。
    final schedule = weidaiSchedule(firstDate: d('2027-03-10'));
    final e = est(settle: '2027-01-25', schedule: schedule);
    expect(e.duePeriods, isEmpty);
    expect(e.interestStartDate, d('2026-12-06'));
    expect(e.days, 50);
    expect(e.tailInterestCents, 20000);
  });
  test('本地时区的日粒度日期与 UTC 日期结果相同', () {
    final utc = est(settle: '2027-02-05');
    // 全部输入都用本地时区的日粒度日期(DateTime(y, m, d) 式),含期次日期、
    // 起始日、结清日、今天。
    final local = estimateEarlySettlement(
      schedule: [
        for (var i = 0; i < _weidai.length; i++)
          p('e${i + 1}', DateTime(2027, 1 + i, 10), _weidai[i].$1,
              _weidai[i].$2),
      ],
      annualRatePercent: 14.4,
      startDate: DateTime(2026, 12, 5),
      settlementDate: DateTime(2027, 2, 5),
      today: DateTime(2027, 2, 5),
    );
    DateTime utcOf(DateTime v) => DateTime.utc(v.year, v.month, v.day);
    expect(local.rejection, utc.rejection);
    expect(local.remainingPrincipalCents, utc.remainingPrincipalCents);
    expect(local.dueInterestCents, utc.dueInterestCents);
    expect(local.lastPaidDate, utc.lastPaidDate);
    expect(local.interestStartDate, utc.interestStartDate);
    expect(local.days, utc.days);
    expect(local.tailPrincipalCents, utc.tailPrincipalCents);
    expect(local.tailInterestCents, utc.tailInterestCents);
    expect(local.defaultInterestCents, utc.defaultInterestCents);
    expect(local.settlementCents, utc.settlementCents);
    expect(local.unpaidPeriods, hasLength(utc.unpaidPeriods.length));
    for (var i = 0; i < local.unpaidPeriods.length; i++) {
      expect(utcOf(local.unpaidPeriods[i].paymentDate),
          utcOf(utc.unpaidPeriods[i].paymentDate));
    }
  });
  test('还款日相同的期次:先按期表顺序排好(稳定排序)', () {
    // 40 期、只有两个还款日:奇数序位(k1、k3、…、k39)都在 2027-01-10,偶数
    // 序位(k2、k4、…、k40)都在 2027-02-10。期数刻意多于 Dart 排序的插入
    // 排序阈值(32)——小表用插入排序,对相等的比较键本来就稳定,看不出决胜
    // 代码在不在;大表走快速排序,去掉「再按期表顺序」的下标决胜就会打乱同
    // 日期的期次,这条测试钉住它(design L2 头注、简报裁定 1)。
    final schedule = [
      for (var i = 1; i <= 40; i++)
        p('k$i', i.isOdd ? d('2027-01-10') : d('2027-02-10'), 1000, 100),
    ];
    final e = estimateEarlySettlement(
      schedule: schedule,
      annualRatePercent: 14.4,
      startDate: d('2026-12-05'),
      settlementDate: d('2027-01-25'),
      today: d('2027-01-25'),
    );
    expect(e.rejection, isNull);
    expect(e.days, 15); // 起点 = 最后已到期 2027-01-10(无已还期次)
    final odds = [for (var i = 1; i <= 40; i += 2) 'k$i'];
    final evens = [for (var i = 2; i <= 40; i += 2) 'k$i'];
    List<String> ids(List<PaymentEntry> entries) =>
        [for (final entry in entries) entry.id];
    // 已到期 20 期(k1…k39 奇数):还款日相同,按期表顺序。
    expect(ids(e.duePeriods), odds);
    // 未还 40 期:先已到期组、后未到期组,组内同样按期表顺序。
    expect(ids(e.unpaidPeriods), [...odds, ...evens]);
    // 摊分落点跟着这个顺序:余数 250 → 排好后的前三期 k1、k3、k5 依次取
    // min(100, 余数) = 100、100、50,其余 0,合计 250。
    final amounts = allocateSettlementInterest(
        unpaidPeriods: e.unpaidPeriods,
        settlementDate: d('2027-01-25'),
        interestCents: 250);
    expect(amounts, [100, 100, 50, ...List<int>.filled(37, 0)]);
    final pairs = [
      for (var i = 0; i < e.unpaidPeriods.length; i++)
        (e.unpaidPeriods[i].id, amounts[i]),
    ];
    expect(pairs.take(3), [('k1', 100), ('k3', 100), ('k5', 50)]);
    expect(pairs.skip(3).every((pair) => pair.$2 == 0), isTrue);
  });
}
