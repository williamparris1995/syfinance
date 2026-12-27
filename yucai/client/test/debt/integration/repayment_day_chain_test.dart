// F75 独立还款日 · 全链路集成测试(测试阶段补)。
//
// 与分层测试不同:这里表单页、状态层、仓库、数据源、数据库全部是交付的真实
// 实现,一层都不替换(只有远端数据源与账户仓库用替身——前者在游客路由下不该
// 被碰到,每个用例结尾都验证零调用;后者与还款日无关,只是转给真实数据源)。
// 要钉的是几层拼起来才成立的行为:
//   1. 新建:预览里的日期与落库期表对应的前几期逐日一致;每期金额不因还款日
//      而变(spec FR-3)。
//   2. 关库重开后还款日仍在,编辑表单照常回显(FR-6)。
//   3. 编辑改还款日:预览里从第「已还期数加一」个起的日期与保存后的未还期次
//      逐日一致,已还期次原样不动(FR-3、FR-5)。
//   4. 清空还款日:保存后未还期次回到跟最后一个已还期次同号(FR-5)。编辑预览
//      仍从起始日整表重算(既有做法),所以这种情形下预览里的日号与保存结果
//      不同——用户已裁定记为已知限制(spec FR-3 下有说明,修预览另立票),
//      这里只钉保存结果。
//   5. 编辑卡贷只改名称:账单日与期表不动(FR-7)。
//   6. 卡贷改成普通分类后保存:账单日清成 0、期表不动(design ADR-4 与边界
//      情形表;评审时记为缺组合用例)。
//
// 写法说明:组件测试跑在假时钟上,而数据层写库走数据库事务,事务收尾会排一个
// 零延迟定时器去刷新表监听——假时钟下不拨表就永远不触发。所以凡碰真实数据库
// 的步骤都放进 runAsync(走真实时钟),状态层也在真实时钟里创建(它的事件处理
// 跟着创建时的时钟走);界面的渲染与断言照常在假时钟里拨表。
//
// 预览卡只展示前 5 期,所以「预览与落库一致」比的是前 5 期;整张期表的日期按
// spec FR-3 / FR-4 / FR-5 手写,不经被测代码推导。
import 'dart:io';

import 'package:dartz/dartz.dart' as dartz;
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';

import 'package:yucai_client/account/data/account_local_ds.dart';
import 'package:yucai_client/account/domain/entities/account_entity.dart';
import 'package:yucai_client/account/domain/repositories/account_repository.dart';
import 'package:yucai_client/account/domain/value_objects.dart';
import 'package:yucai_client/core/data_refresh.dart';
import 'package:yucai_client/core/localdb/app_database.dart' as db;
import 'package:yucai_client/core/session_mode/session_mode_tracker.dart';
import 'package:yucai_client/currency/presentation/bloc/currency_bloc.dart';
import 'package:yucai_client/currency/presentation/bloc/currency_state.dart';
import 'package:yucai_client/debt/data/debt_local_ds.dart';
import 'package:yucai_client/debt/data/debt_remote_ds.dart';
import 'package:yucai_client/debt/data/debt_repository_impl.dart';
import 'package:yucai_client/debt/domain/entities/debt_entity.dart';
import 'package:yucai_client/debt/domain/value_objects.dart';
import 'package:yucai_client/debt/presentation/bloc/debt_bloc.dart';
import 'package:yucai_client/debt/presentation/pages/debt_form_page.dart';
import 'package:yucai_client/debt/presentation/pages/receivable_form_page.dart';
import 'package:yucai_client/transaction/data/balance_updater.dart';
import 'package:yucai_client/transaction/data/transaction_local_ds.dart';

class _MockRemote extends Mock implements DebtRemoteDataSource {}

class _MockAccountRepo extends Mock implements AccountRepository {}

class _FakeCurrencyBloc extends Fake implements CurrencyBloc {
  @override
  CurrencyState get state => const CurrencyState();
  @override
  Stream<CurrencyState> get stream => Stream.value(const CurrencyState());
}

String iso(PaymentEntry e) =>
    e.paymentDate.toIso8601String().substring(0, 10);

/// 期表快照:每行的 id、日期、三项金额、已还标记(重排会换 id)。
List<(String, String, int, int, int, bool)> rowsOf(DebtDetail d) => d.schedule
    .map((e) =>
        (e.id, iso(e), e.principalCents, e.interestCents, e.totalCents, e.paid))
    .toList();

