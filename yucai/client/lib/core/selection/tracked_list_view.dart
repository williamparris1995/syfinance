/// F82 可建完的列表(design.md 的 L3、ADR-8)。
///
/// 懒构建的列表只把视口附近的行建出来,全选时没建出来的行选不到。[TrackedListView]
/// 是 [ListView] 的子类:全选期间把缓存范围放大到一个有限的大数,已加载的行
/// 全部建出来;平时与 [ListView] 相同。它还把列表的每一段包进选区登记处,
/// 页面根部的登记处因此能看到每一行里各自的文字(design.md 的 L2)。
library;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent, ViewportOffset;

import 'selection_tracker_scope.dart';

/// 全选期间的缓存范围(逻辑像素)。有限的大数:传无穷大会触发语义节点的断言。
const double kBuildAllRowsCacheExtent = 1e7;

/// 全选期间的开关;靠它读标记的部件在开关变化时重建。
class BuildAllRowsScope extends InheritedNotifier<ValueListenable<bool>> {
  const BuildAllRowsScope({
    super.key,
    required super.notifier,
    required super.child,
  });

  /// 现在是不是要把已加载的行全部建出来;上面没有开关时为否。
  static bool of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<BuildAllRowsScope>()
          ?.notifier
          ?.value ??
      false;
}

/// [ListView] 的子类:三个构造函数与 [ListView] 同名,公开的命名参数原样转交
/// (已弃用的 `cacheExtent`、`separated` 的 `findChildIndexCallback` 不转交,用
/// `scrollCacheExtent`、`findItemIndexCallback`)。只做两件事——套登记处、全选
/// 期间放大缓存范围——不改滚动行为。
class TrackedListView extends ListView {
  TrackedListView({
    super.key,
    super.scrollDirection,
    super.reverse,
    super.controller,
    super.primary,
    super.physics,
    super.shrinkWrap,
    super.padding,
    super.itemExtent,
    super.itemExtentBuilder,
    super.prototypeItem,
    super.addAutomaticKeepAlives,
    super.addRepaintBoundaries,
    super.addSemanticIndexes,
    super.scrollCacheExtent,
    super.children,
    super.semanticChildCount,
    super.dragStartBehavior,
    super.keyboardDismissBehavior,
    super.restorationId,
    super.clipBehavior,
    super.hitTestBehavior,
  });

  TrackedListView.builder({
    super.key,
    super.scrollDirection,
    super.reverse,
    super.controller,
    super.primary,
    super.physics,
    super.shrinkWrap,
    super.padding,
    super.itemExtent,
    super.itemExtentBuilder,
    super.prototypeItem,
    required super.itemBuilder,
    super.findChildIndexCallback,
    super.itemCount,
    super.addAutomaticKeepAlives,
    super.addRepaintBoundaries,
    super.addSemanticIndexes,
    super.scrollCacheExtent,
    super.semanticChildCount,
    super.dragStartBehavior,
    super.keyboardDismissBehavior,
    super.restorationId,
    super.clipBehavior,
    super.hitTestBehavior,
  }) : super.builder();

  TrackedListView.separated({
    super.key,
    super.scrollDirection,
    super.reverse,
    super.controller,
    super.primary,
    super.physics,
    super.shrinkWrap,
    super.padding,
    required super.itemBuilder,
    super.findItemIndexCallback,
    required super.separatorBuilder,
    required super.itemCount,
    super.addAutomaticKeepAlives,
    super.addRepaintBoundaries,
    super.addSemanticIndexes,
    super.scrollCacheExtent,
    super.dragStartBehavior,
    super.keyboardDismissBehavior,
    super.restorationId,
    super.clipBehavior,
    super.hitTestBehavior,
  }) : super.separated();

  /// 全选期间把框架建好的视口换成缓存范围放大了的同一个视口:已加载的行全部
  /// 建出来。部件自己不动(部件必须不可变),开关在建视口的时候从上面读。
  @override
  Widget buildViewport(
    BuildContext context,
    ViewportOffset offset,
    AxisDirection axisDirection,
    List<Widget> slivers,
  ) {
    final Widget viewport =
        super.buildViewport(context, offset, axisDirection, slivers);
    if (!BuildAllRowsScope.of(context)) {
      return viewport;
    }
    const ScrollCacheExtent enlarged =
        ScrollCacheExtent.pixels(kBuildAllRowsCacheExtent);
    if (viewport is ShrinkWrappingViewport) {
      return ShrinkWrappingViewport(
        axisDirection: viewport.axisDirection,
        crossAxisDirection: viewport.crossAxisDirection,
        offset: viewport.offset,
        paintOrder: viewport.paintOrder,
        clipBehavior: viewport.clipBehavior,
        scrollCacheExtent: enlarged,
        slivers: viewport.children,
      );
    }
    final Viewport full = viewport as Viewport;
    return Viewport(
      axisDirection: full.axisDirection,
      crossAxisDirection: full.crossAxisDirection,
      anchor: full.anchor,
      offset: full.offset,
      center: full.center,
      scrollCacheExtent: enlarged,
      paintOrder: full.paintOrder,
      clipBehavior: full.clipBehavior,
      slivers: full.children,
    );
  }

  /// 列表的每一段都包进选区登记处:行里各自的文字登记到里层,滚动区合并出来
  /// 的那一份留在外层(design.md 的 L2)。
  @override
  List<Widget> buildSlivers(BuildContext context) => <Widget>[
        for (final Widget sliver in super.buildSlivers(context))
          SelectionTrackerScope(child: sliver),
      ];
}

/// 给不是 [ListView] 子类的按需构建列表用(拖拽排序列表):随开关重建,把当前
/// 的标记交给 builder。
class BuildAllRows extends StatelessWidget {
  const BuildAllRows({super.key, required this.builder});

  /// 第二个参数:现在是不是要把已加载的行全部建出来。
  final Widget Function(BuildContext context, bool buildAll) builder;

  @override
  Widget build(BuildContext context) => builder(context, BuildAllRowsScope.of(context));
}
