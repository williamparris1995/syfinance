/// F82 选区登记处(design.md 的 L2、ADR-3)。
///
/// 框架给每个滚动区配了一个合并用的处理器,页面根部只能看到滚动区合并后的
/// 一个整体。登记处是框架登记处的一个中间人:框架把每段文字登记上来时,它先
/// 记一笔,再原样转交给上面的登记处。应用因此能看到每一段文字各自的选区。
///
/// `RenderParagraph.selections` 标着「仅测试用」,产品代码不能用;读每段文字
/// 的选区只走这里。
library;

import 'dart:math' show max, min;

import 'package:flutter/gestures.dart' show HitTestEntry, HitTestTarget;
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart' show SchedulerBinding;
import 'package:flutter/widgets.dart';

import 'page_text_selection.dart';

/// 一段被登记上来的文字,和它上面有几层登记处。
class SelectionPiece {
  const SelectionPiece(this.selectable, this.depth, [this.owner]);

  final Selectable selectable;
  final int depth;

  /// 这一段登记在哪个名单里:滚动区合并处理器的代理,或者页面根部的登记处。
  /// 测试里手拼的段可以不带。
  final Object? owner;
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

/// [selectable] 是滚动区的合并处理器时,它代理的那个名单;否则 null。
SelectionContainerDelegate? _mergedDelegateOf(Selectable selectable) {
  final State<SelectionContainer>? state =
      selectable is State<SelectionContainer>
      ? selectable as State<SelectionContainer>
      : null;
  final SelectionContainerDelegate? delegate = state?.widget.delegate;
  // 文字段的代理是 StaticSelectionContainerDelegate;滚动区的合并处理器用的是
  // 它的子类以外的多子段代理。
  return delegate is MultiSelectableSelectionContainerDelegate &&
          delegate is! StaticSelectionContainerDelegate
      ? delegate
      : null;
}

/// 与框架给各段排序用的比较相同(框架 selectable_region.dart 的
/// `_compareScreenOrder`):先比上下——上下沿相差不多于 3 像素算同一行,
/// 同一行里再比左右。负数是 a 在前。
const double _kVerticalComparingThreshold = 3.0;

/// 框架比较两个数是否相同用的容差。
const double _kEpsilon = 1e-10;

/// [a] 在 [b] 的前面(照看下去的顺序):上下相叠的算同一行,同一行里左边的在
/// 前;不相叠的,上面的在前。分不出先后时 false。
///
/// 与框架的排序不同:框架只认「上下沿都相差不多于 3 像素」才是同一行,同一行
/// 里的两格上下差了十来像素,它就当成上下两行。
bool _visuallyBefore(Rect a, Rect b) {
  final double overlap = min(a.bottom, b.bottom) - max(a.top, b.top);
  if (overlap > 0) {
    if (a.left != b.left) {
      return a.left < b.left;
    }
    return a.bottom < b.bottom;
  }
  return a.top < b.top;
}

int _compareScreenOrder(Rect a, Rect b) {
  final int vertical = _compareVertically(a, b);
  return vertical != 0 ? vertical : _compareHorizontally(a, b);
}

int _compareVertically(Rect a, Rect b) {
  // 上下相叠:交给左右比较。
  if ((a.top - b.top < _kVerticalComparingThreshold &&
          a.bottom - b.bottom > -_kVerticalComparingThreshold) ||
      (b.top - a.top < _kVerticalComparingThreshold &&
          b.bottom - a.bottom > -_kVerticalComparingThreshold)) {
    return 0;
  }
  if ((a.top - b.top).abs() > _kVerticalComparingThreshold) {
    return a.top > b.top ? 1 : -1;
  }
  return a.bottom > b.bottom ? 1 : -1;
}

int _compareHorizontally(Rect a, Rect b) {
  // a 包住 b。
  if (a.left - b.left < _kEpsilon && a.right - b.right > -_kEpsilon) {
    return -1;
  }
  // b 包住 a。
  if (b.left - a.left < _kEpsilon && b.right - a.right > -_kEpsilon) {
    return 1;
  }
  if ((a.left - b.left).abs() > _kEpsilon) {
    return a.left > b.left ? 1 : -1;
  }
  return a.right > b.right ? 1 : -1;
}

/// 一次落点探查的结果:位置,和它是在哪一帧、登记表的哪一版上查的。
class _Probe {
  const _Probe(this.at, this.frame, this.version, this.hit);

