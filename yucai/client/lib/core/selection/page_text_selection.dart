/// F82 页面级组件(design.md 的 L1):每个内容页的页身外面套一层。
///
/// 从外到里:范围(把控制器交给下面的登记处、标记和右键挂载区)→ 过渡门(选区
/// 组件带着控制器的焦点节点和键)→ 可建完的开关 → 页面根部的登记处 → 页面
/// 的内容。控制器由本部件创建和销毁;过渡门把选区组件摘掉又挂回来的时候,
/// 选区组件是新的,控制器不变。
library;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:yucai_client/core/widgets/current_route_selection_area.dart';

import 'selection_tracker_scope.dart';
import 'tracked_list_view.dart';

/// 页面的选区、复制标记和全选都归它管;页面里的部件从 [PageSelectionScope] 取。
class PageTextSelection extends StatefulWidget {
  const PageTextSelection({super.key, required this.child});

  final Widget child;

  @override
  State<PageTextSelection> createState() => _PageTextSelectionState();
}

class _PageTextSelectionState extends State<PageTextSelection> {
  final PageSelectionController _controller = PageSelectionController();

  @override
  Widget build(BuildContext context) {
    return PageSelectionScope(
      controller: _controller,
      child: CurrentRouteSelectionArea(
        focusNode: _controller.focusNode,
        selectionKey: _controller.selectionAreaKey,
        child: BuildAllRowsScope(
          notifier: _controller.buildAllRows,
          child: SelectionTrackerScope(child: widget.child),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }
}

/// 把 [PageSelectionController] 交给页面里的登记处、复制标记和右键挂载区。
class PageSelectionScope extends InheritedWidget {
  const PageSelectionScope({
    super.key,
    required this.controller,
    required super.child,
  });

  final PageSelectionController controller;

  static PageSelectionController? maybeOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<PageSelectionScope>()
          ?.controller;

  static PageSelectionController of(BuildContext context) =>
      maybeOf(context) ??
      (throw FlutterError(
        'PageSelectionScope.of() called outside of a PageTextSelection.',
      ));

  @override
  bool updateShouldNotify(PageSelectionScope oldWidget) =>
      !identical(oldWidget.controller, controller);
}

/// 一个页面的选区控制器。
class PageSelectionController extends ChangeNotifier {
  /// 选区组件的焦点节点;与选区组件自己建的节点设置相同。
  final FocusNode _focusNode = FocusNode(debugLabel: 'PageSelection');

  FocusNode get focusNode => _focusNode;

  /// 过渡门建的选区组件([SelectionArea])的键;过渡期间选区组件被摘掉,
  /// currentState 为 null。
  final GlobalKey<SelectionAreaState> _selectionAreaKey =
      GlobalKey<SelectionAreaState>();

  GlobalKey<SelectionAreaState> get selectionAreaKey => _selectionAreaKey;

  /// 选区的状态;过渡期间选区组件被过渡门摘掉,为 null。
  ///
  /// 键挂在 [SelectionArea] 上:它的状态是 [SelectionAreaState],真正的选区
  /// ([SelectableRegion])是它在 build 里自己建的,把键给选区也取不到。
  SelectableRegionState? get selection =>
      _selectionAreaKey.currentState?.selectableRegion;

  /// 全选期间为真:可建完的列表把已加载的行全部建出来(ADR-8)。
  final ValueNotifier<bool> _buildAllRows = ValueNotifier<bool>(false);

  ValueListenable<bool> get buildAllRows => _buildAllRows;

  /// 页面上登记上来的各段文字。
  final SelectionRegistry _registry = SelectionRegistry();

  SelectionRegistry get registry => _registry;

  @override
  void dispose() {
    _buildAllRows.dispose();
    _focusNode.dispose();
    super.dispose();
  }
}
