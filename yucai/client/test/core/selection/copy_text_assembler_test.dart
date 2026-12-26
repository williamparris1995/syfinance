// F82 拼装函数:每段选中的文字、它在窗口里的位置、行与格的标记 → 剪贴板里的
// 字符串。规则见 spec 的 FR-4 到 FR-6、design.md 的 L5;期望值全部照 spec
// 开头的示例数据手写,不用被测的代码算。
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yucai_client/core/selection/copy_markers.dart';
import 'package:yucai_client/core/selection/copy_text_assembler.dart';
import 'package:yucai_client/core/selection/selection_tracker_scope.dart';

Rect rr(double l, double t, double w, double h) => Rect.fromLTWH(l, t, w, h);

SelectedText seg(String text, List<Rect> rects, {int depth = 0}) =>
    SelectedText(text: text, rects: rects, depth: depth);

CopyMarker rowM(Rect r) => CopyMarker(kind: CopyMarkerKind.row, rect: () => r);

CopyMarker cellM(Rect r) => CopyMarker(kind: CopyMarkerKind.cell, rect: () => r);
CopyMarker runM(Rect r) => CopyMarker(kind: CopyMarkerKind.run, rect: () => r);

/// spec 示例数据的一行(逻辑像素)。行高 36;日期 x 0;描述格 x 56 宽 140,
/// 上面一行在 dy + 4、小字在 dy + 20;分类 x 204;账户 x 362;金额 x 520;
/// 单行的格都在 dy + 10、高 16。
///
/// 两行一起出现时「打车」那一行在上(dy = 0),日期分隔在 y 40,
/// 「午餐」那一行在 dy = 56——与 spec FR-5 的场景(按日期降序)同一个次序。
List<SelectedText> dachePieces(double dy) => <SelectedText>[
      seg('12-13', <Rect>[rr(0, dy + 10, 40, 16)]),
      seg('打车', <Rect>[rr(56, dy + 4, 28, 16)]),
      seg('招行卡', <Rect>[rr(56, dy + 20, 42, 14)]),
      seg('交通', <Rect>[rr(204, dy + 10, 28, 16)]),
      seg('招行卡', <Rect>[rr(362, dy + 10, 42, 16)]),
      seg('¥28.00', <Rect>[rr(520, dy + 10, 56, 16)]),
    ];

List<SelectedText> lunchPieces(double dy) => <SelectedText>[
      seg('12-12', <Rect>[rr(0, dy + 10, 40, 16)]),
      seg('午餐', <Rect>[rr(56, dy + 4, 28, 16)]),
      seg('招行卡', <Rect>[rr(56, dy + 20, 42, 14)]),
      seg('餐饮', <Rect>[rr(204, dy + 10, 28, 16)]),
      seg('招行卡', <Rect>[rr(362, dy + 10, 42, 16)]),
      seg('¥35.00', <Rect>[rr(520, dy + 10, 56, 16)]),
    ];

List<CopyMarker> rowMarkers(double dy) => <CopyMarker>[
      rowM(rr(0, dy, 600, 36)),
      cellM(rr(56, dy, 140, 36)),
    ];

SelectedText daySeparator() => seg('12 月 12 日 · 周六 · 1 笔', <Rect>[rr(0, 40, 150, 16)]);

/// 一段替身:固定交出一段选中的文字和几个矩形,坐标系整体平移 [shift]。
class _FakeSelectable with Selectable {
  _FakeSelectable(this.text, this.rects, {this.shift = Offset.zero});

  final String? text;
  final List<Rect> rects;
  final Offset shift;

  @override
  SelectedContent? getSelectedContent() =>
      text == null ? null : SelectedContent(plainText: text!);

  @override
  SelectionGeometry get value => SelectionGeometry(
      selectionRects: rects,
      status: SelectionStatus.uncollapsed,
      hasContent: true);