/// 真实数据库上的读写:放进 runAsync,走真实时钟。
Future<T> io<T>(WidgetTester t, Future<T> Function() body) async {
  final result = await t.runAsync(body);
  return result as T;
}

/// 一套真实实现:文件库 → 数据源 → 仓库。只有远端数据源是替身。
class Rig {
  Rig(this.file) {
    open();
  }

  final File file;
  late db.AppDatabase database;
  late DebtLocalDataSource debts;
  late final _MockRemote _remote;

  /// 远端数据源替身(给用例结尾的零调用验证用)。
  Mock get remote => _remote;
  late DebtRepositoryImpl repo;

  void open() {
    database = db.AppDatabase(NativeDatabase(file));
    debts = DebtLocalDataSource(database,
        TransactionLocalDataSource(database, BalanceLocalUpdater(database)));
    _remote = _MockRemote();
    // 游客模式(数据走本地),与用户日常使用的模式一致。
    repo =
        DebtRepositoryImpl(_remote, debts, SessionModeTracker()..isGuest = true);
  }

  /// 关库再开:模拟关闭应用后重新打开。
  void reopenSync() {
    database = db.AppDatabase(NativeDatabase(file));
    debts = DebtLocalDataSource(database,
        TransactionLocalDataSource(database, BalanceLocalUpdater(database)));
    repo = DebtRepositoryImpl(
        _remote, debts, SessionModeTracker()..isGuest = true);
  }

  Future<int> billingDayInDb(String id) async =>
      (await database.debtDao.getDebtById(id))!.billingDay;

  /// 把期表的前 [n] 期直接标成已还(照 debt_repayment_day_test 的做法,不走记账)。
  Future<void> payFirst(DebtDetail detail, int n) async {
    for (final e in detail.schedule.take(n)) {
      await (database.update(database.paymentScheduleEntries)
            ..where((t) => t.id.equals(e.id)))
          .write(db.PaymentScheduleEntriesCompanion(
        paid: const Value(true),
        paidCents: Value(e.totalCents),
        transactionId: const Value('txn-seeded'),
      ));
    }
  }
}

/// 四个账户:应收户、借出来源户、贷款户、现金户。
typedef Accounts = ({Account recv, Account src, Account loan, Account cash});

Future<Accounts> seedAccounts(Rig rig) async {
  final accounts = AccountLocalDataSource(rig.database);
  Future<Account> add(
          String name, AccountType type, AccountCategory cat,
          {int balance = 0}) async =>
      accounts.create(CreateAccountParams(
        name: name,
        accountType: type,
        category: cat,
        currencyCode: 'CNY',
        initialBalanceCents: balance,
        ownership: Ownership.personal,
      ));
  return (
    recv: await add('应收账款', AccountType.asset, AccountCategory.otherAsset),
    src: await add('储蓄卡', AccountType.asset, AccountCategory.savings,
        balance: 1000000),
    loan: await add('贷款户', AccountType.liability, AccountCategory.loan),
    cash: await add('现金', AccountType.asset, AccountCategory.savings,
        balance: 1000000),
  );
}

/// 账户仓库替身:列表转给真实数据源(表单的账户下拉用)。
AccountRepository accountRepoOf(Rig rig) {
  final repo = _MockAccountRepo();
  final ds = AccountLocalDataSource(rig.database);
  when(() => repo.list())
      .thenAnswer((_) async => dartz.Right(await ds.list()));
  return repo;
}

/// 一笔借出款:借出日 2026-12-05、¥10,000、24 期、等额本息、年利率 5%,
/// 还款日可指定(与微粒贷那笔同形,只是方向换成借出)。
Future<Debt> seedReceivable(Rig rig, Account recv, {int billingDay = 10}) =>
    rig.debts.create(
      accountId: recv.id,
      counterparty: '王五',
      interestRate: 0.05,
      amortizationIndex: 0,
      startDate: DateTime.utc(2026, 12, 5),
      dueDate: DateTime.utc(2028, 12, 10),
      totalPrincipalCents: 1000000,
      type: DebtType.borrowedOut,
      subtype: ReceivableSubtypes.business,
      billingDay: billingDay,
    );

