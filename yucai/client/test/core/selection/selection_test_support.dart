// F82 页面测试的共用助手:真字体、剪贴板替身、鼠标拖选、右键、触摸长按、连点、
// 快捷键、示例交易行。
//
// 手势助手只有这一份,页面测试一律用它。一个用例里可以有几次手势(先拖选再
// 右键),每次手势收尾时把指针移走。
import 'dart:io';

import 'package:design_kit/design_kit.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:yucai_client/core/selection/copy_markers.dart';
import 'package:yucai_client/core/selection/page_text_selection.dart';
import 'package:yucai_client/core/selection/selection_tracker_scope.dart';
import 'package:yucai_client/core/theme/app_design.dart';

String? _lastCopied;

/// 最近一次写进剪贴板的文字。
String? get lastCopied => _lastCopied;

/// 应用的真字体(微软雅黑),页面测试在 setUpAll 里调一次。
///
/// 拖选选到哪些格取决于按下点的高度,而文字框的高低关系在测试字体里量不出
/// 来:测试字体每个字一样宽、一样高,交易行里的日期在 56 像素的格里折成两行,
/// 文字框正好盖住描述格的高度(code-ledger.md 任务 3 的发现)。本机没有这两个
/// 字体文件时什么都不做,那种环境下依赖文字框高低关系的手势会不准。
Future<void> loadAppFont() async {
  final FontLoader loader = FontLoader(AppTypography.bodyFamily);
  bool loaded = false;
  for (final String path in <String>[
    'C:/Windows/Fonts/msyh.ttc',
    'C:/Windows/Fonts/msyhbd.ttc',
  ]) {
    final File file = File(path);
    if (!file.existsSync()) continue;
    final Uint8List bytes = file.readAsBytesSync();
    loader.addFont(Future<ByteData>.value(
        bytes.buffer.asByteData(bytes.offsetInBytes, bytes.lengthInBytes)));
    loaded = true;
  }
  if (loaded) {
    await loader.load();
  }
}

/// 内存剪贴板替身(先例 context_menu_region_test._mockClipboard)。用例里调;
/// 每次写入之前先把上次的内容清掉。
void installClipboardMock(WidgetTester t) {
  _lastCopied = null;
  t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (MethodCall call) async {
      switch (call.method) {
        case 'Clipboard.setData':
          _lastCopied = (call.arguments as Map?)?['text'] as String?;
          return null;
        case 'Clipboard.getData':
          return _lastCopied == null
              ? null
              : <String, Object>{'text': _lastCopied!};
      }
      return null;
    },
  );
  addTearDown(
    () => t.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null),
  );
}

/// 把应用置为「在前台、窗口激活」(用户操作真应用时就是这个状态),用例结束时
/// 复位。
///
/// 测试环境默认没有生命周期状态。选区组件只在应用激活时才「一失去焦点就清掉
/// 选区」,不置上的话,菜单抢焦点导致选区丢失的问题测不出来。
void resumeLifecycle(WidgetTester t) {
  t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  addTearDown(SchedulerBinding.instance.resetInternalState);
}

/// 页面里那个页面级组件的控制器;页面里必须恰好有一个。
PageSelectionController pageControllerOf(WidgetTester t) {
  expect(find.byType(PageTextSelection), findsOneWidget);
  return t.widget<PageSelectionScope>(find.byType(PageSelectionScope)).controller;
}

/// [text] 第 [char] 个字里面的一点。测试字体里每个字一样宽:横向取这个字
/// 从左往右 [fx] 处(0 到 1),纵向取文字这一行从上沿往下 [fromTop] 处,不给
/// 就取中线。[fx] 取 0.2 落在字的前一半(取整到字的前沿),取 0.8 落在后一半
/// (取整到字的后沿)。
Offset charPointAt(
  WidgetTester t,
  Finder text,
  int char, {
  double fx = 0.5,
  double? fromTop,
}) {
  final Rect box = t.getRect(text);
  final Text widget = t.widget<Text>(text);
  final int length = (widget.data ?? widget.textSpan!.toPlainText()).length;
  return Offset(
    box.left + (char + fx) * box.width / length,
    box.top + (fromTop ?? box.height / 2),
  );
}

