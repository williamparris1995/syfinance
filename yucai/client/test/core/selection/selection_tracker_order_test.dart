// F82 选区登记处纠正落点查找(design.md 的 L2):框架找落点时不看指针底下是哪个
// 部件,而是把各段按屏幕顺序排好逐个问「落点在你之后吗」,遇到第一个答「在我
// 之前」的就停。多栏布局里行与行没有严格对齐时,排序在目标前面、实际整行在
// 按下位置下面的那一段会让查找提前停下,指针底下的文字拖不动(死区)。
//
// 登记处是框架与每一段之间的中间人:落点压在一段已登记的文字上时,它让别的
// 段落按「先后」作答。这里把量到的几种死区各钉一条,另钉两条守护——落点在
// 留白上、落在不参与选字的文字上时,各段照旧按框架的规则作答。
//
// 作答要找「这一段与目标所在的共同名单」,靠的是每一段登记在哪个名单里:列表项
// 外层的保活容器只是转交,项里的段算在滚动区的名单里。这一条也钉住。
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show Selectable;
import 'package:flutter_test/flutter_test.dart';
import 'package:yucai_client/core/selection/page_text_selection.dart';
import 'package:yucai_client/core/selection/selection_tracker_scope.dart';
import 'package:yucai_client/core/selection/tracked_list_view.dart';

import 'selection_test_support.dart';

/// 14 号字的一行(测试字体里每个字 14 宽、一行 20 高)。
Widget line(String text) => Text(text, style: const TextStyle(fontSize: 14));

/// 不滚动的两列网格,每格套登记处;[aspect] 是格子的宽高比。
///
/// 格里的文字居中:网格把每一格撑满,文字不包一层的话它的框就是整格,比字大
/// 得多,按下点、拖动点会落在格子里的留白上。
Widget staticGrid(List<String> cells, {double aspect = 4}) => GridView.count(
  shrinkWrap: true,
  physics: const NeverScrollableScrollPhysics(),
  crossAxisCount: 2,
  mainAxisSpacing: 10,
  crossAxisSpacing: 10,
  childAspectRatio: aspect,
  children: <Widget>[
    for (final String cell in cells)
      SelectionTrackerScope(child: Center(child: line(cell))),
  ],
);

/// 左栏两行文字,右栏不滚动的网格(格里的文字在格子里垂直居中)。左栏第一行在
/// 按下位置(格子文字的中线)下面:按屏幕顺序它排在网格前面(两栏算同一行,它在
/// 左),而它整行在按下的位置下面。
Widget leftColumnBesideGrid() => Row(
  crossAxisAlignment: CrossAxisAlignment.start,
  children: <Widget>[
    SizedBox(
      width: 160,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const SizedBox(height: 46),
          line('左栏第二行'),
          const SizedBox(height: 40),
          line('左栏第三行'),
        ],
      ),
    ),
    Expanded(child: staticGrid(<String>['格子0', '格子1', '格子2', '格子3'])),
  ],
);

/// 上面是不滚动的网格,下面的文字在网格的横向范围里。
Widget textBelowGrid() => Column(
  crossAxisAlignment: CrossAxisAlignment.start,
  children: <Widget>[
    staticGrid(<String>['上格0', '上格1'], aspect: 8),
    const SizedBox(height: 40),
    const SizedBox(width: 400),
    line('网格下方的文字'),
  ],
);

/// 两栏没有对齐:右栏第一行比左栏目标高 8 像素(超过排序的 3 像素阈值,算上一
/// 行)、行框盖过目标的中线。
/// [withLowerLine] 为真时目标下面再放一行。
Widget misalignedColumns({bool withLowerLine = false}) => Row(
  crossAxisAlignment: CrossAxisAlignment.start,
  children: <Widget>[
    SizedBox(
      width: 300,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const SizedBox(height: 240),
          line('左栏目标'),
          if (withLowerLine) ...<Widget>[
            const SizedBox(height: 40),
            line('左栏乙'),
          ],
        ],
      ),
    ),
    Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const SizedBox(height: 232),
          line('右栏标题'),
          line('第二行标题'),
        ],
      ),
    ),
  ],
);