  @override
  Matrix4 getTransformTo(RenderObject? ancestor) =>
      Matrix4.translationValues(shift.dx, shift.dy, 0);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('拼装出来的文字', () {
    test('没有矩形的段丢弃', () {
      expect(
        assembleSelectedText(<SelectedText>[
          seg('没有矩形', <Rect>[]),
          seg('有矩形', <Rect>[rr(0, 0, 40, 16)]),
        ], const <CopyMarker>[]),
        '有矩形',
      );
    });
    test('整行复制:格间制表符,格里的两行小字用空格连接(FR-4、FR-6)', () {
      expect(assembleSelectedText(lunchPieces(56), rowMarkers(56)),
          '12-12\t午餐 招行卡\t餐饮\t招行卡\t¥35.00');
    });

    test('一行里只选中间几个格:没选到的格和下面的小字不在里面(FR-4)', () {
      // 金额格打了格标记却没有选中的文字:它不出现在结果里。
      expect(
          assembleSelectedText(<SelectedText>[
            seg('午餐', <Rect>[rr(56, 60, 28, 16)]),
            seg('餐饮', <Rect>[rr(204, 66, 28, 16)]),
          ], <CopyMarker>[...rowMarkers(56), cellM(rr(500, 56, 120, 36))]),
          '午餐\t餐饮');
    });

    test('描述格里的账户小字(FR-6)', () {
      expect(
          assembleSelectedText(<SelectedText>[
            seg('餐', <Rect>[rr(70, 60, 14, 16)]),
            seg('招行卡', <Rect>[rr(56, 76, 42, 14)]),
            seg('餐饮', <Rect>[rr(204, 66, 28, 16)]),
            seg('招行卡', <Rect>[rr(362, 66, 42, 16)]),
            seg('¥35.00', <Rect>[rr(520, 66, 56, 16)]),
          ], rowMarkers(56)),
          '餐 招行卡\t餐饮\t招行卡\t¥35.00');
    });

    test('两行整行复制:行间换行,中间的日期分隔各占一行(FR-5)', () {
      expect(
          assembleSelectedText(
              <SelectedText>[...dachePieces(0), daySeparator(), ...lunchPieces(56)],
              <CopyMarker>[...rowMarkers(0), ...rowMarkers(56)]),
          '12-13\t打车 招行卡\t交通\t招行卡\t¥28.00\n'
          '12 月 12 日 · 周六 · 1 笔\n'
          '12-12\t午餐 招行卡\t餐饮\t招行卡\t¥35.00');
    });

    test('两行各只选到一部分(FR-5)', () {
      expect(
          assembleSelectedText(<SelectedText>[
            seg('车', <Rect>[rr(84, 4, 14, 16)]),
            seg('招行卡', <Rect>[rr(56, 20, 42, 14)]),
            seg('交通', <Rect>[rr(204, 10, 28, 16)]),
            seg('招行卡', <Rect>[rr(362, 10, 42, 16)]),
            seg('¥28.00', <Rect>[rr(520, 10, 56, 16)]),
            daySeparator(),
            ...lunchPieces(56),
          ], <CopyMarker>[...rowMarkers(0), ...rowMarkers(56)]),
          '车 招行卡\t交通\t招行卡\t¥28.00\n'
          '12 月 12 日 · 周六 · 1 笔\n'
          '12-12\t午餐 招行卡\t餐饮\t招行卡\t¥35.00');
    });

    test('详情页上下两项:没有标记的文字按视觉行排(FR-5)', () {
      expect(
          assembleSelectedText(<SelectedText>[
            seg('金额', <Rect>[rr(0, 0, 28, 16)]),
            seg('¥35.00', <Rect>[rr(120, 0, 56, 16)]),
            seg('分类', <Rect>[rr(0, 32, 28, 16)]),
            seg('餐饮', <Rect>[rr(120, 32, 28, 16)]),
          ], const <CopyMarker>[]),
          '金额\t¥35.00\n分类\t餐饮');
    });

    test('货币符与金额接成一格:各段原样相接,中间没有分隔(FR-6)', () {
      // 「¥」与「380.00」是两段文字(底边对齐),读了接排标记;右边同行、底边也
      // 对齐的还有一段不在标记里。
      expect(
          assembleSelectedText(<SelectedText>[
            seg('¥', <Rect>[rr(0, 22, 14, 20)]),
            seg('380.00', <Rect>[rr(18, 0, 150, 42)]),
            seg('支出', <Rect>[rr(190, 26, 32, 16)]),
          ], <CopyMarker>[runM(rr(0, 0, 168, 42))]),
          '¥380.00\t支出');
    });

    test('接排的几段里字与字之间的空格留着:读出来就是屏幕上的一句话(FR-6)', () {
      expect(
          assembleSelectedText(<SelectedText>[
            seg('总市值 ', <Rect>[rr(0, 0, 56, 16)]),
            seg('¥12.00', <Rect>[rr(56, 0, 48, 16)]),
            seg(' (', <Rect>[rr(104, 0, 12, 16)]),
            seg('+1.00%', <Rect>[rr(116, 0, 48, 16)]),
            seg(')', <Rect>[rr(164, 0, 6, 16)]),
          ], <CopyMarker>[runM(rr(0, 0, 170, 16))]),
          '总市值 ¥12.00 (+1.00%)');
    });

    test('行里的接排标记算一格,与别的格之间是制表符;只选到一段时也是一格(FR-4、FR-6)', () {
      expect(
          assembleSelectedText(<SelectedText>[
            seg('¥', <Rect>[rr(520, 66, 14, 16)]),
            seg('35.00', <Rect>[rr(534, 66, 42, 16)]),
            seg('餐饮', <Rect>[rr(204, 66, 28, 16)]),
          ], <CopyMarker>[...rowMarkers(56), runM(rr(518, 56, 60, 36))]),
          '餐饮\t¥35.00');
      expect(
          assembleSelectedText(<SelectedText>[
            seg('35.00', <Rect>[rr(534, 66, 42, 16)]),
          ], <CopyMarker>[...rowMarkers(56), runM(rr(518, 56, 60, 36))]),
          '35.00');
    });

    test('报表页上下两段是换行;折行的段落文字只出一次(FR-5)', () {
      expect(
          assembleSelectedText(<SelectedText>[
            seg('第一段', <Rect>[
              rr(0, 0, 600, 16),
              rr(0, 16, 600, 16),
              rr(0, 32, 600, 16),
            ]),
            seg('第二段', <Rect>[rr(0, 64, 120, 16)]),
          ], const <CopyMarker>[]),
          '第一段\n第二段');
    });

    test('账户卡:各格的第一行不都上下重叠,按卡片处理,整张卡是一行(FR-10)', () {
      // 卡片名在第二行几格的右边:按横坐标排会把第二行排到前面,所以必须是按卡片的视觉行取。
      expect(
          assembleSelectedText(<SelectedText>[
            seg('招商银行信用卡', <Rect>[rr(120, 12, 112, 16)]),
            seg('储蓄卡', <Rect>[rr(120, 28, 42, 14)]),
            seg('本期欠款', <Rect>[rr(16, 56, 56, 14)]),
            seg('¥2,978.69', <Rect>[rr(16, 70, 70, 16)]),
            seg('未出账', <Rect>[rr(174, 56, 42, 14)]),
            seg('¥651.50', <Rect>[rr(174, 70, 62, 16)]),
          ], <CopyMarker>[
            rowM(rr(0, 0, 320, 88)),
            cellM(rr(8, 8, 304, 40)),
            cellM(rr(8, 52, 150, 40)),
            cellM(rr(166, 52, 150, 40)),
          ]),
          '招商银行信用卡 储蓄卡\t本期欠款 ¥2,978.69\t未出账 ¥651.50');
    });

    test('嵌套的行标记:归到范围最小的那个', () {
      expect(
          assembleSelectedText(<SelectedText>[
            seg('小计', <Rect>[rr(400, 12, 28, 16)]),
            seg('12-12', <Rect>[rr(0, 54, 40, 16)]),
            seg('午餐', <Rect>[rr(56, 48, 28, 16)]),
            seg('¥35.00', <Rect>[rr(520, 54, 56, 16)]),
          ], <CopyMarker>[
            rowM(rr(0, 0, 600, 80)),
            rowM(rr(0, 44, 600, 36)),
          ]),
          '小计\n12-12\t午餐\t¥35.00');
    });

    test('并排的两张卡:上沿相同,按左沿排', () {
      expect(
          assembleSelectedText(<SelectedText>[
            seg('乙卡', <Rect>[rr(220, 10, 40, 16)]),
            seg('甲卡', <Rect>[rr(20, 10, 40, 16)]),
          ], <CopyMarker>[
            rowM(rr(200, 0, 180, 36)),
            rowM(rr(0, 0, 180, 36)),
          ]),
          '甲卡\n乙卡');
    });

    test('上下两段只搭上不到一半:分成两行', () {
      expect(
          assembleSelectedText(<SelectedText>[
            seg('甲', <Rect>[rr(0, 0, 100, 20)]),
            seg('乙', <Rect>[rr(0, 14, 100, 20)]),
          ], const <CopyMarker>[]),
          '甲\n乙');
    });

    test('上下两段搭上一半以上:并在同一行,格间制表符', () {
      expect(
          assembleSelectedText(<SelectedText>[
            seg('甲', <Rect>[rr(0, 0, 100, 20)]),
            seg('乙', <Rect>[rr(150, 8, 100, 20)]),
          ], const <CopyMarker>[]),
          '甲\t乙');
    });

    test('格的先后、标记的先后、登记的先后都不影响结果', () {
      expect(assembleSelectedText(lunchPieces(56).reversed.toList(), rowMarkers(56).reversed.toList()),
          '12-12\t午餐 招行卡\t餐饮\t招行卡\t¥35.00');
    });

    test('图标字体的字符和占位字符剔除;删完没有文字的段丢弃(FR-6)', () {
      expect(
          assembleSelectedText(<SelectedText>[
            seg('\uE900', <Rect>[rr(0, 0, 14, 14)]),
            seg('\uFFFC¥35.00', <Rect>[rr(20, 0, 56, 16)]),
          ], const <CopyMarker>[]),
          '¥35.00');
      expect(assembleSelectedText(<SelectedText>[seg('\uE900', <Rect>[rr(0, 0, 14, 14)])], const <CopyMarker>[]), '');
    });

    test('滚动区合并出来的那一份剔除,只用最细一层的段', () {
      expect(
          assembleSelectedText(<SelectedText>[
            seg('日期 8备注 8¥8.00', <Rect>[
              rr(0, 123, 57, 14),
              rr(100, 123, 57, 14),
              rr(260, 123, 71, 14),
            ]),
            seg('日期 8', <Rect>[rr(0, 123, 57, 14)], depth: 1),
            seg('备注 8', <Rect>[rr(100, 123, 57, 14)], depth: 1),
            seg('¥8.00', <Rect>[rr(260, 123, 71, 14)], depth: 1),
          ], const <CopyMarker>[]),
          '日期 8\t备注 8\t¥8.00');
    });

    test('合并件是一个大矩形、套着几段的时候也剔除;层数浅的普通文字留着', () {
      expect(
          assembleSelectedText(<SelectedText>[
            seg('页头标题', <Rect>[rr(0, 0, 80, 16)]),
            seg('行一行二', <Rect>[rr(0, 100, 300, 80)]),
            seg('行一', <Rect>[rr(0, 110, 40, 16)], depth: 1),
            seg('行二', <Rect>[rr(0, 150, 40, 16)], depth: 1),
          ], const <CopyMarker>[]),
          '页头标题\n行一\n行二');
    });

    test('合并件的矩形与里面那一段差几个像素(卡片悬停上移之类):只要重叠就剔除', () {
      // 实测(账户页):鼠标停在卡上时,网格合并出来的那一份比文字自己的矩形高
      // 2 像素,一个套不住另一个;按「套着」判就成了两段。另一个方向(合并件比
      // 文字低)也要剔除:它在文字的上沿之上才开始,只从上沿往下找会漏掉它。
      for (final (double mergedTop, double textTop) in <(double, double)>[
        (402, 404),
        (404, 402),
      ]) {
        expect(
            assembleSelectedText(<SelectedText>[
              seg('招行', <Rect>[rr(217, mergedTop, 33, 21)]),
              seg('招行', <Rect>[rr(217, textTop, 33, 21)], depth: 1),
            ], const <CopyMarker>[]),
            '招行');
      }
    });

    test('层数浅的段与深层的段只是挨着、不重叠:不是合并件,留着', () {
      // 两个方向都写:浅的一段在上(深的那一段贴着它的下沿),浅的一段在下
      // (深的那一段贴着它的上沿——从上沿往上找会找到它)。
      for (final int shallowTop in <int>[0, 16]) {
        expect(
            assembleSelectedText(<SelectedText>[
              if (shallowTop == 0) ...<SelectedText>[
                seg('页头标题', <Rect>[rr(0, 0, 80, 16)]),
                seg('行一', <Rect>[rr(0, 16, 40, 16)], depth: 1),
              ] else ...<SelectedText>[
                seg('行一', <Rect>[rr(0, 0, 40, 16)], depth: 1),
                seg('页脚说明', <Rect>[rr(0, 16, 80, 16)]),
              ],
            ], const <CopyMarker>[]),
            shallowTop == 0 ? '页头标题\n行一' : '行一\n页脚说明');
      }
    });

    test('备注里带回车:换行、回车、制表符各换成一个空格,行列不乱', () {
      expect(
          assembleSelectedText(<SelectedText>[
            seg('第一行\n第二行\r\n第三行\t尾', <Rect>[rr(0, 0, 200, 16)]),
          ], const <CopyMarker>[]),
          '第一行 第二行 第三行 尾');
    });

    test('只有空白的段丢弃,不留下空的格或空行', () {
      expect(
          assembleSelectedText(<SelectedText>[
            seg('甲', <Rect>[rr(0, 0, 20, 16)]),
            seg('', <Rect>[rr(40, 0, 20, 16)]),
            seg('  \n ', <Rect>[rr(80, 0, 20, 16)]),
            seg('乙', <Rect>[rr(120, 0, 20, 16)]),
          ], const <CopyMarker>[]),
          '甲\t乙');
    });

    test('一万行、八万段:十秒内拼完,结果是一万行(防逐个比较的退化)', () {
      final List<SelectedText> texts = <SelectedText>[];
      final List<CopyMarker> markers = <CopyMarker>[];
      for (int i = 0; i < 10000; i++) {
        final double top = i * 36.0;
        markers.add(rowM(rr(0, top, 800, 36)));
        for (int c = 0; c < 8; c++) {
          texts.add(seg('r$i c$c', <Rect>[rr(c * 100, top + 10, 80, 16)]));
        }
      }
      final Stopwatch watch = Stopwatch()..start();
      final String result = assembleSelectedText(texts, markers);
      watch.stop();
      final List<String> lines = result.split('\n');
      expect(lines.length, 10000);
      expect(lines.first, 'r0 c0\tr0 c1\tr0 c2\tr0 c3\tr0 c4\tr0 c5\tr0 c6\tr0 c7');
      expect(lines.last, 'r9999 c0\tr9999 c1\tr9999 c2\tr9999 c3\tr9999 c4\tr9999 c5\tr9999 c6\tr9999 c7');
      expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
    });
  });

