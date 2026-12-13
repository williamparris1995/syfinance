/// F82 拼装函数(design.md 的 L5、L8;spec 的 FR-4 到 FR-6)。
///
/// 框架复制时把各段选中的文字直接首尾拼接,相邻两个金额会连成一串数字。
/// 这里把每段选中的文字按它在窗口里的位置和行、格的标记拼成剪贴板里的
/// 文字:同一行里格与格之间是制表符,行与行之间是换行,一个格里叠着几行
/// 小字时它们之间是空格。
library;

import 'dart:math' as math;

import 'package:flutter/rendering.dart';

import 'copy_markers.dart';
import 'selection_tracker_scope.dart';

/// 纯函数:每段选中的文字、它在窗口里的位置、行与格的标记 → 剪贴板里的
/// 字符串。没有文字时返回空串。
String assembleSelectedText(List<SelectedText> texts, List<CopyMarker> markers) {
  // 1. 清理:图标字体的字符、占位字符删掉;段内部的换行与制表符换成空格。
  final List<_Seg> segs = <_Seg>[];
  for (final SelectedText text in texts) {
    final _Seg? seg = _segment(text.text, text.rects, text.depth);
    if (seg != null) {
      segs.add(seg);
    }
  }
  return _assemble(segs, markers);
}

/// 最细一层里带选区的段(design.md L5 的第 1、2 步):复制和落点判断共用。
List<SelectionPiece> finestSelected(List<SelectionPiece> pieces) =>
    <SelectionPiece>[for (final _Seg seg in _finest(pieces)) seg.piece!];

/// 落点在不在选中的文字上(design.md 的 L6 第 2 步):最细一层里有一段带选区,
/// 并且落点在它某个选中矩形的范围之内——上下各放宽 3 个、左右各放宽 1 个逻辑
/// 像素(字与字之间、行与行之间的空隙算进去,点在字的边缘上也算)。
bool selectedTextContains(List<SelectionPiece> pieces, Offset globalPosition) {
  for (final _Seg seg in _finest(pieces)) {
    for (final Rect rect in seg.rects) {
      if (rect.left - 1 <= globalPosition.dx &&
          globalPosition.dx <= rect.right + 1 &&
          rect.top - 3 <= globalPosition.dy &&
          globalPosition.dy <= rect.bottom + 3) {
        return true;
      }
    }
  }
  return false;
}

/// 最细一层里带选区的段做完第 1 步(清理)和第 2 步(剔除合并件)。
List<_Seg> _finest(List<SelectionPiece> pieces) {
  final List<_Seg> segs = _readSelection(pieces);
  _dropAggregates(segs);
  return segs;
}

/// design.md L5 的签名:从登记表里的段读出选中内容,交给拼装。
String assembleCopyText(List<SelectionPiece> pieces, List<CopyMarker> markers) =>
    _assemble(_readSelection(pieces), markers);

/// 第 1 步(清理)之后的一段:没有矩形、或者清理之后没有文字的,丢弃。
_Seg? _segment(String text, List<Rect> rects, int depth, [SelectionPiece? piece]) {
  if (rects.isEmpty) return null;
  final String cleaned = _clean(text);
  return cleaned.isEmpty ? null : _Seg(cleaned, rects, depth, piece);
}

/// 从登记表里的段读出选中的内容,做完第 1 步。
List<_Seg> _readSelection(List<SelectionPiece> pieces) {
  final List<_Seg> segs = <_Seg>[];
  for (final SelectionPiece piece in pieces) {
    final SelectedText? text = selectedTextOf(piece);
    if (text == null) continue;
    final _Seg? seg = _segment(text.text, text.rects, text.depth, piece);
    if (seg != null) {
      segs.add(seg);
    }
  }
  return segs;
}