/// 一笔独立还款的卡贷:账单日 5、每期固定手续费 ¥300、3 期。
Future<Debt> seedCardLoan(Rig rig, Account loan) => rig.debts.create(
      accountId: loan.id,
      counterparty: 'e招贷',
      interestRate: 0.072,
      amortizationIndex: 0,
      startDate: DateTime.utc(2026, 9, 10),
      dueDate: DateTime.utc(2026, 9, 10), // 按期数模式由数据源推导覆写
      totalPrincipalCents: 5000000,
      type: DebtType.borrowedIn,
      subtype: DebtSubtypes.cardLoan,
      termPeriods: 3,
      billingDay: 5,
      flatFeeCents: 30000,
    );

const desktop = Size(1400, 900);
final field = find.byKey(const ValueKey('repaymentDayField'));
final submit = find.byKey(const ValueKey('submitButton'));
final dateOnly = RegExp(r'^\d{4}-\d{2}-\d{2}$');

String fieldText(WidgetTester t) =>
    t.widget<TextFormField>(field).controller!.text;

Future<void> typeDay(WidgetTester t, String text) async {
  await t.enterText(field, text);
  await t.pumpAndSettle();
}

/// 预览卡里的全部期次日期(按行顺序;预览卡只展示前 5 期)。
List<String> previewDates(WidgetTester t) => t
    .widgetList<Text>(find.descendant(
        of: find.byKey(const ValueKey('amortizationPreview')),
        matching: find.byType(Text)))
    .map((w) => w.data ?? '')
    .where((s) => dateOnly.hasMatch(s))
    .toList();

/// 预览卡里除日期以外的全部文字(期数、利息、各期金额)。
List<String> previewTextsWithoutDates(WidgetTester t) => t
    .widgetList<Text>(find.descendant(
        of: find.byKey(const ValueKey('amortizationPreview')),
        matching: find.byType(Text)))
    .map((w) => w.data ?? '')
    .where((s) => !dateOnly.hasMatch(s))
    .toList();

/// 滚动目标到视口中部(照 debt_form_page_test 的做法:页面是
/// SingleChildScrollView,直接位移 scroll position)。
Future<void> scrollTo(WidgetTester t, Finder f) async {
  if (FocusManager.instance.primaryFocus != null) {
    FocusManager.instance.primaryFocus!.unfocus();
    await t.pumpAndSettle();
  }
  final render = t.renderObject<RenderBox>(f);
  final vp = t.view.physicalSize / t.view.devicePixelRatio;
  final top = render.localToGlobal(Offset.zero).dy;
  final bottom = top + render.size.height;
  if (top >= 0 && bottom <= vp.height) return;
  final delta = (top + bottom) / 2 - vp.height / 2;
  if (delta.abs() < 1) return;
  final state = t.state<ScrollableState>(find.byType(Scrollable).first);
  final pos = state.position;
  await pos.moveTo(
      (pos.pixels + delta).clamp(pos.minScrollExtent, pos.maxScrollExtent));
  await t.pumpAndSettle();
}

/// 展开借款表单的段③高级(默认折叠;幂等)。
Future<void> openAdvanced(WidgetTester t) async {
  if (find.byKey(const ValueKey('advancedHintOpen')).evaluate().isNotEmpty) {
    return;
  }
  await scrollTo(t, find.byKey(const ValueKey('advancedFoldToggle')));
  await t.tap(find.byKey(const ValueKey('advancedFoldToggle')));
  await t.pumpAndSettle();
}

/// 点场景卡(「借钱到银行卡」「信用卡里的分期」等)。
Future<void> tapScenario(WidgetTester t, String id) async {
  await scrollTo(t, find.byKey(ValueKey('scenarioCard-$id')));
  await t.tap(find.byKey(ValueKey('scenarioCard-$id')));
  await t.pumpAndSettle();
}

