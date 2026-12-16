// F82 选区登记处(design.md 的 L2、ADR-3):每段文字各自的选区应用能看到,
// 层数对(页面根部 0、滚动区里面 1),登记处离开页面时把它转交过的段撤掉,
// 选中矩形是窗口坐标。
import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart'
    show
        BoxHitTestResult,
        RenderProxyBox,
        Selectable,
        SelectionEdgeUpdateEvent,
        SelectionEvent,
        SelectionEventType,
        SelectionRegistrar,
        SelectionResult;
import 'package:flutter_test/flutter_test.dart';
import 'package:yucai_client/core/selection/page_text_selection.dart';
import 'package:yucai_client/core/selection/selection_tracker_scope.dart';
import 'package:yucai_client/core/selection/tracked_list_view.dart';

import 'selection_test_support.dart';

/// 路由稳定下来之后过渡门才挂选区组件:挂上去之后再出一帧。
Future<void> pump(WidgetTester t, Widget child) async {
  await t.pumpWidget(
      MaterialApp(home: Scaffold(body: PageTextSelection(child: child))));
  await t.pump();
}

/// 过渡要走 30 秒的页面路由。它得与下面那一页是同一类路由:material 路由只在
/// 上面压的是同类路由时,才让下面那一页的退场动画跟着走——过渡门认的就是它。
class _SlowPageRoute<T> extends MaterialPageRoute<T> {
  _SlowPageRoute({required super.builder});

  @override
  Duration get transitionDuration => const Duration(seconds: 30);

  @override
  Duration get reverseTransitionDuration => const Duration(seconds: 30);
}

/// 推一个过渡 30 秒的页面盖在上面:下面那一页的过渡门就处于「被压住」的状态。
Future<void> coverWithSlowRoute(WidgetTester t) async {
  final NavigatorState navigator = t.state<NavigatorState>(find.byType(Navigator));
  unawaited(navigator.push<void>(
      _SlowPageRoute<void>(builder: (_) => const SizedBox.expand())));
  // 过渡要走起来门才认:先出一帧,再让时间往前走一点。
  await t.pump();
  await t.pump(const Duration(milliseconds: 200));
}

/// 全选之后,登记表里各段文字和它的层数(先按层数、再按文字排好)。滚动区
/// 合并出来的那一份,文字是里面各段连起来的。
Future<List<(String, int)>> piecesAfterSelectAll(WidgetTester t) async {
  final PageSelectionController controller =
      PageSelectionScope.of(t.element(find.text('页头')));
  controller.selection!.selectAll();
  await t.pump();
  return selectedPiecesOf(controller);
}

/// 登记表里各段选中的文字和层数,排法同上。
List<(String, int)> selectedPiecesOf(PageSelectionController controller) {
  final List<(String, int)> out = <(String, int)>[];
  for (final SelectionPiece piece in controller.registry.pieces) {
    final SelectedText? text = selectedTextOf(piece);
    if (text != null) out.add((text.text, text.depth));
  }
  out.sort(((String, int) a, (String, int) b) {
    final int byDepth = a.$2.compareTo(b.$2);
    return byDepth != 0 ? byDepth : a.$1.compareTo(b.$1);
  });
  return out;
}

/// 一段替身:登记处只拿它记账和转交,不读它的内容。
class _FakeSelectable with Selectable {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// 一段替身:在窗口里有一个框(左 10、上 20、宽 30、高 14),记下交给它的事件;
/// 答案固定是「之后」。
class _RecordingSelectable with Selectable {
  final Rect band = const Rect.fromLTWH(10, 20, 30, 14);
  final SelectionResult result = SelectionResult.next;
  final List<SelectionEvent> events = <SelectionEvent>[];

  @override
  List<Rect> get boundingBoxes => <Rect>[band];

  @override
  Matrix4 getTransformTo(RenderObject? ancestor) => Matrix4.identity();