/// 鼠标左键从 from 拖到 to。
Future<void> dragSelectPoints(
  WidgetTester t,
  Offset from,
  Offset to, {
  int steps = 30,
}) async {
  final TestGesture gesture =
      await t.startGesture(from, kind: PointerDeviceKind.mouse);
  await t.pump(const Duration(milliseconds: 100));
  for (int i = 1; i <= steps; i++) {
    await gesture.moveTo(Offset.lerp(from, to, i / steps)!);
    await t.pump(const Duration(milliseconds: 16));
  }
  await gesture.up();
  await gesture.removePointer();
  await t.pump(const Duration(milliseconds: 200));
}

/// 在 [at] 按一下鼠标右键:按下就松开,再等菜单的出场动画走完。
Future<void> rightClickAt(WidgetTester t, Offset at) async {
  final TestGesture gesture = await t.startGesture(
    at,
    kind: PointerDeviceKind.mouse,
    buttons: kSecondaryButton,
  );
  await t.pump();
  await gesture.up();
  await gesture.removePointer();
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
}

/// 在 [at] 按住鼠标右键 [hold] 这么久再松开;还按着的时候调一次 [whileHeld]。
Future<void> rightClickHoldAt(
  WidgetTester t,
  Offset at, {
  Duration hold = const Duration(milliseconds: 500),
  VoidCallback? whileHeld,
}) async {
  final TestGesture gesture = await t.createGesture(
    kind: PointerDeviceKind.mouse,
    buttons: kSecondaryButton,
  );
  await gesture.down(at);
  await t.pump();
  await t.pump(hold);
  whileHeld?.call();
  await gesture.up();
  await gesture.removePointer();
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
}

/// 触摸长按:在 [at] 按住 [hold] 再松开,之后等工具条出场。
Future<void> longPressAt(
  WidgetTester t,
  Offset at, {
  Duration hold = const Duration(milliseconds: 600),
}) async {
  final TestGesture gesture = await t.startGesture(at);
  await t.pump(hold);
  await gesture.up();
  await gesture.removePointer();
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
}

/// 触摸长按之后按住不放,拖到 [to] 再松开。
Future<void> longPressDragTo(WidgetTester t, Offset from, Offset to) async {
  final TestGesture gesture = await t.startGesture(from);
  await t.pump(const Duration(milliseconds: 600));
  const int steps = 10;
  for (int i = 1; i <= steps; i++) {
    await gesture.moveTo(Offset.lerp(from, to, i / steps)!);
    await t.pump(const Duration(milliseconds: 30));
  }
  await gesture.up();
  await gesture.removePointer();
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
}

/// 鼠标在 [at] 连点 [times] 下。
Future<void> clickAt(WidgetTester t, Offset at, {int times = 1}) async {
  for (int i = 0; i < times; i++) {
    await t.tapAt(at, kind: PointerDeviceKind.mouse);
    await t.pump(const Duration(milliseconds: 40));
  }
  await t.pump(const Duration(milliseconds: 400));
}

/// 选中的各段文字,按登记的先后用「|」连起来。
String selectedTexts(PageSelectionController controller) => controller.selectedPieces
    .map((SelectionPiece piece) => selectedTextOf(piece)!.text)
    .join('|');

/// 选中的各段里文字是 [text] 的那一段里的一点(窗口坐标;滚动之后取,就是
/// 滚动之后的位置)。
Offset pointOnSelected(PageSelectionController controller, String text) {
  for (final SelectionPiece piece in controller.selectedPieces) {
    final SelectedText? selected = selectedTextOf(piece);
    if (selected != null && selected.text == text) {
      return selected.rects.first.center;
    }
  }
  throw StateError('选区里没有「$text」');
}

