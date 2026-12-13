/// F82 页面级组件(design.md 的 L1):每个内容页的页身外面套一层。
///
/// 从外到里:范围(把控制器交给下面的登记处、标记和右键挂载区)→ 复制与全选的
/// 动作(Ctrl+C、Ctrl+A 走应用自己,ADR-2)→ 过渡门(选区组件带着控制器的焦点
/// 节点和键)→ 全选开关的复位 → 可建完的开关 → 页面根部的登记处 → 页面的
/// 内容。控制器由本部件创建和销毁;过渡门把选区组件摘掉又挂回来的时候,选区
/// 组件是新的,控制器不变。
library;

import 'dart:async' show scheduleMicrotask, unawaited;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show SelectedContent;
import 'package:flutter/services.dart';
import 'package:yucai_client/core/widgets/current_route_selection_area.dart';

import 'copy_markers.dart';
import 'copy_text_assembler.dart';
import 'selection_tracker_scope.dart';
import 'tracked_list_view.dart';

/// 页面的选区、复制标记和全选都归它管;页面里的部件从 [PageSelectionScope] 取。
class PageTextSelection extends StatefulWidget {
  const PageTextSelection({
    super.key,
    required this.child,
    this.selectAllLabel,
  });

  final Widget child;

  /// 「还有行没取回来」的页面用它写明全选的范围(ADR-9);不传时菜单里写「全选」。
  final SelectAllLabel? selectAllLabel;

  @override
  State<PageTextSelection> createState() => _PageTextSelectionState();
}

class _PageTextSelectionState extends State<PageTextSelection> {
  late final PageSelectionController _controller =
      PageSelectionController(selectAllScope: widget.selectAllLabel);
  late final _CopyAction _copyAction = _CopyAction(_controller);
  late final _SelectAllAction _selectAllAction = _SelectAllAction(_controller);

  @override
  void didUpdateWidget(PageTextSelection oldWidget) {
    super.didUpdateWidget(oldWidget);
    _controller.selectAllScope = widget.selectAllLabel;
  }

