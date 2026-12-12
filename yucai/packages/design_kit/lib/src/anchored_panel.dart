import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'design_tokens.dart';

/// 锚定浮层:点触发器,在它下方弹出任意内容的面板。
///
/// 锚点、放不下时翻转、全屏屏障、表面色底加阴影都出自这里;[AnchoredMenu]
/// 是它的一层薄壳(面板内容是一列菜单项)。不用 Flutter 自带的 MenuAnchor,
/// 原因见 [AnchoredMenu] 的类注释。F81 新增(交易记录页的范围面板要用),
/// 行菜单、选区菜单也从这里出。
///
/// 面板不出窗(F81 整功能评审 E-Sp-1):放得下哪边放哪边,面板最高到窗口
/// 边(留 [_windowMargin]),再长的内容在面板里滚动。焦点缺省不动;要给
/// 键盘用的面板打开 [focusOnOpen](F81 整功能评审 E-Sp-2、G2-St-1)。
class AnchoredPanel extends StatefulWidget {
  const AnchoredPanel({
    super.key,
    required this.panelBuilder,
    required this.builder,
    this.offset = const Offset(0, 6),
    this.panelWidth = 180,
    this.estimatedHeight = 120,
    this.focusOnOpen = false,
  });

  /// 面板内容;[close] 供面板里的按钮关闭面板。
  final Widget Function(BuildContext context, VoidCallback close) panelBuilder;

  /// 触发器;[toggle] 由组件内部提供(切换开/关)。
  final Widget Function(BuildContext context, VoidCallback toggle) builder;

  /// 面板相对锚点的偏移;向上弹时纵向偏移取反。
  final Offset offset;

  /// 面板的宽度,只用来判断触发器右缘放不放得下(放不下就向左展开)。
  /// 面板本身多宽由 [panelBuilder] 给的内容定。
  final double panelWidth;

  /// 面板高度的估计值,只用来判断下方放不放得下(放不下就向上弹)。
  final double estimatedHeight;

  /// 打开面板时把焦点移进面板:键盘从触发器进得了面板,Tab 在面板里循环,
  /// Esc 收起面板并把焦点还给触发器。缺省不动焦点——行菜单、选区菜单
  /// 照旧(焦点一进面板,页面上的文字选区就没了)。
  final bool focusOnOpen;

  @override
  State<AnchoredPanel> createState() => _AnchoredPanelState();
}

/// 面板离窗口四边至少留这么多。
const double _windowMargin = 12;

class _AnchoredPanelState extends State<AnchoredPanel> {
  final LayerLink _link = LayerLink();
  OverlayEntry? _entry;

  /// 面板自己的焦点作用域:焦点在面板里时 Tab 不出去,Esc 收得到。
  final FocusScopeNode _panelScope =
      FocusScopeNode(debugLabel: 'anchored-panel');

  /// 打开面板之前焦点在哪(只在 [AnchoredPanel.focusOnOpen] 时记);
  /// 收起面板时还回去。
  FocusNode? _previousFocus;

  /// 面板里弹路由级对话框期间为 true:面板不出场(见 [AnchoredPanelScope])。
  bool _hidden = false;

  bool get isOpen => _entry != null;

  void _toggle() => isOpen ? _close() : _open();