/// 单行文字最后一个字的右下(离下沿 1 个逻辑像素):整行、整张卡拖选的终点。
Offset bottomRightOf(WidgetTester t, Finder text) {
  final Text widget = t.widget<Text>(text);
  final int length = (widget.data ?? widget.textSpan!.toPlainText()).length;
  return charPointAt(t, text, length - 1,
      fx: 0.8, fromTop: t.getRect(text).height - 1);
}

/// 拖选一段单行文字:从第一个字所在位置的最左边拖到最后一个字的后半。
///
/// 起点取文字框的左沿往里 1 个逻辑像素,不按「框宽 / 字数」取第一个字的位置:
/// 文字在撑开的框里时(`Expanded` 的子项、拉伸对齐的子项),框比字宽得多,
/// 按比例取的「第一个字」会落到后面的字上,拖出来的选区少了开头的字。
Future<void> dragSelectText(WidgetTester t, Finder text) async {
  final Rect box = t.getRect(text);
  final Text widget = t.widget<Text>(text);
  final int length = (widget.data ?? widget.textSpan!.toPlainText()).length;
  await dragSelectPoints(t, Offset(box.left + 1, box.center.dy),
      charPointAt(t, text, length - 1, fx: 0.8));
}

/// 往剪贴板替身里放一个记号:复制什么都不写的时候,读出来的是它。
Future<void> markClipboard() =>
    Clipboard.setData(const ClipboardData(text: '@'));

/// 逐页走查(spec FR-1「页身能拖选并复制」):页身接在页面级组件上,拖选一段单行
/// 文字 [text] 之后复制,剪贴板里就是它。剪贴板替身、前台生命周期由这里装。
Future<void> expectPageBodySelectable(WidgetTester t, String text) async {
  installClipboardMock(t);
  resumeLifecycle(t);
  final Finder finder = find.text(text);
  expect(finder, findsOneWidget, reason: '夹具前提:页身上有一段文字是「$text」');
  expect(find.byType(PageTextSelection), findsOneWidget,
      reason: '页身接在页面级组件上');
  await markClipboard();
  await dragSelectText(t, finder);
  await pressCtrlC(t);
  expect(lastCopied, text);
}

/// 全选再复制;剪贴板替身、前台生命周期要先装好。
Future<void> selectAllAndCopy(WidgetTester t) async {
  await markClipboard();
  await selectAllFromController(t);
  await pressCtrlC(t);
}

/// 复制出来的各行里,以 [prefix] 开头的第一行;没有时测试在这里失败。
String copiedLineStartingWith(String prefix) {
  for (final String line in (lastCopied ?? '').split('\n')) {
    if (line.startsWith(prefix)) return line;
  }
  fail('复制出来的文字里没有以「$prefix」开头的一行:$lastCopied');
}


/// 页面上竖向滚动的第一个滚动区的滚动位置(整页的滚动区)。
ScrollPosition pageScrollPosition(WidgetTester t) => t
    .state<ScrollableState>(find
        .descendant(
            of: find.byType(PageTextSelection),
            matching: find.byWidgetPredicate((Widget w) =>
                w is Scrollable && axisDirectionToAxis(w.axisDirection) == Axis.vertical))
        .first)
    .position;

Future<void> _pressCtrl(WidgetTester t, LogicalKeyboardKey key) async {
  await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await t.sendKeyEvent(key);
  await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await t.pump();
}

/// Ctrl+C。
Future<void> pressCtrlC(WidgetTester t) =>
    _pressCtrl(t, LogicalKeyboardKey.keyC);

/// Ctrl+A。
Future<void> pressCtrlA(WidgetTester t) =>
    _pressCtrl(t, LogicalKeyboardKey.keyA);

/// 控制器的全选,之后 pump 两次:第一帧列表把已加载的行建出来、再选一遍,
/// 第二帧画出来。
Future<void> selectAllFromController(WidgetTester t) async {
  await pageControllerOf(t).selectAll();
  await t.pump();
  await t.pump();
}

/// 页面上每个建出来的行(CopyRow)的个数。
int builtRows(WidgetTester t) =>
    find.byType(CopyRow, skipOffstage: false).evaluate().length;

