// F81 间接写之后刷新交易(spec FR-2;design ADR-16):债务、持仓、模板的远端
// 写会在服务端顺带产生交易(还款、买卖、模板记账),而列表读的是本机镜像。
// 三个仓库的远端写成功之后,除了现有的不等待的本模块重建,再等一次交易
// 模块的刷新。游客与绑定离线下写的是本机,不刷新。
import 'package:dartz/dartz.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:yucai_client/binding/data/bound_mirror.dart';
import 'package:yucai_client/core/error/failures.dart';
import 'package:yucai_client/core/localdb/app_database.dart'
    hide Security, Holding;
import 'package:yucai_client/core/session_mode/session_mode_tracker.dart';
import 'package:yucai_client/debt/data/debt_local_ds.dart';
import 'package:yucai_client/debt/data/debt_remote_ds.dart';
import 'package:yucai_client/debt/data/debt_repository_impl.dart';
import 'package:yucai_client/debt/domain/value_objects.dart';
import 'package:yucai_client/holding/data/goal_view_ds.dart';
import 'package:yucai_client/holding/data/holding_local_ds.dart';
import 'package:yucai_client/holding/data/holding_remote_ds.dart';
import 'package:yucai_client/holding/data/holding_repository_impl.dart';
import 'package:yucai_client/holding/domain/value_objects.dart';
import 'package:yucai_client/template/data/template_local_ds.dart';
import 'package:yucai_client/template/data/template_remote_ds.dart';
import 'package:yucai_client/template/data/template_repository_impl.dart';
import 'package:yucai_client/template/domain/entities/template_entity.dart';
import 'package:yucai_client/transaction/data/balance_updater.dart';
import 'package:yucai_client/transaction/data/transaction_local_ds.dart';

class _MockDebtRemote extends Mock implements DebtRemoteDataSource {}

class _MockHoldingRemote extends Mock implements HoldingRemoteDataSource {}

class _MockTemplateRemote extends Mock implements TemplateRemoteDataSource {}

class _MockGoalViewDs extends Mock implements GoalViewDataSource {}

class _MockMirror extends Mock implements BoundMirror {}

void main() {
  late AppDatabase database;
  late SessionModeTracker tracker;
  late _MockMirror mirror;
  late TransactionLocalDataSource txns;

  setUp(() async {
    database = AppDatabase(NativeDatabase.memory());
    tracker = SessionModeTracker();
    mirror = _MockMirror();
    txns = TransactionLocalDataSource(database, BalanceLocalUpdater(database));
    registerFallbackValue(MirrorModule.transaction);
    // 本机建债要有一个负债账户。
    await database.accountDao.insertAccount(AccountsCompanion.insert(
      id: 'acc-loan',
      name: 'loan',
      accountType: 2,
      category: 9,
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
  });

  tearDown(() => database.close());

  DebtRepositoryImpl debtRepo(_MockDebtRemote remote) => DebtRepositoryImpl(
      remote, DebtLocalDataSource(database, txns), tracker, mirror);

  HoldingRepositoryImpl holdingRepo(_MockHoldingRemote remote) =>
      HoldingRepositoryImpl(remote, HoldingLocalDataSource(database, txns),
          tracker, _MockGoalViewDs(), mirror);

  TemplateRepositoryImpl templateRepo(_MockTemplateRemote remote) =>
      TemplateRepositoryImpl(
          remote, TemplateLocalDataSource(database, txns), tracker, mirror);

  /// 绑定在线下的一次远端写:远端替身打桩、返回成功。
  Future<Either<Failure, Object?>> writeRemote(String module) {
    switch (module) {
      case 'debt':
        final remote = _MockDebtRemote();
        when(() => remote.delete('d1')).thenAnswer((_) async {});
        return debtRepo(remote).delete('d1');
      case 'holding':
        final remote = _MockHoldingRemote();
        when(() => remote.updateSecurityPrice(id: 'sec-1', priceCents: 1000))
            .thenAnswer((_) async {});
        return holdingRepo(remote)
            .updateSecurityPrice(id: 'sec-1', priceCents: 1000);
      default:
        final remote = _MockTemplateRemote();
        when(() => remote.delete('tp-1')).thenAnswer((_) async {});
        return templateRepo(remote).delete('tp-1');
    }
  }

  /// 游客与绑定离线下的一次本机写。必须成功——「不刷新」才是有意义的
  /// 断言(写失败的话本来就不会走到刷新那一步)。
  Future<Either<Failure, Object?>> writeLocal(String module) {
    switch (module) {
      case 'debt':
        return debtRepo(_MockDebtRemote()).create(
          accountId: 'acc-loan',
          counterparty: 'Bank',
          interestRate: 0,
          amortizationIndex: 2,
          startDate: DateTime.utc(2026, 1, 1),
          dueDate: DateTime.utc(2027, 1, 1),
          totalPrincipalCents: 100000,
          type: DebtType.borrowedIn,
        );
      case 'holding':
        return holdingRepo(_MockHoldingRemote()).createSecurity(
          symbol: '600519',
          name: '贵州茅台',
          type: SecurityType.stock,
          currency: 'CNY',
        );
      default:
        return templateRepo(_MockTemplateRemote()).create(
          name: 'rent',
          amountCents: 100,
          direction: TemplateDirection.expense,
          cycle: TemplateCycle.monthly,
          sourceAccountId: 'a',
          category: 'c',
        );
    }
  }

  const modules = ['debt', 'holding', 'template'];

  for (final module in modules) {
    test('$module 远端写成功 → 本模块重建照旧,再等待一次交易模块刷新', () async {
      tracker.isGuest = false;
      final events = <String>[];
      when(() => mirror.refreshModule(any())).thenAnswer((inv) async =>
          events.add('refreshModule:${inv.positionalArguments.single}'));
      when(() => mirror.refreshTransactionsAfterIndirectWrite())
          .thenAnswer((_) async => events.add('refreshTransactions'));

      final result = await writeRemote(module);

      expect(result.isRight(), isTrue);
      expect(events, ['refreshModule:MirrorModule.$module', 'refreshTransactions']);
      verify(() => mirror.refreshTransactionsAfterIndirectWrite()).called(1);
    });

    for (final (label, isGuest, online) in const [
      ('游客', true, true),
      ('绑定离线', false, false),
    ]) {
      test('$module $label:本机写成功,不刷新交易模块,也不重建', () async {
        tracker
          ..isGuest = isGuest
          ..online = online;

        final result = await writeLocal(module);

        expect(result.isRight(), isTrue, reason: label);
        verifyNever(() => mirror.refreshTransactionsAfterIndirectWrite());
        verifyNever(() => mirror.refreshModule(any()));
      });
    }
  }
}