/// 起一张借出款表单:新建时预置借出日 2026-12-05、到期日 2028-12-10、
/// 应收户与来源户。
Future<void> pumpReceivable(WidgetTester t, DebtBloc bloc,
    AccountRepository accountRepo, Accounts ac,
    {Debt? existing, bool byPeriods = false}) async {
  t.view.physicalSize = desktop;
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.resetPhysicalSize);
  if (GetIt.instance.isRegistered<AccountRepository>()) {
    GetIt.instance.unregister<AccountRepository>();
  }
  GetIt.instance.registerSingleton<AccountRepository>(accountRepo);
  await t.pumpWidget(MaterialApp(
    key: UniqueKey(),
    home: MultiBlocProvider(
      providers: [
        BlocProvider<DebtBloc>.value(value: bloc),
        BlocProvider<CurrencyBloc>.value(value: _FakeCurrencyBloc()),
      ],
      child: ReceivableFormPage(
        existing: existing,
        initialStartDate: DateTime(2026, 12, 5),
        initialDueDate: byPeriods ? null : DateTime(2028, 12, 10),
        initialAccountId: ac.recv.id,
        initialSourceAccountId: ac.src.id,
      ),
    ),
  ));
  await t.pumpAndSettle();
  if (byPeriods) {
    // 切到「按期数」,填 24 期。
    await scrollTo(t, find.text('按期数'));
    await t.tap(find.text('按期数'));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('termPeriodsField')), '24');
    await t.pumpAndSettle();
  }
}

/// 起一张借款表单的编辑态(账户下拉经账户仓库取)。
Future<void> pumpDebtForm(WidgetTester t, DebtBloc bloc,
    AccountRepository accountRepo, Accounts ac, Debt existing) async {
  t.view.physicalSize = desktop;
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.resetPhysicalSize);
  if (GetIt.instance.isRegistered<AccountRepository>()) {
    GetIt.instance.unregister<AccountRepository>();
  }
  GetIt.instance.registerSingleton<AccountRepository>(accountRepo);
  await t.pumpWidget(MaterialApp(
    key: UniqueKey(),
    home: MultiBlocProvider(
      providers: [
        BlocProvider<DebtBloc>.value(value: bloc),
        BlocProvider<CurrencyBloc>.value(value: _FakeCurrencyBloc()),
      ],
      child: DebtFormPage(
        existing: existing,
        initialAccountId: ac.loan.id,
        initialDisbursementAccountId: ac.cash.id,
      ),
    ),
  ));
  await t.pumpAndSettle();
}

/// 填全新建借出款表单的其余必填项(债务人 / 借出本金 / 利率)。
Future<void> fillBasics(WidgetTester t) async {
  await t.enterText(find.byKey(const ValueKey('counterpartyField')), '王五');
  await t.enterText(find.byKey(const ValueKey('principalField')), '10000');
  await t.enterText(find.byKey(const ValueKey('rateField')), '5.0');
  await t.pumpAndSettle();
}

/// 保存:调用保存按钮的回调(与点按同一个入口),等状态层与数据层在真实时钟里
/// 跑完,再拨表让界面跟上。
Future<void> submitForm(WidgetTester t) async {
  await t.ensureVisible(submit);
  await t.pumpAndSettle();
  final onPressed = t.widget<FilledButton>(submit).onPressed;
  expect(onPressed, isNotNull, reason: '保存按钮应当可用');
  await t.runAsync(() async {
    onPressed!();
    await Future<void>.delayed(const Duration(milliseconds: 600));
  });
  await t.pumpAndSettle();
}