  final Offset at;
  final Duration frame;
  final int version;
  final SelectionPiece? hit;
}

/// 控制器的登记表:按登记的先后排,只读视图。登记与撤销都是常数时间(链式哈希表)。
class SelectionRegistry {
  final Map<Selectable, SelectionPiece> _pieces = <Selectable, SelectionPiece>{};

  /// 各个名单在上一层名单里对应的条目:名单(合并处理器的代理)→ 条目。名单自己
  /// 不是段,在上一层里由合并处理器代表。
  final Map<Object, SelectionPiece> _front = <Object, SelectionPiece>{};

  /// 登记表的版次:每登记、撤销一次加一。探查和框的缓存跟着它作废。
  int _version = 0;

  /// 这一帧里各段的框。
  Duration? _bandFrame;
  final Map<SelectionPiece, Rect> _bands = <SelectionPiece, Rect>{};

  _Probe? _probe;

  /// 按住选区起点的那些段(见 [_Forwarded._held])。
  final Set<_Forwarded> _heldPieces = <_Forwarded>{};
  Offset? _refreshedAt;

  /// 新的一轮终点事件开始时,按住的段按新落点各重算一遍。
  ///
  /// 终点查找从一段上面越过去之后,框架不再把终点事件交给它。指针挪到它下面、
  /// 后面之后它该进选区(整段都在落点前面),而它的选区不会自己变。
  void _refreshHeld(SelectionEdgeUpdateEvent event) {
    if (_heldPieces.isEmpty || _refreshedAt == event.globalPosition) {
      return;
    }
    _refreshedAt = event.globalPosition;
    for (final _Forwarded piece in _heldPieces.toList()) {
      piece._redispatch(event);
    }
  }

  /// 登记上来的各段文字,按登记的先后。
  List<SelectionPiece> get pieces =>
      List<SelectionPiece>.unmodifiable(_pieces.values);

  // 只有登记处改它。

  void _record(Selectable selectable, int depth, Object owner) {
    final SelectionPiece? known = _pieces[selectable];
    if (known == null ||
        known.depth != depth ||
        !identical(known.owner, owner)) {
      final SelectionPiece piece = SelectionPiece(selectable, depth, owner);
      _pieces[selectable] = piece;
      // 这个合并处理器登记上来时,把它代理的那个名单和它对上。
      final SelectionContainerDelegate? merged = _mergedDelegateOf(selectable);
      if (merged != null) {
        _front[merged] = piece;
      }
      _changed();
    }
  }

  void _release(Selectable selectable) {
    _heldPieces.removeWhere(
      (_Forwarded piece) => identical(piece.inner, selectable),
    );
    if (_pieces.remove(selectable) == null) {
      return;
    }
    final SelectionContainerDelegate? merged = _mergedDelegateOf(selectable);
    if (merged != null && identical(_front[merged]?.selectable, selectable)) {
      _front.remove(merged);
    }
    _changed();
  }

  void _changed() {
    _version++;
    _probe = null;
    _bands.clear();
  }

  /// 这一段在登记表里的那一条。
  SelectionPiece? pieceOf(Selectable selectable) => _pieces[selectable];

  /// [piece] 在窗口里的框:框架给它排序用的那一个。这一帧里再问时直接给。
  Rect? bandOf(SelectionPiece piece) {
    _syncFrame();
    final Rect? cached = _bands[piece];
    if (cached != null) {
      return cached;
    }
    final Selectable selectable = piece.selectable;
    final Matrix4 transform = selectable.getTransformTo(null);
    Rect? band;
    for (final Rect rect in selectable.boundingBoxes) {
      final Rect global = MatrixUtils.transformRect(transform, rect);
      band = band == null ? global : band.expandToInclude(global);
    }
    if (band != null) {
      _bands[piece] = band;
    }
    return band;
  }

