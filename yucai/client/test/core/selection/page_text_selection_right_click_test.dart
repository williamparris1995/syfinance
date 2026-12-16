// F82 右键由页面统一裁决(design.md 的 L1 第 3 层、L6,ADR-6、ADR-7;spec 的
// FR-7 到 FR-9、FR-12)。
//
// 页面是 PageTextSelection 包着三行带行菜单的示例交易行(ContextMenuRegion 两
// 项:「编辑」「删除」)。右键落在选中的文字上出选区菜单(「复制」「全选」);落在
// 别处:有选区就清掉,落点上有行菜单就出行菜单,都没有就不弹。一次右键(快的、
// 按住半秒的)只有一个菜单。输入框里的右键不参与,出输入框自己的菜单。
import 'dart:async' show unawaited;

import 'package:design_kit/design_kit.dart';
import 'package:flutter/foundation.dart'
    show ValueNotifier, debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:yucai_client/core/selection/copy_markers.dart';
import 'package:yucai_client/core/selection/page_text_selection.dart';
import 'package:yucai_client/core/selection/selection_tracker_scope.dart';
import 'package:yucai_client/core/selection/tracked_list_view.dart';

import 'selection_test_support.dart';

/// 示例的三行:日期、描述、分类、金额;账户和描述格下面的小字都是「招行卡」。
const List<(String, String, String, String)> kRows =
    <(String, String, String, String)>[
      ('12-13', '打车', '交通', '¥28.00'),
      ('12-12', '午餐', '餐饮', '¥35.00'),
      ('12-11', '买书', '购物', '¥45.00'),
    ];

const String kDacheLine = '12-13\t打车 招行卡\t交通\t招行卡\t¥28.00';
const String kLunchLine = '12-12\t午餐 招行卡\t餐饮\t招行卡\t¥35.00';
const String kBookLine = '12-11\t买书 招行卡\t购物\t招行卡\t¥45.00';

/// 三行示例交易行;[withMenus] 为假时行上没有右键菜单。
List<Widget> sampleRows({
  bool withMenus = true,
  VoidCallback? onEdit,
  VoidCallback? onDelete,
}) =>
    <Widget>[
      for (final (String date, String desc, String category, String amount)
          in kRows)
        if (withMenus)
          sampleMenuRow(
            date: date,
            desc: desc,
            sub: '招行卡',
            category: category,
            account: '招行卡',
            amount: amount,
            onEdit: onEdit,
            onDelete: onDelete,
          )
        else
          sampleTxnRow(
            date: date,
            desc: desc,
            sub: '招行卡',
            category: category,
            account: '招行卡',
            amount: amount,
          ),
    ];

/// 三行的页面,[extra] 接在后面,下面留一大块空白。
Widget sampleRightClickPage({
  bool withMenus = true,
  Widget? extra,
  VoidCallback? onEdit,
  VoidCallback? onDelete,
}) =>
    MaterialApp(
      home: Scaffold(
        body: PageTextSelection(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              ...sampleRows(
                withMenus: withMenus,
                onEdit: onEdit,
                onDelete: onDelete,
              ),
              if (extra != null) extra,
            ],
          ),
        ),
      ),
    );

Future<void> pumpRightClickPage(
  WidgetTester t, {
  bool withMenus = true,
  Widget? extra,
  VoidCallback? onEdit,
  VoidCallback? onDelete,
}) async {
  installClipboardMock(t);
  resumeLifecycle(t);
  await t.pumpWidget(sampleRightClickPage(
    withMenus: withMenus,
    extra: extra,
    onEdit: onEdit,
    onDelete: onDelete,
  ));
  // 路由稳定下来之后过渡门才挂选区组件:挂上去之后再出一帧。
  await t.pump();
}

Finder menuItem(String label) =>
    find.widgetWithText(PopupMenuItem<String>, label);

int menuItemCount(WidgetTester t) =>
    find.byType(PopupMenuItem<String>).evaluate().length;

/// 选区菜单的两项在,行菜单的两项不在。
void expectSelectionMenu(WidgetTester t) {
  expect(menuItem('复制'), findsOneWidget);
  expect(menuItem('全选'), findsOneWidget);
  expect(menuItem('编辑'), findsNothing);
  expect(menuItem('删除'), findsNothing);
  expect(menuItemCount(t), 2);
}