  void _open() {
    _close();
    // 屏幕内自适应定位(dev 2026-10-08 反馈:更多菜单显示不完整/超窗):
    //   水平 —— 触发器右缘放不下 panelWidth 时锚点翻转(锚按钮右缘、向左
    //           展开),AppBar/卡片最右的按钮不再伸出窗外;
    //   垂直 —— 下方放不下预估面板高时向上弹(列表底部的菜单不再超出
    //           窗口底)。Leader 层随触发器尺寸,其 RenderBox 即按钮盒。
    var targetAnchor = Alignment.bottomLeft;
    var followerAnchor = Alignment.topLeft;
    var dy = widget.offset.dy;
    // 面板最多多高(到窗口边为止);null = 不限。
    double? maxPanelHeight;
    final box = context.findRenderObject();
    if (box is RenderBox && box.attached) {
      final origin = box.localToGlobal(Offset.zero);
      final size = MediaQuery.of(context).size;
      if (origin.dx + widget.panelWidth > size.width - 12) {
        targetAnchor = Alignment.bottomRight;
        followerAnchor = Alignment.topRight;
      }
      // F81(整功能评审 E-Sp-1):上下各能放多高(面板顶、底离窗口边留
      // [_windowMargin])。
      final below =
          size.height - _windowMargin - (origin.dy + box.size.height + dy);
      final above = origin.dy - _windowMargin - dy;
      final estHeight = widget.estimatedHeight;
      var upward =
          origin.dy + box.size.height + estHeight > size.height - 12;
      // 上下都放不下:哪边宽裕放哪边(原先一律向上弹,顶边伸出窗外)。
      if (upward && above < estHeight && above < below) upward = false;
      if (upward) {
        targetAnchor = targetAnchor == Alignment.bottomLeft
            ? Alignment.topLeft
            : Alignment.topRight;
        followerAnchor = followerAnchor == Alignment.topLeft
            ? Alignment.bottomLeft
            : Alignment.bottomRight;
        dy = -dy;
      }
      // F81(整功能评审 E-Sp-1):面板最高到窗口边,再长的内容在面板里
      // 滚动(估计高度估小了、或者上下都放不下时不再伸出窗外)。留白
      // 连一个按钮都不到时不限——限了比伸出去更没法用。
      final room = upward ? above : below;
      if (room >= 48) maxPanelHeight = room;
    }
    // 焦点要移进面板的话,记下现在在哪,收起时还回去。
    _previousFocus =
        widget.focusOnOpen ? FocusManager.instance.primaryFocus : null;
    _entry = OverlayEntry(
      builder: (_) => Offstage(
        offstage: _hidden,
        child: Stack(children: [
          // 全屏点击屏障:点面板外任意处关闭(含滚动/拖动)。
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: _close,
              onPanUpdate: (_) => _close(),
            ),
          ),
          CompositedTransformFollower(
            link: _link,
            targetAnchor: targetAnchor,
            followerAnchor: followerAnchor,
            offset: Offset(widget.offset.dx, dy),
            child: ConstrainedBox(
              constraints: maxPanelHeight == null
                  ? const BoxConstraints()
                  : BoxConstraints(maxHeight: maxPanelHeight!),
              child: FocusScope(
                node: _panelScope,
                child: CallbackShortcuts(
                  // Esc 收起面板。只有焦点在面板里才收得到——行菜单、
                  // 选区菜单的焦点在触发器上,照旧不响应。
                  bindings: {
                    const SingleActivator(LogicalKeyboardKey.escape): _close,
                  },
                  child: FocusTraversalGroup(
                    policy: ReadingOrderTraversalPolicy(),
                    child: Material(
                      // designTokens(带兜底)而非裸 extension!:Overlay 构建用的
                      // State context 在裸 MaterialApp 测试下没有注入,裸 `!` 会崩
                      // (生产恒注入不受影响)。
                      color: context.designTokens.surface,
                      elevation: 6,
                      // 黑阴影豁免(见 popupMenuStyle 注释,同值同口径)。
                      shadowColor: const Color(0x1F000000),
                      borderRadius: BorderRadius.circular(10),
                      child: SingleChildScrollView(
                        child: AnchoredPanelScope(
                          onPush: _push,
                          child: widget.panelBuilder(context, _close),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ]),
      ),
    );
    Overlay.of(context, rootOverlay: true).insert(_entry!);
    if (widget.focusOnOpen) {
      // F81(整功能评审 E-Sp-2、G2-St-1):面板这一帧还没建好,下一帧之后
      // 再把焦点移进去。Focus 的 autofocus 在上层作用域已经有焦点时
      // 不会生效(焦点在触发器上),所以要显式请求;再按阅读顺序走到第一个
      // 控件(作用域自己拿着焦点的话,看不出来焦点在面板的哪里)。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !isOpen) return;
        _panelScope.requestFocus();
        _panelScope.nextFocus();
      });
    }
  }

  void _close() {
    _entry?.remove();
    _entry = null;
    // 焦点还在面板里(键盘打开的,或者点在屏障上收起的):还给打开之前的
    // 那一个,通常是触发器。那个节点已经不在树上的话就不动。
    final previous = _previousFocus;
    _previousFocus = null;
    if (previous == null || !_panelScope.hasFocus) return;
    if (previous.context != null && previous.canRequestFocus) {
      previous.requestFocus();
    }
  }

  Future<T?> _push<T>(Route<T> route) async {
    final navigator = Navigator.of(context, rootNavigator: true);
    // 已经退场(对话框里又弹对话框):直接弹。
    if (_hidden) return navigator.push(route);
    _hidden = true;
    _entry?.markNeedsBuild();
    try {
      return await navigator.push(route);
    } finally {
      // 对话框关掉之后面板回来;期间面板被关掉的话就没有什么要回来的。
      _hidden = false;
      _entry?.markNeedsBuild();
    }
  }

  @override
  void dispose() {
    _close();
    _panelScope.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return CompositedTransformTarget(
      link: _link,
      child: widget.builder(context, _toggle),
    );
  }
}

/// 面板里的内容用它「在面板之上弹一个路由级对话框」。
///
/// 面板是直接插进覆盖层的条目。导航器重排覆盖层的时候,不在它路由清单里
/// 的条目一律留在最上面(SDK `OverlayState.rearrange` 的约定)——所以面板
/// 开着时直接 push 对话框,对话框会排在面板和它的全屏屏障之下,点不到。
/// [push] 在面板里时先让面板退场(只是不出场,内容与状态都在),对话框
/// 关掉之后面板再回来;不在面板里时就是一次普通的 push(弹到根导航)。
class AnchoredPanelScope extends InheritedWidget {
  const AnchoredPanelScope({
    super.key,
    required this.onPush,
    required super.child,
  });

  final Future<T?> Function<T>(Route<T> route) onPush;

  /// 见类注释。
  static Future<T?> push<T>(BuildContext context, Route<T> route) {
    final scope = context.getInheritedWidgetOfExactType<AnchoredPanelScope>();
    if (scope == null) {
      return Navigator.of(context, rootNavigator: true).push(route);
    }
    return scope.onPush(route);
  }

  @override
  bool updateShouldNotify(AnchoredPanelScope oldWidget) =>
      onPush != oldWidget.onPush;
}
