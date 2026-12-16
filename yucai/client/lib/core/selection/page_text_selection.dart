/// F82 页面级组件(design.md 的 L1):每个内容页的页身外面套一层。
///
/// 从外到里:记下按下位置的监听(最外层;鼠标左键一落下先清掉旧选区)→ 范围(把
/// 控制器交给下面的登记处、标记和右键挂载区)→ 复制与全选的动作(Ctrl+C、Ctrl+A
/// 走应用自己,ADR-2)→ 右键识别器(页身里所有的右键都归它,ADR-6)→ 右键菜单宿主
/// (行上的挂载区登记到这里,ADR-7)→ 过渡门(选区组件带着控制器的焦点节点、菜单
/// 构建器和键)→ 全选开关的复位 → 可建完的开关 → 页面根部的登记处 → 页面的内容。
/// 控制器由本部件创建和销毁;过渡门把选区组件摘掉又挂回来的时候,选区组件是
/// 新的,控制器不变。
///
/// 右键的菜单都是路由。选区组件一失去焦点就清掉选区,所以选区菜单不抢焦点
/// (焦点留在页身里,Esc 由这一层接回);行菜单照旧抢焦点,键盘照常可用。
/// 触摸长按之后的工具条是框架的自适应工具条(不是路由),内容是同样的两项。
library;

import 'dart:async' show scheduleMicrotask, unawaited;

import 'package:design_kit/design_kit.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderEditable, SelectedContent;
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:yucai_client/core/widgets/current_route_selection_area.dart';

import 'copy_markers.dart';
import 'copy_text_assembler.dart';
import 'selection_tracker_scope.dart';
import 'tracked_list_view.dart';

