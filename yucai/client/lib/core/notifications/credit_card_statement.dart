/// 信用卡「上期账单应还」共享推导(2026-09 T7 口径修正,2026-12 F80 改银行口径):
/// 还款日应还的是**上期账单**,与当前总欠款分开(银行/支付宝/Chase 同行
/// 实践)。提醒源 [CreditCardDueSource 详见 credit_card_due_source.dart] 与
/// 还款对话框(account/presentation/widgets/credit_card_repay_dialog.dart,
/// 经组合根算好注入)共用本推导,保证 toast/聚合条/收件箱/对话框同一数字。
///
/// 口径(银行口径,F80 2026-12-08 推翻 F61 拍板 A):
/// - 账单日未设或越界(∉ 1..31)→ 无法分账单周期,降级 = currentBalanceCents
///   (= 旧行为,注释钉死不得静默改)。
/// - D = ≤ 今天最近的已出账单日(过渡覆盖生效时取覆盖起点,否则经
///   `core/billing` `latestBillingDateOnOrBefore` 月长 clamp/跨年归一)。
/// - 未出账 S = 该卡分录(join Transactions 取 transactionDate)按日历日严格
///   晚于 D 且 ≤ 今天的新增消费之和,减同期「退款」冲减;D 当天的消费与退款
///   归 D 那张账单(已体现在 current 中,两边均不计)。
/// - 上期已还 R = 按日历日 ≥ D 且 ≤ 今天的非退款负向变动(还款)绝对值之和
///   (D 当天还款照计上期已还)。
library;

import 'package:drift/drift.dart' hide Column;

import 'package:yucai_client/core/localdb/app_database.dart';
import 'package:yucai_client/core/billing/billing_cycle.dart';

/// 账单周期四值拆解(T8 信用卡详情「账单周期」面板数据源)。
/// 口径与 [CreditCardStatementDue] 库注释一致:
/// current = statement − R + S → statement = current − S + R;
/// remaining = max(0, current − S)(= compute 现值)。
class CreditCardStatementBreakdown {
  const CreditCardStatementBreakdown({
    required this.billingDate,
    required this.statementCents,
    required this.repaidSinceCents,
    required this.cycleNewCents,
    required this.remainingCents,
  });

  /// D:≤ 今天最近的已过账单日(月长 clamp / 跨月跨年归一)。
  final DateTime billingDate;

  /// 上期账单 = current − S + R(已出账原额,由当前欠款反推还原)。
  final int statementCents;

  /// 上期已还 R = 账单日当天及之后(≥ D)负向变动(非退款还款)绝对值之和。
  final int repaidSinceCents;

  /// 本期账单(未出账)S = 账单日之后(> D)新增消费减去同期退款之净额(= compute 的 Δ)。
  final int cycleNewCents;

  /// 上期剩余应还 = max(0, current − S)(还款日应还,与催办/还款对话框同数)。
  final int remainingCents;
}

class CreditCardStatementDue {
  CreditCardStatementDue._();

  /// 上期账单**剩余**应还(分):账单 − 账单日后已还款 = 当前欠款 − 账单日
  /// 后正向消费(Δ,推导见库注释;行业「剩余未还」口径)。
  ///
  /// T8 起 = `breakdown().remainingCents` 委托(单一实现,既有消费方零改动);
  /// 账单日未设 → breakdown null → 降级当前欠款(现状口径,钉死)。
  ///
  /// [accountType] 为 drift/backup 契约 int(asset=1…expense=5);
  /// [billingDay] 信用卡账单日(1-31),null = 降级当前欠款;
  /// [clock] 时钟注入(缺省系统时间)。
  static Future<int> compute({
    required AppDatabase db,
    required String accountId,
    required int accountType,
    required int currentBalanceCents,
    int? billingDay,
    DateTime Function()? clock,
  }) async {
    final b = await breakdown(
      db: db,
      accountId: accountId,
      accountType: accountType,
      currentBalanceCents: currentBalanceCents,
      billingDay: billingDay,
      clock: clock,
    );
    return b?.remainingCents ?? currentBalanceCents;
  }