  /// 换了一帧:各段的位置可能变了。
  void _syncFrame() {
    final Duration frame =
        SchedulerBinding.instance.currentSystemFrameTimeStamp;
    if (_bandFrame != frame) {
      _bandFrame = frame;
      _bands.clear();
      _probe = null;
    }
  }

  /// [from] 与 [target] 各自往上走——一段所在的名单在上一层名单里由谁代表——
  /// 走到同一个名单为止:那个名单里的两条。走到头也没有共同的名单时 null。
  (SelectionPiece, SelectionPiece)? commonList(
    SelectionPiece from,
    SelectionPiece target,
  ) {
    final Map<Object, SelectionPiece> ancestors = <Object, SelectionPiece>{};
    SelectionPiece mine = from;
    for (var up = 0; up < 16; up++) {
      final Object? owner = mine.owner;
      if (owner == null) {
        break;
      }
      ancestors[owner] = mine;
      final SelectionPiece? front = _front[owner];
      if (front == null) {
        break;
      }
      mine = front;
    }
    SelectionPiece theirs = target;
    for (var up = 0; up < 16; up++) {
      final Object? owner = theirs.owner;
      if (owner == null) {
        return null;
      }
      final SelectionPiece? mate = ancestors[owner];
      if (mate != null) {
        return (mate, theirs);
      }
      final SelectionPiece? front = _front[owner];
      if (front == null) {
        return null;
      }
      theirs = front;
    }
    return null;
  }

  /// [a] 与 [b] 在它们共同的名单([pair] 的两段同在一个名单里)里的先后:负数是
  /// a 在前。
  ///
  /// 以框架自己的名单为准。它给各段排序用的比较不满足传递(同一行里高矮不一
  /// 的段,两两比较的结果会互相矛盾),排出来的先后取决于各段进名单的先后,每次
  /// 开始选区时还会重排一遍;逐对比较算出来的先后可能与名单不一致,照它作答,
  /// 查找就在目标前面停下。名单取不到、或者里面找不到这两段时,退回逐对比较。
  int listOrder((SelectionPiece, SelectionPiece) pair, Rect a, Rect b) {
    final Object? owner = pair.$1.owner;
    if (owner is MultiSelectableSelectionContainerDelegate) {
      final List<Selectable> selectables = owner.selectables;
      int? first;
      int? second;
      for (var i = 0; i < selectables.length; i++) {
        final Selectable inner = originalOf(selectables[i]);
        if (identical(inner, pair.$1.selectable)) {
          first ??= i;
        } else if (identical(inner, pair.$2.selectable)) {
          second ??= i;
        }
        if (first != null && second != null) {
          return first.compareTo(second);
        }
      }
    }
    return _compareScreenOrder(a, b);
  }

  /// 压在 [globalPosition] 上的那段已登记的文字;没有时 null。
  ///
  /// 先在渲染树上做命中测试,看指针底下是哪个文字段,再按「变换矩阵和尺寸都
  /// 相同」到登记表里找它——框架登记上来的每一段,几何就是它下面那个渲染对象
  /// 的。不参与选字的文字没有登记,所以找不到。
  SelectionPiece? textAt(Offset globalPosition) {
    _syncFrame();
    final _Probe? probe = _probe;
    if (probe != null && probe.at == globalPosition) {
      return probe.hit;
    }
    SelectionPiece? hit;
    for (final RenderView view in RendererBinding.instance.renderViews) {
      final HitTestResult result = HitTestResult();
      view.hitTest(result, position: globalPosition);
      for (final HitTestEntry entry in result.path) {
        final HitTestTarget target = entry.target;
        if (target is RenderParagraph || target is RenderEditable) {
          hit = _pieceOfText(target as RenderBox);
          break;
        }
      }
      if (hit != null) {
        break;
      }
    }
    _probe = _Probe(globalPosition, _bandFrame ?? Duration.zero, _version, hit);
    return hit;
  }

  SelectionPiece? _pieceOfText(RenderBox text) {
    final Size size = text.size;
    final Matrix4 transform = text.getTransformTo(null);
    for (final SelectionPiece piece in _pieces.values) {
      final Selectable selectable = piece.selectable;
      if (selectable.size != size) {
        continue;
      }
      if (_samePlace(selectable.getTransformTo(null), transform)) {
        return piece;
      }
    }
    return null;
  }

