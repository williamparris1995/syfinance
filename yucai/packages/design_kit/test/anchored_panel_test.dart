// AnchoredPanel:点触发器在它下方弹出任意内容的面板。AnchoredMenu 的锚点、
// 放不下时翻转、全屏屏障都搬到了这里,这里钉住它们对新组件也成立;
// 以及面板里弹路由级对话框时面板要退场(否则对话框被面板的屏障盖住)。
import 'package:design_kit/design_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _panelKey = ValueKey('panel');

/// 触发器本体——锚点盒子就是它,量位置要量它(IconButton 内部的提示层比它小)。
const _triggerKey = ValueKey('trigger');

/// 一枚路由级对话框:里面一枚按钮,点它关掉对话框。
Widget _dialog(BuildContext context) => AlertDialog(
      content: const Text('对话框内容'),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('关掉对话框'),
        ),
      ],
    );

/// 面板:宽 200,里面一枚按钮(调 close);[withDialog] 时再加一枚在面板
/// 之上弹对话框的按钮。
Widget _panel(VoidCallback? onButton, {bool withDialog = false}) => SizedBox(
      key: _panelKey,
      width: 200,
      height: withDialog ? 116 : 80,
      child: Column(children: [
        const Text('面板内容'),
        TextButton(
          onPressed: () {
            onButton?.call();
          },
          child: const Text('面板里的按钮'),
        ),
        if (withDialog)
          // 用按钮自己的 context:它挂在面板作用域之下(panelBuilder 收到的
          // 那个 context 是面板外层的,查不到作用域)。
          Builder(
            builder: (context) => TextButton(
              onPressed: () => AnchoredPanelScope.push(
                context,
                DialogRoute<void>(context: context, builder: _dialog),
              ),
              child: const Text('面板里弹对话框'),
            ),
          ),
      ]),
    );

/// 面板不出场:还挂在树上(内容与状态都在),但不在台上。
void _expectPanelOffstage(WidgetTester t) {
  expect(find.byKey(_panelKey), findsNothing, reason: '不出场');
  expect(find.byKey(_panelKey, skipOffstage: false), findsOneWidget,
      reason: '还挂着');
}

Future<void> _pumpPanel(
  WidgetTester t, {
  Size win = const Size(800, 600),
  Alignment alignment = Alignment.center,
  EdgeInsets padding = EdgeInsets.zero,
  double panelWidth = 240,
  double estimatedHeight = 100,
  VoidCallback? onButton,
  bool withDialog = false,
}) async {
  t.view.physicalSize = win;
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  await t.pumpWidget(MaterialApp(
    home: Scaffold(
      body: Align(
        alignment: alignment,
        child: Padding(
          padding: padding,
          child: AnchoredPanel(
            offset: Offset.zero,
            panelWidth: panelWidth,
            estimatedHeight: estimatedHeight,
            panelBuilder: (context, close) => _panel(() {
              onButton?.call();
              close();
            }, withDialog: withDialog),
            builder: (_, toggle) => IconButton(
              key: _triggerKey,
              tooltip: '打开面板',
              icon: const Icon(Icons.expand_more),
              onPressed: toggle,
            ),
          ),
        ),
      ),
    ),
  ));
  await t.pumpAndSettle();
}

Future<({Rect panel, Rect trigger})> _open(WidgetTester t) async {
  await t.tap(find.byTooltip('打开面板'));
  await t.pumpAndSettle();
  return (
    panel: t.getRect(find.byKey(_panelKey)),
    trigger: t.getRect(find.byKey(_triggerKey)),
  );
}