  @override
  Widget build(BuildContext context) {
    return PageSelectionScope(
      controller: _controller,
      child: Actions(
        actions: <Type, Action<Intent>>{
          CopySelectionTextIntent: _copyAction,
          SelectAllTextIntent: _selectAllAction,
        },
        child: CurrentRouteSelectionArea(
          focusNode: _controller.focusNode,
          selectionKey: _controller.selectionAreaKey,
          onSelectionChanged: _controller.selectionChanged,
          child: _ResetBuildAllRows(
            controller: _controller,
            child: BuildAllRowsScope(
              notifier: _controller.buildAllRows,
              child: SelectionTrackerScope(child: widget.child),
            ),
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

/// 「还有行没取回来」的页面用它写明全选的范围(design ADR-9):单位是「笔」还是
/// 「条」,以及现在已取回多少行。条数每次弹菜单时现取,与页面自己显示的数一致。
class SelectAllLabel {
  const SelectAllLabel({required this.unit, required this.loadedCount});

  final String unit;
  final int Function() loadedCount;
}

/// 一个页面的选区控制器。
class PageSelectionController extends ChangeNotifier {
  PageSelectionController({this.selectAllScope});

  /// 全选的范围说明(ADR-9);页面换了说明时由页面级组件更新。
  SelectAllLabel? selectAllScope;

  /// 选区菜单里全选那一项的文字:没给范围是「全选」,给了是「全选已加载的
  /// 150 笔」——每次取的时候现算。
  String get selectAllLabel {
    final SelectAllLabel? label = selectAllScope;
    if (label == null) {
      return '全选';
    }
    return '全选已加载的 ${label.loadedCount()} ${label.unit}';
  }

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

  /// 全选的第二遍还排在队里(等列表把行建出来)。
  bool _selectAllQueued = false;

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

  /// 选中页面上全部已加载的文字(design.md 的 L7、ADR-8 的两步)。选区组件不在
  /// (过渡期间)时什么都不做。
  Future<void> selectAll() async {
    final SelectableRegionState? region = selection;
    if (region == null) return;
    _focusNode.requestFocus();
    _buildAllRows.value = true;
    region.selectAll();
    // 第二遍:按需构建的列表在下一帧把已加载的行建出来;行里的文字排完版才登记,
    // 登记在那一帧帧末的回调里才开始、之后的微任务里才生效。所以第二遍排在再
    // 下一帧的帧末,那时登记都已经生效。不靠等待。
    _selectAllQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((Duration _) {
      if (!_selectAllQueued) return;
      WidgetsBinding.instance.addPostFrameCallback((Duration _) {
        if (!_selectAllQueued) return;
        _selectAllQueued = false;
        selection?.selectAll();
      }, debugLabel: 'PageTextSelection.selectAll (second pass)');
      WidgetsBinding.instance.ensureVisualUpdate();
    }, debugLabel: 'PageTextSelection.selectAll (rows built)');
  }

  /// 选区变了(design.md 的 L7):选区变成空——选区菜单里没有「复制」这一项——
  /// 就结束「全选期间」,多建出来的行随之销毁。
  ///
  /// 框架的全选自己先清一次选区再选,所以等这一轮事件走完再看。
  void selectionChanged(SelectedContent? _) {
    if (!_buildAllRows.value) return;
    scheduleMicrotask(() {
      final SelectableRegionState? region = selection;
      if (!_buildAllRows.value || region == null) return;
      final bool empty = !region.contextMenuButtonItems.any(
        (ContextMenuButtonItem item) =>
            item.type == ContextMenuButtonType.copy,
      );
      if (empty) stopBuildingAllRows();
    });
  }

  /// 结束「全选期间」:缓存范围恢复,排在队里的第二遍也作废。
  void stopBuildingAllRows() {
    _selectAllQueued = false;
    _buildAllRows.value = false;
  }

  @override
  void dispose() {
    _buildAllRows.dispose();
    _focusNode.dispose();
    super.dispose();
  }
}

/// 选区组件被过渡门摘掉时结束「全选期间」(design.md 的 L7):这里在选区组件
/// 的里面,选区组件在,上面就有登记处;过渡门把它摘掉,这一层会重新挂一遍。
class _ResetBuildAllRows extends StatefulWidget {
  const _ResetBuildAllRows({required this.controller, required this.child});

  final PageSelectionController controller;
  final Widget child;

  @override
  State<_ResetBuildAllRows> createState() => _ResetBuildAllRowsState();
}

class _ResetBuildAllRowsState extends State<_ResetBuildAllRows> {
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final bool hasSelectionArea = SelectionContainer.maybeOf(context) != null;
    if (!hasSelectionArea && widget.controller.buildAllRows.value) {
      widget.controller.stopBuildingAllRows();
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// 接管选区组件的一个动作(ADR-2):选区组件自带的动作被这一层盖住,快捷键走
/// 应用自己。
///
/// 页身里带着同一个动作的部件(输入框、可选中的文本)按下快捷键时,框架先找到
/// 它们的动作,再一路找到这一层。这时 [callingAction](选区组件的默认动作)自己
/// 也带着一个动作,就是那个部件的——原样交还给它,页身的选区不动。
abstract class _PageAction<T extends Intent> extends Action<T> {
  _PageAction(this.controller);

  final PageSelectionController controller;

  /// 应用自己的那一件事。
  void run();

  @override
  Object? invoke(T intent, [BuildContext? context]) {
    final Action<T>? regionDefault = callingAction;
    if (regionDefault != null && regionDefault.callingAction != null) {
      return regionDefault.invoke(intent);
    }
    run();
    return null;
  }
}

class _CopyAction extends _PageAction<CopySelectionTextIntent> {
  _CopyAction(super.controller);

  @override
  void run() => unawaited(controller.copy());
}

class _SelectAllAction extends _PageAction<SelectAllTextIntent> {
  _SelectAllAction(super.controller);

  @override
  void run() => unawaited(controller.selectAll());
}
