import 'package:equatable/equatable.dart';
import 'package:yucai_client/core/recurrence/recurrence_rule.dart';
import 'package:yucai_client/debt/domain/interest_rule.dart';
import 'package:yucai_client/debt/domain/value_objects.dart';

class Debt extends Equatable {
  const Debt({
    required this.id,
    required this.accountId,
    required this.counterparty,
    required this.interestRate,
    required this.amortization,
    required this.startDate,
    required this.dueDate,
    required this.totalPrincipalCents,
    required this.remainingPrincipalCents,
    required this.version,
    required this.createdAt,
    required this.updatedAt,
    this.type = DebtType.borrowedIn,
    this.cycle = 2,
    this.interval = 1,
    this.weekdayMask = 0,
    this.monthlyMode = 0,
    this.nth = 0,
    this.billingDay = 0,
    this.interestRule = InterestRule.period,
    this.settlementTransactionId,
    this.interestWaivedCents = 0,
    this.unpaidInterestCents = 0,
    this.subtype = '',
    this.contact = '',
    this.contractRef = '',
    this.guarantorName = '',
    this.guarantorContact = '',
    this.collectionAccountId,
    this.nextPaymentDate,
    this.nextPaymentAmountCents = 0,
    this.nextPaymentPeriodNo = 0,
    this.nextPaymentDueDate,
    this.remainingTrendCents = 0,
    this.countsTowardCardLimit = true,
  });

  final String id;
  final String accountId; // 关联 loan 账户
  final String counterparty; // 债权方
  final double interestRate; // 年利率 %
  final AmortizationMethod amortization;
  final DateTime startDate;
  final DateTime dueDate;
  final int totalPrincipalCents;
  final int remainingPrincipalCents;
  final int version;
  final DateTime createdAt;
  final DateTime updatedAt;
  /// 债务方向:borrowedIn(借入/负债,默认)/ borrowedOut(借出/应收)。
  /// 默认 borrowedIn 以保持既有调用点(data mapper / 测试)无需改动即可编译。
  final DebtType type;

  /// 债务子类型(对应 DebtSubtypes / ReceivableSubtypes const 值,纯 String)。
  /// 默认 '' 以保持既有调用点(data mapper / 测试)无需改动即可编译。
  /// 周期规则(零值 = 旧「按月」;cycle 存 proto 序号 1-4,默认 2=monthly;
  /// 借贷 by-date 锚定起始日,无账单日概念)。
  final int cycle;
  final int interval;
  final int weekdayMask;
  final int monthlyMode;
  final int nth;

  /// 月度固定日(1-31;0 = 没有设置)。对卡贷这一列是月度账单日(F48);对其余
  /// 借贷是「还款日」(F75 独立还款日,0 = 跟起始日同一天)。只在本机生效
  /// (服务端不认识它;远端映射保持缺省 0)。
  final int billingDay;

  /// 计息规则(F76):每一期的利息怎么从年利率换算出来。默认「按期」(存量
  /// 债务与远端映射都是它);只在本机生效(服务端不认识它)。
  final InterestRule interestRule;

  /// 结清交易 id(F77):提前结清生成的交易 id;空 = 没有做过提前结清。
  /// 只在本机生效(服务端不认识它;远端映射保持空),备份数据包有值才带键,
  /// 镜像重建回填。
  final String? settlementTransactionId;

  /// 一次性利息减免(分;银行优惠):生成计划时从最早几期利息依次扣减。
  final int interestWaivedCents;

  /// 剩余未付利息(分;未还期次利息合计;列表页由服务端/本地计算填充)。
  final int unpaidInterestCents;

  /// 规则视图(推进/摊销/文案共用;镜像 server DebtDetails.Rule();
  /// 带上本机的月度固定日 —— 全仓使用方只有借款与借出款两张表单)。
  RecurrenceRule get rule => RecurrenceRule.fromInts(
        cycle: cycle,
        interval: interval,
        weekdayMask: weekdayMask,
        monthlyMode: monthlyMode,
        nth: nth,
        billingDay: billingDay,
      );

  final String subtype;

