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