void main() {
  testWidgets('点触发器在它下方弹出面板,左缘对齐;点面板外关闭', (t) async {
    await _pumpPanel(t);
    expect(find.byKey(_panelKey), findsNothing);

    final r = await _open(t);
    expect(find.byKey(_panelKey), findsOneWidget);
    expect(r.panel.top, moreOrLessEquals(r.trigger.top + r.trigger.height,
        epsilon: 0.5), reason: '面板顶边贴着触发器底边');
    expect(r.panel.left, moreOrLessEquals(r.trigger.left, epsilon: 0.5),
        reason: '面板左缘对齐触发器左缘');

    await t.tapAt(const Offset(40, 40));
    await t.pumpAndSettle();
    expect(find.byKey(_panelKey), findsNothing);
  });

  testWidgets('面板里调 close 关闭', (t) async {
    var pressed = 0;
    await _pumpPanel(t, onButton: () => pressed++);
    await _open(t);

    await t.tap(find.text('面板里的按钮'));
    await t.pumpAndSettle();

    expect(pressed, 1);
    expect(find.byKey(_panelKey), findsNothing);
  });

  testWidgets('面板打开时再点触发器的位置:收起', (t) async {
    await _pumpPanel(t);
    await _open(t);
    expect(find.byKey(_panelKey), findsOneWidget);

    await t.tap(find.byTooltip('打开面板'));
    await t.pumpAndSettle();
    expect(find.byKey(_panelKey), findsNothing);
  });

  testWidgets('右缘放不下:向左展开,面板右缘对齐触发器右缘', (t) async {
    // 触发器左缘在 570:按 panelWidth(240)算右边放不下,向左展开。
    await _pumpPanel(
      t,
      alignment: Alignment.topLeft,
      padding: const EdgeInsets.only(left: 570, top: 40),
    );
    final r = await _open(t);

    expect(r.panel.right, moreOrLessEquals(r.trigger.right, epsilon: 0.5),
        reason: '向左展开');
    expect(r.panel.right, lessThanOrEqualTo(800), reason: '完整在窗内');
  });

  testWidgets('右缘放得下:不翻转——判断用的是 panelWidth,不是面板的真实宽度',
      (t) async {
    // 同一个位置,panelWidth 给 100:右边放得下,照常向右展开。
    await _pumpPanel(
      t,
      alignment: Alignment.topLeft,
      padding: const EdgeInsets.only(left: 570, top: 40),
      panelWidth: 100,
    );
    final r = await _open(t);

    expect(r.panel.left, moreOrLessEquals(r.trigger.left, epsilon: 0.5),
        reason: '没有翻转');
  });

  testWidgets('底缘放不下:向上弹,面板底边贴着触发器顶边', (t) async {
    // 触发器底边离窗底 100:按 estimatedHeight(100)算下方放不下,向上弹。
    await _pumpPanel(
      t,
      alignment: Alignment.bottomCenter,
      padding: const EdgeInsets.only(bottom: 100),
    );
    final r = await _open(t);

    expect(r.panel.bottom,
        moreOrLessEquals(r.trigger.top, epsilon: 0.5), reason: '向上弹');
    expect(r.panel.bottom, lessThanOrEqualTo(600), reason: '完整在窗内');
  });

  testWidgets('按估计高度放得下:不向上弹——判断用的是 estimatedHeight',
      (t) async {
    // 同一个位置,估计高度给 20:按估计放得下,照常向下展开。
    await _pumpPanel(
      t,
      alignment: Alignment.bottomCenter,
      padding: const EdgeInsets.only(bottom: 100),
      estimatedHeight: 20,
    );
    final r = await _open(t);

    expect(r.panel.top,
        moreOrLessEquals(r.trigger.top + r.trigger.height, epsilon: 0.5),
        reason: '没有向上弹');
  });

  group('面板里弹路由级对话框', () {
    setUp(() {
      // 对话框要是被面板的屏障挡住,点上去会没打中——让这种没打中直接判失败。
      WidgetController.hitTestWarningShouldBeFatal = true;
      addTearDown(() => WidgetController.hitTestWarningShouldBeFatal = false);
    });

    testWidgets('弹的时候面板不出场,对话框点得到;关掉之后面板回来、没被关掉',
        (t) async {
      await _pumpPanel(t, withDialog: true);
      await _open(t);
      expect(find.byKey(_panelKey), findsOneWidget);

      await t.tap(find.text('面板里弹对话框'));
      await t.pumpAndSettle();

      expect(find.text('对话框内容'), findsOneWidget);
      _expectPanelOffstage(t);

      await t.tap(find.text('关掉对话框'));
      await t.pumpAndSettle();

      expect(find.text('对话框内容'), findsNothing);
      expect(find.text('面板内容'), findsOneWidget, reason: '面板回来了、没有被关掉');
    });

    testWidgets('关掉对话框之后面板照常可用:里面的按钮还能关它', (t) async {
      await _pumpPanel(t, withDialog: true);
      await _open(t);
      await t.tap(find.text('面板里弹对话框'));
      await t.pumpAndSettle();
      await t.tap(find.text('关掉对话框'));
      await t.pumpAndSettle();

      await t.tap(find.text('面板里的按钮'));
      await t.pumpAndSettle();

      expect(find.byKey(_panelKey), findsNothing);
    });

    testWidgets('不在面板里:就是一次普通的 push', (t) async {
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => AnchoredPanelScope.push(
                context,
                DialogRoute<void>(context: context, builder: _dialog),
              ),
              child: const Text('弹对话框'),
            ),
          ),
        ),
      ));
      await t.pumpAndSettle();

      await t.tap(find.text('弹对话框'));
      await t.pumpAndSettle();

      expect(find.text('对话框内容'), findsOneWidget);
    });
  });
}
