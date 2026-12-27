// F82 触摸工具条与不改手势(design.md 的 L9、ADR-10、ADR-16;spec 的 FR-2、FR-11、
// FR-16、FR-19)。
//
// 触摸长按之后的工具条是框架按平台自适应的那一种,里面是应用自己的两项「复制」
// 「全选」。拖选、双击、三击、长按、长按后拖动、左键点击都是框架原来的行为,这里
// 只证明它们没被改坏。选中的结果是先在页面上量出来的:汉字长按、双击选中一个字,
// 英文和数字选中一个词,三击选中点中的那一段。
import 'package:flutter/foundation.dart' show debugDefaultTargetPlatformOverride;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:yucai_client/core/selection/copy_markers.dart';
import 'package:yucai_client/core/selection/page_text_selection.dart';
import 'package:yucai_client/core/selection/tracked_list_view.dart';

import 'selection_test_support.dart';

/// 按需构建的页面:[count] 行示例交易行,可视范围高 200;行数从 10 起时第 3 行
/// (从 0 数)在可视范围里。
Future<void> pumpLazyPage(
  WidgetTester t, {
  int count = 10,
  SelectAllLabel? selectAllLabel,
}) async {
  installClipboardMock(t);
  resumeLifecycle(t);
  await t.pumpWidget(MaterialApp(
    home: Scaffold(
      body: PageTextSelection(
        selectAllLabel: selectAllLabel,
        child: SizedBox(
          height: 200,
          child: TrackedListView.builder(
            itemCount: count,
            itemBuilder: (_, int i) => sampleTxnRow(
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
}

/// 一次性构建的页面:几行文字,顶上留 20 像素。
Future<void> pumpStaticPage(
  WidgetTester t, {
  required List<Widget> children,
}) async {
  installClipboardMock(t);
  resumeLifecycle(t);
  await t.pumpWidget(MaterialApp(
    home: Scaffold(
      body: PageTextSelection(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[const SizedBox(height: 20), ...children],
        ),
      ),
    ),
  ));
  await t.pump();
}

/// 第 [row] 行描述格下面的小字「招行卡」。
Finder subOfRow(int row) => find
    .descendant(
      of: find.byType(CopyRow).at(row),
      matching: find.text('招行卡'),
    )
    .first;

/// 上下叠着两行字的格:上面一行 14 号字,下面一行 12 号字的小字。
Widget twoLineCell(String top, String bottom) => SizedBox(
      width: 240,
      child: CopyRow(
        child: CopyCell(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(top),
              const SizedBox(height: 2),
              Text(bottom, style: const TextStyle(fontSize: 12)),
            ],
          ),
        ),
      ),
    );

Finder toolbar() => find.byType(AdaptiveTextSelectionToolbar);

/// 工具条里各项的文字(没给文字的是系统按语言给的默认文字,这里是空)。
List<String?> toolbarLabels(WidgetTester t) => t
    .widget<AdaptiveTextSelectionToolbar>(toolbar())
    .buttonItems!
    .map((ContextMenuButtonItem item) => item.label)
    .toList();

void main() {
  testWidgets('按需构建的页面上长按:选中手指下的那一个字,工具条上是「复制」「全选」(FR-16、ADR-13)', (t) async {
    await pumpLazyPage(t);
    final PageSelectionController controller = pageControllerOf(t);
    await longPressAt(t, charPointAt(t, subOfRow(3), 0));
    expect(selectedTexts(controller), '招');
    expect(toolbar(), findsOneWidget);
    expect(toolbarLabels(t), <String?>['复制', '全选']);
    // 文字是应用自己的,不取系统按语言给的默认文字。
    expect(find.text('Copy'), findsNothing);
    expect(find.text('Select all'), findsNothing);
    // 位置贴着选中的字:就是选区的起止点。
    final SelectableRegionState region = controller.selection!;
    final AdaptiveTextSelectionToolbar bar = t.widget<AdaptiveTextSelectionToolbar>(toolbar());
    final RenderBox box = region.context.findRenderObject() as RenderBox;
    final TextSelectionToolbarAnchors expected = TextSelectionToolbarAnchors.fromSelection(
      renderBox: box,
      startGlyphHeight: region.startGlyphHeight,
      endGlyphHeight: region.endGlyphHeight,
      selectionEndpoints: region.selectionEndpoints,
    );
    expect(bar.anchors.primaryAnchor, expected.primaryAnchor);
    expect(bar.anchors.secondaryAnchor, expected.secondaryAnchor);
    expect(t.takeException(), isNull);
  });

  testWidgets('一次性构建的页面上长按:选中一个字(FR-16)', (t) async {
    await pumpStaticPage(t, children: const <Widget>[Text('12 月的负债合计')]);
    final PageSelectionController controller = pageControllerOf(t);
    await longPressAt(t, charPointAt(t, find.text('12 月的负债合计'), 5));
    expect(selectedTexts(controller), '负');
    expect(toolbar(), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('长按之后按住不放再拖动:选区延伸到拖过的文字(FR-19)', (t) async {
    await pumpStaticPage(t, children: const <Widget>[Text('买书 午餐 打车')]);
    final PageSelectionController controller = pageControllerOf(t);
    final Finder text = find.text('买书 午餐 打车');
    await longPressDragTo(t, charPointAt(t, text, 0), charPointAt(t, text, 7));
    expect(selectedTexts(controller), '买书 午餐 打车');
    expect(toolbar(), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('工具条上点「复制」:剪贴板是选中的字', (t) async {
    await pumpLazyPage(t);
    await longPressAt(t, charPointAt(t, subOfRow(3), 0));
    await t.tap(find.text('复制'));
    await t.pump();
    expect(lastCopied, '招');
    expect(t.takeException(), isNull);
  });

  testWidgets('工具条的全选一项也写明范围(FR-11)', (t) async {
    await pumpLazyPage(
      t,
      count: 150,
      selectAllLabel: SelectAllLabel(unit: '笔', loadedCount: () => 150),
    );
    final PageSelectionController controller = pageControllerOf(t);
    await longPressAt(t, charPointAt(t, subOfRow(3), 0));
    expect(toolbarLabels(t), <String>['复制', '全选已加载的 150 笔']);
    expect(find.text('全选'), findsNothing);

    // 点它:选中全部已加载的行。
    await t.tap(find.text('全选已加载的 150 笔'));
    await t.pump();
    await t.pump();
    expect(builtRows(t), 150);
    expect(controller.selectedPieces, hasLength(6 * 150));
    expect(t.takeException(), isNull);
  });

  // Flutter 3.44.1 上这条钉的是「长按不选」:默认(安卓)变体下网格里的文字长按没有选区,按 Windows 变体重跑时长按之后出工具条——F82 记成已知的一处不一致、2026-12-16 裁定不立票。
  // Flutter 3.50.4 起两个变体一致:长按也选中手指下的那一个字,与页面别处相同。
  testWidgets('嵌在页面里的网格里的文字长按也选:选中手指下的那一个字,工具条上是「复制」「全选」', (t) async {
    installClipboardMock(t);
    resumeLifecycle(t);
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PageTextSelection(
          child: GridView(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 200),
            children: const <Widget>[
              Card(child: Text('账户卡上的文字')),
              Card(child: Text('第二张卡')),
            ],
          ),
        ),
      ),
    ));
    await t.pump();
    await longPressAt(t, charPointAt(t, find.text('账户卡上的文字'), 2));
    final PageSelectionController controller = pageControllerOf(t);
    expect(selectedTexts(controller), '的');
    expect(toolbar(), findsOneWidget);
    expect(toolbarLabels(t), <String?>['复制', '全选']);
    expect(t.takeException(), isNull);
  });

  testWidgets('双击选中一个英文词,三击选中一段(FR-2)', (t) async {
    await pumpStaticPage(t, children: const <Widget>[Text('AAPL 2026-12-12')]);
    final PageSelectionController controller = pageControllerOf(t);
    final Finder text = find.text('AAPL 2026-12-12');

    await clickAt(t, charPointAt(t, text, 1), times: 2);
    expect(selectedTexts(controller), 'AAPL');

    controller.selection!.clearSelection();
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await clickAt(t, charPointAt(t, text, 1), times: 3);
    expect(selectedTexts(controller), 'AAPL 2026-12-12');
    expect(t.takeException(), isNull);
  });

  testWidgets('可点击的行上单击优先:点在文字上照旧触发,双击、三击不选字(ADR-16)', (t) async {
    var taps = 0;
    await pumpStaticPage(t, children: <Widget>[
      SizedBox(
        width: 240,
        child: InkWell(
          onTap: () => taps++,
          child: twoLineCell('AAPL 2026-12-12', '持股 100 股'),
        ),
      ),
    ]);
    final PageSelectionController controller = pageControllerOf(t);
    final Offset onText = charPointAt(t, find.text('AAPL 2026-12-12'), 1);

    await clickAt(t, onText);
    expect(taps, 1);
    expect(controller.hasSelection, isFalse);

    await clickAt(t, onText, times: 2);
    expect(taps, 3, reason: '每一下点击都触发行的动作');
    expect(controller.hasSelection, isFalse);

    await clickAt(t, onText, times: 3);
    expect(taps, 6);
    expect(controller.hasSelection, isFalse);
    expect(t.takeException(), isNull);
  });

  testWidgets('上下叠着两行字的格里三击,只选中点中的那一行(ADR-16)', (t) async {
    await pumpStaticPage(t, children: <Widget>[twoLineCell('午餐', '招行卡')]);
    final PageSelectionController controller = pageControllerOf(t);

    await clickAt(t, charPointAt(t, find.text('招行卡'), 1), times: 3);
    expect(selectedTexts(controller), '招行卡');

    controller.selection!.clearSelection();
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await clickAt(t, charPointAt(t, find.text('午餐'), 0), times: 3);
    expect(selectedTexts(controller), '午餐');
    expect(t.takeException(), isNull);
  });

  testWidgets(
    '鼠标左键一落下就清掉旧选区,不等手势裁决;触摸按下、按着 Shift 时不清',
    (t) async {
      await pumpStaticPage(t, children: const <Widget>[
        Text('买书 午餐 打车'),
        Text('AAPL 2026-12-12'),
      ]);
      final PageSelectionController controller = pageControllerOf(t);
      final Offset at = charPointAt(t, find.text('AAPL 2026-12-12'), 1);

      // 触摸按下:长按才选字,按下不清。
      await selectAllFromController(t);
      final TestGesture finger = await t.startGesture(at);
      await t.pump();
      expect(controller.hasSelection, isTrue, reason: '触摸按下不清旧选区');
      await finger.cancel();

      // 按着 Shift 按下鼠标:框架拿它扩展选区,不清。
      await selectAllFromController(t);
      await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      final TestGesture shifted = await t.startGesture(
        at,
        kind: PointerDeviceKind.mouse,
      );
      await t.pump();
      expect(controller.hasSelection, isTrue, reason: '按着 Shift 不清旧选区');
      await shifted.up();
      await shifted.removePointer();
      await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      // 等过连点的时限:再按下不算双击(双击在按下的回调里就选词)。
      await t.pump(const Duration(milliseconds: 400));

      // 鼠标左键:指针一落下,还没松开、还没拖动,旧选区就没了。
      await selectAllFromController(t);
      expect(controller.hasSelection, isTrue);
      final TestGesture mouse = await t.startGesture(
        at,
        kind: PointerDeviceKind.mouse,
      );
      await t.pump();
      expect(controller.hasSelection, isFalse);
      await mouse.up();
      await mouse.removePointer();
      await t.pump();
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('全选之后立刻拖选:复制的只有新拖的那一段,旧选区不留在新选区里', (
    t,
  ) async {
    // 四段文字的名字顺序就是框架给它们排的顺序,和大看上去的顺序不一样:右栏
    // 标题排在大号金额前面(上沿高出超过 3 像素),实际在它右边;左上小字、左栏
    // 格排在它前面(下沿相差不多于 3 像素算同一行,它们在左边)。
    await pumpStaticPage(t, children: const <Widget>[
      SizedBox(
        height: 100,
        child: Stack(
          children: <Widget>[
            Positioned(left: 700, top: 12, child: Text('右栏标题')),
            Positioned(left: 100, top: 30, child: Text('左上小字')),
            Positioned(left: 200, top: 40, child: Text('左栏格')),
            Positioned(
              left: 400,
              top: 20,
              child: Text('大号金额', style: TextStyle(fontSize: 44)),
            ),
          ],
        ),
      ),
    ]);
    final Rect amount = t.getRect(find.text('大号金额'));
    final Rect right = t.getRect(find.text('右栏标题'));
    // 夹具前提:按下点(大号金额的中线)在左栏格上沿之下,在右栏标题下沿之下。
    expect(amount.center.dy, greaterThan(t.getRect(find.text('左栏格')).top));
    expect(amount.center.dy, greaterThan(right.bottom));
    expect(right.top, lessThan(amount.top - 3));
    expect(right.left, greaterThan(amount.right));

    await selectAllFromController(t);
    await markClipboard();
    await dragSelectText(t, find.text('大号金额'));
    await pressCtrlC(t);

    expect(lastCopied, '大号金额');
  });

  testWidgets('鼠标单击不选字,按下时会先清掉旧选区(框架行为不变)', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await pumpStaticPage(t, children: const <Widget>[
        Text('买书 午餐 打车'),
        Text('AAPL 2026-12-12'),
      ]);
      final PageSelectionController controller = pageControllerOf(t);
      await dragSelectPoints(
        t,
        charPointAt(t, find.text('买书 午餐 打车'), 0),
        charPointAt(t, find.text('买书 午餐 打车'), 2),
      );
      expect(selectedTexts(controller), '买书');

      // 在别的文字上按下鼠标:旧选区当场就没了。
      final TestGesture click = await t.startGesture(
        charPointAt(t, find.text('AAPL 2026-12-12'), 1),
        kind: PointerDeviceKind.mouse,
      );
      await t.pump();
      expect(controller.hasSelection, isFalse);
      await click.up();
      await click.removePointer();
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(controller.hasSelection, isFalse, reason: '单击不选字');
      expect(toolbar(), findsNothing);
      expect(t.takeException(), isNull);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('选区收起了框架来问工具条:退到页身上最近一次按下的位置,不抛异常;两项点了有效', (t) async {
    await pumpStaticPage(t, children: const <Widget>[Text('AAPL 2026-12-12')]);
    final PageSelectionController controller = pageControllerOf(t);
    final SelectableRegionContextMenuBuilder builder = t
        .widget<SelectionArea>(find.byType(SelectionArea))
        .contextMenuBuilder!;
    final BuildContext context = t.element(find.byType(Scaffold));
    final SelectableRegionState region = controller.selection!;

    // 谁都没按下过:没有选区,也没有落点,什么都不弹。
    expect(builder(context, region), isA<SizedBox>());

    // 点一下(没有选区):框架来问时,位置退到这次按下的地方。
    final Offset pressed = charPointAt(t, find.text('AAPL 2026-12-12'), 1);
    await clickAt(t, pressed);
    final AdaptiveTextSelectionToolbar bar = builder(context, region) as AdaptiveTextSelectionToolbar;
    expect(bar.anchors.primaryAnchor, pressed);
    expect(bar.buttonItems!.map((ContextMenuButtonItem item) => item.label).toList(),
        <String?>['复制', '全选']);

    // 两项调的是控制器的复制与全选:没有选区时复制什么都不做;全选选中整页。
    bar.buttonItems!.first.onPressed!();
    await t.pump();
    expect(lastCopied, isNull);
    bar.buttonItems!.last.onPressed!();
    await t.pump();
    await t.pump();
    expect(selectedTexts(controller), 'AAPL 2026-12-12');
    expect(t.takeException(), isNull);
  });
}