/// 第 2 步到第 4 步:剔除合并件、归属、出行、排序。
String _assemble(List<_Seg> segs, List<CopyMarker> markers) {
  _dropAggregates(segs);
  if (segs.isEmpty) return '';

  // 2. 归属:行标记、格标记各扫一遍,取范围包含第一个矩形的中心、面积最小
  //    的那个。
  final List<_Box> rowBoxes = _boxes(markers, CopyMarkerKind.row);
  final List<_Box> cellBoxes = _boxes(markers, CopyMarkerKind.cell);
  final List<_Seg> byY = List<_Seg>.of(segs)..sort(_byCentreY);
  _assign(byY, rowBoxes, (_Seg seg, _Box box) => seg.row = box);
  _assign(byY, cellBoxes, (_Seg seg, _Box box) => seg.cell = box);

  // 3. 出行:有行标记的项各出一行,没有行标记的文字按视觉行分。
  final List<_Line> lines = <_Line>[];
  final Map<CopyMarker, List<_Seg>> rowSegs = <CopyMarker, List<_Seg>>{};
  final List<_Seg> loose = <_Seg>[];
  for (final _Seg seg in segs) {
    final _Box? row = seg.row;
    if (row == null) {
      loose.add(seg);
    } else {
      rowSegs.putIfAbsent(row.marker, () => <_Seg>[]).add(seg);
    }
  }
  rowSegs.forEach((CopyMarker marker, List<_Seg> inRow) {
    lines.add(_markedLine(marker.rect(), inRow));
  });
  for (final List<_Seg> line in _visualLines(loose, (_Seg s) => s.rects.first)) {
    line.sort(_byLeft);
    lines.add(_Line(
      line.map((_Seg s) => s.text).join('\t'),
      line.map((_Seg s) => s.rects.first.top).reduce(math.min),
      line.map((_Seg s) => s.rects.first.left).reduce(math.min),
    ));
  }

  // 4. 所有的行按上沿排,并排的(上沿相同)按左沿排,再按出现的先后。
  final List<int> order = List<int>.generate(lines.length, (int i) => i)
    ..sort((int a, int b) {
      final int byTop = lines[a].top.compareTo(lines[b].top);
      if (byTop != 0) return byTop;
      final int byLeft = lines[a].left.compareTo(lines[b].left);
      return byLeft != 0 ? byLeft : a.compareTo(b);
    });
  return order.map((int i) => lines[i].text).join('\n');
}

final RegExp _inlineBreaks = RegExp(r'[\r\n\t]+');

String _clean(String text) {
  final StringBuffer buffer = StringBuffer();
  for (final int code in text.runes) {
    if ((code >= 0xE000 && code <= 0xF8FF) || code == 0xFFFC) continue;
    buffer.writeCharCode(code);
  }
  return buffer.toString().replaceAll(_inlineBreaks, ' ').trim();
}

/// 剔除合并件:一段的某个矩形与层数更深的段的矩形有重叠(相等也算),它就是
/// 滚动区合并出来的那一份。合并件的范围是从里面各段算出来的,但两边分开算,
/// 可能差几个像素——账户卡悬停时整张卡上移 2 像素,网格合并出来的那一份比文字
/// 自己的矩形高 2 像素,一个套不住另一个——所以不要求「套着」,有重叠就算;只是
/// 挨着的不算。矩形按上沿排好,每个矩形只看纵向与它沾边的那几段,不逐个比较。
void _dropAggregates(List<_Seg> segs) {
  int maxDepth = 0;
  for (final _Seg seg in segs) {
    if (seg.depth > maxDepth) maxDepth = seg.depth;
  }
  if (maxDepth == 0) return;
  final List<_Entry> entries = <_Entry>[
    for (final _Seg seg in segs)
      for (final Rect rect in seg.rects) _Entry(rect, seg.depth),
  ]..sort((_Entry a, _Entry b) => a.rect.top.compareTo(b.rect.top));
  final List<double> tops = <double>[for (final _Entry entry in entries) entry.rect.top];
  // 与当前矩形有纵向重叠的段,上沿最多比当前矩形的上沿高出去它自己的高度;
  // 从那里往下的那一段才可能重叠。
  double tallest = 0;
  for (final _Entry entry in entries) {
    if (entry.rect.height > tallest) tallest = entry.rect.height;
  }
  segs.removeWhere((_Seg seg) {
    if (seg.depth >= maxDepth) return false;
    for (final Rect rect in seg.rects) {
      for (int i = _lowerBound(tops, rect.top - tallest);
          i < entries.length && entries[i].rect.top < rect.bottom;
          i++) {
        if (entries[i].depth > seg.depth && rect.overlaps(entries[i].rect)) {
          return true;
        }
      }
    }
    return false;
  });
}

