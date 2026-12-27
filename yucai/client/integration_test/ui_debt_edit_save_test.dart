/// F88 UI 链:编辑借款并保存(ui_debt_edit_save)。
///
/// 链路:DS 预置一笔借款 → 债务管理 → 卡片点入详情 → 「编辑」(经真实的
/// /debts/:id/edit 路由)→ 不改内容直接点「保存」→ 回到详情页。
/// 改之前这条路点保存后一直停在路由的加载占位上(表单被换掉,写入其实已
/// 落库);表单的 widget 测试直接泵页面、不经路由,所以由这条真壳用例守。
///
/// 断言:表单关掉、详情页在、没有转圈的加载占位;DS 侧版本号 +1。
///
/// Windows 桌面注意:请单独运行本文件(多集成文件同跑会有设备启动竞争,第二个文件 loading 失败)。
/// 运行:`flutter test integration_test/ui_debt_edit_save_test.dart -d windows --dart-define=YUCAI_DB_FILE=yucai_test.db`
library;

import 'package:flutter/material.dart' show CircularProgressIndicator;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:yucai_client/account/data/account_local_ds.dart';
import 'package:yucai_client/account/domain/repositories/account_repository.dart';
import 'package:yucai_client/account/domain/value_objects.dart';
import 'package:yucai_client/core/di/injection.dart';
import 'package:yucai_client/core/localdb/app_database.dart';
import 'package:yucai_client/debt/data/debt_local_ds.dart';
import 'package:yucai_client/debt/domain/value_objects.dart';
import 'package:yucai_client/debt/presentation/pages/debt_detail_page.dart';
import 'package:yucai_client/debt/presentation/pages/debt_form_page.dart';
import 'package:yucai_client/transaction/data/balance_updater.dart';
import 'package:yucai_client/transaction/data/transaction_local_ds.dart';

import 'link_support.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late DebtLocalDataSource debts;
  late String debtId;

  setUpAll(() async {
    // 确定性起点:删测试库 → 重建 DI → 幂等种子;借款经 DS 铺,UI 只测编辑保存。
    await resetTestDb();
    db = getIt<AppDatabase>();
    final txns = TransactionLocalDataSource(db, BalanceLocalUpdater(db));
    debts = DebtLocalDataSource(db, txns);
    final accounts = AccountLocalDataSource(db);

    // ---- 自包含夹具(「编辑存」前缀,与演示数据零耦合) ----
    final loan = await accounts.create(const CreateAccountParams(
      name: '编辑存贷款账户',
      accountType: AccountType.liability,
      category: AccountCategory.loan,
      currencyCode: 'CNY',
      initialBalanceCents: 0,
      ownership: Ownership.personal,
    ));
    // 一年期、无已还期次(相对真实 now,首期 = 下月,未逾期)。
    final now = DateTime.now();
    final debt = await debts.create(
      accountId: loan.id,
      counterparty: '编辑存借银行',
      interestRate: 0.05,
      amortizationIndex: 1,
      startDate: DateTime(now.year, now.month, now.day - 1),
      dueDate: DateTime(now.year + 1, now.month, 1),
      totalPrincipalCents: 100000, // 1,000.00
      type: DebtType.borrowedIn,
    );
    debtId = debt.id;
  });

  tearDownAll(deleteTestDb);

  testWidgets('编辑①详情 → 编辑 → 保存:回到详情页,不停在加载占位上', (t) async {
    final before = (await debts.get(debtId)).debt;

    await pumpAppInTallWindow(t);
    await goPage(t, '债务管理');

    // 借款卡点入详情(卡片 tap → push /debts/:id)。
    final card = find.text('编辑存借银行');
    expect(card.evaluate(), isNotEmpty, reason: '借款在列');
    await t.ensureVisible(card.first);
    await t.pumpAndSettle(const Duration(seconds: 1));
    await t.tap(card.first);
    await t.pumpAndSettle(const Duration(seconds: 2));

    // 详情页的「编辑」→ 真实的 /debts/:id/edit 路由。
    final edit = find.byTooltip('编辑');
    expect(edit.evaluate(), isNotEmpty, reason: '详情页有「编辑」');
    await t.ensureVisible(edit.first);
    await t.pumpAndSettle(const Duration(seconds: 1));
    await t.tap(edit.first);
    await t.pumpAndSettle(const Duration(seconds: 2));
    expect(find.byType(DebtFormPage), findsOneWidget, reason: '编辑表单出来了');

    // 不改内容直接保存(表单比窗口长,先滚进视口)。
    final save = find.descendant(
        of: find.byType(DebtFormPage), matching: find.text('保存'));
    expect(save.evaluate(), hasLength(1), reason: '表单里只有一个「保存」');
    await t.ensureVisible(save);
    await t.pumpAndSettle(const Duration(seconds: 1));
    await t.tap(save);
    // 保存后一帧一帧泵到表单关掉为止(最多 10 秒)。不用 pumpAndSettle:回到
    // 改之前的树,路由的加载占位会一直转,settle 要等满自己的十分钟超时才失败。
    for (var i = 0;
        i < 40 && find.byType(DebtFormPage).evaluate().isNotEmpty;
        i++) {
      await t.pump(const Duration(milliseconds: 250));
    }
    await t.pump(const Duration(milliseconds: 500));

    expect(find.byType(DebtFormPage), findsNothing, reason: '保存后表单关掉了');
    expect(find.byType(CircularProgressIndicator), findsNothing,
        reason: '没有停在路由的加载占位上');
    expect(find.byType(DebtDetailPage), findsOneWidget, reason: '回到详情页');
    expect(find.byTooltip('编辑'), findsWidgets, reason: '详情页的操作按钮回来了');

    // ---- DS 断言:写入落库 ----
    final after = (await debts.get(debtId)).debt;
    expect(after.version, before.version + 1, reason: '保存写入,版本号 +1');
  });
}
