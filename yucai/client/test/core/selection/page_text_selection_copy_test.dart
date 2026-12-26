// F82 复制:Ctrl+C 走应用自己的拼装(design.md 的 L8、ADR-2);复制标记随行
// 登记、随行撤销(design.md 的 L4)。
//
// 页面是 PageTextSelection 包着示例数据的两行和中间的日期分隔:上面一行
// 「打车」,下面一行「午餐」。期望值照 spec 开头的示例数据手写。拖选的按下点、
// 松开点落在字的里面(测试字体里每个字一样宽)。从描述格往右拖的几条,按下点
// 放在描述文字的下半部分:真应用里日期格的上沿在描述文字的中线附近,按下点在
// 它之上时同一行左边的日期格会进选区(见 code-ledger.md 任务 3 的发现)。
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:yucai_client/core/selection/copy_markers.dart';
import 'package:yucai_client/core/selection/page_text_selection.dart';
import 'package:yucai_client/core/selection/selection_tracker_scope.dart';
import 'package:yucai_client/core/selection/tracked_list_view.dart';

import 'selection_test_support.dart';

const String kDacheLine = '12-13\t打车 招行卡\t交通\t招行卡\t¥28.00';
const String kLunchLine = '12-12\t午餐 招行卡\t餐饮\t招行卡\t¥35.00';
const String kSeparator = '12 月 12 日 · 周六 · 1 笔';

/// 示例数据的页面;[rows] 换掉默认的两行,[extra] 追加在最后。
Widget samplePage({List<Widget>? rows, Widget? extra}) => MaterialApp(
      home: Scaffold(
        body: PageTextSelection(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              ...rows ?? defaultRows(),
              if (extra != null) extra,
            ],
          ),
        ),
      ),
    );

List<Widget> defaultRows() => <Widget>[
      sampleTxnRow(
          date: '12-13',
          desc: '打车',
          sub: '招行卡',
          category: '交通',
          account: '招行卡',
          amount: '¥28.00'),
      sampleDaySeparator(kSeparator),
      sampleTxnRow(
          date: '12-12',
          desc: '午餐',
          sub: '招行卡',
          category: '餐饮',
          account: '招行卡',
          amount: '¥35.00'),
    ];

Future<void> pumpPage(
  WidgetTester t, {
  List<Widget>? rows,
  Widget? extra,
}) async {
  installClipboardMock(t);
  await t.pumpWidget(samplePage(rows: rows, extra: extra));
  // 路由稳定下来之后过渡门才挂选区组件:挂上去之后再出一帧。
  await t.pump();
}

Finder lunchText() => find.text('午餐');
Finder lunchAmount() => find.text('¥35.00');

/// 拖到 [amount] 的最后一个字的右下:松开点在最后一个字的后一半、从上沿往下
/// 18 像素(在描述格小字的上沿之下,所以小字会进选区)。
Offset amountBottomRight(WidgetTester t, Finder amount) =>
    charPointAt(t, amount, 5, fx: 0.8, fromTop: 18);

/// 列表页:[count] 行,行高 39;[boxHeight] 是列表可视范围的高。
Future<void> pumpListPage(
  WidgetTester t, {
  required int count,
  double boxHeight = 200,
  ScrollController? controller,
}) async {
  installClipboardMock(t);
  await t.pumpWidget(MaterialApp(
    home: Scaffold(
      body: PageTextSelection(
        child: SizedBox(
          height: boxHeight,
          child: TrackedListView.builder(
            controller: controller,
            itemCount: count,
            itemBuilder: (_, int i) => sampleTxnRow(
              date: '12-1$i',
              desc: '第$i$i笔',
              sub: '招行卡',
              category: '餐饮',
              account: '招行卡',
              amount: '¥$i.00',
            ),
          ),
        ),
      ),
    ),
  ));
  await t.pump();
}

String rowLine(int i) => '12-1$i\t第$i$i笔 招行卡\t餐饮\t招行卡\t¥$i.00';

int markersOf(PageSelectionController c, CopyMarkerKind kind) =>
    c.copyMarkers.where((CopyMarker m) => m.kind == kind).length;

/// [markers] 里的行标记在窗口里的范围。
List<Rect> markerRects(List<CopyMarker> markers) => <Rect>[
      for (final CopyMarker m in markers)
        if (m.kind == CopyMarkerKind.row) m.rect(),
    ];

