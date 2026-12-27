import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:yucai_client/app/route_observer.dart';
import 'package:yucai_client/account/domain/usecases/create_account_usecase.dart';
import 'package:yucai_client/account/domain/usecases/delete_account_usecase.dart';
import 'package:yucai_client/account/domain/usecases/list_accounts_usecase.dart';
import 'package:yucai_client/account/domain/usecases/update_account_usecase.dart';
import 'package:yucai_client/account/presentation/bloc/account_bloc.dart';
import 'package:yucai_client/account/presentation/pages/account_detail_page.dart';
import 'package:yucai_client/account/presentation/pages/accounts_page.dart';
import 'package:yucai_client/app/widgets/app_shell.dart';
import 'package:yucai_client/binding/presentation/bloc/binding_bloc.dart';
import 'package:yucai_client/binding/presentation/bloc/conflict_list_bloc.dart';
import 'package:yucai_client/binding/presentation/pages/binding_page.dart';
import 'package:yucai_client/binding/presentation/pages/conflict_panel_page.dart';
import 'package:yucai_client/budget/presentation/bloc/budget_bloc.dart';
import 'package:yucai_client/budget/presentation/bloc/budget_event.dart'
    as budget_event;

import 'package:yucai_client/budget/presentation/pages/budget_detail_page.dart';
import 'package:yucai_client/budget/presentation/pages/budget_form_page.dart';
import 'package:yucai_client/budget/presentation/pages/budget_list_page.dart';
import 'package:yucai_client/auth/presentation/bloc/auth_bloc.dart';
import 'package:yucai_client/auth/presentation/bloc/auth_state.dart';
import 'package:yucai_client/auth/presentation/pages/home_page.dart';
import 'package:yucai_client/auth/presentation/pages/login_page.dart';
import 'package:yucai_client/core/di/injection.dart';
import 'package:yucai_client/core/theme/app_design.dart';
import 'package:yucai_client/debt/domain/repositories/debt_repository.dart';
import 'package:yucai_client/debt/presentation/bloc/debt_bloc.dart';
import 'package:yucai_client/debt/presentation/bloc/debt_state.dart';
import 'package:yucai_client/debt/presentation/bloc/debt_event.dart';
import 'package:yucai_client/debt/domain/value_objects.dart';
import 'package:yucai_client/debt/presentation/pages/debt_detail_page.dart';
import 'package:yucai_client/debt/presentation/pages/debt_form_page.dart';
import 'package:yucai_client/debt/presentation/pages/debts_page.dart';
import 'package:yucai_client/debt/presentation/pages/receivable_detail_page.dart';
import 'package:yucai_client/debt/presentation/pages/receivable_form_page.dart';
import 'package:yucai_client/debt/presentation/pages/receivables_page.dart';
import 'package:yucai_client/goal/domain/repositories/goal_repository.dart';
import 'package:yucai_client/goal/presentation/bloc/goal_bloc.dart';
import 'package:yucai_client/goal/presentation/bloc/goal_event.dart' as goal_event;
import 'package:yucai_client/goal/presentation/pages/goal_detail_page.dart';
import 'package:yucai_client/goal/presentation/pages/goal_form_page.dart';
import 'package:yucai_client/goal/presentation/pages/goal_list_page.dart';
import 'package:yucai_client/holding/domain/entities/holding_entity.dart';
import 'package:yucai_client/holding/domain/repositories/holding_repository.dart';
import 'package:yucai_client/holding/presentation/bloc/holding_bloc.dart';
import 'package:yucai_client/holding/presentation/bloc/holding_event.dart';
import 'package:yucai_client/holding/presentation/bloc/performance_bloc.dart';
import 'package:yucai_client/holding/presentation/pages/goal_link_page.dart';
import 'package:yucai_client/holding/presentation/pages/holding_detail_page.dart';
import 'package:yucai_client/holding/presentation/pages/holdings_page.dart';
import 'package:yucai_client/holding/presentation/pages/performance_page.dart';
import 'package:yucai_client/holding/presentation/pages/security_page.dart';
import 'package:yucai_client/holding/presentation/pages/trade_sheet_page.dart';
import 'package:yucai_client/holding/domain/value_objects.dart';
import 'package:yucai_client/inbox/presentation/pages/inbox_page.dart';
import 'package:yucai_client/currency/presentation/bloc/currency_bloc.dart';
import 'package:yucai_client/currency/presentation/bloc/currency_event.dart';
import 'package:yucai_client/settings/presentation/settings_page.dart';
import 'package:yucai_client/backup/presentation/bloc/backup_bloc.dart';
import 'package:yucai_client/backup/presentation/bloc/backup_settings_bloc.dart';
import 'package:yucai_client/backup/presentation/pages/backup_page.dart';
import 'package:yucai_client/backup/presentation/pages/backup_settings_page.dart';
import 'package:yucai_client/tag/presentation/bloc/tag_bloc.dart';
import 'package:yucai_client/tag/presentation/pages/tag_page.dart';
import 'package:yucai_client/template/presentation/bloc/template_bloc.dart';
import 'package:yucai_client/template/presentation/pages/template_page.dart';
import 'package:yucai_client/template/presentation/pages/subscription_center_page.dart';
import 'package:yucai_client/report/presentation/financial_report_bloc.dart';
import 'package:yucai_client/report/presentation/pages/financial_report_page.dart';
import 'package:yucai_client/report/presentation/pages/report_page.dart';
import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_repository.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_removal_listener.dart';
import 'package:yucai_client/transaction/presentation/bloc/category_bloc.dart';
import 'package:yucai_client/transaction/presentation/bloc/transaction_bloc.dart';
import 'package:yucai_client/transaction/presentation/bloc/transaction_event.dart';
import 'package:yucai_client/transaction/presentation/bloc/transaction_state.dart';
import 'package:yucai_client/transaction/presentation/pages/category_management_page.dart';
import 'package:yucai_client/transaction/presentation/pages/transaction_detail_page.dart';
import 'package:yucai_client/transaction/presentation/pages/transaction_form_page.dart';
import 'package:yucai_client/transaction/presentation/pages/transactions_page.dart';
import 'package:yucai_client/transaction/presentation/txn_entry_intent.dart';
import 'package:yucai_client/transaction/presentation/widgets/filter_bar.dart';
import 'package:yucai_client/transaction/presentation/widgets/txn_list.dart';