  static bool _samePlace(Matrix4 a, Matrix4 b) {
    for (var i = 0; i < 16; i++) {
      if ((a.storage[i] - b.storage[i]).abs() > 0.001) {
        return false;
      }
    }
    return true;
  }
}

/// 登记处转交给上面的那一份里的原段(不是转交件时就是它自己)。
Selectable originalOf(Selectable selectable) =>
    selectable is _Forwarded ? selectable.inner : selectable;

/// 框架登记处的中间人:转交给 inner 的是这一段的转交件([_Forwarded]),同时记
/// 一笔(同一段再登记时更新它的层数)。
///
/// 撤销之后不再转交:有的部件在登记处离开页面之后才来撤销自己,这时上面的
/// 登记处可能已经不在了。
class SelectionTracker implements SelectionRegistrar {
  SelectionTracker({
    required this.inner,
    required this.registry,
    required this.depth,
    required this.owner,
  });

  final SelectionRegistrar inner;
  final SelectionRegistry registry;

  /// 这一层登记的段记在登记表里的层数:比套在外面的登记处多 1,页面根部是 0。
  final int depth;

  /// 这一层登记的段最终登记在哪个名单里:套在另一个登记处里面时是它那个名单,
  /// 否则是沿 [inner] 往上第一个名单——滚动区合并处理器的代理,或者页面根部的
  /// 登记处。
  final Object owner;

  final Set<Selectable> _selectables = <Selectable>{};

  /// 每一段交上去的那一份(转交件);撤销时靠它把同一份从上面撤掉。
  final Map<Selectable, _Forwarded> _forwarded = <Selectable, _Forwarded>{};
  bool _released = false;

  /// 先转交、后记账:登记处直接套在另一个登记处里面时(中间没有滚动区),
  /// 转交会让外层把这一段按它的层数记一遍;里层的记录最后落下,才是对的层数。
  /// 外层收到的已经是转交件时原样再往上交,不套两层;登记表里记的都是最里面
  /// 的那一段。
  @override
  void add(Selectable selectable) {
    if (_released || !_selectables.add(selectable)) {
      return;
    }
    final _Forwarded forward =
        selectable is _Forwarded ? selectable : _Forwarded(selectable, this);
    _forwarded[selectable] = forward;
    inner.add(forward);
    registry._record(originalOf(selectable), depth, owner);
  }

  @override
  void remove(Selectable selectable) {
    if (_released || !_selectables.remove(selectable)) {
      return;
    }
    registry._release(originalOf(selectable));
    inner.remove(_forwarded.remove(selectable)!);
  }

