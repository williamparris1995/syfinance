// TDD three-size widget test for CategoryManagementPage (OD-aligned).
//
// Asserts御财 responsive breakpoints drive three distinct edit surfaces:
//   - 390   → mobile  → edit form opens as a bottom sheet
//   - 1024  → tablet  → edit form opens as an end-drawer
//   - 1440  → desktop → left list + right edit panel always visible
//
// Plus (OD alignment):
//   - type tabs (支出分类 / 收入分类) switch the loaded type
//   - the category list shows emoji + name + 系统标记 for preset categories
//   - the editor delete affordance is disabled for system (preset) categories
//   - the 新建分类 entry exists and opens the edit surface
//   - icon grid + color palette selectors (click-to-pick)
//   - picking icon + color then save dispatches values via CreateAccountParams
//
// The bloc is wired via BlocProvider with mocked use-cases; no DI / no gRPC.
import 'package:dartz/dartz.dart' as dartz;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:mocktail/mocktail.dart';

import 'package:yucai_client/account/domain/entities/account_entity.dart';
import 'package:yucai_client/account/domain/repositories/account_repository.dart';
import 'package:yucai_client/account/domain/usecases/create_account_usecase.dart';
import 'package:yucai_client/account/domain/usecases/delete_account_usecase.dart';
import 'package:yucai_client/account/domain/usecases/list_accounts_usecase.dart';
import 'package:yucai_client/account/domain/usecases/update_account_usecase.dart';
import 'package:yucai_client/account/domain/value_objects.dart';
import 'package:yucai_client/transaction/presentation/bloc/category_bloc.dart';
import 'package:yucai_client/transaction/presentation/pages/category_management_page.dart';

import '../../../core/selection/selection_test_support.dart';

class _MockList extends Mock implements ListAccountsUseCase {}
class _MockCreate extends Mock implements CreateAccountUseCase {}
class _MockDelete extends Mock implements DeleteAccountUseCase {}
class _MockUpdate extends Mock implements UpdateAccountUseCase {}

Account _cat(String id, String name, AccountType type) => Account(
      id: id,
      name: name,
      accountType: type,
      category: AccountCategory.savings,
      currencyCode: 'CNY',
      initialBalanceCents: 0,
      currentBalanceCents: 0,
      ownership: Ownership.personal,
      status: AccountStatus.active,
    );

const _expenseAccounts = <Account>[
  Account(
    id: 'e1', name: '餐饮', accountType: AccountType.expense,
    category: AccountCategory.savings, currencyCode: 'CNY',
    initialBalanceCents: 0, currentBalanceCents: 0,
    ownership: Ownership.personal, status: AccountStatus.active,
  ),
  Account(
    id: 'e2', name: '自定义', accountType: AccountType.expense,
    category: AccountCategory.savings, currencyCode: 'CNY',
    initialBalanceCents: 0, currentBalanceCents: 0,
    ownership: Ownership.personal, status: AccountStatus.active,
  ),
];

Widget _harness(Widget child, Size size) {
  return MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(size: size),
      child: Scaffold(body: child),
    ),
  );
}