/// Bind-only route prefixes: cloud/session-bound pages guests may not open.
/// Business routes are guest-accessible (offline-first, R6 FR-2); the server
/// backup pages under /settings/backup are gRPC-bound and must stay behind
/// the login wall; F18 adds /settings/conflicts (server ListConflicts panel,
/// badge 冲突 chip 的落点). Injectable so the guard is testable.
const List<String> kDefaultBindOnlyPrefixes = [
  '/settings/backup',
  '/settings/conflicts',
];

/// 根 Navigator 全局 key(F22 ADR-4):托盘控制器 onWindowClose 弹首关
/// 对话框的 context 源(rootNavigatorKey.currentContext)—— 组合根
/// (notifications_bootstrap)经 contextResolver 注入 TrayController;
/// 取不到(极端时序,如路由切换中)→ controller 兜底 hide(fail-open)。
///
/// 可变全局:[buildRouter] 每次调用换新 key(当前值 = 最新 build 的
/// router 所持 key)。同一进程内多次构造 router(测试 harness 逐 pump
/// 重建、YuCaiApp 重建)时复用同一 GlobalKey 会把旧 Navigator 元素重挂
/// 进新树(app_shell_test 实测重复渲染子树);bootstrap 的
/// contextResolver 在关闭时刻读取当前值,始终指向在挂 router。
GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>();

/// 编辑路由(/debts/:id/edit、/receivables/:id/edit)的那道门(F88)。
///
/// 详情加载完成之前跟着 bloc 重建(加载占位、加载失败页);表单显示过一次
/// 之后一律不跟——提交中、写后刷新(DebtLoading、DebtsLoaded)、保存失败、
/// 写入成功但随后的列表刷新失败,全都交给表单自己处理。原来这些状态会把
/// 表单换成加载占位,表单上「成功后关页面、失败时提示」的监听器随表单
/// 一起被卸载,路由从此停在占位上(写入其实已经落库)。
///
/// 为什么是有状态的:写后刷新失败与初次加载失败的状态序列相同
/// (`DebtLoading → DebtError`),单看前后两个状态分不开,只能记住「表单
/// 已经出来过」。标志放在这里而不是路由 builder 的闭包里:go_router 重建
/// 时会重新调 builder,子树却留着。交易编辑路由那行 `buildWhen` 放行自己的
/// Error 状态,在这里不能照搬——保存失败也是 `DebtError`。
class _DebtEditGate extends StatefulWidget {
  const _DebtEditGate({required this.builder});

  /// 与 [BlocBuilder] 的 builder 同形;状态是 `DebtDetailLoaded` 时画表单。
  final Widget Function(BuildContext context, DebtState state) builder;

  @override
  State<_DebtEditGate> createState() => _DebtEditGateState();
}

class _DebtEditGateState extends State<_DebtEditGate> {
  bool _formShown = false;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<DebtBloc, DebtState>(
      buildWhen: (prev, curr) {
        if (_formShown) return false;
        if (curr is DebtDetailLoaded) _formShown = true;
        return true;
      },
      builder: widget.builder,
    );
  }
}

