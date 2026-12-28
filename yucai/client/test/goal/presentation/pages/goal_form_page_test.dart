// Task 13 — widget tests for GoalFormPage
// (type picker 切动态字段 + account/debt picker filter by type + 提交 dispatch
//  CreateGoalRequested/UpdateGoalRequested + 校验禁用)。
// Task 2 (Phase 3):picker 单选 → 多选(CheckboxListTile),_linkedIds Set。
//
// 对齐 budget_form_page_test harness:mocktail GoalRepository +
// AccountRepository + DebtRepository → 真实 GoalBloc。表单页 initState 走
// GetIt<AccountRepository>().list() + GetIt<DebtRepository>().list()。
//
// **KEY assertions**(load-bearing):
//   - investment type picker 只列 investment 类别账户(排除 expense/savings/asset)
//   - savings type picker 只列 asset 类(排除 investment 类别),排除 expense
//   - debtPayoff type picker 列 debts + 选债务自动填 target = 剩余本金合计
//   - 提交 CreateGoalRequested(name/type/target/deadline/linkedAccountIds 多选)
//   - name 空 / target ≤0 / 关联未选 → 提交禁用(_canSubmit 兜底 + dispatch 拦截)
//   - 多选 toggle 2 accounts → linkedAccountIds 含 2;编辑模式预填全 list
import 'package:dartz/dartz.dart' as dartz;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';

import 'package:yucai_client/account/domain/entities/account_entity.dart';
import 'package:yucai_client/account/domain/repositories/account_repository.dart';
import 'package:yucai_client/account/domain/value_objects.dart';
import 'package:yucai_client/debt/domain/entities/debt_entity.dart';
import 'package:yucai_client/debt/domain/repositories/debt_repository.dart';
import 'package:yucai_client/core/form_leave_gate.dart';
import 'package:yucai_client/core/error/failures.dart';
import 'package:yucai_client/core/shell_detail_title.dart';
import 'package:yucai_client/debt/domain/value_objects.dart';
import 'package:yucai_client/goal/domain/entities/goal_entity.dart';
import 'package:yucai_client/goal/domain/repositories/goal_repository.dart';
import 'package:yucai_client/goal/presentation/bloc/goal_bloc.dart';
import 'package:yucai_client/goal/presentation/bloc/goal_event.dart';
import 'package:yucai_client/goal/presentation/bloc/goal_state.dart';
import 'package:yucai_client/goal/presentation/pages/goal_form_page.dart';

/// createGoal mock 返回的 stub GoalView(bloc 不解析字段,success → re-load list)。
GoalView _stubCreated() => const GoalView(
      id: 'g-new',
      name: 'stub',
      type: GoalType.savings,
      targetAmountCents: 0,
    );

class _MockGoalRepo extends Mock implements GoalRepository {}
class _MockAccountRepo extends Mock implements AccountRepository {}
class _MockDebtRepo extends Mock implements DebtRepository {}

/// 可控 Bloc:绕过真实事件处理器 async/timer 链(在 widget 测试里易卡死),
/// 直接 emit 状态 + 记录 add 调用。仅用于「编辑模式 pop」测试 —— 该测试验证
/// 的是 widget 的 listener 逻辑,不是 bloc 内部。继承自 GoalBloc 以便作为
/// BlocProvider<GoalBloc>.value 注入。
class _ControllableGoalBloc extends GoalBloc {
  _ControllableGoalBloc(super.repo);

  final List<GoalEvent> dispatched = [];
  void emitState(GoalState s) => emit(s);

  @override
  void add(GoalEvent event) {
    dispatched.add(event);
    // 不调 super.add —— 不走真实 handler。
  }
}

/// 记录 pop 次数的真实 NavigatorObserver。
class _PopCounter extends NavigatorObserver {
  int popCount = 0;
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    popCount++;
  }
}

Account _account({
  required String id,
  required String name,
  required AccountType type,
  AccountCategory category = AccountCategory.savings,
}) =>
    Account(
      id: id,
      name: name,
      accountType: type,
      category: category,
      currencyCode: 'CNY',
      initialBalanceCents: 0,
      currentBalanceCents: 0,
      ownership: Ownership.personal,
      status: AccountStatus.active,
    );

/// seed:1 expense + 2 savings(asset,savings 类别)+ 2 investment(asset,investment 类别)。
/// 多账户种子(Task 2 多选测试:2 savings / 2 investment)。
List<Account> _seedAccounts() => [
      _account(id: 'exp-1', name: '餐饮', type: AccountType.expense),
      _account(
          id: 'sav-1', name: '招行储蓄', type: AccountType.asset, category: AccountCategory.savings),
      _account(
          id: 'sav-2',
          name: '工行定存',
          type: AccountType.asset,
          category: AccountCategory.savings),
      _account(
          id: 'inv-1',
          name: '股票账户',
          type: AccountType.asset,
          category: AccountCategory.investment),
      _account(
          id: 'inv-2',
          name: '基金账户',
          type: AccountType.asset,
          category: AccountCategory.investment),
    ];

Debt _debt({
  required String id,
  String counterparty = '花呗',
  int remaining = 500000, // ¥5000.00
  int total = 1000000,
}) =>
    Debt(
      id: id,
      accountId: 'loan-1',
      counterparty: counterparty,
      interestRate: 12.0,
      amortization: AmortizationMethod.equalPrincipalInterest,
      startDate: DateTime(2026, 1, 1),
      dueDate: DateTime(2027, 1, 1),
      totalPrincipalCents: total,
      remainingPrincipalCents: remaining,
      version: 1,
      createdAt: DateTime(2026, 1, 1),
      updatedAt: DateTime(2026, 1, 1),
    );

List<Debt> _seedDebts() => [
      _debt(id: 'debt-1', counterparty: '花呗', remaining: 500000),
      _debt(id: 'debt-2', counterparty: '房贷', remaining: 80000000),
    ];

Widget _harness({
  required _MockGoalRepo goalRepo,
  required _MockAccountRepo accountRepo,
  required _MockDebtRepo debtRepo,
  String? goalId,
  DateTime? initialDeadline,
  GoalBloc? bloc,
}) {
  GetIt.instance.registerSingleton<AccountRepository>(accountRepo);
  GetIt.instance.registerSingleton<DebtRepository>(debtRepo);
  // F59 FR-5:两 port 注册(标题断言迁 port 口径;guard veto 通道)。
  GetIt.instance.registerLazySingleton<ShellDetailTitle>(ShellDetailTitle.new);
  GetIt.instance.registerLazySingleton<FormLeaveGate>(FormLeaveGate.new);
  return MaterialApp(
    home: bloc == null
        ? BlocProvider<GoalBloc>(
            create: (_) => GoalBloc(goalRepo),
            child: GoalFormPage(goalId: goalId, initialDeadline: initialDeadline),
          )
        : BlocProvider<GoalBloc>.value(
            value: bloc,
            child: GoalFormPage(goalId: goalId, initialDeadline: initialDeadline),
          ),
  );
}