void main() {
  late _MockList listUc;
  late _MockCreate createUc;
  late _MockDelete deleteUc;
  late _MockUpdate updateUc;

  setUp(() {
    listUc = _MockList();
    createUc = _MockCreate();
    deleteUc = _MockDelete();
    updateUc = _MockUpdate();
    registerFallbackValue(CreateAccountParams(
      name: 'x',
      accountType: AccountType.expense,
      category: AccountCategory.savings,
      currencyCode: 'CNY',
      initialBalanceCents: 0,
      ownership: Ownership.personal,
    ));
    registerFallbackValue(const UpdateAccountParams(id: 'e2', version: 1));
    when(() => listUc.call())
        .thenAnswer((_) async => dartz.Right(List.of(_expenseAccounts)));
    when(() => createUc.call(any()))
        .thenAnswer((_) async => dartz.Right(_expenseAccounts.first));
    when(() => updateUc.call(any()))
        .thenAnswer((_) async => dartz.Right(_expenseAccounts.first));
    when(() => deleteUc.call(any()))
        .thenAnswer((_) async => const dartz.Right(null));
  });

  Future<void> pumpPage(WidgetTester tester, Size size) async {
    await tester.pumpWidget(_harness(
      BlocProvider<CategoryBloc>(
        create: (_) => CategoryBloc(listUc, createUc, deleteUc, updateUc),
        child: const CategoryManagementPage(),
      ),
      size,
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('desktop: list + edit panel both visible, 新建分类 present',
      (tester) async {
    await pumpPage(tester, const Size(1440, 900));
    expect(find.text('餐饮'), findsOneWidget);
    expect(find.text('支出分类'), findsWidgets);
    // 新建分类 button in custom topbar.
    expect(find.byKey(CategoryManagementPage.newCategoryKey), findsOneWidget);
    // 系统标记出现在 preset 分类行。
    expect(find.text('系统'), findsOneWidget);
    // 右侧编辑面板在 desktop 常驻。
    expect(find.byKey(CategoryManagementPage.editPanelKey), findsOneWidget);
  });

  // F59 FR-6:专属 topbar 的 crumb 部分退役 —— 全局顶栏已显「交易 › 分类管理」;
  // 页面头(h1/导入模板/新建分类)保留为内容头;mobile 紧凑态同步退役。
  testWidgets('F59 FR-6: 页头 crumb 退役,内容头保留(desktop + mobile 紧凑态)',
      (tester) async {
    await pumpPage(tester, const Size(1440, 900));
    // 页面内不再渲染专属 crumb('交易' 仅存在于被退役的 crumb 行)。
    expect(find.text('交易'), findsNothing,
        reason: 'crumb 退役,面包屑由全局顶栏承载');
    // 内容头保留:h1 + 导入模板 + 新建分类。
    expect(find.text('分类管理'), findsOneWidget);
    // F63 FR-7:导入模板入口隐藏(未上线不露,死按钮退役)。
    expect(find.text('导入模板'), findsNothing);
    expect(find.byKey(CategoryManagementPage.newCategoryKey), findsOneWidget);

    // mobile 紧凑态:crumb 同步退役,紧凑按钮文案「新建」仍在。
    await pumpPage(tester, const Size(390, 844));
    expect(find.text('交易'), findsNothing, reason: 'mobile 紧凑态同步退役 crumb');
    expect(find.byKey(CategoryManagementPage.newCategoryKey), findsOneWidget);
    expect(find.text('新建'), findsOneWidget);
  });

  testWidgets('tablet: edit panel opens in end-drawer on 新建分类',
      (tester) async {
    await pumpPage(tester, const Size(1024, 768));
    expect(find.text('餐饮'), findsOneWidget);
    await tester.tap(find.byKey(CategoryManagementPage.newCategoryKey));
    await tester.pumpAndSettle();
    // 抽屉内的编辑表单。
    expect(find.byKey(CategoryManagementPage.editPanelKey), findsOneWidget);
  });

  testWidgets('mobile: edit panel opens as bottom sheet on 新建分类',
      (tester) async {
    await pumpPage(tester, const Size(390, 844));
    expect(find.text('餐饮'), findsOneWidget);
    await tester.tap(find.byKey(CategoryManagementPage.newCategoryKey));
    await tester.pumpAndSettle();
    expect(find.byKey(CategoryManagementPage.editPanelKey), findsOneWidget);
  });

  testWidgets('system category editor disables delete', (tester) async {
    await pumpPage(tester, const Size(1440, 900));
    // 餐饮(e1) is preset → system. Tap its row to open the editor.
    await tester.tap(find.byKey(CategoryManagementPage.rowKey('e1')));
    await tester.pumpAndSettle();
    // Delete button exists; tapping it must NOT call the delete use-case
    // (disabled for system presets).
    expect(find.byKey(CategoryManagementPage.editorDeleteKey), findsOneWidget);
    await tester.tap(find.byKey(CategoryManagementPage.editorDeleteKey),
        warnIfMissed: false);
    await tester.pump();
    verifyNever(() => deleteUc.call('e1'));
  });

  testWidgets('type tab switches to income and reloads', (tester) async {
    when(() => listUc.call()).thenAnswer((_) async => dartz.Right(<Account>[
          ..._expenseAccounts,
          _cat('i1', '工资', AccountType.income),
        ]));
    await pumpPage(tester, const Size(1440, 900));
    // Initial load is expense.
    verify(() => listUc.call()).called(greaterThanOrEqualTo(1));
    expect(find.text('餐饮'), findsOneWidget);

    // Tap 收入分类 tab (first occurrence = the tab, not the seg-readonly).
    await tester.tap(find.text('收入分类').first);
    await tester.pumpAndSettle();
    expect(find.text('工资'), findsOneWidget);
    expect(find.text('餐饮'), findsNothing);
  });

  testWidgets('edit panel shows icon grid and color palette selectors '
      '(click-to-pick, not manual text input)', (tester) async {
    await pumpPage(tester, const Size(1440, 900));
    // Icon picker: preset emoji chips present and clickable.
    expect(find.byKey(const ValueKey('icon_pick_🥢')), findsOneWidget);
    expect(find.byKey(const ValueKey('icon_pick_🚌')), findsOneWidget);
    // Color picker: preset swatches present and clickable.
    expect(find.byKey(const ValueKey('color_pick_#B08D57')), findsOneWidget);
    expect(find.byKey(const ValueKey('color_pick_#4A7FC4')), findsOneWidget);
    // No manual icon/color TextFields (the old TextEditingController inputs).
    expect(find.text('图标（名称）'), findsNothing);
    expect(find.text('颜色（hex）'), findsNothing);
    // Parent dropdown exists with the default top-level option.
    expect(find.text('父分类'), findsWidgets);
    expect(find.text('无（顶级分类）'), findsOneWidget);
  });

  testWidgets('clicking an icon + color then save dispatches the picked '
      'values through CreateAccountParams', (tester) async {
    await pumpPage(tester, const Size(1440, 900));
    // Enter a name (the first TextField in the panel = 分类名称).
    await tester.enterText(find.byType(TextField).first, '测试分类');
    // Pick an icon chip and a color swatch (ensureVisible first — the editor
    // body scrolls and the pickers may be below the fold).
    await tester.ensureVisible(find.byKey(const ValueKey('icon_pick_🚌')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('icon_pick_🚌')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const ValueKey('color_pick_#4A7FC4')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('color_pick_#4A7FC4')));
    await tester.pump();
    // Save (desktop default panel is in 新建 mode → create).
    await tester.ensureVisible(find.byKey(CategoryManagementPage.saveKey));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(CategoryManagementPage.saveKey),
        warnIfMissed: false);
    await tester.pumpAndSettle();

    final captured = verify(() => createUc.call(captureAny())).captured.single
        as CreateAccountParams;
    expect(captured.icon, '🚌');
    expect(captured.color, '#4A7FC4');
    // Default parent is '' (顶级分类) → empty parentId.
    expect(captured.parentId, '');
  });

  // Bug 2: tabs count for the non-selected type must reflect the real total
  // (not 0). Loads 2 expense + 1 income; with expense selected, the income
  // tab still shows count 1.
  testWidgets('tabs show real count for the non-selected type (Bug 2)',
      (tester) async {
    when(() => listUc.call()).thenAnswer((_) async => dartz.Right(<Account>[
          ..._expenseAccounts,
          _cat('i1', '工资', AccountType.income),
        ]));
    await pumpPage(tester, const Size(1440, 900));
    // Expense tab count = 2.
    final expenseTab = find.ancestor(
      of: find.text('支出分类').first,
      matching: find.byType(GestureDetector),
    ).first;
    expect(find.descendant(of: expenseTab, matching: find.text('2')),
        findsOneWidget);
    // Income tab count = 1 (non-selected, but real — not 0).
    final incomeTab = find.ancestor(
      of: find.text('收入分类').first,
      matching: find.byType(GestureDetector),
    ).first;
    expect(find.descendant(of: incomeTab, matching: find.text('1')),
        findsOneWidget);
  });

  // Bug 1: editing a category must carry parentId through to UpdateAccountParams
  // (proto UpdateAccountRequest.parent_id now exists). We edit a sub-category
  // (already has a parent) and save without touching the dropdown — the editor
  // hydrates _parentId from the item and dispatches it. Changing the parent via
  // the dropdown is covered by the bloc test (SaveCategoryRequested.parentId).
  testWidgets('editing a sub-category dispatches parentId via UpdateAccountParams '
      '(Bug 1)', (tester) async {
    final e3WithParent = Account(
      id: 'e3', name: '外卖', accountType: AccountType.expense,
      category: AccountCategory.savings, currencyCode: 'CNY',
      initialBalanceCents: 0, currentBalanceCents: 0,
      ownership: Ownership.personal, status: AccountStatus.active,
      parentId: 'e1',
    );
    when(() => listUc.call()).thenAnswer(
        (_) async => dartz.Right(<Account>[..._expenseAccounts, e3WithParent]));
    await pumpPage(tester, const Size(1440, 900));
    // Open editor for e3 (外卖, a sub-category of e1 餐饮).
    await tester.tap(find.byKey(CategoryManagementPage.rowKey('e3')));
    await tester.pumpAndSettle();
    // Save without changing anything — parentId should be preserved.
    await tester.ensureVisible(find.byKey(CategoryManagementPage.saveKey));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(CategoryManagementPage.saveKey),
        warnIfMissed: false);
    await tester.pumpAndSettle();

    final captured = verify(() => updateUc.call(captureAny())).captured.single
        as UpdateAccountParams;
    expect(captured.id, 'e3');
    expect(captured.parentId, 'e1');
  });

  // ───────────────────── F82: 全页面文字选中与复制 ─────────────────────

  testWidgets('F82 页身能拖选并复制(FR-1)', (tester) async {
    await pumpPage(tester, const Size(1440, 900));
    await expectPageBodySelectable(tester, '餐饮');
  });
  // 系统预置提示是富文本(前半句加粗)。裸 RichText 不会把自己登记进选区,这一段就
  // 选不中;用 Text.rich 之后拖得出选区、复制得到(FR-1)。
  testWidgets('F82 编辑面板里的系统预置提示能拖选并复制(FR-1)', (tester) async {
    // 页面按名字判「系统预置」:共用夹具里的「餐饮」(e1)就是。编辑面板在窗口右边,
    // 缺省的测试窗口(800 宽)够不着:把真实窗口也放大到页面布局的尺寸。
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await pumpPage(tester, const Size(1440, 900));
    // 点它的行,编辑面板里出现系统预置提示。
    await tester.tap(find.byKey(CategoryManagementPage.rowKey('e1')));
    await tester.pumpAndSettle();
    const String note = '系统预置分类 · 可修改图标与颜色，但不可删除。删除按钮已禁用。';
    // 提示排在编辑面板滚动区的最底下、首屏之外:先找到它(连不在台上的一起找),再滚进屏里。
    // 改之前它是一个 RichText,改之后是 Text(里面包着一个 RichText):取树上的第一个。
    final Finder noteOffstage =
        find.text(note, findRichText: true, skipOffstage: false).first;
    expect(noteOffstage, findsOneWidget, reason: '夹具前提:编辑面板里有系统预置提示');
    await tester.ensureVisible(noteOffstage);
    await tester.pumpAndSettle();
    final Finder noteText = find.text(note, findRichText: true).first;
    expect(noteText, findsOneWidget, reason: '夹具前提:系统预置提示滚进了屏里');

    installClipboardMock(tester);
    resumeLifecycle(tester);
    await markClipboard();
    final Rect box = tester.getRect(noteText);
    await dragSelectPoints(tester, Offset(box.left + 1, box.top + 2),
        Offset(box.right - 1, box.bottom - 2));
    await pressCtrlC(tester);
    expect(lastCopied, note,
        reason: '系统预置提示是页身上的文字:拖得出选区、复制得到');
  });

  // 守护用例:页身能选字之后,拖动手柄仍然是排序,不产生选区。
  // 拿「往上挪一位」来验:往下挪的排序另有缺陷(两次换算下标,见台账任务 11 的
  // 发现),不在这里钉。
  testWidgets('F82 拖动手柄:仍然是排序,页面上没有选区(FR-13)', (tester) async {
    await pumpPage(tester, const Size(1440, 900));
    final Finder handle = find.descendant(
        of: find.byKey(CategoryManagementPage.rowKey('e2')),
        matching: find.byIcon(LucideIcons.gripVertical));
    final Offset from = tester.getCenter(handle);
    final Rect first =
        tester.getRect(find.byKey(CategoryManagementPage.rowKey('e1')));
    // 拖到第一行的上部:拖动的条目要越过第一条的中线,才算挪到它上面。
    final Offset to = Offset(from.dx, first.top + 6);
    final TestGesture drag =
        await tester.startGesture(from, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 100));
    for (int i = 1; i <= 10; i++) {
      await drag.moveTo(Offset.lerp(from, to, i / 10)!);
      await tester.pump(const Duration(milliseconds: 30));
    }
    await tester.pump(const Duration(milliseconds: 200));
    await drag.up();
    await tester.pumpAndSettle();

    expect(
        tester.getTopLeft(find.byKey(CategoryManagementPage.rowKey('e1'))).dy,
        greaterThan(tester
            .getTopLeft(find.byKey(CategoryManagementPage.rowKey('e2')))
            .dy),
        reason: '拖动手柄:第二行挪到了第一行上面');
    expect(pageControllerOf(tester).hasSelection, isFalse,
        reason: '拖动手柄不产生选区');
  });

  testWidgets('F82 全选不选到编辑面板里的输入框和下拉(FR-18)', (tester) async {
    await pumpPage(tester, const Size(1440, 900));
    expect(find.textContaining('顶级分类'), findsOneWidget,
        reason: '夹具前提:父分类下拉显示着当前选项');
    expect(find.textContaining('输入分类名称'), findsOneWidget,
        reason: '夹具前提:名称输入框显示着占位提示');
    installClipboardMock(tester);
    resumeLifecycle(tester);
    await selectAllAndCopy(tester);

    expect(lastCopied, isNotNull);
    expect(lastCopied, isNot(contains('顶级分类')),
        reason: '下拉里显示的当前选项不进选区');
    expect(lastCopied, isNot(contains('输入分类名称')),
        reason: '名称输入框的占位提示不进选区');
  });

  testWidgets('F82 全选:列表里已经取回的分类都进选区(FR-10)', (tester) async {
    final many = <Account>[
      for (var i = 0; i < 30; i++) _cat('c$i', '分类$i', AccountType.expense),
    ];
    when(() => listUc.call()).thenAnswer((_) async => dartz.Right(many));
    await pumpPage(tester, const Size(1440, 900));
    expect(find.text('分类29'), findsNothing, reason: '夹具前提:最后一行还没建出来');

    installClipboardMock(tester);
    resumeLifecycle(tester);
    await selectAllAndCopy(tester);

    final List<String> rows = (lastCopied ?? '')
        .split('\n')
        .where((String l) => RegExp(r'^分类\d+ ').hasMatch(l))
        .toList();
    expect(rows, hasLength(30));
    expect(rows.first, startsWith('分类0 '));
    expect(rows.last, startsWith('分类29 '));
  });

  testWidgets('F82 手机宽度:分类卡各占一行,全选都选到', (tester) async {
    final many = <Account>[
      for (var i = 0; i < 30; i++) _cat('c$i', '分类$i', AccountType.expense),
    ];
    when(() => listUc.call()).thenAnswer((_) async => dartz.Right(many));
    await pumpPage(tester, const Size(390, 844));
    expect(find.text('分类29'), findsNothing, reason: '夹具前提:最后一张卡还没建出来');

    installClipboardMock(tester);
    resumeLifecycle(tester);
    await selectAllAndCopy(tester);

    final List<String> rows = (lastCopied ?? '')
        .split('\n')
        .where((String l) => RegExp(r'^分类\d+ ').hasMatch(l))
        .toList();
    expect(rows, hasLength(30));
    expect(rows.last, startsWith('分类29 '));
  });

  // 列表项上的表情图标是真文字,按装饰排除(FR-6 的第二个场景):拖过它不出选区,
  // 全选也带不走。夹具给它一个选择器里没有的表情,页面上只此一处。
  testWidgets('F82 分类项上的表情图标拖不出选区,全选也不进复制(FR-6)', (tester) async {
    when(() => listUc.call()).thenAnswer((_) async => const dartz.Right(<Account>[
          ..._expenseAccounts,
          Account(
            id: 'e9', name: '面食', accountType: AccountType.expense,
            icon: '🍏',
            category: AccountCategory.savings, currencyCode: 'CNY',
            initialBalanceCents: 0, currentBalanceCents: 0,
            ownership: Ownership.personal, status: AccountStatus.active,
          ),
        ]));
    await pumpPage(tester, const Size(1440, 900));
    final Finder emoji = find.text('🍏');
    expect(emoji, findsOneWidget, reason: '夹具前提:页面上只有列表项上的这一个表情');
    expect(emoji.hitTestable(), findsOneWidget, reason: '夹具前提:它在屏上、点得中');

    installClipboardMock(tester);
    resumeLifecycle(tester);
    await markClipboard();
    final Rect box = tester.getRect(emoji);
    await dragSelectPoints(
        tester,
        Offset(box.left + 1, box.center.dy),
        Offset(box.right - 1, box.center.dy));
    expect(pageControllerOf(tester).hasSelection, isFalse,
        reason: '拖过表情图标,没有选中任何文字');

    await selectAllAndCopy(tester);
    expect(lastCopied, isNot(contains('🍏')), reason: '全选不选到表情图标');
  });

  // 编辑面板顶上的预览是一张分类项的样子:它的大表情同样是装饰,不参与选字。
  testWidgets('F82 编辑面板预览里的大表情拖不出选区,全选也不进复制(FR-6)', (tester) async {
    await pumpPage(tester, const Size(1440, 900));
    // 没点任何一项时,预览显示的是新建分类:默认表情加「未命名」。选择器的网格里
    // 也有这个表情:取名称所在的那一行里、名称左边的那一个。
    final Finder preview = find
        .ancestor(of: find.text('未命名'), matching: find.byType(Row))
        .first;
    final Finder emoji =
        find.descendant(of: preview, matching: find.text('🥢'));
    expect(emoji, findsOneWidget, reason: '夹具前提:预览名称的左边是默认表情');

    installClipboardMock(tester);
    resumeLifecycle(tester);
    await markClipboard();
    final Rect box = tester.getRect(emoji);
    await dragSelectPoints(
        tester,
        Offset(box.left + 1, box.center.dy),
        Offset(box.right - 1, box.center.dy));
    expect(pageControllerOf(tester).hasSelection, isFalse,
        reason: '拖过预览里的大表情,没有选中任何文字');

    // 全选:预览的名称自己占一行,前面不带表情。
    await selectAllAndCopy(tester);
    expect((lastCopied ?? '').split('\n'), contains('未命名'));
  });

  // 编辑面板的图标选择器是选图标的调色板,不是内容:网格里的表情同样不参与
  // 选字(用户 2026-12-16 裁定)。夹具与新建预览都不用这个表情,页面上只此一处。
  // 这一条把画布真的放大(不用 pumpPage:它只改 MediaQuery 的尺寸,画布还是
  // 800×600,右栏的图标网格落在画布之外,点不中)。
  testWidgets('F82 图标选择器网格里的表情拖不出选区,全选也不进复制(FR-6)', (tester) async {
    tester.view.physicalSize = const Size(2880, 2800);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: BlocProvider<CategoryBloc>(
          create: (_) => CategoryBloc(listUc, createUc, deleteUc, updateUc),
          child: const CategoryManagementPage(),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    final Finder cell = find.byKey(const ValueKey('icon_pick_☕'));
    expect(cell, findsOneWidget, reason: '夹具前提:选择器里有这个表情');
    expect(cell.hitTestable(), findsOneWidget, reason: '夹具前提:它在屏上、点得中');
    final Finder emoji =
        find.descendant(of: cell, matching: find.byType(Text));

    installClipboardMock(tester);
    resumeLifecycle(tester);
    await markClipboard();
    final Rect box = tester.getRect(emoji);
    await dragSelectPoints(
        tester,
        Offset(box.left + 1, box.center.dy),
        Offset(box.right - 1, box.center.dy));
    expect(pageControllerOf(tester).hasSelection, isFalse,
        reason: '拖过选择器网格里的表情,没有选中任何文字');

    await selectAllAndCopy(tester);
    expect(lastCopied, isNot(contains('☕')),
        reason: '全选不选到选择器网格里的表情');
  });
}
