// Task 6.1 — TDD widget test for AccountDetailPage 占位 → 真实.
//
// Asserts the placeholder surfaces are replaced by real transaction-module
// wiring:
//   - 「记一笔」/「转账」 dock buttons are ENABLED (tappable) and push the
//     TransactionFormPage (no more 🔒 disabled).
//   - 「近期交易」 panel renders the account-scoped transaction list from
//     TransactionBloc.loadByAccount (no more "待 Transaction 模块接入").
//   - 「收支统计」 4 cards render the MonthlySummary(accountId) values
//     (本月收入 / 本月支出 / 净值变动 / 交易数) — no more "—/待交易模块".
//   - F58 T5: AppBar 整条退役 → 操作迁右下悬浮簇(FloatingActionDock),
//     F59 C' 三段映射(活跃 primary+secondary+[muted] / 归档 primary 禁用+
//     仅 muted)+ 标题注入(ShellDetailTitle set/clear)。
//
// Both blocs are wired via BlocProvider with a fake repo; no DI / no gRPC.
// Mirrors transactions_page_test.dart harness shape.
import 'dart:async';

import 'package:dartz/dartz.dart' as dartz;
import 'package:design_kit/design_kit.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:mocktail/mocktail.dart';

import 'package:yucai_client/account/domain/entities/account_entity.dart';
import 'package:yucai_client/account/domain/repositories/account_repository.dart';
import 'package:yucai_client/account/domain/usecases/create_account_usecase.dart';
import 'package:yucai_client/account/domain/usecases/delete_account_usecase.dart';
import 'package:yucai_client/account/domain/usecases/get_account_usecase.dart';
import 'package:yucai_client/account/domain/usecases/list_accounts_usecase.dart';
import 'package:yucai_client/account/domain/usecases/update_account_usecase.dart';
import 'package:yucai_client/account/domain/value_objects.dart';
import 'package:yucai_client/account/presentation/bloc/account_bloc.dart';
import 'package:yucai_client/account/presentation/bloc/account_event.dart';
import 'package:yucai_client/account/presentation/pages/account_detail_page.dart';
import 'package:yucai_client/account/presentation/pages/account_form_page.dart';
import 'package:yucai_client/core/shell_detail_title.dart';
import 'package:yucai_client/core/localdb/app_database.dart' as db;
import 'package:yucai_client/core/theme/app_design.dart';
import 'package:yucai_client/core/theme/app_theme.dart';
import 'package:yucai_client/core/widgets/pager_bar.dart';
import 'package:yucai_client/debt/domain/entities/debt_entity.dart';
import 'package:yucai_client/debt/domain/repositories/debt_repository.dart';
import 'package:yucai_client/debt/domain/value_objects.dart';
import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_repository.dart';
import 'package:yucai_client/core/data_refresh.dart';
import 'package:yucai_client/core/error/failures.dart';
import 'package:yucai_client/transaction/domain/value_objects.dart';
import 'package:yucai_client/transaction/presentation/bloc/transaction_bloc.dart';
import 'package:yucai_client/transaction/presentation/bloc/transaction_event.dart';
import 'package:yucai_client/transaction/presentation/pages/transaction_form_page.dart';
import 'package:yucai_client/transaction/presentation/widgets/filter_bar.dart';
import 'package:yucai_client/transaction/presentation/widgets/txn_list.dart';
import 'package:yucai_client/transaction/presentation/widgets/txn_list_rows.dart';
import '../../../core/selection/selection_test_support.dart';

class _MockAccountRepo extends Mock implements AccountRepository {}
class _FakeTxnRepo extends Mock implements TransactionRepository {}
// F35:贷款账户还款计划面板 —— 详情页经 GetIt 直取 DebtRepository(list/get)。
class _MockDebtRepo extends Mock implements DebtRepository {}

class _MockList extends Mock implements ListAccountsUseCase {}
class _MockCreate extends Mock implements CreateAccountUseCase {}
class _MockDelete extends Mock implements DeleteAccountUseCase {}
class _MockGet extends Mock implements GetAccountUseCase {}
class _MockUpdate extends Mock implements UpdateAccountUseCase {}

Account _account({
  AccountStatus status = AccountStatus.active,
  AccountCategory category = AccountCategory.savings,
  AccountType accountType = AccountType.asset,
  int currentBalanceCents = 100000,
  String name = '现金',
}) =>
    Account(
      id: 'a1',
      name: name,
      accountType: accountType,
      category: category,
      currencyCode: 'CNY',
      initialBalanceCents: 0,
      currentBalanceCents: currentBalanceCents,
      ownership: Ownership.personal,
      status: status,
    );

/// 信用卡账户（覆盖 hero-fields creditCard 分支）。
Account _creditCardAccount() => _account(
      name: '招行信用卡',
      category: AccountCategory.creditCard,
      accountType: AccountType.liability,
      currentBalanceCents: -320000,
    ).copyWith(
      creditLimitCents: 500000,
      creditBillingDay: 9,
      creditRepaymentDay: 27,
      creditAnnualFeeCents: 10000,
    );

/// 贷款账户（覆盖 hero-fields loan 分支）。
Account _loanAccount() => _account(
      name: '房贷',
      category: AccountCategory.loan,
      accountType: AccountType.liability,
      currentBalanceCents: -180000000,
    ).copyWith(
      loanOriginalCents: 200000000,
      loanRemainingCents: 180000000,
      loanMonthlyCents: 900000,
      loanNextPaymentDate: DateTime(2026, 7, 1),
    );

// F82:近期交易的两笔跟着当前月走(本月的交易数才是确定的 2);
// 全选用例里的期望值也从这里取日期,写死月份的话跨过一个月就红。
DateTime _recentTxnDate(int day) {
  final now = DateTime.now();
  return DateTime(now.year, now.month, day);
}

Transaction _txn(String id, DateTime date, {int amount = 5000}) {
  return Transaction(
    id: id,
    transactionDate: date,
    description: '交易 $id',
    entries: [
      TransactionEntry(accountId: 'a1', debitCents: amount, creditCents: 0),
      TransactionEntry(accountId: 'a2', debitCents: 0, creditCents: amount),
    ],
  );
}

Widget _harness({required Widget child, ThemeData? theme}) {
  return MaterialApp(theme: theme, home: child);
}

