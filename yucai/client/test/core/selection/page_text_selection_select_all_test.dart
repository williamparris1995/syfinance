// F82 全选:管到页面上全部已加载的文字,菜单里写明范围(design.md 的 L7、ADR-8、
// ADR-9;spec 的 FR-10、FR-11)。
//
// 页面是 PageTextSelection 包着示例交易行:一次构建的页面(Column)和按需构建的
// 页面(TrackedListView.builder,行数可变)。全选之后按 Ctrl+C,剪贴板里应当是
// 每一行各占一行。
import 'dart:async' show unawaited;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:yucai_client/core/selection/page_text_selection.dart';
import 'package:yucai_client/core/selection/tracked_list_view.dart';

import 'selection_test_support.dart';

/// 一次构建的页面:[count] 行,下面留一大块空白。
Future<void> pumpStaticPage(WidgetTester t, {required int count, Widget? extra, SelectAllLabel? selectAllLabel}) async {
  installClipboardMock(t);
  await t.pumpWidget(MaterialApp(
    home: Scaffold(
      body: PageTextSelection(
        selectAllLabel: selectAllLabel,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            for (int i = 0; i < count; i++) numberedRow(i),
            if (extra != null) extra,
          ],
        ),
      ),
    ),
  ));
  await t.pump();
}

/// 按需构建的页面:列表可视范围高 [boxHeight],行高 39。返回行数的开关,
/// 改了它再 pump 就多出(或少掉)行。
Future<ValueNotifier<int>> pumpLazyListPage(WidgetTester t, {required int count, double boxHeight = 200, SelectAllLabel? selectAllLabel}) async {
  installClipboardMock(t);
  final ValueNotifier<int> rows = ValueNotifier<int>(count);
  addTearDown(rows.dispose);
  await t.pumpWidget(MaterialApp(
    home: Scaffold(
      body: PageTextSelection(
        selectAllLabel: selectAllLabel,
        child: ValueListenableBuilder<int>(
          valueListenable: rows,
          builder: (_, int n, __) => SizedBox(
            height: boxHeight,
            child: TrackedListView.builder(
              itemCount: n,
              itemBuilder: (_, int i) => numberedRow(i),
            ),
          ),
        ),
      ),
    ),
  ));
  await t.pump();
  return rows;
}

/// 第 [from] 行到第 [to] 行(不含)各占一行。
String lines(int from, int to) =>
    <String>[for (int i = from; i < to; i++) numberedRowLine(i)].join('\n');

/// 过渡 30 秒的页面路由:压上去之后过渡门把选区组件摘掉。
class _SlowPageRoute<T> extends MaterialPageRoute<T> {
  _SlowPageRoute({required super.builder});

  @override
  Duration get transitionDuration => const Duration(seconds: 30);

  @override
  Duration get reverseTransitionDuration => const Duration(seconds: 30);
}

