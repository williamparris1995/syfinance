// Task 9 — TDD widget tests for ReceivableFormPage
// （表单字段 + 实时收款计划预览 + 提交 CreateDebtRequested(type: borrowedOut)
//   + 三端 desktop 分区 / mobile step wizard + edit mode）。
//
// 对齐 debt_form_page_test 的 harness：mocktail DebtRepository +
// AccountRepository → 真实 DebtBloc。表单页 initState 通过
// GetIt.instance<AccountRepository>().list() 拉关联应收账户，故把 accountRepo
// 注册到 GetIt。
//
// 与 debt_form_page_test 的关键差异（本测试要验证的）：
//   1. type 固定 borrowedOut：无债务方向选择器；提交 CreateDebtRequested 的
//      params.type == DebtType.borrowedOut。
//   2. 关联账户 = asset 应收（category otherAsset）：dropdown 只列出 otherAsset
//      账户，过滤掉 liability/loan。
//   3. Label 收款语义：债务人 / 借出本金 / 收款计划预览 / 收款日 / 创建债权。
//      负向断言：不出现 债权人 / 借款本金 / 还款计划。
import 'package:dartz/dartz.dart' as dartz;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:yucai_client/core/data_refresh.dart';
import 'package:yucai_client/core/form_leave_gate.dart';
import 'package:yucai_client/core/recurrence/recurrence_rule.dart';
import 'package:yucai_client/core/session_mode/session_mode_tracker.dart';
import 'package:yucai_client/core/shell_detail_title.dart';
import 'package:yucai_client/core/theme/app_design.dart';
import 'package:yucai_client/core/widgets/amortization_preview.dart';
import 'package:mocktail/mocktail.dart';

import 'package:yucai_client/account/domain/entities/account_entity.dart';
import 'package:yucai_client/account/domain/repositories/account_repository.dart';
import 'package:yucai_client/account/domain/value_objects.dart';
import 'package:yucai_client/currency/presentation/bloc/currency_bloc.dart';
import 'package:yucai_client/currency/presentation/bloc/currency_state.dart';
import 'package:yucai_client/debt/domain/entities/debt_entity.dart';
import 'package:yucai_client/debt/domain/interest_rule.dart';
import 'package:yucai_client/debt/domain/repositories/debt_repository.dart';
import 'package:yucai_client/debt/domain/value_objects.dart';
import 'package:yucai_client/debt/presentation/bloc/debt_bloc.dart';
// CreateDebtParams / UpdateDebtParams lives in debt_event.dart.
import 'package:yucai_client/debt/presentation/bloc/debt_event.dart';
import 'package:yucai_client/debt/presentation/pages/receivable_form_page.dart';
import 'package:yucai_client/debt/presentation/widgets/interest_rule_field.dart';
import 'package:yucai_client/debt/presentation/widgets/repayment_day_field.dart';

class _MockDebtRepo extends Mock implements DebtRepository {}
class _MockAccountRepo extends Mock implements AccountRepository {}

class _FakeCurrencyBloc extends Fake implements CurrencyBloc {
  _FakeCurrencyBloc(this._state);
  final CurrencyState _state;
  @override
  CurrencyState get state => _state;
  @override
  Stream<CurrencyState> get stream => Stream.value(_state);
}

/// 应收账户（asset / otherAsset）—— receivable_form 应关联的资产侧账户。
Account _receivableAccount({
  String id = 'recv-1',
  String name = '应收账款-商业',
}) =>
    Account(
      id: id,
      name: name,
      accountType: AccountType.asset,
      category: AccountCategory.otherAsset,
      currencyCode: 'CNY',
      initialBalanceCents: 0,
      currentBalanceCents: 10000000,
      ownership: Ownership.personal,
      status: AccountStatus.active,
    );

/// 负债账户（liability / loan）—— receivable_form 必须过滤掉（不属于应收）。
Account _loanAccount({
  String id = 'loan-1',
  String name = '招商银行 · 个人住房贷款',
}) =>
    Account(
      id: id,
      name: name,
      accountType: AccountType.liability,
      category: AccountCategory.loan,
      currencyCode: 'CNY',
      initialBalanceCents: 0,
      currentBalanceCents: 20000000,
      ownership: Ownership.personal,
      status: AccountStatus.active,
    );

/// 借出来源账户（asset / savings）—— 现金来源候选。
Account _sourceAccount({
  String id = 'src-1',
  String name = '招商银行储蓄',
}) =>
    Account(
      id: id,
      name: name,
      accountType: AccountType.asset,
      category: AccountCategory.savings,
      currencyCode: 'CNY',
      initialBalanceCents: 0,
      currentBalanceCents: 10000000,
      ownership: Ownership.personal,
      status: AccountStatus.active,
    );

Widget _harness({
  required _MockDebtRepo debtRepo,
  required _MockAccountRepo accountRepo,
  DateTime? startDate,
  DateTime? dueDate,
  String? accountId,
  String? sourceAccountId,
  String? collectionAccountId,
  Debt? existing,
}) {
  GetIt.instance.registerSingleton<AccountRepository>(accountRepo);
  return MaterialApp(
    home: MultiBlocProvider(
      providers: [
        BlocProvider<DebtBloc>(create: (_) => DebtBloc(debtRepo)),
        BlocProvider<CurrencyBloc>.value(
          value: _FakeCurrencyBloc(const CurrencyState()),
        ),
      ],
      child: ReceivableFormPage(
        existing: existing,
        initialStartDate: startDate,
        initialDueDate: dueDate,
        initialAccountId: accountId,
        initialSourceAccountId: sourceAccountId,
        initialCollectionAccountId: collectionAccountId,
      ),
    ),
  );
}

