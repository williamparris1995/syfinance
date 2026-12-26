import 'package:bloc_test/bloc_test.dart';
import 'package:dartz/dartz.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:yucai_client/core/error/failures.dart';
import 'package:yucai_client/debt/domain/entities/debt_entity.dart';
import 'package:yucai_client/debt/domain/interest_rule.dart';
import 'package:yucai_client/debt/domain/repositories/debt_repository.dart';
import 'package:yucai_client/debt/domain/value_objects.dart';
import 'package:yucai_client/debt/presentation/bloc/debt_bloc.dart';
import 'package:yucai_client/debt/presentation/bloc/debt_event.dart';
import 'package:yucai_client/debt/presentation/bloc/debt_state.dart';

class _MockRepo extends Mock implements DebtRepository {}

final sample = Debt(
  id: 'd1',
  accountId: 'a1',
  counterparty: 'Bank A',
  interestRate: 5.0,
  amortization: AmortizationMethod.equalPrincipalInterest,
  startDate: DateTime(2026, 1, 1),
  dueDate: DateTime(2027, 1, 1),
  totalPrincipalCents: 1000000,
  remainingPrincipalCents: 800000,
  version: 1,
  createdAt: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 1, 1),
);

final paymentEntry = PaymentEntry(
  id: 's1',
  paymentDate: DateTime(2026, 2, 1),
  principalCents: 100000,
  interestCents: 4000,
  totalCents: 104000,
  paid: false,
  paidCents: 0,
  transactionId: '',
);

final detail = DebtDetail(
  debt: sample,
  schedule: [paymentEntry],
);

final createParams = CreateDebtParams(
  accountId: 'a1',
  counterparty: 'Bank A',
  interestRate: 5.0,
  amortizationIndex: 0,
  startDateOption: DateTime(2026, 1, 1),
  dueDateOption: DateTime(2027, 1, 1),
  totalPrincipalCents: 1000000,
);