  /// 登记处离开页面:还留着的那几段从两边一起撤掉。
  void release() {
    if (_released) {
      return;
    }
    _released = true;
    for (final Selectable selectable in _selectables) {
      registry._release(originalOf(selectable));
      inner.remove(_forwarded[selectable]!);
    }
    _selectables.clear();
    _forwarded.clear();
  }
}

/// 登记处转交给上面的那一份:各处都原样交给 [inner],拖选的起点、终点事件
/// 例外,分三种情形改了再交或者不交。
///
/// 框架找落点不看指针底下是哪个部件:把名单里的各段按屏幕顺序排好,逐个问
/// 「落点在你之后吗」,遇到第一个答「在我之前」的就停。多栏布局里行与行没有
/// 严格对齐时,排序在目标前面、实际整行在按下位置下面的那一段会让查找提前
/// 停下,指针底下的文字拖不动。转交件在中间,按情形纠正:
///
/// 1. 落点压在一段已登记的文字上、而这一段不是它、也不包含它:这一段不是目标。
///    这一条边收在哪里按视觉上的先后:在目标左边或者上面的,收在自己的末尾;在
///    右边或者下面的,收在开头。拖动时框架会给终点新走过的每一段补发「起点
///    事件」,位置是最初按下的点;不这样收,同一行左边那一格会把按下点算成
///    「在我之上」而整格进选区。给框架的答案,按这一段与目标(或包含它的那一
///    格)在名单里的先后:
///    · 排在目标前面的,终点查找答「之后」——查找照名单的顺序逐个问,答「之前」
///      查找就停在它这里,走不到目标。起点查找照旧答「之前」:选区的起点因此
///      落在它上面(或者它前面那一段上),拖动再经过它时它才进得了选区。起点
///      在它上面而它是空的,框架会把起点挪到后面的段上,所以终点查找越过它的
///      时候把它按住(见 [value])。
///    · 排在目标后面的,终点查找在它在目标之前时答「之后」(同一行左边的那一
///      格,按下点在它上沿之上时框架自己会答「之前」),其余答「之前」。
///    先后以框架自己的名单为准(见 [SelectionRegistry.listOrder])。落点在留白
///    上时不改:这时框架的答案(停在按下位置下面的第一段之前)本来就是对的。
/// 2. 上面的滚动区把「自己下方的落点」换成无穷大再发下来:拿它算不出文字里
///    的位置,落到这一段的末尾再交(落点见 [_endOf])。
/// 3. 落点在合并处理器(滚动区)的范围里、压着一段不在它里面的文字时(浮在列表
///    上的文字):里面的选区不动,答「之后」。合并处理器排在名单里同一线的最左
///    边,不会被问「之前」。它上方、下方的落点照旧交给它:滚动区自己把落点
///    挪到自己的左上角或者换成无穷大,答案本来就在对;左右两边、高度范围里的
///    也是——改了的话,指针拖到滚动区右边缘外一点点时它会把「落点在全部内容
///    之后」报上去,下面的行整行进选区。
///
/// 另有一处沿用的规则:落点不在这一段的上下沿之内、又在它左边时,把落点挪到
/// 它的左沿(纵坐标不动)。
///
/// 框架给滚动区的规则是「落点在滚动区的左边或者上边,就算在它前面」。页签条
/// 这类窄的横向滚动条在页面上方居中时,在下面的卡片上从左往右拖,起点落在
/// 页签条左边,框架就把页签条算成「在选区起点之前」,指针拖到它右边时整条被
/// 选中。整段都在落点上下的东西,选不选只看上下,不看左右;落在它右边的本来
/// 就算得对,不用管。纵坐标照旧交给框架,它自己按「整段在落点上面」算;拖选
/// 不是从这条滚动条里开始的时,也不会触发它自动滚动。文字段不受影响:框架
/// 对它们的规则本来就是整段在落点上面或者下面时只看上下。
class _Forwarded implements Selectable {
  _Forwarded(this.inner, this.tracker);

  final Selectable inner;
  final SelectionTracker tracker;

  /// 里面是滚动区的合并处理器:里面的各段在它这里并成一段。
  late final bool merged = _mergedDelegateOf(inner) != null;

  /// 终点查找从这一段上面越了过去,而这一段是空的:框架的选区起点多半就定在它
  /// 上面,按住——见 [value]。
  bool _held = false;

  void _setHeld(bool held) {
    if (held == _held) {
      return;
    }
    _held = held;
    if (held) {
      tracker.registry._heldPieces.add(this);
    } else {
      tracker.registry._heldPieces.remove(this);
    }
  }

  /// 按住期间每一轮终点事件都按新落点重算一遍(见登记处的 `_refreshHeld`)。
  void _redispatch(SelectionEdgeUpdateEvent event) {
    _dispatch(event);
  }

  /// 这一段在窗口里的框,与框架给它排序用的那一个相同。
  Rect? get band {
    final Matrix4 transform = inner.getTransformTo(null);
    Rect? band;
    for (final Rect rect in inner.boundingBoxes) {
      final Rect global = MatrixUtils.transformRect(transform, rect);
      band = band == null ? global : band.expandToInclude(global);
    }
    return band;
  }

  /// 同一条边的事件,落点换成 [to]。
  static SelectionEdgeUpdateEvent _moved(
    SelectionEdgeUpdateEvent event,
    Offset to,
  ) {
    final bool isEnd = event.type == SelectionEventType.endEdgeUpdate;
    return isEnd
        ? SelectionEdgeUpdateEvent.forEnd(
            globalPosition: to,
            granularity: event.granularity,
          )
        : SelectionEdgeUpdateEvent.forStart(
            globalPosition: to,
            granularity: event.granularity,
          );
  }

