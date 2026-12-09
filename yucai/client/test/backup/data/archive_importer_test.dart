// ArchiveImporter tests — full-replace semantics from a G-exporter envelope
// (round-trip: export local → import into fresh store → facets equal) and
// rollback on bad payloads.
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:yucai_client/backup/data/archive_importer.dart';
import 'package:yucai_client/backup/data/local_snapshot_exporter.dart';
import 'package:yucai_client/core/localdb/app_database.dart' as db
    hide Holding, Transaction, TransactionEntry;
import 'package:yucai_client/debt/data/debt_local_ds.dart';
import 'package:yucai_client/debt/domain/entities/debt_entity.dart';
import 'package:yucai_client/debt/domain/interest_rule.dart';
import 'package:yucai_client/debt/domain/value_objects.dart';
import 'package:yucai_client/transaction/data/balance_updater.dart';
import 'package:yucai_client/transaction/data/transaction_local_ds.dart';

void main() {
  late db.AppDatabase source;
  late db.AppDatabase target;
  late ArchiveImporter importer;

  setUp(() {
    source = db.AppDatabase(NativeDatabase.memory());
    target = db.AppDatabase(NativeDatabase.memory());
    importer = ArchiveImporter(target);
  });

  tearDown(() async {
    await source.close();
    await target.close();
  });

  Future<void> seed(String id) => source.accountDao.insertAccount(
        db.AccountsCompanion.insert(
          id: id,
          name: 'n-$id',
          accountType: 1,
          category: 2,
          currencyCode: 'CNY',
          initialBalanceCents: 100,
          currentBalanceCents: 50,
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
          createdAt: DateTime.utc(2026, 8, 23),
          updatedAt: DateTime.utc(2026, 8, 23),
        ),
      );

  test('export → import round-trip replaces the target store', () async {
    await seed('a1');
    await seed('a2');
    final envelope = await LocalSnapshotExporter(source).exportAll();

    await importer.importAll(envelope);

    final rows = await target.accountDao.getAllAccounts();
    expect(rows.map((a) => a.id).toSet(), {'a1', 'a2'});
    expect(rows.first.currentBalanceCents, 50);
    expect(rows.first.name, contains('a'));
  });

  test('import over an existing store replaces (not merges)', () async {
    await seed('old');
    await target.accountDao.insertAccount(db.AccountsCompanion.insert(
      id: 'stale',
      name: 'stale',
      accountType: 1,
      category: 2,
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
      createdAt: DateTime.now().toUtc(),
      updatedAt: DateTime.now().toUtc(),
    ));
    final envelope = await LocalSnapshotExporter(source).exportAll();
    await importer.importAll(envelope);
    final rows = await target.accountDao.getAllAccounts();
    expect(rows.map((a) => a.id), isNot(contains('stale')));
    expect(rows, hasLength(1)); // source held only 'old'
  });

  // F76(FR-11):计息规则是本机私有列。本机备份导出再导入之后,这笔贷款仍是
  // 按日计息,期表逐位相同。用交付的数据层建一笔微粒贷(还款日 10、按日计息)。
  test('F76:按日计息的贷款备份往返后仍是按日计息,期表逐位相同', () async {
    await seed('acc-loan');
    DebtLocalDataSource debtsOf(db.AppDatabase on) => DebtLocalDataSource(
        on, TransactionLocalDataSource(on, BalanceLocalUpdater(on)));
    final sourceDebts = debtsOf(source);
    final created = await sourceDebts.create(
      accountId: 'acc-loan',
      counterparty: '微粒贷',
      interestRate: 0.144,
      amortizationIndex: 0,
      startDate: DateTime.utc(2026, 12, 5),
      dueDate: DateTime.utc(2028, 12, 10),
      totalPrincipalCents: 1000000,
      type: DebtType.borrowedIn,
      subtype: DebtSubtypes.creditLoan,
      billingDay: 10,
      interestRule: InterestRule.daily,
    );
    // 一期的(编号, 日期, 本金, 利息, 应还, 已还标记)。
    List<(String, String, int, int, int, bool)> rowsOf(DebtDetail detail) => [
          for (final e in detail.schedule)
            (e.id, e.paymentDate.toIso8601String().substring(0, 10),
                e.principalCents, e.interestCents, e.totalCents, e.paid)
        ];
    final before = rowsOf(await sourceDebts.get(created.id));
    expect(before, hasLength(24));
    expect(before.first.$2, '2027-01-10');
    expect((before.first.$3, before.first.$4, before.first.$5), (34376, 14000, 48376));

    final envelope = await LocalSnapshotExporter(source).exportAll();
    await importer.importAll(envelope);

    final restored = await debtsOf(target).get(created.id);
    expect(restored.debt.interestRule, InterestRule.daily);
    expect(rowsOf(restored), before);
  });

  test('bad payload rolls back (target untouched)', () async {
    await target.accountDao.insertAccount(db.AccountsCompanion.insert(
      id: 'keep',
      name: 'keep',
      accountType: 1,
      category: 2,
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
      createdAt: DateTime.now().toUtc(),
      updatedAt: DateTime.now().toUtc(),
    ));
    // Envelope with a broken account row (missing required name → drift
    // constraint failure inside the tx).
    // Our importer defaults missing fields — the rollback proof uses a
    // duplicate PK instead.
    final dup = jsonEncode({
      'version': 1,
      'modules': {
        'account': [
          {'ID': 'x1'},
          {'ID': 'x1'},
        ]
      }
    });
    final unsupported = jsonEncode({'version': 2, 'modules': {}});
    expect(() => importer.importAll(utf8.encode(unsupported)),
        throwsA(anything)); // unsupported version
    expect(() => importer.importAll(utf8.encode(dup)), throwsA(anything));
    expect(await target.accountDao.getAllAccounts(),
        hasLength(1)); // 'keep' survived both attempts
  });
}
