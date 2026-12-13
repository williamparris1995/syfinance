/// 反馈1b:桌面右键场景菜单(共享组件)。
///
/// [ContextMenuRegion] 包住目标面(交易行/账户卡)。两条路:
///  - 外面没有右键菜单宿主([ContextMenuRegionHostScope]):行内自己挂右键手势,
///    鼠标右键按下([GestureDetector.onSecondaryTapDown])即在该位置弹菜单。
///  - 外面有宿主(F82):行内不挂手势,只把自己登记给宿主,右键落下的位置由
///    宿主统一裁决(宿主按 [ContextMenuRegionEntry.itemsAt] 取这一块的菜单项)。
///
/// 项数据复用 [MenuItemData](图标/文案/destructive 语义色),渲染走 [showMenu]
/// (自动钳制于窗口内,免手算翻转)+ design-v2 语义令牌(零裸色);两条路都经
/// [showContextMenuAt]。
///
/// 定位注意(F5 前车之鉴,同 accounts_page._showQuickMenu):**必须
/// useRootNavigator: true + 根 Overlay 尺寸** —— 分支 Navigator 的
/// Overlay 原点被侧栏+顶栏偏移,菜单会整体飞位;锚点取本次手势的
///即时 globalPosition,禁用跨触发缓存。
///
/// 作用域(反馈1b 任务书钉死):只挂两类先例面 —— 交易记录行与账户卡;
/// 不铺开全 app。左键交互不受影响(onSecondaryTapDown 只认右键,
/// 不进主键手势竞技场)。
///
/// [ContextMenuRegion.itemsOverrideFor]:挂载区可以按落点换一组菜单项
/// (例:落点在选中的文字上时弹选区菜单);不传时行为与原来相同。
library;

import 'package:flutter/material.dart';

import 'anchored_menu.dart';
import 'design_tokens.dart';

/// 右键菜单宿主:页面上统一裁决右键的那一层(F82)。
///
/// 挂载区把自己登记给宿主;右键落下的位置由宿主判断该弹哪一组菜单项。
abstract interface class ContextMenuRegionHost {
  void registerMenuRegion(ContextMenuRegionEntry entry);

  void unregisterMenuRegion(ContextMenuRegionEntry entry);
}

/// 一个右键挂载区:范围,以及给定落点时该弹的菜单项。
///
/// 范围到用到时才算:登记的时候这一块还没有排版,滚动之后范围也会变。
class ContextMenuRegionEntry {
  const ContextMenuRegionEntry({
    required this.rect,
    required this.itemsAt,
  });

  /// 这一块在窗口里的范围。
  final Rect Function() rect;

  /// 落在这个位置(窗口坐标)上时该弹的菜单项。
  final List<MenuItemData> Function(Offset globalPosition) itemsAt;
}

/// 把宿主交给下面的 [ContextMenuRegion]。
class ContextMenuRegionHostScope extends InheritedWidget {
  const ContextMenuRegionHostScope({
    super.key,
    required this.host,
    required super.child,
  });

  final ContextMenuRegionHost host;

  static ContextMenuRegionHost? maybeOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<ContextMenuRegionHostScope>()
          ?.host;

  @override
  bool updateShouldNotify(ContextMenuRegionHostScope oldWidget) =>
      !identical(oldWidget.host, host);
}

/// 在指针的位置弹菜单;有宿主和没有宿主两条路共用。菜单项为空时什么都不弹。
///
/// [requestFocus] 为假时菜单不抢焦点(键盘的方向键、回车、Esc 因此不作用于这个
/// 菜单):选区组件一失去焦点就会清掉选区,「复制选中文字」的菜单必须这样弹。
Future<void> showContextMenuAt(
  BuildContext context,
  Offset position,
  List<MenuItemData> menuItems, {
  bool requestFocus = true,
}) async {
  if (menuItems.isEmpty) return;
  // 根 Overlay:窗口坐标系(分支 Overlay 原点被 chrome 偏移,F5 教训)。
  final overlay = Overlay.of(context, rootOverlay: true)
      .context
      .findRenderObject() as RenderBox;
  final t = context.designTokens;
  final String? selected = await showMenu<String>(
    context: context,
    useRootNavigator: true,
    requestFocus: requestFocus,
    position: RelativeRect.fromLTRB(
      position.dx,
      position.dy,
      overlay.size.width - position.dx,
      overlay.size.height - position.dy,
    ),
    // design-v2 令牌:菜单面走主题 popupMenuTheme(AppTheme 配好
    // surface/圆角/黑阴影豁免);项内图标/文案色全部 context.designTokens
    // 语义令牌(零裸色)。
    items: [
      for (final item in menuItems)
        PopupMenuItem<String>(
          value: item.label,
          enabled: item.enabled,
          child: Row(children: [
            Icon(item.icon,
                size: 15,
                color: item.enabled
                    ? (item.destructive ? t.negative : t.fg)
                    : t.muted),
            const SizedBox(width: 10),
            Text(item.label,
                style: TextStyle(
                  fontSize: 13.5,
                  color: item.enabled
                      ? (item.destructive ? t.negative : t.fg)
                      : t.muted,
                )),
          ]),
        ),
    ],
  );
  if (selected == null) return;
  menuItems
      .firstWhere((i) => i.label == selected && i.enabled)
      .onTap
      ?.call();
}

