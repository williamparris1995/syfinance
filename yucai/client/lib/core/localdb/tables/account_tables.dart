import 'package:drift/drift.dart';

import '../sync_state.dart' show SyncState;

/// Contract table for the account module: columns mirror the server backup
/// payload (domain struct fields, snake_cased). Money is int64 cents, enums
/// keep their backup-JSON int form, IDs are client-generated UUID strings
/// (design ADR-1/ADR-3).
class Accounts extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  IntColumn get accountType => integer()();
  IntColumn get category => integer()();
  TextColumn get currencyCode => text()();
  IntColumn get initialBalanceCents => integer()();
  IntColumn get currentBalanceCents => integer()();
  IntColumn get ownership => integer()();
  TextColumn get icon => text()();
  TextColumn get color => text()();
  TextColumn get chartCode => text()();
  TextColumn get parentId => text().nullable()();
  BoolColumn get isSystem => boolean()();
  IntColumn get sortOrder => integer()();
  TextColumn get institution => text()();
  IntColumn get creditLimitCents => integer().nullable()();
  TextColumn get cardNumberTail => text()();
  TextColumn get notes => text()();
  DateTimeColumn get openingDate => dateTime().nullable()();
  RealColumn get interestRate => real().nullable()();
  IntColumn get creditBillingDay => integer().nullable()();
  IntColumn get creditRepaymentDay => integer().nullable()();
  IntColumn get creditAnnualFeeCents => integer().nullable()();
  IntColumn get investCostCents => integer().nullable()();
  IntColumn get investMarketValueCents => integer().nullable()();
  RealColumn get investReturnYtd => real().nullable()();
  IntColumn get fixedPrincipalCents => integer().nullable()();
  DateTimeColumn get fixedStartDate => dateTime().nullable()();
  DateTimeColumn get fixedMaturityDate => dateTime().nullable()();
  IntColumn get fixedTermMonths => integer().nullable()();
  TextColumn get goldProductType => text()();
  RealColumn get goldQuantity => real().nullable()();
  IntColumn get goldBuyPriceCents => integer().nullable()();
  IntColumn get goldCurrentPriceCents => integer().nullable()();
  IntColumn get estatePurchasePriceCents => integer().nullable()();
  IntColumn get estateCurrentValueCents => integer().nullable()();
  DateTimeColumn get estatePurchaseDate => dateTime().nullable()();
  RealColumn get estateDepreciationRate => real().nullable()();
  IntColumn get loanOriginalCents => integer().nullable()();
  IntColumn get loanRemainingCents => integer().nullable()();
  IntColumn get loanMonthlyCents => integer().nullable()();
  DateTimeColumn get loanNextPaymentDate => dateTime().nullable()();
  IntColumn get status => integer()();
  IntColumn get version => integer()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();

  /// F10 FR-3/ADR-2:同步状态(synced=镜像行/guest 行;pending=离线或降级
  /// 写待上行)。旧库迁移加列时以默认回填 synced。
  TextColumn get syncState =>
      text().withDefault(const Constant(SyncState.synced))();

  @override
  Set<Column> get primaryKey => {id};
}

/// Local-owned reference table (NOT in the backup contract): system chart of
/// accounts seeded per install; Accounts.chartCode references code (design
/// ADR-3, own-table class).
class ChartOfAccounts extends Table {
  TextColumn get code => text()();
  TextColumn get name => text()();
  IntColumn get level => integer()();
  IntColumn get accountType => integer()();
  TextColumn get parentCode => text()();
  IntColumn get balanceDirection => integer()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {code};
}

/// 信用卡账单周期过渡覆盖(2026-10-20 广发账单日 19→6 变更定案;F80 2026-12-08
/// 改银行口径):银行改账单日时过渡期真实周期 = (上一张真实账单日, 新日历首个
/// 账单日](广发实证:9 月账单 (8/19,9/19] 已还清、10 月无账单、11 月账单 =
/// (9/19,11/6])—— 固定日推导(latestBillingDateOnOrBefore)表达不了「跳过的账单」。
/// 一行一卡;CreditCardStatementDue.breakdown 查得覆盖且今天 <
/// nextBillingDate 时,以 cycleStart 为最近账单日 D(账单面板/催办/还款对话框
/// 三消费面同源生效);过期后行失效回落固定日推导(留档不删)。
/// 本地表(镜像重建不触及);全量备份恢复后需重设(与
/// countsTowardCardLimit 同类已接受缺口,见 repairs 播种)。
class CardBillingCycleOverrides extends Table {
  TextColumn get accountId => text()();
  DateTimeColumn get cycleStart => dateTime()();
  DateTimeColumn get nextBillingDate => dateTime()();

  @override
  Set<Column> get primaryKey => {accountId};
}