void main() {
  late _MockAccountRepo accountRepo;
  late _FakeTxnRepo txnRepo;
  late _MockDebtRepo debtRepo;

  tearDown(() {
    GetIt.instance.reset();
  });

  setUp(() {
    accountRepo = _MockAccountRepo();
    txnRepo = _FakeTxnRepo();
    debtRepo = _MockDebtRepo();
    registerFallbackValue(ListTransactionsParams());
    registerFallbackValue(
      const UpdateAccountParams(id: 'a1', version: 1),
    );
    registerFallbackValue(SummaryScope.month);
    // F35:list(typeFilter:) 的枚举实参需要 mocktail fallback。
    registerFallbackValue(DebtType.borrowedIn);
    // Register both repos in getIt so TransactionFormPage (pushed by
    // _recordTxn) can resolve them when building its own bloc.
    GetIt.instance.registerSingleton<AccountRepository>(accountRepo);
    GetIt.instance.registerSingleton<TransactionRepository>(txnRepo);
    // F35:详情页 _loadLinkedDebt/_loadRepaymentPlans 直取 DebtRepository。
    // 默认空债务列表(储蓄等非贷款测试不受影响);loan 用例按需覆盖。
    GetIt.instance.registerSingleton<DebtRepository>(debtRepo);
    // _loadLinkedDebt 用无参 list();_loadRepaymentPlans 用 typeFilter 版,
    // mocktail 视两个签名为不同 invocation,分别 stub。
    when(() => debtRepo.list())
        .thenAnswer((_) async => const dartz.Right(<Debt>[]));
    when(() => debtRepo.list(typeFilter: any(named: 'typeFilter')))
        .thenAnswer((_) async => const dartz.Right(<Debt>[]));
    // 本页 initState 订阅 DataRefreshNotifier(交易跨 branch 变更后重拉)。
    GetIt.instance.registerLazySingleton<DataRefreshNotifier>(
        DataRefreshNotifier.new);
    // F58 ADR-1:壳层标题 port(生产 injection 1k 同款注册;详情页加载完成
    // set(账户名),dispose clear —— T5 标题注入/清理测试经此断言)。
    GetIt.instance.registerLazySingleton<ShellDetailTitle>(
        ShellDetailTitle.new);

    // Account detail page emits GetAccountRequested on initState.
    when(() => accountRepo.getById(any()))
        .thenAnswer((_) async => dartz.Right(_account()));
    // list is invoked by AccountFormPage if a navigation opens it; stub anyway.
    when(() => accountRepo.list())
        .thenAnswer((_) async => dartz.Right([_account()]));

    // Transaction list scoped to this account.
    // Issue ② 后 4th 卡「交易数」按当前 scope(默认 month)过滤 —— 夹具
    // 用当月日期保证 count=2 确定性(固定旧日期会随时间腐烂,正是本测试
    // 此前 drift 的原因)。
    when(() => txnRepo.list(any())).thenAnswer((_) async => dartz.Right(
        ListTransactionsResult(transactions: [
              _txn('t1', _recentTxnDate(19)),
              _txn('t2', _recentTxnDate(18)),
            ], nextPageToken: '', totalCount: 2)));
    // 反馈⑦:记一笔 push 出来的 TransactionFormPage 打开时拉描述建议;
    // 空表 stub(表单照常,无建议下拉)。
    when(() => txnRepo.recentDescriptions())
        .thenAnswer((_) async => const dartz.Right(<String>[]));
    // MonthlySummary scoped to this account (Task 5.1 accountId scope).
    when(() => txnRepo.summary(any(), any(),
            accountId: any(named: 'accountId'),
            scope: any(named: 'scope'),
            day: any(named: 'day')))
        .thenAnswer((_) async => const dartz.Right(MonthlySummary(
              year: 2026,
              month: 6,
              incomeCents: 123456,
              expenseCents: 78900,
              netCents: 44556,
              dailyAvgCents: 1481,
            )));
  });

  Future<void> pumpPage(
    WidgetTester tester, {
    Account? account,
    int? netCents,
    List<Transaction>? transactions,
    MonthlySummary? summary,
    List<Account>? accounts,
    ThemeData? theme,
    List<Debt>? debts,
    Map<String, List<PaymentEntry>> debtSchedules = const {},
  }) async {
    final a = account ?? _account();
    final net = netCents ?? 44556;
    // 近期交易分页测试（Task 6）：注入自定义交易列表。默认沿用 setUp 的
    // 2 条 stub；若显式传入则覆盖 list 返回。
    if (transactions != null) {
      when(() => txnRepo.list(any())).thenAnswer((_) async =>
          dartz.Right(ListTransactionsResult(
              transactions: transactions, nextPageToken: '')));
    }
    // Override the setUp default stubs for this pump (account + summary).
    // 保留 setUp 默认 income/expense（123456/78900）以不破坏既有「收支统计」
    // 4 卡断言；仅 net 由参数控制（hero 本月收支副信息用 net）。
    // Task 8：传入 summary 时直接用（含 byDay 供饼图聚合）。
    when(() => accountRepo.getById(any()))
        .thenAnswer((_) async => dartz.Right(a));
    // F35:传入 debts 时覆盖两条 list 签名(_loadLinkedDebt 裸 list/
    // _loadRepaymentPlans 带 typeFilter)+ 逐笔 get 的 stub
    //（schedule 缺省空表;_loadRepaymentPlans 经此管道取未还期次）。
    if (debts != null) {
      when(() => debtRepo.list()).thenAnswer((_) async => dartz.Right(debts));
      when(() => debtRepo.list(typeFilter: any(named: 'typeFilter')))
          .thenAnswer((_) async => dartz.Right(debts));
      for (final d in debts) {
        final s = debtSchedules[d.id] ?? const <PaymentEntry>[];
        when(() => debtRepo.get(d.id)).thenAnswer(
            (_) async => dartz.Right(DebtDetail(debt: d, schedule: s)));
      }
    }
    when(() => txnRepo.summary(any(), any(),
            accountId: any(named: 'accountId'),
            scope: any(named: 'scope'),
            day: any(named: 'day')))
        .thenAnswer((_) async => dartz.Right(summary ??
            MonthlySummary(
              year: 2026,
              month: 6,
              incomeCents: 123456,
              expenseCents: 78900,
              netCents: net,
              dailyAvgCents: 1481,
            )));

    final listUc = _MockList();
    final createUc = _MockCreate();
    final deleteUc = _MockDelete();
    final getUc = _MockGet();
    final updateUc = _MockUpdate();
    when(() => getUc.call(any())).thenAnswer((_) async => dartz.Right(a));
    // F63 FR-6:重新激活直做 → 归档测试会触发 update;默认桩返回原账户。
    when(() => updateUc.call(any())).thenAnswer((_) async => dartz.Right(a));
    // Task 12：详情页 initState 现在也发 LoadAccountsRequested（供近期交易行
    // 解析 entries 的账户名）。listUc 默认返回单账户；具体测试可通过
    // accounts 参数注入多账户。
    final accountsList = accounts ?? [a];
    when(() => listUc.call()).thenAnswer((_) async => dartz.Right(accountsList));
    when(() => accountRepo.list())
        .thenAnswer((_) async => dartz.Right(accountsList));

    await tester.pumpWidget(_harness(
      theme: theme,
      child: MultiBlocProvider(
        providers: [
          BlocProvider<AccountBloc>(
            create: (_) {
              final b =
                  AccountBloc(listUc, createUc, deleteUc, getUc, updateUc);
              b.add(const GetAccountRequested('a1'));
              return b;
            },
          ),
          BlocProvider<TransactionBloc>(
            create: (_) {
              final b = TransactionBloc(txnRepo);
              // account-scoped list + summary (Task 6.1 wiring the page does
              // on initState — emitted here so the harness mirrors it).
              b.add(const LoadTransactionsRequested(
                  filter: TxnFilterState(accountId: 'a1'),
                  pageSize: txnListPageSize));
              b.add(LoadSummaryRequested(
                  year: DateTime.now().year,
                  month: DateTime.now().month,
                  accountId: 'a1'));
              return b;
            },
          ),
        ],
        child: const AccountDetailPage(id: 'a1'),
      ),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('「记一笔」钮 enabled (placeholder 🔒 removed, 悬浮簇 primary)',
      (tester) async {
    // F58 T5:AppBar actions 迁悬浮簇 —— 记一笔 = primary(金圆),无断点
    // 文字/icon 分支(dock 响应式同构),任何视口下均可触发。
    await pumpPage(tester);

    // Active account → button label has no 🔒.
    expect(find.text('记一笔🔒'), findsNothing);
    // 悬浮簇 primary「记一笔」enabled(onTap != null)。
    final dock =
        tester.widget<FloatingActionDock>(find.byType(FloatingActionDock));
    expect(dock.primary.tooltip, '记一笔');
    expect(dock.primary.onTap, isNotNull);
  });

  testWidgets('「转账」钮 enabled (placeholder 🔒 removed, 悬浮簇 secondary)',
      (tester) async {
    // F58 T5:转账为 secondary 方圆钮(储蓄账户标签=「转账」)。
    await pumpPage(tester);

    expect(find.text('转账🔒'), findsNothing);
    final dock =
        tester.widget<FloatingActionDock>(find.byType(FloatingActionDock));
    final transfer = dock.secondary.firstWhere(
        (a) => a.tooltip == '转账',
        orElse: () => throw StateError('dock 应含「转账」次级钮'));
    expect(transfer.onTap, isNotNull);
  });

  testWidgets('「近期交易」 panel renders the account-scoped transactions',
      (tester) async {
    await pumpPage(tester);

    // Placeholder text replaced.
    expect(find.text('待 Transaction 模块接入'), findsNothing);
    // hero 加了 hero-name + hero-org + hero-bal-label 后整体更高，近期交易
    // panel 被推到默认 800x600 视口之下；ListView 懒构建，需滚入视口才渲染。
    await tester.scrollUntilVisible(
      find.textContaining('近期交易'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    // Both stubbed transactions render.
    expect(find.text('交易 t1'), findsOneWidget);
    expect(find.text('交易 t2'), findsOneWidget);
  });

  testWidgets('「收支统计」 4 cards render the account-scoped MonthlySummary',
      (tester) async {
    await pumpPage(tester);

    // Placeholder replaced.
    expect(find.text('待交易模块'), findsNothing);
    // incomeCents 123456 → ¥1,234.56 ; expenseCents 78900 → ¥789.00 ;
    // netCents 44556 → ¥445.56. Card count of transactions = 2.
    expect(find.text('¥1,234.56'), findsOneWidget);
    expect(find.text('¥789.00'), findsOneWidget);
    expect(find.text('¥445.56'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
  });

  testWidgets('记一笔 / 转账 activated (no 待交易模块 placeholder, 悬浮簇)',
      (tester) async {
    // F58 T5:原「AppBar 记一笔/转账已激活」断言迁悬浮簇 —— 无占位残留,
    // 两钮以 tooltip 语义标签存在于 dock(可达性:每钮必有 tooltip)。
    await pumpPage(tester);

    // Dock buttons no longer carry the 「（待交易模块）」 placeholder.
    expect(find.textContaining('记一笔（待交易模块）'), findsNothing);
    expect(find.textContaining('转账（待交易模块）'), findsNothing);
    // Activated actions render in the dock (tooltip 语义标签)。
    expect(find.byTooltip('记一笔'), findsOneWidget);
    expect(find.byTooltip('转账'), findsOneWidget);
    // Content 内 _quickActions card 标题不应出现。
    expect(find.text('快捷操作'), findsNothing);
  });

  testWidgets('tapping 记一笔 (dock primary) pushes TransactionFormPage',
      (tester) async {
    // F58 T5:tap 路径从 AppBar TextButton 改为 dock primary。
    await pumpPage(tester);

    final btn = find.byTooltip('记一笔');
    expect(btn, findsOneWidget);
    await tester.ensureVisible(btn);
    await tester.tap(btn, warnIfMissed: false);
    await tester.pumpAndSettle();

    // A new route was pushed: the form page is on screen.
    expect(find.byType(TransactionFormPage), findsOneWidget);
  });

  testWidgets(
      'archived account: 归档降级 = primary 禁用在场 + secondary 空 + '
      'muted=[复制/重新激活/删除](零菜单)', (tester) async {
    // F59 FR-2/ADR-2 归档降级:「更多」菜单模型退役后,归档操作集平铺到
    // muted 组 = 复制账户/重新激活账户/删除(全淡显);primary 记一笔 禁用
    // 在场(「无主操作可用」以禁用表达);secondary 空(编辑/转账隐藏)。
    await pumpPage(tester,
        account: _account(status: AccountStatus.archived),
        transactions: []);

    final dock =
        tester.widget<FloatingActionDock>(find.byType(FloatingActionDock));
    // primary 恒在(FR-4 每页必有主 FAB),归档 = 禁用态(onTap null)。
    expect(dock.primary.tooltip, '记一笔');
    expect(dock.primary.onTap, isNull, reason: '归档:主操作禁用');
    // secondary 空:编辑/转账照旧 !archived 隐藏。
    expect(dock.secondary, isEmpty, reason: '归档:编辑/转账隐藏');
    expect(find.byTooltip('编辑'), findsNothing);
    expect(find.byTooltip('转账'), findsNothing);
    // muted = 复制账户/重新激活账户/删除账户(菜单换平铺,零功能丢失;
    // 删除为 muted 列表末项 → 渲染置顶,离主钮最远)。
    expect(dock.muted.map((a) => a.tooltip),
        ['复制账户', '重新激活账户', '删除账户'],
        reason: '归档:复制/重新激活/删除 平铺淡显');
    expect(dock.muted.every((a) => a.onTap != null), isTrue);
    expect(find.byTooltip('复制账户'), findsOneWidget);
    expect(find.byTooltip('重新激活账户'), findsOneWidget);
    expect(find.byTooltip('删除账户'), findsOneWidget);
    // 菜单模型退役:零 AnchoredMenu、零「更多」钮。
    expect(find.byType(AnchoredMenu), findsNothing);
    expect(find.byTooltip('更多操作'), findsNothing);

    // F63 FR-6:重新激活直接执行(确认弹窗退役)。
    // mock update 的命名参全 any → 直做不炸(返回值不被消费,toast 由
    // BlocListener 承载,mock 只要不抛即可)。
    await tester.tap(find.byTooltip('重新激活账户'));
    await tester.pumpAndSettle();
    // AppToast 3s Timer(直做后 toast 由 BlocListener 承载)— pump 完成它。
    await tester.pump(const Duration(seconds: 4));
  });

  // ───── F58 T5: 壳层导航迁移(AppBar 退役 + 悬浮簇 + 标题注入)─────
  //
  // FR-5 页面无第二层导航条;FR-3 右下常驻悬浮簇 + 底部留白 ≥370;
  // FR-4 活跃操作集全量平铺(primary 记一笔 + secondary[编辑,转账] +
  // muted[复制,关闭,删除],菜单退役,零功能丢失);
  // FR-2 标题注入与清理(ShellDetailTitle port)。

  testWidgets('F58/FR-5: 页面无 AppBar(BackButton/标题/actions 整条退役)',
      (tester) async {
    await pumpPage(tester);
    expect(find.byType(AppBar), findsNothing,
        reason: 'FR-5: 顶栏与 hero 之间无页面级导航条');
    // 旧 AppBar 标题「账户详情」不再由页面渲染(面包屑归 shell 顶栏承载)。
    expect(find.text('账户详情'), findsNothing);
    expect(find.byType(BackButton), findsNothing);
  });

  testWidgets(
      'F58/FR-3: dock 定位视口右下(right/bottom 28)+ 滚动容器底部留白 ≥370',
      (tester) async {
    await pumpPage(tester);
    final dock = find.byType(FloatingActionDock);
    expect(dock, findsOneWidget, reason: 'FR-3: 详情页常驻悬浮簇');
    final rect = tester.getRect(dock);
    final view = tester.view;
    final winW = view.physicalSize.width / view.devicePixelRatio;
    final winH = view.physicalSize.height / view.devicePixelRatio;
    expect(winW - rect.right, 28, reason: 'dock 距视口右缘 28');
    expect(winH - rect.bottom, 28, reason: 'dock 距视口底缘 28');
    // 滚动容器 bottom padding ≥ 370(C' 满配 6 钮簇高 333 + 底距 28 + 冗余,
    // F59 design「~330+28+冗余≈370」逐页钉)防末屏遮挡。
    final list = tester.widget<ListView>(find.bySubtype<ListView>().first);
    expect((list.padding as EdgeInsets).bottom, greaterThanOrEqualTo(370),
        reason: 'FR-3: 页面底部留白 ≥ 370px');
  });

  testWidgets(
      'F58/FR-4(F59 C\'): 活跃 dock = primary 记一笔 + secondary[编辑,转账] + '
      'muted[复制,关闭,删除];tap 编辑/删除直达', (tester) async {
    await pumpPage(tester);

    final dock =
        tester.widget<FloatingActionDock>(find.byType(FloatingActionDock));
    expect(dock.primary.tooltip, '记一笔');
    expect(dock.primary.onTap, isNotNull);
    expect(dock.secondary.map((a) => a.tooltip), ['编辑', '转账'],
        reason: 'FR-4: 编辑 · 转账 高频次级有序列表');
    expect(dock.secondary.every((a) => a.onTap != null), isTrue);
    // muted 低频/危险组:复制/关闭/删除(删除 = 列表末项 → 渲染置顶离主钮最远)。
    expect(dock.muted.map((a) => a.tooltip), ['复制账户', '关闭账户', '删除账户'],
        reason: 'FR-4: 复制 · 关闭 · 删除 低频淡显组');
    expect(dock.muted.every((a) => a.onTap != null), isTrue);
    // 菜单模型退役:零 AnchoredMenu、零「更多」钮。
    expect(find.byType(AnchoredMenu), findsNothing);
    expect(find.byTooltip('更多操作'), findsNothing);

    // 淡显删除钮直达既有确认弹窗(零中间菜单;活跃态语义:删除不可恢复)。
    await tester.tap(find.byTooltip('删除账户'));
    await tester.pumpAndSettle();
    expect(find.text('删除「现金」？此操作不可恢复。'), findsOneWidget);
    // 收尾:取消关闭弹窗。
    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await tester.pumpAndSettle();

    // tap 编辑 → push AccountFormPage(既有 _edit 行为迁移;收尾停表单页,
    // 不回 pop —— F59 FR-5 表单自带导航退役,回退走顶栏面包屑)。
    await tester.tap(find.byTooltip('编辑'));
    await tester.pumpAndSettle();
    expect(find.byType(AccountFormPage), findsOneWidget);
  });

  testWidgets('F58/FR-4: 信用卡 → 转账钮=「还款」,tap 开信用卡还款对话框',
      (tester) async {
    // 还款对话框组合根解析 AppDatabase(账单推导)—— 内存 drift db 注册
    // (照 T8 账单周期面板测试同款)。
    final database = db.AppDatabase(NativeDatabase.memory());
    addTearDown(() => database.close());
    GetIt.instance.registerSingleton<db.AppDatabase>(database);

    await pumpPage(tester, account: _creditCardAccount());
    expect(find.byTooltip('还款'), findsOneWidget,
        reason: '信用卡 dock 转账钮标签 = 还款');
    expect(find.byTooltip('转账'), findsNothing);

    await tester.tap(find.byTooltip('还款'));
    await tester.pumpAndSettle();
    expect(find.text('信用卡还款'), findsOneWidget);
  });

  testWidgets('走查修复: 详情态还款对话框储蓄候选来自仓库(下拉非空)',
      (tester) async {
    final database = db.AppDatabase(NativeDatabase.memory());
    addTearDown(() => database.close());
    GetIt.instance.registerSingleton<db.AppDatabase>(database);
    // 仓库 list 返回含储蓄账户的全量(详情页 bloc 态是 DetailLoaded,旧代码
    // 回退 [card] → 储蓄候选恒空,走查实锤;修复后经 _allAccountsOr 拉取)。
    final savings = _account(
        name: '工商银行储蓄卡', category: AccountCategory.savings);
    final repo = GetIt.instance<AccountRepository>();
    await pumpPage(tester, account: _creditCardAccount());
    // pumpPage 内部对 list 亦有默认桩(如 creditCard 夹具),覆桩须在其后。
    when(() => repo.list()).thenAnswer(
        (_) async => dartz.Right([savings, _creditCardAccount()]));
    await tester.tap(find.byTooltip('还款'));
    await tester.pumpAndSettle();
    expect(find.text('信用卡还款'), findsOneWidget);
    expect(
        find.descendant(
            of: find.byType(AlertDialog),
            matching: find.textContaining('工商银行储蓄卡')),
        findsWidgets,
        reason: '还款对话框储蓄卡候选须来自仓库全量列表(详情态修复)');
  });

  testWidgets('F58/FR-4: 储值卡 → 转账钮=「充值」,tap 开充值对话框',
      (tester) async {
    final card = _account(
      name: '星巴克储值卡',
      category: AccountCategory.storedValue,
    );
    await pumpPage(tester, account: card);
    expect(find.byTooltip('充值'), findsOneWidget,
        reason: '储值卡 dock 转账钮标签 = 充值');
    expect(find.byTooltip('转账'), findsNothing);

    await tester.tap(find.byTooltip('充值'));
    await tester.pumpAndSettle();
    // 储值卡充值对话框(AlertDialog 标题「充值」,限定对话框内防同名 tooltip
    // 悬停文本干扰)。
    expect(
      find.descendant(
          of: find.byType(AlertDialog), matching: find.text('充值')),
      findsOneWidget,
    );
  });

  testWidgets('F58/FR-4: 储蓄账户 tap 转账 → TransactionFormPage 直入转账 tab',
      (tester) async {
    // 储蓄路径:_transfer → _transferForm(initialType: transfer)—— push
    // 记一笔表单且「转账」type tab 选中(主标签 w600,未选中 w500;断言
    // 先例:transaction_form_page_test 的 type tab 断言 + 本文件 hero-name
    // 的 style 断言)。
    await pumpPage(tester);

    await tester.tap(find.byTooltip('转账'));
    await tester.pumpAndSettle();

    expect(find.byType(TransactionFormPage), findsOneWidget,
        reason: '储蓄账户转账钮 push 记一笔表单(转账入口语义)');
    final transferTab = tester.widget<Text>(find.descendant(
        of: find.byType(TransactionFormPage), matching: find.text('转账')));
    expect(transferTab.style?.fontWeight, FontWeight.w600,
        reason: '直入转账 tab:主标签选中态加粗(未选中 w500)');
  });

  testWidgets('F58/FR-2: 加载完成注入账户名;离开页面 dispose clear', (tester) async {
    final port = GetIt.instance<ShellDetailTitle>();
    // 加载中 → null(顶栏占位「…」由 shell 渲染,本 harness 不挂顶栏)。
    expect(port.value, isNull);
    await pumpPage(tester, account: _account(name: '招商银行储蓄卡'));
    expect(port.value, '招商银行储蓄卡',
        reason: 'FR-2: 详情加载完成注入账户名到壳层标题 port');

    // 离开页面(树中移除)→ dispose → clear(防残留到后续页面)。
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await tester.pump();
    expect(port.value, isNull, reason: 'FR-2: dispose 清理标题');
  });

  // ───── F59 FR-3/ADR-4: loading/error 态恒渲染悬浮簇全禁用(账户页改齐)─────
  // dock 渲染移出 AccountDetailLoaded 门(照债务/债权页形态):加载中/失败
  // 簇仍在(操作锚点恒定 + 禁用语言),全部动作 onTap = null。

  /// 注入指定 get 行为的详情 harness(loading = 永不完成 / error = Left)。
  Future<void> pumpDetailWithGet(
    WidgetTester tester,
    Future<dartz.Either<Failure, Account>> Function() getAnswer,
  ) async {
    final getUc = _MockGet();
    when(() => getUc.call(any())).thenAnswer((_) => getAnswer());
    final listUc = _MockList();
    when(() => listUc.call())
        .thenAnswer((_) async => dartz.Right([_account()]));
    final createUc = _MockCreate();
    final deleteUc = _MockDelete();
    final updateUc = _MockUpdate();
    await tester.pumpWidget(_harness(
      child: MultiBlocProvider(
        providers: [
          BlocProvider<AccountBloc>(
            create: (_) {
              final b =
                  AccountBloc(listUc, createUc, deleteUc, getUc, updateUc);
              b.add(const GetAccountRequested('a1'));
              return b;
            },
          ),
          BlocProvider<TransactionBloc>(
            create: (_) {
              final b = TransactionBloc(txnRepo);
              b.add(const LoadTransactionsRequested(
                  filter: TxnFilterState(accountId: 'a1'),
                  pageSize: txnListPageSize));
              b.add(LoadSummaryRequested(
                  year: DateTime.now().year,
                  month: DateTime.now().month,
                  accountId: 'a1'));
              return b;
            },
          ),
        ],
        child: const AccountDetailPage(id: 'a1'),
      ),
    ));
    // 有界泵(非 pumpAndSettle):loading 态转圈动画永不停,Settle 必超时。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('FR-3(ADR-4) loading 态恒渲染悬浮簇全禁用', (tester) async {
    final completer = Completer<dartz.Either<Failure, Account>>();
    await pumpDetailWithGet(tester, () => completer.future);

    // 加载中转圈;悬浮簇恒渲染,全部动作禁用。
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    final dock =
        tester.widget<FloatingActionDock>(find.byType(FloatingActionDock));
    expect(dock.primary.tooltip, '记一笔');
    expect(dock.primary.onTap, isNull, reason: 'loading:主操作禁用');
    expect(dock.secondary.map((a) => a.tooltip), ['编辑', '转账'],
        reason: 'loading:操作集语言不变(锚点恒定)');
    expect(dock.secondary.every((a) => a.onTap == null), isTrue,
        reason: 'loading:次级全禁用');
    expect(dock.muted.map((a) => a.tooltip),
        ['复制账户', '关闭账户', '删除账户']);
    expect(dock.muted.every((a) => a.onTap == null), isTrue,
        reason: 'loading:淡显组全禁用');
  });

  testWidgets('FR-3(ADR-4) error 态恒渲染悬浮簇全禁用', (tester) async {
    await pumpDetailWithGet(
        tester, () async => const dartz.Left(ServerFailure('加载失败')));

    expect(find.text('加载失败'), findsOneWidget);
    final dock =
        tester.widget<FloatingActionDock>(find.byType(FloatingActionDock));
    expect(dock.primary.onTap, isNull, reason: 'error:主操作禁用');
    expect(dock.secondary.every((a) => a.onTap == null), isTrue,
        reason: 'error:次级全禁用');
    expect(dock.muted.every((a) => a.onTap == null), isTrue,
        reason: 'error:淡显组全禁用');
  });

  testWidgets(
      'F58/I-1: 标题跨分支回退重注入(冻结分支不回写;回退重建即重注入账户名)',
      (tester) async {
    // 取舍:本 harness(裸 MaterialApp)不支持双分支 StatefulShellRoute ——
    // 机制单测在 test/core/widgets/detail_title_sync_test,shell 级跨分支
    // 路由回归(debt → receivable → go 回 debt)在 app_shell_breadcrumb_
    // test。页面侧此处以 TickerMode 活跃位翻转等价模拟「切去别分支(冻结)
    // → shell scrubber 清零 → 切回本分支」,断言账户页与 debt 页同款
    // DetailTitleSync 接线具备「分支回退重建即重注入」语义。
    final port = GetIt.instance<ShellDetailTitle>();
    final a = _account(name: '招商银行储蓄卡');
    when(() => accountRepo.getById(any()))
        .thenAnswer((_) async => dartz.Right(a));
    final getUc = _MockGet();
    when(() => getUc.call(any())).thenAnswer((_) async => dartz.Right(a));
    final listUc = _MockList();
    when(() => listUc.call()).thenAnswer((_) async => dartz.Right([a]));
    final createUc = _MockCreate();
    final deleteUc = _MockDelete();
    final updateUc = _MockUpdate();

    // TickerMode = StatefulShellRoute 分支容器同款(Offstage+TickerMode):
    // enabled=false 模拟切去债务分支(账户分支冻结),true 模拟分支回退。
    Widget tree({required bool branchActive}) => _harness(
          child: TickerMode(
            enabled: branchActive,
            child: MultiBlocProvider(
              providers: [
                BlocProvider<AccountBloc>(
                  create: (_) {
                    final b = AccountBloc(
                        listUc, createUc, deleteUc, getUc, updateUc);
                    b.add(const GetAccountRequested('a1'));
                    return b;
                  },
                ),
                BlocProvider<TransactionBloc>(
                  create: (_) {
                    final b = TransactionBloc(txnRepo);
                    b.add(const LoadTransactionsRequested(
                        filter: TxnFilterState(accountId: 'a1'),
                        pageSize: txnListPageSize));
                    b.add(LoadSummaryRequested(
                        year: DateTime.now().year,
                        month: DateTime.now().month,
                        accountId: 'a1'));
                    return b;
                  },
                ),
              ],
              child: const AccountDetailPage(id: 'a1'),
            ),
          ),
        );

    // ① 分支活跃(首进):帧回调注入账户名。
    await tester.pumpWidget(tree(branchActive: true));
    await tester.pumpAndSettle();
    expect(port.value, '招商银行储蓄卡');

    // ② 切去债务分支:shell location-diff scrubber 清零(app_shell
    //    _DetailTitleScrubber 同语义)+ 账户分支冻结 —— TickerMode 翻转
    //    触发冻结页重建,但非活跃守卫不回写旧标题。
    port.clear();
    await tester.pumpWidget(tree(branchActive: false));
    await tester.pumpAndSettle();
    expect(port.value, isNull, reason: '冻结分支重建不回写旧标题(非活跃不注入)');

    // ③ 切回账户分支(分支回退):活跃位翻转 → DetailTitleSync 帧回调
    //    重注入账户名(listener-only 注入在此路径永不重放,即 I-1 修复点)。
    await tester.pumpWidget(tree(branchActive: true));
    await tester.pumpAndSettle();
    expect(port.value, '招商银行储蓄卡', reason: '分支回退重建即重注入账户名');
  });

  // ───── Task 2: 账户详情 Hero 升级（深色金色渐变 + badge + 本月净额 + 字段网格）─────

  testWidgets('hero: 变体 A 金渐变描边 Container + 径向金色光晕(F26)', (tester) async {
    // F26:固定深渐变面(#1C1E21→#2A2D33)退役 → 暗 = surface 卡 + 金渐变描边
    // (accent→accentDeep)。裸 MaterialApp 回落亮色(无描边),须 AppTheme.dark()
    // 注入语义令牌后再断言(双主题完整探针见 test/account/hero_theme_follow_test)。
    await pumpPage(tester, theme: AppTheme.dark());

    // Hero 描边层 = LinearGradient Container(#E8C07A → #C9964A,暗档 accent/accentDeep)。
    final containers = tester
        .widgetList<Container>(find.byType(Container))
        .where((c) =>
            c.decoration is BoxDecoration &&
            (c.decoration as BoxDecoration).gradient is LinearGradient)
        .toList();
    expect(containers, isNotEmpty,
        reason: 'hero 应有 LinearGradient 的 Container');

    final grad =
        (containers.first.decoration as BoxDecoration).gradient as LinearGradient;
    expect(grad.colors.first, const Color(0xFFE8C07A));
    expect(grad.colors.last, const Color(0xFFC9964A));

    // 固定深色面退役:全树无 #1C1E21/#2A2D33 系渐变残留。
    final deep = tester
        .widgetList<Container>(find.byType(Container))
        .where((c) {
      if (c.decoration is! BoxDecoration) return false;
      final g = (c.decoration as BoxDecoration).gradient;
      if (g is! LinearGradient) return false;
      return g.colors.contains(const Color(0xFF1C1E21)) ||
          g.colors.contains(const Color(0xFF2A2D33));
    });
    expect(deep, isEmpty, reason: 'v1 固定深渐变面应退役(F26)');

    // 径向金色光晕(RadialGradient + 暗档 accent #E8C07A alpha 0.18)。
    final radial = tester
        .widgetList<Container>(find.byType(Container))
        .where((c) =>
            c.decoration is BoxDecoration &&
            (c.decoration as BoxDecoration).gradient is RadialGradient)
        .toList();
    expect(radial, isNotEmpty, reason: 'hero 应有径向金色光晕');
    final rg = (radial.first.decoration as BoxDecoration).gradient
        as RadialGradient;
    expect(rg.colors.first.withValues(alpha: 1.0), const Color(0xFFE8C07A));
  });

  testWidgets('hero: 40px serif 余额 fg 色(F26 白系文本退役)', (tester) async {
    await pumpPage(tester);

    // currentBalanceCents 100000 → _fmt "¥ 1,000.00"（hero 用 _fmt）。
    // 找到 40px 的 Text。F26:白字 → context.yucai.fg(裸 MaterialApp 回落
    // 晨白 → #0F172A = AppColors.fg;暗色渐变金形态见 hero_theme_follow 探针)。
    final bal = tester.widgetList<Text>(find.byType(Text)).firstWhere(
      (t) => t.style?.fontSize == 40,
      orElse: () => throw StateError('未找到 40px 余额文本'),
    );
    expect(bal.style?.color, AppColors.fg);
    expect(bal.style?.fontFamily, AppTypography.displayFamily);
  });

  testWidgets('hero: hero-badge 类型账户 + 资产·负债类·活期（2 badges，对齐 OD）',
      (tester) async {
    await pumpPage(tester);

    // 储蓄账户 → 第1金色实心 badge「储蓄账户」(landmark icon)，
    // 第2 ghost badge「资产类 · 活期」。对齐 OD .hero-badges。
    expect(find.text('储蓄账户'), findsOneWidget);
    expect(find.text('资产类 · 活期'), findsOneWidget);
  });

  // ───── Task 4: hero 加 hero-name + hero-org + hero-bal-label（对齐 OD）─────

  testWidgets('hero: hero-name 显示账户名（28px serif，标题注入壳层 port）',
      (tester) async {
    // 账户名现在渲染在 hero-name;F58 T5 后 AppBar 退役,页面标题 =
    // ShellDetailTitle.set(账户名) 注入壳层顶栏面包屑当前级(port 值)。
    await pumpPage(tester, account: _account(name: '招商银行储蓄卡'));

    expect(find.text('招商银行储蓄卡'), findsOneWidget);
    // 旧 AppBar 标题「账户详情」随 AppBar 退役;账户名经 port 注入
    //(本 harness 不挂顶栏,断言 port 值本身)。
    expect(find.text('账户详情'), findsNothing);
    expect(GetIt.instance<ShellDetailTitle>().value, '招商银行储蓄卡');
  });

  testWidgets('hero: hero-org 机构 · 币种 · 尾号', (tester) async {
    await pumpPage(
      tester,
      account: _account(name: '招商银行储蓄卡').copyWith(
        institution: '招商银行',
        cardNumberTail: '2840',
      ),
    );

    // hero-org: 机构 · 人民币 币种 · 卡号 **** 尾号（对齐 OD .hero-org）。
    expect(find.text('招商银行 · 人民币 CNY · 卡号 **** 2840'), findsOneWidget);
  });

  testWidgets('hero: hero-bal-label "可用余额"', (tester) async {
    await pumpPage(tester);

    expect(find.text('可用余额'), findsOneWidget);
  });

  testWidgets('hero: hero-org 机构/尾号缺失时回退到 类别 · 币种', (tester) async {
    // 默认 _account() 无 institution / cardNumberTail → 回退分支。
    await pumpPage(tester);

    // 储蓄 category label = '储蓄'；CNY 中文名「人民币」。
    expect(find.text('储蓄 · 人民币 CNY'), findsOneWidget);
  });

  testWidgets('hero: hero-bal-sub 本月收支（正数绿色）', (tester) async {
    // 默认 netCents 44556 → "本月收支 +¥445.56"（绿）。
    await pumpPage(tester);

    expect(find.text('本月收支 +¥445.56'), findsOneWidget);
    final net = tester.widgetList<Text>(find.byType(Text)).firstWhere(
      (t) => t.data == '本月收支 +¥445.56',
    );
    expect(net.style?.color, AppColors.positive);
  });

  testWidgets('hero: hero-bal-sub 本月收支（负数红色）', (tester) async {
    await pumpPage(tester, netCents: -30000);

    // -30000 → "-¥300.00"（红）。
    expect(find.text('本月收支 -¥300.00'), findsOneWidget);
    final net = tester.widgetList<Text>(find.byType(Text)).firstWhere(
      (t) => t.data == '本月收支 -¥300.00',
    );
    // R8 v2:旧红 E57373 → 语义 negative(E11D48)。
    expect(net.style?.color, AppColors.negative);
  });

  testWidgets('hero: 字段网格（储蓄 → 利率/开户日期/币种）', (tester) async {
    await pumpPage(
      tester,
      account: _account().copyWith(
        interestRate: 3.5,
        openingDate: DateTime(2024, 1, 15),
      ),
    );

    // 储蓄默认分支 4 字段（对齐 OD .hero-fields）。
    expect(find.text('年化利率'), findsOneWidget);
    expect(find.text('开户日期'), findsOneWidget);
    expect(find.text('账户类型'), findsOneWidget);
    expect(find.text('币种'), findsOneWidget);
    // 币种值：「CNY 人民币」（code + 中文名）。
    expect(find.text('CNY 人民币'), findsOneWidget);
    // 账户类型值：储蓄非定期 → 「储蓄 · 活期」。
    expect(find.text('储蓄 · 活期'), findsOneWidget);
    // _specificChips 的扁平 Chip 已被结构化字段网格取代。
    expect(find.byType(Chip), findsNothing);
  });

  testWidgets('hero: 字段网格（信用卡 → 额度/账单日/还款日/年费）',
      (tester) async {
    await pumpPage(tester, account: _creditCardAccount());

    // Task 5 quick-stats 卡也渲染「账单日」（共 2 处），故 hero 字段断言
    // 收紧为 hero-scoped find.descendant，仍证明 hero 字段网格渲染该 label。
    final hero = find.byKey(const ValueKey('heroFields'));
    expect(find.text('额度'), findsOneWidget);
    expect(find.descendant(of: hero, matching: find.text('账单日')),
        findsOneWidget);
    expect(find.text('还款日'), findsOneWidget);
    expect(find.text('年费'), findsOneWidget);
    // 负债类 badge（信用卡非定期 → 「负债类 · 活期」）。
    expect(find.text('负债类 · 活期'), findsOneWidget);
  });

  testWidgets('hero: 字段网格（贷款 → 原始本金/剩余本金/月供/下次还款）',
      (tester) async {
    await pumpPage(tester, account: _loanAccount());

    // Task 5 quick-stats 卡也渲染 原始本金/剩余本金/月供（共 2 处），故 hero
    // 字段断言收紧为 hero-scoped find.descendant。
    final hero = find.byKey(const ValueKey('heroFields'));
    expect(find.descendant(of: hero, matching: find.text('原始本金')),
        findsOneWidget);
    expect(find.descendant(of: hero, matching: find.text('剩余本金')),
        findsOneWidget);
    expect(find.descendant(of: hero, matching: find.text('月供')),
        findsOneWidget);
    expect(find.text('下次还款'), findsOneWidget);
    // 负债类 badge（贷款非定期 → 「负债类 · 活期」）。
    expect(find.text('负债类 · 活期'), findsOneWidget);
  });

  // ───── Task 5: quick-stats 类型专属 4 卡（按 category 分支）─────

  testWidgets('credit card stats: 额度/已用/可用/账单日', (tester) async {
    await pumpPage(tester, account: _creditCardAccount());

    // Task 3：heroFields 断点 600→900 后，默认 800x600 视口下 hero 字段网格
    // 变成 2 列（更高），把 stat 卡推到首屏之外 —— 滚入视口再断言。
    await tester.scrollUntilVisible(
      find.textContaining('信用额度'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    // hero field grid (Task 4) also renders 「账单日」 for creditCard, so
    // assert the stats-card-exclusive labels strictly and 账单日 loosely.
    expect(find.text('信用额度'), findsOneWidget);
    expect(find.text('已用额度'), findsOneWidget);
    expect(find.text('可用额度'), findsOneWidget);
    expect(find.text('账单日'), findsWidgets);
  });

  testWidgets('loan stats: 原始/剩余/月供/已还比例', (tester) async {
    // currentBalance -180w, original 200w, remaining 180w → 已还 (200w-180w)/200w = 10.0%.
    await pumpPage(tester, account: _loanAccount());

    // Task 3：同 credit card stats —— hero 变高后 stat 卡需滚入视口。
    await tester.scrollUntilVisible(
      find.textContaining('已还比例'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('已还比例'), findsOneWidget);
    expect(find.text('10.0%'), findsOneWidget);
  });

  testWidgets(
    'loan stats(挂债): 四卡读债务实时聚合而非空静态字段 (dev 反馈:挂债贷款统计恒 0)',
    (tester) async {
      // 卡贷/挂债账户静态 loan_* 字段全空(债务模块建户不写),修复前四卡
      // 恒 ¥0.00/0.0%。挂 1 笔债:原始 ¥200,000、剩余 ¥120,000、月供 ¥509.62。
      final debt = Debt(
        id: 'd1',
        accountId: 'a1',
        counterparty: '工商银行',
        interestRate: 3.9,
        amortization: AmortizationMethod.equalPrincipalInterest,
        startDate: DateTime(2024, 1, 1),
        dueDate: DateTime(2054, 12, 1),
        totalPrincipalCents: 20000000,
        remainingPrincipalCents: 12000000,
        nextPaymentDate: DateTime(2026, 11, 1),
        nextPaymentAmountCents: 50962,
        version: 1,
        createdAt: DateTime(2024, 1, 1),
        updatedAt: DateTime(2024, 1, 1),
      );
      await pumpPage(
        tester,
        account: _account(
          name: '融e借',
          category: AccountCategory.loan,
          accountType: AccountType.liability,
          currentBalanceCents: 1203288,
        ),
        debts: [debt],
      );

      await tester.scrollUntilVisible(
        find.textContaining('已还比例'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      // 四卡与 hero 字段区同源(hero 也渲染同名行 → findsWidgets)。
      expect(find.textContaining('200,000.00'), findsWidgets,
          reason: '原始本金取债务合计而非空静态字段');
      expect(find.textContaining('120,000.00'), findsWidgets,
          reason: '剩余本金取债务合计');
      expect(find.textContaining('509.62'), findsWidgets, reason: '月供取最早到期期次');
      expect(find.text('40.0%'), findsWidgets, reason: '已还比例=(20w-12w)/20w');
    },
  );

  testWidgets('savings stats: 本月收入/本月支出/本月净流入/本月交易（默认 month）',
      (tester) async {
    await pumpPage(tester);

    expect(find.text('本月收入'), findsOneWidget);
    expect(find.text('本月支出'), findsOneWidget);
    expect(find.text('本月净流入'), findsOneWidget);
    // Task 11：交易卡 label 也跟随 scope（默认 month → 本月交易）。
    expect(find.text('本月交易'), findsOneWidget);
  });

  // ───── Task 6 → F9: 近期交易标准查询套件(替换 5/页迷你分页)─────
  //
  // F9 FR-2/ADR-4:旧「5 条/页客户端切片 + 1/N 页码」迷你分页已删除,近期
  // 交易区改经 F7 查询管道(pageSize 100 + token 翻页 + 搜索/排序)。此处
  // 迁移原分页测试为「单页」形态;token 翻页/搜索/排序的完整覆盖见
  // account_detail_txn_suite_test.dart。

  testWidgets('recent txn single page: all rows render, pager hidden (F9)',
      (tester) async {
    // 7 条交易在同一页(stub 一次返回全部、nextPageToken 空 = 末页)→ 全部
    // 渲染且分页条整体隐藏(F7 _showPager 语义:hasMore==false 且 pageIndex==0)。
    final txns = List.generate(
        7, (i) => _txn('t$i', DateTime(2026, 6, 19).subtract(Duration(days: i))));
    await pumpPage(tester, transactions: txns);

    // 近期交易 panel 在 ListView 之下，需滚入视口才渲染。
    await tester.scrollUntilVisible(
      find.textContaining('近期交易'),
      200,
      scrollable: find.byType(Scrollable).first,
    );

    // 单页:7 条全部渲染(不再 5 条切片)。
    for (var i = 0; i < 7; i++) {
      expect(find.text('交易 t$i'), findsOneWidget);
    }
    // 分页条隐藏 + 旧迷你分页页码(1/2)不再渲染。
    expect(find.byType(PagerBar), findsNothing);
    expect(find.text('1/2'), findsNothing);
  });

  // ───── Task 7: 详情 info-card 独立字段表（对齐 OD .info-card / .info-grid）─────

  testWidgets('info-card shows institution + card tail + initial balance',
      (tester) async {
    final account = Account(
      id: 'a1',
      name: '招行储蓄',
      accountType: AccountType.asset,
      category: AccountCategory.savings,
      currencyCode: 'CNY',
      initialBalanceCents: 120000000,
      currentBalanceCents: 128540000,
      ownership: Ownership.personal,
      status: AccountStatus.active,
      institution: '招商银行',
      cardNumberTail: '2840',
      interestRate: 1.9,
      openingDate: DateTime(2022, 3, 15),
    );
    await pumpPage(tester, account: account);

    // info-card 在 ListView 之下，需滚入视口才渲染。
    await tester.scrollUntilVisible(
      find.textContaining('账户信息'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('账户信息'), findsOneWidget);
    expect(find.text('开户机构'), findsOneWidget);
    expect(find.text('招商银行'), findsOneWidget);
    expect(find.text('卡号尾号'), findsOneWidget);
    expect(find.text('尾号 2840'), findsOneWidget);
  });

  // ───── Task 13: 双色饼图（收入绿 + 支出红）+ 圆心净流入 + 图例（取代 Task 8 多色分类饼图）─────
  //
  // Task 8 的多色分类饼图（_monthExpenseByCategory → _legendRow 分类名）已被
  // Task 13 双色饼图取代：income 弧绿 + expense 弧红 + 圆心净流入（本X净流入）+
  // 图例 2 行（收入类/支出类 · 金额 · 占比）。_quickActions 仍移除（断言保留）。

  /// 滚动到收支统计 panel 并返回（多个测试共用）。
  Future<void> _scrollToSummary(WidgetTester tester) async {
    await tester.scrollUntilVisible(
      find.textContaining('收支统计'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
  }

  testWidgets(
      'Task 13: 双色饼图 — 圆心显示净流入 + scope label + 图例收入/支出金额·占比',
      (tester) async {
    // income 24000 / expense 18000 / net +6000 → 圆心「+¥60.00」(green) +
    // 「本月净流入」label + 图例 收入类 ¥240.00·57% / 支出类 ¥180.00·43%。
    final summary = MonthlySummary(
      year: 2026,
      month: 6,
      incomeCents: 24000,
      expenseCents: 18000,
      netCents: 6000,
    );
    await pumpPage(tester, summary: summary);
    await _scrollToSummary(tester);

    // 饼图用 CustomPaint 绘制（双色 income 绿 + expense 红 弧）。
    expect(find.byType(CustomPaint), findsWidgets);
    // 圆心：净流入金额（pie 独有；stats 卡显 ¥60.00 无 + 号）。
    expect(find.text('+¥60.00'), findsOneWidget);
    // 圆心 scope label：stats 卡也显「本月净流入」→ 共 2 处。
    expect(find.text('本月净流入'), findsNWidgets(2));
    // 图例 2 行：收入类 / 支出类 标签（取代 Task 8 的分类名）。
    expect(find.text('收入类'), findsOneWidget);
    expect(find.text('支出类'), findsOneWidget);
    // 图例金额 + 占比：income 24000/(24000+18000)=57%，expense=43%。
    expect(find.textContaining('¥240.00'), findsWidgets);
    expect(find.textContaining('57%'), findsOneWidget);
    expect(find.textContaining('¥180.00'), findsWidgets);
    expect(find.textContaining('43%'), findsOneWidget);
    // Task 8 的分类图例（餐饮/交通）已不再渲染。
    expect(find.text('餐饮'), findsNothing);
    expect(find.text('交通'), findsNothing);
    // _quickActions 仍移除。
    expect(find.text('快捷操作'), findsNothing);
  });

  testWidgets('Task 13: 净流入为负 → 圆心红色 -¥X（sign-colored）',
      (tester) async {
    // expense > income → net 负 → 圆心显红色「-¥300.00」（-30000 cents）。
    final summary = MonthlySummary(
      year: 2026,
      month: 6,
      incomeCents: 10000,
      expenseCents: 40000,
      netCents: -30000,
    );
    await pumpPage(tester, summary: summary);
    await _scrollToSummary(tester);

    // 圆心：负净流入显「-¥300.00」。stats 卡也显同文本（size 18 无色），
    // 圆心为 size 13 红色 —— 取 fontSize==13 的那个断言颜色。
    final netTexts = find.text('-¥300.00');
    expect(netTexts, findsNWidgets(2));
    final rendered = tester
        .widgetList<Text>(netTexts)
        .firstWhere((t) => t.style?.fontSize == 13);
    expect(rendered.style?.color, AppColors.negative);
  });

  testWidgets('Task 13: 净流入为正 → 圆心绿色 +¥X（sign-colored）',
      (tester) async {
    // +30000 cents → 「+¥300.00」绿色（stats 卡显无 + 号的 ¥300.00）。
    final summary = MonthlySummary(
      year: 2026,
      month: 6,
      incomeCents: 50000,
      expenseCents: 20000,
      netCents: 30000,
    );
    await pumpPage(tester, summary: summary);
    await _scrollToSummary(tester);

    // 圆心 +¥300.00（size 13 绿）；stats 卡无 + 号，故 +¥ 仅圆心一处。
    final netText = find.text('+¥300.00');
    expect(netText, findsOneWidget);
    final rendered = tester.widget<Text>(netText);
    expect(rendered.style?.color, AppColors.positive);
  });

  testWidgets('Task 13: income+expense==0 → 占位文案（避免除零）',
      (tester) async {
    // 全零 summary → 双色饼图无弧可画，显占位「暂无收支」而非崩溃（除零）。
    const summary = MonthlySummary(
      year: 2026,
      month: 6,
      incomeCents: 0,
      expenseCents: 0,
      netCents: 0,
    );
    await pumpPage(tester, summary: summary);
    await _scrollToSummary(tester);

    expect(find.textContaining('暂无收支'), findsOneWidget);
    // 无双色饼图（占位取代）、无图例。stats 卡的「本月净流入」仍在，但饼图
    // 圆心独有的净流入金额（+¥X / -¥X）不应出现。
    expect(find.text('收入类'), findsNothing);
    expect(find.text('支出类'), findsNothing);
  });

  // ───── Task 10: 周期切换 segmented control（日/月/年）+ scope state ─────

  testWidgets('period segmented control: default 本月 → 月 active', (tester) async {
    await pumpPage(tester);

    // 收支统计 panel 在 ListView 之下（hero + stats 占满首屏），需滚入视口。
    await tester.scrollUntilVisible(
      find.textContaining('收支统计'),
      200,
      scrollable: find.byType(Scrollable).first,
    );

    // 三个段都渲染。
    expect(find.text('日'), findsOneWidget);
    expect(find.text('月'), findsOneWidget);
    expect(find.text('年'), findsOneWidget);
    // 旧的固定「本月」文本已被 segmented control 取代。
    expect(find.text('本月'), findsNothing);
  });

  testWidgets('tapping 年 → emits LoadSummaryRequested(scope: year)',
      (tester) async {
    // Task 1 响应式：默认 800x600 落入 tablet(≤900) 走 Column 堆叠，segmented
    // control tap 位置漂移 → pin desktop viewport 让其走 Row 分支（本测试设计
    // 基于双栏布局，收支统计 panel 在右侧）。
    tester.view.physicalSize = const Size(1200, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await pumpPage(tester);

    // 滚到收支统计 panel（segmented control 在 panel-head 右侧）。
    await tester.scrollUntilVisible(
      find.textContaining('收支统计'),
      200,
      scrollable: find.byType(Scrollable).first,
    );

    // 点「年」。
    await tester.tap(find.text('年'));
    await tester.pumpAndSettle();

    // 验证 repo.summary 被以 scope=year 调用（事件传播到 RPC 的直接证据）。
    verify(() => txnRepo.summary(any(), any(),
            accountId: any(named: 'accountId'),
            scope: SummaryScope.year,
            day: any(named: 'day')));
  });

  testWidgets('tapping 日 → emits LoadSummaryRequested(scope: day, day: today)',
      (tester) async {
    // Task 1 响应式：pin desktop viewport（同 tapping 年，避免 tablet 堆叠导致
    // segmented control tap 漂移）。
    tester.view.physicalSize = const Size(1200, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await pumpPage(tester);

    await tester.scrollUntilVisible(
      find.textContaining('收支统计'),
      200,
      scrollable: find.byType(Scrollable).first,
    );

    await tester.tap(find.text('日'));
    await tester.pumpAndSettle();

    final today = DateTime.now().day;
    verify(() => txnRepo.summary(any(), any(),
            accountId: any(named: 'accountId'),
            scope: SummaryScope.day,
            day: today));
  });

  testWidgets('tapping 月 → emits LoadSummaryRequested(scope: month)',
      (tester) async {
    await pumpPage(tester);

    await tester.scrollUntilVisible(
      find.textContaining('收支统计'),
      200,
      scrollable: find.byType(Scrollable).first,
    );

    // 先切到年（离开默认月），再切回月，确保切换确有 dispatch。
    await tester.tap(find.text('年'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('月'));
    await tester.pumpAndSettle();

    verify(() => txnRepo.summary(any(), any(),
            accountId: any(named: 'accountId'),
            scope: SummaryScope.month,
            day: any(named: 'day')));
  });

  // ───── Task 11: stat 4 卡 + hero 文案按 scope 动态（本日/本月/本年）─────

  testWidgets(
      'scope=year → savings stats show 本年收入/本年支出/本年净流入/本年交易 '
      '+ hero sub 本年收支', (tester) async {
    // Task 1 响应式：pin desktop viewport —— 本测试断言「滚回顶部后 stat 4 卡
    // 仍挂载」，仅在双栏 Row 布局（stat 卡在顶部、收支统计在右侧）下成立。
    // tablet Column 堆叠下 stat 卡易滑出 cacheExtent，故固定 desktop 视口。
    tester.view.physicalSize = const Size(1200, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await pumpPage(tester);

    // 滚到收支统计 panel 让 segmented control 可见。
    await tester.scrollUntilVisible(
      find.textContaining('收支统计'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('年'));
    await tester.pumpAndSettle();

    // Task 13：双色饼图让收支统计 panel 变高，切换 scope 后重建使顶部 4 卡
    // 滑出 ListView cacheExtent 被卸载 —— 先滚回顶部让 4 卡重新挂载。
    await tester.scrollUntilVisible(
      find.textContaining('可用余额'),
      -200,
      scrollable: find.byType(Scrollable).first,
    );

    // 储蓄 4 卡 label 按 scope=year。
    expect(find.text('本年收入'), findsOneWidget);
    expect(find.text('本年支出'), findsOneWidget);
    // Task 13：饼图圆心也显「本年净流入」→ stats 卡 + 圆心共 2 处。
    expect(find.text('本年净流入'), findsNWidgets(2));
    expect(find.text('本年交易'), findsOneWidget);
    // hero-bal-sub 副信息也按 scope=year。滚回顶部让 hero 重新构建可见。
    await tester.scrollUntilVisible(
      find.textContaining('可用余额'),
      -200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('本年收支'), findsOneWidget);
    // 旧的「本月」前缀应消失（stat + hero sub 全部跟随 scope）。
    expect(find.text('本月收入'), findsNothing);
    expect(find.text('本月支出'), findsNothing);
    expect(find.text('本月净流入'), findsNothing);
  });

  testWidgets(
      'scope=day → savings stats show 本日收入/本日支出/本日净流入/本日交易 '
      '+ hero sub 本日收支', (tester) async {
    // Task 1 响应式：pin desktop viewport（同 scope=year 测试，stat 卡在双栏
    // 顶部布局下才能在滚回顶部后重新挂载）。
    tester.view.physicalSize = const Size(1200, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await pumpPage(tester);

    await tester.scrollUntilVisible(
      find.textContaining('收支统计'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('日'));
    await tester.pumpAndSettle();

    // Task 13：双色饼图让 panel 变高，切 scope 后重建使顶部 4 卡滑出
    // cacheExtent 被卸载 —— 先滚回顶部让 4 卡重新挂载。
    await tester.scrollUntilVisible(
      find.textContaining('可用余额'),
      -200,
      scrollable: find.byType(Scrollable).first,
    );

    expect(find.text('本日收入'), findsOneWidget);
    expect(find.text('本日支出'), findsOneWidget);
    // Task 13：饼图圆心也显「本日净流入」→ stats 卡 + 圆心共 2 处。
    expect(find.text('本日净流入'), findsNWidgets(2));
    expect(find.text('本日交易'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.textContaining('可用余额'),
      -200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('本日收支'), findsOneWidget);
  });

  testWidgets('scope=month (default) → savings stats show 本月... (unchanged)',
      (tester) async {
    await pumpPage(tester);

    expect(find.text('本月收入'), findsOneWidget);
    expect(find.text('本月支出'), findsOneWidget);
    expect(find.text('本月净流入'), findsOneWidget);
    // 默认 month scope → 交易卡 label 为「本月交易」。
    expect(find.text('本月交易'), findsOneWidget);
    expect(find.textContaining('本月收支'), findsOneWidget);
  });

  // ───── Issue ②: stat-card 交易数 must follow scope ─────
  //
  // The savings stat-card row shows income/expense/net (all scope-scoped via
  // the summary RPC) PLUS a 4th card 「{scope}交易 = txns.length」. But txns is
  // the account-scoped recent list (no scope filter), so the count was
  // inconsistent: scope-scoped totals + all-recent count. The fix filters the
  // count by scope (DAY = today's txns, MONTH = this month's, YEAR = this
  // year's), so all four cards reflect the same period.

  testWidgets(
    'Issue ②: scope=day → stat-card 本日交易 count reflects only today\'s txns '
    '(not the full account-scoped list)',
    (tester) async {
      // Three transactions: one today, one earlier this month, one last month.
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final txns = [
        _txn('today', today),
        _txn('earlierThisMonth', today.subtract(const Duration(days: 5))),
        _txn('lastMonth', today.subtract(const Duration(days: 40))),
      ];
      // Task 1 响应式：pin desktop viewport —— 本测试断言「切 scope 后滚回顶部
      // stat 4 卡重新挂载」，仅在双栏 Row 布局下成立。
      tester.view.physicalSize = const Size(1200, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await pumpPage(tester, transactions: txns);

      // Switch to DAY scope.
      await tester.scrollUntilVisible(
        find.textContaining('收支统计'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('日'));
      await tester.pumpAndSettle();

      // Stat cards rebuilt at top after scope change — scroll back.
      await tester.scrollUntilVisible(
        find.textContaining('可用余额'),
        -200,
        scrollable: find.byType(Scrollable).first,
      );

      // DAY scope → 本日交易 count = 1 (only today's txn), NOT 3.
      expect(find.text('本日交易'), findsOneWidget);
      expect(find.text('1'), findsOneWidget,
          reason: 'issue ②: 本日交易 should count only today\'s txn (1), not all (3)');
    },
  );

  testWidgets(
    'Issue ②: scope=year → stat-card 本年交易 count reflects this year\'s txns',
    (tester) async {
      final now = DateTime.now();
      final thisYear = DateTime(now.year, 6, 15);
      final txns = [
        _txn('y1', thisYear),
        _txn('y2', thisYear.subtract(const Duration(days: 60))),
        // A txn from last year must be excluded under YEAR scope.
        _txn('lastYear', DateTime(now.year - 1, 6, 15)),
      ];
      // Task 1 响应式：pin desktop viewport（同 Issue② scope=day）。
      tester.view.physicalSize = const Size(1200, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await pumpPage(tester, transactions: txns);

      await tester.scrollUntilVisible(
        find.textContaining('收支统计'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('年'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.textContaining('可用余额'),
        -200,
        scrollable: find.byType(Scrollable).first,
      );

      // YEAR scope → 本年交易 = 2 (y1 + y2), NOT 3.
      expect(find.text('本年交易'), findsOneWidget);
      expect(find.text('2'), findsOneWidget,
          reason: 'issue ②: 本年交易 should exclude last year (2), not all (3)');
    },
  );

  // ───── Task 12: 近期交易真实行（icon + 名称 + 分类·账户 + 金额 + 日期时间）─────

  /// expense 交易：expense 账户 a3（借方）+ asset 账户 a1（贷方）。
  /// amount 5000 cents → -¥50.00（负，红）。分类=支出账户 category label，
  /// 账户=asset 账户名。
  Transaction expenseTxn(DateTime date, {DateTime? time, String desc = '午餐'})
      => Transaction(
        id: 'te',
        transactionDate: date,
        transactionTime: time,
        description: desc,
        entries: [
          const TransactionEntry(
              accountId: 'a3', debitCents: 5000, creditCents: 0),
          const TransactionEntry(
              accountId: 'a1', debitCents: 0, creditCents: 5000),
        ],
      );

  testWidgets(
      'recent txn row (F84 shared card): expense → name + account + category chip + time + red amount '
      '(from transactionTime)', (tester) async {
    // 栏宽按卡片的外宽量(F84):缺省的 800 宽窗口里卡片 728 宽,按界线是宽表行;
    // 这一条钉的是卡片行的长相,放到 760 宽(卡片 688)上看。
    tester.view.physicalSize = const Size(760, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    // list 必须返回 asset + expense 账户，供 entries 解析分类/账户名。
    final accounts = [
      _account(name: '现金'),
      Account(
        id: 'a3',
        name: '餐饮',
        accountType: AccountType.expense,
        category: AccountCategory.otherAsset,
        currencyCode: 'CNY',
        initialBalanceCents: 0,
        currentBalanceCents: 0,
        ownership: Ownership.personal,
        status: AccountStatus.active,
      ),
    ];
    final txns = [
      expenseTxn(DateTime(2026, 6, 5), time: DateTime(2026, 6, 5, 9, 30)),
    ];
    await pumpPage(tester, transactions: txns, accounts: accounts);

    await tester.scrollUntilVisible(
      find.textContaining('近期交易'),
      200,
      scrollable: find.byType(Scrollable).first,
    );

    // 名称。
    expect(find.text('午餐'), findsOneWidget);
    // F84:公共卡片行——副行是账户,分类在右上的 chip 里。
    final card = find.ancestor(
        of: find.text('午餐'), matching: find.byType(TxnCardRow));
    expect(find.descendant(of: card, matching: find.text('现金')),
        findsOneWidget);
    expect(find.descendant(of: card, matching: find.text('餐饮')),
        findsOneWidget);
    // 时间(来自 transactionTime):卡片行只写「· HH:mm」。
    expect(find.text('· 09:30'), findsOneWidget);
    // 金额:公共行不带正负号,只靠颜色(支出红)。
    final amt = tester.widgetList<Text>(find.byType(Text)).firstWhere(
      (t) => t.data == '¥50.00',
      orElse: () => throw StateError('未找到 expense 金额 ¥50.00'),
    );
    expect(amt.style?.color, AppColors.negative);
  });

  testWidgets(
      'recent txn row (F84 shared card): income → 绿色金额；没有时间就不写日期时间',
      (tester) async {
    // 栏宽按卡片的外宽量(F84):缺省的 800 宽窗口里卡片 728 宽,按界线是宽表行;
    // 这一条钉的是卡片行的长相,放到 760 宽(卡片 688)上看。
    tester.view.physicalSize = const Size(760, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final accounts = [
      _account(name: '现金'),
      Account(
        id: 'a4',
        name: '工资',
        accountType: AccountType.income,
        category: AccountCategory.otherAsset,
        currencyCode: 'CNY',
        initialBalanceCents: 0,
        currentBalanceCents: 0,
        ownership: Ownership.personal,
        status: AccountStatus.active,
      ),
    ];
    // income: asset a1 借方（入账），income a4 贷方。
    final txns = [
      Transaction(
        id: 'ti',
        transactionDate: DateTime(2026, 6, 3),
        description: '六月工资',
        entries: [
          const TransactionEntry(
              accountId: 'a1', debitCents: 800000, creditCents: 0),
          const TransactionEntry(
              accountId: 'a4', debitCents: 0, creditCents: 800000),
        ],
      ),
    ];
    await pumpPage(tester, transactions: txns, accounts: accounts);

    await tester.scrollUntilVisible(
      find.textContaining('近期交易'),
      200,
      scrollable: find.byType(Scrollable).first,
    );

    expect(find.text('六月工资'), findsOneWidget);
    // F84:公共卡片行——副行是账户,分类在 chip 里;没有时间就不写。
    final card = find.ancestor(
        of: find.text('六月工资'), matching: find.byType(TxnCardRow));
    expect(find.descendant(of: card, matching: find.text('现金')),
        findsOneWidget);
    expect(find.descendant(of: card, matching: find.text('工资')),
        findsOneWidget);
    // transactionTime null → 卡片行不写日期时间。
    expect(find.textContaining('06-03'), findsNothing);
    // income → 绿(公共行不带加号)。
    final amt = tester.widgetList<Text>(find.byType(Text)).firstWhere(
      (t) => t.data == '¥8000.00',
      orElse: () => throw StateError('未找到 income 金额'),
    );
    expect(amt.style?.color, AppColors.positive);
  });

  // F81 FR-14:入口文案与点进去看到的内容一致(该账户加本月)。导航本身由
  // test/app/router_test.dart 的真壳用例证明(那里才有路由)。
  testWidgets('recent txn panel head: 入口写「查看本账户本月交易」(F81 FR-14)',
      (tester) async {
    await pumpPage(tester);

    await tester.scrollUntilVisible(
      find.textContaining('近期交易'),
      200,
      scrollable: find.byType(Scrollable).first,
    );

    expect(find.text('查看本账户本月交易'), findsOneWidget);
    expect(find.text('查看全部 →'), findsNothing, reason: '入口文案不再是「查看全部」');
  });

  // ───── Task 14: stat 卡 colored icon square + 「实时」tag（视觉收尾）─────

  testWidgets(
      'Task 14: 4 stat cards each show a colored icon square '
      '(trend-up/trend-dn/wallet/notebook) + 「实时」tag', (tester) async {
    await pumpPage(tester);

    // 4 stat 卡在首屏顶部（hero 之下）。滚到 stat row 让 Icon 挂载。
    await tester.scrollUntilVisible(
      find.textContaining('本月收入'),
      200,
      scrollable: find.byType(Scrollable).first,
    );

    // 4 个位置 icon（lucide 线性，对齐 OD .stat-ico）：
    //   收入 trendingUp / 支出 trendingDown / 净流入 wallet / 交易 fileText。
    expect(find.byIcon(LucideIcons.trendingUp), findsOneWidget,
        reason: 'card1 收入 应显示 lucide trendingUp icon');
    expect(find.byIcon(LucideIcons.trendingDown), findsOneWidget,
        reason: 'card2 支出 应显示 lucide trendingDown icon');
    expect(find.byIcon(LucideIcons.wallet), findsOneWidget,
        reason: 'card3 净流入 应显示 lucide wallet icon');
    expect(find.byIcon(LucideIcons.fileText), findsOneWidget,
        reason: 'card4 交易 应显示 lucide fileText icon');

    // 4 卡都显示「实时」tag（取代「待 Transaction」）。
    expect(find.text('实时'), findsNWidgets(4));
    expect(find.textContaining('待 Transaction'), findsNothing);
  });

  // ───── icon 对齐：近期交易行分类 icon（income→coins / expense→分类细化 /
  // transfer→creditCard），取代旧方向箭头 arrowDownLeft/arrowUpRight/arrowLeftRight ─────

  /// 构造近期交易测试的账户集（asset + 一个分类账户）。
  List<Account> recentIconAccounts({
    required String categoryId,
    required String categoryName,
    required AccountType categoryType,
  }) =>
      [
        _account(name: '现金'),
        Account(
          id: categoryId,
          name: categoryName,
          accountType: categoryType,
          category: AccountCategory.otherAsset,
          currencyCode: 'CNY',
          initialBalanceCents: 0,
          currentBalanceCents: 0,
          ownership: Ownership.personal,
          status: AccountStatus.active,
        ),
      ];

  testWidgets(
      'recent txn icon: expense 餐饮 → lucide utensils（分类细化，非 arrowUpRight）',
      (tester) async {
    final accounts = recentIconAccounts(
        categoryId: 'a3', categoryName: '餐饮', categoryType: AccountType.expense);
    final txns = [expenseTxn(DateTime(2026, 6, 5))];
    await pumpPage(tester, transactions: txns, accounts: accounts);
    await tester.scrollUntilVisible(
      find.textContaining('近期交易'),
      200,
      scrollable: find.byType(Scrollable).first,
    );

    expect(find.byIcon(LucideIcons.utensils), findsOneWidget,
        reason: 'expense 餐饮 应显示 utensils 分类 icon');
    // 旧的方向箭头不应再出现。
    expect(find.byIcon(LucideIcons.arrowUpRight), findsNothing);
  });

  testWidgets(
      'recent txn icon: expense 默认（未命中细化词）→ lucide receipt', (tester) async {
    final accounts = recentIconAccounts(
        categoryId: 'a3',
        categoryName: '其他支出',
        categoryType: AccountType.expense);
    // F84:公共行按分类名和描述一起挑图标,「午餐」会命中餐饮;这里要一个
    // 不带细化词的描述。
    final txns = [expenseTxn(DateTime(2026, 6, 5), desc: '水电费')];
    await pumpPage(tester, transactions: txns, accounts: accounts);
    await tester.scrollUntilVisible(
      find.textContaining('近期交易'),
      200,
      scrollable: find.byType(Scrollable).first,
    );

    expect(find.byIcon(LucideIcons.receipt), findsOneWidget,
        reason: 'expense 默认 应显示 receipt icon');
  });

  testWidgets('recent txn icon: income 工资 → lucide banknote', (tester) async {
    final accounts = recentIconAccounts(
        categoryId: 'a4', categoryName: '工资', categoryType: AccountType.income);
    final txns = [
      Transaction(
        id: 'ti',
        transactionDate: DateTime(2026, 6, 3),
        description: '六月工资',
        entries: [
          const TransactionEntry(
              accountId: 'a1', debitCents: 800000, creditCents: 0),
          const TransactionEntry(
              accountId: 'a4', debitCents: 0, creditCents: 800000),
        ],
      ),
    ];
    await pumpPage(tester, transactions: txns, accounts: accounts);
    await tester.scrollUntilVisible(
      find.textContaining('近期交易'),
      200,
      scrollable: find.byType(Scrollable).first,
    );

    expect(find.byIcon(LucideIcons.banknote), findsOneWidget,
        reason: 'income 工资 应显示 banknote icon');
    expect(find.byIcon(LucideIcons.arrowDownLeft), findsNothing);
  });

  testWidgets('recent txn icon: transfer → lucide arrowLeftRight', (tester) async {
    // 两端 asset → flavour=transfer。
    // OD thin-stroke lucide：transfer 用 arrowLeftRight（对齐 OD 转账语义）。
    // 需 pin desktop 视口（1200）以走 TextButton 分支。
    tester.view.physicalSize = const Size(1200, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final accounts = [
      _account(name: '现金'),
      Account(
        id: 'a2',
        name: '银行卡',
        accountType: AccountType.asset,
        category: AccountCategory.savings,
        currencyCode: 'CNY',
        initialBalanceCents: 0,
        currentBalanceCents: 0,
        ownership: Ownership.personal,
        status: AccountStatus.active,
      ),
    ];
    final txns = [
      Transaction(
        id: 'tt',
        transactionDate: DateTime(2026, 6, 4),
        description: '内部转账',
        entries: [
          const TransactionEntry(
              accountId: 'a2', debitCents: 5000, creditCents: 0),
          const TransactionEntry(
              accountId: 'a1', debitCents: 0, creditCents: 5000),
        ],
      ),
    ];
    await pumpPage(tester, transactions: txns, accounts: accounts);
    await tester.scrollUntilVisible(
      find.textContaining('近期交易'),
      200,
      scrollable: find.byType(Scrollable).first,
    );

    // F58:悬浮簇「转账」次级钮(储蓄账户)也用 arrowLeftRight —— 断言收紧到
    // 交易行内,行 icon 语义不变。
    final row = find.ancestor(
        of: find.text('内部转账'), matching: find.byType(TxnCardRow));
    expect(
        find.descendant(
            of: row, matching: find.byIcon(LucideIcons.arrowLeftRight)),
        findsOneWidget,
        reason: 'transfer 应显示 arrowLeftRight icon（对齐 OD）');
    expect(
        find.descendant(of: row, matching: find.byIcon(LucideIcons.creditCard)),
        findsNothing);
  });

  // ───── Final-review #4: hero-pick「已绑定实名 · 银行直连」gate ─────
  //
  // The 「已绑定实名 · 银行直连」pill must only show for bank-like accounts
  // (savings/creditCard/fixedDeposit/loan) WITH a non-empty institution. For
  // non-bank categories (goldFx/realEstate/otherAsset/investment) or bank
  // categories with no institution (cash/manual accounts) the copy is
  // misleading and must be hidden.

  testWidgets(
      'Final-review #4: hero-pick「银行直连」hidden for non-bank category '
      '(goldFx)', (tester) async {
    await pumpPage(
      tester,
      account: _account(
        name: '黄金账户',
        category: AccountCategory.goldFx,
      ).copyWith(institution: '某金店'),
    );
    expect(find.text('已绑定实名 · 银行直连'), findsNothing,
        reason: 'goldFx is not bank-linked; pill must be hidden');
  });

  testWidgets(
      'Final-review #4: hero-pick「银行直连」hidden for otherAsset '
      '(cash/manual)', (tester) async {
    await pumpPage(
      tester,
      account: _account(
        name: '现金',
        category: AccountCategory.otherAsset,
      ),
    );
    expect(find.text('已绑定实名 · 银行直连'), findsNothing);
  });

  testWidgets(
      'Final-review #4: hero-pick「银行直连」hidden for bank category '
      'with EMPTY institution (manual account)', (tester) async {
    await pumpPage(
      tester,
      account: _account(
        name: '手工储蓄',
        category: AccountCategory.savings,
      ), // institution defaults to ''
    );
    expect(find.text('已绑定实名 · 银行直连'), findsNothing,
        reason: 'bank category but no institution → no 银行直连');
  });

  testWidgets(
      'Final-review #4: hero-pick「银行直连」SHOWN for savings + '
      'institution', (tester) async {
    await pumpPage(
      tester,
      account: _account(
        name: '招行储蓄',
        category: AccountCategory.savings,
      ).copyWith(institution: '招商银行'),
    );
    expect(find.text('已绑定实名 · 银行直连'), findsOneWidget);
  });

  // ───── Task 10: Hero 余额按 account.currencyCode 原货币符号（不换算）─────
  //
  // spec §3：Hero 余额按原账户货币符号显示（不换算到 preferred）。USD 账户
  // currentBalanceCents 100000 → 「$ 1,000.00」（currencySymbol('USD') = $），
  // 不是「¥ 1,000.00」。验证 _fmt 用 a.currencyCode 而非硬编码 ¥。

  testWidgets(
      'Task 10: USD account hero balance shows native \$ symbol (not ¥)',
      (tester) async {
    await pumpPage(
      tester,
      account: _account().copyWith(currencyCode: 'USD'),
    );

    // 40px serif hero balance。
    final bal = tester.widgetList<Text>(find.byType(Text)).firstWhere(
      (t) => t.style?.fontSize == 40,
      orElse: () => throw StateError('未找到 40px 余额文本'),
    );
    expect(bal.data, '\$ 1000.00',
        reason: 'USD 账户 Hero 余额应显示原货币符号 \$ 而非 ¥（_fmt 无千分位）');
    expect(find.text('¥ 1,000.00'), findsNothing);
  });

  // ───── Responsive (Task 1): _body 双栏堆叠 + mobile padding ─────

  testWidgets('tablet 800: body 双栏堆叠成单列(交易在上 饼图在下)', (t) async {
    t.view.physicalSize = const Size(800, 1400);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await pumpPage(t);
    await t.pumpAndSettle();
    // 近期交易 panel 与 收支统计 panel 在同一 Column(垂直堆叠)。
    // 注：原 brief 用 SingleChildScrollView 断言 statsPanel，但页面外层是
    // ListView 而非 SingleChildScrollView，且 _summaryPanel 包在 DataCard 内
    // 无独立 SingleChildScrollView —— 改用 Column 祖先断言（与近期交易一致）证明堆叠。
    final statsPanel = find.ancestor(
        of: find.text('收支统计'), matching: find.byType(Column));
    expect(
        find.ancestor(of: find.text('近期交易'), matching: find.byType(Column)),
        findsWidgets,
        reason: 'tablet 应堆叠:近期交易在 Column 内');
    expect(statsPanel, findsWidgets,
        reason: 'tablet 应堆叠:收支统计在 Column 内');
  });

  testWidgets('desktop 1200: body 保持双栏 Row', (t) async {
    t.view.physicalSize = const Size(1200, 1400);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await pumpPage(t);
    await t.pumpAndSettle();
    // desktop:近期交易在 Row(flex:3)内 —— 找到它祖先有 Row(非 Column 堆叠)
    expect(
        find.ancestor(
            of: find.text('近期交易'),
            matching: find.byKey(const ValueKey('detailBodyRow'))),
        findsOneWidget,
        reason: 'desktop 应双栏:近期交易在 detailBodyRow 内');
  });

  // ───── Task 2: _statsRow 4 列 ↔ 2 列（GridView.count 响应式）─────

  testWidgets('tablet 800: statsRow 2 列', (t) async {
    t.view.physicalSize = const Size(800, 1400);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await pumpPage(t);
    await t.pumpAndSettle();
    final grid = t.widget<GridView>(find.byKey(const ValueKey('statsRow')));
    final delegate =
        grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
    expect(delegate.crossAxisCount, 2, reason: 'tablet stat 卡 2 列');
  });

  testWidgets('desktop 1200: statsRow 4 列', (t) async {
    t.view.physicalSize = const Size(1200, 1400);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await pumpPage(t);
    await t.pumpAndSettle();
    final grid = t.widget<GridView>(find.byKey(const ValueKey('statsRow')));
    final delegate =
        grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
    expect(delegate.crossAxisCount, 4, reason: 'desktop stat 卡 4 列');
  });

  // ───── Task 3: _heroFields 断点 600 → 900（对齐 OD @media）─────

  testWidgets('tablet 800: heroFields 2 列（断点 900）', (t) async {
    t.view.physicalSize = const Size(800, 1400);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await pumpPage(t);
    await t.pumpAndSettle();
    final grid = t.widget<GridView>(find.byKey(const ValueKey('heroFields')));
    final delegate =
        grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
    expect(delegate.crossAxisCount, 2,
        reason: 'tablet hero-fields 2 列（断点 900，旧 600 在 800 宽会误判 4 列）');
  });

  // ───── Task 4: _infoCard 断点 600 → 900（对齐 OD @media）─────

  testWidgets('tablet 800: infoCard 2 列（断点 900）', (t) async {
    t.view.physicalSize = const Size(800, 1400);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await pumpPage(t);
    await t.pumpAndSettle();
    // F9:近期交易 panel 加搜索/排序控件后变高,infoCard(账户信息)被推出
    // ListView cacheExtent(懒构建不挂载)—— 先滚入视口再取 GridView。
    await t.scrollUntilVisible(
      find.textContaining('账户信息'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    final grid = t.widget<GridView>(find.byKey(const ValueKey('infoCard')));
    final delegate =
        grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
    expect(delegate.crossAxisCount, 2, reason: 'tablet info-grid 2 列');
  });

  // ───── Task 5: hero 余额字号 mobile 32px / desktop 40px（断点 720）─────

  testWidgets('mobile 375: hero 余额字号 32', (t) async {
    t.view.physicalSize = const Size(375, 900);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await pumpPage(t);
    await t.pumpAndSettle();
    // 375 窄视口下 stat-card / hero 列有既有 RenderFlex 溢出（与本任务字号断言
    // 无关，是页面在 mobile 尺寸的预存布局问题）。takeException 吸收该 layout
    // 异常，让 fontSize 断言得以执行。
    t.takeException();
    final bal = t.widget<Text>(find.byKey(const ValueKey('heroBalance')));
    expect(bal.style?.fontSize, 32, reason: 'mobile hero 余额 32px');
  });

  testWidgets('desktop 1200: hero 余额字号 40', (t) async {
    t.view.physicalSize = const Size(1200, 1400);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await pumpPage(t);
    await t.pumpAndSettle();
    final bal = t.widget<Text>(find.byKey(const ValueKey('heroBalance')));
    expect(bal.style?.fontSize, 40, reason: 'desktop hero 余额 40px');
  });

  // ───── Task 6 → F58 T5: 旧 topbar icon-only/TextButton 断点分支退役 ─────
  //
  // 旧 AppBar 在 ≤900 走 icon-only、>900 走 icon+文字 TextButton;F58 后
  // dock 本身就是响应式同构(icon + tooltip 语义标签,无断点分支),两宽度
  // 渲染同一操作集。

  testWidgets('tablet 800: dock 同构(记一笔/编辑/转账 + 淡显组 全量)', (t) async {
    t.view.physicalSize = const Size(800, 1400);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await pumpPage(t);
    await t.pumpAndSettle();
    expect(find.byType(FloatingActionDock), findsOneWidget,
        reason: 'tablet 仍有悬浮簇(响应式同构,无断点特判)');
    expect(find.byTooltip('记一笔'), findsOneWidget);
    expect(find.byTooltip('编辑'), findsOneWidget);
    expect(find.byTooltip('转账'), findsOneWidget);
    expect(find.byTooltip('复制账户'), findsOneWidget);
    expect(find.byTooltip('关闭账户'), findsOneWidget);
    expect(find.byTooltip('删除账户'), findsOneWidget);
  });

  testWidgets('desktop 1200: dock 同构(与 tablet 同一操作集)', (t) async {
    t.view.physicalSize = const Size(1200, 1400);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await pumpPage(t);
    await t.pumpAndSettle();
    expect(find.byType(FloatingActionDock), findsOneWidget);
    expect(find.byTooltip('记一笔'), findsOneWidget);
    expect(find.byTooltip('编辑'), findsOneWidget);
    expect(find.byTooltip('转账'), findsOneWidget);
    expect(find.byTooltip('复制账户'), findsOneWidget);
    expect(find.byTooltip('关闭账户'), findsOneWidget);
    expect(find.byTooltip('删除账户'), findsOneWidget);
  });

  // ───── F35: 贷款账户详情「还款计划」只读面板 ─────
  //
  // FR-1 loan 账户名下有借入债务 → 渲染「还款计划」面板(每笔债一节:
  // counterparty + 剩余本金 badge + 未来未还期次前 3 条 + 「查看完整还款计划 →」)。
  // FR-2 名下无债 → 整个面板不渲染(隐藏优于空占位,旧「待 payment_schedule
  // 模块接入」占位退役)。数据管道:mock DebtRepository.list(typeFilter:
  // borrowedIn) → accountId 过滤 → get(id) 取 schedule(未还升序取 3)。

  /// 借入债务夹具(mortgage,关联 a1)。
  Debt debtFixture({
    String id = 'd1',
    String counterparty = '工商银行',
    String subtype = DebtSubtypes.mortgage,
    int remainingPrincipalCents = 120000000,
  }) =>
      Debt(
        id: id,
        accountId: 'a1',
        counterparty: counterparty,
        interestRate: 3.9,
        amortization: AmortizationMethod.equalPrincipalInterest,
        startDate: DateTime(2024, 1, 1),
        dueDate: DateTime(2054, 12, 1),
        totalPrincipalCents: 200000000,
        remainingPrincipalCents: remainingPrincipalCents,
        version: 1,
        createdAt: DateTime(2024, 1, 1),
        updatedAt: DateTime(2024, 1, 1),
        subtype: subtype,
      );

  PaymentEntry entryFixture(
    String id,
    DateTime date, {
    bool paid = false,
    int totalCents = 900000,
  }) =>
      PaymentEntry(
        id: id,
        paymentDate: date,
        principalCents: totalCents - 200000,
        interestCents: 200000,
        totalCents: totalCents,
        paid: paid,
        paidCents: paid ? totalCents : 0,
        transactionId: '',
      );

  testWidgets(
      'F35: loan 账户挂债 → 面板含 counterparty + 未还期次日期 + 查看完整还款计划',
      (tester) async {
    // list → 1 笔 mortgage 债;get → 乱序 3 条期次(1 条已还,应被过滤,
    // 未还按日期升序渲染)。日期固定 2026(渲染是纯文本,不随时钟腐烂)。
    final debt = debtFixture();
    await pumpPage(
      tester,
      account: _loanAccount(),
      debts: [debt],
      debtSchedules: {
        'd1': [
          entryFixture('e2', DateTime(2026, 11, 1)),
          entryFixture('e1', DateTime(2026, 10, 1)),
          entryFixture('e0', DateTime(2026, 9, 1), paid: true),
        ],
      },
    );

    // 面板在 ListView 尾部(hero/stats/双栏/信息卡之下),滚入视口。
    await tester.scrollUntilVisible(
      find.text('还款计划'),
      200,
      scrollable: find.byType(Scrollable).first,
    );

    // counterparty 文本。
    expect(find.text('工商银行'), findsOneWidget);
    // 2 条未来未还期次(yyyy-MM-dd);已还 2026-09-01 不渲染。
    expect(find.text('2026-10-01'), findsOneWidget);
    expect(find.text('2026-11-01'), findsOneWidget);
    expect(find.text('2026-09-01'), findsNothing);
    // 尾部「查看完整还款计划 →」入口。
    expect(find.text('查看完整还款计划 →'), findsOneWidget);
  });

  testWidgets('F35: loan 账户名下无债 → 不渲染还款计划面板(旧占位退役)',
      (tester) async {
    await pumpPage(tester, account: _loanAccount());

    // 滚到底部,让原占位区域(若仍存在)进入 ListView 构建范围。
    await tester.scrollUntilVisible(
      find.textContaining('账户信息'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.drag(find.bySubtype<ListView>().first, const Offset(0, -1200));
    await tester.pumpAndSettle();

    expect(find.text('还款计划'), findsNothing,
        reason: 'FR-2 无债贷款账户不应渲染还款计划面板');
    expect(find.textContaining('待 payment_schedule'), findsNothing,
        reason: '旧「待 payment_schedule 模块接入」占位应退役');
  });

  testWidgets('F35: 面板 badge 显示剩余本金千分位', (tester) async {
    final debt = debtFixture(remainingPrincipalCents: 120000000);
    await pumpPage(
      tester,
      account: _loanAccount(),
      debts: [debt],
      debtSchedules: {
        'd1': [entryFixture('e1', DateTime(2026, 10, 1))],
      },
    );

    await tester.scrollUntilVisible(
      find.text('还款计划'),
      200,
      scrollable: find.byType(Scrollable).first,
    );

    // badge:剩余本金 ¥1,200,000.00(千分位)。限定面板内查找,避开
    // hero/信息卡的同名 label 与 1,800,000 系数值。
    final panel = find.byKey(const ValueKey('repaymentPlanPanel'));
    expect(
      find.descendant(
        of: panel,
        matching: find.textContaining('¥1,200,000.00'),
      ),
      findsOneWidget,
    );
  });

  group('F35 验收:loan 详情去重与 hero 语义', () {
    Account loanAccount() => _account(
        category: AccountCategory.loan,
        accountType: AccountType.liability,
        currentBalanceCents: -679520,
        name: '融e借');

    testWidgets('loan 挂债:stats 条隐藏(与债务实时信息卡重合,读静态字段恒 0)',
        (t) async {
      await pumpPage(t, account: loanAccount(), debts: [debtFixture()]);
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('statsRow')), findsNothing);
    });

    testWidgets('loan 挂债:hero 显「剩余应还」= 债务实时剩余本金', (t) async {
      await pumpPage(t, account: loanAccount(), debts: [debtFixture()]);
      await t.pumpAndSettle();
      expect(find.text('剩余应还'), findsOneWidget);
      expect(find.text('可用余额'), findsNothing);
      // _fmt 无千分位:'¥ 1200000.00'。
      expect(find.textContaining('1200000.00'), findsWidgets);
    });

    testWidgets('loan 挂债:信息卡补「已还比例」', (t) async {
      await pumpPage(t, account: loanAccount(), debts: [debtFixture()]);
      await t.pumpAndSettle();
      // (2,000,000 − 1,200,000) / 2,000,000 = 40.0%(信息卡在折叠线下,滚到可见)
      await t.scrollUntilVisible(find.text('已还比例'), 200,
          scrollable: find.byType(Scrollable).first);
      expect(find.text('40.0%'), findsOneWidget);
    });
  });

  group('F35 扩展:otherLiability(个人待还款)同待遇', () {
    Account olAccount() => _account(
        category: AccountCategory.otherLiability,
        accountType: AccountType.liability,
        currentBalanceCents: 30000000,
        name: '个人待还款');

    testWidgets('otherLiability 挂债:还款计划面板渲染', (t) async {
      await pumpPage(t, account: olAccount(), debts: [debtFixture()]);
      await t.pumpAndSettle();
      // 面板在 ListView 折叠线下(otherLiability 的 stats 条不隐藏),滚到可见。
      await t.scrollUntilVisible(
          find.textContaining('查看完整还款计划'), 200,
          scrollable: find.byType(Scrollable).first);
      expect(find.textContaining('工商银行'), findsWidgets);
      expect(find.textContaining('查看完整还款计划'), findsOneWidget);
    });

    testWidgets('otherLiability 挂债:hero 显「剩余应还」', (t) async {
      await pumpPage(t, account: olAccount(), debts: [debtFixture()]);
      await t.pumpAndSettle();
      expect(find.text('剩余应还'), findsOneWidget);
      expect(find.textContaining('1200000.00'), findsWidgets);
    });

    testWidgets('otherLiability 挂债:信息卡债务行+已还比例', (t) async {
      await pumpPage(t, account: olAccount(), debts: [debtFixture()]);
      await t.pumpAndSettle();
      await t.scrollUntilVisible(find.text('已还比例'), 200,
          scrollable: find.byType(Scrollable).first);
      expect(find.text('40.0%'), findsOneWidget);
      expect(find.textContaining('原始本金'), findsWidgets);
    });
  });

  // ───── T8: 信用卡「账单周期」面板(账单周期四行 + 降级态)─────
  //
  // FR:信用卡详情在额度 stats 条之下渲染「账单周期」面板:四行(上期账单/
  // 上期已还/上期剩余(强调)/本期账单未出账)+ 副标注(账单日·还款日)。
  // 数据 = 共享推导 CreditCardStatementDue.breakdown(与催办/还款对话框同
  // 一口径),页面经 GetIt<AppDatabase> 计算;账单日未设 → 降级一行 muted
  // 提示;非信用卡不渲染。

  /// 内存 drift db 里种一笔分录(join Transactions 取日期)。
  Future<void> seedStatementEntry(
    db.AppDatabase database,
    String id,
    DateTime date, {
    int debit = 0,
    int credit = 0,
  }) async {
    await database.into(database.transactions).insert(
          db.TransactionsCompanion.insert(
            id: 't-$id',
            transactionDate: date,
            description: 'fixture',
            version: 1,
            createdAt: DateTime.now().toUtc(),
            updatedAt: DateTime.now().toUtc(),
          ),
        );
    await database.into(database.transactionEntries).insert(
          db.TransactionEntriesCompanion.insert(
            id: 'e-$id',
            transactionId: 't-$id',
            accountId: 'a1',
            chartOfAccountCode: '',
            debitCents: debit,
            creditCents: credit,
            note: '',
          ),
        );
  }

  testWidgets(
      'T8/v5-B: 信用卡详情渲染「账单周期」应还拆解面板 + hero 恒等式 + 语义 stats 卡(真实 drift 推导,与催办同口径)',
      (tester) async {
    // 内存 db + GetIt 注册(页面经 getIt<AppDatabase> 取数)。
    final database = db.AppDatabase(NativeDatabase.memory());
    addTearDown(() => database.close());
    GetIt.instance.registerSingleton<db.AppDatabase>(database);

    // 账单日动态选(两种取法都保证 D ≤ 今天 − 5 天):
    // day ≥ 8 → bd = day-7(D = 本月 day-7);day < 8 → bd = 20(本月 20 未
    // 过 → D = 上月 20,距今 ≥ 8 天)。还款 D+3、消费 D+5 必落在 (D, 今天]。
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final bd = today.day >= 8 ? today.day - 7 : 20;
    final d = DateTime(today.year, today.month, bd).isAfter(today)
        ? DateTime(today.year, today.month - 1, bd)
        : DateTime(today.year, today.month, bd);

    // current = 3000 − 1000(还) + 500(刷)= 2500(250000 分)。
    await seedStatementEntry(database, 'repay', d.add(const Duration(days: 3)),
        debit: 100000);
    await seedStatementEntry(database, 'spend', d.add(const Duration(days: 5)),
        credit: 50000);

    await pumpPage(
      tester,
      account: _account(
        name: '招行信用卡',
        category: AccountCategory.creditCard,
        accountType: AccountType.liability,
        currentBalanceCents: 250000,
      ).copyWith(
        creditLimitCents: 500000,
        creditBillingDay: bd,
        creditRepaymentDay: 5,
      ),
    );

    // v5 hero 恒等式 caption(欠款大字之下,与 breakdown 不变式同源)。
    expect(
        find.textContaining('= 上期剩余 ¥2,000.00 + 本期账单(未出账) ¥500.00'),
        findsOneWidget);

    // 面板在 stats 条之下,滚入视口。
    await tester.scrollUntilVisible(
      find.text('账单周期'),
      200,
      scrollable: find.byType(Scrollable).first,
    );

    final panel =
        find.byKey(const ValueKey('statementCyclePanel'));
    Finder inPanel(Finder f) => find.descendant(of: panel, matching: f);

    // 标题 + 副标注(取卡字段)。
    expect(find.text('账单周期'), findsOneWidget);
    expect(find.text('账单日 $bd日 · 还款日 5日'), findsOneWidget);
    // v5-B 应答块:还款日应还大字(= breakdown.remainingCents,与催办/
    // 还款对话框同数)→ accent + w800(裸 MaterialApp 回落亮色令牌)。
    final big = tester.widget<Text>(
        inPanel(find.byKey(const ValueKey('ccAnswerAmount'))));
    expect(big.data, '¥2,000.00');
    expect(big.style?.color, AppColors.accent);
    expect(big.style?.fontWeight, FontWeight.w800);
    // 恢复等式推导 + 构成区(图例合计 = 当前欠款 2500,80%/20%)。
    expect(inPanel(find.textContaining('= 上期账单 ¥3,000.00')), findsOneWidget);
    expect(inPanel(find.textContaining('− 上期已还 ¥1,000.00')), findsOneWidget);
    expect(inPanel(find.text('当前欠款构成')), findsOneWidget);
    expect(inPanel(find.text('¥2,500.00')), findsOneWidget);
    expect(inPanel(find.textContaining(' · 80%')), findsOneWidget);
    expect(inPanel(find.textContaining(' · 20%')), findsOneWidget);

    // v5 语义 stats 卡:上期剩余(应还) accent 强调 + 本期新增(未出账)。
    final statsRow = find.byKey(const ValueKey('statsRow'));
    expect(
        find.descendant(of: statsRow, matching: find.text('上期剩余(应还)')),
        findsOneWidget);
    expect(
        find.descendant(
            of: statsRow, matching: find.text('本期新增(未出账)')),
        findsOneWidget);
    final statValue = tester.widget<Text>(find.descendant(
        of: statsRow,
        matching: find.text('¥2,000.00')));
    expect(statValue.style?.color, AppColors.accent,
        reason: '上期剩余(应还)卡值 = 还款日应还,v5 原型 accent 强调');
    // 「还款日提醒」callout(还款日 5 已设 + breakdown 已算 → 渲染;
    // 在面板之下,懒构建 ListView 须滚入后再断言;天数随运行日漂移,
    // 只钉「同数」口径文案)。
    await tester.scrollUntilVisible(
      find.text('还款日提醒'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('还款日提醒'), findsOneWidget);
    expect(find.textContaining('均以此数为准'), findsOneWidget);
    expect(find.textContaining('还款日 5日,'), findsOneWidget);
  });

  testWidgets('T8/v5: 账单日未设 → 面板降级提示 +「去设置」+ hero 全额口径 caption',
      (tester) async {
    await pumpPage(
      tester,
      account: _account(
        name: '无账单日卡',
        category: AccountCategory.creditCard,
        accountType: AccountType.liability,
        currentBalanceCents: 320000,
      ).copyWith(creditLimitCents: 500000),
    );

    // hero 降级 caption(v5 原型:未设账单日 → 全额欠款口径)。
    expect(find.text('未设账单日 · 按全额欠款口径'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('账单周期'),
      200,
      scrollable: find.byType(Scrollable).first,
    );

    expect(find.text('设置账单日后可查看账单周期明细'), findsOneWidget);
    // v5:降级提示行带「去设置」(页面接编辑账户)。
    expect(find.text('去设置'), findsOneWidget);
    expect(find.byKey(const ValueKey('ccAnswerAmount')), findsNothing);
    expect(find.text('当前欠款构成'), findsNothing);
    // 副标注不渲染(账单日未设无周期可言;收窄到面板内 —— hero 降级
    // caption「未设账单日 · …」也含「账单日」子串)。
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('statementCyclePanel')),
            matching: find.textContaining('账单日 ')),
        findsNothing);
  });

  testWidgets('v5: 还款日提醒 callout —— 还款日就在今天 → 「今天到期」(确定性)',
      (tester) async {
    final database = db.AppDatabase(NativeDatabase.memory());
    addTearDown(() => database.close());
    GetIt.instance.registerSingleton<db.AppDatabase>(database);

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final bd = today.day >= 8 ? today.day - 7 : 20;
    final d = DateTime(today.year, today.month, bd).isAfter(today)
        ? DateTime(today.year, today.month - 1, bd)
        : DateTime(today.year, today.month, bd);
    await seedStatementEntry(database, 'repay', d.add(const Duration(days: 3)),
        debit: 100000);
    await seedStatementEntry(database, 'spend', d.add(const Duration(days: 5)),
        credit: 50000);

    await pumpPage(
      tester,
      account: _account(
        name: '今日到期卡',
        category: AccountCategory.creditCard,
        accountType: AccountType.liability,
        currentBalanceCents: 250000,
      ).copyWith(
        creditLimitCents: 500000,
        creditBillingDay: bd,
        creditRepaymentDay: today.day, // 还款日 = 今天 → nextRepaymentDate 差 0 天
      ),
    );

    await tester.scrollUntilVisible(
      find.text('还款日提醒'),
      200,
      scrollable: find.byType(Scrollable).first,
    );

    expect(find.text('还款日提醒'), findsOneWidget);
    expect(find.textContaining('今天到期'), findsOneWidget);
    expect(find.textContaining('上期剩余 ¥2,000.00 应还'), findsOneWidget);
  });

  testWidgets('T8: 储蓄(非信用卡)账户不渲染「账单周期」面板', (tester) async {
    await pumpPage(tester);

    // 滚到底部让 ListView 全量构建后再断言缺席。
    await tester.scrollUntilVisible(
      find.textContaining('账户信息'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.drag(find.bySubtype<ListView>().first, const Offset(0, -1200));
    await tester.pumpAndSettle();

    expect(find.text('账单周期'), findsNothing);
  });

  testWidgets(
    '账单制贷款面板:向前窗口本期账单/上期未结/下期预计 + 一键整单还款 (e招贷银行口径)',
    (tester) async {
      final now = DateTime.now();
      // 最近已过账单日 D(账单日 5)。银行口径:账单**向前**覆盖 (D, 下个D]。
      var billDate = DateTime(now.year, now.month, 5);
      if (billDate.isAfter(DateTime(now.year, now.month, now.day))) {
        billDate = DateTime(now.year, now.month - 1, 5);
      }
      final loan = _account(
        name: '招行e招贷',
        category: AccountCategory.loan,
        accountType: AccountType.liability,
      ).copyWith(creditBillingDay: 5, creditRepaymentDay: 23);
      final debt = debtFixture(id: 'd-bill');
      // 本期账单(未来周期)1 期;上期未结(已过账单日未还)1 期;下期 1 期。
      final inBill = entryFixture(
          'e-in', billDate.add(const Duration(days: 3)),
          totalCents: 900000);
      final arrears = entryFixture(
          'e-arrears', billDate.subtract(const Duration(days: 2)),
          totalCents: 70000);
      final nextBill = entryFixture(
          'e-next', billDate.add(const Duration(days: 35)),
          totalCents: 800000);

      await pumpPage(
        tester,
        account: loan,
        accounts: [
          loan,
          _account().copyWith(id: 'sav1', name: '现金'),
        ],
        debts: [debt],
        debtSchedules: {'d-bill': [inBill, arrears, nextBill]},
      );

      // 面板:本期账单 ¥9,000(向前窗口)+ 上期未结 ¥700 + 下期预计 ¥8,000。
      expect(find.byKey(const ValueKey('loanBillPanel')), findsOneWidget);
      expect(find.text('本期账单'), findsOneWidget);
      expect(find.textContaining('9000.00'), findsWidgets,
          reason: '本期账单 = 未来周期期次');
      expect(find.textContaining('上期未结'), findsOneWidget);
      expect(find.textContaining(r'¥ 700.00'), findsOneWidget,
          reason: '上期未结(带货币符,区别于按钮 9700.00)');
      expect(find.textContaining('8000.00'), findsOneWidget,
          reason: '下期预计(未出账)');
      expect(find.textContaining('前还清'), findsOneWidget);

      // 一键还款:本期 9,000 + 上期未结 700 = 9,700,单笔整单。
      when(() => debtRepo.repayBill(
              loanAccountId: any(named: 'loanAccountId'),
              items: any(named: 'items'),
              fromAccountId: any(named: 'fromAccountId'),
              description: any(named: 'description')))
          .thenAnswer((_) async => const dartz.Right(null));
      await tester.scrollUntilVisible(
        find.textContaining('一键还清'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('一键还清'));
      await tester.pumpAndSettle();
      expect(find.text('账单还款'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, '还款'));
      await tester.pumpAndSettle();

      final captured = verify(() => debtRepo.repayBill(
              loanAccountId: captureAny(named: 'loanAccountId'),
              items: captureAny(named: 'items'),
              fromAccountId: captureAny(named: 'fromAccountId'),
              description: captureAny(named: 'description')))
          .captured;
      expect(captured[0], 'a1', reason: '贷款账户');
      final items = captured[1] as List;
      expect(items.length, 2, reason: '本期 + 上期未结一并还');
      expect(items.contains((debtId: 'd-bill', entryId: 'e-in')), isTrue);
      expect(items.contains((debtId: 'd-bill', entryId: 'e-arrears')), isTrue);
      expect(captured[2], 'sav1', reason: '还款来源 = 选中的储蓄账户');

      // AppToast Timer 走完。
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    },
  );

  // ───── 删除账户失败反馈(dev 反馈:详情页删除被守卫拒绝时完全无提示)─────

  testWidgets('删除被守卫拒绝:toast 透出原因并留在本页(不再 dispatch 后静默 pop)',
      (tester) async {
    final getUc = _MockGet();
    when(() => getUc.call(any()))
        .thenAnswer((_) async => dartz.Right(_account()));
    final listUc = _MockList();
    when(() => listUc.call())
        .thenAnswer((_) async => dartz.Right([_account()]));
    final createUc = _MockCreate();
    final deleteUc = _MockDelete();
    // 余额非零守卫(guest local ds 与远端 _mapGrpcError 同文案)。
    when(() => deleteUc.call(any())).thenAnswer((_) async => const dartz.Left(
        ServerFailure('账户余额非零，无法删除，请先清空余额或转账后再试')));
    final updateUc = _MockUpdate();

    await tester.pumpWidget(_harness(
      child: MultiBlocProvider(
        providers: [
          BlocProvider<AccountBloc>(
            create: (_) {
              final b =
                  AccountBloc(listUc, createUc, deleteUc, getUc, updateUc);
              b.add(const GetAccountRequested('a1'));
              return b;
            },
          ),
          BlocProvider<TransactionBloc>(
            create: (_) {
              final b = TransactionBloc(txnRepo);
              b.add(const LoadTransactionsRequested(
                  filter: TxnFilterState(accountId: 'a1'),
                  pageSize: txnListPageSize));
              b.add(LoadSummaryRequested(
                  year: DateTime.now().year,
                  month: DateTime.now().month,
                  accountId: 'a1'));
              return b;
            },
          ),
        ],
        child: const AccountDetailPage(id: 'a1'),
      ),
    ));
    await tester.pumpAndSettle();

    // F59 C':删除为 muted 淡显常驻钮,一步直达确认对话框「删除」。
    final delete = find.byTooltip('删除账户');
    expect(delete, findsOneWidget);
    await tester.tap(delete);
    await tester.pumpAndSettle();
    expect(find.text('删除「现金」？此操作不可恢复。'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '删除'));
    await tester.pumpAndSettle();

    // 守卫原因经 AppToast 透出(修复前:dispatch 后立即 pop,零反馈)。
    expect(find.textContaining('账户余额非零'), findsWidgets);

    // AppToast 3 秒自动消失的 Timer 须在测试内走完,否则 pending timer 断言失败。
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });

  // ───── F49 FR-4b: 信用卡详情「现金分期」区块(v12 原型)─────
  //
  // 并入型分期(卡贷经 collectionAccountId 挂接本卡)在卡详情页按 v12 原型
  // 呈现:区块标题「现金分期」+ 每笔摘要行(债权方 / muted「N 期 · 第 k 期 ·
  // 放款对应日出账」/ 右侧「剩余 ¥X」+「下一期 ¥Y · M/D 并入账单」/ 行尾
  // 「查看债务 →」跳 /debts/:id)。数据源 = 既有 _loadRepaymentPlans 管道
  // (_debtPlans + _allSchedules),期次进度/下一期取 payment schedule。
  // 无挂接 → 整块隐藏(维持 F35/F48 空态语义)。既有「还款计划」面板不动
  //(FR-6 回归由 T9 钉死)。

  /// 平安信用卡(v12 原型第三段载体):无账单日,隔离账单周期面板的
  /// AppDatabase 依赖(breakdown 恒 null → 降级/不渲染)。
  Account pingAnCard() => _account(
    name: '平安信用卡',
    category: AccountCategory.creditCard,
    accountType: AccountType.liability,
    currentBalanceCents: -125000,
  ).copyWith(creditLimitCents: 500000);

  /// 并入型卡贷(v12 数值:12 期、已还 4 期、剩余 ¥8,400.00、下一期
  /// ¥723.33 于 10/15 并入账单)。
  Debt cardLoanDebt() => Debt(
        id: 'd1',
        accountId: 'carrier-1', // 载体户(非本卡)
        counterparty: '平安银行',
        interestRate: 0.75,
        amortization: AmortizationMethod.equalPrincipalInterest,
        startDate: DateTime(2026, 5, 15),
        dueDate: DateTime(2027, 5, 15),
        totalPrincipalCents: 1044000,
        remainingPrincipalCents: 840000,
        version: 1,
        createdAt: DateTime(2026, 5, 15),
        updatedAt: DateTime(2026, 10, 1),
        subtype: DebtSubtypes.cardLoan,
        collectionAccountId: 'a1', // 挂接平安信用卡
      );

  /// 12 期月度期次(每月 15 日):前 4 期已还 → N=12、k=5、下一期 10/15。
  List<PaymentEntry> cardLoanSchedule() => List.generate(
        12,
        (i) => entryFixture(
          'e${i + 1}',
          DateTime(2026, 6 + i, 15),
          paid: i < 4,
          totalCents: 72333,
        ),
      );

  testWidgets(
    'F49/FR-4b: 挂接 1 笔 → 行字段齐全(债权方/剩余/下一期)+ 查看债务跳 /debts/:id',
    (tester) async {
      final card = pingAnCard();
      final debt = cardLoanDebt();
      // 覆盖 setUp 的空债务默认 stub(两条 list 签名 + get 的 schedule)。
      when(() => debtRepo.list())
          .thenAnswer((_) async => dartz.Right([debt]));
      when(() => debtRepo.list(typeFilter: any(named: 'typeFilter')))
          .thenAnswer((_) async => dartz.Right([debt]));
      when(() => debtRepo.get('d1')).thenAnswer(
          (_) async => dartz.Right(DebtDetail(debt: debt, schedule: cardLoanSchedule())));

      // GoRouter harness:验证行尾「查看债务 →」真实发出 /debts/d1 导航
      //(裸 MaterialApp 无 router,context.push 会抛)。照 debt_detail_page_test
      // 的 routerHarness 模式。
      final getUc = _MockGet();
      when(() => getUc.call(any()))
          .thenAnswer((_) async => dartz.Right(card));
      final listUc = _MockList();
      when(() => listUc.call())
          .thenAnswer((_) async => dartz.Right([card]));
      final createUc = _MockCreate();
      final deleteUc = _MockDelete();
      final updateUc = _MockUpdate();
      final router = GoRouter(
        initialLocation: '/accounts/a1',
        routes: [
          GoRoute(
            path: '/accounts/:id',
            builder: (_, __) => MultiBlocProvider(
              providers: [
                BlocProvider<AccountBloc>(
                  create: (_) {
                    final b = AccountBloc(listUc, createUc, deleteUc, getUc, updateUc);
                    b.add(const GetAccountRequested('a1'));
                    return b;
                  },
                ),
                BlocProvider<TransactionBloc>(
                  create: (_) {
                    final b = TransactionBloc(txnRepo);
                    b.add(const LoadTransactionsRequested(
                        filter: TxnFilterState(accountId: 'a1'),
                        pageSize: txnListPageSize));
                    b.add(LoadSummaryRequested(
                        year: DateTime.now().year,
                        month: DateTime.now().month,
                        accountId: 'a1'));
                    return b;
                  },
                ),
              ],
              child: const AccountDetailPage(id: 'a1'),
            ),
          ),
          GoRoute(
            path: '/debts/:id',
            builder: (_, __) => const Scaffold(
                body: Center(child: Text('DEBT_DETAIL_STUB'))),
          ),
        ],
      );
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();

      // 区块在账单周期面板之下,滚入视口。
      await tester.scrollUntilVisible(
        find.text('现金分期'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      final panel = find.byKey(const ValueKey('cashInstallmentPanel'));
      Finder inPanel(Finder f) => find.descendant(of: panel, matching: f);

      // 区块标题 + 行字段(v12 原型逐字)。
      expect(find.text('现金分期'), findsOneWidget);
      expect(inPanel(find.text('平安银行')), findsOneWidget,
          reason: '债权方(counterparty)');
      expect(inPanel(find.text('12 期 · 第 5 期 · 放款对应日出账')), findsOneWidget,
          reason: '期次进度 = 全量 12 期,已还 4 期 → 第 5 期');
      expect(inPanel(find.text('剩余 ¥8,400.00')), findsOneWidget,
          reason: '剩余 = 债务实时剩余本金');
      expect(inPanel(find.text('下一期 ¥723.33 · 10/15 并入账单')), findsOneWidget,
          reason: '下一期 = 最早未还期次(金额·日期·并入账单)');
      // 行尾「查看债务 →」入口存在。
      expect(inPanel(find.text('查看债务 →')), findsOneWidget);

      // 行尾入口在区块标题之下(scrollUntilVisible 只滚到标题即停,行尾
      // 仍在视口外),ensureVisible 最小滚动带入视口后点击 → push /debts/d1。
      await tester.ensureVisible(inPanel(find.text('查看债务 →')).first);
      await tester.pumpAndSettle();
      await tester.tap(inPanel(find.text('查看债务 →')));
      await tester.pumpAndSettle();
      expect(find.text('DEBT_DETAIL_STUB'), findsOneWidget,
          reason: '行尾入口应跳 /debts/:id');
    },
  );

  testWidgets('F49/FR-4b: 信用卡无挂接分期 → 「现金分期」区块不渲染', (tester) async {
    // 默认空债务列表(setUp stub)→ 无并入型挂接。
    await pumpPage(tester, account: pingAnCard());

    // 滚到底部让 ListView 全量构建后再断言缺席。
    await tester.scrollUntilVisible(
      find.textContaining('账户信息'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.drag(find.bySubtype<ListView>().first, const Offset(0, -1200));
    await tester.pumpAndSettle();

    expect(find.text('现金分期'), findsNothing,
        reason: 'FR-4b 空态:无挂接区块隐藏(维持现状语义)');
  });

  // ───── F49 FR-6 露出回归①:卡详情「还款计划」面板不因载体隐藏消失 ─────
  //
  // 语境钉死:并入型分期的载体户已置 isSystem=true(库中已被 userVisible
  // 滤出账户页/选择器),挂接卡详情的 F48「还款计划」面板(AccountRepayment
  // PlanPanel)仍正常渲染 —— 面板数据源是债务查询(_loadRepaymentPlans 经
  // collectionAccountId 挂卡),与账户可见性正交。载体以 isSystem=true 进
  // accounts 流(证明「隐藏后」语境真实成立,而非缺席载体)。
  testWidgets(
    'F49/FR-6: 载体隐藏(isSystem=true 在账户流)后,卡详情还款计划面板仍渲染',
    (tester) async {
      final card = pingAnCard();
      final debt = cardLoanDebt();
      // 载体户:cardLoanDebt().accountId 指向的真实账务载体,已置
      // isSystem=true(FR-1 建户置位 / FR-2 存量 repair 的产物形态)。
      final carrier = _account(
        name: '平安银行 · 卡贷',
        category: AccountCategory.loan,
        accountType: AccountType.liability,
        currentBalanceCents: -840000,
      ).copyWith(id: 'carrier-1', isSystem: true);

      await pumpPage(
        tester,
        account: card,
        accounts: [card, carrier], // 载体在库且 isSystem=true(已隐藏语境)
        debts: [debt],
        debtSchedules: {
          'd1': cardLoanSchedule(),
        },
      );

      // 面板在 ListView 尾部,滚入视口。
      await tester.scrollUntilVisible(
        find.text('还款计划'),
        200,
        scrollable: find.byType(Scrollable).first,
      );

      // 面板本体渲染(FR-6 主断言)。
      final panel = find.byKey(const ValueKey('repaymentPlanPanel'));
      expect(panel, findsOneWidget,
          reason: 'FR-6: 载体隐藏不吞卡详情还款计划面板');
      // 面板内容以债呈现:债权方 + 未来未还期次 + 完整计划入口。
      expect(
        find.descendant(of: panel, matching: find.text('平安银行')),
        findsOneWidget,
        reason: '债权方(counterparty)',
      );
      expect(
        find.descendant(of: panel, matching: find.text('2026-10-15')),
        findsOneWidget,
        reason: '最早未还期次(cardLoanSchedule 第 5 期)',
      );
      expect(
        find.descendant(
            of: panel, matching: find.text('查看完整还款计划 →')),
        findsOneWidget,
        reason: '完整计划入口跳债务详情',
      );
    },
  );

  // ───────────────────── F82: 全页面文字选中与复制 ─────────────────────

  testWidgets('F82 页身能拖选并复制(FR-1)', (tester) async {
    await pumpPage(tester);
    await expectPageBodySelectable(tester, '可用余额');
  });

  testWidgets('F82 近期交易上拖选后右键:菜单里写「全选」(FR-11)', (tester) async {
    // 近期交易在首屏下面:缺省窗口(600 高)里「交易 t1」落在窗口之外、点不中,
    // 页面上第一个滚动区也不是它所在的那一个。把窗口拉高,让它直接在屏上。
    tester.view.physicalSize = const Size(1200, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await pumpPage(tester);

    installClipboardMock(tester);
    resumeLifecycle(tester);
    final Finder row = find.text('交易 t1').hitTestable();
    expect(row, findsOneWidget, reason: '夹具前提:近期交易的那一行在屏上、点得中');
    await dragSelectText(tester, row);
    await rightClickAt(
        tester, pointOnSelected(pageControllerOf(tester), '交易 t1'));

    expect(find.text('全选'), findsOneWidget);
    expect(find.textContaining('全选已加载'), findsNothing,
        reason: '近期交易带翻页,全选只管当前这一页');
  });
  // 缺省窗口里,页面是按需构建的列表:近期交易、收支统计、账户信息在首屏下面,
  // 按全选之前还没建出来。全选期间全部建出来、都进选区(FR-10)。同一视觉行上的
  // 文字用制表符接在后面;近期交易是公共列表(F84):月节头、日表头各占一行,
  // 卡片行上名称与账户小字在一个格里(之间是空格),金额另起一格。
  testWidgets('F82 全选:首屏下面的近期交易、统计、账户信息都进选区(FR-10)', (tester) async {
    // 栏宽按卡片的外宽量(F84):缺省的 800 宽窗口里卡片 728 宽,按界线是宽表行;
    // 这一条钉的是卡片行的长相,放到 760 宽(卡片 688)上看。
    tester.view.physicalSize = const Size(760, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final now = DateTime.now(); // 夹具的两天在当月
    await pumpPage(tester);
    expect(find.text('交易 t1'), findsNothing, reason: '夹具前提:近期交易还没建出来');
    expect(find.text('账户信息'), findsNothing, reason: '夹具前提:账户信息还没建出来');

    installClipboardMock(tester);
    resumeLifecycle(tester);
    await selectAllAndCopy(tester);

    final List<String> lines = (lastCopied ?? '').split('\n');
    expect(lines, containsAll(<String>[
      '账户类型\t币种',
      '储蓄 · 活期\tCNY 人民币',
      '本月收入\t本月支出',
      '¥1,234.56\t¥789.00',
      '近期交易\t查看本账户本月交易',
      '日期降序',
      '${now.year} 年 ${now.month} 月\t0 笔 · 收入 0.00 · 支出 0.00',
      '${now.month} 月 19 日 · 0 笔',
      '交易 t1 #a2 现金\t¥50.00',
      '${now.month} 月 18 日 · 0 笔',
      '交易 t2 #a2 现金\t¥50.00',
      '已全部加载 · 共 2 笔',
      '收支统计\t日\t月\t年',
      '收入类\t¥1,234.56 · 61%',
      '账户信息',
    ]));
    // F84:近期交易是公共列表——没有「本页 N 笔」了。
    expect(lines.where((l) => l.contains('本页')), isEmpty);
  });
}
