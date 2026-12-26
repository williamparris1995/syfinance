// F81 新增。AnchoredPanel:点触发器在它下方弹出任意内容的面板。AnchoredMenu
// 的锚点、放不下时翻转、全屏屏障都搬到了这里,这里钉住它们对新组件也成立;
// 以及面板里弹路由级对话框时面板要退场(否则对话框被面板的屏障盖住)。
import 'package:design_kit/design_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

/// 面板:宽 200,里面 [buttons] 枚按钮(调 close);[withDialog] 时再加一枚
/// 在面板之上弹对话框的按钮。高度不给就是内容的高度(按钮 48 高一排,顶上
/// 留 32 给内容);给了就是那么高,内容占剩下的地方。
Widget _panel(VoidCallback? onButton,
        {bool withDialog = false, int buttons = 1, double? height}) =>
    SizedBox(
      key: _panelKey,
      width: 200,
      height: height ?? (withDialog ? 116 : 48 * buttons + 32),
      child: Column(children: [
        const Expanded(
          child: Align(
            alignment: Alignment.topLeft,
            child: Text('面板内容'),
          ),
        ),
        for (var i = 1; i <= buttons; i++)
          TextButton(
            onPressed: onButton,
            child: Text(buttons == 1 ? '面板里的按钮' : '面板按钮 $i'),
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

/// 面板本体(Material)的矩形。限高之后内容比它高,量面板要量它。
Finder _panelSurface(WidgetTester t) =>
    find.ancestor(of: find.byKey(_panelKey), matching: find.byType(Material));

/// 面板里那个滚动层(内容比限高更长时才滚得动;放得下时也在,只是滚不动)。
Finder _panelScroll(WidgetTester t) => find.descendant(
    of: _panelSurface(t), matching: find.byType(Scrollable));

/// 挂起来,返回触发器的焦点节点。
Future<FocusNode> _pumpPanel(
  WidgetTester t, {
  Size win = const Size(800, 600),
  Alignment alignment = Alignment.center,
  EdgeInsets padding = EdgeInsets.zero,
  double panelWidth = 240,
  double estimatedHeight = 100,
  double? panelHeight,
  int buttons = 1,
  VoidCallback? onButton,
  bool withDialog = false,
  bool focusOnOpen = false,
}) async {
  t.view.physicalSize = win;
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  final triggerFocus = FocusNode(debugLabel: 'trigger');
  addTearDown(triggerFocus.dispose);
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
            focusOnOpen: focusOnOpen,
            panelBuilder: (context, close) => _panel(() {
              onButton?.call();
              close();
            },
                withDialog: withDialog,
                buttons: buttons,
                height: panelHeight),
            builder: (_, toggle) => IconButton(
              key: _triggerKey,
              tooltip: '打开面板',
              focusNode: triggerFocus,
              icon: const Icon(Icons.expand_more),
              onPressed: toggle,
            ),
          ),
        ),
      ),
    ),
  ));
  await t.pumpAndSettle();
  return triggerFocus;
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

  // ───────── 面板不出窗(F81 整功能评审 E-Sp-1)─────────
  // 放得下哪边放哪边;面板最高到窗口边(留 12),再长的内容在面板里滚动。
  // 触发器(IconButton)高 48。
  group('面板不出窗', () {
    testWidgets('上下都放不下、上方宽裕:向上弹,顶边不出窗,内容在面板里滚动',
        (t) async {
      // 窗高 500,触发器顶边在 230:下方 500−12−(230+48)=210,上方 230−12=218;
      // 估计高度 330 两边都放不下,面板真有 400 高。
      await _pumpPanel(
        t,
        win: const Size(800, 500),
        alignment: Alignment.topLeft,
        padding: const EdgeInsets.only(left: 40, top: 230),
        estimatedHeight: 330,
        panelHeight: 400,
      );
      final r = await _open(t);
      final surface = t.getRect(_panelSurface(t));

      expect(surface.bottom, moreOrLessEquals(r.trigger.top, epsilon: 0.5),
          reason: '向上弹(上方宽裕)');
      expect(surface.top, greaterThanOrEqualTo(12 - 0.5), reason: '顶边不出窗');
      expect(surface.height, lessThanOrEqualTo(218 + 0.5));
      expect(_panelScroll(t), findsOneWidget);
    });

    testWidgets('上下都放不下、下方宽裕:向下弹,底边不出窗', (t) async {
      // 触发器顶边在 180:下方 500−12−(180+48)=260,上方 180−12=168。
      await _pumpPanel(
        t,
        win: const Size(800, 500),
        alignment: Alignment.topLeft,
        padding: const EdgeInsets.only(left: 40, top: 180),
        estimatedHeight: 330,
        panelHeight: 400,
      );
      final r = await _open(t);
      final surface = t.getRect(_panelSurface(t));

      expect(surface.top,
          moreOrLessEquals(r.trigger.top + r.trigger.height, epsilon: 0.5),
          reason: '向下弹(下方宽裕)');
      expect(surface.bottom, lessThanOrEqualTo(500 - 12 + 0.5),
          reason: '底边不出窗');
      expect(surface.height, lessThanOrEqualTo(260 + 0.5));
    });

    testWidgets('估计高度说放得下、面板其实更高:照样不出窗', (t) async {
      // 触发器顶边在 100:估计高度 100 说下方放得下,面板真有 400 高,
      // 下方只有 500−12−(100+48)=340。
      await _pumpPanel(
        t,
        win: const Size(800, 500),
        alignment: Alignment.topLeft,
        padding: const EdgeInsets.only(left: 40, top: 100),
        estimatedHeight: 100,
        panelHeight: 400,
      );
      final r = await _open(t);
      final surface = t.getRect(_panelSurface(t));

      expect(surface.top,
          moreOrLessEquals(r.trigger.top + r.trigger.height, epsilon: 0.5),
          reason: '按估计向下弹');
      expect(surface.bottom, lessThanOrEqualTo(500 - 12 + 0.5),
          reason: '底边不出窗');
    });

    testWidgets('放得下时面板照内容的高度,没有被限高', (t) async {
      // 触发器居中(顶边 276):下方 600−12−324=264,面板 120 高放得下。
      await _pumpPanel(t, panelHeight: 120);
      await _open(t);

      expect(t.getSize(_panelSurface(t)).height, 120);
    });
  });

  // ───────── 键盘(F81 整功能评审 E-Sp-2、G2-St-1)─────────
  // 打开了 focusOnOpen 的面板:打开后焦点进面板,Tab 在面板里循环,Esc 收起
  // 并把焦点还给触发器。缺省不打开它的面板(行菜单、选区菜单)焦点照旧不动。
  group('键盘', () {
    // 把焦点放在触发器上,按回车打开面板。
    Future<FocusNode> openByKeyboard(WidgetTester t,
        {int buttons = 1}) async {
      final trigger =
          await _pumpPanel(t, focusOnOpen: true, buttons: buttons);
      trigger.requestFocus();
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pumpAndSettle();
      expect(find.byKey(_panelKey), findsOneWidget, reason: '回车打开面板');
      return trigger;
    }

    testWidgets('回车打开后焦点进面板;Esc 收起,焦点回到触发器', (t) async {
      final trigger = await openByKeyboard(t);
      final scope = FocusScope.of(t.element(find.text('面板内容')));
      expect(scope.hasFocus, isTrue, reason: '焦点在面板里');
      expect(scope.focusedChild, isNotNull, reason: '落在面板里的控件上');
      expect(Focus.of(t.element(find.text('面板里的按钮'))).hasPrimaryFocus,
          isTrue);

      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();

      expect(find.byKey(_panelKey), findsNothing, reason: 'Esc 收起面板');
      expect(trigger.hasPrimaryFocus, isTrue, reason: '焦点回到触发器');
    });

    testWidgets('Tab 在面板里循环:最后一个控件之后回到第一个', (t) async {
      await openByKeyboard(t, buttons: 3);
      final scope = FocusScope.of(t.element(find.text('面板内容')));
      final first = FocusManager.instance.primaryFocus!;
      final seen = <FocusNode>{};
      for (var i = 0; i < 3; i++) {
        final f = FocusManager.instance.primaryFocus!;
        expect(f.nearestScope, same(scope),
            reason: '第 $i 次 Tab 之后焦点还在面板里');
        seen.add(f);
        await t.sendKeyEvent(LogicalKeyboardKey.tab);
        await t.pump();
      }
      expect(seen, hasLength(3));
      expect(FocusManager.instance.primaryFocus, same(first),
          reason: '回到第一个');
    });

    testWidgets('点面板外收起:焦点也回到触发器', (t) async {
      final trigger = await openByKeyboard(t);

      await t.tapAt(const Offset(40, 40));
      await t.pumpAndSettle();

      expect(find.byKey(_panelKey), findsNothing);
      expect(trigger.hasPrimaryFocus, isTrue);
    });

    testWidgets('面板里的按钮收起面板:焦点回到触发器', (t) async {
      final trigger = await openByKeyboard(t);

      await t.tap(find.text('面板里的按钮'));
      await t.pumpAndSettle();

      expect(find.byKey(_panelKey), findsNothing);
      expect(trigger.hasPrimaryFocus, isTrue);
    });

    testWidgets('打开之前焦点在导航器之外的控件上(如侧栏的一项):鼠标点开、收起之后回到那一个',
        (t) async {
      final shellFocus = FocusNode(debugLabel: 'shell');
      addTearDown(shellFocus.dispose);
      // builder 里的东西在导航器之外(应用的侧栏就是这样挂的)。
      await t.pumpWidget(MaterialApp(
        builder: (context, child) => Row(children: [
          Focus(
            focusNode: shellFocus,
            child: const SizedBox(width: 20, height: 20),
          ),
          Expanded(child: child!),
        ]),
        home: Scaffold(
          body: Center(
            child: AnchoredPanel(
              offset: Offset.zero,
              focusOnOpen: true,
              panelBuilder: (context, close) => _panel(close),
              builder: (_, toggle) => IconButton(
                tooltip: '打开面板',
                icon: const Icon(Icons.expand_more),
                onPressed: toggle,
              ),
            ),
          ),
        ),
      ));
      await t.pumpAndSettle();
      shellFocus.requestFocus();
      await t.pump();

      // 鼠标点触发器打开,再点面板外收起。
      await t.tap(find.byTooltip('打开面板'));
      await t.pumpAndSettle();
      expect(find.byKey(_panelKey), findsOneWidget);
      expect(shellFocus.hasPrimaryFocus, isFalse, reason: '焦点进了面板');
      await t.tapAt(const Offset(40, 40));
      await t.pumpAndSettle();

      expect(find.byKey(_panelKey), findsNothing);
      expect(shellFocus.hasPrimaryFocus, isTrue,
          reason: '焦点回到打开之前的那一个,不是页面里的哪个控件');
    });

    testWidgets('缺省不动焦点:打开之后焦点还在触发器上,Esc 也不收(行菜单、选区菜单照旧)',
        (t) async {
      final trigger = await _pumpPanel(t);
      trigger.requestFocus();
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pumpAndSettle();
      expect(find.byKey(_panelKey), findsOneWidget);
      expect(trigger.hasPrimaryFocus, isTrue, reason: '焦点没有进面板');

      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(find.byKey(_panelKey), findsOneWidget,
          reason: '焦点不在面板里,Esc 收不到');
    });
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
