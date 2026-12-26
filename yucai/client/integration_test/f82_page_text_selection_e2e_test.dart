/// F82 真壳走查(规格 NFR-1 的场景):三类页面上各做一遍「拖选 → 右键 →
/// 复制 → 粘贴」,每一步都成功,全程只出现一个菜单(规格 FR-1、FR-3、FR-7)。
///
///   ① 交易记录页(行上有行菜单的列表页):拖选行里的描述 → 在选中的字上
///      右键 → 只出选区菜单「复制 / 全选」→ 点「复制」→ 粘贴进筛选条的搜索框;
///   ② 分类管理页(带拖拽手柄、没有行菜单的页面):拖选分类名 → 右键 → 复制
///      → 粘贴进编辑面板里的分类名称框核对;
///   ③ 交易详情页(详情页):拖选描述 → 右键 → 复制 → 读系统剪贴板核对;最后
///      回到交易记录页,把这一段贴进搜索框再核一次。
///
/// 真壳里应用在前台,选区组件一失去焦点就清选区。菜单开着的时候点「复制」
/// 还能把选中的文字写进剪贴板,说明选区菜单没有抢焦点(台账任务 5 的裁定)。
/// 开始之前先把剪贴板换成一行记号:复制没写进去与写进去分得开。
///
/// 真壳与安装版共用安全存储:启动应用之前先读绑定标记与登录令牌,这台机器是
/// 绑定态就拒绝执行——绑定态下测试库里的种子会被同步到远端。
///
/// 剪贴板是真的系统剪贴板:用例跑完把原来的文字内容还回去。截图存到仓库外
/// 的目录,由 --dart-define=YUCAI_E2E_SHOTS_DIR 指定;没给就不存。
/// Windows 桌面注意:请单独运行本文件(多集成文件同跑有设备启动竞争)。
/// 运行:`flutter test integration_test/f82_page_text_selection_e2e_test.dart -d windows --dart-define=YUCAI_DB_FILE=yucai_test.db --dart-define=YUCAI_E2E_SHOTS_DIR=<仓库外的目录>`
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart' show EditableText, PopupMenuItem, TextField;
import 'package:flutter/rendering.dart' show OffsetLayer, RenderView;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:yucai_client/account/data/account_local_ds.dart';
import 'package:yucai_client/account/domain/repositories/account_repository.dart';
import 'package:yucai_client/account/domain/value_objects.dart';
import 'package:yucai_client/auth/data/token_storage.dart';
import 'package:yucai_client/core/di/injection.dart';
import 'package:yucai_client/core/localdb/app_database.dart';
import 'package:yucai_client/core/session_mode/bound_marker.dart';
import 'package:yucai_client/transaction/data/balance_updater.dart';
import 'package:yucai_client/transaction/data/transaction_local_ds.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_repository.dart';
import 'package:yucai_client/transaction/presentation/pages/category_management_page.dart'
    show CategoryManagementPage;
import 'package:yucai_client/transaction/presentation/pages/transaction_detail_page.dart'
    show TransactionDetailPage;
import 'package:yucai_client/transaction/presentation/pages/transactions_page.dart'
    show TransactionsPage;

import 'link_support.dart';

const _lunch = '全选走查午饭';
const _lunchCategory = '全选走查餐饮';
const _wallet = '全选走查钱包';