/// 右键场景菜单挂载区:右键在指针处弹出 [items]。
///
/// 外面有宿主时不挂手势,把自己登记给宿主(见这个文件的头注)。
class ContextMenuRegion extends StatefulWidget {
  const ContextMenuRegion({
    super.key,
    required this.child,
    required this.items,
    this.itemsOverrideFor,
  });

  final Widget child;

  /// 菜单项;为空数组且没有 [itemsOverrideFor] 时不登记也不挂手势(右键无
  /// 菜单的面零扰动)。
  final List<MenuItemData> items;

  /// 右键落下时先问它:返回非空列表就弹这一组,返回 null 或空列表弹
  /// [items]。不传时走原来的代码路径。
  final List<MenuItemData>? Function(Offset globalPosition)? itemsOverrideFor;

  @override
  State<ContextMenuRegion> createState() => _ContextMenuRegionState();
}

class _ContextMenuRegionState extends State<ContextMenuRegion> {
  /// 上面现在的宿主;没有宿主时 null。
  ContextMenuRegionHost? _host;

  /// 登记给的那个宿主,以及登记上去的挂载区;没有登记时都是 null。
  ContextMenuRegionHost? _registeredHost;
  ContextMenuRegionEntry? _entry;

  bool get _hasMenu =>
      widget.items.isNotEmpty || widget.itemsOverrideFor != null;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _host = ContextMenuRegionHostScope.maybeOf(context);
    _syncRegistration();
  }

  @override
  void didUpdateWidget(ContextMenuRegion oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncRegistration();
  }

  @override
  void dispose() {
    _unregister();
    super.dispose();
  }

  /// 宿主或者「有没有菜单」变了,登记跟着变。菜单项本身换了不用重新登记:
  /// 挂载区每次都从部件上现取。
  void _syncRegistration() {
    final ContextMenuRegionHost? host = _host;
    if (_entry == null) {
      if (host != null && _hasMenu) _register(host);
      return;
    }
    if (identical(_registeredHost, host) && _hasMenu) return;
    _unregister();
    if (host != null && _hasMenu) _register(host);
  }

  void _register(ContextMenuRegionHost host) {
    final ContextMenuRegionEntry entry =
        ContextMenuRegionEntry(rect: _rect, itemsAt: _itemsAt);
    _entry = entry;
    _registeredHost = host;
    host.registerMenuRegion(entry);
  }

  void _unregister() {
    final ContextMenuRegionEntry? entry = _entry;
    if (entry == null) return;
    _entry = null;
    _registeredHost?.unregisterMenuRegion(entry);
    _registeredHost = null;
  }

  /// 这一块在窗口里的范围;还没有排版时是空的。
  Rect _rect() {
    final RenderObject? box = context.findRenderObject();
    if (box is RenderBox && box.hasSize) {
      return box.localToGlobal(Offset.zero) & box.size;
    }
    return Rect.zero;
  }

  List<MenuItemData> _itemsAt(Offset globalPosition) {
    final override = widget.itemsOverrideFor?.call(globalPosition);
    return override == null || override.isEmpty ? widget.items : override;
  }

  @override
  Widget build(BuildContext context) {
    if (!_hasMenu || _host != null) return widget.child;
    return GestureDetector(
      // translucent:子树(行的 InkWell/卡片手势)照常命中,本层只添
      // 右键识别;不进主键竞技场 → 行点击/悬停既有测试零扰动。
      behavior: HitTestBehavior.translucent,
      onSecondaryTapDown: (TapDownDetails details) => showContextMenuAt(
        context,
        details.globalPosition,
        _itemsAt(details.globalPosition),
      ),
      child: widget.child,
    );
  }
}
