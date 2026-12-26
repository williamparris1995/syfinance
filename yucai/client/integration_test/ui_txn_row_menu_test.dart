/// F81 交易记录页行上的右键:两条真壳路径(spec FR-19、FR-21、FR-22)。
///
///   ① 拖选行里的描述 → 在选中的字上右键 → 弹「复制 / 全选」→ 点「复制」→
///      粘贴到筛选条的搜索框 → 回车,列表只剩匹配的行;
///   ② 没有选中时在行上右键 → 行菜单四项 → 「复制交易」打开预填的记一笔
///      表单 → 保存 → 库里多一笔,原来那笔不变,列表里多一行。
///
/// 剪贴板是真的系统剪贴板:用例跑完把原来的文字内容还回去。
/// F82:选区菜单的全选一项写明范围(「全选已加载的 N 笔」),按开头两个字找。
/// Windows 桌面注意:请单独运行本文件(多集成文件同跑会有设备启动竞争)。
/// 运行:`flutter test integration_test/ui_txn_row_menu_test.dart -d windows --dart-define=YUCAI_DB_FILE=yucai_test.db`
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart'
    show EditableText, TextInputAction, TextField;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:yucai_client/account/data/account_local_ds.dart';
import 'package:yucai_client/account/domain/repositories/account_repository.dart';
import 'package:yucai_client/account/domain/value_objects.dart';
import 'package:yucai_client/core/di/injection.dart';
import 'package:yucai_client/core/localdb/app_database.dart';
import 'package:yucai_client/transaction/data/balance_updater.dart';
import 'package:yucai_client/transaction/data/transaction_local_ds.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_repository.dart';
import 'package:yucai_client/transaction/presentation/pages/transactions_page.dart'
    show TransactionsPage;

import 'link_support.dart';