  /// 这一段末尾的落点:右沿外 1 像素、下沿上。
  ///
  /// 不取「下沿之下」:登记的是文字外面那一层容器,[band] 是它的绘制范围,文字
  /// 的线框比它高时(框被压矮、文字溢出),下沿之下还落在文字线里、又在这一段
  /// 左沿上,文字段按框架的规则算成「同一行左边」,收到的是开头。右沿之外、下沿
  /// 上,不管框比文字高还是矮,都算「右下」。
  static Offset _endOf(Rect band) => Offset(band.right + 1, band.bottom);

  /// 把这条边收拢到自己的末尾([after] 为真)或开头。
  void _settle(
    SelectionEdgeUpdateEvent event,
    Rect band, {
    required bool after,
  }) {
    final Offset to = after
        ? _endOf(band)
        : Offset(band.left - 1, band.top - 1);
    inner.dispatchSelectionEvent(_moved(event, to));
  }

  @override
  SelectionResult dispatchSelectionEvent(SelectionEvent event) {
    final SelectionRegistry registry = tracker.registry;
    if (event is! SelectionEdgeUpdateEvent) {
      _setHeld(false);
      return inner.dispatchSelectionEvent(event);
    }
    if (event.type == SelectionEventType.endEdgeUpdate) {
      registry._refreshHeld(event);
    }
    // 每次交给这一段,上一次按住的起点先放开;只有终点查找越过它的那一次重新
    // 按住。
    _setHeld(false);
    return _dispatch(event);
  }

  SelectionResult _dispatch(SelectionEvent event) {
    if (event is! SelectionEdgeUpdateEvent) {
      return inner.dispatchSelectionEvent(event);
    }
    final SelectionRegistry registry = tracker.registry;
    final Rect? band = this.band;
    if (band == null) {
      return inner.dispatchSelectionEvent(event);
    }
    final Offset at = event.globalPosition;
    if (!at.dx.isFinite || !at.dy.isFinite) {
      return inner.dispatchSelectionEvent(_moved(event, _endOf(band)));
    }
    // 整段都在落点上下的东西,选不选只看上下,不看左右(见类注末段)。
    Offset local = at;
    if (!(band.top <= local.dy && local.dy <= band.bottom) &&
        local.dx < band.left) {
      local = Offset(band.left, local.dy);
      event = _moved(event, local);
    }
    final bool inside = band.contains(local);
    final SelectionPiece? me = registry.pieceOf(inner);
    // 指针真正在的位置压在哪段已登记的文字上。落在自己的范围里、自己又不是
    // 合并处理器时不用查:那一种情形不改答案。
    final SelectionPiece? target = me == null || (inside && !merged)
        ? null
        : registry.textAt(at);
    if (me == null || target == null || identical(target.selectable, inner)) {
      return inner.dispatchSelectionEvent(event);
    }
    final SelectionResult natural = inner.dispatchSelectionEvent(event);
    if (natural == SelectionResult.pending) {
      return natural;
    }
    // 这一段与目标各自的名单在上一层里由谁代表,走到同一个名单为止。
    final (SelectionPiece, SelectionPiece)? pair = registry.commonList(
      me,
      target,
    );
    final Rect? pressedBand = registry.bandOf(target);
    final Rect? mine = pair == null ? band : registry.bandOf(pair.$1);
    final Rect? other = pair == null ? pressedBand : registry.bandOf(pair.$2);
    if (pressedBand == null || mine == null || other == null) {
      return natural;
    }
    if (inside) {
      // 落点在自己的范围里,只有「合并处理器的范围盖住了一段不在它里面的文字」
      // (浮在列表上的文字)这一种要改:里面的选区不动,答「之后」,查找接着走到
      // 那段文字。它排在名单里同一线的最左边(范围从页面的左沿起),不会被问
      // 「之前」。目标就在自己里面的不改。
      if (pair == null || identical(pair.$1.selectable, pair.$2.selectable)) {
        return natural;
      }
      return SelectionResult.next;
    }
    // 情形 1:边按视觉上的先后收——在目标之前的收到末尾,在目标之后的收到开头。
    final bool before = _visuallyBefore(band, pressedBand);
    final bool after = _visuallyBefore(pressedBand, band);
    final int order = pair == null
        ? _compareScreenOrder(mine, other)
        : registry.listOrder(pair, mine, other);
    if (before) {
      if (natural != SelectionResult.next) {
        _settle(event, band, after: true);
      }
    } else if (natural != SelectionResult.previous) {
      _settle(event, band, after: false);
    }
    final bool isEnd = event.type == SelectionEventType.endEdgeUpdate;
    if (order < 0) {
      // 排在目标前面。终点查找答「之后」:查找照名单的顺序逐个问,答「之前」就
      // 停在它这里,走不到目标。它在落点之后而自己是空的,框架的选区起点多半
      // 就定在它上面(见下面起点查找的那条),框架下次更新几何时会把起点挪到后
      // 面的段上——拖动再经过它时它就进不了选区。按住。
      if (isEnd) {
        if (after) {
          _setHeld(_selectsNothing());
        }
        return SelectionResult.next;
      }
      // 起点查找照旧:它在落点之后时答「之前」,查找停在它这里,选区的起点因此
      // 落在它上面(或者它前面那一段上),终点查找越过它时它才进得了选区。
      return before ? SelectionResult.next : SelectionResult.previous;
    }
    // 排在目标后面。终点查找:它在目标之前(同一行左边的那一格,按下点在它上
    // 沿之上)时答「之后」,查找才走得到目标;其余答「之前」。起点查找到不了
    // 这里,答什么都一样。
    if (isEnd && before) {
      return SelectionResult.next;
    }
    return SelectionResult.previous;
  }

