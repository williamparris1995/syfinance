import 'package:flutter/material.dart';

import 'design_tokens.dart';

/// 锚定浮层:点触发器,在它下方弹出任意内容的面板。
///
/// 锚点、放不下时翻转、全屏屏障、表面色底加阴影都出自这里;[AnchoredMenu]
/// 是它的一层薄壳(面板内容是一列菜单项)。不用 Flutter 自带的 MenuAnchor,
/// 原因见 [AnchoredMenu] 的类注释。
class AnchoredPanel extends StatefulWidget {
  const AnchoredPanel({
    super.key,
    required this.panelBuilder,
    required this.builder,
    this.offset = const Offset(0, 6),
    this.panelWidth = 180,
    this.estimatedHeight = 120,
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

  @override
  State<AnchoredPanel> createState() => _AnchoredPanelState();
}

class _AnchoredPanelState extends State<AnchoredPanel> {
  final LayerLink _link = LayerLink();
  OverlayEntry? _entry;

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
    final box = context.findRenderObject();
    if (box is RenderBox && box.attached) {
      final origin = box.localToGlobal(Offset.zero);
      final size = MediaQuery.of(context).size;
      if (origin.dx + widget.panelWidth > size.width - 12) {
        targetAnchor = Alignment.bottomRight;
        followerAnchor = Alignment.topRight;
      }
      final estHeight = widget.estimatedHeight;
      if (origin.dy + box.size.height + estHeight > size.height - 12) {
        targetAnchor = targetAnchor == Alignment.bottomLeft
            ? Alignment.topLeft
            : Alignment.topRight;
        followerAnchor = followerAnchor == Alignment.topLeft
            ? Alignment.bottomLeft
            : Alignment.bottomRight;
        dy = -dy;
      }
    }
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
            child: Material(
              // designTokens(带兜底)而非裸 extension!:Overlay 构建用的
              // State context 在裸 MaterialApp 测试下没有注入,裸 `!` 会崩
              // (生产恒注入不受影响)。
              color: context.designTokens.surface,
              elevation: 6,
              // 黑阴影豁免(见 popupMenuStyle 注释,同值同口径)。
              shadowColor: const Color(0x1F000000),
              borderRadius: BorderRadius.circular(10),
              child: AnchoredPanelScope(
                onPush: _push,
                child: widget.panelBuilder(context, _close),
              ),
            ),
          ),
        ]),
      ),
    );
    Overlay.of(context, rootOverlay: true).insert(_entry!);
  }

  void _close() {
    _entry?.remove();
    _entry = null;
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