/// 框撑高的一段文字(60 高),里面套着另一段:两段的左沿、下沿相同。
Widget stretchedBoxAroundText() => const Stack(
  children: <Widget>[
    Positioned(
      left: 0,
      top: 0,
      child: SizedBox(width: 100, height: 60, child: Text('外面')),
    ),
    Positioned(
      left: 0,
      top: 40,
      child: SizedBox(width: 28, height: 20, child: Text('里面')),
    ),
  ],
);

/// 一串列表项铺满页面,顶上留 60 像素,左上角浮着一段不在列表里的文字:文字在
/// 列表的范围里,列表的第一项从它下面开始。
Widget listWithOverlayAbove() => Stack(
  children: <Widget>[
    ListView(
      padding: const EdgeInsets.only(top: 60),
      children: <Widget>[
        for (var i = 0; i < 8; i++)
          SizedBox(height: 100, child: line('列表文字$i')),
      ],
    ),
    const Positioned(left: 10, top: 10, child: Text('悬浮文字')),
  ],
);

/// 一串列表项铺满页面,右下角浮着一段不在列表里的文字:列表里有一项从它下面
/// 开始。
Widget listWithOverlay() => Stack(
  children: <Widget>[
    ListView(
      children: <Widget>[
        for (var i = 0; i < 8; i++)
          SizedBox(height: 100, child: line('列表文字$i')),
      ],
    ),
    const Positioned(right: 10, bottom: 10, child: Text('悬浮文字')),
  ],
);

/// 同一行里高矮不一的三段,进名单的先后:中间那段、左边那段、金额。中间那段
/// 的下沿比金额低 7 像素、上沿高出超过 3 像素;左边那段与中间那段下沿对齐,
/// 上沿在金额中线之下,整段在金额左边。
///
/// 框架给各段排序用的比较在这种情况下互相矛盾(左边在中间前面、中间在金额
/// 前面,而金额又在左边前面),排出来的先后取决于进名单的先后:这个夹具里左边
/// 那段排在金额前面,逐对比较却把金额排在它前面。
Widget sameLineLeftPiece() => const Stack(
  children: <Widget>[
    Positioned(
      left: 250,
      top: 23.5,
      child: SizedBox(width: 40, height: 33.5, child: Text('中间')),
    ),
    Positioned(
      left: 100,
      top: 43.5,
      child: SizedBox(width: 40, height: 13.5, child: Text('左边')),
    ),
    Positioned(
      left: 400,
      top: 30,
      child: SizedBox(width: 56, height: 20, child: Text('金额')),
    ),
  ],
);

/// 框架名单里 [texts] 这几段文字的先后(它们同在一个名单里)。
List<String> listOrderOf(WidgetTester t, Map<String, Finder> texts) {
  final SelectionRegistry registry = PageSelectionScope.of(
    t.element(texts.values.first),
  ).registry;
  final Map<String, int> positions = <String, int>{};
  for (final MapEntry<String, Finder> entry in texts.entries) {
    final Rect box = t.getRect(entry.value);
    for (final SelectionPiece piece in registry.pieces) {
      final Object? owner = piece.owner;
      if (owner is! MultiSelectableSelectionContainerDelegate) continue;
      final Rect? band = registry.bandOf(piece);
      if (band == null ||
          (band.center - box.center).distance > 0.5 ||
          (band.size.width - box.size.width).abs() > 0.5 ||
          (band.size.height - box.size.height).abs() > 0.5) {
        continue;
      }
      final int index = owner.selectables.indexWhere(
        (Selectable selectable) =>
            identical(originalOf(selectable), piece.selectable),
      );
      if (index >= 0) {
        positions[entry.key] = index;
      }
    }
  }
  expect(positions, hasLength(texts.length));
  final List<String> names = positions.keys.toList()
    ..sort((String a, String b) => positions[a]!.compareTo(positions[b]!));
  return names;
}