/// 第一个不小于 [key] 的位置。
int _lowerBound(List<double> values, double key) {
  int lo = 0;
  int hi = values.length;
  while (lo < hi) {
    final int mid = (lo + hi) ~/ 2;
    if (values[mid] < key) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  return lo;
}

List<_Box> _boxes(List<CopyMarker> markers, CopyMarkerKind kind) {
  final List<_Box> boxes = <_Box>[
    for (final CopyMarker marker in markers)
      if (marker.kind == kind) _Box(marker, marker.rect()),
  ];
  boxes.sort((_Box a, _Box b) => a.rect.top.compareTo(b.rect.top));
  return boxes;
}

/// 按纵坐标扫过去:[segs] 已按第一个矩形的中心从上到下排好,[boxes] 已按
/// 上沿排好。盖着当前位置的标记留在活动集里(只有几层),取范围包含中心、
/// 面积最小的那个。
void _assign(List<_Seg> segs, List<_Box> boxes, void Function(_Seg seg, _Box box) assign) {
  final List<_Box> active = <_Box>[];
  int next = 0;
  for (final _Seg seg in segs) {
    final Offset centre = seg.rects.first.center;
    while (next < boxes.length && boxes[next].rect.top <= centre.dy) {
      active.add(boxes[next++]);
    }
    active.removeWhere((_Box box) => box.rect.bottom < centre.dy);
    _Box? best;
    for (final _Box box in active) {
      if (box.rect.contains(centre) && (best == null || box.area < best.area)) {
        best = box;
      }
    }
    if (best != null) assign(seg, best);
  }
}

/// 有行标记的项出一行。格是项里每个有选中文字的格标记各算一格,不在格里
/// 的段各自算一格。各格的第一行文字两两上下都有重叠,按表格行排(格按横
/// 坐标);否则按卡片的视觉行取。两种都连成一行,格与格之间是制表符。
_Line _markedLine(Rect rowRect, List<_Seg> segs) {
  final Map<CopyMarker, List<_Seg>> byCell = <CopyMarker, List<_Seg>>{};
  final List<List<_Seg>> cells = <List<_Seg>>[];
  for (final _Seg seg in segs) {
    final _Box? cell = seg.cell;
    if (cell == null) {
      cells.add(<_Seg>[seg]);
    } else {
      byCell.putIfAbsent(cell.marker, () {
        final List<_Seg> created = <_Seg>[];
        cells.add(created);
        return created;
      }).add(seg);
    }
  }
  // 各格的第一行文字:格里最靠上的那一段(同高取靠左的)。
  final List<_Seg> firsts = <_Seg>[
    for (final List<_Seg> cell in cells)
      cell.reduce((_Seg a, _Seg b) => _above(a, b) ? a : b),
  ];
  int byLeft(int a, int b) => firsts[a].rects.first.left.compareTo(firsts[b].rects.first.left);
  final List<int> order = List<int>.generate(cells.length, (int i) => i);
  if (_allOverlapVertically(firsts)) {
    order.sort(byLeft);
  } else {
    final List<({_Seg seg, int index})> items = <({_Seg seg, int index})>[
      for (int i = 0; i < cells.length; i++) (seg: firsts[i], index: i),
    ];
    final List<int> card = <int>[];
    for (final List<({_Seg seg, int index})> line
        in _visualLines(items, (item) => item.seg.rects.first)) {
      card.addAll(line.map((item) => item.index).toList()..sort(byLeft));
    }
    order
      ..clear()
      ..addAll(card);
  }
  return _Line(
    order.map((int i) => _cellText(cells[i])).join('\t'),
    rowRect.top,
    rowRect.left,
  );
}

String _cellText(List<_Seg> cell) {
  final List<_Seg> sorted = List<_Seg>.of(cell)
    ..sort((_Seg a, _Seg b) => _above(a, b) ? -1 : (_above(b, a) ? 1 : 0));
  return sorted.map((_Seg s) => s.text).join(' ');
}

/// 按视觉行分:按中心的纵坐标从上到下;一段与当前行里每一段的纵向重叠都
/// 超过较矮一段的一半,才并入当前行,否则另起一行。
List<List<T>> _visualLines<T>(List<T> items, Rect Function(T item) rect) {
  final List<T> sorted = List<T>.of(items)
    ..sort((T a, T b) => rect(a).center.dy.compareTo(rect(b).center.dy));
  final List<List<T>> lines = <List<T>>[];
  for (final T item in sorted) {
    final Rect r = rect(item);
    final List<T>? current = lines.isEmpty ? null : lines.last;
    if (current != null && current.every((T other) => _sharesHeight(rect(other), r) > 0.5)) {
      current.add(item);
    } else {
      lines.add(<T>[item]);
    }
  }
  return lines;
}

/// 两段的纵向重叠占较矮一段的比例(不相交是 0)。
double _sharesHeight(Rect a, Rect b) {
  final double overlap = math.min(a.bottom, b.bottom) - math.max(a.top, b.top);
  if (overlap <= 0) return 0;
  final double shorter = math.min(a.height, b.height);
  return shorter <= 0 ? 1 : overlap / shorter;
}

bool _allOverlapVertically(List<_Seg> segs) {
  for (int i = 0; i < segs.length; i++) {
    for (int j = i + 1; j < segs.length; j++) {
      if (_sharesHeight(segs[i].rects.first, segs[j].rects.first) <= 0) return false;
    }
  }
  return true;
}

/// [a] 在 [b] 的上面,或者同高但在它左边。
bool _above(_Seg a, _Seg b) {
  final Rect p = a.rects.first;
  final Rect q = b.rects.first;
  return p.top < q.top || (p.top == q.top && p.left <= q.left);
}

int _byCentreY(_Seg a, _Seg b) => a.rects.first.center.dy.compareTo(b.rects.first.center.dy);

int _byLeft(_Seg a, _Seg b) => a.rects.first.left.compareTo(b.rects.first.left);

/// 一段选中的文字:清理后的文字、每一行选中文字的矩形(窗口坐标)、层数,
/// 以及它在登记表里的那一段(拼装函数的纯函数入口没有)。
class _Seg {
  _Seg(this.text, this.rects, this.depth, [this.piece]);

  final String text;
  final List<Rect> rects;
  final int depth;
  final SelectionPiece? piece;
  _Box? row;
  _Box? cell;
}

/// 一个行标记或格标记,连同它这一次算出来的范围。
class _Box {
  _Box(this.marker, this.rect) : area = rect.width * rect.height;

  final CopyMarker marker;
  final Rect rect;
  final double area;
}

/// 剔除合并件时用的一条:一个矩形和它的层数。
class _Entry {
  _Entry(this.rect, this.depth);

  final Rect rect;
  final int depth;
}

/// 拼出来的一行:文字,和用来排序的上沿、左沿。
class _Line {
  _Line(this.text, this.top, this.left);

  final String text;
  final double top;
  final double left;
}