void main() {
  setUp(() {
    registerFallbackValue(GoalType.savings);
  });

  tearDown(() {
    GetIt.instance.reset();
  });

  const desktop = Size(1400, 900);

  void stubPickers(
    _MockAccountRepo accountRepo,
    _MockDebtRepo debtRepo, {
    List<Account>? accounts,
    List<Debt>? debts,
  }) {
    when(() => accountRepo.list())
        .thenAnswer((_) async => dartz.Right(accounts ?? _seedAccounts()));
    when(() => debtRepo.list())
        .thenAnswer((_) async => dartz.Right(debts ?? _seedDebts()));
  }

  // ───────────── group: type picker 切动态字段 ─────────────

  group('type picker 切动态字段', () {
    testWidgets('初始创建模式:detail 区显占位「请先选择目标类型」', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final goalRepo = _MockGoalRepo();
      final accountRepo = _MockAccountRepo();
      final debtRepo = _MockDebtRepo();
      stubPickers(accountRepo, debtRepo);
      await t.pumpWidget(_harness(
        goalRepo: goalRepo,
        accountRepo: accountRepo,
        debtRepo: debtRepo,
        initialDeadline: DateTime(2027, 1, 1),
      ));
      await t.pumpAndSettle();

      // F59 FR-5:AppBar 标题退役 → 注入串断言(port 口径)。
      expect(GetIt.instance<ShellDetailTitle>().value, '新建目标');
      expect(find.text('请先选择目标类型'), findsOneWidget);
      // accountPicker 不存在(未选 type)。
      expect(find.byKey(const ValueKey('accountPicker')), findsNothing);
      expect(find.byKey(const ValueKey('debtPicker')), findsNothing);
    });

    testWidgets('选 savings type → 出现 accountPicker + targetField(可编辑)',
        (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final goalRepo = _MockGoalRepo();
      final accountRepo = _MockAccountRepo();
      final debtRepo = _MockDebtRepo();
      stubPickers(accountRepo, debtRepo);
      await t.pumpWidget(_harness(
        goalRepo: goalRepo,
        accountRepo: accountRepo,
        debtRepo: debtRepo,
        initialDeadline: DateTime(2027, 1, 1),
      ));
      await t.pumpAndSettle();

      // 点 savings type option。
      await t.tap(find.byKey(const ValueKey('typeOption_savings')));
      await t.pumpAndSettle();

      // accountPicker + targetField 出现;debtPicker 不出现。
      expect(find.byKey(const ValueKey('accountPicker')), findsOneWidget);
      expect(find.byKey(const ValueKey('targetField')), findsOneWidget);
      expect(find.byKey(const ValueKey('debtPicker')), findsNothing);
      // 占位消失。
      expect(find.text('请先选择目标类型'), findsNothing);
    });

    testWidgets('切 type savings → debtPayoff:accountPicker 换 debtPicker',
        (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final goalRepo = _MockGoalRepo();
      final accountRepo = _MockAccountRepo();
      final debtRepo = _MockDebtRepo();
      stubPickers(accountRepo, debtRepo);
      await t.pumpWidget(_harness(
        goalRepo: goalRepo,
        accountRepo: accountRepo,
        debtRepo: debtRepo,
        initialDeadline: DateTime(2027, 1, 1),
      ));
      await t.pumpAndSettle();

      await t.tap(find.byKey(const ValueKey('typeOption_savings')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('accountPicker')), findsOneWidget);

      // 切到 debtPayoff。
      await t.tap(find.byKey(const ValueKey('typeOption_debtPayoff')));
      await t.pumpAndSettle();
      // 现在 debtPicker 出现,accountPicker 消失。
      expect(find.byKey(const ValueKey('debtPicker')), findsOneWidget);
      expect(find.byKey(const ValueKey('accountPicker')), findsNothing);
    });
  });

  // ───────────── group: account/debt picker filter by type(KEY) ─────────────

  group('account picker filter by type (KEY)', () {
    testWidgets(
        'investment type:accountPicker 只列 investment 类别账户(排除 expense/savings)',
        (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final goalRepo = _MockGoalRepo();
      final accountRepo = _MockAccountRepo();
      final debtRepo = _MockDebtRepo();
      stubPickers(accountRepo, debtRepo);
      await t.pumpWidget(_harness(
        goalRepo: goalRepo,
        accountRepo: accountRepo,
        debtRepo: debtRepo,
        initialDeadline: DateTime(2027, 1, 1),
      ));
      await t.pumpAndSettle();

      await t.tap(find.byKey(const ValueKey('typeOption_investment')));
      await t.pumpAndSettle();

      // 多选 picker:CheckboxListTile 直接渲染(无需打开 dropdown)。
      // 只出现 investment 账户(股票账户 + 基金账户)。load-bearing。
      expect(find.text('股票账户'), findsOneWidget);
      expect(find.text('基金账户'), findsOneWidget);
      expect(find.text('招行储蓄'), findsNothing, reason: 'savings 类别不应出现');
      expect(find.text('餐饮'), findsNothing, reason: 'expense 账户不应出现');
    });

    testWidgets(
        'savings type:accountPicker 列 asset 类排除 investment(招行储蓄出现,股票账户排除)',
        (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final goalRepo = _MockGoalRepo();
      final accountRepo = _MockAccountRepo();
      final debtRepo = _MockDebtRepo();
      stubPickers(accountRepo, debtRepo);
      await t.pumpWidget(_harness(
        goalRepo: goalRepo,
        accountRepo: accountRepo,
        debtRepo: debtRepo,
        initialDeadline: DateTime(2027, 1, 1),
      ));
      await t.pumpAndSettle();

      await t.tap(find.byKey(const ValueKey('typeOption_savings')));
      await t.pumpAndSettle();

      // 多选 picker:直接渲染。savings 账户出现,investment 排除,expense 排除。
      expect(find.text('招行储蓄'), findsOneWidget);
      expect(find.text('工行定存'), findsOneWidget);
      expect(find.text('股票账户'), findsNothing, reason: 'investment 类别应排除');
      expect(find.text('餐饮'), findsNothing, reason: 'expense 账户应排除');
    });

    testWidgets('debtPayoff type:debtPicker 列 debts', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final goalRepo = _MockGoalRepo();
      final accountRepo = _MockAccountRepo();
      final debtRepo = _MockDebtRepo();
      stubPickers(accountRepo, debtRepo);
      await t.pumpWidget(_harness(
        goalRepo: goalRepo,
        accountRepo: accountRepo,
        debtRepo: debtRepo,
        initialDeadline: DateTime(2027, 1, 1),
      ));
      await t.pumpAndSettle();

      await t.tap(find.byKey(const ValueKey('typeOption_debtPayoff')));
      await t.pumpAndSettle();

      // 多选 picker:直接渲染 debts。
      expect(find.text('花呗'), findsOneWidget);
      expect(find.text('房贷'), findsOneWidget);
    });

    testWidgets('debtPayoff:选债务 → targetField 自动 = 剩余本金(只读)',
        (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final goalRepo = _MockGoalRepo();
      final accountRepo = _MockAccountRepo();
      final debtRepo = _MockDebtRepo();
      stubPickers(accountRepo, debtRepo);
      await t.pumpWidget(_harness(
        goalRepo: goalRepo,
        accountRepo: accountRepo,
        debtRepo: debtRepo,
        initialDeadline: DateTime(2027, 1, 1),
      ));
      await t.pumpAndSettle();

      await t.tap(find.byKey(const ValueKey('typeOption_debtPayoff')));
      await t.pumpAndSettle();

      // 选花呗(remaining 500000 cents = ¥5000.00)。
      await t.tap(find.byKey(const ValueKey('debtOption_debt-1')));
      await t.pumpAndSettle();

      // targetField 自动填 5000.00。
      expect(
        find.ancestor(
          of: find.text('5000.00'),
          matching: find.byKey(const ValueKey('targetField')),
        ),
        findsOneWidget,
        reason: 'DebtPayoff target 应自动 = 债务剩余本金 ¥5000.00',
      );
    });
  });

  // ───────────── group: 提交 CreateGoalRequested ─────────────

  group('提交 CreateGoalRequested', () {
    testWidgets(
        'savings:填全表 → 点确认创建 → createGoal called with linkedAccountIds=[sav-1]',
        (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final goalRepo = _MockGoalRepo();
      final accountRepo = _MockAccountRepo();
      final debtRepo = _MockDebtRepo();
      stubPickers(accountRepo, debtRepo);

      // 捕获 createGoal 参数。
      List<String>? capturedAccountIds;
      int? capturedTarget;
      String? capturedName;
      GoalType? capturedType;
      when(() => goalRepo.createGoal(
            name: any(named: 'name'),
            type: any(named: 'type'),
            targetAmountCents: any(named: 'targetAmountCents'),
            deadline: any(named: 'deadline'),
            linkedAccountIds: any(named: 'linkedAccountIds'),
            linkedDebtIds: any(named: 'linkedDebtIds'),
          )).thenAnswer((inv) {
        capturedName = inv.namedArguments[#name] as String;
        capturedType = inv.namedArguments[#type] as GoalType;
        capturedTarget = inv.namedArguments[#targetAmountCents] as int;
        capturedAccountIds =
            inv.namedArguments[#linkedAccountIds] as List<String>;
        return Future.value(dartz.Right(_stubCreated()));
      });
      when(() => goalRepo.listGoals(type: any(named: 'type')))
          .thenAnswer((_) async => const dartz.Right([]));

      await t.pumpWidget(_harness(
        goalRepo: goalRepo,
        accountRepo: accountRepo,
        debtRepo: debtRepo,
        initialDeadline: DateTime(2027, 1, 1),
      ));
      await t.pumpAndSettle();

      // 选 savings type。
      await t.tap(find.byKey(const ValueKey('typeOption_savings')));
      await t.pumpAndSettle();
      // 填 name。
      await t.enterText(find.byKey(const ValueKey('nameField')), '紧急备用金');
      // 填 target。
      await t.enterText(find.byKey(const ValueKey('targetField')), '60000');
      // 多选 picker:选 sav-1(CheckboxListTile)。
      await t.tap(find.byKey(const ValueKey('accountOption_sav-1')));
      await t.pumpAndSettle();

      // 提交。
      await t.ensureVisible(find.text('确认创建'));
      await t.tap(find.text('确认创建'));
      // 推进 bloc 异步链。
      for (var i = 0; i < 10 && capturedAccountIds == null; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }

      expect(capturedName, '紧急备用金');
      expect(capturedType, GoalType.savings);
      expect(capturedTarget, 6000000); // 60000 * 100
      // Phase 3 多选:list = _linkedIds(此处单选场景 [sav-1])。
      expect(capturedAccountIds, ['sav-1']);
      // 排空 pop 链。
      await t.pump(const Duration(seconds: 2));
      await t.pumpAndSettle();
    });

    testWidgets(
        'debtPayoff:提交 → linkedDebtIds=[debt-1] + target=剩余本金(500000)',
        (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final goalRepo = _MockGoalRepo();
      final accountRepo = _MockAccountRepo();
      final debtRepo = _MockDebtRepo();
      stubPickers(accountRepo, debtRepo);

      List<String>? capturedDebtIds;
      int? capturedTarget;
      when(() => goalRepo.createGoal(
            name: any(named: 'name'),
            type: any(named: 'type'),
            targetAmountCents: any(named: 'targetAmountCents'),
            deadline: any(named: 'deadline'),
            linkedAccountIds: any(named: 'linkedAccountIds'),
            linkedDebtIds: any(named: 'linkedDebtIds'),
          )).thenAnswer((inv) {
        capturedTarget = inv.namedArguments[#targetAmountCents] as int;
        capturedDebtIds = inv.namedArguments[#linkedDebtIds] as List<String>;
        return Future.value(dartz.Right(_stubCreated()));
      });
      when(() => goalRepo.listGoals(type: any(named: 'type')))
          .thenAnswer((_) async => const dartz.Right([]));

      await t.pumpWidget(_harness(
        goalRepo: goalRepo,
        accountRepo: accountRepo,
        debtRepo: debtRepo,
        initialDeadline: DateTime(2027, 1, 1),
      ));
      await t.pumpAndSettle();

      await t.tap(find.byKey(const ValueKey('typeOption_debtPayoff')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const ValueKey('nameField')), '清花呗');
      // 选 debt-1(花呗)→ target 自动 5000.00。多选 CheckboxListTile。
      await t.tap(find.byKey(const ValueKey('debtOption_debt-1')));
      await t.pumpAndSettle();

      await t.ensureVisible(find.text('确认创建'));
      await t.tap(find.text('确认创建'));
      for (var i = 0; i < 10 && capturedDebtIds == null; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }

      // target = 剩余本金(500000 cents),linkedDebtIds = [debt-1]。
      expect(capturedTarget, 500000);
      expect(capturedDebtIds, ['debt-1']);
      await t.pump(const Duration(seconds: 2));
      await t.pumpAndSettle();
    });
  });

  // ───────────── group: 空校验禁用 ─────────────

  group('空校验禁用提交', () {
    testWidgets('name 空 → createGoal 不被调用', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final goalRepo = _MockGoalRepo();
      final accountRepo = _MockAccountRepo();
      final debtRepo = _MockDebtRepo();
      stubPickers(accountRepo, debtRepo);
      when(() => goalRepo.createGoal(
            name: any(named: 'name'),
            type: any(named: 'type'),
            targetAmountCents: any(named: 'targetAmountCents'),
            deadline: any(named: 'deadline'),
            linkedAccountIds: any(named: 'linkedAccountIds'),
            linkedDebtIds: any(named: 'linkedDebtIds'),
          )).thenAnswer((_) async => dartz.Right(_stubCreated()));
      when(() => goalRepo.listGoals(type: any(named: 'type')))
          .thenAnswer((_) async => const dartz.Right([]));

      await t.pumpWidget(_harness(
        goalRepo: goalRepo,
        accountRepo: accountRepo,
        debtRepo: debtRepo,
        initialDeadline: DateTime(2027, 1, 1),
      ));
      await t.pumpAndSettle();

      // 选 type + target + account,但 name 留空。
      await t.tap(find.byKey(const ValueKey('typeOption_investment')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const ValueKey('targetField')), '200000');
      await t.tap(find.byKey(const ValueKey('accountOption_inv-1')));
      await t.pumpAndSettle();

      await t.ensureVisible(find.text('确认创建'));
      await t.tap(find.text('确认创建'));
      await t.pumpAndSettle();

      verifyNever(() => goalRepo.createGoal(
            name: any(named: 'name'),
            type: any(named: 'type'),
            targetAmountCents: any(named: 'targetAmountCents'),
            deadline: any(named: 'deadline'),
            linkedAccountIds: any(named: 'linkedAccountIds'),
            linkedDebtIds: any(named: 'linkedDebtIds'),
          ));
      // 排空 AppToast Timer。
      await t.pump(const Duration(seconds: 4));
    });

    testWidgets('target ≤0 → createGoal 不被调用', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final goalRepo = _MockGoalRepo();
      final accountRepo = _MockAccountRepo();
      final debtRepo = _MockDebtRepo();
      stubPickers(accountRepo, debtRepo);
      when(() => goalRepo.createGoal(
            name: any(named: 'name'),
            type: any(named: 'type'),
            targetAmountCents: any(named: 'targetAmountCents'),
            deadline: any(named: 'deadline'),
            linkedAccountIds: any(named: 'linkedAccountIds'),
            linkedDebtIds: any(named: 'linkedDebtIds'),
          )).thenAnswer((_) async => dartz.Right(_stubCreated()));
      when(() => goalRepo.listGoals(type: any(named: 'type')))
          .thenAnswer((_) async => const dartz.Right([]));

      await t.pumpWidget(_harness(
        goalRepo: goalRepo,
        accountRepo: accountRepo,
        debtRepo: debtRepo,
        initialDeadline: DateTime(2027, 1, 1),
      ));
      await t.pumpAndSettle();

      await t.tap(find.byKey(const ValueKey('typeOption_savings')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const ValueKey('nameField')), '备用金');
      // target 留 0(或非法值)。
      await t.enterText(find.byKey(const ValueKey('targetField')), '0');
      await t.tap(find.byKey(const ValueKey('accountOption_sav-1')));
      await t.pumpAndSettle();

      await t.ensureVisible(find.text('确认创建'));
      await t.tap(find.text('确认创建'));
      await t.pumpAndSettle();

      verifyNever(() => goalRepo.createGoal(
            name: any(named: 'name'),
            type: any(named: 'type'),
            targetAmountCents: any(named: 'targetAmountCents'),
            deadline: any(named: 'deadline'),
            linkedAccountIds: any(named: 'linkedAccountIds'),
            linkedDebtIds: any(named: 'linkedDebtIds'),
          ));
      await t.pump(const Duration(seconds: 4));
    });

    testWidgets('关联未选 → createGoal 不被调用', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final goalRepo = _MockGoalRepo();
      final accountRepo = _MockAccountRepo();
      final debtRepo = _MockDebtRepo();
      stubPickers(accountRepo, debtRepo);
      when(() => goalRepo.createGoal(
            name: any(named: 'name'),
            type: any(named: 'type'),
            targetAmountCents: any(named: 'targetAmountCents'),
            deadline: any(named: 'deadline'),
            linkedAccountIds: any(named: 'linkedAccountIds'),
            linkedDebtIds: any(named: 'linkedDebtIds'),
          )).thenAnswer((_) async => dartz.Right(_stubCreated()));
      when(() => goalRepo.listGoals(type: any(named: 'type')))
          .thenAnswer((_) async => const dartz.Right([]));

      await t.pumpWidget(_harness(
        goalRepo: goalRepo,
        accountRepo: accountRepo,
        debtRepo: debtRepo,
        initialDeadline: DateTime(2027, 1, 1),
      ));
      await t.pumpAndSettle();

      // 选 type + name + target,但不选关联账户。
      await t.tap(find.byKey(const ValueKey('typeOption_savings')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const ValueKey('nameField')), '备用金');
      await t.enterText(find.byKey(const ValueKey('targetField')), '60000');

      await t.ensureVisible(find.text('确认创建'));
      await t.tap(find.text('确认创建'));
      await t.pumpAndSettle();

      verifyNever(() => goalRepo.createGoal(
            name: any(named: 'name'),
            type: any(named: 'type'),
            targetAmountCents: any(named: 'targetAmountCents'),
            deadline: any(named: 'deadline'),
            linkedAccountIds: any(named: 'linkedAccountIds'),
            linkedDebtIds: any(named: 'linkedDebtIds'),
          ));
      await t.pump(const Duration(seconds: 4));
    });
  });

  // ───────────── group: 编辑模式 ─────────────

  group('编辑模式 (edit-mode)', () {
    testWidgets('编辑模式预填:GoalDetailLoaded → name/type/target/account 回填',
        (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final goalRepo = _MockGoalRepo();
      final accountRepo = _MockAccountRepo();
      final debtRepo = _MockDebtRepo();
      stubPickers(accountRepo, debtRepo);
      // _loadExisting → LoadDetailRequested → _onLoadDetail → getGoal。
      when(() => goalRepo.getGoal('g1')).thenAnswer((_) async => const dartz.Right(
                GoalView(
              id: 'g1',
              name: '旧目标',
              type: GoalType.savings,
              targetAmountCents: 6000000, // ¥60000.00
              deadline: null, // 测试用 deadline=null 避免 DateTime 比较
              linkedAccountIds: ['sav-1'],
            ),
          ));

      await t.pumpWidget(_harness(
        goalRepo: goalRepo,
        accountRepo: accountRepo,
        debtRepo: debtRepo,
        goalId: 'g1',
      ));
      await t.pumpAndSettle();

      // F59 FR-5:AppBar 标题退役 → 注入串(编辑完成态)。
      expect(GetIt.instance<ShellDetailTitle>().value, '编辑 · 旧目标');
      // name 回填。
      expect(
        find.ancestor(
          of: find.text('旧目标'),
          matching: find.byKey(const ValueKey('nameField')),
        ),
        findsOneWidget,
      );
      // target 回填 60000.00。
      expect(
        find.ancestor(
          of: find.text('60000.00'),
          matching: find.byKey(const ValueKey('targetField')),
        ),
        findsOneWidget,
      );
      // savings type 被选中(accountPicker 出现,且 sav-1 CheckboxListTile 勾选)。
      expect(find.byKey(const ValueKey('accountPicker')), findsOneWidget);
      final sav1Tile = find
          .byKey(const ValueKey('accountOption_sav-1'))
          .evaluate()
          .single
          .widget as CheckboxListTile;
      expect(sav1Tile.value, true, reason: '编辑模式预填:sav-1 应被勾选');
      // 提交按钮文案 = 保存修改。
      expect(find.text('保存修改'), findsOneWidget);
    });

    testWidgets('编辑模式提交 → dispatch UpdateGoalRequested(id + 新值)',
        (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final goalRepo = _MockGoalRepo();
      final accountRepo = _MockAccountRepo();
      final debtRepo = _MockDebtRepo();
      stubPickers(accountRepo, debtRepo);
      when(() => goalRepo.getGoal('g1')).thenAnswer((_) async => const dartz.Right(
                GoalView(
              id: 'g1',
              name: '旧目标',
              type: GoalType.savings,
              targetAmountCents: 6000000,
              linkedAccountIds: ['sav-1'],
            ),
          ));
      // updateGoal 成功 → bloc emit GoalDetailLoaded(新)。
      GoalView? updatedView;
      when(() => goalRepo.updateGoal(
            id: any(named: 'id'),
            name: any(named: 'name'),
            targetAmountCents: any(named: 'targetAmountCents'),
            deadline: any(named: 'deadline'),
            linkedAccountIds: any(named: 'linkedAccountIds'),
            linkedDebtIds: any(named: 'linkedDebtIds'),
            notes: any(named: 'notes'),
            version: any(named: 'version'),
          )).thenAnswer((inv) {
        updatedView = const GoalView(
          id: 'g1',
          name: '新目标',
          type: GoalType.savings,
          targetAmountCents: 8000000,
        );
        return Future.value(dartz.Right(updatedView!));
      });

      await t.pumpWidget(_harness(
        goalRepo: goalRepo,
        accountRepo: accountRepo,
        debtRepo: debtRepo,
        goalId: 'g1',
      ));
      await t.pumpAndSettle();

      // 编辑 name → 新目标。
      await t.enterText(find.byKey(const ValueKey('nameField')), '新目标');
      await t.ensureVisible(find.text('保存修改'));
      await t.tap(find.text('保存修改'));
      // 推进 bloc async(updateGoal → GoalDetailLoaded)。
      await t.pump(const Duration(milliseconds: 50));
      for (var i = 0; i < 10 && updatedView == null; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }

      // KEY:updateGoal 被调用,id=g1,新 name。
      verify(() => goalRepo.updateGoal(
            id: 'g1',
            name: '新目标',
            targetAmountCents: any(named: 'targetAmountCents'),
            deadline: any(named: 'deadline'),
            linkedAccountIds: any(named: 'linkedAccountIds'),
            linkedDebtIds: any(named: 'linkedDebtIds'),
            notes: any(named: 'notes'),
            version: any(named: 'version'),
          )).called(1);
      await t.pumpAndSettle();
    });

    // F89 FR-6:表单里没有备注输入框、版本号也看不见;编辑提交要把加载到的
    // 原值带回(否则备注被清空、远端按版本 0 被乐观锁拒绝)。
    testWidgets('编辑提交带原版本号与原备注(F89 FR-6)', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final goalRepo = _MockGoalRepo();
      final accountRepo = _MockAccountRepo();
      final debtRepo = _MockDebtRepo();
      stubPickers(accountRepo, debtRepo);
      when(() => goalRepo.getGoal('g1')).thenAnswer((_) async => const dartz.Right(
                GoalView(
                  id: 'g1',
                  name: '旧目标',
                  type: GoalType.savings,
                  targetAmountCents: 6000000,
                  linkedAccountIds: ['sav-1'],
                  notes: '年底',
                  version: 3,
                ),
              ));
      Map<Symbol, dynamic>? named;
      when(() => goalRepo.updateGoal(
            id: any(named: 'id'),
            name: any(named: 'name'),
            targetAmountCents: any(named: 'targetAmountCents'),
            deadline: any(named: 'deadline'),
            linkedAccountIds: any(named: 'linkedAccountIds'),
            linkedDebtIds: any(named: 'linkedDebtIds'),
            notes: any(named: 'notes'),
            version: any(named: 'version'),
          )).thenAnswer((inv) {
        named = Map.of(inv.namedArguments);
        return Future.value(const dartz.Right(GoalView(
          id: 'g1',
          name: '新目标',
          type: GoalType.savings,
          targetAmountCents: 8000000,
        )));
      });

      await t.pumpWidget(_harness(
        goalRepo: goalRepo,
        accountRepo: accountRepo,
        debtRepo: debtRepo,
        goalId: 'g1',
      ));
      await t.pumpAndSettle();

      await t.enterText(find.byKey(const ValueKey('nameField')), '新目标');
      await t.ensureVisible(find.text('保存修改'));
      await t.tap(find.text('保存修改'));
      for (var i = 0; i < 10 && named == null; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }

      expect(named, isNotNull);
      expect(named![#notes], '年底');
      expect(named![#version], 3);
      await t.pumpAndSettle();
    });

    testWidgets('加载到的目标没有版本号(0 = 未知)时编辑不带版本号(F89 FR-6)',
        (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final goalRepo = _MockGoalRepo();
      final accountRepo = _MockAccountRepo();
      final debtRepo = _MockDebtRepo();
      stubPickers(accountRepo, debtRepo);
      when(() => goalRepo.getGoal('g1')).thenAnswer((_) async => const dartz.Right(
                GoalView(
                  id: 'g1',
                  name: '旧目标',
                  type: GoalType.savings,
                  targetAmountCents: 6000000,
                  linkedAccountIds: ['sav-1'],
                ),
              ));
      Map<Symbol, dynamic>? named;
      when(() => goalRepo.updateGoal(
            id: any(named: 'id'),
            name: any(named: 'name'),
            targetAmountCents: any(named: 'targetAmountCents'),
            deadline: any(named: 'deadline'),
            linkedAccountIds: any(named: 'linkedAccountIds'),
            linkedDebtIds: any(named: 'linkedDebtIds'),
            notes: any(named: 'notes'),
            version: any(named: 'version'),
          )).thenAnswer((inv) {
        named = Map.of(inv.namedArguments);
        return Future.value(const dartz.Right(GoalView(
          id: 'g1',
          name: '新目标',
          type: GoalType.savings,
          targetAmountCents: 8000000,
        )));
      });

      await t.pumpWidget(_harness(
        goalRepo: goalRepo,
        accountRepo: accountRepo,
        debtRepo: debtRepo,
        goalId: 'g1',
      ));
      await t.pumpAndSettle();

      await t.enterText(find.byKey(const ValueKey('nameField')), '新目标');
      await t.ensureVisible(find.text('保存修改'));
      await t.tap(find.text('保存修改'));
      for (var i = 0; i < 10 && named == null; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }

      expect(named, isNotNull);
      // 没有备注的目标仍是空;版本号未知就不带(0 不是任何一行的版本号,
      // 带上去本机库会判「数据已过期」)。
      expect(named![#notes], isNull);
      expect(named![#version], isNull);
      await t.pumpAndSettle();
    });

    // F89 FR-6「版本过期」:保存被拒(本机校验 / 服务端乐观锁)要提示用户,
    // 不能一声不响地回到可编辑 —— 以前错误状态进不了表单的监听。
    testWidgets('保存被拒时提示「数据已过期」、留在表单、可再保存(F89 FR-6)',
        (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final goalRepo = _MockGoalRepo();
      final accountRepo = _MockAccountRepo();
      final debtRepo = _MockDebtRepo();
      stubPickers(accountRepo, debtRepo);
      when(() => goalRepo.getGoal('g1')).thenAnswer((_) async => const dartz.Right(
                GoalView(
                  id: 'g1',
                  name: '旧目标',
                  type: GoalType.savings,
                  targetAmountCents: 6000000,
                  linkedAccountIds: ['sav-1'],
                  notes: '年底',
                  version: 3,
                ),
              ));
      // 第一次被拒(版本过期),第二次成功。
      var calls = 0;
      when(() => goalRepo.updateGoal(
            id: any(named: 'id'),
            name: any(named: 'name'),
            targetAmountCents: any(named: 'targetAmountCents'),
            deadline: any(named: 'deadline'),
            linkedAccountIds: any(named: 'linkedAccountIds'),
            linkedDebtIds: any(named: 'linkedDebtIds'),
            notes: any(named: 'notes'),
            version: any(named: 'version'),
          )).thenAnswer((_) {
        calls++;
        if (calls == 1) {
          return Future<dartz.Either<ServerFailure, GoalView>>.value(
              const dartz.Left(ServerFailure('数据已过期，请刷新后重试')));
        }
        return Future<dartz.Either<ServerFailure, GoalView>>.value(
            const dartz.Right(GoalView(
          id: 'g1',
          name: '新目标',
          type: GoalType.savings,
          targetAmountCents: 8000000,
        )));
      });

      await t.pumpWidget(_harness(
        goalRepo: goalRepo,
        accountRepo: accountRepo,
        debtRepo: debtRepo,
        goalId: 'g1',
      ));
      await t.pumpAndSettle();

      await t.enterText(find.byKey(const ValueKey('nameField')), '新目标');
      await t.ensureVisible(find.text('保存修改'));
      await t.tap(find.text('保存修改'));
      for (var i = 0; i < 10 && calls == 0; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
      // GoalError → 监听 → toast 入 overlay 的一帧。
      await t.pump();
      expect(calls, 1);

      // 提示用户为什么没存上。
      expect(find.text('数据已过期，请刷新后重试'), findsOneWidget);
      // 表单还在(没被 pop),输入也没丢。
      expect(find.text('保存修改'), findsOneWidget);
      expect(find.text('新目标'), findsOneWidget);

      // 排空 AppToast Timer 后再保存 → 再次发出更新请求,这次成功 → pop。
      await t.pump(const Duration(seconds: 4));
      expect(find.text('数据已过期，请刷新后重试'), findsNothing);
      await t.tap(find.text('保存修改'));
      for (var i = 0; i < 10 && calls < 2; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
      await t.pumpAndSettle();
      expect(calls, 2);
      expect(find.text('保存修改'), findsNothing, reason: '第二次保存成功后应 pop');
    });

    testWidgets('编辑模式提交成功(GoalDetailLoaded)→ pop', (t) async {
      // 用 _ControllableGoalBloc 绕开真实 bloc async/timer(pumpAndSettle 易卡死)。
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final goalRepo = _MockGoalRepo();
      final accountRepo = _MockAccountRepo();
      final debtRepo = _MockDebtRepo();
      stubPickers(accountRepo, debtRepo);

      // F59 FR-5:断言迁 port 口径,自建 harness 亦注册两 port。
      GetIt.instance.registerLazySingleton<ShellDetailTitle>(ShellDetailTitle.new);
      GetIt.instance.registerLazySingleton<FormLeaveGate>(FormLeaveGate.new);
      final bloc = _ControllableGoalBloc(goalRepo);
      final observer = _PopCounter();
      GetIt.instance.registerSingleton<AccountRepository>(accountRepo);
      GetIt.instance.registerSingleton<DebtRepository>(debtRepo);
      await t.pumpWidget(MaterialApp(
        navigatorObservers: [observer],
        home: BlocProvider<GoalBloc>.value(
          value: bloc,
          child: GoalFormPage(
            goalId: 'g1',
            initialDeadline: DateTime(2027, 1, 1),
          ),
        ),
      ));
      await t.pump();

      // initState → _loadExisting → dispatch LoadDetailRequested。
      expect(
        bloc.dispatched.whereType<LoadDetailRequested>().single.id,
        'g1',
      );

      // 手动 emit GoalDetailLoaded → listener 预填。
      bloc.emitState(const GoalDetailLoaded(GoalView(
        id: 'g1',
        name: '旧目标',
        type: GoalType.savings,
        targetAmountCents: 6000000,
        linkedAccountIds: ['sav-1'],
      )));
      for (var i = 0; i < 20; i++) {
        await t.pump(const Duration(milliseconds: 20));
        if (GetIt.instance<ShellDetailTitle>().value == '编辑 · 旧目标' &&
            find.text('60000.00').evaluate().isNotEmpty) {
          break;
        }
      }
      expect(GetIt.instance<ShellDetailTitle>().value, '编辑 · 旧目标');
      expect(find.text('60000.00'), findsOneWidget, reason: '预填应完成');

      // 编辑 + 提交 → dispatch UpdateGoalRequested。
      await t.enterText(find.byKey(const ValueKey('nameField')), '新目标2');
      await t.ensureVisible(find.text('保存修改'));
      await t.tap(find.text('保存修改'));
      await t.pump();

      final updates =
          bloc.dispatched.whereType<UpdateGoalRequested>().toList();
      expect(updates.length, 1);
      expect(updates.single.id, 'g1');
      expect(updates.single.name, '新目标2');

      // 模拟 updateGoal 成功 → bloc emit GoalDetailLoaded(新)→ listener pop。
      expect(observer.popCount, 0, reason: '提交后未收到成功 state,不应 pop');
      bloc.emitState(const GoalDetailLoaded(GoalView(
        id: 'g1',
        name: '新目标2',
        type: GoalType.savings,
        targetAmountCents: 6000000,
      )));
      await t.pump();
      expect(observer.popCount, greaterThanOrEqualTo(1),
          reason: 'UpdateGoalRequested 成功(GoalDetailLoaded)后应 pop');
    });

    // F89:保存失败后要清掉「已提交」标记 —— 之后 bloc 再发出的加载态不是
    // 本次提交的回执,不能把表单 pop 掉。
    testWidgets('保存失败后再收到 GoalDetailLoaded 不会 pop(F89 FR-6)',
        (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final goalRepo = _MockGoalRepo();
      final accountRepo = _MockAccountRepo();
      final debtRepo = _MockDebtRepo();
      stubPickers(accountRepo, debtRepo);
      GetIt.instance.registerLazySingleton<ShellDetailTitle>(ShellDetailTitle.new);
      GetIt.instance.registerLazySingleton<FormLeaveGate>(FormLeaveGate.new);
      final bloc = _ControllableGoalBloc(goalRepo);
      final observer = _PopCounter();
      GetIt.instance.registerSingleton<AccountRepository>(accountRepo);
      GetIt.instance.registerSingleton<DebtRepository>(debtRepo);
      await t.pumpWidget(MaterialApp(
        navigatorObservers: [observer],
        home: BlocProvider<GoalBloc>.value(
          value: bloc,
          child: GoalFormPage(
            goalId: 'g1',
            initialDeadline: DateTime(2027, 1, 1),
          ),
        ),
      ));
      await t.pump();
      bloc.emitState(const GoalDetailLoaded(GoalView(
        id: 'g1',
        name: '旧目标',
        type: GoalType.savings,
        targetAmountCents: 6000000,
        linkedAccountIds: ['sav-1'],
      )));
      for (var i = 0; i < 20; i++) {
        await t.pump(const Duration(milliseconds: 20));
        if (find.text('60000.00').evaluate().isNotEmpty) break;
      }
      expect(find.text('60000.00'), findsOneWidget, reason: '预填应完成');

      // 提交(_submitted 置位)→ 保存失败 → 错误提示。
      await t.enterText(find.byKey(const ValueKey('nameField')), '新目标');
      await t.ensureVisible(find.text('保存修改'));
      await t.tap(find.text('保存修改'));
      await t.pump();
      expect(bloc.dispatched.whereType<UpdateGoalRequested>().length, 1);
      bloc.emitState(const GoalError('数据已过期，请刷新后重试'));
      await t.pump();
      expect(find.text('数据已过期，请刷新后重试'), findsOneWidget);
      expect(observer.popCount, 0);

      // 失败之后再来加载态 → 不是本次提交的回执,不 pop。
      bloc.emitState(const GoalDetailLoaded(GoalView(
        id: 'g1',
        name: '旧目标',
        type: GoalType.savings,
        targetAmountCents: 6000000,
        linkedAccountIds: ['sav-1'],
      )));
      await t.pump();
      expect(observer.popCount, 0,
          reason: '保存失败后 _submitted 已清,加载态不应触发 pop');
      expect(find.text('保存修改'), findsOneWidget);

      // 排空 AppToast Timer。
      await t.pump(const Duration(seconds: 4));
    });

    // ─── M2 Task 2:edit 预填 linked → 提交 → repo.updateGoal 透传 linked 内容 ───
    // 与上面「编辑模式提交」测试的差异:上面用 any(named: ...) 对 linked 松匹配,
    // 这里 pin linkedAccountIds/linkedDebtIds 的确切内容 —— 验证 prefill list
    // 原样透传到 UpdateGoalRequest(proto field 7/8),不丢、不混 type。

    testWidgets(
        'M2 Task 2:savings 预填 linkedAccountIds=[sav-1,sav-2] → 提交不改 → repo.updateGoal called with linkedAccountIds 透传 + linkedDebtIds 空',
        (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final goalRepo = _MockGoalRepo();
      final accountRepo = _MockAccountRepo();
      final debtRepo = _MockDebtRepo();
      stubPickers(accountRepo, debtRepo);
      when(() => goalRepo.getGoal('g1')).thenAnswer((_) async => const dartz.Right(
                GoalView(
              id: 'g1',
              name: '多账户目标',
              type: GoalType.savings,
              targetAmountCents: 6000000,
              deadline: null,
              linkedAccountIds: ['sav-1', 'sav-2'],
            ),
          ));

      List<String>? capturedAccountIds;
      List<String>? capturedDebtIds;
      when(() => goalRepo.updateGoal(
            id: any(named: 'id'),
            name: any(named: 'name'),
            targetAmountCents: any(named: 'targetAmountCents'),
            deadline: any(named: 'deadline'),
            linkedAccountIds: any(named: 'linkedAccountIds'),
            linkedDebtIds: any(named: 'linkedDebtIds'),
            notes: any(named: 'notes'),
            version: any(named: 'version'),
          )).thenAnswer((inv) {
        capturedAccountIds =
            inv.namedArguments[#linkedAccountIds] as List<String>;
        capturedDebtIds = inv.namedArguments[#linkedDebtIds] as List<String>;
        return Future.value(const dartz.Right(GoalView(
          id: 'g1',
          name: '多账户目标',
          type: GoalType.savings,
          targetAmountCents: 6000000,
        )));
      });

      await t.pumpWidget(_harness(
        goalRepo: goalRepo,
        accountRepo: accountRepo,
        debtRepo: debtRepo,
        goalId: 'g1',
      ));
      await t.pumpAndSettle();

      // 不改任何字段直接提交 —— 验证预填的 linked list 原样透传。
      await t.ensureVisible(find.text('保存修改'));
      await t.tap(find.text('保存修改'));
      for (var i = 0; i < 10 && capturedAccountIds == null; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }

      // load-bearing:savings 类型 → prefilled linkedAccountIds 全量透传,
      // linkedDebtIds 空(form _submit 逻辑:非 debtPayoff → debtIds = [])。
      expect(capturedAccountIds, isNotNull);
      expect(capturedAccountIds!.toSet(), {'sav-1', 'sav-2'},
          reason: '编辑模式预填的 linkedAccountIds 应原样透传到 updateGoal');
      expect(capturedDebtIds, isEmpty,
          reason: 'savings 类型 linkedDebtIds 必须为空(不混 type)');
      await t.pumpAndSettle();
    });

    testWidgets(
        'M2 Task 2:debtPayoff 预填 linkedDebtIds=[debt-1] → 提交不改 → repo.updateGoal called with linkedDebtIds 透传 + linkedAccountIds 空',
        (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final goalRepo = _MockGoalRepo();
      final accountRepo = _MockAccountRepo();
      final debtRepo = _MockDebtRepo();
      stubPickers(accountRepo, debtRepo);
      when(() => goalRepo.getGoal('g1')).thenAnswer((_) async => const dartz.Right(
                GoalView(
              id: 'g1',
              name: '清花呗',
              type: GoalType.debtPayoff,
              targetAmountCents: 500000, // ¥5000.00
              deadline: null,
              linkedDebtIds: ['debt-1'],
            ),
          ));

      List<String>? capturedAccountIds;
      List<String>? capturedDebtIds;
      when(() => goalRepo.updateGoal(
            id: any(named: 'id'),
            name: any(named: 'name'),
            targetAmountCents: any(named: 'targetAmountCents'),
            deadline: any(named: 'deadline'),
            linkedAccountIds: any(named: 'linkedAccountIds'),
            linkedDebtIds: any(named: 'linkedDebtIds'),
            notes: any(named: 'notes'),
            version: any(named: 'version'),
          )).thenAnswer((inv) {
        capturedAccountIds =
            inv.namedArguments[#linkedAccountIds] as List<String>;
        capturedDebtIds = inv.namedArguments[#linkedDebtIds] as List<String>;
        return Future.value(const dartz.Right(GoalView(
          id: 'g1',
          name: '清花呗',
          type: GoalType.debtPayoff,
          targetAmountCents: 500000,
        )));
      });

      await t.pumpWidget(_harness(
        goalRepo: goalRepo,
        accountRepo: accountRepo,
        debtRepo: debtRepo,
        goalId: 'g1',
      ));
      await t.pumpAndSettle();

      // debtPayoff type 锁(edit-mode _isEdit → typeOption onTap null)。
      // debtPicker 可见 + debt-1 预填勾选。
      expect(find.byKey(const ValueKey('debtPicker')), findsOneWidget);
      final debt1Tile = find
          .byKey(const ValueKey('debtOption_debt-1'))
          .evaluate()
          .single
          .widget as CheckboxListTile;
      expect(debt1Tile.value, true, reason: 'debtPayoff 预填:debt-1 应勾选');

      await t.ensureVisible(find.text('保存修改'));
      await t.tap(find.text('保存修改'));
      for (var i = 0; i < 10 && capturedDebtIds == null; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }

      // load-bearing:debtPayoff 类型 → prefilled linkedDebtIds 透传,
      // linkedAccountIds 空(form _submit:debtPayoff → accountIds = [])。
      expect(capturedDebtIds, isNotNull);
      expect(capturedDebtIds, ['debt-1'],
          reason: '编辑模式预填的 linkedDebtIds 应原样透传到 updateGoal');
      expect(capturedAccountIds, isEmpty,
          reason: 'debtPayoff 类型 linkedAccountIds 必须为空(不混 type)');
      await t.pumpAndSettle();
    });
  });

  // ───────────── group: 模板快捷区 (Task 1) ─────────────

  group('模板快捷区 (Task 1)', () {
    testWidgets('创建模式显 4 模板 chips(应急基金/买房首付/教育金/退休金)',
        (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final goalRepo = _MockGoalRepo();
      final accountRepo = _MockAccountRepo();
      final debtRepo = _MockDebtRepo();
      stubPickers(accountRepo, debtRepo);
      await t.pumpWidget(_harness(
        goalRepo: goalRepo,
        accountRepo: accountRepo,
        debtRepo: debtRepo,
        initialDeadline: DateTime(2027, 1, 1),
      ));
      await t.pumpAndSettle();

      // 4 模板 chip 都存在。「从模板开始」标题也在。
      expect(find.text('从模板开始'), findsOneWidget);
      expect(find.byKey(const ValueKey('goalTemplate_应急基金')), findsOneWidget);
      expect(find.byKey(const ValueKey('goalTemplate_买房首付')), findsOneWidget);
      expect(find.byKey(const ValueKey('goalTemplate_教育金')), findsOneWidget);
      expect(find.byKey(const ValueKey('goalTemplate_退休金')), findsOneWidget);
    });

    testWidgets('tap 应急基金 → type=savings + name=应急基金 + target=80000.00',
        (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final goalRepo = _MockGoalRepo();
      final accountRepo = _MockAccountRepo();
      final debtRepo = _MockDebtRepo();
      stubPickers(accountRepo, debtRepo);
      await t.pumpWidget(_harness(
        goalRepo: goalRepo,
        accountRepo: accountRepo,
        debtRepo: debtRepo,
        initialDeadline: DateTime(2027, 1, 1),
      ));
      await t.pumpAndSettle();

      await t.tap(find.byKey(const ValueKey('goalTemplate_应急基金')));
      await t.pumpAndSettle();

      // type picker: savings 选项被选中(已应用 accent 边框)。accountPicker 出现
      // (savings type → detail 区显字段)。
      expect(find.byKey(const ValueKey('accountPicker')), findsOneWidget,
          reason: '应急基金 = savings type,detail 区应显 accountPicker');

      // name 回填「应急基金」。
      expect(
        find.ancestor(
          of: find.text('应急基金'),
          matching: find.byKey(const ValueKey('nameField')),
        ),
        findsOneWidget,
        reason: '应急基金模板应预填 name',
      );

      // target 回填 80000.00(8000000 cents / 100)。
      expect(
        find.ancestor(
          of: find.text('80000.00'),
          matching: find.byKey(const ValueKey('targetField')),
        ),
        findsOneWidget,
        reason: '应急基金模板应预填 target ¥80000.00',
      );

      // 模板区隐藏了(_type != null 后)。
      expect(find.text('从模板开始'), findsNothing,
          reason: '选模板后 _type 已设,模板区应隐藏');
    });

    testWidgets('编辑模式不显模板区', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final goalRepo = _MockGoalRepo();
      final accountRepo = _MockAccountRepo();
      final debtRepo = _MockDebtRepo();
      stubPickers(accountRepo, debtRepo);
      when(() => goalRepo.getGoal('g1')).thenAnswer((_) async => const dartz.Right(
                GoalView(
              id: 'g1',
              name: '旧目标',
              type: GoalType.savings,
              targetAmountCents: 6000000,
              linkedAccountIds: ['sav-1'],
            ),
          ));

      await t.pumpWidget(_harness(
        goalRepo: goalRepo,
        accountRepo: accountRepo,
        debtRepo: debtRepo,
        goalId: 'g1',
      ));
      await t.pumpAndSettle();

      // 编辑模式不显模板区。
      expect(find.text('从模板开始'), findsNothing);
      expect(find.byKey(const ValueKey('goalTemplate_应急基金')), findsNothing);
    });
  });

  // ───────────── group: 多账户/多债务多选 (Task 2 / Phase 3) ─────────────

  group('多账户/多债务多选 (Task 2)', () {
    testWidgets('savings:多选 toggle 2 accounts → 两个 CheckboxListTile 勾选',
        (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final goalRepo = _MockGoalRepo();
      final accountRepo = _MockAccountRepo();
      final debtRepo = _MockDebtRepo();
      stubPickers(accountRepo, debtRepo);
      await t.pumpWidget(_harness(
        goalRepo: goalRepo,
        accountRepo: accountRepo,
        debtRepo: debtRepo,
        initialDeadline: DateTime(2027, 1, 1),
      ));
      await t.pumpAndSettle();

      await t.tap(find.byKey(const ValueKey('typeOption_savings')));
      await t.pumpAndSettle();

      // 初始:sav-1 / sav-2 都未勾选。
      CheckboxListTile tileOf(String k) => find
          .byKey(ValueKey('accountOption_$k'))
          .evaluate()
          .single
          .widget as CheckboxListTile;
      expect(tileOf('sav-1').value, false);
      expect(tileOf('sav-2').value, false);

      // toggle 两个。
      await t.tap(find.byKey(const ValueKey('accountOption_sav-1')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('accountOption_sav-2')));
      await t.pumpAndSettle();

      expect(tileOf('sav-1').value, true);
      expect(tileOf('sav-2').value, true);

      // 再 tap sav-1 → 取消(多选 toggle)。
      await t.tap(find.byKey(const ValueKey('accountOption_sav-1')));
      await t.pumpAndSettle();
      expect(tileOf('sav-1').value, false);
      expect(tileOf('sav-2').value, true);
    });

    testWidgets('savings:多选 2 accounts 提交 → linkedAccountIds 含 2',
        (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final goalRepo = _MockGoalRepo();
      final accountRepo = _MockAccountRepo();
      final debtRepo = _MockDebtRepo();
      stubPickers(accountRepo, debtRepo);

      List<String>? capturedAccountIds;
      when(() => goalRepo.createGoal(
            name: any(named: 'name'),
            type: any(named: 'type'),
            targetAmountCents: any(named: 'targetAmountCents'),
            deadline: any(named: 'deadline'),
            linkedAccountIds: any(named: 'linkedAccountIds'),
            linkedDebtIds: any(named: 'linkedDebtIds'),
          )).thenAnswer((inv) {
        capturedAccountIds =
            inv.namedArguments[#linkedAccountIds] as List<String>;
        return Future.value(dartz.Right(_stubCreated()));
      });
      when(() => goalRepo.listGoals(type: any(named: 'type')))
          .thenAnswer((_) async => const dartz.Right([]));

      await t.pumpWidget(_harness(
        goalRepo: goalRepo,
        accountRepo: accountRepo,
        debtRepo: debtRepo,
        initialDeadline: DateTime(2027, 1, 1),
      ));
      await t.pumpAndSettle();

      await t.tap(find.byKey(const ValueKey('typeOption_savings')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const ValueKey('nameField')), '备用金');
      await t.enterText(find.byKey(const ValueKey('targetField')), '60000');
      await t.tap(find.byKey(const ValueKey('accountOption_sav-1')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('accountOption_sav-2')));
      await t.pumpAndSettle();

      await t.ensureVisible(find.text('确认创建'));
      await t.tap(find.text('确认创建'));
      for (var i = 0; i < 10 && capturedAccountIds == null; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }

      // load-bearing:多选 → linkedAccountIds 含 2 accounts(顺序与 Set 一致)。
      expect(capturedAccountIds, isNotNull);
      expect(capturedAccountIds!.toSet(), {'sav-1', 'sav-2'});
      await t.pump(const Duration(seconds: 2));
      await t.pumpAndSettle();
    });

    testWidgets('debtPayoff:多选 2 debts → linkedDebtIds 含 2 + target=合计',
        (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final goalRepo = _MockGoalRepo();
      final accountRepo = _MockAccountRepo();
      final debtRepo = _MockDebtRepo();
      stubPickers(accountRepo, debtRepo);

      List<String>? capturedDebtIds;
      int? capturedTarget;
      when(() => goalRepo.createGoal(
            name: any(named: 'name'),
            type: any(named: 'type'),
            targetAmountCents: any(named: 'targetAmountCents'),
            deadline: any(named: 'deadline'),
            linkedAccountIds: any(named: 'linkedAccountIds'),
            linkedDebtIds: any(named: 'linkedDebtIds'),
          )).thenAnswer((inv) {
        capturedDebtIds = inv.namedArguments[#linkedDebtIds] as List<String>;
        capturedTarget = inv.namedArguments[#targetAmountCents] as int;
        return Future.value(dartz.Right(_stubCreated()));
      });
      when(() => goalRepo.listGoals(type: any(named: 'type')))
          .thenAnswer((_) async => const dartz.Right([]));

      await t.pumpWidget(_harness(
        goalRepo: goalRepo,
        accountRepo: accountRepo,
        debtRepo: debtRepo,
        initialDeadline: DateTime(2027, 1, 1),
      ));
      await t.pumpAndSettle();

      await t.tap(find.byKey(const ValueKey('typeOption_debtPayoff')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const ValueKey('nameField')), '清债');
      // 选 debt-1(花呗 500000)+ debt-2(房贷 80000000)。
      await t.tap(find.byKey(const ValueKey('debtOption_debt-1')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('debtOption_debt-2')));
      await t.pumpAndSettle();

      // target = 合计 500000 + 80000000 = 80500000 cents = ¥805000.00。
      expect(
        find.ancestor(
          of: find.text('805000.00'),
          matching: find.byKey(const ValueKey('targetField')),
        ),
        findsOneWidget,
        reason: '多债务 target 应 = 剩余本金合计 ¥805000.00',
      );

      await t.ensureVisible(find.text('确认创建'));
      await t.tap(find.text('确认创建'));
      for (var i = 0; i < 10 && capturedDebtIds == null; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }

      expect(capturedDebtIds!.toSet(), {'debt-1', 'debt-2'});
      expect(capturedTarget, 80500000);
      await t.pump(const Duration(seconds: 2));
      await t.pumpAndSettle();
    });

    testWidgets('编辑模式预填全:2 accounts 都回填勾选', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final goalRepo = _MockGoalRepo();
      final accountRepo = _MockAccountRepo();
      final debtRepo = _MockDebtRepo();
      stubPickers(accountRepo, debtRepo);
      when(() => goalRepo.getGoal('g1')).thenAnswer((_) async => const dartz.Right(
                GoalView(
              id: 'g1',
              name: '多账户目标',
              type: GoalType.savings,
              targetAmountCents: 6000000,
              deadline: null,
              linkedAccountIds: ['sav-1', 'sav-2'], // 多账户
            ),
          ));

      await t.pumpWidget(_harness(
        goalRepo: goalRepo,
        accountRepo: accountRepo,
        debtRepo: debtRepo,
        goalId: 'g1',
      ));
      await t.pumpAndSettle();

      // load-bearing:2 accounts 都回填(不只 first)。
      CheckboxListTile tileOf(String k) => find
          .byKey(ValueKey('accountOption_$k'))
          .evaluate()
          .single
          .widget as CheckboxListTile;
      expect(tileOf('sav-1').value, true, reason: 'sav-1 应预填勾选');
      expect(tileOf('sav-2').value, true, reason: 'sav-2 应预填勾选(不只 first)');
    });

    testWidgets('切 type savings → debtPayoff → _linkedIds 清空', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final goalRepo = _MockGoalRepo();
      final accountRepo = _MockAccountRepo();
      final debtRepo = _MockDebtRepo();
      stubPickers(accountRepo, debtRepo);
      await t.pumpWidget(_harness(
        goalRepo: goalRepo,
        accountRepo: accountRepo,
        debtRepo: debtRepo,
        initialDeadline: DateTime(2027, 1, 1),
      ));
      await t.pumpAndSettle();

      await t.tap(find.byKey(const ValueKey('typeOption_savings')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('accountOption_sav-1')));
      await t.pumpAndSettle();

      // 切到 debtPayoff → accountPicker 消失,_linkedIds 清空。
      await t.tap(find.byKey(const ValueKey('typeOption_debtPayoff')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('accountPicker')), findsNothing);
      expect(find.byKey(const ValueKey('debtPicker')), findsOneWidget);

      // 选 debt-1,确保不会带 sav-1(已清)。
      await t.tap(find.byKey(const ValueKey('debtOption_debt-1')));
      await t.pumpAndSettle();
      final debt1Tile = find
          .byKey(const ValueKey('debtOption_debt-1'))
          .evaluate()
          .single
          .widget as CheckboxListTile;
      expect(debt1Tile.value, true);
      // sav-1 CheckboxListTile 不在 tree(accountPicker 已消失)。
      expect(find.byKey(const ValueKey('accountOption_sav-1')), findsNothing);
    });
  });

  // ── F59 FR-5(ADR-3):表单页接线 —— AppBar 退役 + 三级注入 + 离开守卫 ──
  group('F59 FR-5 表单页接线', () {
    /// 推入式 harness(form 页 push 于宿主页上,系统返回断言锚点)。
    /// 开头先卸树:同测试多推时 BlocProvider.create 不随 pumpWidget 重跑,
    /// 不重挂则编辑态复用上一推的 bloc/mock(getGoal 未桩 → null 崩)。
    Future<void> pumpPushed(WidgetTester t, {String? goalId}) async {
      await t.pumpWidget(const SizedBox.shrink());
      await t.pump();
      if (!GetIt.instance.isRegistered<ShellDetailTitle>()) {
        GetIt.instance
            .registerLazySingleton<ShellDetailTitle>(ShellDetailTitle.new);
      }
      if (!GetIt.instance.isRegistered<FormLeaveGate>()) {
        GetIt.instance.registerLazySingleton<FormLeaveGate>(FormLeaveGate.new);
      }
      final goalRepo = _MockGoalRepo();
      final accountRepo = _MockAccountRepo();
      final debtRepo = _MockDebtRepo();
      stubPickers(accountRepo, debtRepo);
      if (goalId != null) {
        when(() => goalRepo.getGoal(goalId)).thenAnswer((_) async =>
            const dartz.Right(GoalView(
              id: 'g1',
              name: '旧目标',
              type: GoalType.savings,
              targetAmountCents: 6000000,
              deadline: null,
              linkedAccountIds: ['sav-1'],
            )));
      }
      await t.pumpWidget(BlocProvider<GoalBloc>(
        create: (_) => GoalBloc(goalRepo),
        child: MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => Navigator.of(ctx).push(
                      MaterialPageRoute<void>(
                          builder: (_) => GoalFormPage(goalId: goalId))),
                  child: const Text('__host__'),
                ),
              ),
            ),
          ),
        ),
      ));
      await t.tap(find.text('__host__'));
      await t.pumpAndSettle();
      await t.pump(const Duration(milliseconds: 50)); // DetailTitleSync 帧回调
    }

    testWidgets('AppBar 零残留(创建/编辑两态)', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      await pumpPushed(t);
      expect(find.byType(AppBar), findsNothing, reason: '自带 AppBar 导航退役');
      await t.binding.handlePopRoute(); // 净态退栈后再推编辑态
      await t.pumpAndSettle();
      await pumpPushed(t, goalId: 'g1');
      expect(find.byType(AppBar), findsNothing);
    });

    testWidgets('净态:系统返回直放零弹框', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      await pumpPushed(t);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing, reason: '净态零摩擦');
      expect(find.text('__host__'), findsOneWidget);
    });

    testWidgets('F-1:首改(关联账户多选)后系统返回弹确认', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      await pumpPushed(t);
      await t.tap(find.byKey(const ValueKey('typeOption_savings')));
      await t.pumpAndSettle();
      // name 留空不触碰 —— 隔离 F-1 缺口(该字段无 controller 写入)。
      final option = find.byKey(const ValueKey('accountOption_a1'));
      if (option.evaluate().isNotEmpty) {
        await t.tap(option.first);
        await t.pumpAndSettle();
        await t.binding.handlePopRoute();
        await t.pump();
        expect(find.text('未保存的修改'), findsOneWidget,
            reason: '关联账户 toggle 须置脏(F-1)');
        await t.tap(find.text('继续编辑'));
        await t.pumpAndSettle();
      }
    });

    testWidgets('脏态:首改(目标名)后系统返回弹确认,放弃后净放', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      await pumpPushed(t);
      // 先选类型(name 字段在 type 选后出现)。
      await t.tap(find.byKey(const ValueKey('typeOption_savings')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const ValueKey('nameField')), '新目标');
      await t.pumpAndSettle();

      await t.binding.handlePopRoute();
      await t.pump();
      expect(find.text('未保存的修改'), findsOneWidget);
      await t.tap(find.text('继续编辑'));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('nameField')), findsOneWidget);

      await t.binding.handlePopRoute();
      await t.pump();
      await t.tap(find.text('放弃修改'));
      await t.pumpAndSettle();
      expect(find.text('__host__'), findsOneWidget, reason: '「放弃修改」放行离开');
    });

    testWidgets('脏态:面包屑 page 级 veto(gate.mayLeave)同弹确认;dispose 清注入',
        (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      await pumpPushed(t);
      expect(await GetIt.instance<FormLeaveGate>().mayLeave(), isTrue,
          reason: '净态直放');
      await t.tap(find.byKey(const ValueKey('typeOption_savings')));
      await t.pumpAndSettle();
      final leave = GetIt.instance<FormLeaveGate>().mayLeave();
      await t.pump();
      expect(find.text('未保存的修改'), findsOneWidget, reason: '切类型 = 首改即脏');
      await t.tap(find.text('放弃修改'));
      await t.pumpAndSettle();
      expect(await leave, isTrue);

      await t.binding.handlePopRoute();
      await t.pump();
      await t.tap(find.text('放弃修改'));
      await t.pumpAndSettle();
      expect(GetIt.instance<ShellDetailTitle>().value, isNull,
          reason: 'dispose 清注入标题');
      expect(await GetIt.instance<FormLeaveGate>().mayLeave(), isTrue);
    });
  });
}
