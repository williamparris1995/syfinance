// F82 过渡门加四个可选参数(design.md 的 L1、L7):原有行为不变;页面级组件的
// 骨架把控制器交给下面,选区组件带着控制器的焦点节点和键。
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show SelectedContent;
import 'package:flutter_test/flutter_test.dart';
import 'package:yucai_client/core/selection/page_text_selection.dart';
import 'package:yucai_client/core/widgets/current_route_selection_area.dart';

Widget host(Widget body) => MaterialApp(home: Scaffold(body: body));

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

void main() {
  testWidgets('过渡完成后包上 SelectionArea(既有行为不变)', (t) async {
    await t.pumpWidget(host(const CurrentRouteSelectionArea(child: Text('正文'))));
    await t.pump();
    expect(find.byType(SelectionArea), findsOneWidget);
    expect(find.text('正文'), findsOneWidget);
  });

  testWidgets('被上面的页面压住时(过渡进行中)裸透传,不抛异常', (t) async {
    await t.pumpWidget(host(const CurrentRouteSelectionArea(child: Text('正文'))));
    await t.pump();
    expect(find.byType(SelectionArea), findsOneWidget);
    await coverWithSlowRoute(t);
    await t.pump();
    expect(find.byType(SelectionArea), findsNothing);
    expect(find.text('正文', skipOffstage: false), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('四个可选参数原样转交给 SelectionArea', (t) async {
    final FocusNode focusNode = FocusNode();
    addTearDown(focusNode.dispose);
    final GlobalKey<SelectionAreaState> selectionKey = GlobalKey<SelectionAreaState>();
    Widget menuBuilder(BuildContext _, SelectableRegionState __) => const SizedBox();
    int changes = 0;
    await t.pumpWidget(host(CurrentRouteSelectionArea(
      focusNode: focusNode,
      contextMenuBuilder: menuBuilder,
      onSelectionChanged: (SelectedContent? _) => changes++,
      selectionKey: selectionKey,
      child: const Text('正文'),
    )));
    await t.pump();
    final SelectionArea area = t.widget<SelectionArea>(find.byType(SelectionArea));
    expect(area.focusNode, same(focusNode));
    expect(area.contextMenuBuilder, same(menuBuilder));
    // 键落在选区组件上,从它下面取到选区的状态。
    expect(selectionKey.currentState, isA<SelectionAreaState>());
    selectionKey.currentState!.selectableRegion.selectAll();
    await t.pump();
    expect(changes, 1);
  });

  testWidgets('页面级组件的骨架:范围把控制器交给下面,选区组件带着控制器的焦点节点和键', (t) async {
    await t.pumpWidget(host(const PageTextSelection(child: Text('正文'))));
    await t.pump();
    final BuildContext inside = t.element(find.text('正文'));
    final PageSelectionController controller = PageSelectionScope.of(inside);
    expect(PageSelectionScope.maybeOf(inside), same(controller));
    expect(t.widget<SelectionArea>(find.byType(SelectionArea)).focusNode,
        same(controller.focusNode));
    expect(controller.selection, isA<SelectableRegionState>());
    expect(controller.buildAllRows.value, isFalse);
    // 页面根部的登记处把页身上的文字登记进了控制器的登记表。
    expect(controller.registry.pieces, hasLength(1));
  });
}