/// 行菜单的两项在,选区菜单的两项不在。
void expectRowMenu(WidgetTester t) {
  expect(menuItem('编辑'), findsOneWidget);
  expect(menuItem('删除'), findsOneWidget);
  expect(menuItem('复制'), findsNothing);
  expect(menuItem('全选'), findsNothing);
  expect(menuItemCount(t), 2);
}

/// 没有菜单:没有菜单项,也没有工具条。
void expectNoMenu(WidgetTester t) {
  expect(menuItemCount(t), 0);
  expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
}

/// 关掉开着的菜单:点在菜单外面,等退场动画走完。
Future<void> closeMenus(WidgetTester t) async {
  await t.tapAt(const Offset(2, 2));
  await t.pumpAndSettle();
}

/// 拖选「午餐」两个字(同一格下面的小字不在选区里)。
Future<void> selectLunch(WidgetTester t) => dragSelectPoints(
      t,
      charPointAt(t, find.text('午餐'), 0, fx: 0.2, fromTop: 14),
      charPointAt(t, find.text('午餐'), 1, fx: 0.8, fromTop: 14),
    );

/// 过渡 30 秒的页面路由。
class _SlowPageRoute<T> extends MaterialPageRoute<T> {
  _SlowPageRoute({required super.builder});

  @override
  Duration get transitionDuration => const Duration(seconds: 30);

  @override
  Duration get reverseTransitionDuration => const Duration(seconds: 30);
}

/// 记下自己被调用几次的 Esc 动作,代表页面级组件外面原本处理 Esc 的东西。
class _RecordingDismissAction extends Action<DismissIntent> {
  int calls = 0;

  @override
  bool isEnabled(DismissIntent intent) => true;

  @override
  Object? invoke(DismissIntent intent, [BuildContext? context]) {
    calls++;
    return null;
  }
}

/// 列表页:[count] 行带行菜单的示例交易行,行高 39,可视范围高 200。
Future<ScrollController> pumpListPage(WidgetTester t, {required int count}) async {
  installClipboardMock(t);
  resumeLifecycle(t);
  final ScrollController scroll = ScrollController();
  addTearDown(scroll.dispose);
  await t.pumpWidget(MaterialApp(
    home: Scaffold(
      body: PageTextSelection(
        child: SizedBox(
          height: 200,
          child: TrackedListView.builder(
            controller: scroll,
            itemCount: count,
            itemBuilder: (_, int i) => sampleMenuRow(
              date: '12-1$i',
              desc: '第$i$i笔',
              sub: '招行卡',
              category: '餐饮',
              account: '招行卡',
              amount: '¥$i.00',
            ),
          ),
        ),
      ),
    ),
  ));
  await t.pump();
  return scroll;
}