  group('从登记表里的段读出选中内容', () {
    test('没有选区的段跳过;其余的读出文字,矩形换到窗口坐标', () {
      final List<SelectionPiece> pieces = <SelectionPiece>[
        SelectionPiece(_FakeSelectable('日期', <Rect>[rr(0, 0, 40, 16)], shift: const Offset(100, 200)), 1),
        SelectionPiece(_FakeSelectable(null, <Rect>[]), 1),
        SelectionPiece(_FakeSelectable('金额', <Rect>[rr(100, 0, 56, 16)], shift: const Offset(100, 200)), 1),
      ];
      expect(assembleCopyText(pieces, const <CopyMarker>[]), '日期\t金额');
      final SelectedText? text = selectedTextOf(pieces.first);
      expect(text!.rects, <Rect>[rr(100, 200, 40, 16)]);
      expect(text.depth, 1);
      expect(selectedTextOf(pieces[1]), isNull);
    });

    test('最细一层里带选区的段:没有选区的、只剩图标字符的不在里面,合并件剔除', () {
      final List<SelectionPiece> pieces = <SelectionPiece>[
        // 滚动区合并出来的那一份:套着里面各段的矩形,层数浅。
        SelectionPiece(
            _FakeSelectable('12-10第00笔招行卡', <Rect>[rr(0, 0, 600, 39)]), 0),
        SelectionPiece(_FakeSelectable('12-10', <Rect>[rr(0, 10, 40, 16)]), 1),
        SelectionPiece(_FakeSelectable(null, <Rect>[]), 1),
        SelectionPiece(_FakeSelectable('\uE900', <Rect>[rr(0, 0, 16, 16)]), 1),
        SelectionPiece(_FakeSelectable('第00笔', <Rect>[rr(96, 0, 42, 20)]), 1),
      ];
      expect(finestSelected(pieces), <SelectionPiece>[pieces[1], pieces[4]]);
      expect(assembleCopyText(pieces, const <CopyMarker>[]), '12-10\t第00笔');
    });
  });
}