void main() {
  late _MockRepo repo;

  setUp(() {
    repo = _MockRepo();
    registerFallbackValue(createParams);
    registerFallbackValue(DebtType.borrowedIn);
    // F76:计息规则枚举在替身里用 any() 通配时要有兜底值。
    registerFallbackValue(InterestRule.period);
  });

  blocTest<DebtBloc, DebtState>(
    'LoadDebts emits [Loading, Loaded]',
    build: () {
      when(() => repo.list(typeFilter: any(named: 'typeFilter')))
          .thenAnswer((_) async => Right([sample]));
      return DebtBloc(repo);
    },
    act: (b) => b.add(LoadDebtsRequested()),
    wait: const Duration(milliseconds: 100),
    expect: () => [DebtLoading(), DebtsLoaded([sample])],
  );

  blocTest<DebtBloc, DebtState>(
    'LoadDebts failure emits [Loading, Error]',
    build: () {
      when(() => repo.list(typeFilter: any(named: 'typeFilter')))
          .thenAnswer((_) async => const Left(ServerFailure('down')));
      return DebtBloc(repo);
    },
    act: (b) => b.add(LoadDebtsRequested()),
    wait: const Duration(milliseconds: 100),
    expect: () => [DebtLoading(), isA<DebtError>()],
  );

  blocTest<DebtBloc, DebtState>(
    'LoadDebts with typeFilter borrowedOut passes it through to repo',
    build: () {
      when(() => repo.list(typeFilter: DebtType.borrowedOut))
          .thenAnswer((_) async => Right([sample]));
      return DebtBloc(repo);
    },
    act: (b) =>
        b.add(const LoadDebtsRequested(typeFilter: DebtType.borrowedOut)),
    wait: const Duration(milliseconds: 100),
    expect: () => [DebtLoading(), DebtsLoaded([sample])],
    verify: (b) {
      verify(() => repo.list(typeFilter: DebtType.borrowedOut)).called(1);
    },
  );

  blocTest<DebtBloc, DebtState>(
    'LoadDebts with no typeFilter calls repo.list with null (list-all)',
    build: () {
      when(() => repo.list(typeFilter: null))
          .thenAnswer((_) async => Right([sample]));
      return DebtBloc(repo);
    },
    act: (b) => b.add(const LoadDebtsRequested()),
    wait: const Duration(milliseconds: 100),
    expect: () => [DebtLoading(), DebtsLoaded([sample])],
    verify: (b) {
      verify(() => repo.list(typeFilter: null)).called(1);
    },
  );

  blocTest<DebtBloc, DebtState>(
    'LoadDebt emits [Loading, DetailLoaded]',
    build: () {
      when(() => repo.get('d1')).thenAnswer((_) async => Right(detail));
      return DebtBloc(repo);
    },
    act: (b) => b.add(const LoadDebtRequested('d1')),
    wait: const Duration(milliseconds: 100),
    expect: () => [DebtLoading(), DebtDetailLoaded(detail)],
  );

  blocTest<DebtBloc, DebtState>(
    'Create success emits Submitting then refreshes list',
    build: () {
      when(() => repo.create(
            accountId: any(named: 'accountId'),
            counterparty: any(named: 'counterparty'),
            interestRate: any(named: 'interestRate'),
            amortizationIndex: any(named: 'amortizationIndex'),
            startDate: any(named: 'startDate'),
            dueDate: any(named: 'dueDate'),
            totalPrincipalCents: any(named: 'totalPrincipalCents'),
            type: any(named: 'type'),
            subtype: any(named: 'subtype'),
            sourceAccountId: any(named: 'sourceAccountId'),
            contact: any(named: 'contact'),
            contractRef: any(named: 'contractRef'),
            collectionAccountId: any(named: 'collectionAccountId'),
          )).thenAnswer((_) async => Right(sample));
      when(() => repo.list(typeFilter: any(named: 'typeFilter')))
          .thenAnswer((_) async => Right([sample]));
      return DebtBloc(repo);
    },
    act: (b) => b.add(CreateDebtRequested(createParams)),
    wait: const Duration(milliseconds: 150),
    expect: () => [
      isA<DebtSubmitting>(),
      DebtLoading(),
      DebtsLoaded([sample]),
    ],
  );

  blocTest<DebtBloc, DebtState>(
    'Create forwards params.type (borrowedOut) to repo.create',
    build: () {
      when(() => repo.create(
            accountId: any(named: 'accountId'),
            counterparty: any(named: 'counterparty'),
            interestRate: any(named: 'interestRate'),
            amortizationIndex: any(named: 'amortizationIndex'),
            startDate: any(named: 'startDate'),
            dueDate: any(named: 'dueDate'),
            totalPrincipalCents: any(named: 'totalPrincipalCents'),
            type: DebtType.borrowedOut,
            subtype: any(named: 'subtype'),
            sourceAccountId: any(named: 'sourceAccountId'),
            contact: any(named: 'contact'),
            contractRef: any(named: 'contractRef'),
            collectionAccountId: any(named: 'collectionAccountId'),
          )).thenAnswer((_) async => Right(sample));
      when(() => repo.list(typeFilter: any(named: 'typeFilter')))
          .thenAnswer((_) async => const Right([]));
      return DebtBloc(repo);
    },
    act: (b) => b.add(CreateDebtRequested(CreateDebtParams(
      accountId: 'a1',
      counterparty: 'Bank A',
      interestRate: 5.0,
      amortizationIndex: 0,
      startDateOption: DateTime(2026, 1, 1),
      dueDateOption: DateTime(2027, 1, 1),
      totalPrincipalCents: 1000000,
      type: DebtType.borrowedOut,
    ))),
    wait: const Duration(milliseconds: 150),
    verify: (b) {
      verify(() => repo.create(
            accountId: any(named: 'accountId'),
            counterparty: any(named: 'counterparty'),
            interestRate: any(named: 'interestRate'),
            amortizationIndex: any(named: 'amortizationIndex'),
            startDate: any(named: 'startDate'),
            dueDate: any(named: 'dueDate'),
            totalPrincipalCents: any(named: 'totalPrincipalCents'),
            type: DebtType.borrowedOut,
            subtype: any(named: 'subtype'),
            sourceAccountId: any(named: 'sourceAccountId'),
            contact: any(named: 'contact'),
            contractRef: any(named: 'contractRef'),
            collectionAccountId: any(named: 'collectionAccountId'),
          )).called(1);
    },
  );

  // Task 6: CreateDebtParams.subtype (debt subtype, e.g. receivable's
  // subtype string) must flow through the bloc into repo.create.
  blocTest<DebtBloc, DebtState>(
    'Create forwards params.subtype to repo.create',
    build: () {
      when(() => repo.create(
            accountId: any(named: 'accountId'),
            counterparty: any(named: 'counterparty'),
            interestRate: any(named: 'interestRate'),
            amortizationIndex: any(named: 'amortizationIndex'),
            startDate: any(named: 'startDate'),
            dueDate: any(named: 'dueDate'),
            totalPrincipalCents: any(named: 'totalPrincipalCents'),
            type: any(named: 'type'),
            subtype: 'mortgage',
            sourceAccountId: any(named: 'sourceAccountId'),
            contact: any(named: 'contact'),
            contractRef: any(named: 'contractRef'),
            collectionAccountId: any(named: 'collectionAccountId'),
          )).thenAnswer((_) async => Right(sample));
      when(() => repo.list(typeFilter: any(named: 'typeFilter')))
          .thenAnswer((_) async => const Right([]));
      return DebtBloc(repo);
    },
    act: (b) => b.add(CreateDebtRequested(CreateDebtParams(
      accountId: 'a1',
      counterparty: 'Bank A',
      interestRate: 5.0,
      amortizationIndex: 0,
      startDateOption: DateTime(2026, 1, 1),
      dueDateOption: DateTime(2027, 1, 1),
      totalPrincipalCents: 1000000,
      type: DebtType.borrowedOut,
      subtype: 'mortgage',
    ))),
    wait: const Duration(milliseconds: 150),
    verify: (b) {
      verify(() => repo.create(
            accountId: any(named: 'accountId'),
            counterparty: any(named: 'counterparty'),
            interestRate: any(named: 'interestRate'),
            amortizationIndex: any(named: 'amortizationIndex'),
            startDate: any(named: 'startDate'),
            dueDate: any(named: 'dueDate'),
            totalPrincipalCents: any(named: 'totalPrincipalCents'),
            type: any(named: 'type'),
            subtype: 'mortgage',
            sourceAccountId: any(named: 'sourceAccountId'),
            contact: any(named: 'contact'),
            contractRef: any(named: 'contractRef'),
            collectionAccountId: any(named: 'collectionAccountId'),
          )).called(1);
    },
  );

  blocTest<DebtBloc, DebtState>(
    'Update success refreshes the list',
    build: () {
      when(() => repo.update(
            id: any(named: 'id'),
            counterparty: any(named: 'counterparty'),
            interestRate: any(named: 'interestRate'),
            version: any(named: 'version'),
            contact: any(named: 'contact'),
            contractRef: any(named: 'contractRef'),
            collectionAccountId: any(named: 'collectionAccountId'),
          )).thenAnswer((_) async => Right(sample));
      when(() => repo.list(typeFilter: any(named: 'typeFilter')))
          .thenAnswer((_) async => Right([sample]));
      return DebtBloc(repo);
    },
    act: (b) => b.add(
      const UpdateDebtRequested(
        UpdateDebtParams(id: 'd1', counterparty: 'B', interestRate: 6.0, version: 1),
      ),
    ),
    wait: const Duration(milliseconds: 150),
    expect: () => [
      isA<DebtSubmitting>(),
      DebtLoading(),
      DebtsLoaded([sample]),
    ],
  );

  // F75:还款日随编辑保存透传(本机私有列;表单带了就原样交给仓库)。
  blocTest<DebtBloc, DebtState>(
    'UpdateDebtRequested 带的 billingDay 原样传给仓库',
    build: () {
      when(() => repo.update(
            id: any(named: 'id'),
            counterparty: any(named: 'counterparty'),
            interestRate: any(named: 'interestRate'),
            version: any(named: 'version'),
            billingDay: any(named: 'billingDay'),
          )).thenAnswer((_) async => Right(sample));
      when(() => repo.list(typeFilter: any(named: 'typeFilter')))
          .thenAnswer((_) async => Right([sample]));
      return DebtBloc(repo);
    },
    act: (b) => b.add(
      const UpdateDebtRequested(
        UpdateDebtParams(
          id: 'd1',
          counterparty: 'B',
          interestRate: 6.0,
          version: 1,
          billingDay: 15,
        ),
      ),
    ),
    wait: const Duration(milliseconds: 150),
    verify: (_) {
      verify(() => repo.update(
            id: 'd1',
            counterparty: 'B',
            interestRate: 6.0,
            version: 1,
            billingDay: 15,
          )).called(1);
    },
  );

  // F76:计息规则随创建与编辑保存透传(本机私有列;表单选了什么就原样交给
  // 仓库)。编辑这边连「按期」也要原样传 —— 它是用户从按日改回来的结果,
  // 不能被当成「没改」折成空。
  blocTest<DebtBloc, DebtState>(
    'CreateDebtRequested / UpdateDebtRequested 带的 interestRule 原样传给仓库',
    build: () {
      when(() => repo.create(
            accountId: any(named: 'accountId'),
            counterparty: any(named: 'counterparty'),
            interestRate: any(named: 'interestRate'),
            amortizationIndex: any(named: 'amortizationIndex'),
            startDate: any(named: 'startDate'),
            dueDate: any(named: 'dueDate'),
            totalPrincipalCents: any(named: 'totalPrincipalCents'),
            type: any(named: 'type'),
            subtype: any(named: 'subtype'),
            sourceAccountId: any(named: 'sourceAccountId'),
            contact: any(named: 'contact'),
            contractRef: any(named: 'contractRef'),
            collectionAccountId: any(named: 'collectionAccountId'),
            interestRule: InterestRule.daily,
          )).thenAnswer((_) async => Right(sample));
      when(() => repo.update(
            id: any(named: 'id'),
            counterparty: any(named: 'counterparty'),
            interestRate: any(named: 'interestRate'),
            version: any(named: 'version'),
            billingDay: any(named: 'billingDay'),
            interestRule: InterestRule.period,
          )).thenAnswer((_) async => Right(sample));
      when(() => repo.list(typeFilter: any(named: 'typeFilter')))
          .thenAnswer((_) async => Right([sample]));
      return DebtBloc(repo);
    },
    act: (b) => b
      ..add(CreateDebtRequested(CreateDebtParams(
            accountId: 'a1',
            counterparty: 'Bank A',
            interestRate: 5.0,
            amortizationIndex: 0,
            startDateOption: DateTime(2026, 1, 1),
            dueDateOption: DateTime(2027, 1, 1),
            totalPrincipalCents: 1000000,
            interestRule: InterestRule.daily,
          )))
      ..add(const UpdateDebtRequested(
            UpdateDebtParams(
              id: 'd1',
              counterparty: 'B',
              interestRate: 6.0,
              version: 1,
              interestRule: InterestRule.period,
            ),
          )),
    wait: const Duration(milliseconds: 300),
    verify: (_) {
      verify(() => repo.create(
            accountId: any(named: 'accountId'),
            counterparty: any(named: 'counterparty'),
            interestRate: any(named: 'interestRate'),
            amortizationIndex: any(named: 'amortizationIndex'),
            startDate: any(named: 'startDate'),
            dueDate: any(named: 'dueDate'),
            totalPrincipalCents: any(named: 'totalPrincipalCents'),
            type: any(named: 'type'),
            subtype: any(named: 'subtype'),
            sourceAccountId: any(named: 'sourceAccountId'),
            contact: any(named: 'contact'),
            contractRef: any(named: 'contractRef'),
            collectionAccountId: any(named: 'collectionAccountId'),
            interestRule: InterestRule.daily,
          )).called(1);
      verify(() => repo.update(
            id: 'd1',
            counterparty: 'B',
            interestRate: 6.0,
            version: 1,
            interestRule: InterestRule.period,
          )).called(1);
    },
  );

  blocTest<DebtBloc, DebtState>(
    'Delete success refreshes the list',
    build: () {
      when(() => repo.delete('d1')).thenAnswer((_) async => const Right(null));
      when(() => repo.list(typeFilter: any(named: 'typeFilter')))
          .thenAnswer((_) async => Right([sample]));
      return DebtBloc(repo);
    },
    act: (b) => b.add(const DeleteDebtRequested('d1')),
    wait: const Duration(milliseconds: 150),
    expect: () => [DebtLoading(), DebtsLoaded([sample])],
  );

  blocTest<DebtBloc, DebtState>(
    'RecordPayment refreshes detail',
    build: () {
      when(() => repo.recordPayment(
            debtId: any(named: 'debtId'),
            scheduleEntryId: any(named: 'scheduleEntryId'),
            fromAccountId: any(named: 'fromAccountId'),
            subsidyCents: any(named: 'subsidyCents'),
            subsidyAccountId: any(named: 'subsidyAccountId'),
          )).thenAnswer((_) async => Right(paymentEntry));
      when(() => repo.get('d1')).thenAnswer((_) async => Right(detail));
      return DebtBloc(repo);
    },
    act: (b) => b.add(
      const RecordPaymentRequested(
        debtId: 'd1',
        scheduleEntryId: 's1',
        fromAccountId: 'a1',
      ),
    ),
    wait: const Duration(milliseconds: 150),
    expect: () => [DebtLoading(), DebtDetailLoaded(detail)],
  );

  // 回归(2026-09 混淆缺陷):写后刷新必须**全量**(不带 typeFilter)。本 bloc
  // 是 debts/receivables 两 branch 共享单例,按「最后一次过滤」重放会让先访
  // 债权页再回债务页创建的刷新加载 borrowedOut 列表 —— 债务页看不到新建
  // 债务、两页互串数据。页面各自在表现层按方向切片(_debtsOf)。
  blocTest<DebtBloc, DebtState>(
    'Create refresh reloads the full list (unfiltered) + exposes lastCreated',
    build: () {
      when(() => repo.create(
            accountId: any(named: 'accountId'),
            counterparty: any(named: 'counterparty'),
            interestRate: any(named: 'interestRate'),
            amortizationIndex: any(named: 'amortizationIndex'),
            startDate: any(named: 'startDate'),
            dueDate: any(named: 'dueDate'),
            totalPrincipalCents: any(named: 'totalPrincipalCents'),
            type: any(named: 'type'),
            subtype: any(named: 'subtype'),
            sourceAccountId: any(named: 'sourceAccountId'),
            contact: any(named: 'contact'),
            contractRef: any(named: 'contractRef'),
            guarantorName: any(named: 'guarantorName'),
            guarantorContact: any(named: 'guarantorContact'),
            collectionAccountId: any(named: 'collectionAccountId'),
          )).thenAnswer((_) async => Right(sample));
      when(() => repo.list(typeFilter: DebtType.borrowedOut))
          .thenAnswer((_) async => Right([sample]));
      when(() => repo.list(typeFilter: null))
          .thenAnswer((_) async => Right([sample]));
      return DebtBloc(repo);
    },
    act: (b) => b
      ..add(const LoadDebtsRequested(typeFilter: DebtType.borrowedOut))
      ..add(CreateDebtRequested(CreateDebtParams(
        accountId: 'a1',
        counterparty: 'Bank A',
        interestRate: 5.0,
        amortizationIndex: 0,
        startDateOption: DateTime(2026, 1, 1),
        dueDateOption: DateTime(2027, 1, 1),
        totalPrincipalCents: 1000000,
        type: DebtType.borrowedOut,
      ))),
    wait: const Duration(milliseconds: 200),
    verify: (b) {
      // 初始过滤加载 1 次;写后刷新必须是不带过滤的全量(新行为)。
      verify(() => repo.list(typeFilter: DebtType.borrowedOut)).called(1);
      verify(() => repo.list(typeFilter: null)).called(1);
      // 创建成功后 lastCreated 暴露新实体(表单绑定本地合同附件用)。
      expect(b.lastCreated?.id, sample.id);
    },
  );

  blocTest<DebtBloc, DebtState>(
    'Update refresh reloads the full list (unfiltered)',
    build: () {
      when(() => repo.update(
            id: any(named: 'id'),
            counterparty: any(named: 'counterparty'),
            interestRate: any(named: 'interestRate'),
            version: any(named: 'version'),
            contact: any(named: 'contact'),
            contractRef: any(named: 'contractRef'),
            guarantorName: any(named: 'guarantorName'),
            guarantorContact: any(named: 'guarantorContact'),
            collectionAccountId: any(named: 'collectionAccountId'),
          )).thenAnswer((_) async => Right(sample));
      when(() => repo.list(typeFilter: DebtType.borrowedOut))
          .thenAnswer((_) async => Right([sample]));
      when(() => repo.list(typeFilter: null))
          .thenAnswer((_) async => Right([sample]));
      return DebtBloc(repo);
    },
    act: (b) => b
      ..add(const LoadDebtsRequested(typeFilter: DebtType.borrowedOut))
      ..add(const UpdateDebtRequested(
        UpdateDebtParams(
            id: 'd1', counterparty: 'B', interestRate: 6.0, version: 1),
      )),
    wait: const Duration(milliseconds: 200),
    verify: (b) {
      verify(() => repo.list(typeFilter: DebtType.borrowedOut)).called(1);
      verify(() => repo.list(typeFilter: null)).called(1);
    },
  );

  blocTest<DebtBloc, DebtState>(
    'Delete refresh reloads the full list (unfiltered)',
    build: () {
      when(() => repo.delete('d1')).thenAnswer((_) async => const Right(null));
      when(() => repo.list(typeFilter: DebtType.borrowedOut))
          .thenAnswer((_) async => Right([sample]));
      when(() => repo.list(typeFilter: null))
          .thenAnswer((_) async => Right(const <Debt>[]));
      return DebtBloc(repo);
    },
    act: (b) => b
      ..add(const LoadDebtsRequested(typeFilter: DebtType.borrowedOut))
      ..add(const DeleteDebtRequested('d1')),
    wait: const Duration(milliseconds: 200),
    verify: (b) {
      verify(() => repo.list(typeFilter: DebtType.borrowedOut)).called(1);
      verify(() => repo.list(typeFilter: null)).called(1);
    },
  );

  // ───────────────── F77(7/10):提前结清事件 ─────────────────

  // F77:五个参数(含可空 now「今天」)原样交给仓库 —— 事件带固定 now 时仓库
  // 收到同一份(缺 now 的话数据层取真实当前时间,结清日 2027-02-05 会被判
  // 「晚于今天」);成功照「记一笔」范式重载详情。
  blocTest<DebtBloc, DebtState>(
    'EarlySettlementRequested 原样传给仓库;成功后重新加载详情',
    build: () {
      when(() => repo.settleDebt(
            debtId: 'd1',
            settlementDate: DateTime.utc(2027, 2, 5),
            counterAccountId: 'a1',
            interestCents: 4200,
            now: DateTime.utc(2027, 2, 5),
          )).thenAnswer((_) async => const Right('tx-settle-1'));
      when(() => repo.get('d1')).thenAnswer((_) async => Right(detail));
      return DebtBloc(repo);
    },
    act: (b) => b.add(EarlySettlementRequested(
      debtId: 'd1',
      settlementDate: DateTime.utc(2027, 2, 5),
      counterAccountId: 'a1',
      interestCents: 4200,
      now: DateTime.utc(2027, 2, 5),
    )),
    wait: const Duration(milliseconds: 150),
    expect: () => [DebtLoading(), DebtDetailLoaded(detail)],
    verify: (_) {
      verify(() => repo.settleDebt(
            debtId: 'd1',
            settlementDate: DateTime.utc(2027, 2, 5),
            counterAccountId: 'a1',
            interestCents: 4200,
            now: DateTime.utc(2027, 2, 5),
          )).called(1);
    },
  );

  // F77:失败发一条 DebtError(failure.displayMessage),照 _onRecordPayment。
  blocTest<DebtBloc, DebtState>(
    'EarlySettlementRequested 失败发一条错误',
    build: () {
      when(() => repo.settleDebt(
            debtId: any(named: 'debtId'),
            settlementDate: any(named: 'settlementDate'),
            counterAccountId: any(named: 'counterAccountId'),
            interestCents: any(named: 'interestCents'),
            now: any(named: 'now'),
          )).thenAnswer((_) async => const Left(ServerFailure('结清日不能晚于今天')));
      return DebtBloc(repo);
    },
    act: (b) => b.add(EarlySettlementRequested(
      debtId: 'd1',
      settlementDate: DateTime.utc(2027, 2, 5),
      counterAccountId: 'a1',
      interestCents: 4200,
      now: DateTime.utc(2027, 2, 5),
    )),
    wait: const Duration(milliseconds: 150),
    expect: () => [
      isA<DebtError>().having((e) => e.message, 'message', '结清日不能晚于今天'),
    ],
  );
}
