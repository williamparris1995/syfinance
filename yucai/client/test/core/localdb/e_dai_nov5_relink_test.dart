import 'package:drift/drift.dart' hide Column, isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yucai_client/core/localdb/app_database.dart';
import 'package:yucai_client/core/localdb/repairs.dart';

/// e招贷 11-05 期幻影欠款回挂(e_dai_nov5_relink_v1,2026-11-07):10-25/27
/// 「1025 fix」拆腿重排把 14k 贷的 666.51 从 11-05 期挪到 10-05 期(最早
/// 未还 vs 银行账单窗口 (D, D+1月] 含右端,到期日=账单日 5 日的贷款恒偏一
/// 期),11-05 被翻未还 → 账单日过后面板现「上期未结 666.51」幻影。修复把
/// 该期重新置 paid 并挂回 10 月「账单还款」交易(恢复 10-19 前形态),账/
/// 余额零改动。照 card_loan_double_merge_dedup_test 范式合成库钉。
void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
  });
  tearDown(() async {
    await db.close();
  });

  Future<void> seedAccount(String id, String name,
      {int balance = 0}) async {
    await db.into(db.accounts).insert(AccountsCompanion.insert(
        id: id,
        name: name,
        accountType: 2,
        category: 7,
        currencyCode: 'CNY',
        initialBalanceCents: 0,
        currentBalanceCents: balance,
        ownership: 1,
        icon: '',
        color: '',
        chartCode: '',
        isSystem: false,
        sortOrder: 0,
        institution: '',
        cardNumberTail: '',
        notes: '',
        goldProductType: '',
        status: 1,
        version: 1,
        createdAt: DateTime.utc(2026, 1, 1),
        updatedAt: DateTime.utc(2026, 1, 1)));
  }

  Future<void> seedDebt(String id, String accountId) async {
    await db.into(db.debts).insert(DebtsCompanion.insert(
        id: id,
        accountId: accountId,
        counterparty: '招商银行',
        interestRate: 0.155,
        amortizationMethod: 1,
        startDate: DateTime.utc(2026, 7, 5),
        dueDate: DateTime.utc(2028, 7, 5),
        totalPrincipalCents: 1400000,
        debtType: 1,
        subtype: 'card_loan',
        contact: '',
        contractRef: '',
        version: 1,
        createdAt: DateTime.utc(2026, 1, 1),
        updatedAt: DateTime.utc(2026, 1, 1)));
  }

  /// 一期期次;paid/挂接可调(复刻 1025 fix 后形态:10-05 paid@oct、
  /// 11-05 未还,以及 10-19 前正确形态 11-05 paid@oct)。
  Future<void> seedEntry(String id, DateTime date,
      {bool paid = false, String? txnId}) async {
    await db.into(db.paymentScheduleEntries).insert(
            PaymentScheduleEntriesCompanion.insert(
                id: id,
                debtId: 'debt-14k',
                paymentDate: date,
                principalCents: 53025,
                interestCents: 13626,
                totalCents: 66651,
                paid: paid,
                paidCents: paid ? 66651 : 0,
                transactionId: txnId == null ? const Value.absent() : Value(txnId)));
  }

  Future<void> seedOctTxn(String id) async {
    await db.into(db.transactions).insert(TransactionsCompanion.insert(
        id: id,
        transactionDate: DateTime.utc(2026, 10, 8),
        description: '账单还款 招行e招贷',
        version: 1,
        createdAt: DateTime.utc(2026, 10, 8),
        updatedAt: DateTime.utc(2026, 10, 8)));
  }

  /// 开库(beforeOpen 修复链)后清 marker,模拟「真数据在场、链内首跑」。
  Future<void> resetMarker() async {
    await (db.delete(db.appMeta)
          ..where((m) => m.key.equals('e_dai_nov5_relink_v1')))
        .go();
  }

  test('11-05 期回挂 paid@10月交易;账/交易零改动;marker 幂等', () async {
    await seedAccount('acc-edai', '招行e招贷', balance: 2646880);
    await seedDebt('debt-14k', 'acc-edai');
    await seedOctTxn('txn-oct');
    // 1025 fix 后现状:08-05/09-05/10-05 paid(10-05@oct),11-05 未还。
    await seedEntry('e-0805', DateTime.utc(2026, 8, 5), paid: true);
    await seedEntry('e-0905', DateTime.utc(2026, 9, 5), paid: true);
    await seedEntry('e-1005', DateTime.utc(2026, 10, 5),
        paid: true, txnId: 'txn-oct');
    await seedEntry('e-1105', DateTime.utc(2026, 11, 5));
    await seedEntry('e-1205', DateTime.utc(2026, 12, 5));
    const edaiBalance = 2646880; // 现库实值;修复不得动账。

    await resetMarker();
    final balBefore = (await (db.select(db.accounts)
              ..where((a) => a.id.equals('acc-edai')))
            .getSingle())
        .currentBalanceCents;
    expect(balBefore, edaiBalance);

    await eDaiNov5Relink(db);

    // 11-05:paid 66,651 @txn-oct;相邻期不受牵连。
    Future<dynamic> row(String id) async => (await (db.select(
            db.paymentScheduleEntries)
          ..where((e) => e.id.equals(id)))
        .getSingle());
    final nov5 = await row('e-1105');
    expect(nov5.paid, isTrue);
    expect(nov5.paidCents, 66651);
    expect(nov5.transactionId, 'txn-oct');
    expect((await row('e-1005')).transactionId, 'txn-oct'); // 原挂接不动
    expect((await row('e-1205')).paid, isFalse);
    expect((await row('e-0805')).transactionId, isNull);

    // 账/交易零改动:余额不变,交易集合不变,无新分录。
    final balAfter = (await (db.select(db.accounts)
              ..where((a) => a.id.equals('acc-edai')))
            .getSingle())
        .currentBalanceCents;
    expect(balAfter, edaiBalance);
    final txns = await db.select(db.transactions).get();
    expect(txns.map((t) => t.id).toSet(), {'txn-oct'});
    expect(await db.select(db.transactionEntries).get(), isEmpty);

    // marker 已置;重跑幂等(再清 marker 后数据已 paid → 不重复动)。
    final marker = await (db.select(db.appMeta)
          ..where((m) => m.key.equals('e_dai_nov5_relink_v1')))
        .getSingleOrNull();
    expect(marker, isNotNull);
    await resetMarker();
    await eDaiNov5Relink(db);
    expect((await row('e-1105')).paidCents, 66651); // 无二次副作用
  });

  test('期已 paid(10-19 前正确形态)→ 不动,仅置 marker', () async {
    await seedAccount('acc-edai', '招行e招贷');
    await seedDebt('debt-14k', 'acc-edai');
    await seedOctTxn('txn-oct');
    await seedEntry('e-1105', DateTime.utc(2026, 11, 5),
        paid: true, txnId: 'txn-oct');

    await resetMarker();
    await eDaiNov5Relink(db);

    final nov5 = await (db.select(db.paymentScheduleEntries)
          ..where((e) => e.id.equals('e-1105')))
        .getSingle();
    expect(nov5.paid, isTrue); // 原样
    expect(nov5.paidCents, 66651);
    final marker = await (db.select(db.appMeta)
          ..where((m) => m.key.equals('e_dai_nov5_relink_v1')))
        .getSingleOrNull();
    expect(marker, isNotNull);
  });

  test('金额锚:同日期但金额不符的未还期不误伤', () async {
    await seedAccount('acc-edai', '招行e招贷');
    await seedDebt('debt-14k', 'acc-edai');
    await seedOctTxn('txn-oct');
    await db.into(db.paymentScheduleEntries).insert(
        PaymentScheduleEntriesCompanion.insert(
            id: 'e-other',
            debtId: 'debt-14k',
            paymentDate: DateTime.utc(2026, 11, 5),
            principalCents: 100,
            interestCents: 20,
            totalCents: 120, // ≠ 66,651
            paid: false,
            paidCents: 0));

    await resetMarker();
    await eDaiNov5Relink(db);

    final other = await (db.select(db.paymentScheduleEntries)
          ..where((e) => e.id.equals('e-other')))
        .getSingle();
    expect(other.paid, isFalse); // 金额锚拦下
    expect(other.transactionId, isNull);
  });

  test('空库(无 e招贷 账户)→ 仅置 marker', () async {
    await resetMarker();
    await eDaiNov5Relink(db);
    final marker = await (db.select(db.appMeta)
          ..where((m) => m.key.equals('e_dai_nov5_relink_v1')))
        .getSingleOrNull();
    expect(marker, isNotNull);
    expect(await db.select(db.paymentScheduleEntries).get(), isEmpty);
  });
}