void main() {
  testWidgets('落在选中的文字上出选区菜单,里面有「复制」和「全选」(FR-7)', (t) async {
    await pumpRightClickPage(t, withMenus: false);
    await selectLunch(t);
    // 右键点在「餐」上,不是拖选时按下的那个字。
    await rightClickAt(t, charPointAt(t, find.text('午餐'), 1));
    expectSelectionMenu(t);
    expect(pageControllerOf(t).hasSelection, isTrue,
        reason: '落在选中的文字上,选区不动');
  });

  testWidgets('行上有选区:出选区菜单,不出行菜单(FR-7)', (t) async {
    await pumpRightClickPage(t);
    await selectLunch(t);
    await rightClickAt(t, charPointAt(t, find.text('午餐'), 1));
    expectSelectionMenu(t);
    expect(pageControllerOf(t).hasSelection, isTrue);
  });

  testWidgets('选中「午餐」之后右键点在它正下方的「招行卡」上:行菜单(精确到字)', (t) async {
    var edits = 0;
    await pumpRightClickPage(t, onEdit: () => edits++);
    await selectLunch(t);
    final Finder sub = find
        .descendant(
          of: find.byType(CopyRow).at(1),
          matching: find.text('招行卡'),
        )
        .first;
    await rightClickAt(t, t.getCenter(sub));
    expectRowMenu(t);
    // 落点不在选中的文字上:选区清掉。
    expect(pageControllerOf(t).hasSelection, isFalse);
    // 行菜单的两项是挂载区给的:点「编辑」执行这一行的回调。
    await t.tap(menuItem('编辑'));
    await t.pumpAndSettle();
    expect(edits, 1);
  });

  testWidgets('只选了「午」:右键点在同一个格里没选中的「餐」上,出行菜单', (t) async {
    await pumpRightClickPage(t);
    // 从「午」字里拖到「午」「餐」两字的分界。
    await dragSelectPoints(
        t, charPointAt(t, find.text('午餐'), 0, fx: 0.2), charPointAt(t, find.text('午餐'), 1, fx: 0.4));
    final PageSelectionController controller = pageControllerOf(t);
    expect(
      controller.selectedPieces.single.selectable.getSelectedContent()?.plainText,
      '午',
      reason: '前提:只选中了「午」',
    );
    await rightClickAt(t, charPointAt(t, find.text('午餐'), 1, fx: 0.8));
    expectRowMenu(t);
    expect(controller.hasSelection, isFalse);
  });

  testWidgets('跨多行、每行只选一部分,右键点在中间一行被选中的文字上:选区菜单(FR-7)', (t) async {
    await pumpRightClickPage(t);
    // 从第一行「打车」的「车」往右拖,松在第三行「买书」的第一个字里。
    await dragSelectPoints(
      t,
      charPointAt(t, find.text('打车'), 1, fx: 0.1, fromTop: 14),
      charPointAt(t, find.text('买书'), 0, fx: 0.8, fromTop: 14),
    );
    final PageSelectionController controller = pageControllerOf(t);
    // 前提:三行都在选区里,第一行不含日期,第三行只选到「买」。
    await pressCtrlC(t);
    expect(lastCopied, '车 招行卡\t交通\t招行卡\t¥28.00\n$kLunchLine\n买');
    await rightClickAt(t, charPointAt(t, find.text('午餐'), 1));
    expectSelectionMenu(t);
    expect(controller.hasSelection, isTrue);
  });

  testWidgets('行上没有选区:出行菜单(FR-8)', (t) async {
    var edits = 0;
    var deletes = 0;
    await pumpRightClickPage(
      t,
      onEdit: () => edits++,
      onDelete: () => deletes++,
    );
    await rightClickAt(t, charPointAt(t, find.text('打车'), 0));
    expectRowMenu(t);
    await t.tap(menuItem('删除'));
    await t.pumpAndSettle();
    expect(deletes, 1);
    expect(edits, 0);
  });

  testWidgets('同一行没被选中的格上右键:行菜单(FR-8)', (t) async {
    await pumpRightClickPage(t);
    await selectLunch(t);
    await rightClickAt(t, charPointAt(t, find.text('餐饮'), 0));
    expectRowMenu(t);
    expect(pageControllerOf(t).hasSelection, isFalse);
  });

  testWidgets('没有行菜单的页面上没有选区:没有任何菜单(FR-8)', (t) async {
    await pumpRightClickPage(t, withMenus: false);
    await rightClickAt(t, charPointAt(t, find.text('午餐'), 0));
    expectNoMenu(t);
    // 也没有压进新的路由。
    expect(
      t.state<NavigatorState>(find.byType(Navigator).first).canPop(),
      isFalse,
    );
  });

  testWidgets('有选区时点在选区之外:选区消失(FR-8)', (t) async {
    await pumpRightClickPage(t, withMenus: false);
    await selectLunch(t);
    // 页面下面的空白处。
    await rightClickAt(t, const Offset(400, 400));
    expect(pageControllerOf(t).hasSelection, isFalse);
    expectNoMenu(t);
  });

  testWidgets('快速右键只出现选区菜单(FR-9)', (t) async {
    await pumpRightClickPage(t);
    await selectLunch(t);
    await rightClickAt(t, charPointAt(t, find.text('午餐'), 0));
    // 选区菜单的两项;行菜单和框架自带的工具条都不在。
    expectSelectionMenu(t);
    expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
  });

  testWidgets('按住右键半秒:只出现选区菜单,过程中没有别的菜单闪现(FR-9)', (t) async {
    await pumpRightClickPage(t);
    await selectLunch(t);
    await rightClickHoldAt(
      t,
      charPointAt(t, find.text('午餐'), 1),
      whileHeld: () {
        expectSelectionMenu(t);
        expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
      },
    );
    expectSelectionMenu(t);
    expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
  });

  testWidgets('输入框里右键:出输入框自己的菜单,页面级的裁决不参与(FR-12)', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final TextEditingController editing = TextEditingController(text: '搜索描述');
    addTearDown(editing.dispose);
    try {
      // 输入框放在一个带行菜单的块里:落点上有行菜单。
      await pumpRightClickPage(
        t,
        extra: ContextMenuRegion(
          items: const <MenuItemData>[
            MenuItemData(label: '编辑', icon: LucideIcons.pencil),
          ],
          child: SizedBox(width: 240, child: TextField(controller: editing)),
        ),
      );
      await selectLunch(t);
      final PageSelectionController controller = pageControllerOf(t);
      final Offset inField = t.getCenter(find.byType(TextField));
      expect(controller.menuRegionAt(inField), isNotNull, reason: '前提:落点上有行菜单');
      await rightClickAt(t, inField);
      // 输入框自己的菜单(剪切、复制、粘贴);行菜单和选区菜单都没有。
      expect(find.byType(AdaptiveTextSelectionToolbar), findsOneWidget);
      expect(menuItemCount(t), 0);
      // 页面级的裁决没有跑:页身上另有的选区还在。
      expect(controller.hasSelection, isTrue);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('菜单开着的时候选区还在,焦点在页身里;Esc 关掉菜单,接着 Ctrl+C 复制的是选中的文字', (t) async {
    // 页面按「应用在前台、窗口激活」跑(夹具里置的):这时选区组件一失去焦点就会
    // 清掉选区。选区菜单是一条路由,菜单要是抢焦点,选区就没了。
    await pumpRightClickPage(t);
    await selectLunch(t);
    final PageSelectionController controller = pageControllerOf(t);
    await rightClickAt(t, charPointAt(t, find.text('午餐'), 1));
    // 菜单开着:选区没有被清掉,焦点没有进菜单。
    expectSelectionMenu(t);
    expect(controller.hasSelection, isTrue);
    expect(primaryFocus, controller.focusNode);
    expect(controller.selectionMenuOpen, isTrue);

    // Esc 关掉菜单;选区还在,焦点还在页身里。
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(menuItemCount(t), 0);
    expect(controller.selectionMenuOpen, isFalse);
    expect(controller.hasSelection, isTrue);
    expect(primaryFocus, controller.focusNode);
    await pressCtrlC(t);
    expect(lastCopied, '午餐');
  });

  testWidgets('焦点原本不在页身里:右键出了行菜单,菜单关掉之后焦点落在页身里', (t) async {
    // 焦点原本在页身外面(比如刚点过侧栏)。
    final FocusNode outside = FocusNode(debugLabel: '侧栏');
    addTearDown(outside.dispose);
    installClipboardMock(t);
    resumeLifecycle(t);
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(
          children: <Widget>[
            Focus(focusNode: outside, child: const SizedBox(height: 10)),
            Expanded(
              child: PageTextSelection(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: sampleRows(),
                ),
              ),
            ),
          ],
        ),
      ),
    ));
    await t.pump();
    outside.requestFocus();
    await t.pump();
    expect(primaryFocus, outside);

    await rightClickAt(t, charPointAt(t, find.text('打车'), 0));
    expectRowMenu(t);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(menuItemCount(t), 0);
    expect(primaryFocus, pageControllerOf(t).focusNode);
  });

  testWidgets('页面在自己的导航器里:Esc 关的是根导航器上的选区菜单;选区菜单没开着时照旧关抽屉,这一层不改变原来的行为', (t) async {
    // 壳层结构:根导航器上只有一页,页面的内容在自己的导航器里(应用的分支导航器
    // 就是这样)。
    final GlobalKey<ScaffoldState> scaffold = GlobalKey<ScaffoldState>();
    installClipboardMock(t);
    resumeLifecycle(t);
    await t.pumpWidget(MaterialApp(
      home: Navigator(
        onGenerateRoute: (_) => MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            key: scaffold,
            drawer: const Drawer(child: Text('抽屉')),
            body: PageTextSelection(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: sampleRows(),
              ),
            ),
          ),
        ),
      ),
    ));
    await t.pump();

    // 选区菜单弹在根导航器上;Esc 关的也是它。
    await selectLunch(t);
    await rightClickAt(t, charPointAt(t, find.text('午餐'), 1));
    expectSelectionMenu(t);
    final NavigatorState root = t.state<NavigatorState>(find.byType(Navigator).first);
    expect(root.canPop(), isTrue, reason: '前提:选区菜单在根导航器上');
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(menuItemCount(t), 0);
    expect(pageControllerOf(t).selectionMenuOpen, isFalse);

    // 选区菜单没开着:页面上开着一个抽屉,Esc 关它是 Scaffold 原有的行为;焦点在
    // 页身里时 Esc 先走到页面级组件的这一层。抽屉一开就把焦点拿走,选区组件失焦
    // 时框架已经清掉选区——「有选区时 Esc 先清选区」(下一用例)在这里轮不到。
    final PageSelectionController controller = pageControllerOf(t);
    expect(controller.hasSelection, isTrue, reason: '前提:关掉选区菜单之后选区还在');
    scaffold.currentState!.openDrawer();
    await t.pumpAndSettle();
    expect(find.byType(Drawer), findsOneWidget);
    expect(controller.focusNode.hasFocus, isFalse, reason: '前提:焦点在抽屉里');
    expect(controller.hasSelection, isFalse, reason: '选区组件失焦,框架把选区清掉了');
    controller.focusNode.requestFocus();
    await t.pump();
    expect(primaryFocus, controller.focusNode);
    expect(controller.selectionMenuOpen, isFalse);

    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.byType(Drawer), findsNothing, reason: 'Esc 照旧关掉了抽屉');
    expect(t.takeException(), isNull);
  });

  testWidgets('带菜单的行从页面上拿掉之后,原来位置上右键不再出它的菜单', (t) async {
    final ValueNotifier<int> rows = ValueNotifier<int>(3);
    addTearDown(rows.dispose);
    installClipboardMock(t);
    resumeLifecycle(t);
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PageTextSelection(
          child: ValueListenableBuilder<int>(
            valueListenable: rows,
            builder: (_, int n, __) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: sampleRows().sublist(0, n),
            ),
          ),
        ),
      ),
    ));
    await t.pump();
    final Offset third = charPointAt(t, find.text('买书'), 0);
    await rightClickAt(t, third);
    expectRowMenu(t);
    await closeMenus(t);

    rows.value = 2;
    await t.pump();
    expect(find.text('买书'), findsNothing);
    await rightClickAt(t, third);
    expect(menuItemCount(t), 0);
    expect(t.takeException(), isNull);
  });

  testWidgets('点在选区菜单外面:菜单关掉,选区还在', (t) async {
    await pumpRightClickPage(t);
    await selectLunch(t);
    await rightClickAt(t, charPointAt(t, find.text('午餐'), 1));
    await closeMenus(t);
    expect(menuItemCount(t), 0);
    expect(pageControllerOf(t).hasSelection, isTrue);
    expect(primaryFocus, pageControllerOf(t).focusNode);
  });

  testWidgets('页面上有选区、没有菜单开着:Esc 清掉选区,这一次不往外传;再按一下才轮到外面', (t) async {
    // 页面级组件的外面挂一个记数的 Esc 动作,代表页面路由、抽屉那些原本处理 Esc
    // 的东西。用户 2026-12-16 裁定:浏览器、编辑器里 Esc 都清选区。
    final _RecordingDismissAction outer = _RecordingDismissAction();
    installClipboardMock(t);
    resumeLifecycle(t);
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Actions(
          actions: <Type, Action<Intent>>{DismissIntent: outer},
          child: PageTextSelection(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: sampleRows(withMenus: false),
            ),
          ),
        ),
      ),
    ));
    // 路由稳定下来之后过渡门才挂选区组件:挂上去之后再出一帧。
    await t.pump();
    await selectLunch(t);
    final PageSelectionController controller = pageControllerOf(t);
    expect(controller.hasSelection, isTrue, reason: '前提:页身上有选区');
    expect(controller.selectionMenuOpen, isFalse);

    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(controller.hasSelection, isFalse, reason: 'Esc 清掉选区');
    expect(outer.calls, 0, reason: '这一次 Esc 不往外传');

    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(outer.calls, 1, reason: '没有选区了,Esc 交给外面');
    expect(menuItemCount(t), 0);
    expect(t.takeException(), isNull);
  });

  testWidgets('没有选区、没有菜单时 Esc 什么都不发生;行菜单照常响应 Esc', (t) async {
    // 没有选区、没有菜单:Esc 什么都不做,不抛异常。
    await pumpRightClickPage(t);
    pageControllerOf(t).focusNode.requestFocus();
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(menuItemCount(t), 0);
    expect(t.takeException(), isNull);

    // 行菜单抢焦点,框架给它配的 Esc 照常关它。
    await rightClickAt(t, charPointAt(t, find.text('打车'), 0));
    expectRowMenu(t);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(menuItemCount(t), 0);
    expect(t.takeException(), isNull);
  });

  testWidgets('滚动之后右键落在选中的文字上:选区菜单', (t) async {
    final ScrollController scroll = await pumpListPage(t, count: 30);
    // 选第四行的描述(拖选时它在可视范围里)。
    await dragSelectPoints(
      t,
      charPointAt(t, find.text('第33笔'), 0, fx: 0.2, fromTop: 14),
      charPointAt(t, find.text('第33笔'), 3, fx: 0.8, fromTop: 14),
    );
    final PageSelectionController controller = pageControllerOf(t);
    expect(controller.selectedPieces.single.selectable.getSelectedContent()?.plainText, '第33笔');

    // 往下滚两行:这一行的位置变了,选区还在。
    final Offset before = t.getCenter(find.text('第33笔'));
    scroll.jumpTo(78);
    await t.pump();
    final Offset after = t.getCenter(find.text('第33笔'));
    expect(after.dy, lessThan(before.dy));
    await rightClickAt(t, after);
    expectSelectionMenu(t);
    expect(controller.hasSelection, isTrue);
  });

  testWidgets('页面切换动画进行中右键:没有选区,落点上有行菜单就出行菜单', (t) async {
    installClipboardMock(t);
    resumeLifecycle(t);
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: Text('上一页'))));
    final NavigatorState navigator = t.state<NavigatorState>(find.byType(Navigator));
    unawaited(navigator.push<void>(_SlowPageRoute<void>(
      builder: (_) => Scaffold(
        body: PageTextSelection(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: sampleRows(),
          ),
        ),
      ),
    )));
    await t.pump();
    await t.pump(const Duration(milliseconds: 200));
    final PageSelectionController controller = pageControllerOf(t);
    expect(controller.selection, isNull, reason: '前提:入场动画进行中,选区组件还没有挂上');

    await rightClickAt(t, charPointAt(t, find.text('打车'), 0));
    expectRowMenu(t);
    expect(t.takeException(), isNull);
  });

  testWidgets('菜单开着时切走页面,回来之后右键照常,不抛异常', (t) async {
    await pumpRightClickPage(t);
    await selectLunch(t);
    await rightClickAt(t, charPointAt(t, find.text('午餐'), 1));
    expectSelectionMenu(t);

    // 菜单开着,切到别的页面,再回来。
    final NavigatorState navigator = t.state<NavigatorState>(find.byType(Navigator));
    unawaited(navigator.push<void>(MaterialPageRoute<void>(
      builder: (_) => const Scaffold(body: Text('别的页面')),
    )));
    await t.pumpAndSettle();
    expect(find.text('别的页面'), findsOneWidget);
    navigator.pop();
    await t.pumpAndSettle();
    await closeMenus(t);
    final PageSelectionController controller = pageControllerOf(t);
    expect(t.takeException(), isNull);

    // 页面被盖住又露出来之后没有选区:右键出的是行菜单。
    expect(controller.hasSelection, isFalse);
    await rightClickAt(t, charPointAt(t, find.text('午餐'), 1));
    expectRowMenu(t);
    await closeMenus(t);

    // 重新拖选之后照常出选区菜单。
    await selectLunch(t);
    await rightClickAt(t, charPointAt(t, find.text('午餐'), 1));
    expectSelectionMenu(t);
    expect(t.takeException(), isNull);
  });

  testWidgets('选区菜单里的「复制」复制选中的文字(FR-7);「全选」选中全部已加载的行(FR-10)', (t) async {
    await pumpRightClickPage(t);
    await selectLunch(t);
    await rightClickAt(t, charPointAt(t, find.text('午餐'), 1));
    await t.tap(menuItem('复制'));
    await t.pumpAndSettle();
    expect(lastCopied, '午餐');

    // 选区还在:再右键,选「全选」。
    expect(pageControllerOf(t).hasSelection, isTrue);
    await rightClickAt(t, charPointAt(t, find.text('午餐'), 1));
    await t.tap(menuItem('全选'));
    await t.pumpAndSettle();
    await pressCtrlC(t);
    expect(lastCopied, '$kDacheLine\n$kLunchLine\n$kBookLine');
  });

  testWidgets('全选那一项的文字跟着范围说明(FR-11)', (t) async {
    int loaded = 150;
    installClipboardMock(t);
    resumeLifecycle(t);
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PageTextSelection(
          selectAllLabel: SelectAllLabel(unit: '笔', loadedCount: () => loaded),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: sampleRows(),
          ),
        ),
      ),
    ));
    await t.pump();
    await selectLunch(t);
    await rightClickAt(t, charPointAt(t, find.text('午餐'), 1));
    expect(menuItem('复制'), findsOneWidget);
    expect(menuItem('全选已加载的 150 笔'), findsOneWidget);
    expect(menuItem('全选'), findsNothing);
    // 条数每次弹菜单时现取。
    await closeMenus(t);
    loaded = 200;
    await rightClickAt(t, charPointAt(t, find.text('午餐'), 1));
    expect(menuItem('全选已加载的 200 笔'), findsOneWidget);
  });

  testWidgets('落点判断放宽的幅度:上下 3 个逻辑像素以内、左右 1 个以内算落在选中的文字上', (t) async {
    await pumpRightClickPage(t, withMenus: false);
    await selectLunch(t);
    final PageSelectionController controller = pageControllerOf(t);
    // 选中的那段文字在窗口里的矩形。
    final Rect box = selectedTextOf(controller.selectedPieces.single)!.rects.single;
    // 矩形的范围之内。
    expect(controller.selectionContains(box.center), isTrue);
    expect(controller.selectionContains(Offset(box.left + 0.5, box.top + 0.5)), isTrue);
    // 上下各放宽 3:上沿之上 2 个像素算,5 个不算;下沿之下同理。
    expect(controller.selectionContains(Offset(box.center.dx, box.top - 2)), isTrue);
    expect(controller.selectionContains(Offset(box.center.dx, box.top - 5)), isFalse);
    expect(controller.selectionContains(Offset(box.center.dx, box.bottom + 2)), isTrue);
    expect(controller.selectionContains(Offset(box.center.dx, box.bottom + 5)), isFalse);
    // 左右各放宽 1:右沿之外 0.5 个像素算,2 个不算;左沿同理。
    expect(controller.selectionContains(Offset(box.right + 0.5, box.center.dy)), isTrue);
    expect(controller.selectionContains(Offset(box.right + 2, box.center.dy)), isFalse);
    expect(controller.selectionContains(Offset(box.left - 0.5, box.center.dy)), isTrue);
    expect(controller.selectionContains(Offset(box.left - 2, box.center.dy)), isFalse);
  });

  testWidgets('带菜单的块里还套着一个带菜单的块:右键点在里面的块上,出里面那块的菜单', (t) async {
    var outerHits = 0;
    var innerHits = 0;
    await pumpRightClickPage(
      t,
      withMenus: false,
      extra: ContextMenuRegion(
        items: <MenuItemData>[
          MenuItemData(label: '外层', icon: LucideIcons.pencil, onTap: () => outerHits++),
        ],
        child: SizedBox(
          width: 300,
          height: 100,
          child: Align(
            alignment: Alignment.bottomRight,
            child: ContextMenuRegion(
              items: <MenuItemData>[
                MenuItemData(label: '里层', icon: LucideIcons.pencil, onTap: () => innerHits++),
              ],
              child: const Padding(
                padding: EdgeInsets.all(10),
                child: Text('里面的块'),
              ),
            ),
          ),
        ),
      ),
    );
    // 落点同时在两个块的范围里:出范围小的那一块的菜单。
    await rightClickAt(t, t.getCenter(find.text('里面的块')));
    expect(menuItem('里层'), findsOneWidget);
    expect(menuItem('外层'), findsNothing);
    await t.tap(menuItem('里层'));
    await t.pumpAndSettle();
    expect(innerHits, 1);
    expect(outerHits, 0);

    // 落点只在外层块里:出外层的。
    await rightClickAt(t, const Offset(60, 160));
    expect(menuItem('外层'), findsOneWidget);
    expect(menuItem('里层'), findsNothing);
    await t.tap(menuItem('外层'));
    await t.pumpAndSettle();
    expect(outerHits, 1);
    expect(innerHits, 1);
  });

  testWidgets('左键不受影响:页身里的按钮照常点得到(FR-12)', (t) async {
    var taps = 0;
    await pumpRightClickPage(
      t,
      extra: Align(
        alignment: Alignment.centerLeft,
        child: ElevatedButton(
          onPressed: () => taps++,
          child: const Text('页身上的按钮'),
        ),
      ),
    );
    await t.tap(find.text('页身上的按钮'));
    await t.pump();
    expect(taps, 1);
    expect(menuItemCount(t), 0);
  });
}
