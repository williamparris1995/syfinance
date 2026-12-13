/// F82 选区登记处(design.md 的 L2、ADR-3)。
///
/// 框架给每个滚动区配了一个合并用的处理器,页面根部只能看到滚动区合并后的
/// 一个整体。登记处是框架登记处的一个中间人:框架把每段文字登记上来时,它先
/// 记一笔,再原样转交给上面的登记处。应用因此能看到每一段文字各自的选区。
///
/// `RenderParagraph.selections` 标着「仅测试用」,产品代码不能用;读每段文字
/// 的选区只走这里。
library;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'page_text_selection.dart';

/// 一段被登记上来的文字,和它上面有几层登记处。
class SelectionPiece {
  const SelectionPiece(this.selectable, this.depth);

  final Selectable selectable;
  final int depth;
}

/// 一段文字上选中的内容:文字,和每一行选中文字在窗口里的矩形(阅读顺序)。
class SelectedText {
  const SelectedText({
    required this.text,
    required this.rects,
    required this.depth,
  });

  final String text;
  final List<Rect> rects;
  final int depth;
}

/// 一段文字上选中的内容;没有选区时 null。
///
/// 位置用 [Selectable.getTransformTo] 换到窗口坐标:与渲染对象的
/// `localToGlobal` 是同一个坐标系,滚动过、设备像素比不是 1 也对。它只能在
/// 布局之后调用,所以只在复制和右键裁决时调,登记的时候不调。
SelectedText? selectedTextOf(SelectionPiece piece) {
  final SelectedContent? content = piece.selectable.getSelectedContent();
  if (content == null || content.plainText.isEmpty) {
    return null;
  }
  final Matrix4 transform = piece.selectable.getTransformTo(null);
  final List<Rect> rects = piece.selectable.value.selectionRects;
  return SelectedText(
    text: content.plainText,
    rects: <Rect>[
      for (final Rect rect in rects) MatrixUtils.transformRect(transform, rect),
    ],
    depth: piece.depth,
  );
}

/// 控制器的登记表:按登记的先后排,只读视图。登记与撤销都是常数时间(链式哈希表)。
class SelectionRegistry {
  final Map<Selectable, SelectionPiece> _pieces = <Selectable, SelectionPiece>{};

  /// 登记上来的各段文字,按登记的先后。
  List<SelectionPiece> get pieces =>
      List<SelectionPiece>.unmodifiable(_pieces.values);

  // 只有登记处改它。

  void _record(Selectable selectable, int depth) {
    final SelectionPiece? known = _pieces[selectable];
    if (known == null || known.depth != depth) {
      _pieces[selectable] = SelectionPiece(selectable, depth);
    }
  }

  void _release(Selectable selectable) {
    _pieces.remove(selectable);
  }
}

/// 框架登记处的中间人:原样转交给 inner,同时记一笔(同一段再登记时更新它的层数)。
///
/// 撤销之后不再转交:有的部件在登记处离开页面之后才来撤销自己,这时上面的
/// 登记处可能已经不在了。
class SelectionTracker implements SelectionRegistrar {
  SelectionTracker({
    required this.inner,
    required this.registry,
    required this.depth,
  });

  final SelectionRegistrar inner;
  final SelectionRegistry registry;

  /// 这一层登记的段记在登记表里的层数:比套在外面的登记处多 1,页面根部是 0。
  final int depth;

  final Set<Selectable> _selectables = <Selectable>{};
  bool _released = false;

  /// 先转交、后记账:登记处直接套在另一个登记处里面时(中间没有滚动区),
  /// 转交会让外层把这一段按它的层数记一遍;里层的记录最后落下,才是对的层数。
  @override
  void add(Selectable selectable) {
    if (_released || !_selectables.add(selectable)) {
      return;
    }
    inner.add(selectable);
    registry._record(selectable, depth);
  }

  @override
  void remove(Selectable selectable) {
    if (_released || !_selectables.remove(selectable)) {
      return;
    }
    registry._release(selectable);
    inner.remove(selectable);
  }

  /// 登记处离开页面:还留着的那几段从两边一起撤掉。
  void release() {
    if (_released) {
      return;
    }
    _released = true;
    for (final Selectable selectable in _selectables) {
      registry._release(selectable);
      inner.remove(selectable);
    }
    _selectables.clear();
  }
}

/// 放在滚动区里面的部件。外面没有页面级组件、或者没有选区组件时原样透传。
///
/// 层数:页面根部的登记处是 0;在另一个登记处里面的比它外面那层多 1——中间
/// 隔着滚动区也读得到,滚动区合并出来的那一份因此总比里面各段浅一层。
class SelectionTrackerScope extends StatefulWidget {
  const SelectionTrackerScope({super.key, required this.child});

  final Widget child;

  @override
  State<SelectionTrackerScope> createState() => _SelectionTrackerScopeState();
}

class _SelectionTrackerScopeState extends State<SelectionTrackerScope> {
  SelectionTracker? _tracker;

  /// 上面的登记处或控制器换了,就换一个新的;旧的那几段由它自己撤掉。里面
  /// 的部件会重新登记到新的上面。
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final PageSelectionController? controller = PageSelectionScope.maybeOf(context);
    final SelectionRegistrar? inner = SelectionContainer.maybeOf(context);
    final SelectionTracker? old = _tracker;
    if (controller == null || inner == null) {
      _tracker = null;
    } else if (old == null ||
        !identical(old.inner, inner) ||
        !identical(old.registry, controller.registry)) {
      _tracker = SelectionTracker(
        inner: inner,
        registry: controller.registry,
        depth: (_TrackerScope.maybeOf(context)?.tracker.depth ?? -1) + 1,
      );
    } else {
      return;
    }
    old?.release();
  }

  @override
  void dispose() {
    _tracker?.release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final SelectionTracker? tracker = _tracker;
    if (tracker == null) {
      return widget.child;
    }
    return _TrackerScope(
      tracker: tracker,
      child: SelectionRegistrarScope(registrar: tracker, child: widget.child),
    );
  }
}

/// 里层的登记处从这里读外面那层的层数。
class _TrackerScope extends InheritedWidget {
  const _TrackerScope({required this.tracker, required super.child});

  final SelectionTracker tracker;

  static _TrackerScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_TrackerScope>();

  @override
  bool updateShouldNotify(_TrackerScope oldWidget) =>
      !identical(oldWidget.tracker, tracker);
}