const _lunch = '行右键午饭';
const _metro = '行右键地铁';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  ClipboardData? clipboardBefore;

  setUpAll(() async {
    await resetTestDb();
    clipboardBefore = await Clipboard.getData('text/plain');
    db = getIt<AppDatabase>();
    final cash = await fundsAccount('行右键钱包', 100000);
    final accounts = AccountLocalDataSource(db);
    final food = await accounts.create(const CreateAccountParams(
      name: '行右键餐饮',
      accountType: AccountType.expense,
      category: AccountCategory.otherAsset,
      currencyCode: 'CNY',
      initialBalanceCents: 0,
      ownership: Ownership.personal,
    ));
    final transport = await accounts.create(const CreateAccountParams(
      name: '行右键交通',
      accountType: AccountType.expense,
      category: AccountCategory.otherAsset,
      currencyCode: 'CNY',
      initialBalanceCents: 0,
      ownership: Ownership.personal,
    ));
    final ds = TransactionLocalDataSource(db, BalanceLocalUpdater(db));
    // 记在今天:页面缺省范围是本月(F81 FR-11),一进页这两笔就在列。
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    await ds.recordExpense(RecordExpenseParams(
      transactionDate: today,
      expenseAccountId: food.id,
      assetAccountId: cash,
      amountCents: 3500,
      description: _lunch,
    ));
    await ds.recordExpense(RecordExpenseParams(
      transactionDate: today,
      expenseAccountId: transport.id,
      assetAccountId: cash,
      amountCents: 600,
      description: _metro,
    ));
  });

  tearDownAll(() async {
    // 系统剪贴板用完还回去(只还文字)。
    final before = clipboardBefore?.text;
    if (before != null) {
      await Clipboard.setData(ClipboardData(text: before));
    }
    await deleteTestDb();
  });

  // 窗口放大到 1440×1100(link_support.pumpAppInTallWindow 的注释):两条
  // 路径都按行找。
  Future<void> pumpApp(WidgetTester t) => pumpAppInTallWindow(t);

  /// 交易记录页里描述为 [rowText] 的那一行。只在页面里找:仪表盘的「近期
  /// 交易」面板里也有同样的描述文字,不限定范围会认错页面。
  Finder rowInList(String rowText) => find.descendant(
      of: find.byType(TransactionsPage), matching: find.text(rowText));

  /// 进交易记录页并等到 [rowText] 那一行出现(ui_copy_tz_test 同款:侧栏
  /// 点按偶尔落空、列表加载是真实异步,行没出现就重试)。先导航再看行。
  Future<void> openTxnListUntil(WidgetTester t, String rowText) async {
    final row = rowInList(rowText);
    for (var attempt = 0; attempt < 3 && row.evaluate().isEmpty; attempt++) {
      await goPage(t, '交易记录');
      for (var i = 0; i < 5 && row.evaluate().isEmpty; i++) {
        await t.pumpAndSettle(const Duration(seconds: 1));
      }
    }
    expect(row, findsWidgets, reason: '$rowText 入列');
  }

  /// 把 [rowText] 那一行滚进视口,交出它描述文字的范围。
  Future<Rect> rowTextRect(WidgetTester t, String rowText) async {
    await openTxnListUntil(t, rowText);
    final text = rowInList(rowText).first;
    await t.ensureVisible(text);
    await t.pumpAndSettle(const Duration(seconds: 2));
    return t.getRect(text);
  }

  /// 用鼠标把一段文字从头拖到尾,整段选中。
  Future<void> dragSelectWhole(WidgetTester t, Rect r) async {
    final gesture = await t.startGesture(Offset(r.left + 1, r.center.dy),
        kind: PointerDeviceKind.mouse);
    await t.pump(const Duration(milliseconds: 100));
    await gesture.moveTo(Offset(r.right - 1, r.center.dy));
    await t.pump(const Duration(milliseconds: 100));
    await gesture.up();
    await t.pump(const Duration(milliseconds: 300));
  }

  /// 在 [at] 快速右键(按下就抬起)。
  Future<void> rightClick(WidgetTester t, Offset at) async {
    final gesture = await t.startGesture(at,
        kind: PointerDeviceKind.mouse, buttons: kSecondaryButton);
    await gesture.up();
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    await t.pumpAndSettle(const Duration(seconds: 2));
  }

  testWidgets('路径①:拖选 → 在选中的字上右键 → 复制 → 粘贴到搜索框 → 只剩匹配的行',
      (t) async {
    await pumpApp(t);
    final lunchText = await rowTextRect(t, _lunch);
    await dragSelectWhole(t, lunchText);

    // 在选中的字上右键:选区菜单,不是行菜单。
    await rightClick(t, lunchText.center);
    final selectAllItem = find.textContaining(RegExp(r'^全选(已加载的 \d+ 笔)?$'));
    expect(selectAllItem, findsOneWidget, reason: '选中的字上右键:选区菜单');
    expect(find.text('复制交易'), findsNothing, reason: '不是行菜单');

    await t.tap(find.text('复制'));
    await t.pumpAndSettle(const Duration(seconds: 2));
    expect((await Clipboard.getData('text/plain'))?.text, _lunch,
        reason: '「复制」把选中的文字写进剪贴板');

    // 粘贴到筛选条的搜索框(顶栏另有全局搜索框,按筛选条专属的提示文字找)。
    final search = find
        .ancestor(of: find.text('搜索描述…'), matching: find.byType(TextField));
    expect(search, findsOneWidget, reason: 'sanity:筛选条搜索框唯一可寻');
    await t.tap(search);
    await t.pump(const Duration(milliseconds: 500));
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyDownEvent(LogicalKeyboardKey.keyV);
    await t.sendKeyUpEvent(LogicalKeyboardKey.keyV);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pump(const Duration(milliseconds: 500));
    final controller = t
        .widget<EditableText>(
            find.descendant(of: search, matching: find.byType(EditableText)))
        .controller;
    expect(controller.text, _lunch, reason: 'Ctrl+V 粘贴的是刚复制的那段');

    // 回车提交(F7 FR-2):只剩描述匹配的那一行。
    await t.testTextInput.receiveAction(TextInputAction.search);
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle(const Duration(seconds: 3));
    expect(rowInList(_lunch), findsWidgets, reason: '匹配的行还在');
    expect(rowInList(_metro), findsNothing, reason: '不匹配的行筛掉');
  });

  testWidgets('路径②:行上右键 → 「复制交易」→ 预填的记一笔表单 → 保存后多一笔',
      (t) async {
    Future<List<String>> metroIds() async =>
        (await (db.select(db.transactions)
                  ..where((x) => x.description.equals(_metro)))
                .get())
            .map((r) => r.id)
            .toList();
    final before = await metroIds();
    expect(before, hasLength(1), reason: 'sanity:夹具只有一笔');

    await pumpApp(t);
    await rightClick(t, (await rowTextRect(t, _metro)).center);

    // 没有选中文字:行菜单四项。
    for (final label in ['编辑', '复制交易', '复制备注', '删除']) {
      expect(find.text(label), findsWidgets, reason: '行菜单有「$label」');
    }
    expect(find.textContaining(RegExp(r'^全选(已加载的 \d+ 笔)?$')), findsNothing,
        reason: '不是选区菜单');

    await t.tap(find.text('复制交易'));
    await t.pumpAndSettle(const Duration(seconds: 3));

    // 打开的是记一笔表单,描述照那一笔预填(列表还压在下面,按输入框的文字找)。
    final description = find.byWidgetPredicate(
        (w) => w is EditableText && w.controller.text == _metro);
    expect(description, findsOneWidget, reason: '表单预填了源交易的描述');

    await t.tap(find.text('保存').first);
    await t.pumpAndSettle(const Duration(seconds: 3));

    expect(description, findsNothing, reason: '保存后表单关闭');
    final after = await metroIds();
    expect(after, hasLength(2), reason: '库里多一笔');
    expect(after, containsAll(before), reason: '原来那笔不变');
    // 表单 pop 之后列表回拉(didPopNext):这一行出现两次。
    expect(rowInList(_metro), findsNWidgets(2));
  });
}