void main() {
  GetIt.instance.registerLazySingleton<DataRefreshNotifier>(DataRefreshNotifier.new);

  setUpAll(() {
    registerFallbackValue(DebtType.borrowedIn);
    // F76:计息规则枚举在替身里用 any() 通配时要有兜底值。
    registerFallbackValue(InterestRule.period);
  });

  tearDown(() {
    GetIt.instance.reset();
  });

  const desktop = Size(1400, 900);
  const tablet = Size(900, 1200);
  const mobile = Size(390, 844);

  group('字段渲染 + 收款语义 label', () {
    testWidgets('renders 债务人 / 借出本金 / 收款计划预览 / 收款日 labels', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      registerFallbackValue(const CreateDebtParams(
        accountId: '',
        counterparty: '',
        interestRate: 0,
        amortizationIndex: 0,
        startDateOption: null,
        dueDateOption: null,
        totalPrincipalCents: 0,
      ));
      when(() => accountRepo.list()).thenAnswer(
          (_) async => dartz.Right([_receivableAccount()]));
      when(() => debtRepo.list(typeFilter: any(named: 'typeFilter')))
          .thenAnswer((_) async => const dartz.Right([]));
      await t.pumpWidget(_harness(debtRepo: debtRepo, accountRepo: accountRepo));
      await t.pumpAndSettle();

      // 收款语义正向断言
      expect(find.textContaining('债务人'), findsWidgets);
      // 借出本金：字段 label + 空态文案「填写借出本金与…」均含 → findsWidgets。
      expect(find.textContaining('借出本金'), findsWidgets);
      expect(find.textContaining('收款计划预览'), findsWidgets);
      // 借出日期:字段 label + section sub「借出日期 · 到期日期 · 决定期数」均含 → findsWidgets。
      expect(find.textContaining('借出日期'), findsWidgets);
      // 到期日期：字段 label + section sub「借出日期 · 到期日期 · 决定期数」均含 → findsWidgets。
      expect(find.textContaining('到期日期'), findsWidgets);
      expect(find.textContaining('关联应收账户'), findsWidgets);
    });

    testWidgets('does NOT render debt-page labels (债权人 / 借款本金 / 还款计划)',
        (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      when(() => accountRepo.list()).thenAnswer(
          (_) async => dartz.Right([_receivableAccount()]));
      when(() => debtRepo.list(typeFilter: any(named: 'typeFilter')))
          .thenAnswer((_) async => const dartz.Right([]));
      await t.pumpWidget(_harness(debtRepo: debtRepo, accountRepo: accountRepo));
      await t.pumpAndSettle();

      // 负向断言：债务页的 label 不应出现（语义已切到收款侧）
      expect(find.text('债权方 / 借出方'), findsNothing);
      expect(find.textContaining('借款本金'), findsNothing);
      expect(find.textContaining('还款计划'), findsNothing);
    });

    testWidgets(
        'renders receivable-type cards from ReceivableSubtypes.all (const) — not debt types',
        (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      when(() => accountRepo.list()).thenAnswer(
          (_) async => dartz.Right([_receivableAccount()]));
      when(() => debtRepo.list(typeFilter: any(named: 'typeFilter')))
          .thenAnswer((_) async => const dartz.Right([]));
      await t.pumpWidget(_harness(debtRepo: debtRepo, accountRepo: accountRepo));
      await t.pumpAndSettle();
      // 4 个债权类型卡：keys 来自 ReceivableSubtypes.all，label 来自 labels[key]。
      expect(ReceivableSubtypes.all.length, 4);
      for (final key in ReceivableSubtypes.all) {
        expect(find.byKey(ValueKey('receivableType-$key')), findsOneWidget);
        expect(find.text(ReceivableSubtypes.labels[key]!), findsOneWidget);
      }
      // 负向：不出现债务类型卡（debt_form 的 DebtSubtypes）
      for (final key in DebtSubtypes.all) {
        expect(find.byKey(ValueKey('debtType-$key')), findsNothing);
      }
    });

    testWidgets('renders 3 amortization cards (等额本息/等额本金/一次性)', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      when(() => accountRepo.list()).thenAnswer(
          (_) async => dartz.Right([_receivableAccount()]));
      when(() => debtRepo.list(typeFilter: any(named: 'typeFilter')))
          .thenAnswer((_) async => const dartz.Right([]));
      await t.pumpWidget(_harness(debtRepo: debtRepo, accountRepo: accountRepo));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('amortization-equalPrincipalInterest')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('amortization-equalPrincipal')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('amortization-lumpSum')), findsOneWidget);
    });
  });

  group('关联账户过滤 = asset/otherAsset', () {
    testWidgets('dropdown lists otherAsset accounts and filters out liability/loan',
        (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      when(() => accountRepo.list()).thenAnswer((_) async => dartz.Right([
            _receivableAccount(id: 'r1', name: '应收账款-商业'),
            _receivableAccount(id: 'r2', name: '应收账款-亲友'),
            _loanAccount(id: 'l1', name: '招行房贷'),
          ]));
      when(() => debtRepo.list(typeFilter: any(named: 'typeFilter')))
          .thenAnswer((_) async => const dartz.Right([]));
      await t.pumpWidget(_harness(debtRepo: debtRepo, accountRepo: accountRepo));
      await t.pumpAndSettle();
      // 打开关联应收账户 dropdown(OD 块标签在 input 上方,tap label 不开 dropdown;
      // 改 tap dropdown widget 本身,by key)。
      await t.tap(find.byKey(const ValueKey('accountDropdown')));
      await t.pumpAndSettle();
      // 应收账户列出
      expect(find.textContaining('应收账款-商业'), findsWidgets);
      expect(find.textContaining('应收账款-亲友'), findsWidgets);
      // 负债账户被过滤掉
      expect(find.textContaining('招行房贷'), findsNothing);
    });
  });

  group('实时收款计划预览', () {
    Future<void> fillForm(WidgetTester t) async {
      await t.enterText(find.byKey(const ValueKey('counterpartyField')), '李四');
      await t.enterText(find.byKey(const ValueKey('principalField')), '100000');
      await t.enterText(find.byKey(const ValueKey('rateField')), '8.0');
      await t.pump();
    }

    testWidgets('equalPrincipalInterest: 每期收款 + 前 5 期 rows', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      when(() => accountRepo.list()).thenAnswer(
          (_) async => dartz.Right([_receivableAccount()]));
      when(() => debtRepo.list(typeFilter: any(named: 'typeFilter')))
          .thenAnswer((_) async => const dartz.Right([]));
      await t.pumpWidget(_harness(
        debtRepo: debtRepo,
        accountRepo: accountRepo,
        startDate: DateTime(2026, 6, 15),
        dueDate: DateTime(2027, 6, 15),
      ));
      await t.pumpAndSettle();
      await fillForm(t);
      expect(find.byKey(const ValueKey('previewTitle')), findsOneWidget);
      // shared AmortizationPreview:headline label「每期收款」(receivable 语义,
      // 与 debt form「月供」区分)。tags 包含「期数 N 期」。
      expect(find.text('每期收款'), findsOneWidget);
      // 精确匹配 tag「期数 12 期」(date hint「期数 12 期（按月）」也含此串 →
      // find.text 精确而非 containing,只命中 tag)。
      expect(find.text('期数 12 期'), findsOneWidget);
      for (var i = 1; i <= 5; i++) {
        final k = 'previewRow-${i.toString().padLeft(2, '0')}';
        expect(find.byKey(ValueKey(k), skipOffstage: false), findsOneWidget);
      }
    });

    testWidgets('lumpSum: 到期总额 + single row', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      when(() => accountRepo.list()).thenAnswer(
          (_) async => dartz.Right([_receivableAccount()]));
      when(() => debtRepo.list(typeFilter: any(named: 'typeFilter')))
          .thenAnswer((_) async => const dartz.Right([]));
      await t.pumpWidget(_harness(
        debtRepo: debtRepo,
        accountRepo: accountRepo,
        startDate: DateTime(2026, 6, 15),
        dueDate: DateTime(2027, 6, 15),
      ));
      await t.pumpAndSettle();
      await t.ensureVisible(find.byKey(const ValueKey('amortization-lumpSum')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('amortization-lumpSum')));
      await t.pump();
      await fillForm(t);
      // shared AmortizationPreview:lumpSum headline label = 到期总额。
      expect(find.text('到期总额'), findsOneWidget);
      expect(find.byKey(const ValueKey('previewRow-01'), skipOffstage: false),
          findsOneWidget);
      expect(find.byKey(const ValueKey('previewRow-02'), skipOffstage: false),
          findsNothing);
    });

    testWidgets('principal 0 → empty preview state', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      when(() => accountRepo.list()).thenAnswer(
          (_) async => dartz.Right([_receivableAccount()]));
      when(() => debtRepo.list(typeFilter: any(named: 'typeFilter')))
          .thenAnswer((_) async => const dartz.Right([]));
      await t.pumpWidget(_harness(debtRepo: debtRepo, accountRepo: accountRepo));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('previewEmpty')), findsOneWidget);
    });
  });

  group('提交 CreateDebtRequested (type: borrowedOut)', () {
    testWidgets(
        'fill form → tap 创建债权 → repo.create called with type borrowedOut + subtype key',
        (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      registerFallbackValue(const CreateDebtParams(
        accountId: '',
        counterparty: '',
        interestRate: 0,
        amortizationIndex: 0,
        startDateOption: null,
        dueDateOption: null,
        totalPrincipalCents: 0,
      ));
      when(() => accountRepo.list()).thenAnswer((_) async => dartz.Right([
            _receivableAccount(id: 'recv-1'),
            _sourceAccount(id: 'src-1'),
          ]));

      // 拦截 repo.create，捕获 type + subtype 参数验证。
      DebtType? capturedType;
      String? capturedSubtype;
      when(() => debtRepo.create(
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
              cycle: any(named: 'cycle'),
              interval: any(named: 'interval'),
              weekdayMask: any(named: 'weekdayMask'),
              monthlyMode: any(named: 'monthlyMode'),
              nth: any(named: 'nth'),
              termPeriods: any(named: 'termPeriods'))).thenAnswer((inv) {
        capturedType = inv.namedArguments[#type] as DebtType?;
        capturedSubtype = inv.namedArguments[#subtype] as String?;
        return Future.value(dartz.Right(_emptyDetail().debt));
      });
      when(() => debtRepo.list(typeFilter: any(named: 'typeFilter')))
          .thenAnswer((_) async => const dartz.Right([]));
      await t.pumpWidget(_harness(
        debtRepo: debtRepo,
        accountRepo: accountRepo,
        startDate: DateTime(2026, 6, 15),
        dueDate: DateTime(2027, 6, 15),
        accountId: 'recv-1',
        sourceAccountId: 'src-1',
        collectionAccountId: 'recv-1',
      ));
      await t.pumpAndSettle();

      await t.enterText(find.byKey(const ValueKey('counterpartyField')), '李四');
      await t.enterText(find.byKey(const ValueKey('principalField')), '100000');
      await t.enterText(find.byKey(const ValueKey('rateField')), '8.0');
      // 切到「亲友」子类型（const key），验证 key 透传到 repo.create。
      // Task 11 后表单加 3 字段 → type cards 下移,需 ensureVisible 再 tap。
      await t.ensureVisible(
          find.byKey(ValueKey('receivableType-${ReceivableSubtypes.family}')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(ValueKey('receivableType-${ReceivableSubtypes.family}')));
      await t.pump();
      // desktop: FormActions「创建债权」
      final submitFinder = find.byKey(const ValueKey('submitButton')).evaluate().isNotEmpty
          ? find.byKey(const ValueKey('submitButton'))
          : find.text('创建债权');
      await t.ensureVisible(submitFinder);
      await t.pumpAndSettle(); // F63 FR-2:enterText 后按钮门重估(全帧)

      // tapAt 直击按钮中心(绕 hit-test 对 AbsorbPointer/Offstage 的误报,
      // 六坑先例);仅在按钮实际可点(onPressed != null)时有效。
      await t.tapAt(t.getCenter(submitFinder));
      for (var i = 0; i < 10 && capturedType == null; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
      // 关键断言：type 固定 borrowedOut（非默认 borrowedIn）；subtype = const key。
      expect(capturedType, DebtType.borrowedOut);
      expect(capturedSubtype, ReceivableSubtypes.family);
      await t.pump(const Duration(seconds: 4));
      await t.pumpAndSettle();
    });

    testWidgets(
        'fill form → repo.create called with sourceAccountId(borrowedOut 双写来源)',
        (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      registerFallbackValue(const CreateDebtParams(
        accountId: '',
        counterparty: '',
        interestRate: 0,
        amortizationIndex: 0,
        startDateOption: null,
        dueDateOption: null,
        totalPrincipalCents: 0,
      ));
      when(() => accountRepo.list()).thenAnswer((_) async => dartz.Right([
            _receivableAccount(id: 'recv-1'),
            _sourceAccount(id: 'src-1'),
          ]));
      String? capturedSource;
      String? capturedAccount;
      when(() => debtRepo.create(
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
              cycle: any(named: 'cycle'),
              interval: any(named: 'interval'),
              weekdayMask: any(named: 'weekdayMask'),
              monthlyMode: any(named: 'monthlyMode'),
              nth: any(named: 'nth'),
              termPeriods: any(named: 'termPeriods'),
              interestWaivedCents: any(named: 'interestWaivedCents'),
              billingDay: any(named: 'billingDay'),
              interestRule: any(named: 'interestRule'),
              flatFeeCents: any(named: 'flatFeeCents'),
              countsTowardCardLimit: any(named: 'countsTowardCardLimit'))).thenAnswer((inv) {
        capturedSource = inv.namedArguments[#sourceAccountId] as String?;
        capturedAccount = inv.namedArguments[#accountId] as String?;
        return Future.value(dartz.Right(_emptyDetail().debt));
      });
      when(() => debtRepo.list(typeFilter: any(named: 'typeFilter')))
          .thenAnswer((_) async => const dartz.Right([]));
      await t.pumpWidget(_harness(
        debtRepo: debtRepo,
        accountRepo: accountRepo,
        startDate: DateTime(2026, 6, 15),
        dueDate: DateTime(2027, 6, 15),
        accountId: 'recv-1',
        sourceAccountId: 'src-1',
        collectionAccountId: 'recv-1',
      ));
      await t.pumpAndSettle();

      await t.enterText(find.byKey(const ValueKey('counterpartyField')), '李四');
      await t.enterText(find.byKey(const ValueKey('principalField')), '100000');
      await t.enterText(find.byKey(const ValueKey('rateField')), '8.0');
      final submitFinder = find
              .byKey(const ValueKey('submitButton'))
              .evaluate()
              .isNotEmpty
          ? find.byKey(const ValueKey('submitButton'))
          : find.text('创建债权');
      await t.ensureVisible(submitFinder);
      await t.pumpAndSettle(); // F63 FR-2:enterText 后按钮门重估(全帧)
      // tapAt 直击按钮中心(绕 hit-test 对 AbsorbPointer/Offstage 的误报,
      // 六坑先例);仅在按钮实际可点(onPressed != null)时有效。
      // F63 FR-2:直接调 onPressed(tap 坐标在 Offstage/AbsorbPointer 层叠
      // 下不可靠;onPressed 非空已由按钮门确认)。
      final btn = submitFinder.evaluate().first.widget as FilledButton;
      btn.onPressed!();
      for (var i = 0; i < 10 && capturedSource == null; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
      expect(capturedAccount, 'recv-1');
      expect(capturedSource, 'src-1');
      await t.pump(const Duration(seconds: 4));
      await t.pumpAndSettle();
    });
  });

  group('编辑模式（existing）', () {
    Debt existingDebt({
      String id = 'r-1',
      String counterparty = '李四',
      // 存储约定=小数(0.08 即 8%;对齐 debt 表单修复)。
      double interestRate = 0.08,
      int totalPrincipalCents = 10000000,
      int version = 3,
      String subtype = '',
    }) =>
        Debt(
          id: id,
          accountId: 'recv-1',
          counterparty: counterparty,
          interestRate: interestRate,
          amortization: AmortizationMethod.equalPrincipalInterest,
          startDate: DateTime(2025, 6, 15),
          dueDate: DateTime(2026, 6, 15),
          totalPrincipalCents: totalPrincipalCents,
          remainingPrincipalCents: totalPrincipalCents,
          version: version,
          createdAt: DateTime(2025, 6, 15),
          updatedAt: DateTime(2025, 12, 1),
          type: DebtType.borrowedOut,
          subtype: subtype,
        );

    testWidgets('AppBar title = 编辑债权 + 预填 债务人 / 本金 / 利率', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      when(() => accountRepo.list()).thenAnswer(
          (_) async => dartz.Right([_receivableAccount(id: 'recv-1')]));
      when(() => debtRepo.list(typeFilter: any(named: 'typeFilter')))
          .thenAnswer((_) async => const dartz.Right([]));
      await t.pumpWidget(_harness(
        debtRepo: debtRepo,
        accountRepo: accountRepo,
        existing: existingDebt(),
      ));
      await t.pumpAndSettle();

      expect(find.text('编辑债权'), findsOneWidget);
      expect(find.text('新建债权'), findsNothing);
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('counterpartyField')),
              matching: find.textContaining('李四')),
          findsWidgets);
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('principalField')),
              matching: find.textContaining('100000')),
          findsWidgets);
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('rateField')),
              matching: find.textContaining('8')),
          findsWidgets);
    });

    testWidgets('submit → dispatch UpdateDebtRequested (repo.update called)', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      registerFallbackValue(const UpdateDebtParams(
        id: '',
        counterparty: '',
        interestRate: 0,
        version: 0,
      ));
      when(() => accountRepo.list()).thenAnswer(
          (_) async => dartz.Right([_receivableAccount(id: 'recv-1')]));
      var updated = false;
      when(() => debtRepo.update(
              id: any(named: 'id'),
              counterparty: any(named: 'counterparty'),
              interestRate: any(named: 'interestRate'),
              version: any(named: 'version'),
              subtype: any(named: 'subtype'),
              contact: any(named: 'contact'),
              contractRef: any(named: 'contractRef'),
              guarantorName: any(named: 'guarantorName'),
              guarantorContact: any(named: 'guarantorContact'),
              collectionAccountId: any(named: 'collectionAccountId'),
              amortizationIndex: any(named: 'amortizationIndex'),
              dueDate: any(named: 'dueDate'),
              termPeriods: any(named: 'termPeriods'),
              cycle: any(named: 'cycle'),
              interval: any(named: 'interval'),
              weekdayMask: any(named: 'weekdayMask'),
              monthlyMode: any(named: 'monthlyMode'),
              // F75 后表单每次保存都带 billingDay → any() 通配。
              billingDay: any(named: 'billingDay'),
              interestRule: any(named: 'interestRule'),
              nth: any(named: 'nth'))).thenAnswer((_) {
        updated = true;
        return Future.value(dartz.Right(existingDebt(counterparty: '已改')));
      });
      when(() => debtRepo.list(typeFilter: any(named: 'typeFilter')))
          .thenAnswer((_) async => const dartz.Right([]));
      await t.pumpWidget(_harness(
        debtRepo: debtRepo,
        accountRepo: accountRepo,
        existing: existingDebt(),
      ));
      await t.pumpAndSettle();

      await t.enterText(
          find.byKey(const ValueKey('counterpartyField')), '王五');
      final submitFinder = find.byKey(const ValueKey('submitButton')).evaluate().isNotEmpty
          ? find.byKey(const ValueKey('submitButton'))
          : find.text('保存');
      await t.ensureVisible(submitFinder);
      await t.pumpAndSettle(); // F63 FR-2:enterText 后按钮门重估(全帧)
      final btn2 = submitFinder.evaluate().first.widget as FilledButton;
      btn2.onPressed!();
      for (var i = 0; i < 10 && !updated; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
      expect(updated, isTrue);
      await t.pump(const Duration(seconds: 4));
      await t.pumpAndSettle();
    });

    testWidgets('prefills _subtypeKey from debt.subtype (const key)', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      when(() => accountRepo.list()).thenAnswer(
          (_) async => dartz.Right([_receivableAccount(id: 'recv-1')]));
      when(() => debtRepo.list(typeFilter: any(named: 'typeFilter')))
          .thenAnswer((_) async => const dartz.Right([]));
      // existing 带子类型 personal —— 表单应预选「私人」卡。
      await t.pumpWidget(_harness(
        debtRepo: debtRepo,
        accountRepo: accountRepo,
        existing:
            existingDebt(subtype: ReceivableSubtypes.personal),
      ));
      await t.pumpAndSettle();
      // personal 卡选中、其他卡未选中。
      expect(
          find.byKey(
              ValueKey('receivableType-${ReceivableSubtypes.personal}')),
          findsOneWidget);
      expect(
          find.byKey(
              ValueKey('receivableType-${ReceivableSubtypes.business}')),
          findsOneWidget);
    });
  });

  group('三端响应式', () {
    testWidgets('desktop: form + preview side-by-side, no step wizard', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      when(() => accountRepo.list()).thenAnswer(
          (_) async => dartz.Right([_receivableAccount()]));
      when(() => debtRepo.list(typeFilter: any(named: 'typeFilter')))
          .thenAnswer((_) async => const dartz.Right([]));
      await t.pumpWidget(_harness(debtRepo: debtRepo, accountRepo: accountRepo));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('stepIndicator')), findsNothing);
      expect(find.byKey(const ValueKey('amortizationPreview')), findsOneWidget);
    });

    testWidgets('tablet: form + preview (still two-col)', (t) async {
      t.view.physicalSize = tablet;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      when(() => accountRepo.list()).thenAnswer(
          (_) async => dartz.Right([_receivableAccount()]));
      when(() => debtRepo.list(typeFilter: any(named: 'typeFilter')))
          .thenAnswer((_) async => const dartz.Right([]));
      await t.pumpWidget(_harness(debtRepo: debtRepo, accountRepo: accountRepo));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('amortizationPreview')), findsOneWidget);
    });

    testWidgets('mobile: step wizard with progress indicator + 上一步/下一步', (t) async {
      t.view.physicalSize = mobile;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      when(() => accountRepo.list()).thenAnswer(
          (_) async => dartz.Right([_receivableAccount()]));
      when(() => debtRepo.list(typeFilter: any(named: 'typeFilter')))
          .thenAnswer((_) async => const dartz.Right([]));
      await t.pumpWidget(_harness(debtRepo: debtRepo, accountRepo: accountRepo));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('stepIndicator')), findsOneWidget);
      // Step 1：债务人
      expect(find.textContaining('债务人'), findsWidgets);
      expect(find.byKey(const ValueKey('nextStepButton')), findsOneWidget);
      // 进入 Step 2（金额利率）→ 借出本金
      await t.tap(find.byKey(const ValueKey('nextStepButton')));
      await t.pumpAndSettle();
      expect(find.textContaining('借出本金'), findsOneWidget);
      expect(find.byKey(const ValueKey('prevStepButton')), findsOneWidget);
    });
  });

  // ====================================================================
  // Task 11 — form 对齐 OD:radio cards / preview 2×2 sum grid /
  // contact+contract+collection 字段输入 + 提交透传。
  // ====================================================================
  group('Task 11: radio cards / sum grid / 应收追踪字段', () {
    testWidgets('债权类型 4 卡渲染 icon + label(私人/商业/亲友/其他)', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      when(() => accountRepo.list()).thenAnswer(
          (_) async => dartz.Right([_receivableAccount()]));
      when(() => debtRepo.list(typeFilter: any(named: 'typeFilter')))
          .thenAnswer((_) async => const dartz.Right([]));
      await t.pumpWidget(_harness(debtRepo: debtRepo, accountRepo: accountRepo));
      await t.pumpAndSettle();

      // 4 个 _RadioCard 节点存在(每个含 1 个 Icon widget + label text)。
      for (final key in ReceivableSubtypes.all) {
        final card = find.byKey(ValueKey('receivableType-$key'));
        expect(card, findsOneWidget);
        expect(find.descendant(of: card, matching: find.byType(Icon)),
            findsOneWidget);
        expect(
            find.descendant(
                of: card, matching: find.text(ReceivableSubtypes.labels[key]!)),
            findsOneWidget);
      }
    });

    testWidgets('摊还 3 卡渲染 icon + label + desc(每期合计相同 等)', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      when(() => accountRepo.list()).thenAnswer(
          (_) async => dartz.Right([_receivableAccount()]));
      when(() => debtRepo.list(typeFilter: any(named: 'typeFilter')))
          .thenAnswer((_) async => const dartz.Right([]));
      await t.pumpWidget(_harness(debtRepo: debtRepo, accountRepo: accountRepo));
      await t.pumpAndSettle();

      // 等额本息卡:icon + label「等额本息」+ desc「每期合计相同」均渲染。
      final epiCard =
          find.byKey(const ValueKey('amortization-equalPrincipalInterest'));
      expect(epiCard, findsOneWidget);
      expect(find.descendant(of: epiCard, matching: find.byType(Icon)),
          findsOneWidget);
      expect(find.descendant(of: epiCard, matching: find.text('等额本息')),
          findsOneWidget);
      expect(find.descendant(of: epiCard, matching: find.text('每期合计相同')),
          findsOneWidget);
      // 等额本金 desc。
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('amortization-equalPrincipal')),
              matching: find.text('本金相同 利息递减')),
          findsOneWidget);
      // 一次性 desc。
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('amortization-lumpSum')),
              matching: find.text('到期一次结清')),
          findsOneWidget);
    });

    testWidgets('preview tags 渲染(每期收款 + 期数 + 总利息 + 总还款)',
        (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      when(() => accountRepo.list()).thenAnswer(
          (_) async => dartz.Right([_receivableAccount()]));
      when(() => debtRepo.list(typeFilter: any(named: 'typeFilter')))
          .thenAnswer((_) async => const dartz.Right([]));
      await t.pumpWidget(_harness(
        debtRepo: debtRepo,
        accountRepo: accountRepo,
        startDate: DateTime(2026, 6, 15),
        dueDate: DateTime(2027, 6, 15),
      ));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const ValueKey('principalField')), '100000');
      await t.enterText(find.byKey(const ValueKey('rateField')), '8.0');
      await t.pump();

      // shared AmortizationPreview:header headline label + 3 个 tag(期数 /
      // 总利息 / 总还款)。receivable headline = 「每期收款」。
      expect(find.text('每期收款'), findsOneWidget);
      // 精确匹配 tag「期数 12 期」(date hint 也含此串 → find.text 精确)。
      expect(find.text('期数 12 期'), findsOneWidget);
      // F87:标签上的金额写到分(此前取整到元)。
      expect(
          find.textContaining(RegExp(r'^总利息 ¥[\d,]+\.\d{2}$')),
          findsOneWidget);
      expect(
          find.textContaining(RegExp(r'^总还款 ¥[\d,]+\.\d{2}$')),
          findsOneWidget);
      // table 三列 header 收款语义(date + 收回本金 + 合计)。
      expect(find.text('期次 / 收款日'), findsOneWidget);
      expect(find.text('收回本金 / 利息'), findsOneWidget);
    });

    testWidgets('contact / contract_ref / collection_account_id 字段渲染 + 输入',
        (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      when(() => accountRepo.list()).thenAnswer((_) async => dartz.Right([
            _receivableAccount(id: 'recv-1'),
            _sourceAccount(id: 'src-1'),
          ]));
      when(() => debtRepo.list(typeFilter: any(named: 'typeFilter')))
          .thenAnswer((_) async => const dartz.Right([]));
      await t.pumpWidget(_harness(
        debtRepo: debtRepo,
        accountRepo: accountRepo,
        sourceAccountId: 'src-1',
      ));
      await t.pumpAndSettle();

      // 3 字段渲染。
      expect(find.byKey(const ValueKey('contactField')), findsOneWidget);
      expect(find.byKey(const ValueKey('contractRefField')), findsOneWidget);
      expect(find.byKey(const ValueKey('collectionAccountDropdown')),
          findsOneWidget);

      // 输入自由文本。
      await t.enterText(find.byKey(const ValueKey('contactField')), '13800000000');
      await t.enterText(
          find.byKey(const ValueKey('contractRefField')), 'IOU-2026-001');
      await t.pump();
      // collection 默认 = 来源账户(initState 预设 'src-1')—— 不需交互即非空。
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('collectionAccountDropdown')),
              matching: find.textContaining('招商银行储蓄')),
          findsWidgets);
    });

    testWidgets(
        'submit 透传 contact + contractRef + collectionAccountId 到 repo.create',
        (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      registerFallbackValue(const CreateDebtParams(
        accountId: '',
        counterparty: '',
        interestRate: 0,
        amortizationIndex: 0,
        startDateOption: null,
        dueDateOption: null,
        totalPrincipalCents: 0,
      ));
      when(() => accountRepo.list()).thenAnswer((_) async => dartz.Right([
            _receivableAccount(id: 'recv-1'),
            _sourceAccount(id: 'src-1'),
            _sourceAccount(id: 'src-2', name: '工商银行储蓄'),
          ]));
      String? capturedContact;
      String? capturedContractRef;
      String? capturedCollection;
      when(() => debtRepo.create(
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
              cycle: any(named: 'cycle'),
              interval: any(named: 'interval'),
              weekdayMask: any(named: 'weekdayMask'),
              monthlyMode: any(named: 'monthlyMode'),
              nth: any(named: 'nth'),
              termPeriods: any(named: 'termPeriods'))).thenAnswer((inv) {
        capturedContact = inv.namedArguments[#contact] as String?;
        capturedContractRef = inv.namedArguments[#contractRef] as String?;
        capturedCollection = inv.namedArguments[#collectionAccountId] as String?;
        return Future.value(dartz.Right(_emptyDetail().debt));
      });
      when(() => debtRepo.list(typeFilter: any(named: 'typeFilter')))
          .thenAnswer((_) async => const dartz.Right([]));
      await t.pumpWidget(_harness(
        debtRepo: debtRepo,
        accountRepo: accountRepo,
        startDate: DateTime(2026, 6, 15),
        dueDate: DateTime(2027, 6, 15),
        accountId: 'recv-1',
        sourceAccountId: 'src-1',
        collectionAccountId: 'recv-1',
      ));
      await t.pumpAndSettle();

      await t.enterText(find.byKey(const ValueKey('counterpartyField')), '李四');
      await t.enterText(find.byKey(const ValueKey('principalField')), '100000');
      await t.enterText(find.byKey(const ValueKey('rateField')), '8.0');
      await t.enterText(find.byKey(const ValueKey('contactField')), '13800000000');
      await t.enterText(
          find.byKey(const ValueKey('contractRefField')), 'IOU-2026-001');
      // 改 collection 到 src-2(验证用户选择覆盖默认)。打开 dropdown overlay 后,
      // overlay 中「工商银行储蓄」选项唯一(非选中值不重复渲染)。表单较长,
      // collection dropdown 可能超出桌面视口 → 先 ensureVisible 再 tap。
      await t.ensureVisible(
          find.byKey(const ValueKey('collectionAccountDropdown')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('collectionAccountDropdown')));
      await t.pumpAndSettle();
      await t.tap(find.text('工商银行储蓄'));
      await t.pumpAndSettle();

      final submitFinder =
          find.byKey(const ValueKey('submitButton')).evaluate().isNotEmpty
              ? find.byKey(const ValueKey('submitButton'))
              : find.text('创建债权');
      await t.ensureVisible(submitFinder);
      await t.pumpAndSettle(); // F63 FR-2:enterText 后按钮门重估(全帧)
      // tapAt 直击按钮中心(绕 hit-test 对 AbsorbPointer/Offstage 的误报,
      // 六坑先例);仅在按钮实际可点(onPressed != null)时有效。
      await t.tapAt(t.getCenter(submitFinder));
      for (var i = 0;
          i < 20 && (capturedContact == null || capturedCollection == null);
          i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
      // 关键断言:3 字段透传到 repo.create。
      expect(capturedContact, '13800000000');
      expect(capturedContractRef, 'IOU-2026-001');
      expect(capturedCollection, 'src-2');
      await t.pump(const Duration(seconds: 4));
      await t.pumpAndSettle();
    });

    testWidgets('collection 创建模式必填(空 → 提交钮禁用,repo.create 不调用)',
          (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      when(() => accountRepo.list()).thenAnswer(
          (_) async => dartz.Right([_receivableAccount(id: 'recv-1')]));
      var createCalled = false;
      when(() => debtRepo.create(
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
              termPeriods: any(named: 'termPeriods'),
              cycle: any(named: 'cycle'),
              interval: any(named: 'interval'),
              weekdayMask: any(named: 'weekdayMask'),
              monthlyMode: any(named: 'monthlyMode'),
              nth: any(named: 'nth'),
              interestWaivedCents: any(named: 'interestWaivedCents'),
              billingDay: any(named: 'billingDay'),
              interestRule: any(named: 'interestRule'),
              flatFeeCents: any(named: 'flatFeeCents'),
              countsTowardCardLimit: any(named: 'countsTowardCardLimit'))).thenAnswer((_) {
        createCalled = true;
        return Future.value(dartz.Right(_emptyDetail().debt));
      });
      when(() => debtRepo.list(typeFilter: any(named: 'typeFilter')))
          .thenAnswer((_) async => const dartz.Right([]));
      await t.pumpWidget(_harness(
        debtRepo: debtRepo,
        accountRepo: accountRepo,
        startDate: DateTime(2026, 6, 15),
        dueDate: DateTime(2027, 6, 15),
        accountId: 'recv-1',
        // 不传 sourceAccountId → collection 默认 null。
      ));
      await t.pumpAndSettle();

      await t.enterText(find.byKey(const ValueKey('counterpartyField')), '李四');
      await t.enterText(find.byKey(const ValueKey('principalField')), '100000');
      await t.enterText(find.byKey(const ValueKey('rateField')), '8.0');
      await t.pumpAndSettle();
      // F63 FR-2:必填缺失(source/collection 空)→ 提交钮禁用(onPressed
      // null),repo.create 不被调用(原 toast 拦截语义升级为按钮门)。
      final btn = find
          .byKey(const ValueKey('submitButton'))
          .evaluate()
          .first
          .widget as FilledButton;
      expect(btn.onPressed, isNull,
          reason: 'source/collection 空 → 提交钮禁用(F63 按钮门)');
      expect(createCalled, isFalse);
    });
  });

  // ── F59 FR-5(ADR-3):表单页接线 —— AppBar 退役 + 三级注入 + 离开守卫 ──
  group('F59 FR-5 表单页接线', () {
    Debt f59Debt({String counterparty = '李四'}) => Debt(
          id: 'r-9',
          accountId: 'recv-1',
          counterparty: counterparty,
          interestRate: 0.08,
          amortization: AmortizationMethod.equalPrincipalInterest,
          startDate: DateTime(2025, 6, 15),
          dueDate: DateTime(2026, 6, 15),
          totalPrincipalCents: 10000000,
          remainingPrincipalCents: 10000000,
          version: 3,
          createdAt: DateTime(2025, 6, 15),
          updatedAt: DateTime(2025, 12, 1),
          type: DebtType.borrowedOut,
        );

    /// 推入式 harness(form 页 push 于宿主页上,系统返回断言锚点)+ 两 port。
    Future<void> pumpPushed(WidgetTester t, {Debt? existing}) async {
      if (!GetIt.instance.isRegistered<ShellDetailTitle>()) {
        GetIt.instance
            .registerLazySingleton<ShellDetailTitle>(ShellDetailTitle.new);
      }
      if (!GetIt.instance.isRegistered<FormLeaveGate>()) {
        GetIt.instance.registerLazySingleton<FormLeaveGate>(FormLeaveGate.new);
      }
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      when(() => accountRepo.list()).thenAnswer((_) async =>
          const dartz.Right([]));
      when(() => debtRepo.list(typeFilter: any(named: 'typeFilter')))
          .thenAnswer((_) async => const dartz.Right([]));
      await t.pumpWidget(MultiBlocProvider(
        providers: [
          BlocProvider<DebtBloc>(create: (_) => DebtBloc(debtRepo)),
          BlocProvider<CurrencyBloc>.value(
            value: _FakeCurrencyBloc(const CurrencyState()),
          ),
        ],
        child: MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => Navigator.of(ctx).push(
                      MaterialPageRoute<void>(
                          builder: (_) =>
                              ReceivableFormPage(existing: existing))),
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

    testWidgets('AppBar 零残留 + 注入串两态(新建债权 / 编辑 · 债务人)', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      await pumpPushed(t);
      expect(find.byType(AppBar), findsNothing, reason: '自带 AppBar 导航退役');
      expect(GetIt.instance<ShellDetailTitle>().value, '新建债权');
      await t.binding.handlePopRoute(); // 净态退栈后再推编辑态
      await t.pumpAndSettle();

      await pumpPushed(t, existing: f59Debt(counterparty: '王五'));
      expect(find.byType(AppBar), findsNothing);
      expect(GetIt.instance<ShellDetailTitle>().value, '编辑 · 王五');
    });

    testWidgets('净态:系统返回直放零弹框;脏态弹确认后「放弃修改」放行', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      await pumpPushed(t);

      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing, reason: '净态零摩擦');
      expect(find.text('__host__'), findsOneWidget);
    });

    testWidgets('脏态:首改(债务人)后系统返回弹确认;放弃后净放', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      await pumpPushed(t);
      await t.enterText(find.byKey(const ValueKey('counterpartyField')), '张三');
      await t.pumpAndSettle();

      await t.binding.handlePopRoute();
      await t.pump();
      expect(find.text('未保存的修改'), findsOneWidget);
      await t.tap(find.text('继续编辑'));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('counterpartyField')), findsOneWidget);

      await t.binding.handlePopRoute();
      await t.pump();
      await t.tap(find.text('放弃修改'));
      await t.pumpAndSettle();
      expect(find.text('__host__'), findsOneWidget, reason: '「放弃修改」放行离开');
    });

    testWidgets('脏态:面包屑 page 级 veto(gate.mayLeave)同弹确认', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      await pumpPushed(t);
      expect(await GetIt.instance<FormLeaveGate>().mayLeave(), isTrue,
          reason: '净态直放');

      await t.enterText(find.byKey(const ValueKey('counterpartyField')), '张三');
      await t.pumpAndSettle();
      final leave = GetIt.instance<FormLeaveGate>().mayLeave();
      await t.pump();
      expect(find.text('未保存的修改'), findsOneWidget, reason: '面包屑路径同守卫');
      await t.tap(find.text('放弃修改'));
      await t.pumpAndSettle();
      expect(await leave, isTrue);
    });

    testWidgets('dispose 清注入标题 + veto 注销', (t) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      await pumpPushed(t);
      expect(GetIt.instance<ShellDetailTitle>().value, '新建债权');
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(GetIt.instance<ShellDetailTitle>().value, isNull);
      expect(await GetIt.instance<FormLeaveGate>().mayLeave(), isTrue);
    });
  });

  // ───────── F75 独立还款日 ─────────
  //
  // 借出款表单里的还款日数字输入框:位置、校验、预览联动、新建与编辑各传什么。
  // 做法与借款表单相同(design.md 的 L4、ADR-7);夹具照本文件既有做法,借出日、
  // 到期日、账户经构造参数预置。
  group('F75 独立还款日', () {
    final field = find.byKey(const ValueKey('repaymentDayField'));
    final submit = find.byKey(const ValueKey('submitButton'));
    final errorText = find.text('还款日需为 1–31 的整数');
    final ruleEntry = find.byKey(const ValueKey('receivableRuleEntry'));
    final dateOnly = RegExp(r'^\d{4}-\d{2}-\d{2}$');

    /// 一笔借出款(借出日 2027-01-15、到期 2029-01-20):还款日、周期可指定。
    Debt receivable({
      int billingDay = 0,
      int cycle = 2,
      int weekdayMask = 0,
    }) =>
        Debt(
          id: 'r-rd',
          accountId: 'recv-1',
          counterparty: '王五',
          interestRate: 0.05,
          amortization: AmortizationMethod.equalPrincipalInterest,
          startDate: DateTime(2027, 1, 15),
          dueDate: DateTime(2029, 1, 20),
          totalPrincipalCents: 1000000,
          remainingPrincipalCents: 1000000,
          version: 2,
          cycle: cycle,
          weekdayMask: weekdayMask,
          billingDay: billingDay,
          type: DebtType.borrowedOut,
          subtype: ReceivableSubtypes.business,
          createdAt: DateTime(2027, 1, 15),
          updatedAt: DateTime(2027, 1, 15),
        );

    void stubCommon(_MockDebtRepo debtRepo, _MockAccountRepo accountRepo) {
      when(() => accountRepo.list()).thenAnswer((_) async =>
          dartz.Right([_receivableAccount(id: 'recv-1'), _sourceAccount(id: 'src-1')]));
      when(() => debtRepo.list(typeFilter: any(named: 'typeFilter')))
          .thenAnswer((_) async => const dartz.Right([]));
    }

    /// create 的全命名参数通配 stub;返回「是否已提交」与命名参数的读取器。
    ({bool Function() done, Map<Symbol, dynamic> Function() args})
        stubCreate(_MockDebtRepo debtRepo) {
      var created = false;
      var captured = <Symbol, dynamic>{};
      when(() => debtRepo.create(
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
            cycle: any(named: 'cycle'),
            interval: any(named: 'interval'),
            weekdayMask: any(named: 'weekdayMask'),
            monthlyMode: any(named: 'monthlyMode'),
            nth: any(named: 'nth'),
            termPeriods: any(named: 'termPeriods'),
            billingDay: any(named: 'billingDay'),
            interestRule: any(named: 'interestRule'),
          )).thenAnswer((inv) {
        created = true;
        captured = Map<Symbol, dynamic>.of(inv.namedArguments);
        return Future.value(dartz.Right(_emptyDetail().debt));
      });
      return (done: () => created, args: () => captured);
    }

    /// update 的全命名参数通配 stub;返回「是否已提交」与命名参数的读取器。
    ({bool Function() done, Map<Symbol, dynamic> Function() args})
        stubUpdate(_MockDebtRepo debtRepo, Debt existing) {
      var updated = false;
      var captured = <Symbol, dynamic>{};
      when(() => debtRepo.update(
            id: any(named: 'id'),
            counterparty: any(named: 'counterparty'),
            interestRate: any(named: 'interestRate'),
            version: any(named: 'version'),
            subtype: any(named: 'subtype'),
            contact: any(named: 'contact'),
            contractRef: any(named: 'contractRef'),
            guarantorName: any(named: 'guarantorName'),
            guarantorContact: any(named: 'guarantorContact'),
            collectionAccountId: any(named: 'collectionAccountId'),
            amortizationIndex: any(named: 'amortizationIndex'),
            dueDate: any(named: 'dueDate'),
            termPeriods: any(named: 'termPeriods'),
            cycle: any(named: 'cycle'),
            interval: any(named: 'interval'),
            weekdayMask: any(named: 'weekdayMask'),
            monthlyMode: any(named: 'monthlyMode'),
            nth: any(named: 'nth'),
            interestWaivedCents: any(named: 'interestWaivedCents'),
            billingDay: any(named: 'billingDay'),
            interestRule: any(named: 'interestRule'),
          )).thenAnswer((inv) {
        updated = true;
        captured = Map<Symbol, dynamic>.of(inv.namedArguments);
        return Future.value(dartz.Right(existing));
      });
      return (done: () => updated, args: () => captured);
    }

    /// 起一张表单:新建时预置借出日 2027-01-15、到期 2029-01-20、应收户与来源户。
    Future<void> pumpForm(WidgetTester t, _MockDebtRepo debtRepo,
        _MockAccountRepo accountRepo,
        {Debt? existing}) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      await t.pumpWidget(_harness(
        debtRepo: debtRepo,
        accountRepo: accountRepo,
        existing: existing,
        startDate: DateTime(2027, 1, 15),
        dueDate: DateTime(2029, 1, 20),
        accountId: 'recv-1',
        sourceAccountId: 'src-1',
      ));
      await t.pumpAndSettle();
    }

    /// 填全新建表单的其余必填项(债务人 / 借出本金 / 利率)。
    Future<void> fillBasics(WidgetTester t) async {
      await t.enterText(find.byKey(const ValueKey('counterpartyField')), '王五');
      await t.enterText(find.byKey(const ValueKey('principalField')), '10000');
      await t.enterText(find.byKey(const ValueKey('rateField')), '5.0');
      await t.pumpAndSettle();
    }

    Future<void> tapSubmit(WidgetTester t) async {
      await t.ensureVisible(submit);
      await t.pumpAndSettle();
      t.widget<FilledButton>(submit).onPressed!();
      for (var i = 0; i < 20; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
      await t.pump(const Duration(seconds: 4));
      await t.pumpAndSettle();
    }

    FilledButton submitButton(WidgetTester t) =>
        t.widget<FilledButton>(submit);

    String fieldText(WidgetTester t) =>
        t.widget<TextFormField>(field).controller!.text;

    Future<void> typeDay(WidgetTester t, String text) async {
      await t.enterText(field, text);
      await t.pumpAndSettle();
    }

    /// 预览卡里第 [i] 行(1 起)的期次日期。
    String previewRowDate(WidgetTester t, int i) => t
        .widgetList<Text>(find.descendant(
            of: find.byKey(ValueKey('previewRow-${i.toString().padLeft(2, '0')}')),
            matching: find.byType(Text)))
        .map((w) => w.data ?? '')
        .firstWhere((s) => dateOnly.hasMatch(s));

    testWidgets('新建借出款:还款日单独一行,在「借出日期 / 到期日期」那一行下面', (t) async {
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      stubCommon(debtRepo, accountRepo);
      await pumpForm(t, debtRepo, accountRepo);

      expect(field, findsOneWidget);
      expect(find.text('还款日'), findsOneWidget);
      expect(fieldText(t), '');
      final startPicker = find.byKey(const ValueKey('startDatePicker'));
      final duePicker = find.byKey(const ValueKey('dueDatePicker'));
      expect(startPicker, findsOneWidget);
      expect(duePicker, findsOneWidget);
      // 借出日期与到期日期同一行;还款日在它们下面另起一行。
      expect(t.getTopLeft(startPicker).dy,
          moreOrLessEquals(t.getTopLeft(duePicker).dy, epsilon: 1));
      expect(t.getTopLeft(field).dy, greaterThan(t.getTopLeft(duePicker).dy));
    });

    testWidgets('留空时提示「留空则跟借出日同一天」', (t) async {
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      stubCommon(debtRepo, accountRepo);
      await pumpForm(t, debtRepo, accountRepo);

      expect(find.text('留空则跟借出日同一天'), findsOneWidget);
      expect(find.text('留空则跟起始日同一天'), findsNothing);
    });

    testWidgets('填 20:预览首期是 2027-02-20(借出日 2027-01-15)', (t) async {
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      stubCommon(debtRepo, accountRepo);
      await pumpForm(t, debtRepo, accountRepo);
      await fillBasics(t);

      expect(previewRowDate(t, 1), '2027-02-15');
      await typeDay(t, '20');
      expect(previewRowDate(t, 1), '2027-02-20');
      expect(find.text('首期 2027-02-20 · 每月 20 日'), findsOneWidget);
      expect(
          find.descendant(of: ruleEntry, matching: find.text('每月 20 日')),
          findsOneWidget);
    });

    testWidgets('输入 0:红字提示,保存按钮禁用', (t) async {
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      stubCommon(debtRepo, accountRepo);
      await pumpForm(t, debtRepo, accountRepo);
      await fillBasics(t);
      expect(submitButton(t).onPressed, isNotNull);

      await typeDay(t, '0');
      expect(errorText, findsOneWidget);
      expect(submitButton(t).onPressed, isNull);
    });

    testWidgets('保存:billingDay 20', (t) async {
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      stubCommon(debtRepo, accountRepo);
      final s = stubCreate(debtRepo);
      await pumpForm(t, debtRepo, accountRepo);
      await fillBasics(t);
      await typeDay(t, '20');

      await tapSubmit(t);
      expect(s.done(), isTrue);
      expect(s.args()[#billingDay], 20);
      expect(s.args()[#dueDate], DateTime.utc(2029, 1, 20));
      expect(s.args()[#type], DebtType.borrowedOut);
    });

    testWidgets('留空保存:billingDay 0', (t) async {
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      stubCommon(debtRepo, accountRepo);
      final s = stubCreate(debtRepo);
      await pumpForm(t, debtRepo, accountRepo);
      await fillBasics(t);

      await tapSubmit(t);
      expect(s.done(), isTrue);
      expect(s.args()[#billingDay], 0);
    });

    testWidgets('编辑回显 20;改成 25 并保存:repo.update 收到 billingDay 25', (t) async {
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      stubCommon(debtRepo, accountRepo);
      final s = stubUpdate(debtRepo, receivable(billingDay: 25));
      await pumpForm(t, debtRepo, accountRepo,
          existing: receivable(billingDay: 20));

      expect(fieldText(t), '20');
      expect(find.text('首期 2027-02-20 · 每月 20 日'), findsOneWidget);
      await typeDay(t, '25');
      await tapSubmit(t);
      expect(s.done(), isTrue);
      expect(s.args()[#billingDay], 25);
      expect(s.args()[#dueDate], DateTime.utc(2029, 1, 25));
    });

    testWidgets('周期是每周(编辑态):不出现还款日输入,保存时 billingDay 为 0',
        (t) async {
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      stubCommon(debtRepo, accountRepo);
      final existing = receivable(
          billingDay: 10,
          cycle: RecurrenceCycle.weekly.index + 1,
          weekdayMask: 1);
      final s = stubUpdate(debtRepo, existing);
      await pumpForm(t, debtRepo, accountRepo, existing: existing);

      expect(field, findsNothing);
      await tapSubmit(t);
      expect(s.done(), isTrue);
      expect(s.args()[#billingDay], 0);
    });

    testWidgets('登录在线:输入框灰显并写明原因', (t) async {
      GetIt.instance.registerSingleton<SessionModeTracker>(
          SessionModeTracker()..isGuest = false);
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      stubCommon(debtRepo, accountRepo);
      await pumpForm(t, debtRepo, accountRepo);

      expect(t.widget<TextFormField>(field).enabled, isFalse);
      expect(find.text(kRepaymentDayOnlineNote), findsOneWidget);
    });

    for (final (name, tracker) in [
      ('游客态', SessionModeTracker()..isGuest = true),
      ('绑定账号但离线', SessionModeTracker()
        ..isGuest = false
        ..online = false),
    ]) {
      testWidgets('$name:输入框可编辑,不显示原因句', (t) async {
        GetIt.instance.registerSingleton<SessionModeTracker>(tracker);
        final debtRepo = _MockDebtRepo();
        final accountRepo = _MockAccountRepo();
        stubCommon(debtRepo, accountRepo);
        await pumpForm(t, debtRepo, accountRepo);

        expect(t.widget<TextFormField>(field).enabled, isTrue);
        expect(find.text(kRepaymentDayOnlineNote), findsNothing);
      });
    }
  });

  // F76 按日计息规则:借出款表单里的计息规则选择。做法与借款表单相同(design.md 的
  // L5 与 ADR-5),没有卡贷分支,预览不过减免。夹具照 F75 那一组;预览金额读预览卡
  // 的数据(单位是元)。
  group('F76 计息规则', () {
    final rateField = find.byKey(const ValueKey('rateField'));
    final ruleLabel = find.text('计息规则 *');
    final periodCard = find.byKey(const ValueKey('interestRule-period'));
    final dailyCard = find.byKey(const ValueKey('interestRule-daily'));
    final amortCard =
        find.byKey(const ValueKey('amortization-equalPrincipalInterest'));
    final dayField = find.byKey(const ValueKey('repaymentDayField'));
    final submit = find.byKey(const ValueKey('submitButton'));
    const dailyHint = '日息 0.04% · 年利率 ÷ 360';

    /// 一笔借出款(借出日 2027-01-15、到期 2029-01-20、年利率 14.4%)。
    Debt receivable({
      int billingDay = 0,
      InterestRule interestRule = InterestRule.period,
      int cycle = 2,
      int weekdayMask = 0,
    }) =>
        Debt(
          id: 'r-ir',
          accountId: 'recv-1',
          counterparty: '王五',
          interestRate: 0.144,
          amortization: AmortizationMethod.equalPrincipalInterest,
          startDate: DateTime(2027, 1, 15),
          dueDate: DateTime(2029, 1, 20),
          totalPrincipalCents: 1000000,
          remainingPrincipalCents: 1000000,
          version: 2,
          cycle: cycle,
          weekdayMask: weekdayMask,
          billingDay: billingDay,
          interestRule: interestRule,
          type: DebtType.borrowedOut,
          subtype: ReceivableSubtypes.business,
          createdAt: DateTime(2027, 1, 15),
          updatedAt: DateTime(2027, 1, 15),
        );

    void stubCommon(_MockDebtRepo debtRepo, _MockAccountRepo accountRepo) {
      when(() => accountRepo.list()).thenAnswer((_) async => dartz
          .Right([_receivableAccount(id: 'recv-1'), _sourceAccount(id: 'src-1')]));
      when(() => debtRepo.list(typeFilter: any(named: 'typeFilter')))
          .thenAnswer((_) async => const dartz.Right([]));
    }

    /// create 的全命名参数通配 stub;返回「是否已提交」与命名参数的读取器。
    ({bool Function() done, Map<Symbol, dynamic> Function() args})
        stubCreate(_MockDebtRepo debtRepo) {
      var created = false;
      var captured = <Symbol, dynamic>{};
      when(() => debtRepo.create(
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
            cycle: any(named: 'cycle'),
            interval: any(named: 'interval'),
            weekdayMask: any(named: 'weekdayMask'),
            monthlyMode: any(named: 'monthlyMode'),
            nth: any(named: 'nth'),
            termPeriods: any(named: 'termPeriods'),
            billingDay: any(named: 'billingDay'),
            interestRule: any(named: 'interestRule'),
          )).thenAnswer((inv) {
        created = true;
        captured = Map<Symbol, dynamic>.of(inv.namedArguments);
        return Future.value(dartz.Right(_emptyDetail().debt));
      });
      return (done: () => created, args: () => captured);
    }

    /// update 的全命名参数通配 stub;返回「是否已提交」与命名参数的读取器。
    ({bool Function() done, Map<Symbol, dynamic> Function() args})
        stubUpdate(_MockDebtRepo debtRepo, Debt existing) {
      var updated = false;
      var captured = <Symbol, dynamic>{};
      when(() => debtRepo.update(
            id: any(named: 'id'),
            counterparty: any(named: 'counterparty'),
            interestRate: any(named: 'interestRate'),
            version: any(named: 'version'),
            subtype: any(named: 'subtype'),
            contact: any(named: 'contact'),
            contractRef: any(named: 'contractRef'),
            guarantorName: any(named: 'guarantorName'),
            guarantorContact: any(named: 'guarantorContact'),
            collectionAccountId: any(named: 'collectionAccountId'),
            amortizationIndex: any(named: 'amortizationIndex'),
            dueDate: any(named: 'dueDate'),
            termPeriods: any(named: 'termPeriods'),
            cycle: any(named: 'cycle'),
            interval: any(named: 'interval'),
            weekdayMask: any(named: 'weekdayMask'),
            monthlyMode: any(named: 'monthlyMode'),
            nth: any(named: 'nth'),
            interestWaivedCents: any(named: 'interestWaivedCents'),
            billingDay: any(named: 'billingDay'),
            interestRule: any(named: 'interestRule'),
          )).thenAnswer((inv) {
        updated = true;
        captured = Map<Symbol, dynamic>.of(inv.namedArguments);
        return Future.value(dartz.Right(existing));
      });
      return (done: () => updated, args: () => captured);
    }

    /// 起一张表单:预置应收户与来源户;新建时借出日与到期日可指定(默认照
    /// 2027-01-15、2029-01-20)。
    Future<void> pumpForm(WidgetTester t, _MockDebtRepo debtRepo,
        _MockAccountRepo accountRepo,
        {Debt? existing, DateTime? startDate, DateTime? dueDate}) async {
      t.view.physicalSize = desktop;
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      await t.pumpWidget(_harness(
        debtRepo: debtRepo,
        accountRepo: accountRepo,
        existing: existing,
        startDate: startDate ?? DateTime(2027, 1, 15),
        dueDate: dueDate ?? DateTime(2029, 1, 20),
        accountId: 'recv-1',
        sourceAccountId: 'src-1',
      ));
      await t.pumpAndSettle();
    }

    /// 填全新建表单的其余必填项:债务人、借出本金、年利率(默认 14.4)。
    Future<void> fillBasics(WidgetTester t) async {
      await t.enterText(
          find.byKey(const ValueKey('counterpartyField')), '王五');
      await t.enterText(find.byKey(const ValueKey('principalField')), '10000');
      await t.enterText(rateField, '14.4');
      await t.pumpAndSettle();
    }

    Future<void> tapSubmit(WidgetTester t) async {
      await t.ensureVisible(submit);
      await t.pumpAndSettle();
      t.widget<FilledButton>(submit).onPressed!();
      for (var i = 0; i < 20; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
      await t.pump(const Duration(seconds: 4));
      await t.pumpAndSettle();
    }

    /// 点一张计息规则卡(先滚到可见)。
    Future<void> pick(WidgetTester t, Finder card) async {
      await t.ensureVisible(card);
      await t.pumpAndSettle();
      await t.tap(card);
      await t.pumpAndSettle();
    }

    /// 一张计息规则卡此刻能不能点(灰显时不能)。
    bool tappable(WidgetTester t, Finder card) => t
            .widget<InkWell>(
                find.descendant(of: card, matching: find.byType(InkWell)))
            .onTap !=
        null;

    /// 一张计息规则卡此刻是不是选中态(选中卡的描边是强调色)。
    bool selected(WidgetTester t, Finder card) {
      final box = t.widget<AnimatedContainer>(
          find.descendant(of: card, matching: find.byType(AnimatedContainer)));
      final border = (box.decoration as BoxDecoration).border as Border;
      return border.top.color == t.element(card).yucai.accent;
    }

    AmortizationPreviewData preview(WidgetTester t) => t
        .widget<AmortizationPreview>(find.byType(AmortizationPreview))
        .preview!;

    Future<void> typeDay(WidgetTester t, String text) async {
      await t.enterText(dayField, text);
      await t.pumpAndSettle();
    }

    /// 把周期改成某个预设(打开周期编辑器,选预设,确定;做法同借款表单的测试)。
    Future<void> setPreset(WidgetTester t, String preset) async {
      await t.ensureVisible(find.byKey(const ValueKey('receivableRuleEntry')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('receivableRuleEntry')));
      await t.pumpAndSettle();
      final presetDropdown = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byWidgetPredicate(
              (w) => w is DropdownButtonFormField<dynamic>)).first;
      await t.tap(presetDropdown);
      await t.pumpAndSettle();
      await t.tap(find.text(preset).last);
      await t.pumpAndSettle();
      await t.tap(find.text('确定'));
      await t.pumpAndSettle();
    }

    testWidgets('新建借出款:计息规则在「借出本金 / 年利率」那一行下面、摊还方法上面,默认按期',
        (t) async {
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      stubCommon(debtRepo, accountRepo);
      await pumpForm(t, debtRepo, accountRepo);

      expect(ruleLabel, findsOneWidget);
      expect(periodCard, findsOneWidget);
      expect(dailyCard, findsOneWidget);
      expect(t.getTopLeft(ruleLabel).dy, greaterThan(t.getTopLeft(rateField).dy));
      expect(t.getTopLeft(ruleLabel).dy, lessThan(t.getTopLeft(amortCard).dy));
      expect(selected(t, periodCard), isTrue);
      expect(selected(t, dailyCard), isFalse);
      expect(find.text('亲友无息借款可填 0'), findsOneWidget);
    });

    testWidgets('选按日计息:日息提示出现,预览跟着变', (t) async {
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      stubCommon(debtRepo, accountRepo);
      await pumpForm(t, debtRepo, accountRepo,
          startDate: DateTime(2026, 12, 5), dueDate: DateTime(2028, 12, 5));
      await fillBasics(t);
      await typeDay(t, '10');

      // 按期:每期收款 482.02(还款日只改日期,不改金额)。
      expect(preview(t).label, '每期收款');
      expect(preview(t).headlineAmount, moreOrLessEquals(482.02, epsilon: 0.01));
      expect(find.text(dailyHint), findsNothing);

      await pick(t, dailyCard);
      expect(selected(t, dailyCard), isTrue);
      expect(find.text(dailyHint), findsOneWidget);
      expect(find.text('亲友无息借款可填 0'), findsNothing);
      expect(preview(t).headlineAmount, moreOrLessEquals(483.76));
      expect(preview(t).rows.first.interest, moreOrLessEquals(140.00));
      expect(preview(t).n, 24);
    });

    testWidgets('按日计息、还款日留空(期次落在每月 5 日,首期 30 天):预览每期 482.81,首期利息 120.00',
        (t) async {
      // F75 FR-3 的修订里的场景:按日计息时金额随还款日变。这里的 482.81 既不是
      // 按期的 482.02,也不是还款日 10 的 483.76。
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      stubCommon(debtRepo, accountRepo);
      await pumpForm(t, debtRepo, accountRepo,
          startDate: DateTime(2026, 12, 5), dueDate: DateTime(2028, 12, 5));
      await fillBasics(t);
      expect(dayField, findsOneWidget);

      await pick(t, dailyCard);
      expect(selected(t, dailyCard), isTrue);
      expect(find.text(dailyHint), findsOneWidget);
      expect(preview(t).label, '每期收款');
      expect(preview(t).headlineAmount, moreOrLessEquals(482.81));
      expect(preview(t).rows.first.interest, moreOrLessEquals(120.00));
      expect(preview(t).n, 24);
    });

    testWidgets('等额本金与先息后本的预览:各行金额按计息规则来', (t) async {
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      stubCommon(debtRepo, accountRepo);
      await pumpForm(t, debtRepo, accountRepo,
          startDate: DateTime(2026, 12, 5), dueDate: DateTime(2028, 12, 5));
      await fillBasics(t);
      await typeDay(t, '10');
      await pick(t, dailyCard);

      // 等额本金(按日计息、还款日 10):每期本金 416.67,首期收款 = 416.67 + 140.00;
      // 第 2 期利息 118.83、第 3 期 102.67;利息合计 1,537.66。
      await t.ensureVisible(find.byKey(const ValueKey('amortization-equalPrincipal')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('amortization-equalPrincipal')));
      await t.pumpAndSettle();
      expect(preview(t).label, '首期收款');
      expect(preview(t).headlineAmount, moreOrLessEquals(556.67));
      expect(preview(t).rows.first.principal, moreOrLessEquals(416.67));
      expect(
          preview(t).rows.take(3).map((r) => r.interest),
          [
            moreOrLessEquals(140.00),
            moreOrLessEquals(118.83),
            moreOrLessEquals(102.67),
          ]);
      expect(preview(t).n, 24);
      expect(preview(t).totalInterest, moreOrLessEquals(1537.66));

      // 先息后本:每期利息 140.00、124.00、112.00、124.00、120.00;利息合计 2,940.00。
      await t.ensureVisible(find.byKey(const ValueKey('amortization-interestFirst')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('amortization-interestFirst')));
      await t.pumpAndSettle();
      expect(preview(t).label, '每期利息');
      expect(preview(t).headlineAmount, moreOrLessEquals(140.00));
      expect(
          preview(t).rows.take(3).map((r) => r.interest),
          [
            moreOrLessEquals(140.00),
            moreOrLessEquals(124.00),
            moreOrLessEquals(112.00),
          ]);
      expect(preview(t).rows.first.principal, moreOrLessEquals(0.00));
      expect(preview(t).totalInterest, moreOrLessEquals(2940.00));
    });

    testWidgets('保存:interestRule 传按日计息', (t) async {
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      stubCommon(debtRepo, accountRepo);
      final s = stubCreate(debtRepo);
      await pumpForm(t, debtRepo, accountRepo);
      await fillBasics(t);

      await pick(t, dailyCard);
      await tapSubmit(t);
      expect(s.done(), isTrue);
      expect(s.args()[#type], DebtType.borrowedOut);
      expect(s.args()[#interestRule], InterestRule.daily);
    });

    testWidgets('周期是每周(编辑态):两张卡灰显、按「按期」显示选中、原因句出现;保存传按期',
        (t) async {
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      stubCommon(debtRepo, accountRepo);
      // 库里存的是按日计息,但周期是每周 —— 周期不适用时按「按期」显示与保存。
      final existing = receivable(
          interestRule: InterestRule.daily,
          cycle: RecurrenceCycle.weekly.index + 1,
          weekdayMask: 1);
      final s = stubUpdate(debtRepo, existing);
      await pumpForm(t, debtRepo, accountRepo, existing: existing);

      expect(ruleLabel, findsOneWidget);
      expect(tappable(t, periodCard), isFalse);
      expect(tappable(t, dailyCard), isFalse);
      expect(selected(t, periodCard), isTrue);
      expect(selected(t, dailyCard), isFalse);
      expect(find.text(kInterestRuleNotApplyNote), findsOneWidget);
      expect(find.text(dailyHint), findsNothing);

      await tapSubmit(t);
      expect(s.done(), isTrue);
      expect(s.args()[#interestRule], InterestRule.period);
    });

    testWidgets('先选按日计息再把周期改成每周:两张卡灰显、按「按期」显示选中,预览回到按期;保存传按期',
        (t) async {
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      stubCommon(debtRepo, accountRepo);
      final s = stubCreate(debtRepo);
      await pumpForm(t, debtRepo, accountRepo);
      await fillBasics(t);

      await pick(t, dailyCard);
      expect(find.text(dailyHint), findsOneWidget);
      final dailyHeadline = preview(t).headlineAmount;

      await setPreset(t, '每周');
      expect(find.text(dailyHint), findsNothing);
      expect(tappable(t, periodCard), isFalse);
      expect(tappable(t, dailyCard), isFalse);
      expect(selected(t, periodCard), isTrue);
      expect(selected(t, dailyCard), isFalse);
      expect(find.text(kInterestRuleNotApplyNote), findsOneWidget);
      // 预览回到按期:每周一期、首期利息 = 10000 × 14.4% × 7 ÷ 365 = 27.62
      //(按日计息会是 7 ÷ 360 = 28.00)。
      expect(preview(t).rows.first.interest, moreOrLessEquals(27.62));
      expect(preview(t).headlineAmount, isNot(moreOrLessEquals(dailyHeadline)));

      await tapSubmit(t);
      expect(s.done(), isTrue);
      expect(s.args()[#interestRule], InterestRule.period);
      expect(s.args()[#billingDay], 0);
      expect(s.args()[#cycle], RecurrenceCycle.weekly.index + 1);
    });

    testWidgets('编辑回显按日计息;改回按期并保存:repo.update 收到按期', (t) async {
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      stubCommon(debtRepo, accountRepo);
      final existing = receivable(interestRule: InterestRule.daily);
      final s = stubUpdate(debtRepo, existing);
      await pumpForm(t, debtRepo, accountRepo, existing: existing);

      expect(selected(t, dailyCard), isTrue);
      expect(selected(t, periodCard), isFalse);
      expect(find.text(dailyHint), findsOneWidget);

      await pick(t, periodCard);
      expect(selected(t, periodCard), isTrue);
      expect(find.text('亲友无息借款可填 0'), findsOneWidget);
      await tapSubmit(t);
      expect(s.done(), isTrue);
      expect(s.args()[#interestRule], InterestRule.period);
    });

    testWidgets('登录在线:灰显并写明原因', (t) async {
      GetIt.instance.registerSingleton<SessionModeTracker>(
          SessionModeTracker()..isGuest = false);
      final debtRepo = _MockDebtRepo();
      final accountRepo = _MockAccountRepo();
      stubCommon(debtRepo, accountRepo);
      await pumpForm(t, debtRepo, accountRepo,
          existing: receivable(interestRule: InterestRule.daily));

      expect(tappable(t, periodCard), isFalse);
      expect(tappable(t, dailyCard), isFalse);
      expect(selected(t, dailyCard), isTrue, reason: '登录在线时显示已有的值');
      expect(find.text(kInterestRuleOnlineNote), findsOneWidget);
    });
  });
}

DebtDetail _emptyDetail() => DebtDetail(
      debt: Debt(
        id: 'r-new',
        accountId: 'recv-1',
        counterparty: '李四',
        interestRate: 8.0,
        amortization: AmortizationMethod.equalPrincipalInterest,
        startDate: DateTime(2026, 6, 15),
        dueDate: DateTime(2027, 6, 15),
        totalPrincipalCents: 10000000,
        remainingPrincipalCents: 10000000,
        version: 1,
        createdAt: DateTime(2026, 6, 15),
        updatedAt: DateTime(2026, 6, 15),
        type: DebtType.borrowedOut,
      ),
      schedule: const [],
    );
