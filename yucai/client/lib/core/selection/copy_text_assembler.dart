/// F82 拼装函数(design.md 的 L5、L8;spec 的 FR-4 到 FR-6)。
///
/// 框架复制时把各段选中的文字直接首尾拼接,相邻两个金额会连成一串数字。
/// 这里把每段选中的文字按它在窗口里的位置和行、格的标记拼成剪贴板里的
/// 文字:同一行里格与格之间是制表符,行与行之间是换行,一个格里叠着几行
/// 小字时它们之间是空格;并排着读成一格的几段(接排标记,如货币符与金额)
/// 按屏幕上的样子首尾相接,中间没有分隔。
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
  final String raw = _strip(text);
  final String cleaned = raw.trim();
  if (cleaned.isEmpty) return null;
  return _Seg(cleaned, rects, depth, piece: piece, raw: raw);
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

  // 2. 归属:行标记、格与接排标记各扫一遍,取范围包含第一个矩形的中心、面积
  //    最小的那个。
  final List<_Box> rowBoxes = _boxes(markers, CopyMarkerKind.row);
  final List<_Box> cellBoxes = _cellBoxes(markers);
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
  // 没有行标记的文字:同一个接排标记里的几段先并成一段,再按视觉行分。
  for (final List<_Seg> line
      in _visualLines(_mergeRuns(loose), (_Seg s) => s.rects.first)) {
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

String _strip(String text) {
  final StringBuffer buffer = StringBuffer();
  for (final int code in text.runes) {
    if ((code >= 0xE000 && code <= 0xF8FF) || code == 0xFFFC) continue;
    buffer.writeCharCode(code);
  }
  return buffer.toString().replaceAll(_inlineBreaks, ' ');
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

/// 格标记与接排标记都当格用:接排标记里的几段算一格。
List<_Box> _cellBoxes(List<CopyMarker> markers) {
  final List<_Box> boxes = <_Box>[
    for (final CopyMarker marker in markers)
      if (marker.kind != CopyMarkerKind.row) _Box(marker, marker.rect()),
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
  // 各格是不是接排标记:是的话格里的各段原样相接,不用空格。
  final List<bool> runs = <bool>[];
  for (final _Seg seg in segs) {
    final _Box? cell = seg.cell;
    if (cell == null) {
      cells.add(<_Seg>[seg]);
      runs.add(false);
    } else {
      byCell.putIfAbsent(cell.marker, () {
        final List<_Seg> created = <_Seg>[];
        cells.add(created);
        runs.add(cell.marker.kind == CopyMarkerKind.run);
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
    order.map((int i) => _cellText(cells[i], run: runs[i])).join('\t'),
    rowRect.top,
    rowRect.left,
  );
}

String _cellText(List<_Seg> cell, {bool run = false}) {
  if (run) {
    return _runOrder(cell).map((_Seg s) => s.raw).join();
  }
  final List<_Seg> sorted = List<_Seg>.of(cell)..sort(_byReadingOrder);
  return sorted.map((_Seg s) => s.text).join(' ');
}

/// 接排标记里各段先后的读法:先按视觉行分行(行里各段上下有重叠),行与行按
/// 上下,同一行里从左到右。不按上沿排:并排的货币符比数字矮、底边对齐,上沿在
/// 数字的上沿之下。
List<_Seg> _runOrder(List<_Seg> run) {
  final List<_Seg> out = <_Seg>[];
  for (final List<_Seg> line in _visualLines(run, (_Seg s) => s.rects.first)) {
    line.sort(_byLeft);
    out.addAll(line);
  }
  return out;
}

/// [segs] 里在同一个接排标记里的各段并成一段(先出现的那个位置上),别的段原样
/// 留着。
List<_Seg> _mergeRuns(List<_Seg> segs) {
  // 每一项是一段,或者一个接排标记里的几段(按先后排好之前)。
  final List<Object> items = <Object>[];
  final Map<CopyMarker, List<_Seg>> byRun = <CopyMarker, List<_Seg>>{};
  for (final _Seg seg in segs) {
    final _Box? box = seg.cell;
    if (box == null || box.marker.kind != CopyMarkerKind.run) {
      items.add(seg);
      continue;
    }
    final List<_Seg>? group = byRun[box.marker];
    if (group == null) {
      final List<_Seg> created = <_Seg>[seg];
      byRun[box.marker] = created;
      items.add(created);
    } else {
      group.add(seg);
    }
  }
  return <_Seg>[
    for (final Object item in items)
      if (item is List<_Seg>) _joinedRun(item) else item as _Seg,
  ];
}

/// 接排标记里的几段并成的一段:各段按先后排好、文字原样相接。矩形:左右取
/// 各段的并集;上下取各段共有的那一段(货币符矮、底边对齐时就是货币符的那一
/// 段)——按视觉行分组时它仍落在原先最矮的那一段所在的那一行,不会因为变高了
/// 把下面的说明文字并进来。各段上下不重叠(折成了几行)时上下也取并集。
_Seg _joinedRun(List<_Seg> run) {
  final List<_Seg> sorted = _runOrder(run);
  double top = -double.infinity;
  double bottom = double.infinity;
  double left = double.infinity;
  double right = -double.infinity;
  double highest = double.infinity;
  double lowest = -double.infinity;
  for (final _Seg seg in sorted) {
    for (final Rect rect in seg.rects) {
      top = math.max(top, rect.top);
      bottom = math.min(bottom, rect.bottom);
      left = math.min(left, rect.left);
      right = math.max(right, rect.right);
      highest = math.min(highest, rect.top);
      lowest = math.max(lowest, rect.bottom);
    }
  }
  final Rect box = bottom < top
      ? Rect.fromLTRB(left, highest, right, lowest)
      : Rect.fromLTRB(left, top, right, bottom);
  final String raw = sorted.map((_Seg s) => s.raw).join();
  return _Seg(raw.trim(), <Rect>[box], sorted.first.depth, raw: raw);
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

/// 阅读先后:先按上沿、再按左沿;两样都相同算相等(不借 [_above]:它在位置
/// 完全相同的两段上两个方向都答「是」,比较器就自相矛盾)。
int _byReadingOrder(_Seg a, _Seg b) {
  final Rect p = a.rects.first;
  final Rect q = b.rects.first;
  final int byTop = p.top.compareTo(q.top);
  return byTop != 0 ? byTop : p.left.compareTo(q.left);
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
/// 以及它在登记表里的那一段(拼装函数的纯函数入口没有)。[raw] 是清理之后没裁
/// 两端的文字:接排的几段相接时用它,字与字之间的空格留着。
class _Seg {
  _Seg(this.text, this.rects, this.depth, {this.piece, required this.raw});

  final String text;
  final String raw;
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
