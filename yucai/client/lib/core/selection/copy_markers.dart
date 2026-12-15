/// F82 复制标记(design.md 的 L4、ADR-4)。
///
/// 选中的文字就是高亮的文字,拼装只决定它们之间的分隔。标记只在几何关系分
/// 不出来的地方才需要:哪几段文字属于同一行(或者同一张卡片),哪几段叠在
/// 同一个格里。标记只声明结构,不含文字。
library;

import 'package:flutter/widgets.dart';

import 'page_text_selection.dart';

/// 标记的种类:列表里的一项(一行,或者一张卡片),一项里的一个格,或者并排
/// 着读成一格的几段文字。
enum CopyMarkerKind { row, cell, run }

/// 控制器记下的一条标记:种类,和到用到时才计算的范围(窗口坐标)。
class CopyMarker {
  const CopyMarker({required this.kind, required this.rect});

  final CopyMarkerKind kind;
  final Rect Function() rect;
}

/// 列表里的一项(一行,或者一张卡片):复制出来占一行。
class CopyRow extends StatefulWidget {
  const CopyRow({super.key, required this.child});

  final Widget child;

  @override
  State<CopyRow> createState() => _CopyRowState();
}

class _CopyRowState extends _CopyMarkerState<CopyRow> {
  _CopyRowState() : super(CopyMarkerKind.row);

  @override
  Widget get child => widget.child;
}

/// 一项里上下叠着几行文字的格:这几行之间用空格连接。
class CopyCell extends StatefulWidget {
  const CopyCell({super.key, required this.child});

  final Widget child;

  @override
  State<CopyCell> createState() => _CopyCellState();
}

class _CopyCellState extends _CopyMarkerState<CopyCell> {
  _CopyCellState() : super(CopyMarkerKind.cell);

  @override
  Widget get child => widget.child;
}

/// 并排着读成一格的几段文字:货币符与金额、括号与百分比、斜杠两边的两个数。
/// 复制出来各段按屏幕上的样子首尾相接、中间没有分隔,算一格。上下叠着几行
/// 文字的格用 [CopyCell]。
class CopyRun extends StatefulWidget {
  const CopyRun({super.key, required this.child});

  final Widget child;

  @override
  State<CopyRun> createState() => _CopyRunState();
}

class _CopyRunState extends _CopyMarkerState<CopyRun> {
  _CopyRunState() : super(CopyMarkerKind.run);

  @override
  Widget get child => widget.child;
}

/// 三种标记共用的状态:构建时向控制器登记一个标记,销毁时撤销;控制器换了
/// 就从旧的那边撤掉、登记到新的;外面没有页面级组件时不登记。
abstract class _CopyMarkerState<T extends StatefulWidget> extends State<T> {
  _CopyMarkerState(this.kind);

  final CopyMarkerKind kind;
  late final CopyMarker _marker = CopyMarker(kind: kind, rect: _rect);
  PageSelectionController? _controller;

  /// 标记包着的内容。
  Widget get child;

  /// 标记那个盒子在窗口里的范围;到用时才计算,滚动之后也是对的。
  Rect _rect() {
    final RenderObject? box = context.findRenderObject();
    if (box is RenderBox && box.hasSize) {
      return box.localToGlobal(Offset.zero) & box.size;
    }
    return Rect.zero;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final PageSelectionController? controller =
        PageSelectionScope.maybeOf(context);
    if (identical(controller, _controller)) {
      return;
    }
    _controller?.removeCopyMarker(_marker);
    _controller = controller;
    controller?.addCopyMarker(_marker);
  }

  @override
  void dispose() {
    _controller?.removeCopyMarker(_marker);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => child;
}