/// Builds the app router. Reads auth state to guard routes.
///
/// 受保护区域用 [StatefulShellRoute.indexedStack] 承载，侧边栏/顶栏
/// ([AppShell]) 在整个会话期间保持挂载，分支切换不重建外壳。
GoRouter buildRouter(
  AuthBloc authBloc, {
  List<String> bindOnlyPrefixes = kDefaultBindOnlyPrefixes,
}) {
  // F22 ADR-4:首关对话框 context 源 —— 每次构建换新 key(见全局声明注),
  // 并同步全局变量供 contextResolver 读取。
  rootNavigatorKey = GlobalKey<NavigatorState>();
  // F81 FR-12:交易记录页离开时的筛选——页面被「分类管理」换掉、再从侧栏
  // 回来是新建的,首查按它发(见 TxnListMemory)。
  final txnListMemory = TxnListMemory();
  return GoRouter(
    navigatorKey: rootNavigatorKey,
    observers: [routeObserver],
    refreshListenable: _AuthBlocListenable(authBloc),
    redirect: (context, state) {
      final auth = authBloc.state;
      final hasSession = auth is Authenticated || auth is OfflineAuthenticated;
      final isLoading = auth is AuthInitial || auth is AuthLoading;
      final location = state.matchedLocation;
      final goingToAuth = location == '/login';
      final goingBindOnly = bindOnlyPrefixes
          .any((p) => location == p || location.startsWith('$p/'));

      if (isLoading) return null;

      // Guard inversion (R6 ADR-3): guests roam business routes freely;
      // only bind-only pages bounce to /login. Guests may open /login
      // themselves (it is the binding entry).
      if (!hasSession && goingBindOnly) return '/login';
      if (hasSession && goingToAuth) return '/home';
      // Unauthenticated = a broken session (bad token), not a guest choice:
      // the login wall is the recovery path (spec FR-1 scenario 2).
      if (auth is Unauthenticated && !goingToAuth) return '/login';
      return null;
    },
    routes: [
      GoRoute(path: '/login', builder: (_, __) => const LoginPage()),
      GoRoute(
        path: '/binding',
        builder: (_, __) => BlocProvider<BindingBloc>(
          create: (_) => getIt<BindingBloc>()..add(BindingStarted()),
          child: const BindingPage(),
        ),
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) =>
            AppShell(navigationShell: navigationShell),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/home',
                builder: (_, __) => BlocProvider<AccountBloc>(
                  // 仪表盘需要账户聚合（净资产 / 资产分解），独立 bloc 实例。
                  create: (_) => getIt<AccountBloc>(),
                  child: const HomePage(),
                ),
              ),
            ],
          ),
          StatefulShellBranch(
            // F14 #3 补遗:accounts 分支此前未挂观察者,accounts_page 订阅的
            // 顶层 routeObserver 看不到本分支嵌套 Navigator 的 push/pop →
            // didPopNext(详情页返回回拉)从未触发。挂 accountsRouteObserver
            // (见 route_observer.dart 头注释);跨 branch 的数据变更(交易
            // 记/改/删)不走这里,走 DataRefreshNotifier 广播。
            observers: [accountsRouteObserver],
            routes: [
              GoRoute(
                path: '/accounts',
                // 在路由层 provide AccountBloc + CurrencyBloc：
                //  - AccountBloc：Factory 注册，每次进入分支全新实例，离开释放。
                //  - CurrencyBloc：列表页总计/小计换算依赖 rates/preferred，
                //    create 时立即发起 LoadCurrencies + LoadPreferences 拉取汇率
                //    与用户偏好（与详情页一致）。
                builder: (_, __) => MultiBlocProvider(
                  providers: [
                    BlocProvider<AccountBloc>(
                      create: (_) => getIt<AccountBloc>(),
                    ),
                    BlocProvider<CurrencyBloc>(
                      create: (_) {
                        final b = getIt<CurrencyBloc>();
                        b.add(const LoadCurrenciesRequested());
                        b.add(const LoadPreferencesRequested());
                        return b;
                      },
                    ),
                  ],
                  child: const AccountsPage(),
                ),
                routes: [
                  // 订阅管理入口(F14 疑点 #1):侧栏「订阅管理」(app_shell)
                  // 导航 /accounts/templates。静态子路由必须声明在 :id 前
                  // (GoRouter 匹配优先级,否则 'templates' 被 /accounts/:id
                  // 捕获渲染成账户详情;对齐 /holdings trade/new 先例)。
                  // 页面复用 /settings/templates 同款 TemplatePage +
                  // TemplateBloc(设置页入口的同一页面组件)。
                  GoRoute(
                    path: 'templates',
                    builder: (_, __) => BlocProvider<TemplateBloc>(
                      create: (_) => getIt<TemplateBloc>(),
                      child: const TemplatePage(),
                    ),
                  ),
                  // 订阅中心(v6):模板的订阅视图(月度等价/到期/暂停),侧栏
                  // 「订阅管理」改指本页;纯模板管理仍走 /accounts/templates。
                  GoRoute(
                    path: 'subscriptions',
                    builder: (_, __) => BlocProvider<TemplateBloc>(
                      create: (_) => getIt<TemplateBloc>(),
                      child: const SubscriptionCenterPage(),
                    ),
                  ),
                  GoRoute(
                    path: ':id',
                    // 详情页用独立 bloc 实例：列表页 bloc 在跳转时被释放，
                    // 详情页需要自己的 AccountBloc 发起 GetAccountRequested。
                    //
                    // 同时在这里 provide 一个 account-scoped TransactionBloc
                    //（list accountId + summary accountId），因为详情页的
                    // _body() 用 State.context.watch<TransactionBloc>() ——
                    // State.context 在路由 BlocProvider 下才能被 watch 找到。
                    // 若只在 build 里自建 BlocProvider，其 child 是 Builder
                    // 的 context，而非 AccountDetailPage 自己的 State.context，
                    // 会触发 ProviderNotFoundException（runtime 崩）。
                    builder: (context, state) {
                      final id = state.pathParameters['id']!;
                      final now = DateTime.now();
                      return MultiBlocProvider(
                        providers: [
                          BlocProvider<AccountBloc>(
                            create: (_) => getIt<AccountBloc>(),
                          ),
                          BlocProvider<TransactionBloc>(
                            create: (_) {
                              final b = TransactionBloc(
                                  getIt<TransactionRepository>());
                              // F84:近期交易每批 50 笔,与交易记录页用同一个常量。
                              b.add(LoadTransactionsRequested(
                                  filter: TxnFilterState(accountId: id),
                                  pageSize: txnListPageSize));
                              b.add(LoadSummaryRequested(
                                  year: now.year,
                                  month: now.month,
                                  accountId: id));
                              return b;
                            },
                          ),
                        ],
                        child: AccountDetailPage(id: id),
                      );
                    },
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            // F14 疑点 #3:branch 嵌套 Navigator 挂独立观察者(见
            // route_observer.dart 头注释 —— 顶层 routeObserver 看不到 branch
            // 内 push/pop,且 Observer 不可复挂多 Navigator)。交易列表页订阅
            // transactionsRouteObserver:顶栏创建 /transactions/new 或详情/编辑
            // 页 pop 回来时 didPopNext 触发回拉(保留筛选,照 F7 语义)。
            observers: [transactionsRouteObserver],
            routes: [
              GoRoute(
                path: '/transactions',
                // 在路由层 provide TransactionBloc（与 /accounts/:id 详情页一致）。
                // TransactionsPage.build 之前在内部 try BlocProvider.of + 自建
                // 两段式回退，但 debug 模式下 BlocProvider.of 缺失时抛的是
                // AssertionError（非 ProviderNotFoundException），try/catch 漏接
                // → 运行时崩。把 provide 提到路由层后，页面 build 直接返回
                // _TransactionsView，State.context 一定在 Provider 下。
                //
                // F81 ADR-9:入口经路由参数带「进入意图」(翻译见
                // txn_entry_intent.dart)—— 首页「查看本月交易」(重置为本月)、
                // 账户详情页「查看本账户本月交易」(该账户加本月)、标签页的
                // 标签卡(该标签加全部时间,照旧 push,照 /holdings/trade Map
                // extra 先例)。没有 extra(侧栏、命令面板、详情页删除后回
                // 列表)= 没有意图:页面已挂载时不动;新建时首查取离开时的
                // 筛选(FR-12,见 txnListMemory),本次运行还没打开过交易记录页
                // 才是本页缺省、范围是本月(F81 FR-11)。
                //
                // 页面已经挂载时(分支常驻)带着新的入口意图再 go 到这里(路由
                // 参数变了):构建函数重跑,但下面的 bloc 不会被重建(只创建
                // 一次),新的意图经页面的 didUpdateWidget 送达,由页面按序号
                // 决定要不要重新加载;路由参数没变时页面根本不会被重建。
                builder: (context, state) {
                  final entryIntent = txnEntryIntentOf(state.extra);
                  // F81 FR-12:没有入口意图(侧栏、命令面板)时取离开时的
                  // 筛选;本次运行还没打开过交易记录页是本页缺省(FR-11)。
                  final initialFilter = entryIntent?.filter ??
                      txnListMemory.lastFilter ??
                      TxnFilterState.listPageDefault;
                  return BlocProvider<TransactionBloc>(
                    create: (_) {
                      final b =
                          TransactionBloc(getIt<TransactionRepository>());
                      // #2-B 无限滚动:首页 50 条(与本页筛选/追加同口径)。
                      b.add(LoadTransactionsRequested(
                          filter: initialFilter,
                          pageSize: TransactionsPage.listPageSize));
                      return b;
                    },
                    // F81 FR-12:列表带筛选的每一个状态都记下当时的筛选——
                    // 页面被「分类管理」换掉、再从侧栏回来是新建的,首查按
                    // 它发(见 TxnListMemory)。
                    child: BlocListener<TransactionBloc, TransactionState>(
                      listener: (_, next) {
                        final filter = switch (next) {
                          TransactionsLoaded(:final filter) ||
                          TransactionsLoading(:final filter) ||
                          TransactionsLoadingMore(:final filter) ||
                          TransactionsError(:final filter) =>
                            filter,
                          _ => null,
                        };
                        if (filter != null) txnListMemory.lastFilter = filter;
                      },
                      child: TransactionsPage(
                        initialFilter: initialFilter,
                        entryIntent: entryIntent,
                      ),
                    ),
                  );
                },
                routes: [
                  GoRoute(
                    path: 'new',
                    // TransactionFormPage 内部自建 BlocProvider<TransactionFormBloc>。
                    // extra = Transaction(可选):复制模式 —— 预填原交易字段(日期与
                    // 时间取当前),提交走创建。
                    builder: (_, state) => TransactionFormPage(
                      existing:
                          state.extra is Transaction ? state.extra as Transaction : null,
                      isCopy: state.extra is Transaction,
                    ),
                  ),
                  GoRoute(
                    path: ':id',
                    // TransactionDetailPage 在 initState 里
                    // context.read<TransactionBloc>() 触发 LoadTransactionDetail，
                    // 故这里必须 provide TransactionBloc（否则 ProviderNotFoundException）。
                    // F77(7/10):注入结清关联端口(没注册时不查,详情照常)。
                    builder: (context, state) =>
                        BlocProvider<TransactionBloc>(
                      create: (_) => TransactionBloc(
                          getIt<TransactionRepository>(),
                          settlementLookup:
                              getIt.isRegistered<SettlementTransactionLookup>()
                                  ? getIt<SettlementTransactionLookup>()
                                  : null),
                      child: TransactionDetailPage(
                          id: state.pathParameters['id']!),
                    ),
                    routes: [
                      GoRoute(
                        path: 'edit',
                        // 编辑：独立 TransactionBloc 加载该交易，Loaded 后用
                        // TransactionFormPage(existing:) edit 模式渲染（提交走
                        // UpdateTransactionRequested → repo.update）。复合多分录
                        //（>2 / 不平衡）三栏表单无法表达 → 提示页，避免 update 丢分录。
                        builder: (context, state) =>
                            BlocProvider<TransactionBloc>(
                          create: (_) {
                            final b = TransactionBloc(
                                getIt<TransactionRepository>());
                            b.add(LoadTransactionDetail(
                                state.pathParameters['id']!));
                            return b;
                          },
                          child: BlocBuilder<TransactionBloc,
                              TransactionState>(
                            buildWhen: (p, c) =>
                                c is TransactionDetailLoading ||
                                c is TransactionDetailLoaded ||
                                c is TransactionDetailError,
                            builder: (ctx, st) {
                              if (st is TransactionDetailLoaded) {
                                final txn = st.transaction;
                                if (txn.entries.length != 2 ||
                                    !txn.isBalanced) {
                                  return _compoundTxnEditNotice(ctx);
                                }
                                return TransactionFormPage(existing: txn);
                              }
                              if (st is TransactionDetailError) {
                                return Scaffold(
                                  // F4-P2:错误页底色走语义令牌(暗色跟随主题)。
                                  backgroundColor: ctx.yucai.bg,
                                  body: Center(
                                      child: Text('加载失败：${st.message}')),
                                );
                              }
                              return const Scaffold(
                                body: Center(
                                    child: CircularProgressIndicator()),
                              );
                            },
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              GoRoute(
                path: '/categories',
                // CategoryManagementPage 从树里读 CategoryBloc（无 getIt 工厂），
                // 故这里 provide。四个 use case 均经 injectable 注册。
                builder: (_, __) => BlocProvider<CategoryBloc>(
                  create: (_) => CategoryBloc(
                    getIt<ListAccountsUseCase>(),
                    getIt<CreateAccountUseCase>(),
                    getIt<DeleteAccountUseCase>(),
                    getIt<UpdateAccountUseCase>(),
                  ),
                  child: const CategoryManagementPage(),
                ),
              ),
            ],
          ),
          StatefulShellBranch(
            // 同 accounts 分支(见上 observers 注释):debts 分支挂独立观察者,
            // 否则 DebtsPage 订阅的顶层 routeObserver 看不到本分支嵌套
            // Navigator 的 /debts/new、/debts/:id push/pop → didPopNext
            // 从未触发,创建/编辑后列表靠共享 bloc 的写后刷新兜底、删除
            // (详情页独立 bloc)后列表完全不刷新。
            observers: [debtsRouteObserver],
            routes: [
              GoRoute(
                path: '/debts',
                // 列表页：路由层 provide DebtBloc，进入即拉 borrowedIn 过滤的
                // LoadDebtsRequested（仅借入/负债；债权/借出归 /receivables，
                // 对齐 receivables 分支的 borrowedOut 过滤）。
                builder: (_, __) => MultiBlocProvider(
                  providers: [
                    // 共享单例必须用 .value:create: 会让 provider 拥有并 close
                    // 单例 → 切页返回时 Bad state:Cannot add new events after
                    // calling close(列表页 initState/didChangeDependencies 自
                    // 行 dispatch LoadDebtsRequested,无需路由播种)。
                    BlocProvider<DebtBloc>.value(
                      value: getIt<DebtBloc>(),
                    ),
                    // DebtsPage._content 用 CurrencyBloc 做总计换算(toPreferred),
                    // 需 provide(对齐 /accounts MultiBlocProvider)。
                    BlocProvider<CurrencyBloc>(
                      create: (_) {
                        final b = getIt<CurrencyBloc>();
                        b.add(const LoadCurrenciesRequested());
                        b.add(const LoadPreferencesRequested());
                        return b;
                      },
                    ),
                  ],
                  child: const DebtsPage(),
                ),
                routes: [
                  GoRoute(
                    path: 'new',
                    // 表单页 context.read<DebtBloc>() 触发 CreateDebtRequested，
                    // 嵌套路由是 /debts 的兄弟子树（非 DebtsPage 子节点），
                    // 不能继承 /debts builder 的 BlocProvider，故这里独立 provide。
                    builder: (_, __) => BlocProvider<DebtBloc>.value(
                      // 共享单例(.value,不被 provider close):创建成功即刷新列表。
                      value: getIt<DebtBloc>(),
                      child: const DebtFormPage(),
                    ),
                  ),
                  GoRoute(
                    path: ':id',
                    // 详情页用独立 DebtBloc（列表页 bloc 在跳转时被释放），
                    // 进入即 LoadDebtRequested(id)，对齐 /accounts/:id 独立 AccountBloc。
                    builder: (_, state) => MultiBlocProvider(
                      providers: [
                        BlocProvider<DebtBloc>(
                          create: (_) {
                            final id = state.pathParameters['id']!;
                            final b = DebtBloc(getIt<DebtRepository>());
                            b.add(LoadDebtRequested(id));
                            return b;
                          },
                        ),
                        // DebtDetailPage 用 CurrencyBloc 换算(_fmtSymbol)。
                        BlocProvider<CurrencyBloc>(
                          create: (_) {
                            final b = getIt<CurrencyBloc>();
                            b.add(const LoadCurrenciesRequested());
                            b.add(const LoadPreferencesRequested());
                            return b;
                          },
                        ),
                      ],
                      child: DebtDetailPage(id: state.pathParameters['id']!),
                    ),
                    routes: [
                      GoRoute(
                        path: 'edit',
                        // 编辑表单:DebtFormPage(existing: debt) edit mode,
                        // 对齐 /receivables/:id/edit 模式。DebtBloc 由本 route provide,
                        // 表单提交走 UpdateDebtRequested。
                        builder: (_, state) => MultiBlocProvider(
                          providers: [
                            BlocProvider<DebtBloc>(
                              create: (_) {
                                final b = DebtBloc(getIt<DebtRepository>());
                                b.add(LoadDebtRequested(
                                    state.pathParameters['id']!));
                                return b;
                              },
                            ),
                            BlocProvider<CurrencyBloc>(
                              create: (_) {
                                final b = getIt<CurrencyBloc>();
                                b.add(const LoadCurrenciesRequested());
                                b.add(const LoadPreferencesRequested());
                                return b;
                              },
                            ),
                          ],
                          child: _DebtEditGate(
                            builder: (ctx, st) {
                              if (st is DebtDetailLoaded) {
                                return DebtFormPage(existing: st.detail.debt);
                              }
                              return const Center(
                                  child: CircularProgressIndicator());
                            },
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            // 同 debts 分支(见上 observers 注释):receivables 分支挂独立
            // 观察者,ReceivablesPage 的 didPopNext(表单/详情 pop 回来)由此
            // 触发列表 + ReceivablesSummary 回拉 —— 汇总(债权笔数等)此前
            // 只在 initState 拉一次,创建首笔债权后永远停在 0。
            observers: [receivablesRouteObserver],
            routes: [
              GoRoute(
                path: '/receivables',
                // 债权列表（branch 4）：与 /debts 同构，但 DebtBloc 以
                // LoadDebtsRequested(typeFilter: borrowedOut) 仅取借出方向。
                // CurrencyBloc 提供总计/小计换算（对齐 /debts /accounts）。
                builder: (_, __) => MultiBlocProvider(
                  providers: [
                    BlocProvider<DebtBloc>.value(
                      // 共享单例(user-acceptance 修复,同 /debts):/receivables/new
                      // 创建成功后的 LoadDebtsRequested 直接刷新本列表。
                      value: getIt<DebtBloc>(),
                    ),
                    BlocProvider<CurrencyBloc>(
                      create: (_) {
                        final b = getIt<CurrencyBloc>();
                        b.add(const LoadCurrenciesRequested());
                        b.add(const LoadPreferencesRequested());
                        return b;
                      },
                    ),
                  ],
                  child: const ReceivablesPage(),
                ),
                routes: [
                  GoRoute(
                    path: 'new',
                    // 表单页：嵌套路由是 /receivables 的兄弟子树，不继承
                    // /receivables builder 的 BlocProvider，故独立 provide。
                    // type 在表单内部固定 borrowedOut（Task 9）。
                    builder: (_, __) => BlocProvider<DebtBloc>.value(
                      // 共享单例:创建成功的刷新事件直达 /receivables 列表。
                      value: getIt<DebtBloc>(),
                      child: const ReceivableFormPage(),
                    ),
                  ),
                  GoRoute(
                    path: ':id',
                    // 详情页用独立 DebtBloc，进入即 LoadDebtRequested(id)，
                    // 对齐 /debts/:id。
                    builder: (_, state) => MultiBlocProvider(
                      providers: [
                        BlocProvider<DebtBloc>(
                          create: (_) {
                            final b = DebtBloc(getIt<DebtRepository>());
                            b.add(LoadDebtRequested(state.pathParameters['id']!));
                            return b;
                          },
                        ),
                        // ReceivableDetailPage 用 CurrencyBloc 换算。
                        BlocProvider<CurrencyBloc>(
                          create: (_) {
                            final b = getIt<CurrencyBloc>();
                            b.add(const LoadCurrenciesRequested());
                            b.add(const LoadPreferencesRequested());
                            return b;
                          },
                        ),
                      ],
                      child: ReceivableDetailPage(id: state.pathParameters['id']!),
                    ),
                    routes: [
                      GoRoute(
                        path: 'edit',
                        // 编辑表单:ReceivableFormPage(existing: debt) edit mode。
                        // LoadDebtRequested 后 DebtDetailLoaded 时构造 FormPage 预填,
                        // 对齐 /budgets/:id/edit 模式。DebtBloc 由本 route provide,
                        // 表单提交走 UpdateDebtRequested。
                        builder: (_, state) => MultiBlocProvider(
                          providers: [
                            BlocProvider<DebtBloc>(
                              create: (_) {
                                final b = DebtBloc(getIt<DebtRepository>());
                                b.add(LoadDebtRequested(
                                    state.pathParameters['id']!));
                                return b;
                              },
                            ),
                            BlocProvider<CurrencyBloc>(
                              create: (_) {
                                final b = getIt<CurrencyBloc>();
                                b.add(const LoadCurrenciesRequested());
                                b.add(const LoadPreferencesRequested());
                                return b;
                              },
                            ),
                          ],
                          child: _DebtEditGate(
                            builder: (ctx, st) {
                              if (st is DebtDetailLoaded) {
                                return ReceivableFormPage(
                                    existing: st.detail.debt);
                              }
                              if (st is DebtError) {
                                return Scaffold(
                                  body: Center(
                                      child: Text('加载失败：${st.message}')),
                                );
                              }
                              return const Scaffold(
                                body: Center(
                                    child: CircularProgressIndicator()),
                              );
                            },
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          // 持仓管理(branch 5):页内 tab 导航(各页自带 HoldingModuleTabs)。
          // 回退二级侧栏(SubMenuShell);子路由:/holdings + children。
          // ⚠️ 静态(trade/new/security/performance/goals)在 :id 前(GoRouter 匹配优先级,
          // 否则 trade/new 等被 :id 捕获渲染成 HoldingDetailPage)。
          StatefulShellBranch(
            // F14 疑点 #4:branch 嵌套 Navigator 挂独立观察者(同 transactions
            // branch,见 route_observer.dart 头注释)。持仓列表页订阅
            // holdingsRouteObserver:TradeSheet(/holdings/trade、/holdings/new)
            // 提交 pop 回来时 didPopNext 重拉列表(保留 typeFilter)。
            observers: [holdingsRouteObserver],
            routes: [
              GoRoute(
                path: '/holdings',
                builder: (_, __) => MultiBlocProvider(
                  providers: [
                    BlocProvider<HoldingBloc>(
                      create: (_) {
                        final b = HoldingBloc(getIt<HoldingRepository>());
                        b.add(const LoadHoldingsRequested());
                        return b;
                      },
                    ),
                    BlocProvider<CurrencyBloc>(
                      create: (_) {
                        final b = getIt<CurrencyBloc>();
                        b.add(const LoadCurrenciesRequested());
                        b.add(const LoadPreferencesRequested());
                        return b;
                      },
                    ),
                  ],
                  child: const HoldingsPage(),
                ),
                routes: [
                  GoRoute(
                    path: 'trade',
                    // 操作 sheet:extra 可带 type(buy/sell)决定初始 TradeType,
                    // 默认 buy。HoldingBloc 进入即拉证券主数据(证券选择器)。
                    builder: (_, state) {
                      final typeArg = state.extra is Map
                          ? (state.extra as Map)['type'] as String?
                          : null;
                      final initialType = TradeType.values.firstWhere(
                        (t) => t.name == typeArg,
                        orElse: () => TradeType.buy,
                      );
                      return BlocProvider<HoldingBloc>(
                        create: (_) {
                          final b = HoldingBloc(getIt<HoldingRepository>());
                          b.add(const LoadSecuritiesRequested());
                          return b;
                        },
                        child: TradeSheetPage(initialType: initialType),
                      );
                    },
                  ),
                  GoRoute(
                    path: 'new',
                    // 录入入口(默认 buy):与 trade 同构造,无 extra。
                    builder: (_, __) => BlocProvider<HoldingBloc>(
                      create: (_) {
                        final b = HoldingBloc(getIt<HoldingRepository>());
                        b.add(const LoadSecuritiesRequested());
                        return b;
                      },
                      child: const TradeSheetPage(),
                    ),
                  ),
                  GoRoute(
                    path: 'security',
                    // Security 管理:独立 HoldingBloc,进入即拉证券主数据。
                    builder: (_, __) => BlocProvider<HoldingBloc>(
                      create: (_) {
                        final b = HoldingBloc(getIt<HoldingRepository>());
                        b.add(const LoadSecuritiesRequested());
                        return b;
                      },
                      child: const SecurityPage(),
                    ),
                  ),
                  GoRoute(
                    path: 'performance',
                    // 收益统计:PerformanceBloc 进入即拉组合曲线/盈亏明细。
                    builder: (_, __) => MultiBlocProvider(
                      providers: [
                        BlocProvider<HoldingBloc>(
                          create: (_) {
                            final b = HoldingBloc(getIt<HoldingRepository>());
                            b.add(const LoadHoldingsRequested());
                            return b;
                          },
                        ),
                        BlocProvider<PerformanceBloc>(
                          create: (_) => getIt<PerformanceBloc>(),
                        ),
                        BlocProvider<CurrencyBloc>(
                          create: (_) {
                            final b = getIt<CurrencyBloc>();
                            b.add(const LoadCurrenciesRequested());
                            b.add(const LoadPreferencesRequested());
                            return b;
                          },
                        ),
                      ],
                      child: const PerformancePage(),
                    ),
                  ),
                  GoRoute(
                    path: 'goals',
                    // 目标关联:extra 传 holding(含 accountId + marketValueCents)。
                    builder: (_, state) {
                      final holding = state.extra is Map
                          ? (state.extra as Map)['holding'] as Holding?
                          : null;
                      return MultiBlocProvider(
                        providers: [
                          BlocProvider<HoldingBloc>(
                            create: (_) {
                              final b = HoldingBloc(getIt<HoldingRepository>());
                              b.add(const LoadHoldingsRequested());
                              return b;
                            },
                          ),
                          BlocProvider<CurrencyBloc>(
                            create: (_) {
                              final b = getIt<CurrencyBloc>();
                              b.add(const LoadCurrenciesRequested());
                              b.add(const LoadPreferencesRequested());
                              return b;
                            },
                          ),
                        ],
                        child: GoalLinkPage(
                          holding: holding ??
                              const Holding(
                                id: '',
                                accountId: '',
                                securityId: '',
                                securityName: '',
                                securitySymbol: '',
                                quantity: 0,
                                avgCostCents: 0,
                                marketValueCents: 0,
                                unrealizedPnlCents: 0,
                                version: 0,
                              ),
                          goalRepo: getIt<HoldingRepository>(),
                        ),
                      );
                    },
                  ),
                  GoRoute(
                    path: ':id',
                    // 详情(Task 8):HoldingBloc 进入即 LoadDetailRequested(id)。
                    builder: (_, state) => MultiBlocProvider(
                      providers: [
                        BlocProvider<HoldingBloc>(
                          create: (_) {
                            final id = state.pathParameters['id']!;
                            final b = HoldingBloc(getIt<HoldingRepository>());
                            b.add(LoadDetailRequested(id));
                            return b;
                          },
                        ),
                        BlocProvider<CurrencyBloc>(
                          create: (_) {
                            final b = getIt<CurrencyBloc>();
                            b.add(const LoadCurrenciesRequested());
                            b.add(const LoadPreferencesRequested());
                            return b;
                          },
                        ),
                      ],
                      child: HoldingDetailPage(id: state.pathParameters['id']!),
                    ),
                  ),
                ],
              ),
            ],
          ),
          // 预算管理（branch 6）：对齐 /holdings /debts 模板。列表/详情页
          // provide BudgetBloc（factory 注册，Task 7）。子路由顺序：静态 `/new`
          // 必须在 `/:id` 前（GoRouter 匹配优先级，否则被 :id 捕获；与 holdings
          // branch 一致）。
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/budgets',
                // 列表页：路由层 provide BudgetBloc，进入即拉 LoadListRequested
                //（BudgetListPage.initState 也会 dispatch 同样事件，双重保险：
                // 路由层先发，页面 initState 再发一次幂等）。
                builder: (_, __) => BlocProvider<BudgetBloc>.value(
                  // 共享单例(user-acceptance 修复,同 /debts):/budgets/new 创建
                  // 成功后的 LoadListRequested 直接刷新本列表。列表页 initState
                  // 仍会幂等重发 LoadListRequested。
                  value: getIt<BudgetBloc>(),
                  child: const BudgetListPage(),
                ),
                routes: [
                  // 静态子路由（必须在 :id 前）。
                  GoRoute(
                    path: 'new',
                    // 创建表单：BudgetFormPage(budgetId: null) = 创建模式。
                    // 表单 _loadAccounts 读 GetIt<AccountRepository>（已注册），
                    // 创建模式不读 BudgetBloc（_isEdit == false），但 BlocConsumer
                    // 在树里需要 BlocProvider 祖先 → provide 一个独立实例。
                    builder: (_, __) => BlocProvider<BudgetBloc>.value(
                      // 共享单例:创建成功的 BudgetListLoaded 直接刷新列表。
                      value: getIt<BudgetBloc>(),
                      child: const BudgetFormPage(),
                    ),
                  ),
                  GoRoute(
                    path: ':id',
                    // 详情页：共享单例，进入即 LoadDetailRequested(id)。
                    builder: (_, state) => BlocProvider<BudgetBloc>.value(
                      value: getIt<BudgetBloc>()
                        ..add(budget_event.LoadDetailRequested(
                            state.pathParameters['id']!)),
                      child: BudgetDetailPage(
                          id: state.pathParameters['id']!),
                    ),
                    routes: [
                      GoRoute(
                        path: 'edit',
                        // 编辑表单：BudgetFormPage(budgetId: id) = 编辑模式，
                        // _loadExisting 会 context.read<BudgetBloc>() → provide。
                        builder: (_, state) => BlocProvider<BudgetBloc>.value(
                          value: getIt<BudgetBloc>(),
                          child: BudgetFormPage(
                            budgetId: state.pathParameters['id'],
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          // 目标管理（branch 7）：对齐 /budgets 模板。列表/详情/表单页
          // provide GoalBloc（factory 注册，Task 11）。子路由顺序：静态 `/new`
          // 必须在 `/:id` 前（GoRouter 匹配优先级，否则被 :id 捕获；与 budgets
          // branch 一致）。
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/goals',
                // 列表页：路由层 provide GoalBloc，进入即拉 LoadListRequested
                //（GoalListPage.initState 也会 dispatch 同样事件，双重保险：
                // 路由层先发，页面 initState 再发一次幂等）。
                builder: (_, __) => BlocProvider<GoalBloc>(
                  create: (_) {
                    final b = GoalBloc(getIt<GoalRepository>());
                    b.add(const goal_event.LoadListRequested());
                    return b;
                  },
                  child: const GoalListPage(),
                ),
                routes: [
                  // 静态子路由（必须在 :id 前）。
                  GoRoute(
                    path: 'new',
                    // 创建表单：GoalFormPage(goalId: null) = 创建模式。
                    // 表单 _loadAccounts 读 GetIt<AccountRepository>，_loadDebts
                    // 读 GetIt<DebtRepository>（均注册）。创建模式不读 GoalBloc，
                    // 但 BlocConsumer 在树里需要 BlocProvider 祖先 → provide 独立实例。
                    builder: (_, __) => BlocProvider<GoalBloc>(
                      create: (_) => GoalBloc(getIt<GoalRepository>()),
                      child: const GoalFormPage(),
                    ),
                  ),
                  GoRoute(
                    path: ':id',
                    // 详情页：独立 GoalBloc，进入即 LoadDetailRequested(id)。
                    builder: (_, state) => BlocProvider<GoalBloc>(
                      create: (_) {
                        final id = state.pathParameters['id']!;
                        final b = GoalBloc(getIt<GoalRepository>());
                        b.add(goal_event.LoadDetailRequested(id));
                        return b;
                      },
                      child: GoalDetailPage(id: state.pathParameters['id']!),
                    ),
                    routes: [
                      GoRoute(
                        path: 'edit',
                        // 编辑表单：GoalFormPage(goalId: id) = 编辑模式，
                        // _loadExisting 会 context.read<GoalBloc>() → provide。
                        builder: (_, state) => BlocProvider<GoalBloc>(
                          create: (_) {
                            final id = state.pathParameters['id']!;
                            final b = GoalBloc(getIt<GoalRepository>());
                            b.add(goal_event.LoadDetailRequested(id));
                            return b;
                          },
                          child: GoalFormPage(
                            goalId: state.pathParameters['id'],
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          // 设置作为 shell branch 8(集成 sidebar/topbar 体系;独立 CurrencyBloc
          // 进入即拉 currencies + preferences 渲染 dropdown)。
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/settings',
                builder: (_, __) => MultiBlocProvider(
                  providers: [
                    BlocProvider<CurrencyBloc>(
                      create: (_) {
                        final b = getIt<CurrencyBloc>();
                        b.add(const LoadCurrenciesRequested());
                        b.add(const LoadPreferencesRequested());
                        return b;
                      },
                    ),
                  ],
                  child: const SettingsPage(),
                ),
                // 本地备份子页：静态路径「backup」，无 :id 冲突；BackupBloc
                // 在路由 builder 层 provide（对齐 budgets branch 模式）。
                routes: [
                  GoRoute(
                    path: 'backup',
                    builder: (_, __) => BlocProvider<BackupBloc>(
                      create: (_) => getIt<BackupBloc>(),
                      child: const BackupPage(),
                    ),
                    routes: [
                      GoRoute(
                        path: 'auto',
                        // 自动备份配置子页（P1 Task 5）：静态路径「auto」，
                        // 在 /settings/backup 下，无 :id 冲突。BackupSettingsBloc
                        // 在路由 builder 层 provide（对齐 backup / tags / templates
                        // 子路由模式）。
                        builder: (_, __) =>
                            BlocProvider<BackupSettingsBloc>(
                          create: (_) => getIt<BackupSettingsBloc>(),
                          child: const BackupSettingsPage(),
                        ),
                      ),
                    ],
                  ),
                  GoRoute(
                    path: 'tags',
                    // 标签管理子页：静态路径「tags」，无 :id 冲突；TagBloc
                    // 在路由 builder 层 provide（对齐 backup 子路由模式）。
                    builder: (_, __) => BlocProvider<TagBloc>(
                      create: (_) => getIt<TagBloc>(),
                      child: const TagPage(),
                    ),
                  ),
                  GoRoute(
                    path: 'conflicts',
                    // F18-T3(spec FR-5,design ADR-5):同步冲突面板(badge
                    // 冲突 chip 的落点;bind-only 前缀见顶部守卫)。工厂注册
                    // 的 ConflictListBloc 每次进入全新实例,port 经 DI 注入;
                    // Load 事件由页面 initState 自发(单一触发点,e2e/单测
                    // 同一挂载形态)。
                    builder: (_, __) => BlocProvider<ConflictListBloc>(
                      create: (_) => getIt<ConflictListBloc>(),
                      child: const ConflictPanelPage(),
                    ),
                  ),
                  GoRoute(
                    path: 'templates',
                    // 周期模板子页：静态路径「templates」，无 :id 冲突；TemplateBloc
                    // 在路由 builder 层 provide（对齐 backup / tags 子路由模式）。
                    builder: (_, __) => BlocProvider<TemplateBloc>(
                      create: (_) => getIt<TemplateBloc>(),
                      child: const TemplatePage(),
                    ),
                  ),
                ],
              ),
            ],
          ),
          // 提醒中心 / 收件箱(branch 9,2026-09 到期常显提醒 T4,spec
          // FR-5/FR-7):app shell 内平级页面(宽窄屏同其他页),但无侧栏/
          // 底栏入口 —— spec FR-7 裁入口唯二(聚合条「查看全部」+ 托盘
          // 菜单项),无候选时主窗口无入口属预期。分支置于末尾(index 9):
          // 侧栏/底栏/顶栏面包屑全按 branch 索引硬编码(0..8),末尾追加
          // 既有索引零移位;窄屏底栏无 inbox 槽 → _slotIndexOf 回退 0 高亮
          // (无候选主窗口本就无入口,不构成误导)。
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/inbox',
                // 页面无参构造:store/provider 走 guarded getIt(生产
                // AppDatabase 恒注册;接线任务落 InboxStore 共享实例后
                // 自动切换),测试注入走页面构造缝。
                builder: (_, __) => const InboxPage(),
              ),
            ],
          ),
          // 报表分析 branch(branch 10):branch = /reports 索引页(报表分析)
          // + full 子路由(财务报告)—— 视觉对齐批次(2026-09-29)先把
          // /reports/full 挂回 shell;同日用户反馈「两页形态不一」(财务
          // 报告有侧栏、报表分析还是全屏自带顶栏),本票把 /reports 索引页
          // 并入**同一 branch**(照 /holdings「列表页 + 静态子路由」结构),
          // 双页形态一致(侧栏/顶栏面包屑均由 shell 承载,页面自带顶栏退役)。
          // 取舍(对独立 branch 11):合并零增 branch、URL 树不变
          // (/reports/full 路径逐字不动),侧栏「报表分析」route '/reports'
          // 点击 = shell 内 branch 导航(不再整页跳出 shell 外顶层路由)。
          // 窄屏底栏无 reports 槽 → _slotIndexOf 回退 0 高亮(同 inbox
          // branch 9 先例,不构成误导:窄屏主入口是仪表盘快捷操作)。
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/reports',
                // 报表分析索引页:月/年 summary 汇总条 + 三图表 + 标签口径
                // 筛选(F8)+ 历史日期切换(P0-2);数据经 getIt
                // TransactionRepository 页内 FutureBuilder 拉取(无路由层
                // bloc),页面无参构造。
                builder: (_, __) => const ReportPage(),
                routes: [
                  GoRoute(
                    path: 'full',
                    // F43 财务报告(FR-1「报表分析 › 财务报告」)。bloc 照
                    // /holdings 模式路由层 provide:getIt 工厂每次新实例,
                    // 页面 Initial 态(用户选期后点「生成报告」才触发汇编;
                    // Loaded 后翻期/切口径自动重生成,反馈②)。
                    builder: (_, __) => BlocProvider<FinancialReportBloc>(
                      create: (_) => getIt<FinancialReportBloc>(),
                      child: const FinancialReportPage(),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    ],
    initialLocation: '/home',
  );
}

/// 复合多分录交易（>2 entry 或不平衡）编辑提示页 —— 三栏表单（SimpleExpense/
/// Income/Transfer）只能表达 2-entry 形态，对复合分录强行 update 会丢分录。
/// 在 form-page 支持任意分录编辑前，路由层拦截并提示用户。
Scaffold _compoundTxnEditNotice(BuildContext context) {
  // F4-P2:提示页配色走语义令牌(原 AppColors 静态量 = 亮色锁定)。
  return Scaffold(
    backgroundColor: context.yucai.bg,
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(LucideIcons.info, size: 32, color: context.yucai.accent),
              const SizedBox(height: AppSpacing.sm),
              Text('该交易为复合分录',
                  style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: context.yucai.fg)),
              const SizedBox(height: 6),
              Text(
                '多分录交易暂不支持在表单中编辑，以免修改时丢失分录行。可在详情页删除后重新记一笔。',
                textAlign: TextAlign.center,
                style: TextStyle(color: context.yucai.muted, fontSize: 13),
              ),
              const SizedBox(height: AppSpacing.md),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('返回'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Bridges Bloc stream → ChangeNotifier so GoRouter re-evaluates redirect on auth changes.
class _AuthBlocListenable extends ChangeNotifier {
  _AuthBlocListenable(AuthBloc bloc) {
    _sub = bloc.stream.listen((_) => notifyListeners());
  }
  late final StreamSubscription _sub;

  @override
  void dispose() {
    _sub.cancel();
    super.dispose();
  }
}