/// 页面的选区、复制标记、全选、右键和触摸工具条都归它管;页面里的部件从
/// [PageSelectionScope] 取。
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
  late final _DismissSelectionMenuAction _dismissAction =
      _DismissSelectionMenuAction(_controller);

  @override
  void initState() {
    super.initState();
    _controller.menuContext = context;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 页面级组件的外面原本处理 Esc 的动作:两种情形都不归这里管时交还给它。
    _dismissAction.outer = Actions.maybeFind<DismissIntent>(context);
  }

  @override
  void didUpdateWidget(PageTextSelection oldWidget) {
    super.didUpdateWidget(oldWidget);
    _controller.selectAllScope = widget.selectAllLabel;
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      // 只记按下的位置、按下时清旧选区,不参与手势竞争:页身里的手势照旧。
      behavior: HitTestBehavior.translucent,
      onPointerDown: (PointerDownEvent event) {
        _controller.lastPointerDown = event.position;
        _controller.primaryPointerDown(event);
      },
      child: PageSelectionScope(
        controller: _controller,
        child: Actions(
          actions: <Type, Action<Intent>>{
            CopySelectionTextIntent: _copyAction,
            SelectAllTextIntent: _selectAllAction,
            DismissIntent: _dismissAction,
          },
          child: _RightClickGrab(
            onGrab: _controller.onSecondaryButtonDown,
            child: ContextMenuRegionHostScope(
              host: _controller,
              child: CurrentRouteSelectionArea(
                focusNode: _controller.focusNode,
                selectionKey: _controller.selectionAreaKey,
                contextMenuBuilder: _controller.touchToolbar,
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
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _controller.menuContext = null;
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

/// 一个页面的选区控制器;同时是这个页面的右键菜单宿主(design.md 的 L6)。
class PageSelectionController extends ChangeNotifier
    implements ContextMenuRegionHost {
  PageSelectionController({this.selectAllScope});

  /// 全选的范围说明(ADR-9);页面换了说明时由页面级组件更新。
  SelectAllLabel? selectAllScope;

  /// 页面级组件自己的上下文:右键菜单从这里弹。页面级组件在树上时才有。
  BuildContext? menuContext;

  /// 选区菜单里全选那一项的文字:没给范围是「全选」,给了是「全选已加载的
  /// 150 笔」——每次取的时候现算。
  String get selectAllLabel {
    final SelectAllLabel? label = selectAllScope;
    if (label == null) {
      return '全选';
    }
    return '全选已加载的 ${label.loadedCount()} ${label.unit}';
  }

  /// 选区组件的焦点节点:拖选、右键、全选之后把焦点要回页身,Ctrl+C、Ctrl+A 从
  /// 这里往上找动作。它没有可见的表现,所以不进 Tab 键的遍历序列——否则每个内容
  /// 页的页身开头多一个看不见的停靠点,键盘走焦点的人要多按一次 Tab。
  final FocusNode _focusNode =
      FocusNode(debugLabel: 'PageSelection', skipTraversal: true);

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

  /// 登记上来的右键挂载区(design.md 的 L6)。
  final Set<ContextMenuRegionEntry> _menuRegions = <ContextMenuRegionEntry>{};

  /// 选区菜单正开着。
  bool _selectionMenuOpen = false;

  bool get selectionMenuOpen => _selectionMenuOpen;

  @override
  void registerMenuRegion(ContextMenuRegionEntry entry) {
    _menuRegions.add(entry);
  }

  @override
  void unregisterMenuRegion(ContextMenuRegionEntry entry) {
    _menuRegions.remove(entry);
  }

  /// 落点在不在选中的文字上(design.md 的 L6 第 2 步):最细一层的段里,落点在它
  /// 某个选中矩形的范围之内(上下各放宽 3、左右各放宽 1 个逻辑像素)。
  bool selectionContains(Offset globalPosition) =>
      selectedTextContains(_registry.pieces, globalPosition);

  /// 落点上的右键挂载区(design.md 的 L6 第 3 步):范围包含落点、范围最小的
  /// 那一个;没有就 null。
  ContextMenuRegionEntry? menuRegionAt(Offset globalPosition) {
    ContextMenuRegionEntry? best;
    double bestArea = double.infinity;
    for (final ContextMenuRegionEntry entry in _menuRegions) {
      final Rect rect = entry.rect();
      if (!rect.contains(globalPosition)) continue;
      final double area = rect.width * rect.height;
      if (area < bestArea) {
        best = entry;
        bestArea = area;
      }
    }
    return best;
  }

  /// 选区菜单的两项(design.md 的 L9):「复制」;「全选」或者「全选已加载的
  /// N 笔(条)」,每次取的时候现算。
  List<MenuItemData> get selectionMenuItems => <MenuItemData>[
        MenuItemData(
          label: '复制',
          icon: LucideIcons.copy,
          onTap: () => unawaited(copy()),
        ),
        MenuItemData(
          label: selectAllLabel,
          icon: LucideIcons.textSelect,
          onTap: () => unawaited(selectAll()),
        ),
      ];

  /// 页面上最近一次按下的位置(窗口坐标):选区收起时触摸工具条退到这里。
  Offset? lastPointerDown;

  /// 鼠标左键按下:先把旧选区清掉。
  ///
  /// 桌面平台上框架也是按下就清,但要等手势裁决(指针挪出拖动阈值、或者按住
  /// 不放满一段时间才认),移动平台上要到松开才清。旧选区留着的时候,框架找
  /// 新选区的起点、终点是从旧的两个端点接着找,新选区范围里没被问到的那些段
  /// 还带着旧内容,复制出来就多出几段。这里不参与手势竞争,指针一落下就清。
  /// 按着 Shift 按下是扩展选区,触摸是长按选字,都不清。
  void primaryPointerDown(PointerDownEvent event) {
    if (event.kind != PointerDeviceKind.mouse ||
        event.buttons != kPrimaryButton ||
        HardwareKeyboard.instance.isShiftPressed) {
      return;
    }
    selection?.clearSelection();
  }

  /// 触摸长按之后的工具条(design.md 的 L9、ADR-10):框架按平台自适应的工具条,
  /// 两项是应用自己的「复制」与全选那一项,文字不取系统按语言给的默认文字。
  ///
  /// 框架一帧里可能来问好几次,每次原样给。取选中位置之前先确认选区没有收起:
  /// 选区收起了(或者根本没有)时取起止点会抛空值错误,位置退到页身上最近一次
  /// 按下的地方;连它也没有就什么都不弹。
  Widget touchToolbar(BuildContext context, SelectableRegionState region) {
    final bool selected = region.contextMenuButtonItems.any(
      (ContextMenuButtonItem item) => item.type == ContextMenuButtonType.copy,
    );
    final TextSelectionToolbarAnchors? anchors;
    if (selected) {
      anchors = region.contextMenuAnchors;
    } else {
      final Offset? pressed = lastPointerDown;
      if (pressed == null) return const SizedBox.shrink();
      anchors = TextSelectionToolbarAnchors(primaryAnchor: pressed);
    }
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: anchors,
      buttonItems: <ContextMenuButtonItem>[
        ContextMenuButtonItem(
          onPressed: () => unawaited(copy()),
          type: ContextMenuButtonType.copy,
          label: '复制',
        ),
        ContextMenuButtonItem(
          onPressed: () => unawaited(selectAll()),
          type: ContextMenuButtonType.selectAll,
          label: selectAllLabel,
        ),
      ],
    );
  }

  /// 右键按下时的统一裁决(design.md 的 L6);[globalPosition] 是窗口坐标。
  ///
  /// 落在选中的文字上弹选区菜单;否则有选区就清掉,落点上有行菜单就弹行菜单,
  /// 都没有就不弹。过渡期间没有选区组件,跳过与选区有关的两步。
  void onSecondaryButtonDown(Offset globalPosition) {
    final BuildContext? context = menuContext;
    if (context == null || !context.mounted) return;
    _focusNode.requestFocus();
    final SelectableRegionState? region = selection;
    if (region != null && selectionContains(globalPosition)) {
      unawaited(_showSelectionMenu(context, globalPosition));
      return;
    }
    region?.clearSelection();
    final ContextMenuRegionEntry? entry = menuRegionAt(globalPosition);
    if (entry == null) return;
    unawaited(
      showContextMenuAt(context, globalPosition, entry.itemsAt(globalPosition)),
    );
  }

  /// 弹选区菜单。菜单不抢焦点:选区组件一失去焦点就清掉选区,焦点进了菜单,
  /// 「复制」复制到的就是空的。
  Future<void> _showSelectionMenu(
    BuildContext context,
    Offset globalPosition,
  ) async {
    _selectionMenuOpen = true;
    try {
      await showContextMenuAt(
        context,
        globalPosition,
        selectionMenuItems,
        requestFocus: false,
      );
    } finally {
      _selectionMenuOpen = false;
    }
  }

  /// 关掉正开着的选区菜单。菜单不抢焦点,框架给它配的 Esc 处理够不着,所以
  /// 由页面级组件的 Esc 动作来调。
  void dismissSelectionMenu() {
    final BuildContext? context = menuContext;
    if (context == null || !context.mounted) return;
    Navigator.of(context, rootNavigator: true).maybePop();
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

/// 页面级组件接管 Esc 的两种情形:选区菜单开着——菜单不抢焦点,Esc 得从页身里
/// 走到这一层才关得了菜单;或者页身上有选区、没有菜单开着——清掉选区,这一次
/// Esc 不往外传(用户 2026-12-16 裁定;浏览器、编辑器里 Esc 都清选区)。两种都
/// 没有时不改变原来的行为,交还给页面级组件外面原本处理 Esc 的动作:框架找动作
/// 只认离焦点最近的一个,不管它能不能用,外面的那个得自己接过来。
///
/// 抽屉、对话框这类弹层一开就把焦点拿走,选区组件失焦时框架已经清掉选区,所以
/// 它们开着时 Esc 一按下就交还外面——关抽屉还是一下。
class _DismissSelectionMenuAction extends Action<DismissIntent> {
  _DismissSelectionMenuAction(this.controller);

  final PageSelectionController controller;

  /// 页面级组件的外面原本处理 Esc 的动作(通常是页面路由上的那一个)。
  Action<DismissIntent>? outer;

  @override
  bool isEnabled(DismissIntent intent) =>
      controller.selectionMenuOpen ||
      controller.hasSelection ||
      (outer?.isEnabled(intent) ?? false);

  @override
  Object? invoke(DismissIntent intent, [BuildContext? context]) {
    if (controller.selectionMenuOpen) {
      controller.dismissSelectionMenu();
      return null;
    }
    if (controller.hasSelection) {
      controller.selection?.clearSelection();
      return null;
    }
    return outer?.invoke(intent);
  }
}

/// 页面级的右键识别器(design.md 的 L1 第 3 层、ADR-6):页身里所有的右键都从
/// 这里进,一按下就赢,把位置交给 [onGrab]。落点在输入框或者可编辑的文本里时
/// 不参与,交给它自己的右键菜单。
///
/// 页身里以后要加别的右键处理都走这一层;别处自己挂的右键手势会被它压住。
class _RightClickGrab extends StatefulWidget {
  const _RightClickGrab({required this.onGrab, required this.child});

  final void Function(Offset globalPosition) onGrab;
  final Widget child;

  @override
  State<_RightClickGrab> createState() => _RightClickGrabState();
}

class _RightClickGrabState extends State<_RightClickGrab> {
  @override
  Widget build(BuildContext context) {
    return RawGestureDetector(
      // translucent:子树的命中照常,这一层只添右键识别;左键和触摸不参与。
      behavior: HitTestBehavior.translucent,
      gestures: <Type, GestureRecognizerFactory>{
        _RightClickRecognizer:
            GestureRecognizerFactoryWithHandlers<_RightClickRecognizer>(
          () => _RightClickRecognizer(
            onGrab: widget.onGrab,
            landsOnEditable: _landsOnEditable,
          ),
          (_RightClickRecognizer instance) {
            instance
              ..onGrab = widget.onGrab
              ..landsOnEditable = _landsOnEditable;
          },
        ),
      },
      child: widget.child,
    );
  }

  /// 落点的命中路径里有没有可编辑的文本(输入框)。
  bool _landsOnEditable(Offset globalPosition) {
    final FlutterView? view = View.maybeOf(context);
    if (view == null) return false;
    final HitTestResult result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(result, globalPosition, view.viewId);
    return result.path.any((HitTestEntry entry) => entry.target is RenderEditable);
  }
}

/// 只认鼠标第二个按钮的识别器:一加入手势竞争就赢。
class _RightClickRecognizer extends PrimaryPointerGestureRecognizer {
  _RightClickRecognizer({
    required this.onGrab,
    required this.landsOnEditable,
  }) : super(deadline: null);

  void Function(Offset globalPosition) onGrab;
  bool Function(Offset globalPosition) landsOnEditable;

  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      event.buttons == kSecondaryButton && event.kind == PointerDeviceKind.mouse;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    if (landsOnEditable(event.position)) return;
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
    onGrab(event.position);
  }

  @override
  void handlePrimaryPointer(PointerEvent event) {}

  @override
  void didExceedDeadline() {}

  @override
  String get debugDescription => 'right-click';
}