  /// 账单周期四值拆解(T8):D / 上期账单 / 上期已还 R / 本期账单 S / 上期剩余。
  /// 账单日未设 → null(无法分账单周期,调用方自行降级)。
  /// R 与 S 出自**同一查询**(一次 join,两个累加器,见循环内注释)。
  static Future<CreditCardStatementBreakdown?> breakdown({
    required AppDatabase db,
    required String accountId,
    required int accountType,
    required int currentBalanceCents,
    int? billingDay,
    DateTime Function()? clock,
  }) async {
    // 账单日未设或越界:无法分账单周期,降级信号 = null(compute 回退当前总欠款)。
    if (billingDay == null || billingDay < 1 || billingDay > 31) return null;

    final now = (clock ?? DateTime.now)();
    final today = DateTime(now.year, now.month, now.day);
    // 账单日变更过渡覆盖(2026-10-20 广发 19→6 定案):命中且今天 <
    // nextBillingDate → 最近账单日 D = 覆盖起点(广发:9 月账单 (8/19,9/19]
    // 已还清、10 月无账单、11 月账单 = (9/19,11/6] —— 固定日推导会切出不存在
    // 的 10/06 账单、并催无据的 10/26 还款日);过期后覆盖失效回落固定日推导
    // (行留档不删)。覆盖生效期间与固定日共用银行口径(F80:起点当天消费与退款
    // 归起点那张账单,起点当天还款算上期已还)。
    final override = await (db.select(db.cardBillingCycleOverrides)
          ..where((t) => t.accountId.equals(accountId)))
        .getSingleOrNull();
    final DateTime d;
    if (override != null &&
        today.isBefore(DateTime(override.nextBillingDate.year,
            override.nextBillingDate.month, override.nextBillingDate.day))) {
      d = DateTime(override.cycleStart.year, override.cycleStart.month,
          override.cycleStart.day);
    } else {
      d = latestBillingDateOnOrBefore(today, billingDay);
    }

    // SQL 粗筛 [D, 明日):epoch 下界取本地 D 零点,保证日历日 ≥ D 的行
    // (含 D 当天还款,无论以 UTC 还是本地零点落库)不漏;再在 Dart 侧按日历日
    // 复核并区分 `== D` 与 `> D`,口径见库注释。
    final rows = await (db.select(db.transactionEntries).join([
      innerJoin(db.transactions,
          db.transactions.id.equalsExp(db.transactionEntries.transactionId)),
    ])
          ..where(db.transactionEntries.accountId.equals(accountId) &
              db.transactions.transactionDate.isBiggerOrEqualValue(d) &
              db.transactions.transactionDate.isSmallerThanValue(
                  DateTime(today.year, today.month, today.day + 1))))
        .get();

    // 一次遍历双累加器(F80 银行口径):
    // - 消费(>0)与商户退款(<0 且描述含「退款」)仅在 date > D 时进未出账 S;
    //   date == D 当天的消费与退款归当天账单,既不进 S 也不进 R;
    // - 其余负向变动(还款)在 date ≥ D 一律进上期已还 R。
    var cycleNew = 0;
    var repaidSince = 0;
    for (final r in rows) {
      final t = r.readTable(db.transactions);
      final date =
          DateTime(t.transactionDate.year, t.transactionDate.month, t.transactionDate.day);
      // 剔除早于 D 或晚于今天的未来分录。
      if (date.isBefore(d) || date.isAfter(today)) continue;
      final inUnbilled = date.isAfter(d);
      final e = r.readTable(db.transactionEntries);
      final entryDelta = _entryDelta(accountType, e.debitCents, e.creditCents);
      if (entryDelta > 0) {
        if (inUnbilled) cycleNew += entryDelta;
      } else if (entryDelta < 0) {
        // 商户退款(描述含「退款」,2026-10-20 广发对账定案)只冲减所属账单消费:
        // 晚于 D 冲减未出账 S,D 当天已体现在当天账单中(两边均不计,绝不落入 R);
        // 其余负项(还款)归 R。
        if (t.description.contains('退款')) {
          if (inUnbilled) cycleNew += entryDelta;
        } else {
          repaidSince += -entryDelta;
        }
      }
    }
    final remainingUnclamped = currentBalanceCents - cycleNew;
    return CreditCardStatementBreakdown(
      billingDate: d,
      statementCents: currentBalanceCents - cycleNew + repaidSince,
      repaidSinceCents: repaidSince,
      cycleNewCents: cycleNew,
      remainingCents:
          remainingUnclamped < 0 ? 0 : remainingUnclamped,
    );
  }

  /// asset(1)/expense(5) → debit−credit;liability(2)/equity(3)/income(4)
  /// → credit−debit;unknown → 0。与 transaction/data/balance_updater.dart
  /// `_entryDelta` 同源(server ApplyEntryDirection 的逐字照抄);core 不
  /// import feature 模块(跨模块 port 约束),故在此内联同规则。
  static int _entryDelta(int accountType, int debitCents, int creditCents) {
    switch (accountType) {
      case 1:
      case 5:
        return debitCents - creditCents;
      case 2:
      case 3:
      case 4:
        return creditCents - debitCents;
      default:
        return 0;
    }
  }

  /// 月长 clamp(2 月 31 → 28/29;小月 31 → 30;月份双向归一:13 → 次年 1,
  /// 0 → 上年 12)。自 credit_card_due_source.dart `_clampDay` 提为共享静态
  /// (还款日/账单日同一 clamp 规则);DateTime 构造会自动溢出
  /// (2026-02-31 → 2026-03-03),须先求月长再取天。
  static DateTime clampDay(int year, int month, int day) {
    var y = year, m = month;
    while (m > 12) {
      m -= 12;
      y += 1;
    }
    while (m < 1) {
      m += 12;
      y -= 1;
    }
    final length = DateTime(y, m + 1, 0).day;
    return DateTime(y, m, day > length ? length : day);
  }

  /// 下一个还款日(≥ [today] 的最近还款日;月长 clamp 同账单日)。
  /// 面板「还有 N 天」chip 与详情页还款提醒 callout 共用(单一口径,
  /// v5 原型 B「应还拆解」拍板引入)。[today] 须为日期零点(调用方归一)。
  static DateTime nextRepaymentDate(DateTime today, int repaymentDay) {
    final thisMonth = clampDay(today.year, today.month, repaymentDay);
    if (!thisMonth.isBefore(today)) return thisMonth;
    return clampDay(today.year, today.month + 1, repaymentDay);
  }
}