  /// 应收/负债追踪字段(receivables 对齐,Task 8)。全部带默认值,
  /// 既有 borrowedIn seed / 测试调用点不传也编译过。borrowedIn 侧数据空/0,
  /// mapper 直传空/0,自动适配。
  final String contact; // 联系人/对方
  final String contractRef; // 合同/借条编号
  /// 担保人姓名(可选,'' = 无担保人;2026-09 用户需求,债务/债权两方向通用)。
  final String guarantorName;
  /// 担保人联系方式(可选:电话/微信等,'' = 未填)。
  final String guarantorContact;
  final String? collectionAccountId; // 回款关联账户('' → null)
  final DateTime? nextPaymentDate; // 下一期还款日(date-only string → DateTime)
  final int nextPaymentAmountCents; // 下一期还款金额(本+利)
  final int nextPaymentPeriodNo; // 下一期期数

  /// 下一期的**到期日**(F58/F61):card_loan 挂卡随卡还 = 下下期出账日
  /// (末期 = 自身 +1 月钳)——出账后到到期前的自由窗口不算逾期;普通债
  /// = null(消费方回落 [nextPaymentDate] 自身,约定还款日即期次日)。
  /// 由 DS `_toEntity` 从期表推导,列表卡脚/详情统一经此口径。
  final DateTime? nextPaymentDueDate;
  final int remainingTrendCents; // 剩余趋势(用于图表/预警,服务端算)
  /// 是否计入挂接卡额度占用(F50 债级开关):卡贷挂接信用卡时,剩余本金
  /// 是否占用该卡可用额度(银行口径)。默认 true(既有债全计入,行为不变);
  /// 备用金类「独立额度、不占卡」置 false。本地私有列(不在 proto/envelope
  /// 契约),sync 重建 keep-existing,详见 mapper/mirror 注释。
  final bool countsTowardCardLimit;

  /// 已还比例 (total-remaining)/total,0~1。total=0 时 0。
  double get progressRatio => totalPrincipalCents <= 0
      ? 0
      : (totalPrincipalCents - remainingPrincipalCents) /
          totalPrincipalCents;

  @override
  List<Object?> get props => [
        id,
        version,
        accountId,
        counterparty,
        interestRate,
        amortization,
        startDate,
        dueDate,
        totalPrincipalCents,
        remainingPrincipalCents,
        createdAt,
        updatedAt,
        type,
        cycle,
        interval,
        weekdayMask,
        monthlyMode,
        nth,
        billingDay,
        interestRule,
        settlementTransactionId,
        interestWaivedCents,
        unpaidInterestCents,
        subtype,
        contact,
        contractRef,
        guarantorName,
        guarantorContact,
        collectionAccountId,
        nextPaymentDate,
        nextPaymentDueDate,
        nextPaymentAmountCents,
        nextPaymentPeriodNo,
        remainingTrendCents,
        countsTowardCardLimit,
      ];
}

class PaymentEntry extends Equatable {
  const PaymentEntry({
    required this.id,
    required this.paymentDate,
    required this.principalCents,
    required this.interestCents,
    required this.totalCents,
    required this.paid,
    required this.paidCents,
    required this.transactionId,
    this.discountCents = 0,
  });

  final String id;
  final DateTime paymentDate;
  final int principalCents;
  final int interestCents;

  /// 银行毛口径合计(本金+毛息);实付 = totalCents − discountCents。
  final int totalCents;

  /// 每期优惠/贴息减免(v15 银行计划表口径);0 = 无。
  final int discountCents;
  final bool paid;
  final int paidCents;
  final String transactionId; // '' = 未关联交易

  /// 状态:已还(paid)/逾期(!paid && date<now)/待还(!paid && date>=now)。
  PaymentStatus get status {
    if (paid) return PaymentStatus.paid;
    return paymentDate.isBefore(DateTime.now())
        ? PaymentStatus.overdue
        : PaymentStatus.pending;
  }

  @override
  List<Object?> get props => [id, paidCents, discountCents];
}

class DebtDetail extends Equatable {
  const DebtDetail({required this.debt, required this.schedule});
  final Debt debt;
  final List<PaymentEntry> schedule;
  @override
  List<Object?> get props => [debt.id];
}
