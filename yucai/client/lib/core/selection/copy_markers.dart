/// F82 复制标记(design.md 的 L4、ADR-4)。
///
/// 选中的文字就是高亮的文字,拼装只决定它们之间的分隔。标记只在几何关系分
/// 不出来的地方才需要:哪几段文字属于同一行(或者同一张卡片),哪几段叠在
/// 同一个格里。标记只声明结构,不含文字。
library;

import 'dart:ui' show Rect;

/// 标记的种类:列表里的一项(一行,或者一张卡片),或者一项里的一个格。
enum CopyMarkerKind { row, cell }

/// 控制器记下的一条标记:种类,和到用到时才计算的范围(窗口坐标)。
class CopyMarker {
  const CopyMarker({required this.kind, required this.rect});

  final CopyMarkerKind kind;
  final Rect Function() rect;
}