  @override
  SelectionResult dispatchSelectionEvent(SelectionEvent event) {
    events.add(event);
    return result;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// 记下转交上来的登记与撤销。
class _RecordingRegistrar implements SelectionRegistrar {
  final List<Selectable> added = <Selectable>[];
  final List<Selectable> removed = <Selectable>[];

  @override
  void add(Selectable selectable) => added.add(selectable);

  @override
  void remove(Selectable selectable) => removed.add(selectable);
}

/// 一个留在原地不动的登记处:上面是一个假的登记处(不挂真的选区组件),控制器
/// 是测试自己的。[mode] 是两位的开关——第 0 位置 1 换成控制器乙,第 1 位置 1
/// 换成上面的登记处乙。
class _SwappableScope {
  _SwappableScope({
    required this.a,
    required this.b,
    required this.innerA,
    required this.innerB,
    required this.mode,
    required this.tracker,
  });

  final PageSelectionController a;
  final PageSelectionController b;
  final _RecordingRegistrar innerA;
  final _RecordingRegistrar innerB;
  final ValueNotifier<int> mode;
  final SelectionTracker Function() tracker;
}

Future<_SwappableScope> _pumpSwappableScope(WidgetTester t) async {
  final PageSelectionController a = PageSelectionController();
  final PageSelectionController b = PageSelectionController();
  final _RecordingRegistrar innerA = _RecordingRegistrar();
  final _RecordingRegistrar innerB = _RecordingRegistrar();
  final ValueNotifier<int> mode = ValueNotifier<int>(0);
  addTearDown(a.dispose);
  addTearDown(b.dispose);
  addTearDown(mode.dispose);
  await t.pumpWidget(MaterialApp(
      home: Scaffold(
          body: ValueListenableBuilder<int>(
    valueListenable: mode,
    builder: (_, int m, __) => PageSelectionScope(
      controller: m & 1 == 0 ? a : b,
      child: SelectionRegistrarScope(
        registrar: m & 2 == 0 ? innerA : innerB,
        child: const SelectionTrackerScope(child: Text('一段文字')),
      ),
    ),
  ))));
  return _SwappableScope(
    a: a,
    b: b,
    innerA: innerA,
    innerB: innerB,
    mode: mode,
    tracker: () => t
        .widget<SelectionRegistrarScope>(find
            .ancestor(
                of: find.text('一段文字'),
                matching: find.byType(SelectionRegistrarScope))
            .first)
        .registrar! as SelectionTracker,
  );
}

void main() {
  testWidgets('登记处记下每段文字和它的层数:页面根部 0,滚动区里面 1', (t) async {
    await pump(
        t,
        const Column(children: <Widget>[
          Text('页头'),
          SelectionTrackerScope(child: Text('滚动区里的')),
        ]));
    expect(await piecesAfterSelectAll(t), <(String, int)>[
      ('页头', 0),
      ('滚动区里的', 1),
    ]);
  });

  testWidgets('滚动区的整体那一份记在外层(层数 0),里面各段记在里层(层数 1)', (t) async {
    await pump(
        t,
        Column(children: <Widget>[
          const Text('页头'),
          Expanded(
            child: TrackedListView(
                children: const <Widget>[Text('行一'), Text('行二')]),
          ),
        ]));
    expect(await piecesAfterSelectAll(t), <(String, int)>[
      ('行一行二', 0),
      ('页头', 0),
      ('行一', 1),
      ('行二', 1),
    ]);
  });

  testWidgets('登记处离开页面时,它转交过的段一并撤销', (t) async {
    final ValueNotifier<bool> show = ValueNotifier<bool>(true);
    addTearDown(show.dispose);
    await pump(
        t,
        Column(children: <Widget>[
          const Text('页头'),
          ValueListenableBuilder<bool>(
            valueListenable: show,
            builder: (_, bool on, __) => on
                ? const SelectionTrackerScope(child: Text('滚动区里的'))
                : const SizedBox.shrink(),
          ),
        ]));
    expect(await piecesAfterSelectAll(t), hasLength(2));
    show.value = false;
    await t.pump();
    expect(await piecesAfterSelectAll(t), <(String, int)>[('页头', 0)]);
  });

  testWidgets('登记处离开页面时,还没来得及自己撤销的段也一并撤掉', (t) async {
    final ValueNotifier<bool> show = ValueNotifier<bool>(true);
    addTearDown(show.dispose);
    await pump(
        t,
        Column(children: <Widget>[
          const Text('页头'),
          ValueListenableBuilder<bool>(
            valueListenable: show,
            builder: (_, bool on, __) => on
                ? const SelectionTrackerScope(child: Text('滚动区里的'))
                : const SizedBox.shrink(),
          ),
        ]));
    final PageSelectionController controller =
        PageSelectionScope.of(t.element(find.text('页头')));
    // 一个不会自己来撤销的段(被挪走的部件里的文字就是这种)。
    final SelectionTracker tracker = t
        .widget<SelectionRegistrarScope>(find
            .ancestor(
                of: find.text('滚动区里的'),
                matching: find.byType(SelectionRegistrarScope))
            .first)
        .registrar! as SelectionTracker;
    final _FakeSelectable leftover = _FakeSelectable();
    tracker.add(leftover);
    List<Selectable> registered() =>
        controller.registry.pieces.map((SelectionPiece p) => p.selectable).toList();
    expect(registered(), contains(same(leftover)));

    show.value = false;
    await t.pump();
    expect(registered(), isNot(contains(same(leftover))));
  });

  testWidgets('登记处先离开、里面的部件被挪到外面之后:那段文字仍然登记着,层数跟着变', (t) async {
    // 挪动靠全局键:部件没有销毁,只是换了地方。
    final GlobalKey holder = GlobalKey();
    final ValueNotifier<bool> nested = ValueNotifier<bool>(true);
    addTearDown(nested.dispose);
    Widget moved() => SizedBox(key: holder, child: const Text('挪动的'));
    await pump(
        t,
        Column(children: <Widget>[
          const Text('页头'),
          ValueListenableBuilder<bool>(
            valueListenable: nested,
            builder: (_, bool inside, __) => inside
                ? SelectionTrackerScope(child: moved())
                : moved(),
          ),
        ]));
    expect(await piecesAfterSelectAll(t),
        <(String, int)>[('页头', 0), ('挪动的', 1)]);
    nested.value = false;
    await t.pump();
    expect(await piecesAfterSelectAll(t),
        <(String, int)>[('挪动的', 0), ('页头', 0)]);
  });

  testWidgets('选区组件被过渡门摘掉时,留下来的登记处先把段撤掉;挂回来之后重新登记', (t) async {
    // 全局键让登记处和里面的文字一起留下来(不随选区组件销毁):这是「登记处先撤销」的顺序。
    final GlobalKey holder = GlobalKey();
    await pump(
        t,
        Column(children: <Widget>[
          const Text('页头'),
          SizedBox(
            key: holder,
            child: const SelectionTrackerScope(child: Text('滚动区里的')),
          ),
        ]));
    final PageSelectionController controller =
        PageSelectionScope.of(t.element(find.text('页头')));
    expect(await piecesAfterSelectAll(t),
        <(String, int)>[('页头', 0), ('滚动区里的', 1)]);

    await coverWithSlowRoute(t);
    await t.pump();
    expect(controller.selection, isNull);
    expect(controller.registry.pieces, isEmpty);

    // 慢路由退场(过渡 30 秒):时间走完之后过渡门把选区组件挂回来。
    t.state<NavigatorState>(find.byType(Navigator)).pop();
    await t.pump();
    await t.pump(const Duration(seconds: 31));
    await t.pump();
    await t.pump();
    expect(controller.selection, isNotNull);
    expect(await piecesAfterSelectAll(t),
        <(String, int)>[('页头', 0), ('滚动区里的', 1)]);
    expect(t.takeException(), isNull);
  });

  testWidgets('列表项带着新键重建之后,登记表里只有新行', (t) async {
    final ValueNotifier<int> generation = ValueNotifier<int>(0);
    addTearDown(generation.dispose);
    await pump(
        t,
        Column(children: <Widget>[
          const Text('页头'),
          Expanded(
            child: ValueListenableBuilder<int>(
              valueListenable: generation,
              builder: (_, int g, __) => TrackedListView(children: <Widget>[
                SizedBox(key: Key('row-$g'), height: 40, child: Text(g == 0 ? '行一' : '新一')),
              ]),
            ),
          ),
        ]));
    expect(await piecesAfterSelectAll(t), hasLength(3));
    expect(
        (await piecesAfterSelectAll(t)).where(((String, int) p) => p.$1 == '行一'),
        hasLength(2));
    generation.value = 1;
    await t.pump();
    expect(await piecesAfterSelectAll(t), <(String, int)>[
      ('新一', 0),
      ('页头', 0),
      ('新一', 1),
    ]);
  });

  testWidgets('外面没有页面级组件时原样透传,不抛异常', (t) async {
    await t.pumpWidget(const MaterialApp(
        home: Scaffold(body: SelectionTrackerScope(child: Text('一段文字')))));
    expect(find.text('一段文字'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('外面有选区组件、但没有页面级组件时也原样透传:选字照旧,不抛异常', (t) async {
    await t.pumpWidget(const MaterialApp(
        home: Scaffold(
            body: SelectionArea(
                child: Column(children: <Widget>[
                  Text('页头'),
                  SelectionTrackerScope(child: Text('滚动区里的')),
                ])))));
    await t.pump();
    t.state<SelectableRegionState>(find.byType(SelectableRegion)).selectAll();
    await t.pump();
    expect(find.text('滚动区里的'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('选区组件被过渡门摘掉时(没有选区组件)原样透传,不抛异常', (t) async {
    await pump(
        t,
        const Column(children: <Widget>[
          Text('页头'),
          SelectionTrackerScope(child: Text('滚动区里的')),
        ]));
    expect(find.byType(SelectionArea), findsOneWidget);
    expect(
        PageSelectionScope.of(t.element(find.text('页头'))).selection, isNotNull);
    await coverWithSlowRoute(t);
    await t.pump();
    expect(find.byType(SelectionArea), findsNothing);
    expect(
        PageSelectionScope.of(t.element(find.text('页头', skipOffstage: false)))
            .selection,
        isNull);
    expect(find.text('滚动区里的', skipOffstage: false), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('选中矩形是窗口坐标:滚动过、设备像素比 1.5 时与渲染对象换算的结果相同', (t) async {
    t.view.physicalSize = const Size(1600, 1200);
    t.view.devicePixelRatio = 1.5;
    addTearDown(t.view.reset);
    await pump(
        t,
        Column(children: <Widget>[
          const Text('页头'),
          Expanded(
            child: TrackedListView.builder(
              itemCount: 200,
              itemBuilder: (_, int i) => SizedBox(
                height: 40,
                child: Row(children: <Widget>[
                  SizedBox(width: 100, child: Text('行 $i')),
                  Text('备注 $i'),
                ]),
              ),
            ),
          ),
        ]));
    await t.drag(find.byType(Scrollable).first, const Offset(0, -260));
    await t.pumpAndSettle();
    final PageSelectionController controller =
        PageSelectionScope.of(t.element(find.text('页头')));
    controller.selection!.selectAll();
    await t.pump();
    SelectedText? row;
    for (final SelectionPiece piece in controller.registry.pieces) {
      final SelectedText? text = selectedTextOf(piece);
      if (text != null && text.text == '行 8') row = text;
    }
    // 单行文字的字形框在文字部件里上下居中:左沿相同,纵向中心相同。
    final Rect onScreen = t.getRect(find.text('行 8', skipOffstage: false));
    expect(row, isNotNull);
    expect(row!.rects, hasLength(1));
    expect(row.rects.single.left, moreOrLessEquals(onScreen.left, epsilon: 1.0));
    expect(row.rects.single.center.dy, moreOrLessEquals(onScreen.center.dy, epsilon: 1.0));
    expect(onScreen.top, greaterThan(0));
  });

  testWidgets('上面的登记处换了(登记处挪到另一个选区组件下面):换一个新的,旧的撤掉', (t) async {
    final GlobalKey holder = GlobalKey();
    final GlobalKey<SelectionAreaState> left = GlobalKey<SelectionAreaState>();
    final GlobalKey<SelectionAreaState> right = GlobalKey<SelectionAreaState>();
    final ValueNotifier<bool> toRight = ValueNotifier<bool>(false);
    addTearDown(toRight.dispose);
    Widget moved() => SizedBox(
        key: holder, child: const SelectionTrackerScope(child: Text('挪动的')));
    await pump(
        t,
        Column(children: <Widget>[
          const Text('页头'),
          Expanded(
            child: Row(children: <Widget>[
              Expanded(
                child: SelectionArea(
                  key: left,
                  child: ValueListenableBuilder<bool>(
                    valueListenable: toRight,
                    builder: (_, bool isRight, __) =>
                        isRight ? const SizedBox.shrink() : moved(),
                  ),
                ),
              ),
              Expanded(
                child: SelectionArea(
                  key: right,
                  child: ValueListenableBuilder<bool>(
                    valueListenable: toRight,
                    builder: (_, bool isRight, __) =>
                        isRight ? moved() : const SizedBox.shrink(),
                  ),
                ),
              ),
            ]),
          ),
        ]));
    final PageSelectionController controller =
        PageSelectionScope.of(t.element(find.text('页头')));
    SelectedText? movedText() {
      for (final SelectionPiece piece in controller.registry.pieces) {
        final SelectedText? text = selectedTextOf(piece);
        if (text != null && text.text == '挪动的') return text;
      }
      return null;
    }

    left.currentState!.selectableRegion.selectAll();
    await t.pump();
    expect(movedText()?.depth, 1);
    left.currentState!.selectableRegion.clearSelection();
    await t.pump();

    toRight.value = true;
    await t.pump();
    // 旧的那边已经撤掉:在那边全选,选不到它。
    left.currentState!.selectableRegion.selectAll();
    await t.pump();
    expect(movedText(), isNull);
    left.currentState!.selectableRegion.clearSelection();
    await t.pump();
    // 新的那边:全选选得到,层数照旧。
    right.currentState!.selectableRegion.selectAll();
    await t.pump();
    expect(movedText()?.depth, 1);
  });

  testWidgets('控制器换了(登记处挪到另一个页面级组件下面):换新的登记处,记到新的登记表上', (t) async {
    final GlobalKey holder = GlobalKey();
    final ValueNotifier<int> side = ValueNotifier<int>(0);
    addTearDown(side.dispose);
    Widget moved() => SizedBox(
        key: holder, child: const SelectionTrackerScope(child: Text('挪动的')));
    Widget pane(int index) => PageTextSelection(
          child: Column(children: <Widget>[
            Text('页头$index'),
            ValueListenableBuilder<int>(
              valueListenable: side,
              builder: (_, int at, __) =>
                  at == index ? moved() : const SizedBox.shrink(),
            ),
          ]),
        );
    await pump(
        t,
        Row(children: <Widget>[
          Expanded(child: pane(0)),
          Expanded(child: pane(1)),
        ]));
    PageSelectionController controllerOf(int index) =>
        PageSelectionScope.of(t.element(find.text('页头$index')));
    // 全选之后这个控制器的登记表里选中的文字。
    Future<List<String>> selectedTexts(PageSelectionController controller) async {
      controller.selection!.selectAll();
      await t.pump();
      final List<String> out = <String>[];
      for (final SelectionPiece piece in controller.registry.pieces) {
        final SelectedText? text = selectedTextOf(piece);
        if (text != null) out.add(text.text);
      }
      return out;
    }

    expect(await selectedTexts(controllerOf(0)), contains('挪动的'));
    expect(await selectedTexts(controllerOf(1)), isNot(contains('挪动的')));

    side.value = 1;
    await t.pump();
    expect(await selectedTexts(controllerOf(0)), isNot(contains('挪动的')));
    expect(await selectedTexts(controllerOf(1)), contains('挪动的'));
  });

  testWidgets('控制器换了、上面的登记处没换:换新的登记处,记到新的登记表上;旧登记处自己留着的段撤掉', (t) async {
    final _SwappableScope s = await _pumpSwappableScope(t);
    final _FakeSelectable leftover = _FakeSelectable();
    s.tracker().add(leftover);
    expect(s.a.registry.pieces, hasLength(2));

    s.mode.value = 1;
    await t.pump();

    // 旧控制器的登记表清空;新的登记表里只有重新登记上去的文字。
    expect(s.a.registry.pieces, isEmpty);
    expect(s.b.registry.pieces, hasLength(1));
    expect(s.b.registry.pieces.single.selectable, isNot(same(leftover)));
    expect(s.innerA.removed.map(originalOf), contains(same(leftover)));
  });

  testWidgets('上面的登记处换了、控制器没换:旧的那个先撤掉,自己留着的段一并撤掉', (t) async {
    final _SwappableScope s = await _pumpSwappableScope(t);
    final _FakeSelectable leftover = _FakeSelectable();
    s.tracker().add(leftover);
    expect(s.a.registry.pieces, hasLength(2));

    s.mode.value = 2;
    await t.pump();

    // 留下来的那段不会自己来撤销:旧登记处离开时得把它从登记表和上面一起撤掉。
    expect(s.a.registry.pieces.map((SelectionPiece p) => p.selectable),
        isNot(contains(same(leftover))));
    expect(s.innerA.removed.map(originalOf), contains(same(leftover)));
    expect(s.innerB.added, isNot(contains(same(leftover))));
    // 文字重新登记到新的登记处上。
    expect(s.a.registry.pieces, hasLength(1));
    expect(s.innerB.added, hasLength(1));
  });

  testWidgets('窄的横向滚动条在落点上方、落点在它左边:它不进选区(页签条不跟着卡片被选中)', (t) async {
    resumeLifecycle(t);
    await pump(
        t,
        const Padding(
          // 整体离页面左上角留出边距:段的本地坐标与窗口坐标不一样。
          padding: EdgeInsets.only(left: 300, top: 100),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Center(
                child: SizedBox(
                  width: 200,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Text('页签条'),
                  ),
                ),
              ),
              SizedBox(height: 200),
              Text('卡片文字'),
            ],
          ),
        ));
    final PageSelectionController controller =
        PageSelectionScope.of(t.element(find.text('页签条')));
    final Rect tab = t.getRect(find.text('页签条'));
    final Finder cardText = find.text('卡片文字');
    final Rect card = t.getRect(cardText);
    expect(tab.left, greaterThan(card.right), reason: '夹具前提:卡片在页签条左边');

    // 在卡片上从左往右拖:拖选被认下来的时候指针已经往右挪了一段(不到拖动阈值
    // 的两倍),仍在卡片文字上;终点在页签条下边、右半边。
    final Offset start = Offset(card.left, card.center.dy);
    final TestGesture gesture =
        await t.startGesture(start, kind: PointerDeviceKind.mouse);
    await t.pump(const Duration(milliseconds: 100));
    await gesture.moveTo(Offset(card.left + 20, card.center.dy));
    await t.pump(const Duration(milliseconds: 16));
    await gesture.moveTo(Offset(tab.center.dx, card.center.dy));
    await t.pump(const Duration(milliseconds: 16));
    await gesture.up();
    await gesture.removePointer();
    await t.pump(const Duration(milliseconds: 200));

    final List<(String, int)> selected = selectedPiecesOf(controller);
    expect(selected, hasLength(1), reason: '只有卡片上的文字');
    expect('卡片文字', contains(selected.single.$1));
  });

  testWidgets('从横向滚动条里开始拖、拖到下面的文字:滚动条里从起点到末尾都选中', (t) async {
    resumeLifecycle(t);
    await pump(
        t,
        const Padding(
          // 整体离页面左上角留出边距:段的本地坐标与窗口坐标不一样。
          padding: EdgeInsets.only(left: 300, top: 100),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Center(
                child: SizedBox(
                  width: 200,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Text('页签条'),
                  ),
                ),
              ),
              SizedBox(height: 200),
              Text('卡片文字'),
            ],
          ),
        ));
    final PageSelectionController controller =
        PageSelectionScope.of(t.element(find.text('页签条')));
    final Finder tabText = find.text('页签条');
    final Rect card = t.getRect(find.text('卡片文字'));

    // 从页签条第三个字开始往右拖过一点(拖选认下来时指针还在页签条的上下沿里),
    // 再拖到卡片下边。拖选的起点就是按下的位置。
    final Offset from = charPointAt(t, tabText, 2, fx: 0.2);
    final TestGesture gesture =
        await t.startGesture(from, kind: PointerDeviceKind.mouse);
    await t.pump(const Duration(milliseconds: 100));
    await gesture.moveTo(Offset(from.dx + 20, from.dy));
    await t.pump(const Duration(milliseconds: 16));
    await gesture.moveTo(Offset(card.center.dx, card.bottom + 2));
    await t.pump(const Duration(milliseconds: 16));
    await gesture.up();
    await gesture.removePointer();
    await t.pump(const Duration(milliseconds: 200));

    expect(selectedPiecesOf(controller), <(String, int)>[
      ('卡片文字', 0),
      ('条', 0),
    ]);
  });


  group('SelectionTracker', () {
    test('登记:上面收到这一段,登记表里记下登记处自己的层数;撤销:两边都撤掉', () {
      final _RecordingRegistrar inner = _RecordingRegistrar();
      final SelectionRegistry registry = SelectionRegistry();
      final SelectionTracker tracker = SelectionTracker(
          inner: inner, registry: registry, depth: 3, owner: inner);
      final _FakeSelectable piece = _FakeSelectable();

      tracker.add(piece);
      expect(inner.added.map(originalOf), <Selectable>[piece]);
      expect(registry.pieces.single.selectable, same(piece));
      expect(registry.pieces.single.depth, 3);

      tracker.remove(piece);
      expect(inner.removed.map(originalOf), <Selectable>[piece]);
      expect(registry.pieces, isEmpty);
    });

    test('同一段登记两次:上面只收到一次', () {
      final _RecordingRegistrar inner = _RecordingRegistrar();
      final SelectionTracker tracker = SelectionTracker(
          inner: inner, registry: SelectionRegistry(), depth: 0, owner: inner);
      final _FakeSelectable piece = _FakeSelectable();

      tracker.add(piece);
      tracker.add(piece);
      tracker.remove(piece);

      expect(inner.added.map(originalOf), <Selectable>[piece]);
      expect(inner.removed.map(originalOf), <Selectable>[piece]);
    });

    test('没登记过的段来撤销:不往上转交', () {
      final _RecordingRegistrar inner = _RecordingRegistrar();
      final SelectionTracker tracker = SelectionTracker(
          inner: inner, registry: SelectionRegistry(), depth: 0, owner: inner);

      tracker.remove(_FakeSelectable());

      expect(inner.removed, isEmpty);
    });

    test('离开页面:登记表清空、上面收到撤销;之后再登记或撤销都不转交', () {
      final _RecordingRegistrar inner = _RecordingRegistrar();
      final SelectionRegistry registry = SelectionRegistry();
      final SelectionTracker tracker = SelectionTracker(
          inner: inner, registry: registry, depth: 0, owner: inner);
      final _FakeSelectable piece = _FakeSelectable();
      tracker.add(piece);

      tracker.release();

      expect(registry.pieces, isEmpty);
      expect(inner.removed.map(originalOf), <Selectable>[piece]);
      final _FakeSelectable late = _FakeSelectable();
      tracker.add(late);
      tracker.remove(piece);
      expect(inner.added.map(originalOf), <Selectable>[piece]);
      expect(inner.removed.map(originalOf), <Selectable>[piece]);
      expect(registry.pieces, isEmpty);
    });

    test('转交件:落点是无穷大时,交给里面的落点在这一段的右沿外、下沿上(末尾)', () {
      final _RecordingRegistrar inner = _RecordingRegistrar();
      final SelectionTracker tracker = SelectionTracker(
          inner: inner, registry: SelectionRegistry(), depth: 0, owner: inner);
      final _RecordingSelectable piece = _RecordingSelectable();
      tracker.add(piece);

      inner.added.single.dispatchSelectionEvent(
        const SelectionEdgeUpdateEvent.forEnd(globalPosition: Offset.infinite),
      );

      final SelectionEdgeUpdateEvent event =
          piece.events.single as SelectionEdgeUpdateEvent;
      expect(event.type, SelectionEventType.endEdgeUpdate);
      expect(event.globalPosition, const Offset(41, 34));
    });

    test('套在外面的也是登记处时:里层的层数后记,登记表里是里层的层数', () {
      final _RecordingRegistrar top = _RecordingRegistrar();
      final SelectionRegistry registry = SelectionRegistry();
      final SelectionTracker outer = SelectionTracker(
          inner: top, registry: registry, depth: 0, owner: top);
      final SelectionTracker inner = SelectionTracker(
          inner: outer, registry: registry, depth: 1, owner: outer.owner);
      final _FakeSelectable piece = _FakeSelectable();

      inner.add(piece);

      expect(top.added.map(originalOf), <Selectable>[piece]);
      expect(registry.pieces.single.selectable, same(piece));
      expect(registry.pieces.single.depth, 1);

      inner.remove(piece);
      expect(top.removed.map(originalOf), <Selectable>[piece]);
      expect(registry.pieces, isEmpty);
    });
  });

  // ───────────────────── 落点探查的缓存 ─────────────────────

  testWidgets('拖动时框架交替发按下点和当前落点两种事件:同一帧里每个落点只探查一次',
      (t) async {
    int hits = 0;
    await pump(
      t,
      _HitCounter(
        onHit: () => hits++,
        child: TrackedListView(children: <Widget>[
          sampleTxnRow(
              date: '12-12',
              desc: '午餐',
              sub: '招行卡',
              category: '餐饮',
              account: '招行卡',
              amount: '¥35.00'),
          sampleTxnRow(
              date: '12-13',
              desc: '打车',
              sub: '招行卡',
              category: '交通',
              account: '招行卡',
              amount: '¥28.00'),
        ]),
      ),
    );
    final SelectionRegistry registry = pageControllerOf(t).registry;
    final Offset pressed = t.getRect(find.text('午餐')).center;
    final Offset pointer = t.getRect(find.text('打车')).center;
    expect(registry.textAt(pressed), isNotNull,
        reason: '夹具前提:按下点上是一段已登记的文字');
    expect(registry.textAt(pointer), isNotNull,
        reason: '夹具前提:当前落点上是一段已登记的文字');
    hits = 0;

    for (int i = 0; i < 3; i++) {
      registry.textAt(pressed);
      registry.textAt(pointer);
    }

    expect(hits, 0,
        reason: '两个落点这一帧都探查过了,再来时直接给结果,不做命中测试');
  });

  // 评审修复(R-6):缓存什么时候作废,原来没有用例钉住——把作废的那两句拿掉,上面
  // 那条用例照旧绿。下面两条把两处作废各钉一条。

  testWidgets('缓存换一帧就作废:新一帧里同一个落点重新做命中测试', (t) async {
    int hits = 0;
    await pump(t, _countedRows(() => hits++));
    final SelectionRegistry registry = pageControllerOf(t).registry;
    final Offset pressed = t.getRect(find.text('午餐')).center;
    final SelectionPiece? before = registry.textAt(pressed);
    expect(before, isNotNull, reason: '夹具前提:按下点上是一段已登记的文字');
    hits = 0;
    registry.textAt(pressed);
    expect(hits, 0, reason: '夹具前提:同一帧里第二次不做命中测试');

    // 出一帧。测试时钟不走的话两帧的时间戳相同,不算换帧;没有排着帧时 pump 也不
    // 出帧,所以先排一帧。
    t.binding.scheduleFrame();
    await t.pump(const Duration(milliseconds: 16));
    registry.textAt(pressed);
    expect(hits, 1, reason: '换了一帧,各段的位置可能变了:重新做命中测试');
    expect(registry.textAt(pressed), same(before));
    expect(hits, 1, reason: '新一帧里探过一次之后,又是直接给结果');
  });

  testWidgets('登记表变了缓存就作废:同一帧里同一个落点重新做命中测试', (t) async {
    int hits = 0;
    await pump(t, _countedRows(() => hits++));
    final SelectionRegistry registry = pageControllerOf(t).registry;
    final Offset pressed = t.getRect(find.text('午餐')).center;
    final SelectionPiece? before = registry.textAt(pressed);
    expect(before, isNotNull, reason: '夹具前提:按下点上是一段已登记的文字');
    hits = 0;

    // 这一帧里又登记进来一段(没有出新的一帧):框与探查的结果作废。
    final _RecordingRegistrar inner = _RecordingRegistrar();
    final SelectionTracker extra = SelectionTracker(
        inner: inner, registry: registry, depth: 5, owner: inner);
    extra.add(_FakeSelectable());
    registry.textAt(pressed);
    expect(hits, 1, reason: '登记表变了:重新做命中测试,不用这一帧早先探到的结果');
    expect(registry.textAt(pressed), same(before));
    extra.release();
  });
}

/// 两行示例数据,外面套一层命中计数器:数渲染树上做了几次命中测试。
Widget _countedRows(VoidCallback onHit) => _HitCounter(
      onHit: onHit,
      child: TrackedListView(children: <Widget>[
        sampleTxnRow(
            date: '12-12',
            desc: '午餐',
            sub: '招行卡',
            category: '餐饮',
            account: '招行卡',
            amount: '¥35.00'),
        sampleTxnRow(
            date: '12-13',
            desc: '打车',
            sub: '招行卡',
            category: '交通',
            account: '招行卡',
            amount: '¥28.00'),
      ]),
    );

/// 数渲染树上做了几次命中测试:每次探查落点都是从窗口根上做一次。
class _HitCounter extends SingleChildRenderObjectWidget {
  const _HitCounter({required this.onHit, required super.child});

  final VoidCallback onHit;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderHitCounter(onHit);
}

class _RenderHitCounter extends RenderProxyBox {
  _RenderHitCounter(this.onHit);

  final VoidCallback onHit;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    onHit();
    return super.hitTest(result, position: position);
  }
}