/// 第 [i] 行的示例交易行:行里各格的文字跟着 [i] 变,数得出选到了哪几行
/// (全选测试用)。复制出来是 [numberedRowLine]。
Widget numberedRow(int i) => sampleTxnRow(
      date: '12-$i',
      desc: '第$i笔',
      sub: '招行卡',
      category: '餐饮',
      account: '招行卡',
      amount: '¥$i.00',
    );

/// [numberedRow] 复制出来的一行。
String numberedRowLine(int i) => '12-$i\t第$i笔 招行卡\t餐饮\t招行卡\t¥$i.00';

/// 图标字体里的一个字(私有区码位,拼装时会被剔除)。
const String kSampleIconGlyph = '\uE900';

/// spec 示例数据的一行,替身版:已打 CopyRow,描述格已打 CopyCell。
///
/// 版面照真实交易行的高低关系(真字体下量出来的):行高 39;描述格里名字一行
/// 20 高,下面空 2,账户小字一行 17 高;其余各格的文字比描述格矮,垂直居中,
/// 上沿比描述文字低 10 左右——从描述文字往右拖,按下点在日期格上沿之上还是
/// 之下,决定左边的日期格进不进选区(见 code-ledger.md 任务 3 的发现)。
///
/// [iconBox]、[avatar] 为真时在行首、账户格前各放一段图标字体的文字和头像字,
/// 外面包 SelectionContainer.disabled(不参与选字)。
Widget sampleTxnRow({
  required String date,
  required String desc,
  required String sub,
  required String category,
  required String account,
  required String amount,
  bool iconBox = false,
  bool avatar = false,
}) {
  Widget cell(double width, String text, double fontSize) => SizedBox(
        width: width,
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(text, style: TextStyle(fontSize: fontSize)),
        ),
      );
  return CopyRow(
    child: Row(
      children: <Widget>[
        if (iconBox) ...<Widget>[
          const SelectionContainer.disabled(
            child: SizedBox(
              width: 34,
              height: 34,
              child: Center(
                child: Text(kSampleIconGlyph, style: TextStyle(fontSize: 16)),
              ),
            ),
          ),
          const SizedBox(width: 8),
        ],
        cell(80, date, 13),
        const SizedBox(width: 8),
        SizedBox(
          width: 148,
          child: CopyCell(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(desc),
                const SizedBox(height: 2),
                Text(sub, style: const TextStyle(fontSize: 12)),
              ],
            ),
          ),
        ),
        const SizedBox(width: 8),
        cell(140, category, 12),
        const SizedBox(width: 8),
        if (avatar) ...<Widget>[
          SelectionContainer.disabled(
            child: SizedBox(
              width: 28,
              child: Center(
                child: Text(
                  account.characters.first,
                  style: const TextStyle(fontSize: 10),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
        ],
        cell(112, account, 13),
        const SizedBox(width: 8),
        Expanded(
          child: Align(
            alignment: Alignment.centerRight,
            child: Text(amount),
          ),
        ),
      ],
    ),
  );
}

/// [sampleTxnRow] 包上右键菜单(「编辑」「删除」两项),像交易记录页的行。
Widget sampleMenuRow({
  required String date,
  required String desc,
  required String sub,
  required String category,
  required String account,
  required String amount,
  VoidCallback? onEdit,
  VoidCallback? onDelete,
}) =>
    ContextMenuRegion(
      items: <MenuItemData>[
        MenuItemData(label: '编辑', icon: LucideIcons.pencil, onTap: onEdit),
        MenuItemData(
          label: '删除',
          icon: LucideIcons.trash2,
          onTap: onDelete,
          destructive: true,
        ),
      ],
      child: sampleTxnRow(
        date: date,
        desc: desc,
        sub: sub,
        category: category,
        account: account,
        amount: amount,
      ),
    );

/// 一行没有标记的文字(列表里的日期分隔)。
Widget sampleDaySeparator(String text) => SizedBox(
      height: 24,
      child: Align(alignment: Alignment.centerLeft, child: Text(text)),
    );