void main() {
  final getIt = GetIt.instance;

  late Directory dir;
  late Rig rig;
  late Accounts ac;
  late AccountRepository accountRepo;
  late DebtBloc bloc;

  setUp(() async {
    await getIt.reset();
    getIt.registerLazySingleton<DataRefreshNotifier>(DataRefreshNotifier.new);
    dir = await Directory.systemTemp.createTemp('yucai_f75_chain');
    rig = Rig(File('${dir.path}/yucai.db'));
    ac = await seedAccounts(rig);
    accountRepo = accountRepoOf(rig);
  });

  tearDown(() async {
    await bloc.close();
    await rig.database.close();
    dir.deleteSync(recursive: true);
    await getIt.reset();
  });

  /// 在真实时钟里建状态层(事件处理跟着创建时的时钟走)。
  Future<DebtBloc> newBloc(WidgetTester t) =>
      io(t, () async => DebtBloc(rig.repo));

  testWidgets('新建:预览日期与落库期表一致;关库重开后还款日仍在', (t) async {
    bloc = await newBloc(t);
    await pumpReceivable(t, bloc, accountRepo, ac);
    await fillBasics(t);
    final datesBefore = previewDates(t);
    final textsBefore = previewTextsWithoutDates(t);
    expect(datesBefore.first, '2027-01-05');

    await typeDay(t, '10');
    final preview = previewDates(t);
    expect(preview, [
      '2027-01-10',
      '2027-02-10',
      '2027-03-10',
      '2027-04-10',
      '2027-05-10',
    ]);
    // 每期金额不因还款日而改变(FR-3)。
    expect(previewTextsWithoutDates(t), textsBefore);

    await submitForm(t);

    final saved = await io(t, () async {
      final created = (await rig.debts.list())
          .singleWhere((d) => d.type == DebtType.borrowedOut);
      return rig.debts.get(created.id);
    });
    final savedDates = saved.schedule.map(iso).toList();
    expect(savedDates, hasLength(24));
    expect(savedDates.first, '2027-01-10');
    expect(savedDates[22], '2028-11-10');
    expect(savedDates.last, '2028-12-10');
    // 预览里展示的前 5 期与落库期表逐日一致(FR-3)。
    expect(savedDates.take(preview.length).toList(), preview);
    expect(saved.debt.billingDay, 10);
    expect(await io(t, () => rig.billingDayInDb(saved.debt.id)), 10);
    expect(saved.debt.dueDate, DateTime.utc(2028, 12, 10));

    // 关闭应用后重新打开:还款日仍在,期表不变,编辑表单回显 10(FR-6)。
    final reopened = await io(t, () async {
      await bloc.close();
      await rig.database.close();
      rig.reopenSync();
      return rig.repo.get(saved.debt.id);
    });
    final detail = reopened.fold<DebtDetail?>((_) => null, (d) => d);
    expect(detail, isNotNull);
    expect(detail!.debt.billingDay, 10);
    expect(detail.schedule.map(iso).toList(), savedDates);
    accountRepo = accountRepoOf(rig);
    bloc = await newBloc(t);
    await pumpReceivable(t, bloc, accountRepo, ac, existing: detail.debt);
    expect(fieldText(t), '10');
    verifyZeroInteractions(rig.remote);
  });

  testWidgets('借出款按期数排期:还款日 10,预览与落库都从 2027-01-10 起', (t) async {
    bloc = await newBloc(t);
    await pumpReceivable(t, bloc, accountRepo, ac, byPeriods: true);
    await fillBasics(t);
    await typeDay(t, '10');
    final preview = previewDates(t);
    expect(preview, [
      '2027-01-10',
      '2027-02-10',
      '2027-03-10',
      '2027-04-10',
      '2027-05-10',
    ]);

    await submitForm(t);

    final saved = await io(t, () async {
      final created = (await rig.debts.list())
          .singleWhere((d) => d.type == DebtType.borrowedOut);
      return rig.debts.get(created.id);
    });
    final savedDates = saved.schedule.map(iso).toList();
    expect(savedDates, hasLength(24));
    expect(savedDates.first, '2027-01-10');
    expect(savedDates[22], '2028-11-10');
    expect(savedDates.last, '2028-12-10');
    expect(savedDates.take(preview.length).toList(), preview);
    expect(saved.debt.dueDate, DateTime.utc(2028, 12, 10));
    expect(await io(t, () => rig.billingDayInDb(saved.debt.id)), 10);
    verifyZeroInteractions(rig.remote);
  });

  testWidgets('编辑改还款日:预览第 4 个起与保存后的未还期次逐日一致', (t) async {
    final d = await io(t, () async {
      final created = await seedReceivable(rig, ac.recv);
      await rig.payFirst(await rig.debts.get(created.id), 3);
      return created;
    });
    final seeded = await io(t, () => rig.debts.get(d.id));

    bloc = await newBloc(t);
    await pumpReceivable(t, bloc, accountRepo, ac, existing: seeded.debt);
    expect(fieldText(t), '10');
    await typeDay(t, '15');
    final preview = previewDates(t);
    // 编辑预览按新参数整表重算(现有做法):第 1 个是 2027-01-15。
    expect(preview.first, '2027-01-15');
    expect(preview[3], '2027-04-15');

    await submitForm(t);

    final after = await io(t, () => rig.debts.get(d.id));
    final paidRows = rowsOf(after).take(3).toList();
    expect(paidRows, rowsOf(seeded).take(3).toList());
    expect(paidRows.map((r) => r.$2),
        ['2027-01-10', '2027-02-10', '2027-03-10']);
    final unpaid = after.schedule.skip(3).map(iso).toList();
    expect(unpaid, hasLength(21));
    expect(unpaid.first, '2027-04-15');
    expect(unpaid.last, '2028-12-15');
    // 预览里从第 4 个起的日期 = 保存后的未还期次(FR-3 编辑情形)。
    expect(unpaid.take(preview.length - 3).toList(), preview.sublist(3));
    expect(after.debt.dueDate, DateTime.utc(2028, 12, 15));
    expect(await io(t, () => rig.billingDayInDb(d.id)), 15);
    verifyZeroInteractions(rig.remote);
  });

  testWidgets('清空还款日:未还期次回到与最后一个已还期次同号', (t) async {
    final d = await io(t, () async {
      final created = await seedReceivable(rig, ac.recv);
      await rig.payFirst(await rig.debts.get(created.id), 3);
      return created;
    });
    final seeded = await io(t, () => rig.debts.get(d.id));

    bloc = await newBloc(t);
    await pumpReceivable(t, bloc, accountRepo, ac, existing: seeded.debt);
    expect(fieldText(t), '10');
    await typeDay(t, '');
    await submitForm(t);

    final after = await io(t, () => rig.debts.get(d.id));
    expect(rowsOf(after).take(3).toList(), rowsOf(seeded).take(3).toList());
    final unpaid = after.schedule.skip(3).map(iso).toList();
    expect(unpaid, hasLength(21));
    expect(unpaid.first, '2027-04-10');
    expect(unpaid.last, '2028-12-10');
    expect(await io(t, () => rig.billingDayInDb(d.id)), 0);
    verifyZeroInteractions(rig.remote);
  });

  testWidgets('编辑卡贷只改名称:账单日与期表都不动', (t) async {
    final seeded = await io(t, () async =>
        rig.debts.get((await seedCardLoan(rig, ac.loan)).id));
    final before = rowsOf(seeded);
    expect(before.map((r) => r.$2), ['2026-10-05', '2026-11-05', '2026-12-05']);

    bloc = await newBloc(t);
    await pumpDebtForm(t, bloc, accountRepo, ac, seeded.debt);
    expect(field, findsNothing);
    await openAdvanced(t);
    // 每期手续费在编辑态必填、不回填(存量做法),照用户操作重新填一次。
    await t.enterText(
        find.byKey(const ValueKey('cardLoanFeeField')), '300');
    await t.enterText(
        find.byKey(const ValueKey('counterpartyField')), 'e招贷(改备注)');
    await t.pumpAndSettle();
    await submitForm(t);

    final after = await io(t, () async =>
        (await rig.repo.get(seeded.debt.id))
            .fold<DebtDetail?>((_) => null, (d) => d));
    expect(after, isNotNull);
    expect(after!.debt.counterparty, 'e招贷(改备注)');
    expect(after.debt.billingDay, 5);
    expect(await io(t, () => rig.billingDayInDb(seeded.debt.id)), 5);
    expect(rowsOf(after), before);
    verifyZeroInteractions(rig.remote);
  });

  testWidgets('卡贷改成普通分类后保存:账单日清成 0,期表不动', (t) async {
    final seeded = await io(t, () async =>
        rig.debts.get((await seedCardLoan(rig, ac.loan)).id));
    final before = rowsOf(seeded);

    bloc = await newBloc(t);
    await pumpDebtForm(t, bloc, accountRepo, ac, seeded.debt);
    expect(field, findsNothing);
    // 点「借钱到银行卡」场景卡,分类从卡贷换成信用贷款。
    await tapScenario(t, 'bank');
    // 换成普通分类后出现还款日输入(留空 = 跟起始日同一天)。
    expect(field, findsOneWidget);
    expect(fieldText(t), '');
    // 普通贷款的年利率要填(卡贷时由费率推导、输入框是空的);填回原值。
    await openAdvanced(t);
    await t.enterText(find.byKey(const ValueKey('rateField')), '7.2');
    await t.pumpAndSettle();
    await submitForm(t);

    final after = await io(t, () async =>
        (await rig.repo.get(seeded.debt.id))
            .fold<DebtDetail?>((_) => null, (d) => d));
    expect(after, isNotNull);
    expect(after!.debt.subtype, DebtSubtypes.creditLoan);
    expect(await io(t, () => rig.billingDayInDb(seeded.debt.id)), 0);
    expect(rowsOf(after), before);
    verifyZeroInteractions(rig.remote);
  });
}