/// 开始之前先写进剪贴板的记号:选区菜单里的「复制」点了之后剪贴板必须变。
const _marker = 'F82 e2e marker';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  ClipboardData? clipboardBefore;

  setUpAll(() async {
    // 真壳与安装版共用安全存储:这台机器若是绑定过的,测试库里的种子会被同步到
    // 远端。启动应用之前先读绑定标记与登录令牌(只读),是绑定态就拒绝执行。
    expect(await BoundMarker().isBound(), isFalse,
        reason: 'refusing:这台机器是绑定态,真壳用例会把测试库同步到远端');
    expect(await TokenStorage().readTokens(), isNull,
        reason: 'refusing:这台机器存着登录令牌');
    await resetTestDb();
    clipboardBefore = await Clipboard.getData('text/plain');
    final cash = await fundsAccount(_wallet, 100000);
    final accounts = AccountLocalDataSource(getIt<AppDatabase>());
    final food = await accounts.create(const CreateAccountParams(
      name: _lunchCategory,
      accountType: AccountType.expense,
      category: AccountCategory.otherAsset,
      currencyCode: 'CNY',
      initialBalanceCents: 0,
      ownership: Ownership.personal,
    ));
    final ds = TransactionLocalDataSource(
        getIt<AppDatabase>(), BalanceLocalUpdater(getIt<AppDatabase>()));
    // 记在今天:页面缺省范围是本月(F81 FR-11),一进页这一笔就在列。
    final now = DateTime.now();
    await ds.recordExpense(RecordExpenseParams(
      transactionDate: DateTime(now.year, now.month, now.day),
      expenseAccountId: food.id,
      assetAccountId: cash,
      amountCents: 3500,
      description: _lunch,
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

  Future<String?> clipboardText() async =>
      (await Clipboard.getData('text/plain'))?.text;

  /// 把一段文字从头拖到尾,整段选中(ui_txn_row_menu_test 同款)。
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

  /// 筛选条的搜索框(顶栏另有全局搜索框,按筛选条专属的提示文字找)。
  Finder searchField() => find
      .ancestor(of: find.text('搜索描述…'), matching: find.byType(TextField));

  /// 按一次 Ctrl+[key],等界面稳定。
  Future<void> pressCtrl(WidgetTester t, LogicalKeyboardKey key) async {
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyDownEvent(key);
    await t.sendKeyUpEvent(key);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pump(const Duration(milliseconds: 500));
  }

  /// 点进一个输入框 [field],先全选再按 Ctrl+V,交出粘贴之后框里的文字。
  Future<String> pasteInto(WidgetTester t, Finder field) async {
    expect(field, findsOneWidget, reason: 'sanity:目标输入框唯一可寻');
    await t.tap(field);
    await t.pump(const Duration(milliseconds: 500));
    await pressCtrl(t, LogicalKeyboardKey.keyA);
    await pressCtrl(t, LogicalKeyboardKey.keyV);
    return t
        .widget<EditableText>(
            find.descendant(of: field, matching: find.byType(EditableText)))
        .controller
        .text;
  }

  /// 在搜索框里按 Ctrl+V,交出粘贴之后的文字。
  Future<String> pasteIntoSearch(WidgetTester t) =>
      pasteInto(t, searchField());

  /// 交易记录页里描述为 [rowText] 的那一行。只在页面里找:仪表盘的「近期
  /// 交易」面板里也有同样的描述文字,不限定范围会认错页面。
  Finder rowInList(String rowText) => find.descendant(
      of: find.byType(TransactionsPage), matching: find.text(rowText));

  /// 进交易记录页并等到 [rowText] 那一行出现(ui_txn_row_menu_test 同款:
  /// 侧栏点按偶尔落空、列表加载是真实异步,行没出现就重试)。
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

  /// 右键之后页面上只有一个菜单:选区菜单的两项,没有行菜单。点在选中的
  /// 文字上,弹的是「复制 / 全选」;行菜单的几项一项都不在。按标签找,读起来
  /// 更明白(行菜单与选区菜单是同一种菜单项)。详情页自己就有叫「编辑」「复制
  /// 交易」的按钮,那一页只在菜单项里找([pageHasActionLabels])。
  void expectOnlySelectionMenu({bool pageHasActionLabels = false}) {
    expect(find.byType(PopupMenuItem<String>), findsNWidgets(2),
        reason: '页面上只有一个菜单,两项');
    expect(find.widgetWithText(PopupMenuItem<String>, '复制'), findsOneWidget,
        reason: '选区菜单里有「复制」');
    expect(
        find.descendant(
            of: find.byType(PopupMenuItem<String>),
            matching: find.textContaining(RegExp(r'^全选(已加载的 \d+ [笔条])?$'))),
        findsOneWidget,
        reason: '选区菜单的另一项是「全选」(列表页上是「全选已加载的 N 笔」)');
    for (final label in ['编辑', '复制交易', '复制备注', '删除']) {
      final Finder menuItem = find.widgetWithText(PopupMenuItem<String>, label);
      expect(pageHasActionLabels ? menuItem : find.text(label), findsNothing,
          reason: '没有行菜单(「$label」不在)');
    }
  }

  /// 把当前这一帧存成 PNG(目录由 YUCAI_E2E_SHOTS_DIR 指定;没给就不存)。
  Future<void> saveShot(WidgetTester t, String name) async {
    const String dir = String.fromEnvironment('YUCAI_E2E_SHOTS_DIR');
    if (dir.isEmpty) return;
    await t.runAsync(() async {
      final RenderView view = t.binding.renderViews.first;
      final ui.Image image =
          await (view.debugLayer! as OffsetLayer).toImage(view.paintBounds);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      final file = File('$dir/$name.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes!.buffer.asUint8List(), flush: true);
    });
  }

  /// 一条走查共用的后半截:右键 → 只出选区菜单 → 截图 → 点「复制」→ 菜单关掉
  /// → 剪贴板里是 [copied](之前是记号)。
  Future<void> rightClickCopyAndExpect(
      WidgetTester t, Offset at, String copied, String shot,
      {bool pageHasActionLabels = false}) async {
    await rightClick(t, at);
    expectOnlySelectionMenu(pageHasActionLabels: pageHasActionLabels);
    await saveShot(t, shot);
    await t.tap(find.widgetWithText(PopupMenuItem<String>, '复制'));
    await t.pumpAndSettle(const Duration(seconds: 2));
    expect(find.byType(PopupMenuItem<String>), findsNothing,
        reason: '点完菜单关掉,页面上没有菜单了');
    expect(await clipboardText(), copied,
        reason: '「复制」把选中的文字写进剪贴板(之前是记号)');
  }

  testWidgets('① 交易记录页:拖选 → 在选中的字上右键 → 复制 → 粘贴进搜索框',
      (t) async {
    await Clipboard.setData(const ClipboardData(text: _marker));
    await pumpAppInTallWindow(t);
    final lunchText = await rowTextRect(t, _lunch);
    await dragSelectWhole(t, lunchText);

    await rightClickCopyAndExpect(t, lunchText.center, _lunch, 'txn_list');
    expect(await pasteIntoSearch(t), _lunch, reason: 'Ctrl+V 粘贴的是刚复制的那段');
  });

  testWidgets('② 分类管理页:拖选分类名 → 右键 → 复制 → 粘贴进分类名称框核对',
      (t) async {
    await Clipboard.setData(const ClipboardData(text: _marker));
    await pumpAppInTallWindow(t);
    await goPage(t, '分类管理');
    final page = find.byType(CategoryManagementPage);
    expect(page, findsOneWidget, reason: '进了分类管理页');
    final name =
        find.descendant(of: page, matching: find.text(_lunchCategory)).first;
    expect(name.hitTestable(), findsWidgets, reason: '夹具的分类在列表里');

    final Rect r = t.getRect(name);
    await dragSelectWhole(t, r);
    await rightClickCopyAndExpect(t, r.center, _lunchCategory, 'category');
    expect(searchField(), findsNothing, reason: 'sanity:这一页没有筛选条的搜索框');

    // 粘贴:桌面端常驻的编辑面板里有分类名称框(这一页上唯一的输入框)。
    final nameField =
        find.descendant(of: page, matching: find.byType(TextField));
    expect(await pasteInto(t, nameField), _lunchCategory,
        reason: 'Ctrl+V 粘贴的是刚复制的那一段');
  });

  testWidgets('③ 交易详情页:拖选描述 → 右键 → 复制 → 回交易记录页粘贴核对',
      (t) async {
    await Clipboard.setData(const ClipboardData(text: _marker));
    await pumpAppInTallWindow(t);
    await openTxnListUntil(t, _lunch);
    // 点行上的文字仍然进详情(FR-12)。
    await t.tap(rowInList(_lunch));
    await t.pumpAndSettle(const Duration(seconds: 2));
    final page = find.byType(TransactionDetailPage);
    expect(page, findsOneWidget, reason: '点了行,进了交易详情');
    final desc = find.descendant(of: page, matching: find.text(_lunch)).first;
    expect(desc.hitTestable(), findsWidgets, reason: '描述在详情页上看得见');

    final Rect r = t.getRect(desc);
    await dragSelectWhole(t, r);
    // 这一行文字的框撑满内容区的宽度,字只在左端:右键落在第一个字上,不是框的正中。
    await rightClickCopyAndExpect(
        t, Offset(r.left + 12, r.center.dy), _lunch, 'txn_detail',
        pageHasActionLabels: true);
    expect(searchField(), findsNothing, reason: 'sanity:这一页没有筛选条的搜索框');

    // 回到交易记录页,把详情页复制的那一段贴进搜索框。
    await goPage(t, '交易记录');
    await openTxnListUntil(t, _lunch);
    expect(await pasteIntoSearch(t), _lunch, reason: 'Ctrl+V 粘贴的是详情页复制的那段');
  });
}
