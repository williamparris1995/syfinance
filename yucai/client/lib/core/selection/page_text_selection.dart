/// F82 页面级组件(design.md 的 L1):每个内容页的页身外面套一层。
///
/// 从外到里:范围(把控制器交给下面的登记处、标记和右键挂载区)→ 复制动作
/// (Ctrl+C 走应用自己的拼装,ADR-2)→ 过渡门(选区组件带着控制器的焦点节点
/// 和键)→ 可建完的开关 → 页面根部的登记处 → 页面的内容。控制器由本部件创建
/// 和销毁;过渡门把选区组件摘掉又挂回来的时候,选区组件是新的,控制器不变。
library;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:yucai_client/core/widgets/current_route_selection_area.dart';

import 'copy_markers.dart';
import 'copy_text_assembler.dart';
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
  late final _CopyAction _copyAction = _CopyAction(_controller);

  @override
  Widget build(BuildContext context) {
    return PageSelectionScope(
      controller: _controller,
      child: Actions(
        actions: <Type, Action<Intent>>{
          CopySelectionTextIntent: _copyAction,
        },
        child: CurrentRouteSelectionArea(
          focusNode: _controller.focusNode,
          selectionKey: _controller.selectionAreaKey,
          child: BuildAllRowsScope(
            notifier: _controller.buildAllRows,
            child: SelectionTrackerScope(child: widget.child),
          ),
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

  /// 页面上登记着的行标记与格标记(design.md 的 L4),按登记的先后。
  final Set<CopyMarker> _copyMarkers = <CopyMarker>{};

  List<CopyMarker> get copyMarkers =>
      List<CopyMarker>.unmodifiable(_copyMarkers);

  /// 标记部件([CopyRow]、[CopyCell])登记、撤销自己的标记。
  void addCopyMarker(CopyMarker marker) => _copyMarkers.add(marker);

  void removeCopyMarker(CopyMarker marker) => _copyMarkers.remove(marker);

  /// 最细一层里带选区的段(design.md 的 L5 第 1、2 步)。
  List<SelectionPiece> get selectedPieces => finestSelected(_registry.pieces);

  /// 最细一层里带选区的段至少有一段。
  bool get hasSelection => selectedPieces.isNotEmpty;

  /// 把当前选中的文字按行、按格拼好,写进剪贴板(design.md 的 L8)。没有选区、
  /// 或者选中的只有图标字符时什么都不做;不弹提示。
  Future<void> copy() async {
    final String text = assembleCopyText(selectedPieces, copyMarkers);
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
  }

  @override
  void dispose() {
    _buildAllRows.dispose();
    _focusNode.dispose();
    super.dispose();
  }
}

/// 复制动作(ADR-2):选区组件自带的复制动作被这一层盖住,Ctrl+C 走应用自己的
/// 拼装。
///
/// 页身里带着自己复制动作的部件(输入框、可选中的文本)按下 Ctrl+C 时,框架
/// 先找到它们的动作,再一路找到这一层。这时 [callingAction](选区组件的默认
/// 动作)自己也带着一个动作,就是那个部件的——原样交还给它,页身的选区不动。
class _CopyAction extends Action<CopySelectionTextIntent> {
  _CopyAction(this.controller);

  final PageSelectionController controller;

  @override
  Object? invoke(CopySelectionTextIntent intent, [BuildContext? context]) {
    final Action<CopySelectionTextIntent>? regionDefault = callingAction;
    if (regionDefault != null && regionDefault.callingAction != null) {
      return regionDefault.invoke(intent);
    }
    controller.copy();
    return null;
  }
}