/// 页面上每个建出来的行(CopyRow)在窗口里的范围。
List<Rect> builtRowRects(WidgetTester t) => <Rect>[
      for (final Element e in find.byType(CopyRow, skipOffstage: false).evaluate())
        t.getRect(find.byWidget(e.widget, skipOffstage: false)),
    ];

void main() {
  testWidgets('只选了一段:Ctrl+C 之后剪贴板就是那段(FR-3)', (t) async {
    await pumpPage(t);
    // 从「午」字里拖到「午」「餐」两字的分界。
    await dragSelectPoints(
        t, charPointAt(t, lunchText(), 0, fx: 0.2), charPointAt(t, lunchText(), 1, fx: 0.4));
    await pressCtrlC(t);
    expect(lastCopied, '午');
  });

  testWidgets('整行复制(FR-4)', (t) async {
    await pumpPage(t, rows: <Widget>[defaultRows()[2]]);
    // 从日期格第一个字的左上拖到金额格最后一个字的右下。
    await dragSelectPoints(
        t,
        charPointAt(t, find.text('12-12'), 0, fx: 0.2, fromTop: 2),
        amountBottomRight(t, lunchAmount()));
    await pressCtrlC(t);
    expect(lastCopied, kLunchLine);
  });

  testWidgets('一行里只选中间几个格(FR-4)', (t) async {
    await pumpPage(t, rows: <Widget>[defaultRows()[2]]);
    // 从描述格的开头拖到分类格的结尾:日期格、描述格下面的小字和别的格都不在选区里。
    await dragSelectPoints(
        t,
        charPointAt(t, lunchText(), 0, fx: 0.2, fromTop: 14),
        charPointAt(t, find.text('餐饮'), 1, fx: 0.8));
    await pressCtrlC(t);
    expect(lastCopied, '午餐\t餐饮');
  });

  testWidgets('两行整行复制,中间隔着日期分隔(FR-5)', (t) async {
    await pumpPage(t);
    await dragSelectPoints(
        t,
        charPointAt(t, find.text('12-13'), 0, fx: 0.2, fromTop: 2),
        amountBottomRight(t, lunchAmount()));
    await pressCtrlC(t);
    expect(lastCopied, '$kDacheLine\n$kSeparator\n$kLunchLine');
  });

  testWidgets('两行各只选到一部分(FR-5)', (t) async {
    await pumpPage(t);
    // 从「打车」两个字的中间拖到「午餐」那一行金额格的右下:第一行只选到「车」
    // 往后的部分,日期格不在里面;下面整行都在。
    await dragSelectPoints(
        t,
        charPointAt(t, find.text('打车'), 1, fx: 0.1, fromTop: 14),
        amountBottomRight(t, lunchAmount()));
    await pressCtrlC(t);
    expect(lastCopied, '车 招行卡\t交通\t招行卡\t¥28.00\n$kSeparator\n$kLunchLine');
  });

  testWidgets('描述格里的账户小字用空格连接(FR-6)', (t) async {
    await pumpPage(t, rows: <Widget>[defaultRows()[2]]);
    // 从描述「午」「餐」两个字的中间拖到同一行金额格的右下。
    await dragSelectPoints(
        t,
        charPointAt(t, lunchText(), 1, fx: 0.1, fromTop: 14),
        amountBottomRight(t, lunchAmount()));
    await pressCtrlC(t);
    expect(lastCopied, '餐 招行卡\t餐饮\t招行卡\t¥35.00');
  });

  testWidgets('行里的图标和头像字排除之后不进复制结果(FR-6)', (t) async {
    await pumpPage(t, rows: <Widget>[
      sampleTxnRow(
          date: '12-12',
          desc: '午餐',
          sub: '招行卡',
          category: '餐饮',
          account: '招行卡',
          amount: '¥35.00',
          iconBox: true,
          avatar: true),
    ]);
    await dragSelectPoints(
        t,
        charPointAt(t, find.text('12-12'), 0, fx: 0.2, fromTop: 2),
        amountBottomRight(t, lunchAmount()));
    await pressCtrlC(t);
    expect(lastCopied, kLunchLine);
  });

  testWidgets('图标字体的字符被拖选进去时,复制结果里没有它(FR-6)', (t) async {
    const String text = '$kSampleIconGlyph午餐$kSampleIconGlyph';
    await pumpPage(t, rows: const <Widget>[CopyRow(child: Text(text))]);
    await dragSelectPoints(
        t, charPointAt(t, find.text(text), 0, fx: 0.2), charPointAt(t, find.text(text), 2, fx: 0.8));
    await pressCtrlC(t);
    expect(lastCopied, '午餐');
  });

  testWidgets('并排的两段文字读了接排标记:登记为 run,拖选复制出来接成一格(FR-6)', (t) async {
    await pumpPage(
      t,
      extra: const Padding(
        padding: EdgeInsets.only(top: 20),
        child: Row(
          children: <Widget>[
            CopyRun(
              child: Row(children: <Widget>[
                Text('¥'),
                SizedBox(width: 4),
                Text('35.00'),
              ]),
            ),
            SizedBox(width: 10),
            Text('支出'),
          ],
        ),
      ),
    );
    final PageSelectionController controller = pageControllerOf(t);
    expect(markersOf(controller, CopyMarkerKind.run), 1,
        reason: '接排标记登记到控制器上');

    // 从「¥」的左边拖到「支出」的右边:三段都进选区。
    final Rect symbol = t.getRect(find.text('¥'));
    final Rect chip = t.getRect(find.text('支出'));
    await dragSelectPoints(
        t, Offset(symbol.left + 1, symbol.center.dy), Offset(chip.right - 1, chip.center.dy));
    await pressCtrlC(t);
    expect(lastCopied, '¥35.00\t支出',
        reason: '货币符与金额是一格;右边同行的文字另是一格,中间是制表符');
  });

  testWidgets('焦点在输入框里:Ctrl+C 复制的是输入框里选中的字(FR-3)', (t) async {
    final TextEditingController editing = TextEditingController(text: '备注 abc');
    addTearDown(editing.dispose);
    await pumpPage(t, extra: TextField(controller: editing));
    // 页身上另有一处选区。
    await dragSelectPoints(
        t,
        charPointAt(t, find.text('12-12'), 0, fx: 0.2, fromTop: 2),
        amountBottomRight(t, lunchAmount()));
    await t.tap(find.byType(TextField));
    editing.selection = const TextSelection(baseOffset: 3, extentOffset: 6);
    await t.pump();
    await pressCtrlC(t);
    expect(lastCopied, 'abc');
  });

  testWidgets('页面级组件的焦点节点不在 Tab 键的遍历序列里:按一次 Tab 落到页身的第一个控件上', (t) async {
    await t.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: PageTextSelection(child: TextField()),
      ),
    ));
    await t.pump();
    final FocusNode page = pageControllerOf(t).focusNode;
    expect(page.canRequestFocus, isTrue,
        reason: '夹具前提:拖选、右键、全选之后仍能把焦点要回页身');

    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pump();

    expect(FocusManager.instance.primaryFocus, isNot(same(page)),
        reason: '页身的焦点节点没有可见的表现,不该是 Tab 键的一个停靠点');
    expect(t.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus, isTrue,
        reason: '接线之前按一次 Tab 就到页身的第一个控件,接线之后照旧');
  });

  testWidgets('没有选区时复制什么都不做', (t) async {
    await pumpPage(t);
    final PageSelectionController controller = pageControllerOf(t);
    expect(controller.hasSelection, isFalse);
    expect(controller.selectedPieces, isEmpty);
    // 焦点给到页身,快捷键走到了应用的复制动作。
    controller.focusNode.requestFocus();
    await t.pump();
    await pressCtrlC(t);
    expect(lastCopied, isNull);
    await controller.copy();
    expect(lastCopied, isNull);
  });

  testWidgets('有选区时:hasSelection 为真,选中的段是最细一层里带选区的那些', (t) async {
    await pumpPage(t, rows: <Widget>[defaultRows()[2]]);
    await dragSelectPoints(
        t, charPointAt(t, lunchText(), 0, fx: 0.2), charPointAt(t, lunchText(), 1, fx: 0.4));
    final PageSelectionController controller = pageControllerOf(t);
    expect(controller.hasSelection, isTrue);
    expect(controller.selectedPieces, hasLength(1));
    expect(controller.selectedPieces.single.selectable.getSelectedContent()?.plainText, '午');
  });

  testWidgets('标记随列表项销毁而撤销', (t) async {
    await pumpListPage(t, count: 3);
    final PageSelectionController controller = pageControllerOf(t);
    expect(builtRows(t), 3);
    expect(markersOf(controller, CopyMarkerKind.row), 3);
    expect(markersOf(controller, CopyMarkerKind.cell), 3);
    final List<CopyMarker> before = controller.copyMarkers;
    expect(before, hasLength(6));

    // 列表少了两行:那两行的行标记、格标记一并撤销,留下的还是第一行的那两个。
    await pumpListPage(t, count: 1);
    expect(builtRows(t), 1);
    final List<CopyMarker> after = controller.copyMarkers;
    expect(after, hasLength(2));
    expect(after[0], same(before[0]));
    expect(after[1], same(before[1]));
    for (final CopyMarker gone in before.skip(2)) {
      expect(controller.copyMarkers, isNot(contains(gone)));
    }

    // 又多回来两行:新行带新标记。
    await pumpListPage(t, count: 3);
    expect(markersOf(controller, CopyMarkerKind.row), 3);
    expect(markersOf(controller, CopyMarkerKind.cell), 3);
    expect(controller.copyMarkers.where((CopyMarker m) => !before.contains(m)), hasLength(4));
  });

  testWidgets('滚出预建区的行,标记随之撤销', (t) async {
    final ScrollController scroll = ScrollController();
    addTearDown(scroll.dispose);
    await pumpListPage(t, count: 300, boxHeight: 80, controller: scroll);
    final PageSelectionController controller = pageControllerOf(t);
    final int built = builtRows(t);
    expect(built, greaterThan(3));
    expect(built, lessThan(300));
    expect(markersOf(controller, CopyMarkerKind.row), built);
    final List<CopyMarker> atTop = controller.copyMarkers;
    // 标记的范围是标记那个盒子在窗口里的位置:每个建出来的行各有一条,位置对得上。
    expect(markerRects(atTop), unorderedEquals(builtRowRects(t)));

    scroll.jumpTo(scroll.position.maxScrollExtent);
    await t.pump();
    final int builtAtEnd = builtRows(t);
    expect(builtAtEnd, greaterThan(0));
    expect(markersOf(controller, CopyMarkerKind.row), builtAtEnd);
    expect(controller.copyMarkers.any(atTop.contains), isFalse);
    // 滚过之后范围跟着走(窗口坐标,不是行自己的坐标)。
    final List<Rect> atEnd = markerRects(controller.copyMarkers);
    expect(atEnd, unorderedEquals(builtRowRects(t)));
    expect(atEnd.any((Rect r) => r.top != 0), isTrue);
  });

  testWidgets('列表里的行复制出来不重复', (t) async {
    await pumpListPage(t, count: 4);
    // 从第一行日期格的左上拖到第二行金额格的右下。
    await dragSelectPoints(
        t,
        charPointAt(t, find.text('12-10'), 0, fx: 0.2, fromTop: 2),
        charPointAt(t, find.text('¥1.00'), 5, fx: 0.8, fromTop: 18));
    await pressCtrlC(t);
    expect(lastCopied, '${rowLine(0)}\n${rowLine(1)}');
    // 选中的段只有行里各自的文字:滚动区合并出来的那一份不在里面。
    final List<String> texts = <String>[
      for (final SelectionPiece piece in pageControllerOf(t).selectedPieces)
        piece.selectable.getSelectedContent()?.plainText ?? '',
    ];
    expect(texts, unorderedEquals(<String>[
      '12-10', '第00笔', '招行卡', '餐饮', '招行卡', '¥0.00',
      '12-11', '第11笔', '招行卡', '餐饮', '招行卡', '¥1.00',
    ]));
  });

  testWidgets('控制器换了:标记从旧的那边撤掉,登记到新的', (t) async {
    final PageSelectionController first = PageSelectionController();
    final PageSelectionController second = PageSelectionController();
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    final ValueNotifier<int> mode = ValueNotifier<int>(0);
    addTearDown(mode.dispose);
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ValueListenableBuilder<int>(
          valueListenable: mode,
          builder: (_, int m, __) => PageSelectionScope(
            controller: m == 0 ? first : second,
            child: const CopyRow(child: CopyCell(child: Text('一段文字'))),
          ),
        ),
      ),
    ));
    const List<CopyMarkerKind> both = <CopyMarkerKind>[
      CopyMarkerKind.row,
      CopyMarkerKind.cell,
    ];
    expect(first.copyMarkers.map((CopyMarker m) => m.kind), unorderedEquals(both));
    expect(second.copyMarkers, isEmpty);

    mode.value = 1;
    await t.pump();
    expect(first.copyMarkers, isEmpty);
    expect(second.copyMarkers.map((CopyMarker m) => m.kind), unorderedEquals(both));
  });

  testWidgets('外面没有页面级组件时标记原样透传', (t) async {
    await t.pumpWidget(const MaterialApp(
        home: Scaffold(
            body: CopyRow(child: CopyCell(child: Text('不在页面级组件里的标记'))))));
    expect(find.text('不在页面级组件里的标记'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