  /// 这一段现在有没有选中东西。
  bool _selectsNothing() {
    final SelectedContentRange? range = inner.getSelection();
    return range == null || range.startOffset == range.endOffset;
  }

  /// 对框架报的几何。[inner] 的,只在按住起点时把状态报成「有选区」。
  @override
  SelectionGeometry get value {
    final SelectionGeometry geometry = inner.value;
    return _held
        ? geometry.copyWith(status: SelectionStatus.uncollapsed)
        : geometry;
  }

  @override
  void addListener(VoidCallback listener) => inner.addListener(listener);

  @override
  void removeListener(VoidCallback listener) => inner.removeListener(listener);

  @override
  void pushHandleLayers(LayerLink? startHandle, LayerLink? endHandle) =>
      inner.pushHandleLayers(startHandle, endHandle);

  @override
  SelectedContent? getSelectedContent() => inner.getSelectedContent();

  @override
  SelectedContentRange? getSelection() => inner.getSelection();

  @override
  int get contentLength => inner.contentLength;

  @override
  Matrix4 getTransformTo(RenderObject? ancestor) =>
      inner.getTransformTo(ancestor);

  @override
  Size get size => inner.size;

  @override
  List<Rect> get boundingBoxes => inner.boundingBoxes;

  /// 不转交:这一份没有自己的东西,原段的清理由原段自己管。
  @override
  void dispose() {}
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
    final PageSelectionController? controller = PageSelectionScope.maybeOf(
      context,
    );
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
        owner: _listOwner(inner),
      );
    } else {
      return;
    }
    old?.release();
  }

  /// 这一层登记的段最终登记在哪个名单里:沿登记处往上,第一个名单——滚动区
  /// 合并处理器的代理,或页面根部的登记处。列表项外层的保活容器只是把登记
  /// 原样转交给上面,自己不是名单,跳过它。
  Object _listOwner(SelectionRegistrar inner) {
    Object list = inner;
    // 逐层往上走祖先:最近的那个登记处就是 inner,它不是名单时接着往上。
    context.visitAncestorElements((Element ancestor) {
      final Widget widget = ancestor.widget;
      if (widget is! SelectionRegistrarScope) {
        return true;
      }
      final SelectionRegistrar? registrar = widget.registrar;
      if (registrar is SelectionTracker) {
        list = registrar.owner;
        return false;
      }
      if (registrar is SelectionContainerDelegate) {
        list = registrar;
        return false;
      }
      if (registrar != null) {
        list = registrar;
      }
      return true;
    });
    return list;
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