void main() {
  Future<void> pump(WidgetTester t, Widget child) async {
    installClipboardMock(t);
    resumeLifecycle(t);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PageTextSelection(child: child)),
      ),
    );
    // 路由稳定下来之后过渡门才挂选区组件:挂上去之后再出一帧。
    await t.pump();
  }

  /// 在 [text] 上拖选并复制,返回剪贴板里的文字;什么都没复制时是 null。
  Future<String?> dragAndCopy(WidgetTester t, Finder text) async {
    await markClipboard();
    await dragSelectText(t, text);
    await pressCtrlC(t);
    return lastCopied == '@' ? null : lastCopied;
  }

  testWidgets('同一行里左边的那段被框架排在目标前面:按下点在它上沿之上,目标照样能拖选', (t) async {
    await pump(t, sameLineLeftPiece());
    final Finder target = find.text('金额');
    final Rect amount = t.getRect(target);
    final Rect left = t.getRect(find.text('左边'));
    // 夹具前提:左边那段在目标左边、上下有重叠,上沿在按下点(目标中线)之下;
    // 框架把它排在目标前面。
    expect(left.right, lessThan(amount.left));
    expect(left.top, greaterThan(amount.center.dy));
    expect(left.top, lessThan(amount.bottom));
    // 框架把它排在目标前面(量到的顺序:左边、中间、金额)。
    final List<String> order = listOrderOf(t, <String, Finder>{
      '中间': find.text('中间'),
      '左边': find.text('左边'),
      '金额': target,
    });
    expect(order.indexOf('左边'), lessThan(order.indexOf('金额')));
    expect(order.last, '金额');

    expect(await dragAndCopy(t, target), '金额');
  });

  testWidgets('从金额往左拖回到左边那段上:选区从指针到按下点,中间那段整段进选区', (t) async {
    await pump(t, sameLineLeftPiece());
    final Finder target = find.text('金额');
    final Finder left = find.text('左边');
    // 夹具前提:左边那段在名单里排在最前(在金额前面);它的上沿、下沿都比金额
    // 低超过 3 像素,框架逐对比较时反把金额排在它前面——名单的先后与逐对比较
    // 不一致。只看逐对比较,按下时查找停在左边那段上,往左拖只选到它自己。
    // 它的框(13.5 高)比文字线(20 高)矮:这一条顺带钉住「收到末尾」的落点。
    final Rect amount = t.getRect(target);
    final Rect leftBox = t.getRect(left);
    expect(leftBox.top - amount.top, greaterThan(3));
    expect(leftBox.bottom - amount.bottom, greaterThan(3));
    expect(
      listOrderOf(t, <String, Finder>{
        '中间': find.text('中间'),
        '左边': left,
        '金额': target,
      }).indexOf('左边'),
      0,
    );
    // 测试字体里每个字 14 宽:按下点在「金」「额」之间,停在「边」的前一半。
    await markClipboard();
    await dragSelectPoints(
      t,
      Offset(amount.left + 10, amount.center.dy),
      Offset(leftBox.left + 18, leftBox.center.dy),
    );
    await pressCtrlC(t);

    // 选区从指针(「边」的前一半)回到按下点(「金」「额」之间)。左边那段与金额
    // 的纵向重叠不到较矮一段的一半,拼装时另起一行(FR-5 的视觉行)。
    expect(lastCopied, '中间\t金\n边');
  });

  testWidgets('左栏有一行比按下位置低:右栏网格里的文字照样能拖选', (t) async {
    await pump(t, leftColumnBesideGrid());
    // 夹具前提:左栏那行整行在按下位置(格子文字的中线)下面。
    expect(
      t.getRect(find.text('左栏第二行')).top,
      greaterThan(t.getRect(find.text('格子0')).center.dy),
    );

    expect(await dragAndCopy(t, find.text('格子0')), '格子0');
    expect(await dragAndCopy(t, find.text('格子2')), '格子2');
  });

  testWidgets('不滚动的网格下面的文字:网格不把落点算成在自己的范围里', (t) async {
    await pump(t, textBelowGrid());
    final Finder text = find.text('网格下方的文字');
    // 夹具前提:文字在网格下面,横向在网格的范围里。
    final Rect grid = t.getRect(find.byType(GridView));
    final Rect box = t.getRect(text);
    expect(box.top, greaterThan(grid.bottom));
    expect(box.center.dx, inInclusiveRange(grid.left, grid.right));

    expect(await dragAndCopy(t, text), '网格下方的文字');
  });

  testWidgets('两栏没有对齐:右栏的行框盖过左栏目标的上半部分,目标照样能拖选', (t) async {
    await pump(t, misalignedColumns());
    final Finder target = find.text('左栏目标');
    final Finder right = find.text('右栏标题');
    // 夹具前提:右栏那一行排在目标前面(上沿高出超过 3 像素),行框盖过目标的中线,
    // 而目标在它左边。
    expect(t.getRect(right).top, lessThan(t.getRect(target).top - 3));
    expect(t.getRect(right).bottom, greaterThan(t.getRect(target).center.dy));
    expect(t.getRect(target).right, lessThan(t.getRect(right).left));

    expect(await dragAndCopy(t, target), '左栏目标');
  });

  testWidgets('框撑高的那段文字套着另一段:里面那段照样能拖选', (t) async {
    await pump(t, stretchedBoxAroundText());
    final Finder inner = find.text('里面');
    final Finder outer = find.text('外面');
    // 夹具前提:外面那段的框盖着里面那段的框,两段左沿、下沿都相同——分不出
    // 视觉上的先后。
    final Rect box = t.getRect(inner);
    final Rect around = t.getRect(outer);
    expect(around.contains(box.topLeft), isTrue);
    expect(around.contains(box.bottomRight - const Offset(1, 1)), isTrue);
    expect(around.left, box.left);
    expect(around.bottom, box.bottom);

    expect(await dragAndCopy(t, inner), '里面');
  });

  testWidgets('两栏没有对齐:从左栏目标拖到右栏那一行右边的留白,右栏那一行也进选区', (t) async {
    await pump(t, misalignedColumns());
    final Finder target = find.text('左栏目标');
    final Finder right = find.text('右栏标题');
    expect(t.getRect(right).top, lessThan(t.getRect(target).top - 3));
    expect(t.getRect(target).right, lessThan(t.getRect(right).left));
    // 终点:右栏那一行右边的留白(第二行标题的上沿之上)。
    final Offset blank = Offset(
      t.getRect(find.text('第二行标题')).right + 40,
      t.getRect(right).center.dy,
    );
    expect(
      charPointAt(t, target, 0, fx: 0.8).dy,
      greaterThan(t.getRect(right).top),
    );

    await markClipboard();
    await dragSelectPoints(t, charPointAt(t, target, 0, fx: 0.8), blank);
    await pressCtrlC(t);

    // 两栏错开 8 像素,拼出来各占一行。
    expect(lastCopied, '右栏标题\n栏目标');
  });

  testWidgets('先在下面一行拖过一次,再拖上面那个没对齐的目标:照样能拖选', (t) async {
    await pump(t, misalignedColumns(withLowerLine: true));
    expect(await dragAndCopy(t, find.text('左栏乙')), '左栏乙');

    expect(await dragAndCopy(t, find.text('左栏目标')), '左栏目标');
  });

  testWidgets('浮在列表上面的文字:列表不把落点算成在自己的范围里', (t) async {
    await pump(t, listWithOverlay());
    final Finder overlay = find.text('悬浮文字');
    final Rect box = t.getRect(overlay);
    // 夹具前提:悬浮文字压在列表的视口上,列表里有一项从它下面开始(视口外的项
    // 已建出来但不上屏,找的时候不跳过)。
    expect(t.getRect(find.byType(ListView)).contains(box.center), isTrue);
    final Finder below = find.text('列表文字6', skipOffstage: false);
    expect(below, findsOneWidget);
    expect(t.getRect(below).top, greaterThan(box.center.dy));

    expect(await dragAndCopy(t, overlay), '悬浮文字');
  });

  testWidgets('浮在列表上方的文字:列表不把落点算成在自己的范围里', (t) async {
    await pump(t, listWithOverlayAbove());
    final Finder overlay = find.text('悬浮文字');
    // 夹具前提:悬浮文字压在列表的视口上,列表里有一项从它下面开始。
    final Rect box = t.getRect(overlay);
    expect(t.getRect(find.byType(ListView)).contains(box.center), isTrue);
    final Finder below = find.text('列表文字0', skipOffstage: false);
    expect(t.getRect(below).top, greaterThan(box.center.dy));

    expect(await dragAndCopy(t, overlay), '悬浮文字');
  });

  testWidgets('从描述格往右拖过整行、再拖回描述格:选区缩回到描述格里的一段', (t) async {
    await pump(t, txnRow());
    final Finder desc = find.text('打车');
    final Finder amount = find.text('¥28.00');
    // 夹具前提:日期格排在描述格后面,实际在它左边(与左拖那条相同)。
    expectSortedAfterAndLeftOf(t, find.text('12-13'), desc);

    await markClipboard();
    final TestGesture gesture = await t.startGesture(
      charPointAt(t, desc, 0, fx: 0.2),
      kind: PointerDeviceKind.mouse,
    );
    await t.pump(const Duration(milliseconds: 100));
    await gesture.moveTo(charPointAt(t, amount, 5, fx: 0.8));
    await t.pump(const Duration(milliseconds: 16));
    await gesture.moveTo(charPointAt(t, desc, 1, fx: 0.8));
    await t.pump(const Duration(milliseconds: 16));
    await gesture.up();
    await gesture.removePointer();
    await t.pump(const Duration(milliseconds: 200));
    await pressCtrlC(t);

    expect(lastCopied, '打车');
  });

  testWidgets('列表项里的文字登记在滚动区的名单里:项外层的保活容器只是转交', (t) async {
    await pump(
      t,
      TrackedListView(
        children: <Widget>[
          line('列表甲'),
          const SelectionTrackerScope(child: Text('列表乙')),
        ],
      ),
    );
    final SelectionRegistry registry = PageSelectionScope.of(
      t.element(find.text('列表甲')),
    ).registry;
    // 登记表里在滚动区里面的那几段:直接登记的、再套一层登记处的。
    final List<SelectionPiece> inside = registry.pieces
        .where((SelectionPiece piece) => piece.depth > 0)
        .toList();
    expect(inside, hasLength(2));

    // 它们的名单是同一个,并且是登记表里某个合并处理器代理的那一个名单(文字段
    // 的代理也算多子段,但它不是名单)。
    final Set<Object> owners = <Object>{
      for (final SelectionPiece piece in inside) piece.owner!,
    };
    expect(owners, hasLength(1));
    expect(
      registry.pieces
          .map((SelectionPiece piece) => piece.selectable)
          .whereType<State<SelectionContainer>>()
          .map((State<SelectionContainer> state) => state.widget.delegate)
          .whereType<MultiSelectableSelectionContainerDelegate>()
          .where(
            (MultiSelectableSelectionContainerDelegate delegate) =>
                delegate is! StaticSelectionContainerDelegate,
          ),
      contains(same(owners.single)),
    );
  });

  testWidgets('守护:落点在留白上时各段照旧作答——从两行之间的留白拖到下面的文字,选中的是从下一行开始', (t) async {
    await pump(
      t,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const SizedBox(height: 50),
          line('甲'),
          const SizedBox(height: 100),
          line('乙'),
          line('丙'),
        ],
      ),
    );
    await markClipboard();
    await dragSelectPoints(
      t,
      const Offset(10, 150),
      charPointAt(t, find.text('丙'), 0, fx: 0.8),
    );
    await pressCtrlC(t);

    expect(lastCopied, '乙\n丙');
  });

  testWidgets('守护:落点在不参与选字的文字上时各段照旧作答——从它拖到右边的文字,选中的只有右边的文字', (t) async {
    await pump(
      t,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          line('上面的文字'),
          Row(
            children: <Widget>[
              const SelectionContainer.disabled(child: Text('\u{1F600}')),
              line('右边的文字'),
            ],
          ),
          line('下面的文字'),
        ],
      ),
    );
    final Finder emoji = find.text('\u{1F600}');
    final Finder right = find.text('右边的文字');
    await markClipboard();
    await dragSelectPoints(
      t,
      t.getCenter(emoji),
      charPointAt(t, right, 4, fx: 0.8),
    );
    await pressCtrlC(t);

    expect(lastCopied, '右边的文字');
  });

  testWidgets('从描述文字的上半部分往右拖:同一行左边的日期格不进选区', (t) async {
    await pump(
      t,
      sampleTxnRow(
        date: '12-13',
        desc: '打车',
        sub: '招行卡',
        category: '交通',
        account: '招行卡',
        amount: '¥28.00',
      ),
    );
    final Finder desc = find.text('打车');
    // 夹具前提:按下点(描述文字从上沿往下 2 像素)在日期格上沿之上。
    expect(
      charPointAt(t, desc, 0, fx: 0.2, fromTop: 2).dy,
      lessThan(t.getRect(find.text('12-13')).top),
    );

    await markClipboard();
    await dragSelectPoints(
      t,
      charPointAt(t, desc, 0, fx: 0.2, fromTop: 2),
      charPointAt(t, find.text('¥28.00'), 5, fx: 0.8, fromTop: 18),
    );
    await pressCtrlC(t);

    expect(lastCopied, '打车 招行卡\t交通\t招行卡\t¥28.00');
  });

  // 交易行里剩下的三种手势共用一个前提:描述格(两行叠放)比居中的日期格上沿高
  // 出 10 像素,框架排序时排在日期格前面,而看上去日期在左。选区的起点因此落在
  // 描述格上——它自己没选中任何东西,终点查找从它上面越过去时得把它按住。

  testWidgets('在日期格里按下、在这一格里往右拖:选中的是日期格里的一段', (t) async {
    await pump(t, txnRow());
    expectDescSortedBeforeDate(t);

    final Finder date = find.text('12-13');
    await markClipboard();
    await dragSelectPoints(
      t,
      charPointAt(t, date, 0, fx: 0.2),
      charPointAt(t, date, 3, fx: 0.8),
    );
    await pressCtrlC(t);

    expect(lastCopied, '12-1');
  });

  testWidgets('在描述格上按下、往左拖到日期格上:日期格从指针到末尾进选区', (t) async {
    await pump(t, txnRow());
    expectDescSortedBeforeDate(t);

    final Finder desc = find.text('打车');
    await markClipboard();
    await dragSelectPoints(
      t,
      charPointAt(t, desc, 1, fx: 0.2),
      charPointAt(t, find.text('12-13'), 3, fx: 0.8),
    );
    await pressCtrlC(t);

    expect(lastCopied, '3\t打');
  });
}

/// 交易行夹具:日期格居中,描述格两行叠放。
Widget txnRow() => sampleTxnRow(
  date: '12-13',
  desc: '打车',
  sub: '招行卡',
  category: '交通',
  account: '招行卡',
  amount: '¥28.00',
);

/// 夹具前提:描述格排在日期格前面(上沿高出超过 3 像素),而在日期格右边。
void expectDescSortedBeforeDate(WidgetTester t) {
  final Rect desc = t.getRect(find.text('打车'));
  final Rect date = t.getRect(find.text('12-13'));
  expect(date.top - desc.top, greaterThan(3));
  expect(desc.left, greaterThan(date.right));
}

/// 夹具前提:[later] 排在 [earlier] 后面(上沿高出超过 3 像素),实际在它左边。
void expectSortedAfterAndLeftOf(WidgetTester t, Finder later, Finder earlier) {
  final Rect first = t.getRect(earlier);
  final Rect second = t.getRect(later);
  expect(second.top - first.top, greaterThan(3));
  expect(second.left, lessThan(first.left));
}