void main() {
  testWidgets('整页一次构建的页面:全选选到每一行(FR-10)', (t) async {
    await pumpStaticPage(t, count: 10);
    await selectAllFromController(t);
    await pressCtrlC(t);
    expect(lastCopied, lines(0, 10));
  });

  testWidgets('往下滚才加载的页面:全选选到已加载的全部行(FR-10)', (t) async {
    await pumpLazyListPage(t, count: 150);
    final PageSelectionController controller = pageControllerOf(t);
    // 前提:平时只建出来一部分行。
    expect(builtRows(t), greaterThan(0));
    expect(builtRows(t), lessThan(150));
    final int builtBefore = builtRows(t);
    // 第一遍不用等:已经构建的行立刻选上(每行 6 段文字)。
    await controller.selectAll();
    expect(controller.selectedPieces, hasLength(6 * builtBefore));
    expect(controller.buildAllRows.value, isTrue);
    // 第二遍在后面两帧里:列表把已加载的行建出来,再选一次(排在那之后一帧的
    // 帧末,所以得有下一帧)。
    await t.pump();
    expect(builtRows(t), 150);
    expect(t.binding.hasScheduledFrame, isTrue);
    await t.pump();
    expect(controller.selectedPieces, hasLength(6 * 150));
    await pressCtrlC(t);
    expect(lastCopied, lines(0, 150));
  });

  testWidgets('全选之后又加载的行不在选区里(FR-10)', (t) async {
    final ValueNotifier<int> rows = await pumpLazyListPage(t, count: 150);
    await selectAllFromController(t);
    rows.value = 200;
    await t.pump();
    await t.pump();
    await pressCtrlC(t);
    expect(lastCopied, lines(0, 150));
  });

  testWidgets('再按一次全选,新加载的行也选进去', (t) async {
    final ValueNotifier<int> rows = await pumpLazyListPage(t, count: 150);
    await selectAllFromController(t);
    rows.value = 200;
    await t.pump();
    await selectAllFromController(t);
    await pressCtrlC(t);
    expect(lastCopied, lines(0, 200));
  });

  testWidgets('按需构建、内容已经全部取回(FR-10)', (t) async {
    // 20 行一次性交给列表(不是按需取回),列表仍然只建出来一部分;全选之后 20 行都在。
    installClipboardMock(t);
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PageTextSelection(
          child: SizedBox(
            height: 200,
            child: TrackedListView(
              children: <Widget>[for (int i = 0; i < 20; i++) numberedRow(i)],
            ),
          ),
        ),
      ),
    ));
    await t.pump();
    expect(builtRows(t), lessThan(20));
    await selectAllFromController(t);
    expect(builtRows(t), 20);
    await pressCtrlC(t);
    expect(lastCopied, lines(0, 20));
  });

  testWidgets('选区清掉之后缓存范围恢复,多建出来的行销毁(FR-10)', (t) async {
    await pumpLazyListPage(t, count: 150);
    final PageSelectionController controller = pageControllerOf(t);
    await selectAllFromController(t);
    expect(builtRows(t), 150);

    controller.selection!.clearSelection();
    await t.pump();
    expect(controller.buildAllRows.value, isFalse);
    await t.pump();
    expect(builtRows(t), lessThan(150));
    await pressCtrlC(t);
    expect(lastCopied, isNull);
  });

  testWidgets('选区组件被过渡门摘掉时开关复位', (t) async {
    await pumpLazyListPage(t, count: 150);
    final PageSelectionController controller = pageControllerOf(t);
    await selectAllFromController(t);
    expect(controller.buildAllRows.value, isTrue);

    final NavigatorState navigator = t.state<NavigatorState>(find.byType(Navigator));
    unawaited(navigator.push<void>(_SlowPageRoute<void>(
      builder: (_) => const Scaffold(body: Text('压上去的页面')),
    )));
    await t.pump();
    await t.pump(const Duration(milliseconds: 200));
    expect(controller.selection, isNull);
    expect(controller.buildAllRows.value, isFalse);
    expect(t.takeException(), isNull);
  });

  testWidgets('过渡期间按全选:什么都不做,不抛异常', (t) async {
    await pumpStaticPage(t, count: 3);
    final PageSelectionController controller = pageControllerOf(t);
    final NavigatorState navigator = t.state<NavigatorState>(find.byType(Navigator));
    unawaited(navigator.push<void>(_SlowPageRoute<void>(
      builder: (_) => const Scaffold(body: Text('压上去的页面')),
    )));
    await t.pump();
    await t.pump(const Duration(milliseconds: 200));
    expect(controller.selection, isNull);
    await controller.selectAll();
    await t.pump();
    expect(controller.buildAllRows.value, isFalse);
    expect(t.takeException(), isNull);
  });

  testWidgets('页面销毁时不抛异常', (t) async {
    await pumpLazyListPage(t, count: 150);
    await selectAllFromController(t);
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: Text('别的页面'))));
    await t.pump();
    expect(t.takeException(), isNull);
  });

  testWidgets('菜单项文字(FR-11)', (t) async {
    int loaded = 150;
    await pumpStaticPage(t, count: 1, selectAllLabel: SelectAllLabel(unit: '笔', loadedCount: () => loaded));
    final PageSelectionController controller = pageControllerOf(t);
    expect(controller.selectAllLabel, '全选已加载的 150 笔');
    // 每次取的时候现算。
    loaded = 200;
    expect(controller.selectAllLabel, '全选已加载的 200 笔');

    await pumpStaticPage(t, count: 1, selectAllLabel: SelectAllLabel(unit: '条', loadedCount: () => 10));
    expect(pageControllerOf(t).selectAllLabel, '全选已加载的 10 条');

    await pumpStaticPage(t, count: 1);
    expect(pageControllerOf(t).selectAllLabel, '全选');
  });

  testWidgets('Ctrl+A 与菜单里的全选走同一个动作(FR-10)', (t) async {
    await pumpLazyListPage(t, count: 50);
    // 焦点在页身里(拖选、右键之后就是这样)。
    pageControllerOf(t).focusNode.requestFocus();
    await t.pump();
    await pressCtrlA(t);
    await t.pump();
    await pressCtrlC(t);
    expect(lastCopied, lines(0, 50));

    // 清掉之后经控制器(菜单项调的就是它)再来一次,结果相同。
    pageControllerOf(t).selection!.clearSelection();
    await t.pump();
    await t.pump();
    await selectAllFromController(t);
    await pressCtrlC(t);
    expect(lastCopied, lines(0, 50));
  });

  testWidgets('全选之后、第二遍还没跑的时候选区被清掉:不会再选回去', (t) async {
    await pumpLazyListPage(t, count: 50);
    final PageSelectionController controller = pageControllerOf(t);
    await controller.selectAll();
    controller.selection!.clearSelection();
    await t.pump();
    await t.pump();
    await t.pump();
    expect(controller.buildAllRows.value, isFalse);
    expect(controller.hasSelection, isFalse);
    expect(t.takeException(), isNull);
  });

  testWidgets('第一帧之后、第二遍之前选区被清掉:第二遍不再选回去', (t) async {
    await pumpLazyListPage(t, count: 50);
    final PageSelectionController controller = pageControllerOf(t);
    await controller.selectAll();
    // 第一帧:行建出来了,第二遍已经排在下一帧的帧末。
    await t.pump();
    controller.selection!.clearSelection();
    await t.pump();
    await t.pump();
    expect(controller.buildAllRows.value, isFalse);
    expect(controller.hasSelection, isFalse);
    expect(t.takeException(), isNull);
  });

  testWidgets('菜单里的全选之后焦点在页身里,接着按 Ctrl+C 复制的是全部已加载的行', (t) async {
    // 焦点原本在页身外面(比如刚点过侧栏)。
    final FocusNode outside = FocusNode();
    addTearDown(outside.dispose);
    installClipboardMock(t);
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(
          children: <Widget>[
            Focus(focusNode: outside, child: const SizedBox(height: 10)),
            Expanded(
              child: PageTextSelection(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[for (int i = 0; i < 5; i++) numberedRow(i)],
                ),
              ),
            ),
          ],
        ),
      ),
    ));
    outside.requestFocus();
    await t.pump();
    expect(primaryFocus, outside);

    await selectAllFromController(t);
    expect(primaryFocus, pageControllerOf(t).focusNode);
    await pressCtrlC(t);
    expect(lastCopied, lines(0, 5));
  });

  testWidgets('焦点在输入框里按 Ctrl+A,只选输入框里的字', (t) async {
    final TextEditingController editing = TextEditingController(text: '备注 abc');
    addTearDown(editing.dispose);
    await pumpStaticPage(t, count: 3, extra: TextField(controller: editing));
    await t.tap(find.byType(TextField));
    await t.pump();
    await pressCtrlA(t);
    expect(editing.selection, const TextSelection(baseOffset: 0, extentOffset: 6));
    await pressCtrlC(t);
    expect(lastCopied, '备注 abc');
    expect(pageControllerOf(t).hasSelection, isFalse);
  });
}
