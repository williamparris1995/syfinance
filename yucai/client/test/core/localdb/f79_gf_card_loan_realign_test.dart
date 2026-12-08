import 'package:drift/drift.dart' hide Column, isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yucai_client/core/localdb/app_database.dart';
import 'package:yucai_client/core/localdb/repairs.dart';
import 'package:yucai_client/debt/data/debt_local_ds.dart';
import 'package:yucai_client/transaction/data/balance_updater.dart';
import 'package:yucai_client/transaction/data/transaction_local_ds.dart';

/// F79 广发财智金存量五笔期表对齐银行(gf_card_loan_realign_v1)回归测试。
/// 全部使用内存 Drift 数据库与固定日期字面量,不依赖运行当日时钟。
void main() {
  const debt50k = '8536192d-6c3a-4041-b61c-d35f8549dce4';
  const debt12k = '610bb714-6915-479c-9460-087750279dad';
  const debt10k = 'b4777e33-2d58-45b0-b976-6dfc0a5d00eb';
  const debt9k = 'd8a9a10d-f0a0-462f-876e-2ad4373f4db7';
  const debt14k = 'f76679df-10fc-4506-919b-d2d14d59373d';

  const cardId = '72f3609e-52f5-4c47-9250-25d54c6b78a0';
  const carrierId = '87e2e5e7-0f02-49ae-8f4c-e3b9444e2550';
  const interestId = '64dcbc83-45cd-419d-b19b-ba234b6815e6';
  const markerKey = 'gf_card_loan_realign_v1';

  late AppDatabase db;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> seedAccount({
    required String id,
    required String name,
    required int accountType,
    required int category,
    int balance = 0,
    bool isSystem = false,
  }) async {
    await db.into(db.accounts).insert(AccountsCompanion.insert(
          id: id,
          name: name,
          accountType: accountType,
          category: category,
          currencyCode: 'CNY',
          initialBalanceCents: 0,
          currentBalanceCents: balance,
          ownership: 1,
          icon: '',
          color: '',
          chartCode: '',
          isSystem: isSystem,
          sortOrder: 0,
          institution: '',
          cardNumberTail: '',
          notes: '',
          goldProductType: '',
          status: 1,
          version: 1,
          createdAt: DateTime.utc(2026, 1, 1),
          updatedAt: DateTime.utc(2026, 1, 1),
        ));
  }

  Future<void> seedGfBaseAccounts({
    int cardBalance = 581757,
    int carrierBalance = 1883330,
    int interestBalance = 308594,
  }) async {
    await seedAccount(
      id: cardId,
      name: '广发银行信用卡',
      accountType: 2,
      category: 2,
      balance: cardBalance,
    );
    await seedAccount(
      id: carrierId,
      name: '广发财智金',
      accountType: 2,
      category: 7,
      balance: carrierBalance,
      isSystem: true,
    );
    await seedAccount(
      id: interestId,
      name: '贷款利息',
      accountType: 5,
      category: 8,
      balance: interestBalance,
    );
  }

  Future<void> seedDebtWithSchedule({
    required String debtId,
    required String accountId,
    String? collectionAccountId = cardId,
    String counterparty = '广发银行',
    required int totalPrincipalCents,
    required DateTime startDate,
    required DateTime dueDate,
    required List<
            ({
              String id,
              DateTime date,
              int principal,
              int interest,
              int total,
              int discount,
              bool paid,
              int paidCents,
              String? txnId,
            })>
        rows,
  }) async {
    await db.into(db.debts).insert(DebtsCompanion.insert(
          id: debtId,
          accountId: accountId,
          counterparty: counterparty,
          interestRate: 0.0454,
          amortizationMethod: 1,
          startDate: startDate,
          dueDate: dueDate,
          totalPrincipalCents: totalPrincipalCents,
          debtType: 1,
          subtype: 'card_loan',
          contact: '',
          contractRef: '',
          collectionAccountId: Value(collectionAccountId),
          version: 1,
          createdAt: DateTime.utc(2026, 9, 17),
          updatedAt: DateTime.utc(2026, 9, 17),
        ));
    for (final r in rows) {
      await db.into(db.paymentScheduleEntries).insert(
            PaymentScheduleEntriesCompanion.insert(
              id: r.id,
              debtId: debtId,
              paymentDate: r.date,
              principalCents: r.principal,
              interestCents: r.interest,
              totalCents: r.total,
              discountCents: Value(r.discount),
              paid: r.paid,
              paidCents: r.paidCents,
              transactionId: Value(r.txnId),
            ),
          );
    }
  }

  Future<void> seedAutoMergeTxn({
    required String txnId,
    required DateTime date,
    String description = '信用卡分期 广发银行',
    required String debtAccountId,
    required String cardAccountId,
    String? interestAccountId = interestId,
    required int principalCents,
    required int interestCents,
    required int totalCents,
  }) async {
    await db.into(db.transactions).insert(TransactionsCompanion.insert(
          id: txnId,
          transactionDate: date,
          description: description,
          version: 1,
          createdAt: DateTime.utc(2026, 11, 30),
          updatedAt: DateTime.utc(2026, 11, 30),
        ));
    await db.into(db.transactionEntries).insert(
          TransactionEntriesCompanion.insert(
            id: '$txnId-p',
            transactionId: txnId,
            accountId: debtAccountId,
            chartOfAccountCode: '2001',
            debitCents: principalCents,
            creditCents: 0,
            note: '',
          ),
        );
    if (interestCents > 0 && interestAccountId != null) {
      await db.into(db.transactionEntries).insert(
            TransactionEntriesCompanion.insert(
              id: '$txnId-i',
              transactionId: txnId,
              accountId: interestAccountId,
              chartOfAccountCode: '5001',
              debitCents: interestCents,
              creditCents: 0,
              note: '利息',
            ),
          );
    }
    await db.into(db.transactionEntries).insert(
          TransactionEntriesCompanion.insert(
            id: '$txnId-c',
            transactionId: txnId,
            accountId: cardAccountId,
            chartOfAccountCode: '2001',
            debitCents: 0,
            creditCents: totalCents,
            note: '',
          ),
        );
  }

  Future<void> resetMarker() async {
    await (db.delete(db.appMeta)..where((m) => m.key.equals(markerKey))).go();
  }

  Future<String?> readMarker() async => (await (db.select(db.appMeta)
            ..where((m) => m.key.equals(markerKey)))
          .getSingleOrNull())
      ?.value;

  Future<List<PaymentScheduleEntry>> scheduleOf(String debtId) async {
    final rows = await (db.select(db.paymentScheduleEntries)
          ..where((e) => e.debtId.equals(debtId)))
        .get();
    rows.sort((a, b) => a.paymentDate.compareTo(b.paymentDate));
    return rows;
  }

  Future<Debt> debtOf(String debtId) async =>
      (db.select(db.debts)..where((d) => d.id.equals(debtId))).getSingle();

  Future<int> balanceOf(String accountId) async =>
      (await (db.select(db.accounts)..where((a) => a.id.equals(accountId)))
              .getSingle())
          .currentBalanceCents;

  /// 真库 50k 全部 24 期字面量(日期 + 本/息/总),末期 txnId 可由用例指定。
  List<
      ({
        String id,
        DateTime date,
        int principal,
        int interest,
        int total,
        int discount,
        bool paid,
        int paidCents,
        String? txnId,
      })> build50kRows({String? octTxnId, String? novTxnId}) {
    final raw = <(DateTime, int, int, int, String?)>[
      (DateTime.utc(2024, 12, 29), 199411, 18917, 218328, null),
      (DateTime.utc(2025, 1, 29), 200166, 18162, 218328, null),
      (DateTime.utc(2025, 2, 28), 200923, 17405, 218328, null),
      (DateTime.utc(2025, 3, 29), 201683, 16645, 218328, null),
      (DateTime.utc(2025, 4, 29), 202446, 15882, 218328, null),
      (DateTime.utc(2025, 5, 29), 203212, 15116, 218328, null),
      (DateTime.utc(2025, 6, 29), 203981, 14347, 218328, null),
      (DateTime.utc(2025, 7, 29), 204753, 13575, 218328, null),
      (DateTime.utc(2025, 8, 29), 205527, 12801, 218328, null),
      (DateTime.utc(2025, 9, 29), 206305, 12023, 218328, null),
      (DateTime.utc(2025, 10, 29), 207085, 11243, 218328, null),
      (DateTime.utc(2025, 11, 29), 207869, 10459, 218328, null),
      (DateTime.utc(2025, 12, 29), 208655, 9673, 218328, null),
      (DateTime.utc(2026, 1, 29), 209445, 8883, 218328, null),
      (DateTime.utc(2026, 2, 28), 210237, 8091, 218328, null),
      (DateTime.utc(2026, 3, 29), 211033, 7295, 218328, null),
      (DateTime.utc(2026, 4, 29), 211831, 6497, 218328, null),
      (DateTime.utc(2026, 5, 29), 212632, 5696, 218328, null),
      (DateTime.utc(2026, 6, 29), 213437, 4891, 218328, null),
      (DateTime.utc(2026, 7, 29), 214244, 4084, 218328, null),
      (DateTime.utc(2026, 8, 29), 215055, 3273, 218328, null),
      (DateTime.utc(2026, 9, 29), 215873, 2459, 218332, null),
      (DateTime.utc(2026, 10, 29), 216689, 1643, 218332, octTxnId),
      (DateTime.utc(2026, 11, 29), 217508, 823, 218331, novTxnId),
    ];
    return [
      for (var i = 0; i < raw.length; i++)
        (
          id: '50k-e${i + 1}',
          date: raw[i].$1,
          principal: raw[i].$2,
          interest: raw[i].$3,
          total: raw[i].$4,
          discount: 0,
          paid: true,
          paidCents: raw[i].$4,
          txnId: raw[i].$5,
        ),
    ];
  }

  /// 生成固定日号连续月表(按起始日同日号重锚,仅用于无 2 月钳制争议的 12k/10k/9k/14k)。
  List<
      ({
        String id,
        DateTime date,
        int principal,
        int interest,
        int total,
        int discount,
        bool paid,
        int paidCents,
        String? txnId,
      })> buildSimpleRows({
    required String prefix,
    required List<DateTime> dates,
    required int principal,
    required int interest,
    required int paidCount,
    Map<int, String?> txnByIndex = const {},
  }) {
    final total = principal + interest;
    return [
      for (var i = 0; i < dates.length; i++)
        (
          id: '$prefix-e${i + 1}',
          date: dates[i],
          principal: principal,
          interest: interest,
          total: total,
          discount: 0,
          paid: i < paidCount,
          paidCents: i < paidCount ? total : 0,
          txnId: txnByIndex[i],
        ),
    ];
  }

  test('shifts50k24Periods_preservesFebClampAndAmountsAndDueDate', () async {
    await seedGfBaseAccounts();
    final before = build50kRows();
    await seedDebtWithSchedule(
      debtId: debt50k,
      accountId: carrierId,
      totalPrincipalCents: 5000000,
      startDate: DateTime.utc(2024, 11, 29),
      dueDate: DateTime.utc(2026, 11, 28),
      rows: before,
    );

    await resetMarker();
    await realignGfCardLoanSchedules(db);

    final after = await scheduleOf(debt50k);
    expect(after.length, 24);

    // 关键日期逐一点检(含 2 月 28 日保留、3 月仍回 29 日,不漂移)。
    expect(after[0].paymentDate, DateTime.utc(2024, 11, 29));
    expect(after[1].paymentDate, DateTime.utc(2024, 12, 29));
    expect(after[2].paymentDate, DateTime.utc(2025, 1, 29));
    expect(after[3].paymentDate, DateTime.utc(2025, 2, 28));
    expect(after[4].paymentDate, DateTime.utc(2025, 3, 29));
    expect(after[15].paymentDate, DateTime.utc(2026, 2, 28));
    expect(after[16].paymentDate, DateTime.utc(2026, 3, 29));
    expect(after[22].paymentDate, DateTime.utc(2026, 9, 29));
    expect(after[23].paymentDate, DateTime.utc(2026, 10, 29));

    // 新首期放款日:已还、paidCents 等于第 1 期应还、无交易挂接。
    expect(after[0].paid, isTrue);
    expect(after[0].paidCents, 218328);
    expect(after[0].transactionId, isNull);

    // RF-3:第 23 期 218332、第 24 期 218331(差 1 分),前移后各取本行应还金额。
    expect(after[22].paid, isTrue);
    expect(after[22].paidCents, 218332);
    expect(after[23].paid, isTrue);
    expect(after[23].paidCents, 218331);

    // 每行本金/利息/应还/优惠逐位不变。
    for (var i = 0; i < 24; i++) {
      expect(after[i].principalCents, before[i].principal);
      expect(after[i].interestCents, before[i].interest);
      expect(after[i].totalCents, before[i].total);
      expect(after[i].discountCents, before[i].discount);
    }

    expect((await debtOf(debt50k)).dueDate, DateTime.utc(2026, 10, 29));
    expect(await readMarker(), 'done');
  });

  test('paidAndTxnLinkFollowDates_futureRemainsUnpaid_emptyLinkNormalized',
      () async {
    await seedGfBaseAccounts();
    final dates14k = [
      DateTime.utc(2026, 6, 19),
      DateTime.utc(2026, 7, 19),
      DateTime.utc(2026, 8, 19),
      DateTime.utc(2026, 9, 19),
      DateTime.utc(2026, 10, 19),
      DateTime.utc(2026, 11, 19),
      DateTime.utc(2026, 12, 19),
      DateTime.utc(2027, 1, 19),
      DateTime.utc(2027, 2, 19),
      DateTime.utc(2027, 3, 19),
      DateTime.utc(2027, 4, 19),
      DateTime.utc(2027, 5, 19),
      DateTime.utc(2027, 6, 19),
      DateTime.utc(2027, 7, 19),
      DateTime.utc(2027, 8, 19),
      DateTime.utc(2027, 9, 19),
      DateTime.utc(2027, 10, 19),
      DateTime.utc(2027, 11, 19),
      DateTime.utc(2027, 12, 19),
      DateTime.utc(2028, 1, 19),
      DateTime.utc(2028, 2, 19),
      DateTime.utc(2028, 3, 19),
      DateTime.utc(2028, 4, 19),
      DateTime.utc(2028, 5, 19),
    ];
    await seedAutoMergeTxn(
      txnId: 'txn-14k-oct',
      date: DateTime.utc(2026, 10, 19),
      debtAccountId: carrierId,
      cardAccountId: cardId,
      principalCents: 56942,
      interestCents: 3747,
      totalCents: 60689,
    );
    await seedAutoMergeTxn(
      txnId: 'txn-14k-nov',
      date: DateTime.utc(2026, 11, 19),
      debtAccountId: carrierId,
      cardAccountId: cardId,
      principalCents: 57124,
      interestCents: 3565,
      totalCents: 60689,
    );
    await seedDebtWithSchedule(
      debtId: debt14k,
      accountId: carrierId,
      totalPrincipalCents: 1400000,
      startDate: DateTime.utc(2026, 5, 19),
      dueDate: DateTime.utc(2028, 5, 19),
      rows: buildSimpleRows(
        prefix: '14k',
        dates: dates14k,
        principal: 57124,
        interest: 3565,
        paidCount: 6,
        txnByIndex: const {4: 'txn-14k-oct', 5: 'txn-14k-nov'},
      ),
    );

    final dates10k = [
      DateTime.utc(2025, 11, 9),
      DateTime.utc(2025, 12, 9),
      DateTime.utc(2026, 1, 9),
      DateTime.utc(2026, 2, 9),
      DateTime.utc(2026, 3, 9),
      DateTime.utc(2026, 4, 9),
      DateTime.utc(2026, 5, 9),
      DateTime.utc(2026, 6, 9),
      DateTime.utc(2026, 7, 9),
      DateTime.utc(2026, 8, 9),
      DateTime.utc(2026, 9, 9),
      DateTime.utc(2026, 10, 9),
      DateTime.utc(2026, 11, 9),
      DateTime.utc(2026, 12, 9),
      DateTime.utc(2027, 1, 9),
      DateTime.utc(2027, 2, 9),
      DateTime.utc(2027, 3, 9),
      DateTime.utc(2027, 4, 9),
      DateTime.utc(2027, 5, 9),
      DateTime.utc(2027, 6, 9),
      DateTime.utc(2027, 7, 9),
      DateTime.utc(2027, 8, 9),
      DateTime.utc(2027, 9, 9),
      DateTime.utc(2027, 10, 9),
    ];
    await seedAutoMergeTxn(
      txnId: 'txn-10k-nov',
      date: DateTime.utc(2026, 11, 9),
      debtAccountId: carrierId,
      cardAccountId: cardId,
      principalCents: 41732,
      interestCents: 1934,
      totalCents: 43666,
    );
    await seedDebtWithSchedule(
      debtId: debt10k,
      accountId: carrierId,
      totalPrincipalCents: 1000000,
      startDate: DateTime.utc(2025, 10, 9),
      dueDate: DateTime.utc(2027, 10, 9),
      rows: buildSimpleRows(
        prefix: '10k',
        dates: dates10k,
        principal: 41732,
        interest: 1934,
        paidCount: 13,
        // RF-3: 中间行 2026-10-09 与旧末期 2027-10-09 均为 '' 空字符串挂接。
        txnByIndex: const {11: '', 12: 'txn-10k-nov', 23: ''},
      ),
    );

    await resetMarker();
    await realignGfCardLoanSchedules(db);

    // 14k: 第 1 期 2026-05-19 已还无挂接;第 6/7 期按日期继承交易;后 17 期未还。
    final after14k = await scheduleOf(debt14k);
    expect(after14k.length, 24);
    expect(after14k[0].paymentDate, DateTime.utc(2026, 5, 19));
    expect(after14k[0].paid, isTrue);
    expect(after14k[0].paidCents, 60689);
    expect(after14k[0].transactionId, isNull);

    expect(after14k[5].paymentDate, DateTime.utc(2026, 10, 19));
    expect(after14k[5].paid, isTrue);
    expect(after14k[5].transactionId, 'txn-14k-oct');

    expect(after14k[6].paymentDate, DateTime.utc(2026, 11, 19));
    expect(after14k[6].paid, isTrue);
    expect(after14k[6].transactionId, 'txn-14k-nov');

    final unpaid14k = after14k.where((e) => !e.paid).toList();
    expect(unpaid14k.length, 17);
    expect(unpaid14k.first.paymentDate, DateTime.utc(2026, 12, 19));
    expect(unpaid14k.last.paymentDate, DateTime.utc(2028, 4, 19));
    for (final e in unpaid14k) {
      expect(e.paidCents, 0);
      expect(e.transactionId, isNull);
    }
    expect((await debtOf(debt14k)).dueDate, DateTime.utc(2028, 4, 19));

    // 两笔真实期供交易日期与分录不动,且各恰被一行引用。
    for (final id in ['txn-14k-oct', 'txn-14k-nov']) {
      final txn = await (db.select(db.transactions)
            ..where((t) => t.id.equals(id)))
          .getSingle();
      expect(
        txn.transactionDate,
        id == 'txn-14k-oct'
            ? DateTime.utc(2026, 10, 19)
            : DateTime.utc(2026, 11, 19),
      );
      final refs = after14k.where((e) => e.transactionId == id).length;
      expect(refs, 1);
    }

    // 10k: 空字符串挂接归一为 null;现末期 2027-09-09;未还 10 期。
    final after10k = await scheduleOf(debt10k);
    expect(after10k[12].paymentDate, DateTime.utc(2026, 10, 9));
    expect(after10k[12].paid, isTrue);
    expect(after10k[12].paidCents, 43666);
    expect(after10k[12].transactionId, isNull);
    expect(after10k[13].paymentDate, DateTime.utc(2026, 11, 9));
    expect(after10k[13].transactionId, 'txn-10k-nov');
    expect(after10k.where((e) => !e.paid).length, 10);
    expect(after10k.last.paymentDate, DateTime.utc(2027, 9, 9));
    expect((await debtOf(debt10k)).dueDate, DateTime.utc(2027, 9, 9));
  });

  test('outOfOrderRows_sortedBeforeShift_and_irregularOrSinglePeriod_skipped',
      () async {
    await seedGfBaseAccounts();

    // 9k: 乱序插入 4 期 → 仍应按日期升序识别并前移。
    await seedDebtWithSchedule(
      debtId: debt9k,
      accountId: carrierId,
      totalPrincipalCents: 900000,
      startDate: DateTime.utc(2026, 1, 12),
      dueDate: DateTime.utc(2026, 5, 12),
      rows: [
        (
          id: '9k-c',
          date: DateTime.utc(2026, 4, 12),
          principal: 36361,
          interest: 2669,
          total: 39030,
          discount: 0,
          paid: false,
          paidCents: 0,
          txnId: null,
        ),
        (
          id: '9k-a',
          date: DateTime.utc(2026, 2, 12),
          principal: 36128,
          interest: 2902,
          total: 39030,
          discount: 0,
          paid: true,
          paidCents: 39030,
          txnId: null,
        ),
        (
          id: '9k-d',
          date: DateTime.utc(2026, 5, 12),
          principal: 36478,
          interest: 2552,
          total: 39030,
          discount: 0,
          paid: false,
          paidCents: 0,
          txnId: null,
        ),
        (
          id: '9k-b',
          date: DateTime.utc(2026, 3, 12),
          principal: 36244,
          interest: 2786,
          total: 39030,
          discount: 0,
          paid: true,
          paidCents: 39030,
          txnId: null,
        ),
      ],
    );

    // 12k: 仅 1 期 → 期数少于 2,整笔跳过。
    await seedDebtWithSchedule(
      debtId: debt12k,
      accountId: carrierId,
      totalPrincipalCents: 1200000,
      startDate: DateTime.utc(2025, 5, 20),
      dueDate: DateTime.utc(2025, 6, 20),
      rows: buildSimpleRows(
        prefix: '12k',
        dates: [DateTime.utc(2025, 6, 20)],
        principal: 43659,
        interest: 13900,
        paidCount: 1,
      ),
    );

    // 10k: 第 3 期日期偏移 1 天(非严格逐月序列)→ 整笔跳过。
    await seedDebtWithSchedule(
      debtId: debt10k,
      accountId: carrierId,
      totalPrincipalCents: 1000000,
      startDate: DateTime.utc(2025, 10, 9),
      dueDate: DateTime.utc(2026, 1, 10),
      rows: buildSimpleRows(
        prefix: '10k',
        dates: [
          DateTime.utc(2025, 11, 9),
          DateTime.utc(2025, 12, 9),
          DateTime.utc(2026, 1, 10),
        ],
        principal: 39883,
        interest: 3783,
        paidCount: 1,
      ),
    );

    await resetMarker();
    await realignGfCardLoanSchedules(db);

    // 9k 正常前移。
    final after9k = await scheduleOf(debt9k);
    expect(
      after9k.map((e) => e.paymentDate).toList(),
      [
        DateTime.utc(2026, 1, 12),
        DateTime.utc(2026, 2, 12),
        DateTime.utc(2026, 3, 12),
        DateTime.utc(2026, 4, 12),
      ],
    );
    expect(after9k.map((e) => e.paid).toList(), [true, true, true, false]);
    expect((await debtOf(debt9k)).dueDate, DateTime.utc(2026, 4, 12));

    // 12k 仅 1 期原样不动。
    final after12k = await scheduleOf(debt12k);
    expect(after12k.single.paymentDate, DateTime.utc(2025, 6, 20));
    expect((await debtOf(debt12k)).dueDate, DateTime.utc(2025, 6, 20));

    // 10k 非严格逐月序列原样不动。
    final after10k = await scheduleOf(debt10k);
    expect(
      after10k.map((e) => e.paymentDate).toList(),
      [
        DateTime.utc(2025, 11, 9),
        DateTime.utc(2025, 12, 9),
        DateTime.utc(2026, 1, 10),
      ],
    );
    expect(after10k.map((e) => e.paid).toList(), [true, false, false]);
    expect((await debtOf(debt10k)).dueDate, DateTime.utc(2026, 1, 10));
  });

  test('nonWhitelistDebt_untouched_and_emptyDbWritesMarker', () async {
    // RF-5: 空库跑一次不报错且写入标记。
    await resetMarker();
    await realignGfCardLoanSchedules(db);
    expect(await readMarker(), 'done');

    // NFR-3: 同形态但不在清单里的债务逐位不动。
    await seedGfBaseAccounts(
      cardBalance: 100000,
      carrierBalance: 200000,
      interestBalance: 5000,
    );
    await seedAutoMergeTxn(
      txnId: 'txn-other-last',
      date: DateTime.utc(2026, 8, 19),
      debtAccountId: carrierId,
      cardAccountId: cardId,
      principalCents: 50000,
      interestCents: 1000,
      totalCents: 51000,
    );
    await seedDebtWithSchedule(
      debtId: 'other-debt-not-in-whitelist',
      accountId: carrierId,
      totalPrincipalCents: 150000,
      startDate: DateTime.utc(2026, 5, 19),
      dueDate: DateTime.utc(2026, 8, 19),
      rows: buildSimpleRows(
        prefix: 'other',
        dates: [
          DateTime.utc(2026, 6, 19),
          DateTime.utc(2026, 7, 19),
          DateTime.utc(2026, 8, 19),
        ],
        principal: 50000,
        interest: 1000,
        paidCount: 3,
        txnByIndex: const {2: 'txn-other-last'},
      ),
    );

    await resetMarker();
    await realignGfCardLoanSchedules(db);

    final afterOther = await scheduleOf('other-debt-not-in-whitelist');
    expect(
      afterOther.map((e) => e.paymentDate).toList(),
      [
        DateTime.utc(2026, 6, 19),
        DateTime.utc(2026, 7, 19),
        DateTime.utc(2026, 8, 19),
      ],
    );
    expect(afterOther[2].transactionId, 'txn-other-last');
    expect((await debtOf('other-debt-not-in-whitelist')).dueDate,
        DateTime.utc(2026, 8, 19));
    expect(await balanceOf(cardId), 100000);
    expect(await balanceOf(carrierId), 200000);
    expect(await balanceOf(interestId), 5000);
  });

  test('idempotent_markerGate_reentryWithoutMarker_and_interruptedResume',
      () async {
    await seedGfBaseAccounts();

    // ① 标记已置时直接返回,不动未前移的债(RF-5)。
    await seedDebtWithSchedule(
      debtId: debt9k,
      accountId: carrierId,
      totalPrincipalCents: 900000,
      startDate: DateTime.utc(2026, 1, 12),
      dueDate: DateTime.utc(2026, 4, 12),
      rows: buildSimpleRows(
        prefix: '9k',
        dates: [
          DateTime.utc(2026, 2, 12),
          DateTime.utc(2026, 3, 12),
          DateTime.utc(2026, 4, 12),
        ],
        principal: 36128,
        interest: 2902,
        paidCount: 1,
      ),
    );
    await db.into(db.appMeta).insert(
          AppMetaCompanion.insert(key: markerKey, value: 'done'),
          mode: InsertMode.insertOrIgnore,
        );
    await realignGfCardLoanSchedules(db);
    expect((await scheduleOf(debt9k)).first.paymentDate,
        DateTime.utc(2026, 2, 12));

    // ② 模拟中断续做:先只让 50k 与 9k 在场跑完,再补入 12k 并删标记重跑。
    await seedDebtWithSchedule(
      debtId: debt50k,
      accountId: carrierId,
      totalPrincipalCents: 5000000,
      startDate: DateTime.utc(2024, 11, 29),
      dueDate: DateTime.utc(2026, 11, 28),
      rows: build50kRows(),
    );
    await resetMarker();
    await realignGfCardLoanSchedules(db);

    final snap50k = await scheduleOf(debt50k);
    final snap9k = await scheduleOf(debt9k);
    expect(snap50k.first.paymentDate, DateTime.utc(2024, 11, 29));
    expect(snap9k.first.paymentDate, DateTime.utc(2026, 1, 12));

    // 补入第三笔 12k,删标记重跑 → 前两笔跳过不变,新债被修。
    await seedDebtWithSchedule(
      debtId: debt12k,
      accountId: carrierId,
      totalPrincipalCents: 1200000,
      startDate: DateTime.utc(2025, 5, 20),
      dueDate: DateTime.utc(2025, 8, 20),
      rows: buildSimpleRows(
        prefix: '12k',
        dates: [
          DateTime.utc(2025, 6, 20),
          DateTime.utc(2025, 7, 20),
          DateTime.utc(2025, 8, 20),
        ],
        principal: 43659,
        interest: 13900,
        paidCount: 1,
      ),
    );
    await resetMarker();
    await realignGfCardLoanSchedules(db);

    expect(await scheduleOf(debt50k), snap50k);
    expect(await scheduleOf(debt9k), snap9k);
    final snap12k = await scheduleOf(debt12k);
    expect(
      snap12k.map((e) => e.paymentDate).toList(),
      [
        DateTime.utc(2025, 5, 20),
        DateTime.utc(2025, 6, 20),
        DateTime.utc(2025, 7, 20),
      ],
    );
    expect(await readMarker(), 'done');

    // ③ 全部修完后再删标记重跑:逐行零变化。
    await resetMarker();
    await realignGfCardLoanSchedules(db);
    expect(await scheduleOf(debt50k), snap50k);
    expect(await scheduleOf(debt9k), snap9k);
    expect(await scheduleOf(debt12k), snap12k);
  });

  test('reverses50kPhantomLastTxn_restoresThreeAccountBalances_noTombstone',
      () async {
    await seedGfBaseAccounts(
      cardBalance: 581757,
      carrierBalance: 1883330,
      interestBalance: 308594,
    );
    const octTxn = '0b41159c-ae48-4a7a-a41f-4da4effacf66';
    const phantomTxn = '51b5612a-5241-4519-b503-3d6bc342042c';
    await seedAutoMergeTxn(
      txnId: octTxn,
      date: DateTime.utc(2026, 10, 29),
      debtAccountId: carrierId,
      cardAccountId: cardId,
      principalCents: 216689,
      interestCents: 1643,
      totalCents: 218332,
    );
    await seedAutoMergeTxn(
      txnId: phantomTxn,
      date: DateTime.utc(2026, 11, 29),
      debtAccountId: carrierId,
      cardAccountId: cardId,
      principalCents: 217508,
      interestCents: 823,
      totalCents: 218331,
    );
    await seedDebtWithSchedule(
      debtId: debt50k,
      accountId: carrierId,
      totalPrincipalCents: 5000000,
      startDate: DateTime.utc(2024, 11, 29),
      dueDate: DateTime.utc(2026, 11, 28),
      rows: build50kRows(octTxnId: octTxn, novTxnId: phantomTxn),
    );

    await resetMarker();
    await realignGfCardLoanSchedules(db);

    // 幻影交易及分录已彻底删除,且不写同步墓碑。
    expect(
      await (db.select(db.transactions)..where((t) => t.id.equals(phantomTxn)))
          .get(),
      isEmpty,
    );
    expect(
      await (db.select(db.transactionEntries)
            ..where((e) => e.transactionId.equals(phantomTxn)))
          .get(),
      isEmpty,
    );
    expect(await db.select(db.syncTombstones).get(), isEmpty);

    // 10-29 真实期供交易健在且改挂在新第 24 期(2026-10-29)。
    expect(
      await (db.select(db.transactions)..where((t) => t.id.equals(octTxn)))
          .get(),
      hasLength(1),
    );
    final after = await scheduleOf(debt50k);
    expect(after.any((e) => e.transactionId == phantomTxn), isFalse);
    expect(after.last.paymentDate, DateTime.utc(2026, 10, 29));
    expect(after.last.transactionId, octTxn);
    expect(after.last.paidCents, 218331);
    expect((await debtOf(debt50k)).dueDate, DateTime.utc(2026, 10, 29));

    // 三账户余额精确回位到验收真值。
    expect(await balanceOf(cardId), 363426);
    expect(await balanceOf(carrierId), 2100838);
    expect(await balanceOf(interestId), 307771);
    expect(await readMarker(), 'done');
  });

  test('zeroInterestLastTxn_twoLegsDeleted_extraLegSkipped', () async {
    await seedGfBaseAccounts(
      cardBalance: 100000,
      carrierBalance: 200000,
      interestBalance: 1000,
    );

    // 零息两腿合规并入交易(debt9k) → 删除冲销并前移。
    await seedAutoMergeTxn(
      txnId: 'txn-zero-int-ok',
      date: DateTime.utc(2026, 3, 12),
      debtAccountId: carrierId,
      cardAccountId: cardId,
      principalCents: 50000,
      interestCents: 0,
      totalCents: 50000,
    );
    await seedDebtWithSchedule(
      debtId: debt9k,
      accountId: carrierId,
      totalPrincipalCents: 100000,
      startDate: DateTime.utc(2026, 1, 12),
      dueDate: DateTime.utc(2026, 3, 12),
      rows: buildSimpleRows(
        prefix: '9k-zi',
        dates: [DateTime.utc(2026, 2, 12), DateTime.utc(2026, 3, 12)],
        principal: 50000,
        interest: 0,
        paidCount: 2,
        txnByIndex: const {1: 'txn-zero-int-ok'},
      ),
    );

    // 零息但多出第三腿(debt12k) → 形态不符,整笔跳过不动。
    await seedAutoMergeTxn(
      txnId: 'txn-zero-int-extra',
      date: DateTime.utc(2025, 7, 20),
      debtAccountId: carrierId,
      cardAccountId: cardId,
      principalCents: 50000,
      interestCents: 0,
      totalCents: 50000,
    );
    await db.into(db.transactionEntries).insert(
          TransactionEntriesCompanion.insert(
            id: 'txn-zero-int-extra-bonus',
            transactionId: 'txn-zero-int-extra',
            accountId: interestId,
            chartOfAccountCode: '5001',
            debitCents: 0,
            creditCents: 0,
            note: '多余分录',
          ),
        );
    await seedDebtWithSchedule(
      debtId: debt12k,
      accountId: carrierId,
      totalPrincipalCents: 100000,
      startDate: DateTime.utc(2025, 5, 20),
      dueDate: DateTime.utc(2025, 7, 20),
      rows: buildSimpleRows(
        prefix: '12k-zi',
        dates: [DateTime.utc(2025, 6, 20), DateTime.utc(2025, 7, 20)],
        principal: 50000,
        interest: 0,
        paidCount: 2,
        txnByIndex: const {1: 'txn-zero-int-extra'},
      ),
    );

    await resetMarker();
    await realignGfCardLoanSchedules(db);

    // 9k 已冲销并前移。
    expect(
      await (db.select(db.transactions)
            ..where((t) => t.id.equals('txn-zero-int-ok')))
          .get(),
      isEmpty,
    );
    expect((await scheduleOf(debt9k)).map((e) => e.paymentDate).toList(), [
      DateTime.utc(2026, 1, 12),
      DateTime.utc(2026, 2, 12),
    ]);
    expect(await balanceOf(cardId), 50000);
    expect(await balanceOf(carrierId), 250000);
    expect(await balanceOf(interestId), 1000);

    // 12k 多一腿整笔原样不动。
    expect(
      await (db.select(db.transactions)
            ..where((t) => t.id.equals('txn-zero-int-extra')))
          .get(),
      hasLength(1),
    );
    expect((await scheduleOf(debt12k)).map((e) => e.paymentDate).toList(), [
      DateTime.utc(2025, 6, 20),
      DateTime.utc(2025, 7, 20),
    ]);
  });

  test('mismatchedLastTxn_leavesDebtUntouched_siblingStillRepaired', () async {
    Future<void> runMismatchCase(
      String caseName,
      Future<void> Function(AppDatabase localDb) seedBad50k,
    ) async {
      // 复用当前测试的单实例内存库并逐轮清空表,避免 Drift 多库告警。
      await db.delete(db.paymentScheduleEntries).go();
      await db.delete(db.debts).go();
      await db.delete(db.transactionEntries).go();
      await db.delete(db.transactions).go();
      await db.delete(db.accounts).go();
      await db.delete(db.appMeta).go();
      final localDb = db;

      Future<void> insertAccount({
        required String id,
        required String name,
        required int accountType,
        required int category,
        required int balance,
      }) async {
        await localDb.into(localDb.accounts).insert(AccountsCompanion.insert(
              id: id,
              name: name,
              accountType: accountType,
              category: category,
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
              updatedAt: DateTime.utc(2026, 1, 1),
            ));
      }

      await insertAccount(
        id: cardId,
        name: '广发银行信用卡',
        accountType: 2,
        category: 2,
        balance: 581757,
      );
      await insertAccount(
        id: carrierId,
        name: '广发财智金',
        accountType: 2,
        category: 7,
        balance: 1883330,
      );
      await insertAccount(
        id: interestId,
        name: '贷款利息',
        accountType: 5,
        category: 8,
        balance: 308594,
      );

      await seedBad50k(localDb);

      // 同批合规兄弟债(14k,无末期交易)必须照常修复。
      await localDb.into(localDb.debts).insert(DebtsCompanion.insert(
            id: debt14k,
            accountId: carrierId,
            counterparty: '广发银行',
            interestRate: 0.0383,
            amortizationMethod: 1,
            startDate: DateTime.utc(2026, 5, 19),
            dueDate: DateTime.utc(2026, 7, 19),
            totalPrincipalCents: 140000,
            debtType: 1,
            subtype: 'card_loan',
            contact: '',
            contractRef: '',
            collectionAccountId: const Value(cardId),
            version: 1,
            createdAt: DateTime.utc(2026, 9, 17),
            updatedAt: DateTime.utc(2026, 9, 17),
          ));
      for (final item in [
        ('sib-1', DateTime.utc(2026, 6, 19), true, 60689),
        ('sib-2', DateTime.utc(2026, 7, 19), false, 0),
      ]) {
        await localDb.into(localDb.paymentScheduleEntries).insert(
              PaymentScheduleEntriesCompanion.insert(
                id: item.$1,
                debtId: debt14k,
                paymentDate: item.$2,
                principalCents: 57124,
                interestCents: 3565,
                totalCents: 60689,
                paid: item.$3,
                paidCents: item.$4,
                transactionId: const Value(null),
              ),
            );
      }

      await (localDb.delete(localDb.appMeta)
            ..where((m) => m.key.equals(markerKey)))
          .go();
      await realignGfCardLoanSchedules(localDb);

      // 不符形态的 50k 整笔原样不动:日期未移、交易仍在、余额未变。
      final badRows = await (localDb.select(localDb.paymentScheduleEntries)
            ..where((e) => e.debtId.equals(debt50k)))
          .get();
      badRows.sort((a, b) => a.paymentDate.compareTo(b.paymentDate));
      expect(badRows.first.paymentDate, DateTime.utc(2024, 12, 29),
          reason: '$caseName: 期表不得前移');
      expect(badRows.last.paymentDate, DateTime.utc(2025, 1, 29),
          reason: '$caseName: 末期日期不得改动');
      expect(
        await (localDb.select(localDb.transactions)
              ..where((t) => t.id.equals('bad-txn')))
            .get(),
        hasLength(1),
        reason: '$caseName: 交易不得被删除',
      );
      expect(
        (await (localDb.select(localDb.accounts)
                  ..where((a) => a.id.equals(cardId)))
                .getSingle())
            .currentBalanceCents,
        581757,
        reason: '$caseName: 卡余额不得变化',
      );
      expect(
        (await (localDb.select(localDb.accounts)
                  ..where((a) => a.id.equals(carrierId)))
                .getSingle())
            .currentBalanceCents,
        1883330,
        reason: '$caseName: 载体余额不得变化',
      );
      expect(
        (await (localDb.select(localDb.accounts)
                  ..where((a) => a.id.equals(interestId)))
                .getSingle())
            .currentBalanceCents,
        308594,
        reason: '$caseName: 利息余额不得变化',
      );

      // 兄弟债 14k 照常前移。
      final sibRows = await (localDb.select(localDb.paymentScheduleEntries)
            ..where((e) => e.debtId.equals(debt14k)))
          .get();
      sibRows.sort((a, b) => a.paymentDate.compareTo(b.paymentDate));
      expect(sibRows.first.paymentDate, DateTime.utc(2026, 5, 19),
          reason: '$caseName: 兄弟债应照常前移');
    }

    Future<void> seed50kTwoPeriod(
      AppDatabase localDb, {
      String? collectionId = cardId,
      DateTime? txnDate,
      String txnDesc = '信用卡分期 广发银行',
      int entryPrincipal = 217508,
      int entryInterest = 823,
      int entryTotal = 218331,
      int principalCredit = 0,
      String interestAccId = interestId,
      bool addFourthLeg = false,
    }) async {
      await localDb.into(localDb.debts).insert(DebtsCompanion.insert(
            id: debt50k,
            accountId: carrierId,
            counterparty: '广发银行',
            interestRate: 0.0454,
            amortizationMethod: 1,
            startDate: DateTime.utc(2024, 11, 29),
            dueDate: DateTime.utc(2025, 1, 29),
            totalPrincipalCents: 435016,
            debtType: 1,
            subtype: 'card_loan',
            contact: '',
            contractRef: '',
            collectionAccountId: Value(collectionId),
            version: 1,
            createdAt: DateTime.utc(2026, 9, 17),
            updatedAt: DateTime.utc(2026, 9, 17),
          ));
      await localDb.into(localDb.paymentScheduleEntries).insert(
            PaymentScheduleEntriesCompanion.insert(
              id: 'b-1',
              debtId: debt50k,
              paymentDate: DateTime.utc(2024, 12, 29),
              principalCents: 217508,
              interestCents: 823,
              totalCents: 218331,
              paid: true,
              paidCents: 218331,
              transactionId: const Value(null),
            ),
          );
      await localDb.into(localDb.paymentScheduleEntries).insert(
            PaymentScheduleEntriesCompanion.insert(
              id: 'b-2',
              debtId: debt50k,
              paymentDate: DateTime.utc(2025, 1, 29),
              principalCents: 217508,
              interestCents: 823,
              totalCents: 218331,
              paid: true,
              paidCents: 218331,
              transactionId: const Value('bad-txn'),
            ),
          );
      await localDb.into(localDb.transactions).insert(
            TransactionsCompanion.insert(
              id: 'bad-txn',
              transactionDate: txnDate ?? DateTime.utc(2025, 1, 29),
              description: txnDesc,
              version: 1,
              createdAt: DateTime.utc(2026, 11, 30),
              updatedAt: DateTime.utc(2026, 11, 30),
            ),
          );
      await localDb.into(localDb.transactionEntries).insert(
            TransactionEntriesCompanion.insert(
              id: 'bad-p',
              transactionId: 'bad-txn',
              accountId: carrierId,
              chartOfAccountCode: '2001',
              debitCents: entryPrincipal,
              creditCents: principalCredit,
              note: '',
            ),
          );
      await localDb.into(localDb.transactionEntries).insert(
            TransactionEntriesCompanion.insert(
              id: 'bad-i',
              transactionId: 'bad-txn',
              accountId: interestAccId,
              chartOfAccountCode: '5001',
              debitCents: entryInterest,
              creditCents: 0,
              note: '利息',
            ),
          );
      await localDb.into(localDb.transactionEntries).insert(
            TransactionEntriesCompanion.insert(
              id: 'bad-c',
              transactionId: 'bad-txn',
              accountId: cardId,
              chartOfAccountCode: '2001',
              debitCents: 0,
              creditCents: entryTotal,
              note: '',
            ),
          );
      if (addFourthLeg) {
        await localDb.into(localDb.transactionEntries).insert(
              TransactionEntriesCompanion.insert(
                id: 'bad-extra',
                transactionId: 'bad-txn',
                accountId: carrierId,
                chartOfAccountCode: '2001',
                debitCents: 100,
                creditCents: 0,
                note: '贴息',
              ),
            );
      }
    }

    await runMismatchCase(
      '描述不符',
      (d) => seed50kTwoPeriod(d, txnDesc: '手工还款 广发银行'),
    );
    await runMismatchCase(
      '多出一腿',
      (d) => seed50kTwoPeriod(d, addFourthLeg: true),
    );
    await runMismatchCase(
      '日期差一天',
      (d) => seed50kTwoPeriod(d, txnDate: DateTime.utc(2025, 1, 30)),
    );
    await runMismatchCase(
      '本金差一分',
      (d) => seed50kTwoPeriod(d, entryPrincipal: 217507),
    );
    await runMismatchCase(
      '反方向金额非零',
      (d) => seed50kTwoPeriod(d, principalCredit: 1),
    );
    await runMismatchCase(
      '已解挂(collectionAccountId为空)',
      (d) => seed50kTwoPeriod(d, collectionId: null),
    );
    await runMismatchCase(
      '利息腿落在非支出类账户',
      (d) async {
        await d.into(d.accounts).insert(AccountsCompanion.insert(
              id: 'fake-interest-liability',
              name: '贷款利息',
              accountType: 2,
              category: 7,
              currencyCode: 'CNY',
              initialBalanceCents: 0,
              currentBalanceCents: 0,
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
              updatedAt: DateTime.utc(2026, 1, 1),
            ));
        await seed50kTwoPeriod(d, interestAccId: 'fake-interest-liability');
      },
    );
  });

  test('danglingLastTxnLink_shiftsWithoutErrorOrBalanceChange', () async {
    await seedGfBaseAccounts(
      cardBalance: 363426,
      carrierBalance: 2100838,
      interestBalance: 307771,
    );
    await seedDebtWithSchedule(
      debtId: debt50k,
      accountId: carrierId,
      totalPrincipalCents: 5000000,
      startDate: DateTime.utc(2024, 11, 29),
      dueDate: DateTime.utc(2026, 11, 28),
      rows: build50kRows(novTxnId: 'txn-already-deleted-before'),
    );

    await resetMarker();
    await realignGfCardLoanSchedules(db);

    final after = await scheduleOf(debt50k);
    expect(after.first.paymentDate, DateTime.utc(2024, 11, 29));
    expect(after.last.paymentDate, DateTime.utc(2026, 10, 29));
    expect(after.any((e) => e.transactionId == 'txn-already-deleted-before'),
        isFalse);
    expect((await debtOf(debt50k)).dueDate, DateTime.utc(2026, 10, 29));
    expect(await balanceOf(cardId), 363426);
    expect(await balanceOf(carrierId), 2100838);
    expect(await balanceOf(interestId), 307771);
    expect(await readMarker(), 'done');
  });

  test('midDebtFailure_rollsBackTxnDeletionAndBalances_andRetrySucceeds',
      () async {
    await seedGfBaseAccounts(
      cardBalance: 581757,
      carrierBalance: 1883330,
      interestBalance: 308594,
    );
    const phantomTxn = '51b5612a-5241-4519-b503-3d6bc342042c';
    await seedAutoMergeTxn(
      txnId: phantomTxn,
      date: DateTime.utc(2026, 11, 29),
      debtAccountId: carrierId,
      cardAccountId: cardId,
      principalCents: 217508,
      interestCents: 823,
      totalCents: 218331,
    );
    await seedDebtWithSchedule(
      debtId: debt50k,
      accountId: carrierId,
      totalPrincipalCents: 5000000,
      startDate: DateTime.utc(2024, 11, 29),
      dueDate: DateTime.utc(2026, 11, 28),
      rows: build50kRows(novTxnId: phantomTxn),
    );

    await resetMarker();
    // 用真实 SQLite 触发器在「更新期表」这一步抛错,验证外层事务能把
    // 嵌套的 txns.delete(交易与三账户余额)一并回滚(无测试专用生产钩子)。
    await db.customStatement('''
      CREATE TRIGGER f79_fail_schedule_update
      BEFORE UPDATE ON payment_schedule_entries
      BEGIN
        SELECT RAISE(ABORT, 'simulated mid-debt failure');
      END;
    ''');

    await expectLater(
      () => realignGfCardLoanSchedules(db),
      throwsA(anything),
    );

    // 整笔回滚:交易与三条分录完好、三账户余额原值、期表与到期日未改、无标记。
    expect(
      await (db.select(db.transactions)..where((t) => t.id.equals(phantomTxn)))
          .get(),
      hasLength(1),
    );
    expect(
      await (db.select(db.transactionEntries)
            ..where((e) => e.transactionId.equals(phantomTxn)))
          .get(),
      hasLength(3),
    );
    expect(await balanceOf(cardId), 581757);
    expect(await balanceOf(carrierId), 1883330);
    expect(await balanceOf(interestId), 308594);
    expect((await scheduleOf(debt50k)).first.paymentDate,
        DateTime.utc(2024, 12, 29));
    expect((await debtOf(debt50k)).dueDate, DateTime.utc(2026, 11, 28));
    expect(await readMarker(), isNull);

    // 故障排除后重跑:整笔成功落地并写入标记。
    await db.customStatement('DROP TRIGGER f79_fail_schedule_update');
    await realignGfCardLoanSchedules(db);

    expect(
      await (db.select(db.transactions)..where((t) => t.id.equals(phantomTxn)))
          .get(),
      isEmpty,
    );
    expect(await balanceOf(cardId), 363426);
    expect(await balanceOf(carrierId), 2100838);
    expect(await balanceOf(interestId), 307771);
    expect((await scheduleOf(debt50k)).last.paymentDate,
        DateTime.utc(2026, 10, 29));
    expect((await debtOf(debt50k)).dueDate, DateTime.utc(2026, 10, 29));
    expect(await readMarker(), 'done');
  });

  test('pipelineInvocation_runsRealignAndSetsMarker_backupRestoreScenario',
      () async {
    await seedGfBaseAccounts(
      cardBalance: 581757,
      carrierBalance: 1883330,
      interestBalance: 308594,
    );
    const phantomTxn = '51b5612a-5241-4519-b503-3d6bc342042c';
    await seedAutoMergeTxn(
      txnId: phantomTxn,
      date: DateTime.utc(2026, 11, 29),
      debtAccountId: carrierId,
      cardAccountId: cardId,
      principalCents: 217508,
      interestCents: 823,
      totalCents: 218331,
    );
    await seedDebtWithSchedule(
      debtId: debt50k,
      accountId: carrierId,
      totalPrincipalCents: 5000000,
      startDate: DateTime.utc(2024, 11, 29),
      dueDate: DateTime.utc(2026, 11, 28),
      rows: build50kRows(novTxnId: phantomTxn),
    );

    // 模拟从修复前的数据库文件备份恢复:历史修复标记都在,独缺 F79 完成标记。
    await resetMarker();
    await runRepaymentHistoryRepairOnce(db);

    expect(await readMarker(), 'done');
    expect((await debtOf(debt50k)).dueDate, DateTime.utc(2026, 10, 29));
    expect(await balanceOf(cardId), 363426);
    expect(await balanceOf(carrierId), 2100838);
    expect(await balanceOf(interestId), 307771);
  });

  test('repairBeforeCatchup_fiveDebtsEndState_andNoNewMergeOn20261208',
      () async {
    await seedGfBaseAccounts(
      cardBalance: 581757,
      carrierBalance: 1883330,
      interestBalance: 308594,
    );

    // 1) 50k(2024-11-29 放款,含 10-29 真实交易 + 11-29 幻影交易)。
    const oct50k = '0b41159c-ae48-4a7a-a41f-4da4effacf66';
    const phantom50k = '51b5612a-5241-4519-b503-3d6bc342042c';
    await seedAutoMergeTxn(
      txnId: oct50k,
      date: DateTime.utc(2026, 10, 29),
      debtAccountId: carrierId,
      cardAccountId: cardId,
      principalCents: 216689,
      interestCents: 1643,
      totalCents: 218332,
    );
    await seedAutoMergeTxn(
      txnId: phantom50k,
      date: DateTime.utc(2026, 11, 29),
      debtAccountId: carrierId,
      cardAccountId: cardId,
      principalCents: 217508,
      interestCents: 823,
      totalCents: 218331,
    );
    await seedDebtWithSchedule(
      debtId: debt50k,
      accountId: carrierId,
      totalPrincipalCents: 5000000,
      startDate: DateTime.utc(2024, 11, 29),
      dueDate: DateTime.utc(2026, 11, 28),
      rows: build50kRows(octTxnId: oct50k, novTxnId: phantom50k),
    );

    // 2) 12k(2025-05-20 放款,前 18 期已还,第 19..24 期 2026-12-20..2027-05-20 未还)。
    await seedDebtWithSchedule(
      debtId: debt12k,
      accountId: carrierId,
      totalPrincipalCents: 1200000,
      startDate: DateTime.utc(2025, 5, 20),
      dueDate: DateTime.utc(2027, 5, 20),
      rows: buildSimpleRows(
        prefix: '12k',
        dates: [
          DateTime.utc(2025, 6, 20),
          DateTime.utc(2025, 7, 20),
          DateTime.utc(2025, 8, 20),
          DateTime.utc(2025, 9, 20),
          DateTime.utc(2025, 10, 20),
          DateTime.utc(2025, 11, 20),
          DateTime.utc(2025, 12, 20),
          DateTime.utc(2026, 1, 20),
          DateTime.utc(2026, 2, 20),
          DateTime.utc(2026, 3, 20),
          DateTime.utc(2026, 4, 20),
          DateTime.utc(2026, 5, 20),
          DateTime.utc(2026, 6, 20),
          DateTime.utc(2026, 7, 20),
          DateTime.utc(2026, 8, 20),
          DateTime.utc(2026, 9, 20),
          DateTime.utc(2026, 10, 20),
          DateTime.utc(2026, 11, 20),
          DateTime.utc(2026, 12, 20),
          DateTime.utc(2027, 1, 20),
          DateTime.utc(2027, 2, 20),
          DateTime.utc(2027, 3, 20),
          DateTime.utc(2027, 4, 20),
          DateTime.utc(2027, 5, 20),
        ],
        principal: 50000,
        interest: 7559,
        paidCount: 18,
      ),
    );

    // 3) 10k(2025-10-09 放款,前 13 期已还,第 14..24 期 2026-12-09..2027-10-09 未还)。
    await seedDebtWithSchedule(
      debtId: debt10k,
      accountId: carrierId,
      totalPrincipalCents: 1000000,
      startDate: DateTime.utc(2025, 10, 9),
      dueDate: DateTime.utc(2027, 10, 9),
      rows: buildSimpleRows(
        prefix: '10k',
        dates: [
          DateTime.utc(2025, 11, 9),
          DateTime.utc(2025, 12, 9),
          DateTime.utc(2026, 1, 9),
          DateTime.utc(2026, 2, 9),
          DateTime.utc(2026, 3, 9),
          DateTime.utc(2026, 4, 9),
          DateTime.utc(2026, 5, 9),
          DateTime.utc(2026, 6, 9),
          DateTime.utc(2026, 7, 9),
          DateTime.utc(2026, 8, 9),
          DateTime.utc(2026, 9, 9),
          DateTime.utc(2026, 10, 9),
          DateTime.utc(2026, 11, 9),
          DateTime.utc(2026, 12, 9),
          DateTime.utc(2027, 1, 9),
          DateTime.utc(2027, 2, 9),
          DateTime.utc(2027, 3, 9),
          DateTime.utc(2027, 4, 9),
          DateTime.utc(2027, 5, 9),
          DateTime.utc(2027, 6, 9),
          DateTime.utc(2027, 7, 9),
          DateTime.utc(2027, 8, 9),
          DateTime.utc(2027, 9, 9),
          DateTime.utc(2027, 10, 9),
        ],
        principal: 41666,
        interest: 2000,
        paidCount: 13,
      ),
    );

    // 4) 9k(2026-01-12 放款,前 10 期已还,第 11..24 期 2026-12-12..2028-01-12 未还)。
    await seedDebtWithSchedule(
      debtId: debt9k,
      accountId: carrierId,
      totalPrincipalCents: 900000,
      startDate: DateTime.utc(2026, 1, 12),
      dueDate: DateTime.utc(2028, 1, 12),
      rows: buildSimpleRows(
        prefix: '9k',
        dates: [
          DateTime.utc(2026, 2, 12),
          DateTime.utc(2026, 3, 12),
          DateTime.utc(2026, 4, 12),
          DateTime.utc(2026, 5, 12),
          DateTime.utc(2026, 6, 12),
          DateTime.utc(2026, 7, 12),
          DateTime.utc(2026, 8, 12),
          DateTime.utc(2026, 9, 12),
          DateTime.utc(2026, 10, 12),
          DateTime.utc(2026, 11, 12),
          DateTime.utc(2026, 12, 12),
          DateTime.utc(2027, 1, 12),
          DateTime.utc(2027, 2, 12),
          DateTime.utc(2027, 3, 12),
          DateTime.utc(2027, 4, 12),
          DateTime.utc(2027, 5, 12),
          DateTime.utc(2027, 6, 12),
          DateTime.utc(2027, 7, 12),
          DateTime.utc(2027, 8, 12),
          DateTime.utc(2027, 9, 12),
          DateTime.utc(2027, 10, 12),
          DateTime.utc(2027, 11, 12),
          DateTime.utc(2027, 12, 12),
          DateTime.utc(2028, 1, 12),
        ],
        principal: 37500,
        interest: 1530,
        paidCount: 10,
      ),
    );

    // 5) 14k(2026-05-19 放款,前 6 期已还,第 7..24 期 2026-12-19..2028-05-19 未还)。
    await seedDebtWithSchedule(
      debtId: debt14k,
      accountId: carrierId,
      totalPrincipalCents: 1400000,
      startDate: DateTime.utc(2026, 5, 19),
      dueDate: DateTime.utc(2028, 5, 19),
      rows: buildSimpleRows(
        prefix: '14k',
        dates: [
          DateTime.utc(2026, 6, 19),
          DateTime.utc(2026, 7, 19),
          DateTime.utc(2026, 8, 19),
          DateTime.utc(2026, 9, 19),
          DateTime.utc(2026, 10, 19),
          DateTime.utc(2026, 11, 19),
          DateTime.utc(2026, 12, 19),
          DateTime.utc(2027, 1, 19),
          DateTime.utc(2027, 2, 19),
          DateTime.utc(2027, 3, 19),
          DateTime.utc(2027, 4, 19),
          DateTime.utc(2027, 5, 19),
          DateTime.utc(2027, 6, 19),
          DateTime.utc(2027, 7, 19),
          DateTime.utc(2027, 8, 19),
          DateTime.utc(2027, 9, 19),
          DateTime.utc(2027, 10, 19),
          DateTime.utc(2027, 11, 19),
          DateTime.utc(2027, 12, 19),
          DateTime.utc(2028, 1, 19),
          DateTime.utc(2028, 2, 19),
          DateTime.utc(2028, 3, 19),
          DateTime.utc(2028, 4, 19),
          DateTime.utc(2028, 5, 19),
        ],
        principal: 58333,
        interest: 2356,
        paidCount: 6,
      ),
    );

    // 启动时序:先跑修复链,再跑自动并入(固定「今天」= 2026-12-08)。
    await resetMarker();
    await runRepaymentHistoryRepairOnce(db);

    final txnCountAfterRepair =
        (await db.select(db.transactions).get()).length;
    expect(txnCountAfterRepair, 1); // 仅余 10-29 真实期供

    final txns = TransactionLocalDataSource(db, BalanceLocalUpdater(db));
    final debts = DebtLocalDataSource(db, txns);
    await debts.catchupCardLoanMerges(now: DateTime.utc(2026, 12, 8));

    // 自动并入不得再生成任何交易,三账户余额纹丝不动。
    expect((await db.select(db.transactions).get()).length,
        txnCountAfterRepair);
    expect(await balanceOf(cardId), 363426);
    expect(await balanceOf(carrierId), 2100838);
    expect(await balanceOf(interestId), 307771);

    // 五笔验收真值:末期到期日与剩余未还期数精确对齐银行。
    final expected = <(String, DateTime, int)>[
      (debt50k, DateTime.utc(2026, 10, 29), 0),
      (debt12k, DateTime.utc(2027, 4, 20), 5),
      (debt10k, DateTime.utc(2027, 9, 9), 10),
      (debt9k, DateTime.utc(2027, 12, 12), 13),
      (debt14k, DateTime.utc(2028, 4, 19), 17),
    ];
    for (final item in expected) {
      final rows = await scheduleOf(item.$1);
      expect(rows.last.paymentDate, item.$2, reason: '末期日期: ${item.$1}');
      expect((await debtOf(item.$1)).dueDate, item.$2,
          reason: 'dueDate: ${item.$1}');
      expect(rows.where((e) => !e.paid).length, item.$3,
          reason: '剩余未还期数: ${item.$1}');
    }
  });
}
