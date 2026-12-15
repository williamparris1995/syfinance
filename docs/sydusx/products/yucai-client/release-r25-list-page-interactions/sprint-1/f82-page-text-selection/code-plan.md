# Code plan: F82 全页面文字选中与复制

依据:[spec.md](spec.md)(2026-12-13 用户批准)、[design.md](design.md)(2026-12-13 用户批准)、原型 [prototype/v27](../../../prototype/v27/ui/f82-text-selection.html)(实现基准;界面形态记在 design.md 的 ADR-13)。工作树 `.claude/worktrees/r25-f82`,分支 `feature/r25-f82`;路径相对于 `yucai/client/`(设计包写作 `packages/design_kit/`);行号是改动前的。

## Scope check

只涉及 Flutter 客户端:应用核心层的新目录 `lib/core/selection/`、设计包的一个文件(`context_menu_region.dart`)、过渡门部件、29 个内容页的接线(各模块的表现层页面与十来个列表项部件)、三个图表部件和两个输入部件的排除。服务端零改动、协议不动、没有数据库结构变化,不需要拆成多份计划。十三个任务:前六个把机制做出来,前后依赖同一套接口(登记表 `SelectionRegistry`、控制器 `PageSelectionController`、拼装函数),按顺序做;任务 7 到 12 把 29 页接上,彼此独立,都只依赖前六个任务的接口;任务 13 是质量门与验收核对。

## Global constraints

每个任务都隐含遵守:

- 只改 `yucai/client/` 与 `yucai/packages/design_kit/`;全部完成后 `git diff main -- yucai/server` 为空(ADR-14)。
- 没有数据库结构变化:不改表、不写启动修复,`app_database.dart` 与 `app_database.g.dart` 不动;不读写任何已有数据。
- 不碰用户真库:测试一律用内存库或测试库;真壳端到端一律带 `--dart-define=YUCAI_DB_FILE=yucai_test.db`;开发期不得以登录状态在真库上运行。
- 只用框架的公开接口(本机 Flutter 3.44.1)。`RenderParagraph.selections` 标着「仅测试用」,产品代码不能用(design ADR-3)。读每段文字各自的选区只走登记处;位置只用 `Selectable.getTransformTo(null)` 换到窗口坐标——它是 `Selectable` 自己的公开成员,探针验过与渲染对象的 `localToGlobal` 是同一个坐标系,滚动过、设备像素比 1.5 也对。
- 依赖方向:`core/selection/` 被各模块表现层引用,自己不引用任何业务模块;设计包不依赖应用——右键菜单宿主接口定义在设计包(design ADR-7、ADR-11)。界面组件不加应用名前缀。
- 界面照原型 v27:选区菜单两项「复制」「全选」(或「全选已加载的 N 笔」「全选已加载的 N 条」),样式与行菜单相同(设计包的菜单,图标沿用 F81:复制 `LucideIcons.copy`、全选 `LucideIcons.textSelect`);触摸工具条的两项文字相同,样式是所在平台的默认样式;选中的底色沿用框架默认。文案逐字取 spec 的 FR-11 与 design.md 的 ADR-13、L9。
- 复用第一:过渡门沿用 `CurrentRouteSelectionArea`(只加可选参数,原有行为逐字节不变);行菜单沿用设计包的 `ContextMenuRegion`(外面有宿主时登记、不挂手势);`ListView` 的子类只做两件事(套登记处、全选期间放大缓存范围),不改滚动行为。
- 注释用中文,密度与周围代码一致,带 `F82` 标记。新日志只用英文。
- 测试数据全部是合成数据,照 spec 开头的示例数据:账户「招行卡」「餐饮」「交通」,两笔支出「午餐」(2026-12-12,¥35.00)和「打车」(2026-12-13,¥28.00);日期与时钟固定,不随运行当天变化。
- 验收测试的四个坑(design.md 的 Risks):第一,懒列表预建区里已构建的行,查找器默认找不到——用 `skipOffstage: false` 的查找器,或者把测试窗口调高;第二,拖选探针的按下点和松开点都落在字的中间(列表项、网格项别用 `getCenter`,那里是文字右边的空白);第三,一个用例一次手势,多个鼠标手势之间要 `removePointer`;第四,平台设定(`debugDefaultTargetPlatformOverride`)在测试体内复位。共用的手势助手只有一份,在 `test/core/selection/selection_test_support.dart`(任务 3 建),页面测试一律用它。
- 把 `ListView` 换成子类 `TrackedListView` 之后,测试里 `find.byType(ListView)` 会失配(它按运行时类型精确匹配),换成 `find.bySubtype<ListView>()`;grep 一遍 `test/` 与 `integration_test/`。
- 质量门:全量 `flutter test` 不新增失败(基线 2026-12-13 本分支实测:3886 过 / 1 跳过 / 3 条已登记的存量失败,三条都在 `test/assistant/data/tools/` 下;跳过的「真引擎冒烟」在工作树里属正常);`flutter analyze` 问题数不升(基线 468 条 = 409 info + 39 warning + 20 error,三级分别不升,三级之和等于尾行的问题总数——新增代码连一条 lint 提示都不能带来);`packages/design_kit` 里 `flutter test` 全绿;真壳端到端失败不多于基线。比 analyze 用仓库外的 `analyze_diff.py`(基线在前、当前在后)。
- 每个任务的提交只包含该任务的文件;不要 `git add` 工作树里 `linux/`、`macos/`、`windows/` 下显示已修改的生成文件(换行符假差异)。
- 不经 `make client-e2e` 跑真壳端到端——它会先杀掉 `yucai_client` 进程;直接用 `flutter test <文件> -d windows --dart-define=YUCAI_DB_FILE=yucai_test.db`,跑之前先确认用户的开发版应用没在运行,绝不杀安装版的 `yucai_client.exe`。
- 仓库公开:只在本地提交,不推送。

## Review focus

spec 没有明写、但用户会先撞到的输入和情形,每条在归属任务里都有测试:

1. 文字自带换行或制表符(备注里敲了回车):复制出来不能把表格软件里的行列打乱 → 一段文字内部的换行、回车、制表符各换成一个空格 → 任务 1「备注里带回车」。
2. 一段长文字折成三行(报表里的段落):矩形有三个、文字只有一个 → 文字只出一次,归在第一行 → 任务 1「报表页上下两段是换行;折行的段落文字只出一次」。
3. 列表刷新后行带着新键重建(删除一笔、改完返回):旧的那一段必须从登记表里撤掉,复制结果里不能有已经不在页面上的行 → 任务 2「列表项带着新键重建之后,登记表里只有新行」;任务 7 在真实的交易记录页上复核(删除一笔之后再复制)。
4. 滚动之后、高分屏上右键:选中的矩形要跟着滚动走,和指针落点在同一个坐标系里 → 任务 2「选中矩形是窗口坐标」;任务 7「滚动之后右键落在选中的文字上」。
5. 选区菜单开着的时候切走页面(点了侧栏里别的分支)再回来:菜单关掉之后不能再访问已经摘掉的选区组件,右键照常 → 任务 5「菜单开着时切走页面,回来之后右键照常」。

---

## Task 1 — 拼装函数

- [x] 提交:`feat(selection): F82(1/13) 拼装函数 — 选中的各段文字按行、按格拼成剪贴板里的文字`

**Files**:Create `lib/core/selection/copy_text_assembler.dart`;Create `lib/core/selection/selection_tracker_scope.dart`(本任务只放 `SelectionPiece`、`SelectedText`、`selectedTextOf`);Create `lib/core/selection/copy_markers.dart`(本任务只放 `CopyMarkerKind`、`CopyMarker`)。Test:`test/core/selection/copy_text_assembler_test.dart`(Create)。

**Interfaces** — Produces(任务 2 到 7 使用;名字照 design.md 的 L2、L4、L5):

```dart
// selection_tracker_scope.dart
class SelectionPiece { const SelectionPiece(this.selectable, this.depth); final Selectable selectable; final int depth; }
class SelectedText { const SelectedText({required this.text, required this.rects, required this.depth}); final String text; final List<Rect> rects; final int depth; }
/// 一段文字上选中的内容;没有选区时 null。
SelectedText? selectedTextOf(SelectionPiece piece)

// copy_markers.dart
enum CopyMarkerKind { row, cell }
class CopyMarker { const CopyMarker({required this.kind, required this.rect}); final CopyMarkerKind kind; final Rect Function() rect; }

// copy_text_assembler.dart
/// 纯函数:每段选中的文字、它在窗口里的位置、行与格的标记 → 剪贴板里的字符串。
String assembleSelectedText(List<SelectedText> texts, List<CopyMarker> markers)
/// design.md L5 的签名:从登记表里的段读出选中内容,交给 assembleSelectedText。
String assembleCopyText(List<SelectionPiece> pieces, List<CopyMarker> markers)
```

- `selectedTextOf`:文字取 `selectable.getSelectedContent()?.plainText`;矩形取 `selectable.value.selectionRects`,逐个用 `MatrixUtils.transformRect(selectable.getTransformTo(null), rect)` 换到窗口坐标,顺序照框架给的(阅读顺序)。`getTransformTo` 只能在布局之后调用,所以只在复制和右键裁决时调,登记的时候不调。
- `assembleSelectedText` 的规则(design.md L5 的六步):
  1. 清理:每段文字删掉 U+E000 到 U+F8FF 和 U+FFFC;段内部的换行、回车、制表符各换成一个空格,两端的空白去掉;删完没有文字的段丢弃。
  2. 剔除合并件:一段的某个矩形里套着另一个层数更深的段的矩形(两个矩形相等也算套着),这一段是滚动区合并出来的那一份,丢弃。
  3. 归属:每一段按它第一个矩形的中心,归到范围包含这个中心、面积最小的行标记;同理找范围包含中心、面积最小的格标记。行标记先按上沿排序,每一段用二分查找找候选,不逐个比较。
  4. 没有行标记的段按视觉行分:按中心的纵坐标从上到下;一段与当前行里每一段的纵向重叠都超过较矮一段的一半,才并入当前行,否则另起一行。一行之内按横坐标排,用制表符连接。
  5. 有行标记的项出一行。格是项里的每个格标记各算一格(只算有选中文字的格;没有选中文字的格不出现在结果里),不在任何格标记里的段各自算一格。各格的第一行文字(格里最靠上的那一段)两两上下都有重叠,按表格行处理,格按横坐标从左到右排;否则按卡片处理,格按视觉行取(同一视觉行上的几格依次排,再是下一行),仍然连成一行。格内的几段先上后左,用空格连接;格与格之间用制表符。
  6. 所有的行(有标记的、没标记的)按上沿的纵坐标排序,用换行连接;没有文字时返回空串。
- `assembleCopyText` 对每个段调 `selectedTextOf`,把不是 null 的交给 `assembleSelectedText`。

**Tests**(测试助手随测试文件):

```dart
Rect rr(double l, double t, double w, double h) => Rect.fromLTWH(l, t, w, h);
SelectedText seg(String text, List<Rect> rects, {int depth = 0}) => SelectedText(text: text, rects: rects, depth: depth);
CopyMarker rowM(Rect r) => CopyMarker(kind: CopyMarkerKind.row, rect: () => r);
CopyMarker cellM(Rect r) => CopyMarker(kind: CopyMarkerKind.cell, rect: () => r);

/// spec 示例数据的一行。dy = 0 是「打车」那一行(日期 12-13、金额 ¥28.00、分类 交通);
/// dy = 56 是「午餐」那一行。版面(逻辑像素):行高 36;日期 x 0;描述格 x 56 宽 140,
/// 上面一行在 y + 4、小字在 y + 20;分类 x 204;账户 x 362;金额 x 520;单行的格都在 y + 10、高 16。
List<SelectedText> dachePieces(double dy);
List<SelectedText> lunchPieces(double dy);
List<CopyMarker> rowMarkers(double dy) => [rowM(rr(0, dy, 600, 36)), cellM(rr(56, dy, 140, 36))];
```

```dart
// copy_text_assembler_test.dart
test('整行复制:格间制表符,格里的两行小字用空格连接(FR-4、FR-6)', () {
  expect(assembleSelectedText(lunchPieces(56), rowMarkers(56)),
      '12-12\t午餐 招行卡\t餐饮\t招行卡\t¥35.00');
});
test('一行里只选中间几个格:没选到的格和下面的小字不在里面(FR-4)', () {
  expect(assembleSelectedText([seg('午餐', [rr(56, 60, 28, 16)]), seg('餐饮', [rr(204, 66, 28, 16)])], rowMarkers(56)),
      '午餐\t餐饮');
});
test('描述格里的账户小字(FR-6)', () {
  expect(assembleSelectedText([
        seg('餐', [rr(70, 60, 14, 16)]), seg('招行卡', [rr(56, 76, 42, 14)]),
        seg('餐饮', [rr(204, 66, 28, 16)]), seg('招行卡', [rr(362, 66, 42, 16)]), seg('¥35.00', [rr(520, 66, 56, 16)])],
      rowMarkers(56)), '餐 招行卡\t餐饮\t招行卡\t¥35.00');
});
test('两行整行复制:行间换行,中间的日期分隔各占一行(FR-5)', () {
  expect(assembleSelectedText([...dachePieces(0), seg('12 月 12 日 · 周六 · 1 笔', [rr(0, 40, 150, 16)]), ...lunchPieces(56)],
      [...rowMarkers(0), ...rowMarkers(56)]),
      '12-13\t打车 招行卡\t交通\t招行卡\t¥28.00\n12 月 12 日 · 周六 · 1 笔\n12-12\t午餐 招行卡\t餐饮\t招行卡\t¥35.00');
});
test('两行各只选到一部分(FR-5)', () {
  expect(assembleSelectedText([
        seg('车', [rr(84, 4, 14, 16)]), seg('招行卡', [rr(56, 20, 42, 14)]), seg('交通', [rr(204, 10, 28, 16)]),
        seg('招行卡', [rr(362, 10, 42, 16)]), seg('¥28.00', [rr(520, 10, 56, 16)]),
        seg('12 月 12 日 · 周六 · 1 笔', [rr(0, 40, 150, 16)]), ...lunchPieces(56)],
      [...rowMarkers(0), ...rowMarkers(56)]),
      '车 招行卡\t交通\t招行卡\t¥28.00\n12 月 12 日 · 周六 · 1 笔\n12-12\t午餐 招行卡\t餐饮\t招行卡\t¥35.00');
});
test('详情页上下两项:没有标记的文字按视觉行排(FR-5)', () {
  expect(assembleSelectedText([seg('金额', [rr(0, 0, 28, 16)]), seg('¥35.00', [rr(120, 0, 56, 16)]),
        seg('分类', [rr(0, 32, 28, 16)]), seg('餐饮', [rr(120, 32, 28, 16)])], const []),
      '金额\t¥35.00\n分类\t餐饮');
});
test('报表页上下两段是换行;折行的段落文字只出一次(FR-5)', () {
  expect(assembleSelectedText([seg('第一段', [rr(0, 0, 600, 16), rr(0, 16, 600, 16), rr(0, 32, 600, 16)]),
        seg('第二段', [rr(0, 64, 120, 16)])], const []),
      '第一段\n第二段');
});
test('账户卡:各格的第一行不都上下重叠,按卡片处理,整张卡是一行(FR-10)', () {
  expect(assembleSelectedText([
        seg('招商银行信用卡', [rr(16, 12, 112, 16)]), seg('储蓄卡', [rr(16, 28, 42, 14)]),
        seg('本期欠款', [rr(16, 56, 56, 14)]), seg('¥2,978.69', [rr(16, 70, 70, 16)]),
        seg('未出账', [rr(174, 56, 42, 14)]), seg('¥651.50', [rr(174, 70, 62, 16)])],
      [rowM(rr(0, 0, 320, 88)), cellM(rr(8, 8, 304, 40)), cellM(rr(8, 52, 150, 40)), cellM(rr(166, 52, 150, 40))]),
      '招商银行信用卡 储蓄卡\t本期欠款 ¥2,978.69\t未出账 ¥651.50');
});
test('格的先后、标记的先后、登记的先后都不影响结果', () {
  expect(assembleSelectedText(lunchPieces(56).reversed.toList(), rowMarkers(56).reversed.toList()),
      '12-12\t午餐 招行卡\t餐饮\t招行卡\t¥35.00');
});
test('图标字体的字符和占位字符剔除;删完没有文字的段丢弃(FR-6)', () {
  expect(assembleSelectedText([seg('\uE900', [rr(0, 0, 14, 14)]), seg('\uFFFC¥35.00', [rr(20, 0, 56, 16)])], const []),
      '¥35.00');
  expect(assembleSelectedText([seg('\uE900', [rr(0, 0, 14, 14)])], const []), '');
});
test('滚动区合并出来的那一份剔除,只用最细一层的段', () {
  expect(assembleSelectedText([
        seg('日期 8备注 8¥8.00', [rr(0, 123, 57, 14), rr(100, 123, 57, 14), rr(260, 123, 71, 14)]),
        seg('日期 8', [rr(0, 123, 57, 14)], depth: 1), seg('备注 8', [rr(100, 123, 57, 14)], depth: 1),
        seg('¥8.00', [rr(260, 123, 71, 14)], depth: 1)], const []),
      '日期 8\t备注 8\t¥8.00');
});
test('备注里带回车:换行、回车、制表符各换成一个空格,行列不乱', () {
  expect(assembleSelectedText([seg('第一行\n第二行\r\n第三行\t尾', [rr(0, 0, 200, 16)])], const []),
      '第一行 第二行 第三行 尾');
});
test('只有空白的段丢弃,不留下空的格或空行', () {
  expect(assembleSelectedText([seg('甲', [rr(0, 0, 20, 16)]), seg('', [rr(40, 0, 20, 16)]),
        seg('  \n ', [rr(80, 0, 20, 16)]), seg('乙', [rr(120, 0, 20, 16)])], const []),
      '甲\t乙');
});
test('一万行、八万段:十秒内拼完,结果是一万行(防逐个比较的退化)', () {
  // 一万个行标记(上沿 36 × 行号),每行八段(同在一行、x 递增);上限放宽,防的是上亿次比较那种量级。
  expect(result.split('\n').length, 10000);
  expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
});
```

---

## Task 2 — 页面级组件的骨架、选区登记处、可建完的列表

- [x] 提交:`feat(selection): F82(2/13) 页面级组件骨架、选区登记处、可建完的列表`

**Files**:Modify `lib/core/selection/selection_tracker_scope.dart`(加 `SelectionRegistry`、`SelectionTracker`、`SelectionTrackerScope`);Create `lib/core/selection/tracked_list_view.dart`;Create `lib/core/selection/page_text_selection.dart`(本任务只有骨架:范围、控制器、部件从外到里的层次;复制、全选、右键在后面三个任务里加);Modify `lib/core/widgets/current_route_selection_area.dart`。Test:`test/core/selection/selection_tracker_scope_test.dart`、`test/core/selection/tracked_list_view_test.dart`、`test/core/selection/current_route_selection_area_test.dart`(都是 Create)。

**Interfaces** — Consumes:任务 1 的 `SelectionPiece`、`selectedTextOf`。Produces:

```dart
// selection_tracker_scope.dart
/// 控制器的登记表:按登记的先后排,只读视图。登记与撤销都是常数时间(链式哈希表)。
class SelectionRegistry { List<SelectionPiece> get pieces; }
/// 框架登记处的中间人:先记一笔(同一段再登记时更新它的层数),再原样转交给 inner。
class SelectionTracker implements SelectionRegistrar {
  SelectionTracker({required SelectionRegistrar inner, required SelectionRegistry registry, required int depth});
}
/// 放在滚动区里面的部件。外面没有页面级组件、或者没有选区组件时原样透传。
class SelectionTrackerScope extends StatefulWidget { const SelectionTrackerScope({super.key, required this.child}); }

// tracked_list_view.dart
const double kBuildAllRowsCacheExtent = 1e7;   // 有限的大数;传无穷大会触发语义节点的断言
/// 全选期间的开关;靠它读标记的部件在开关变化时重建。
class BuildAllRowsScope extends InheritedNotifier<ValueListenable<bool>> {
  const BuildAllRowsScope({super.key, required super.notifier, required super.child});
  static bool of(BuildContext context);
}
/// ListView 的子类:三个构造函数与 ListView 同名,公开的命名参数原样转交。
class TrackedListView extends ListView { TrackedListView({...}); TrackedListView.builder({...}); TrackedListView.separated({...}); }
/// 给不是 ListView 子类的按需构建列表用(拖拽排序列表):随开关重建,把当前的标记交给 builder。
class BuildAllRows extends StatelessWidget {
  const BuildAllRows({super.key, required this.builder});   // Widget Function(BuildContext context, bool buildAll) builder
}

// page_text_selection.dart
class PageTextSelection extends StatefulWidget { const PageTextSelection({super.key, required this.child}); }
/// 把控制器交给下面的登记处、标记和右键挂载区。
class PageSelectionScope extends InheritedWidget {
  static PageSelectionController? maybeOf(BuildContext context); static PageSelectionController of(BuildContext context);
}
class PageSelectionController extends ChangeNotifier {
  FocusNode get focusNode;                          // 控制器自己的,交给选区组件
  GlobalKey<SelectableRegionState> get selectionKey; // 选区组件的全局键;过渡期间 currentState 为 null
  ValueListenable<bool> get buildAllRows;           // 全选期间为真(任务 4 开始置真)
  SelectionRegistry get registry;
}

// current_route_selection_area.dart
CurrentRouteSelectionArea({super.key, required this.child, this.focusNode, this.contextMenuBuilder,
    this.onSelectionChanged, this.selectionKey})
```

- 层数:页面根部的登记处是 0;在另一个登记处里面的比它外面那层多 1。
- `SelectionTracker`:框架把一段文字登记上来时,先在登记表里记一笔(层数用登记处自己的),再 `inner.add`;撤销时两边都撤。每个登记处自己记着它转交过哪些段;登记处离开页面时把这些段从表里一并撤销——子部件先撤销、登记处先撤销两种顺序都不能出错,也不能在选区组件销毁之后再转交给它。
- `SelectionTrackerScope`:从 `PageSelectionScope.maybeOf` 取控制器,从 `SelectionContainer.maybeOf` 取外面那层的登记处;两者缺一就原样透传。有则包一层 `SelectionRegistrarScope(registrar: SelectionTracker(...))`,并把自己的层数交给里面的登记处。
- `TrackedListView` 改写两处:`buildSlivers` 把返回的每一个列表段包进 `SelectionTrackerScope`;`build` 先读 `BuildAllRowsScope.of(context)` 再照常构建。部件对外的 `cacheExtent`:标记为真时是 `kBuildAllRowsCacheExtent`,否则是 `super.cacheExtent`。项目的静态检查如果不允许在子类里改写这个取值,就照 design.md 的 Risks 换成在调用点外面套一层随开关重建的部件,行为相同,并记一条裁定。
- `PageTextSelection` 从外到内(design.md 的 L1;本任务只做第 1、4、5 层):`PageSelectionScope` → `CurrentRouteSelectionArea`(带控制器的 `focusNode` 与 `selectionKey`)→ `BuildAllRowsScope`(控制器的 `buildAllRows`)→ 页面根部的 `SelectionTrackerScope` → 页面的内容。控制器由 `PageTextSelection` 的 State 创建和销毁。
- `CurrentRouteSelectionArea`:四个可选参数原样转交给 `SelectionArea`;不传时与现在逐字节相同。头注补一段 F82 的说明。

**Tests**:

```dart
// selection_tracker_scope_test.dart
// pump(t, child) = MaterialApp(home: Scaffold(body: PageTextSelection(child: child)))
// 控制器的取法(本文件里直接写这个表达式):PageSelectionScope.of(t.element(find.text('页头')))
// depthsOf(c):全选之后(c.selectionKey.currentState!.selectAll())登记表里各段文字的层数;合并那一份的文字是各段连起来的
testWidgets('登记处记下每段文字和它的层数:页面根部 0,滚动区里面 1', ...)      // {'页头': 0, '滚动区里的': 1}
testWidgets('滚动区的整体那一份记在外层(层数 0),里面各段记在里层(层数 1)', ...) // TrackedListView(children: [Text('行一'), Text('行二')])
                                                                                  // → {'页头': 0, '行一行二': 0, '行一': 1, '行二': 1}
testWidgets('登记处离开页面时,它转交过的段一并撤销')
testWidgets('列表项带着新键重建之后,登记表里只有新行')                        // 行文字从「行一」换成「新一」且键也换:旧段不在表里
testWidgets('外面没有页面级组件、或者没有选区组件时原样透传,不抛异常')
testWidgets('选中矩形是窗口坐标:滚动过、设备像素比 1.5 时与渲染对象换算的结果相同', ...) // 列表先滚 260 像素;
                                                                                  // selectedTextOf(段).rects.first 与 t.getRect(find.text('行 8', skipOffstage: false))
                                                                                  // 用 rectMoreOrLessEquals(epsilon: 1.0) 比左缘和上沿

// tracked_list_view_test.dart
testWidgets('全选期间已加载的行全部建出来;开关关掉后恢复', ...)   // 视口高 300、300 行:先 built < 300;notifier 置真、pump → 300;置假、pump → < 300
testWidgets('缓存范围:全选期间是 10 的 7 次方,平时与 ListView 相同')
testWidgets('三个构造函数与 ListView 同名同参:children、builder、separated')  // separated 渲染分隔;padding、controller 原样生效
testWidgets('BuildAllRows 随开关重建,把当前的标记交给 builder')

// current_route_selection_area_test.dart
testWidgets('过渡完成后包上 SelectionArea,过渡期裸透传(既有行为不变)')
testWidgets('四个可选参数原样转交给 SelectionArea')
testWidgets('页面级组件的骨架:范围把控制器交给下面,选区组件带着控制器的焦点节点和全局键')
```

---

## Task 3 — 复制标记与复制

- [x] 提交:`feat(selection): F82(3/13) 复制标记与复制 — Ctrl+C 走应用自己的拼装`

**Files**:Modify `lib/core/selection/copy_markers.dart`(加 `CopyRow`、`CopyCell`);Modify `lib/core/selection/page_text_selection.dart`(复制动作)。Test:Create `test/core/selection/selection_test_support.dart`(共用助手)、`test/core/selection/page_text_selection_copy_test.dart`。

**Interfaces** — Consumes:任务 1、2。Produces:

```dart
// copy_markers.dart
/// 列表里的一项(一行,或者一张卡片):复制出来占一行。
class CopyRow extends StatefulWidget { const CopyRow({super.key, required this.child}); }
/// 一项里上下叠着几行文字的格:这几行之间用空格连接。
class CopyCell extends StatefulWidget { const CopyCell({super.key, required this.child}); }

// PageSelectionController 新增
List<CopyMarker> get copyMarkers;   // 只读
bool get hasSelection;              // 最细一层里带选区的段至少有一段
List<SelectionPiece> get selectedPieces;   // 最细一层里带选区的段
Future<void> copy();
```

- 标记在构建时向控制器登记一个 `CopyMarker`(`rect` 到用到时才计算:标记那个盒子的全局矩形),销毁时撤销;外面没有页面级组件时不登记。
- `PageTextSelection` 在第 1 层与过渡门之间加一层 `Actions`,登记 `CopySelectionTextIntent`,处理函数调 `controller.copy()`(design ADR-2:框架自带的拼接式复制因此不再运行)。
- `copy()`(design L8):取 `selectedPieces` → `assembleCopyText` → `Clipboard.setData`;没有选区时什么都不做;不弹提示。最细一层的判断与拼装的第 1、2 步相同。

**Interfaces**(测试助手,后面各任务的页面测试都 import):

```dart
// test/core/selection/selection_test_support.dart
void installClipboardMock()            // setUp 里调:拦下剪贴板写入;每次写入之前先把上次的内容清掉
String? lastCopied                     // 最近一次写进剪贴板的文字
PageSelectionController pageControllerOf(WidgetTester t)
Offset textPointAt(WidgetTester t, Finder text, double fx, {double fy = 0.5})   // 文字横向 fx、纵向 fy 处的一点(0 到 1)
Future<void> dragSelectPoints(WidgetTester t, Offset from, Offset to, {int steps = 30})
Future<void> dragSelectText(WidgetTester t, Finder from, Finder to, {int steps = 30})
// 从 from 的第一个字拖到 to 的最后一个字:按下点在文字左缘往右 2 个逻辑像素、垂直居中;松开点在右缘往左 2 个逻辑像素
Future<void> rightClickAt(WidgetTester t, Offset at)
Future<void> rightClickHoldAt(WidgetTester t, Offset at, {Duration hold = const Duration(milliseconds: 500)})
Future<void> pressCtrlC(WidgetTester t)
Future<void> pressCtrlA(WidgetTester t)
Future<void> selectAllFromController(WidgetTester t)   // controller.selectAll() 之后 pump 两次(任务 4 起可用)
/// 断言页面里恰好有一个页面级组件;在 [text] 上从第一个字拖到最后一个字,Ctrl+C 之后剪贴板就是这段文字。
Future<void> expectPageBodySelectable(WidgetTester t, String text, {bool skipOffstage = false})
/// 替身版的交易行,版面照 spec 的示例数据(任务 1 测试里的尺寸):已打 CopyRow,描述格已打 CopyCell;
/// iconBox、avatar 传入时在行首、账户格前各放一段图标字体的文字和头像字,外面包 SelectionContainer.disabled。
Widget sampleTxnRow({required String date, required String desc, required String sub, required String category,
    required String account, required String amount, bool iconBox = false, bool avatar = false})
Widget sampleDaySeparator(String text)   // 一行没有标记的文字
```

**Tests**:

```dart
// page_text_selection_copy_test.dart —— 页面是 PageTextSelection 包着示例数据的两行和中间的日期分隔
testWidgets('只选了一段:Ctrl+C 之后剪贴板就是那段(FR-3)')            // 从「午」字里拖到「午」「餐」两字的分界 → '午'
testWidgets('整行复制(FR-4)')                                           // '12-12\t午餐 招行卡\t餐饮\t招行卡\t¥35.00'
testWidgets('一行里只选中间几个格(FR-4)')                              // 贴着字的上沿从描述格拖到分类格 → '午餐\t餐饮'
testWidgets('两行整行复制,中间隔着日期分隔(FR-5)')
testWidgets('两行各只选到一部分(FR-5)')
testWidgets('描述格里的账户小字用空格连接(FR-6)')                      // '餐 招行卡\t餐饮\t招行卡\t¥35.00'
testWidgets('行里的图标和头像字排除之后不进复制结果(FR-6)')            // 整行选中 → 与「整行复制」的结果相同
testWidgets('图标字体的字符被拖选进去时,复制结果里没有它(FR-6)')
testWidgets('焦点在输入框里:Ctrl+C 复制的是输入框里选中的字(FR-3)')     // 页身上另有选区;结果是输入框里选中的那几个字
testWidgets('没有选区时复制什么都不做')
testWidgets('标记随列表项销毁而撤销;外面没有页面级组件时标记原样透传')   // copyMarkers 的条数跟着行数走
```

---

## Task 4 — 全选

- [x] 提交:`feat(selection): F82(4/13) 全选 — 管到页面上全部已加载的文字,菜单里写明范围`

**Files**:Modify `lib/core/selection/page_text_selection.dart`。Test:Create `test/core/selection/page_text_selection_select_all_test.dart`。

**Interfaces** — Consumes:任务 2 的 `buildAllRows`、`BuildAllRowsScope`、`TrackedListView`。Produces:

```dart
/// 「还有行没取回来」的页面用它写明全选的范围(design ADR-9)。
class SelectAllLabel { const SelectAllLabel({required this.unit, required this.loadedCount}); final String unit; final int Function() loadedCount; }
// PageTextSelection 加可选参数 selectAllLabel
// PageSelectionController 新增
String get selectAllLabel;   // 没给 SelectAllLabel 是「全选」;给了是「全选已加载的 ${loadedCount()} ${unit}」,每次取的时候现算
Future<void> selectAll();
```

- `Actions` 再登记 `SelectAllTextIntent`,处理函数调 `controller.selectAll()`。
- `selectAll()`(design L7):请求焦点 → `buildAllRows` 置真 → 对已经构建的文字先做一次框架的全选 → 下一帧(列表把已加载的行都建出来之后)再做一次,把它们一并选进。第二步用帧末回调排到下一帧,不靠等待;调用之后 `pump` 两次就能看到结果。选区组件不在(过渡期间)时什么都不做。
- `buildAllRows` 置回假的三个时机:选区变成空(`SelectionArea.onSelectionChanged` 回调里,选区的菜单项 `contextMenuButtonItems` 里没有「复制」这一项就是空);选区组件被过渡门摘掉(页面根部的登记处发现外面那层的登记处没了);页面销毁。
- 两个页面(交易记录页、冲突面板)始终写「全选已加载的 N 笔(条)」,全部取回之后 N 就是总数;其余页面不传,写「全选」。

**Tests**:

```dart
// page_text_selection_select_all_test.dart
testWidgets('整页一次构建的页面:全选选到每一行(FR-10)')            // Column 里 10 行 → 10 行都在剪贴板里
testWidgets('往下滚才加载的页面:全选选到已加载的全部行(FR-10)')     // TrackedListView.builder,行数 50 → 150;视口里画得下一部分
testWidgets('全选之后又加载的行不在选区里(FR-10)')                  // 150 → 200 行:剪贴板仍是 150 行
testWidgets('再按一次全选,新加载的行也选进去')                      // 200 行
testWidgets('按需构建、内容已经全部取回(FR-10)')                    // TrackedListView(children:) 20 行 → 20 行
testWidgets('选区清掉之后缓存范围恢复,多建出来的行销毁(FR-10)')     // buildAllRows 为假;已构建的行数回落
testWidgets('选区组件被过渡门摘掉时开关复位')                        // 推一个过渡 30 秒的页面路由,pump 一帧
testWidgets('页面销毁时开关复位,不抛异常')
testWidgets('菜单项文字(FR-11)')                                    // 没给:「全选」;笔、150:「全选已加载的 150 笔」;条、10:「全选已加载的 10 条」
testWidgets('Ctrl+A 与菜单里的全选走同一个动作(FR-10)')
testWidgets('焦点在输入框里按 Ctrl+A,只选输入框里的字')
```

---

## Task 5 — 右键由页面统一裁决;右键菜单宿主接口

- [x] 提交:`feat(design_kit): F82(5/13) 右键由页面统一裁决 — 右键菜单宿主接口;输入框里的右键不参与`

**Files**:Modify `packages/design_kit/lib/src/context_menu_region.dart`;Modify `lib/core/selection/page_text_selection.dart`。Test:Modify `test/core/widgets/context_menu_region_test.dart`;Create `test/core/selection/page_text_selection_right_click_test.dart`。

**Interfaces** — Consumes:任务 3、4 的 `copy()`、`selectAll()`、`selectAllLabel`。Produces:

```dart
// packages/design_kit/lib/src/context_menu_region.dart(新符号都经 design_kit.dart 导出)
/// 右键菜单宿主:页面上统一裁决右键的那一层。
abstract interface class ContextMenuRegionHost {
  void registerMenuRegion(ContextMenuRegionEntry entry);
  void unregisterMenuRegion(ContextMenuRegionEntry entry);
}
/// 一个右键挂载区:范围,以及给定落点时该弹的菜单项。
class ContextMenuRegionEntry { const ContextMenuRegionEntry({required this.rect, required this.itemsAt}); final Rect Function() rect; final List<MenuItemData> Function(Offset globalPosition) itemsAt; }
/// 把宿主交给下面的 ContextMenuRegion。
class ContextMenuRegionHostScope extends InheritedWidget {
  const ContextMenuRegionHostScope({super.key, required this.host, required super.child});
  static ContextMenuRegionHost? maybeOf(BuildContext context);
}
/// 在指针的位置弹菜单;有宿主和没有宿主两条路共用(就是现在 _show 的那段)。
Future<void> showContextMenuAt(BuildContext context, Offset position, List<MenuItemData> items)
class ContextMenuRegion extends StatefulWidget { const ContextMenuRegion({super.key, required this.child, required this.items}); }

// PageSelectionController 新增(同时实现 ContextMenuRegionHost)
bool selectionContains(Offset globalPosition);                   // 最细一层的带选区的段里,落点在它某个选中矩形的范围之内(上下各放宽 3、左右各放宽 1 个逻辑像素)
ContextMenuRegionEntry? menuRegionAt(Offset globalPosition);     // 范围包含落点、范围最小的那个挂载区
List<MenuItemData> get selectionMenuItems;                        // 「复制」「全选」两项
void onSecondaryButtonDown(Offset globalPosition);
void registerMenuRegion(ContextMenuRegionEntry entry);
void unregisterMenuRegion(ContextMenuRegionEntry entry);
```

- 设计包(design ADR-7、L6):`ContextMenuRegion` 改成有状态的部件。外面有宿主(`ContextMenuRegionHostScope.maybeOf`)时把自己登记给宿主——范围到用到时才算,`itemsAt` 返回它的 `items`——不挂手势;没有宿主时挂手势、调 `showContextMenuAt`,行为与现在相同。`items` 为空时不登记也不挂手势。参数 `itemsOverrideFor` 删掉(design ADR-12)。
- `PageTextSelection` 的第 3 层(design L1、ADR-6):页身根部一个只认鼠标右键(第二个按钮)的手势识别器,一按下就赢,把位置交给 `controller.onSecondaryButtonDown`。加入手势竞争之前先看落点:命中路径里有可编辑的文本(`RenderEditable`)就不加入,交给输入框自己。
- `onSecondaryButtonDown`(design L6):请求焦点 → 落在选中的文字上(`selectionContains`)就弹选区菜单;否则有选区就清掉,落点上有行菜单(`menuRegionAt`)就弹行菜单(菜单项由挂载区给),都没有就不弹。选区组件不在时跳过与选区有关的两步。菜单都经 `showContextMenuAt` 弹出,用的是页面级组件自己的上下文。
- 选区菜单两项:「复制」(`LucideIcons.copy`,调 `copy()`)、「全选」或「全选已加载的 N 笔(条)」(`LucideIcons.textSelect`,调 `selectAll()`)。
- `PageTextSelection` 把控制器经 `ContextMenuRegionHostScope` 交给下面的 `ContextMenuRegion`(第 1 层之内)。

**Tests**:

```dart
// page_text_selection_right_click_test.dart —— 页面:PageTextSelection 包着几行带行菜单的示例交易行(ContextMenuRegion 两项:编辑、删除)
testWidgets('落在选中的文字上出选区菜单,里面有「复制」和「全选」(FR-7)')
testWidgets('行上有选区:出选区菜单,不出行菜单(FR-7)')
testWidgets('选中「午餐」之后右键点在它正下方的「招行卡」上:行菜单(精确到字)')
testWidgets('跨多行、每行只选一部分,右键点在中间一行被选中的文字上:选区菜单(FR-7)')
testWidgets('行上没有选区:出行菜单(FR-8)')
testWidgets('同一行没被选中的格上右键:行菜单(FR-8)')
testWidgets('没有行菜单的页面上没有选区:没有任何菜单(FR-8)')
testWidgets('有选区时点在选区之外:选区消失(FR-8)')
testWidgets('快速右键只出现选区菜单(FR-9)')
testWidgets('按住右键半秒:只出现选区菜单,过程中没有别的菜单闪现(FR-9)')
testWidgets('输入框里右键:出输入框自己的菜单,页面级的裁决不参与(FR-12)')
testWidgets('右键之后焦点在页身里,接着按 Ctrl+C 复制的是选中的文字')
testWidgets('滚动之后右键落在选中的文字上:选区菜单')
testWidgets('页面切换动画进行中右键:没有选区,落点上有行菜单就出行菜单')
testWidgets('菜单开着时切走页面,回来之后右键照常,不抛异常')

// context_menu_region_test.dart
// 改:itemsOverrideFor 的三个组件用例删掉(行为由上面的页面级用例证明);其余四个照旧全绿
// 加:
testWidgets('有宿主:把自己登记给宿主,范围是这一块的全局矩形,菜单项就是 items;销毁时撤销')
testWidgets('有宿主:行内不再挂手势,右键不自己弹菜单;没有宿主时照旧自己弹')
testWidgets('showContextMenuAt 在给定的位置弹出菜单,点项回调生效')
```

`test/assistant/presentation/widgets/agent_audit_dialog_test.dart` 不改、照旧全绿(对话框里没有宿主,走原来的手势)。

---

## Task 6 — 触摸工具条与不改手势

- [x] 提交:`feat(selection): F82(6/13) 触摸工具条与不改手势 — 长按、双击、三击照旧`

**Files**:Modify `lib/core/selection/page_text_selection.dart`(把 `contextMenuBuilder` 交给过渡门)。Test:Create `test/core/selection/page_text_selection_gestures_test.dart`。

**Interfaces** — Consumes:任务 3 到 5。Produces:没有新的公开成员。

- 触摸工具条(design L9、ADR-10):`contextMenuBuilder` 返回 `AdaptiveTextSelectionToolbar.buttonItems`,两项是 `ContextMenuButtonItem`——「复制」(`ContextMenuButtonType.copy`,调 `copy()`)与全选那一项(`ContextMenuButtonType.selectAll`,文字取 `selectAllLabel`,调 `selectAll()`)。文字固定是应用自己的,不取系统按语言给的默认文字。取选中位置(`contextMenuAnchors`)之前先确认选区没有收起,读不到位置时退到框架给的上一次落点。
- 不改任何手势:拖选、双击、三击、长按、长按后拖动、左键点击都是框架原来的行为(ADR-2、ADR-16)。本任务只证明它们没被改坏。

**Tests**:

```dart
// page_text_selection_gestures_test.dart
testWidgets('按需构建的页面上长按:选中手指下的那一个字,工具条上是「复制」「全选」(FR-16、ADR-13)')   // TrackedListView;触摸按住 600 毫秒再松开
testWidgets('一次性构建的页面上长按:选中一个字(FR-16)')                                                // Column
testWidgets('长按之后按住不放再拖动:选区延伸到拖过的文字(FR-19)')
testWidgets('工具条上点「复制」:剪贴板是选中的字')
testWidgets('工具条的全选一项也写明范围(FR-11)')                                                       // 「全选已加载的 150 笔」
testWidgets('嵌在页面里的网格里的文字长按不选(框架如此,已知的一处不一致)')
testWidgets('双击选中一个英文词,三击选中一段(FR-2)')                                                   // 'AAPL 2026-12-12':双击 AAPL → 'AAPL';三击 → 'AAPL 2026-12-12'
testWidgets('可点击的行上单击优先:点在文字上照旧触发,双击、三击不选字(ADR-16)')                       // InkWell 行:点一下回调一次;选区不存在
testWidgets('上下叠着两行字的格里三击,只选中点中的那一行(ADR-16)')
testWidgets('鼠标单击不选字,按下时会先清掉旧选区(框架行为不变)')
```

---

## Task 7 — 交易记录页接线;F81 的行内选区菜单判断退役

- [x] 提交:`feat(transaction): F82(7/13) 交易记录页接线 — 行标记、装饰件排除、F81 的行内选区菜单判断退役`

**Files**:Modify `lib/transaction/presentation/pages/transactions_page.dart`(L36 的 import、L427-464、`_MonthRow`、`_DayRow`、`_DayHeader`、`_TxTableRow`、`_MobileTxnCard`、`_TxMain`、`_TxIconBox`、`_AccountTag`、`_RowOpMenu`);Modify `lib/transaction/presentation/widgets/filter_bar.dart`(L193、L595);Delete `lib/transaction/presentation/widgets/txn_selection_menu.dart`。Test:Create `test/transaction/presentation/pages/transactions_page_text_selection_test.dart`;Modify `test/transaction/presentation/pages/transactions_page_row_menu_test.dart`、`test/transaction/presentation/pages/transactions_page_test.dart`、`test/transaction/presentation/pages/transactions_page_grouping_test.dart`(三处 `find.byType(ListView)`)、`test/app/widgets/app_shell_test.dart`。

**Interfaces** — Consumes:任务 2 到 6 的全部。

- L427:`CurrentRouteSelectionArea` 换成 `PageTextSelection`,传 `SelectAllLabel(unit: '笔', loadedCount: ...)`——取页脚「已显示 N 笔」的那个数,即列表模型里 `_TxnListEnd.shownCount`(已加载各页之和),列表里还没有这一项时取 0;L439 的 `ListView.builder` 换成 `TrackedListView.builder`。
- `_TxTableRow`:最外面是 `CopyRow`,里面是 `ContextMenuRegion`(四项照旧;`itemsOverrideFor` 与它的 import 删掉),再里面是 `InkWell`。`_TxMain` 里上下两行文字的 Column 包 `CopyCell`。`_TxIconBox`、`_AccountTag` 的头像字、`_RowOpMenu` 各包 `SelectionContainer.disabled`。
- `_MobileTxnCard`:整卡包 `CopyRow`;里面的图标盒、头像字包 `SelectionContainer.disabled`。
- `_MonthRow`:包 `CopyRow`;右侧的小计(笔数、收入、支出几小段)包 `CopyCell`。`_DayRow` 与手机宽度的 `_DayHeader`:包 `CopyRow`。
- `TxnSearchField` 的输入框(L193)、`_Picker` 的 `DropdownButtonFormField`(L595):各包 `SelectionContainer.disabled`(ADR-15)。接线后按全选、复制,逐个看剪贴板里还有没有别的看不见的文字(标签下拉之类);有就同样排除。
- 行菜单:行上的 `ContextMenuRegion` 不用改调用方式,外面有了宿主,它自己登记。
- 既有测试:`transactions_page_row_menu_test.dart` 里与选区菜单有关的六个用例(拖选后右键、同一行的别的字、跨多行、同一行左边的格子、两行之间的留白、点「全选」、Ctrl+C)搬进新文件并照下面的断言改写,原文件只留「没有选中:行菜单四项」和「复制交易」两个;`transactions_page_test.dart` 里反馈1a 的拖选用例照旧要过。

**Tests**(新文件的夹具照 `transactions_page_test.dart` 的搭法,数据换成 spec 开头的示例数据:账户「招行卡」「餐饮」「交通」,两笔支出,合计里 12-12 这一天是 1 笔;窗口 1440×1100 让行都在屏内;需要很多行时把窗口调成 1440×900):

```dart
testWidgets('已有选区的一页照旧能拖选(FR-1)')
testWidgets('整行复制(FR-4)')                          // '12-12\t午餐 招行卡\t餐饮\t招行卡\t¥35.00'
testWidgets('一行里只选中间几个格(FR-4)')              // '午餐\t餐饮'
testWidgets('两行整行复制(FR-5)')                      // 三行,中间是「12 月 12 日 · 周六 · 1 笔」
testWidgets('两行各只选到一部分(FR-5)')
testWidgets('描述格里的账户小字(FR-6)')                // '餐 招行卡\t餐饮\t招行卡\t¥35.00'
testWidgets('图标、头像字、行尾按钮不算文字(FR-6)')   // 整行复制的结果里没有私有区字符、没有第三个「招」
testWidgets('手机宽度的行也打了标记:整张卡复制成一行')
testWidgets('交易行:右键落在选中的文字上(FR-7)')      // 拖选「午餐」→ 右键 → 复制 → 剪贴板「午餐」
testWidgets('跨多行、每行只选一部分,右键点在中间一行(FR-7)')
testWidgets('跨行选区,右键两行之间的留白:行菜单')
testWidgets('同一行没被选中的格上右键:行菜单(FR-8)')
testWidgets('快速右键、按住右键半秒:只有一个菜单(FR-9)')
testWidgets('滚动之后右键落在选中的文字上:选区菜单')
testWidgets('菜单项文字(FR-11)')                      // 加载了 150 笔 →「全选已加载的 150 笔」
testWidgets('往下滚才加载的页面:全选选到 150 笔(FR-10)')   // 三页各 50 笔;复制后以「日-月」开头的行正好 150 行
testWidgets('全选之后又加载的行不在选区里(FR-10)')         // 再加载 50 笔:仍是 150 行;再按一次 Ctrl+A → 200 行
testWidgets('下拉里没打开的选项和搜索框的占位提示不在剪贴板里(FR-18)')   // 全选、复制:不含「全部分类」「搜索描述…」
testWidgets('搜索框里选字:只有搜索框里有选区,页身上没有(FR-18)')
testWidgets('输入框里右键:输入框自己的菜单(FR-12)')
testWidgets('删除确认对话框开着时,在对话框的文字上拖选:选不中(FR-18)')
testWidgets('删除一笔之后再复制:结果里没有被删的那一行')
testWidgets('触摸屏上长按行里的描述:选中一个字(FR-16)')
```

```dart
// transactions_page_row_menu_test.dart(改写后保留)
testWidgets('没有选中:行菜单四项,自上而下是编辑、复制交易、复制备注、删除(FR-8)')
testWidgets('「复制交易」:带着这一笔打开新建表单')
// app_shell_test.dart 加(用它 ⑨B 那条的夹具;交易记录页要的 bloc 与数据在本条用例里补桩)
testWidgets('拖选了一段文字之后按 Ctrl+K:命令面板照常打开(FR-15)')
```

---

## Task 8 — 账户页与首页

- [x] 提交:`feat(account): F82(8/13) 账户页与首页接线`

**Files**:Modify `lib/account/presentation/pages/accounts_page.dart`(L746、L1385、L1700、`_AccountCard`);Modify `lib/core/widgets/search_field.dart`(L94 的输入框);Modify `lib/auth/presentation/pages/home_page.dart`(L244、L954、L1031、`_SummaryCard`、`_QuickTile`、`_TxnMiniRow`、`_DebtMiniRow`)。Test:Create `test/account/presentation/pages/accounts_page_text_selection_test.dart`;Modify `test/auth/presentation/pages/home_page_test.dart`。

- 页身包 `PageTextSelection`:页面自己建 `Scaffold` 的,包住 `body` 的内容;页面只返回内容的,包住返回的那个部件。29 页都是这一条。
- 账户页(design L10):L746 的 `SingleChildScrollView` 里面套一个登记处;L1385 横向分类条的内容套登记处;L1700 `GridView.builder` 的每一格外面套登记处;`_AccountCard`(紧凑版与完整版)包 `CopyRow`,卡片名与副行、右下的标签与数值这两处上下叠字的格包 `CopyCell`;图标圈包 `SelectionContainer.disabled`;`_cardShell` 里的 `ContextMenuRegion` 不用改。空状态的列表(L634)不动。
- `SearchField`(账户、负债、债权、持仓共用):输入框包 `SelectionContainer.disabled`。
- 首页:L244 的 `SingleChildScrollView` 里面套一个登记处;`_SummaryCard`、`_QuickTile`、`_TxnMiniRow`、`_DebtMiniRow` 包 `CopyRow`,两个网格(L954、L1031)的每一格外面套登记处;`_QuickTile` 的图标块、空状态的图标包 `SelectionContainer.disabled`;饼图不动(任务 9 在部件里排除)。

**Tests**(夹具照各页现有的测试文件):

```dart
// accounts_page_text_selection_test.dart
testWidgets('列表页上拖选一个格:七个字成为选区(FR-1)')            // 「招商银行信用卡」从「招」拖到「卡」→ 剪贴板就是这七个字
testWidgets('账户卡:右键落在选中的文字上出选区菜单,没有「账户详情」「记一笔」(FR-7)')
testWidgets('账户卡上没有选区:出「账户详情」「记一笔」(FR-8)')
testWidgets('整页一次构建的页面:全选选到 10 张卡,复制后 10 行是账户(FR-10)')
testWidgets('账户卡,拖选后右键:菜单里写「全选」(FR-11)')
testWidgets('账户卡整张选中:复制成一行,图标圈不在里面')
testWidgets('搜索框里选字:页身上没有选区(FR-18)')

// home_page_test.dart 加
testWidgets('页身能拖选并复制(FR-1)')                               // 汇总卡、近期交易的小行
testWidgets('资产分解四卡(嵌在页面里的网格)里的文字鼠标能拖选;饼图里的数字选不中(FR-18)')
```

---

## Task 9 — 一次性构建的卡片页;图表内部的文字排除

- [x] 提交:`feat(client): F82(9/13) 一次性构建的卡片页接线 — 负债、债权、预算、目标、持仓、证券、设置、自动备份;图表内部的文字排除`

**Files**:Modify `lib/debt/presentation/pages/debts_page.dart`、`lib/debt/presentation/pages/receivables_page.dart`、`lib/budget/presentation/pages/budget_list_page.dart`、`lib/goal/presentation/pages/goal_list_page.dart`、`lib/holding/presentation/pages/holdings_page.dart`、`lib/holding/presentation/pages/security_page.dart`、`lib/settings/presentation/settings_page.dart`、`lib/backup/presentation/pages/backup_settings_page.dart`、`lib/core/widgets/debt_list_widgets.dart`、`lib/holding/presentation/widgets/holding_pie_chart.dart`、`lib/holding/presentation/widgets/perf_curve_chart.dart`、`lib/core/widgets/conic_progress_ring.dart`。Test:Modify 各页现有的测试文件(`debts_page_test.dart`、`receivables_page_test.dart`、`budget_list_page_test.dart`、`goal_list_page_test.dart`、`holdings_page_test.dart`、`security_page_test.dart`、`settings_page_test.dart`、`backup_settings_page_test.dart`)。

每一页都是:页身包 `PageTextSelection`;页身的滚动区里面套一个登记处(整页的 `SingleChildScrollView` 就套在它的内容外面);重复出现的那一项打标记;装饰件排除。

| 页面(文件) | 滚动区里套登记处 | 打标记 | 排除 |
|---|---|---|---|
| 负债 `debts_page.dart` L230 | 整页的滚动区;统计条内部的横向滚动(`debt_list_widgets.dart` L651) | `DebtListCard`(`debt_list_widgets.dart` L1608)包 `CopyRow` | `DebtTypeAvatar` 的首字 |
| 债权 `receivables_page.dart` L217 | 同上 | 同上 | 同上 |
| 预算 `budget_list_page.dart` L191 | 整页的滚动区 | `_BudgetCard` 包 `CopyRow` | — |
| 目标 `goal_list_page.dart` L169 | 整页的滚动区 | `_GoalCard` 包 `CopyRow` | — |
| 持仓 `holdings_page.dart` L264 | 整页的滚动区;统计网格 L618 每一格;横向类型条 L768 每个子项 | `_HoldingCard` 包 `CopyRow` | 类型行里的图标 |
| 证券 `security_page.dart` L155 | 整页的滚动区;横向标签条 L428 每个子项;证券卡网格 L617 每一格 | `_SecurityCard` 包 `CopyRow` | 搜索框 L208 |
| 设置 `settings_page.dart` L151 | 整页的滚动区 | `_NavRow`、`_PreferenceRow` 每一行包 `CopyRow` | 三个下拉(L1184、L1251、L1269) |
| 自动备份 `backup_settings_page.dart` L142 | 整页的滚动区 | `_SwitchRow`、`_IntervalRow` 包 `CopyRow` | — |

- 看得见的按钮、分段、开关上的文字不排除(ADR-15,用户 2026-12-13 选定);卡片上带文字的操作按钮(负债卡的还款之类)照旧可选。
- 图表内部的文字:三个图表部件(`holding_pie_chart.dart`、`perf_curve_chart.dart`、`conic_progress_ring.dart`)的内容包 `SelectionContainer.disabled`——spec 的 FR-18 要「图里的数字选不中」,这三个部件里有真的文字控件。报表页、财务报告页里由容器和普通文字搭成的图表不排除,保持三页现状(FR-1「已有三页照旧」)。这一条是我对 spec「图表内部的文字」范围的裁定,执行时记进台账,收口时报给用户。

**Tests**(每个页面测试文件里加;夹具照该文件):

```dart
// 每一页一条走查用例
testWidgets('页身能拖选并复制(FR-1)')                               // expectPageBodySelectable(t, …):文字取该页测试里已经断言过的一段页身文字

// debts_page_test.dart
testWidgets('滚轮:页面照常滚动,没有产生选区(FR-14)')
testWidgets('触摸拖动:页面照常滚动,没有产生选区(FR-14)')
testWidgets('长按分区标题:选中手指下的那一个字(FR-16)')
testWidgets('「更多」按钮:点了出那张卡原有的菜单(FR-12)')
testWidgets('卡片复制成一行,头像的首字不在里面')
// budget_list_page_test.dart
testWidgets('没有行菜单的页面上拖选后右键:出选区菜单,有「复制」和「全选」(FR-7)')
// holdings_page_test.dart
testWidgets('持仓占比图里的数字选不中;图旁边的卡片能拖选(FR-18)')
// security_page_test.dart
testWidgets('双击「AAPL」:四个字母成为选区(FR-2)')
// settings_page_test.dart
testWidgets('全选不选到下拉里没打开的选项(FR-18)')
```

---

## Task 10 — 按需构建的列表页(十一个单列表页)

- [x] 提交:`feat(client): F82(10/13) 按需构建的列表页接线 — 记账模板、订阅中心、备份、标签、收件箱、冲突面板、持仓表现、目标关联、持仓详情、预算详情、目标详情`

**Files**:Modify `lib/template/presentation/pages/template_page.dart`、`lib/template/presentation/widgets/template_card.dart`、`lib/template/presentation/pages/subscription_center_page.dart`、`lib/backup/presentation/pages/backup_page.dart`、`lib/backup/presentation/widgets/backup_card.dart`、`lib/tag/presentation/pages/tag_page.dart`、`lib/tag/presentation/widgets/tag_card.dart`、`lib/inbox/presentation/pages/inbox_page.dart`、`lib/binding/presentation/pages/conflict_panel_page.dart`、`lib/holding/presentation/pages/performance_page.dart`、`lib/holding/presentation/pages/goal_link_page.dart`、`lib/holding/presentation/pages/holding_detail_page.dart`、`lib/budget/presentation/pages/budget_detail_page.dart`、`lib/goal/presentation/pages/goal_detail_page.dart`。Test:Modify 各页现有的测试文件(订阅中心没有测试文件,新建 `test/template/presentation/pages/subscription_center_page_test.dart`,夹具照 `template_page_test.dart`)。

每一页都是:页身包 `PageTextSelection`;页身的 `ListView` 换成 `TrackedListView`(构造函数同名,参数原样转交);重复出现的那一项包 `CopyRow`;行尾的图标按钮排除。

| 页面(文件) | 换成 `TrackedListView` | 打标记 | 排除 |
|---|---|---|---|
| 记账模板 `template_page.dart` | L220 `.separated` | `TemplateCard` | `_IconAction` 图标按钮 |
| 订阅中心 `subscription_center_page.dart` | L171 | `_subCard` | — |
| 备份 `backup_page.dart` | L303 `.separated` | `BackupCard` | 行尾的还原、删除两个图标按钮 |
| 标签 `tag_page.dart` | L165 `.separated` | `TagCard` | 行尾的编辑、删除图标按钮 |
| 收件箱 `inbox_page.dart` | L208 | `_entryRow` | 行首的圆点 |
| 冲突面板 `conflict_panel_page.dart` | L85 `.builder` | `_ConflictCard`;另传 `SelectAllLabel(unit: '条', loadedCount: () => state.items.length)`——已经取回的条数;页脚显示的「待处理 N 条」是待处理的总数,不是它 | — |
| 持仓表现 `performance_page.dart` | L173 | `_contribRow`、`_annualRow` | — |
| 目标关联 `goal_link_page.dart` | L146 | `_goalCard`、持仓选择行 | 角上的图标块 |
| 持仓详情 `holding_detail_page.dart` | L224 | 交易表的行(桌面的表格行、手机的 `_tradeMobileCard`) | 刷新按钮 |
| 预算详情 `budget_detail_page.dart` | L148 | `_itemRow` | — |
| 目标详情 `goal_detail_page.dart` | L273 | `_LinkedRow` | — |

**Tests**(每个页面测试文件里加一条 `页身能拖选并复制(FR-1)`;夹具照该文件):

```dart
// tag_page_test.dart
testWidgets('按需构建、内容已经全部取回:全选选到 20 个标签,复制后 20 行是标签(FR-10)')
// conflict_panel_page_test.dart
testWidgets('点了才加载的页面:菜单里写「全选已加载的 10 条」(FR-11)')
// backup_page_test.dart
testWidgets('行尾的图标按钮不算文字:整张卡复制的结果里没有私有区字符')
// holding_detail_page_test.dart、budget_detail_page_test.dart
testWidgets('全选之后向下滚动:后面的行也是选中的')
```

---

## Task 11 — 分类管理、账户详情、交易详情、债务详情、债权详情

- [x] 提交:`feat(client): F82(11/13) 分类管理、账户详情、交易详情、债务详情、债权详情接线`

**Files**:Modify `lib/transaction/presentation/pages/category_management_page.dart`、`lib/account/presentation/pages/account_detail_page.dart`、`lib/transaction/presentation/pages/transaction_detail_page.dart`、`lib/debt/presentation/pages/debt_detail_page.dart`、`lib/debt/presentation/pages/receivable_detail_page.dart`、`lib/core/widgets/debt_detail_widgets.dart`。Test:Modify `test/transaction/presentation/pages/category_management_page_test.dart`、`test/account/presentation/pages/account_detail_page_test.dart`、`test/transaction/presentation/pages/transaction_detail_page_test.dart`、`test/debt/presentation/pages/debt_detail_page_test.dart`、`test/debt/presentation/pages/receivable_detail_page_test.dart`;Modify `integration_test/ui_bill_cycle_panel_test.dart`(一处 `find.byType(ListView)`)。

| 页面(文件) | 滚动区 | 打标记 | 排除 |
|---|---|---|---|
| 分类管理 `category_management_page.dart` | 手机宽度的列表 L727 换 `TrackedListView`;桌面宽度的拖拽排序列表 L883 每个列表项外面套登记处,缓存范围随开关(`BuildAllRows`,标记为真时传 `kBuildAllRowsCacheExtent`);右边的编辑面板 L1432 里面套登记处 | `_CatRow`、`_CatCard`;名称与归属两行字的格包 `CopyCell` | 拖拽手柄、「更多」图标按钮、`_EmojiCircle`;编辑面板的名称输入框 L1449、父分类下拉 L1492 |
| 账户详情 `account_detail_page.dart` | 整页的列表 L551 换 `TrackedListView`;三个网格(L763、L1422、L1501)每一格外面套登记处 | 近期交易的每一行(`_recentTxnRow`) | `_TxnTypeIcon`、`_StatIconSquare`;圆环图不动(是画出来的) |
| 交易详情 `transaction_detail_page.dart` | 宽屏的两个滚动区(L682、L710)里面各套登记处,各项不打标记(按视觉行排);手机宽度的列表 L750 换 `TrackedListView` | — | `_QaItem`、`_RecentRow` 的图标块 |
| 债务详情 `debt_detail_page.dart` | 整页的列表 L355 换 `TrackedListView`;网格(`debt_detail_widgets.dart` L372、L593,债务详情页 L768)每一格外面套登记处 | 期表的行(桌面的表格行、手机的 `_scheduleCard`) | 头像与徽章 |
| 债权详情 `receivable_detail_page.dart` | 整页的列表 L308 换 `TrackedListView`;网格同上 | 同上 | 同上 |

- 账户详情的近期交易带上一页、下一页:「全选」只管当前这一页,菜单里照常写「全选」(不传 `SelectAllLabel`)。
- 三个页面测试文件里 `find.byType(ListView)`(账户详情四处、债务详情一处、债权详情一处)换成 `find.bySubtype<ListView>()`。

**Tests**(夹具照各文件;每页先加一条 `页身能拖选并复制(FR-1)`):

```dart
// category_management_page_test.dart
testWidgets('拖动手柄:仍然是排序,页面上没有选区(FR-13)')
testWidgets('全选不选到编辑面板里的输入框和下拉(FR-18)')
testWidgets('全选:列表里已经取回的分类都进选区(FR-10)')
// account_detail_page_test.dart
testWidgets('近期交易上拖选后右键:菜单里写「全选」(FR-11)')
// transaction_detail_page_test.dart
testWidgets('详情页上拖选跨上下两项:「金额(制表符)¥35.00(换行)分类(制表符)餐饮」(FR-1、FR-5)')
testWidgets('备注上三击:整句成为选区(FR-2)')
// debt_detail_page_test.dart
testWidgets('合同链接:点了打开附件(FR-12)')
```

---

## Task 12 — 报表与财务报告换组件;拖选性能、走查清单、深浅色

- [x] 提交:`feat(report): F82(12/13) 报表与财务报告换组件;拖选性能、走查清单、深浅色`

**Files**:Modify `lib/report/presentation/pages/report_page.dart`(L154、L159)、`lib/report/presentation/pages/financial_report_page.dart`(L351、L376)。Test:Modify `test/report/presentation/pages/report_page_test.dart`、`test/report/presentation/pages/financial_report_page_test.dart`、`test/app/widgets/app_shell_test.dart`、`test/transaction/presentation/pages/transaction_form_page_test.dart`;Create `test/core/selection/selection_update_perf_test.dart`、`test/core/selection/page_wiring_sweep_test.dart`、`test/core/selection/selection_theme_visibility_test.dart`。

- 两页把 `CurrentRouteSelectionArea` 换成 `PageTextSelection`;各自的 `SingleChildScrollView` 里面套一个登记处。没有列表项要标记;页面上由容器和普通文字搭成的图表不动。

**Tests**:

```dart
// report_page_test.dart
testWidgets('报表页上下两段:两段之间是一个换行(FR-5)')
// financial_report_page_test.dart
testWidgets('页身能拖选并复制(FR-1)')
// app_shell_test.dart 加
testWidgets('侧栏的账户名上拖选:没有选中任何文字(FR-18)')
// transaction_form_page_test.dart 加
testWidgets('表单里的说明文字上拖选:没有选中任何文字(FR-18)')   // 表单页里没有 PageTextSelection
```

```dart
// selection_update_perf_test.dart —— 真实的交易记录页,300 笔,窗口 1440×15000,300 行都显示着(每行不少于 6 段文字)
testWidgets('NFR-2:拖选时指针每移动一次,选区更新平均不超过 16 毫秒', ...)
// 先空跑一遍热身;鼠标按下后连续移动 60 个位置,只计这 60 次移动的墙钟时间(与取证探针同一个量法);
// expect(averageMicroseconds / 1000, lessThan(16.0));把实测值打印出来,完成消息里抄录

// page_wiring_sweep_test.dart —— 清单,防止漏页(读源码,不起界面;29 页的源文件路径与各自的测试文件路径列在测试里)
test('29 个内容页的源文件都有 PageTextSelection,都不再直接用 CurrentRouteSelectionArea')
test('29 个内容页的测试文件都有走查用例 expectPageBodySelectable')   // 走查用例在各自的页面测试文件里真跑(每一页一条)
test('替换成 TrackedListView 的页面测试里不再有 find.byType(ListView)')

// selection_theme_visibility_test.dart —— 交易记录页,示例数据,分别用应用主题的浅色与深色
testWidgets('浅色主题:选中的文字有清楚的底色,与未选中的一眼能分开(FR-17)')
testWidgets('深色主题:同上(FR-17)')
// 同一段文字,选中与不选中各截一张图(RepaintBoundary.toImage),比较这段文字所在矩形的平均颜色:两张图的平均色差至少 6(每通道取绝对值再平均);
// 两张图存到仓库外的 .tmp_forensics/f82_text_selection/shots/,完成消息里给出链接
```

---

## Task 13 — 质量门与验收核对

- [x] 提交:`test(e2e): F82(13/13) 质量门与验收核对`(只在端到端需要改动时才有提交)

**Files**:Modify `integration_test/text_selection_drag_e2e_test.dart`、`integration_test/ui_txn_row_menu_test.dart`(因本票改动而失真的步骤);Create `integration_test/f82_page_text_selection_e2e_test.dart`。不动生产代码;发现问题回到对应的任务修。

1. 全量 `flutter test`:3886 过 / 1 跳过 / 3 条存量失败,不新增失败。跑完核对没有残留的 `flutter_tester.exe` 孤儿进程(有就按进程树杀,不碰 `yucai_client.exe`)。
2. `flutter analyze`:409 info + 39 warning + 20 error,三级分别不升,三级之和等于尾行的问题总数。
3. `packages/design_kit` 里 `flutter test` 全绿,不少于 21 条。
4. `git diff main -- yucai/server` 为空;`git diff main -- yucai/client/lib/core/localdb/app_database.dart yucai/client/lib/core/localdb/app_database.g.dart` 为空。
5. 改动行覆盖率:带 `--coverage` 跑全量一次,算 `lib/core/selection/` 与本票改过的文件的改动行覆盖率,写进完成消息。
6. NFR-2:抄下任务 12 那条测试打印的平均耗时。全选的耗时(design ADR-8 的缓解措施):在测试库里造一万笔交易,真壳里在交易记录页点「全选已加载的 N 笔」,记下从点击到选区稳定的时间,写进完成消息;不设上限,造不出来就在台账里记明原因、以测试宿主里的数为准。
7. 真壳端到端,逐个文件跑(先确认用户的开发版应用没在运行):`f82_page_text_selection_e2e_test`、`ui_txn_row_menu_test`、`text_selection_drag_e2e_test`、`full_audit_test`、`app_pages_test`、`financial_report_e2e_test`、`ui_list_filter_test`、`ui_list_unify_test`、`ui_tag_page_test`、`ui_copy_tz_test`、`ui_bill_cycle_panel_test`。失败的先在本票改动之前的提交上对照,确认是不是本票带来的。
8. 新的端到端照 NFR-1 的场景走:在交易记录页、分类管理页、交易详情页上各做一遍「拖选 → 右键 → 复制 → 粘贴」,每一步都成功,全程只出现一个菜单。粘贴这一步:交易记录页贴进搜索框;另外两页没有输入框,读系统剪贴板核对内容,再回到交易记录页贴进搜索框核对一次。截图留档。

**逐场景核对**——spec 的 58 个场景各走一遍,完成消息里一行一条(跑了什么、看到什么):

| 需求 | 场景 | 证明它的测试 |
|---|---|---|
| FR-1 | 逐页都能拖选 | 29 页的走查用例(任务 7「已有选区的一页照旧能拖选」、任务 8 到 12 各页的「页身能拖选并复制」)+ 任务 12 的清单测试「29 个内容页的源文件都有 PageTextSelection」「29 个内容页的测试文件都有走查用例」 |
| FR-1 | 列表页上拖选一个格 | 任务 8「列表页上拖选一个格:七个字成为选区」 |
| FR-1 | 详情页上拖选跨上下两项 | 任务 11「详情页上拖选跨上下两项」+ 任务 1「详情页上下两项」 |
| FR-1 | 已有三页照旧 | 任务 7「已有选区的一页照旧能拖选」、任务 12「页身能拖选并复制」(财务报告、报表)+ 真壳 `text_selection_drag_e2e_test` |
| FR-2 | 双击一个英文词 | 任务 6「双击选中一个英文词」+ 任务 9「双击 AAPL」 |
| FR-2 | 三击一段话 | 任务 6「双击选中一个英文词,三击选中一段」+ 任务 11「备注上三击」 |
| FR-3 | 只选了一段 | 任务 3「只选了一段」+ 任务 7「交易行:右键落在选中的文字上」 |
| FR-3 | 焦点在输入框里 | 任务 3「焦点在输入框里」+ 任务 7「搜索框里选字」 |
| FR-4 | 整行复制 | 任务 1、3、7 的「整行复制」 |
| FR-4 | 一行里只选中间几个格 | 任务 1、3、7 的「一行里只选中间几个格」 |
| FR-4 | 贴进表格软件(人工验收) | 人工:由用户把「整行复制」得到的文字贴进 Excel;测试里能验的是文字里的制表符与换行(任务 7) |
| FR-5 | 两行整行复制 | 任务 1、3、7 的「两行整行复制」 |
| FR-5 | 两行各只选到一部分 | 任务 1、3、7 的「两行各只选到一部分」 |
| FR-5 | 详情页上下两项 | 任务 1「详情页上下两项」+ 任务 11「详情页上拖选跨上下两项」 |
| FR-5 | 报表页上下两段 | 任务 12「报表页上下两段」+ 任务 1「报表页上下两段是换行」 |
| FR-6 | 描述格里的账户小字 | 任务 1、3、7 的「描述格里的账户小字」 |
| FR-6 | 图标不算文字 | 任务 1「图标字体的字符和占位字符剔除」+ 任务 3「行里的图标和头像字排除之后」+ 任务 7「图标、头像字、行尾按钮不算文字」 |
| FR-7 | 没有行菜单的页面上有选区 | 任务 5「落在选中的文字上出选区菜单」+ 任务 9「没有行菜单的页面上拖选后右键」 |
| FR-7 | 账户卡 | 任务 8「账户卡:右键落在选中的文字上出选区菜单」 |
| FR-7 | 交易行 | 任务 7「交易行:右键落在选中的文字上」 |
| FR-7 | 跨多行、每行只选一部分 | 任务 5、7 的「跨多行、每行只选一部分」 |
| FR-8 | 交易行上没有选区 | 任务 7「没有选中:行菜单四项」+ 任务 5「行上没有选区」 |
| FR-8 | 账户卡上没有选区 | 任务 8「账户卡上没有选区」 |
| FR-8 | 同一行没被选中的格 | 任务 5、7 的「同一行没被选中的格上右键」 |
| FR-8 | 没有行菜单的页面上没有选区 | 任务 5「没有行菜单的页面上没有选区」 |
| FR-8 | 有选区时点在选区之外 | 任务 5「有选区时点在选区之外」 |
| FR-9 | 快速右键 | 任务 5、7 的「快速右键」+ 真壳 `ui_txn_row_menu_test` |
| FR-9 | 按住右键 | 任务 5「按住右键半秒」+ 任务 7「快速右键、按住右键半秒」 |
| FR-10 | 整页一次构建的页面 | 任务 4「整页一次构建的页面」+ 任务 8「整页一次构建的页面:全选选到 10 张卡」 |
| FR-10 | 往下滚才加载的页面 | 任务 4「往下滚才加载的页面」+ 任务 7「往下滚才加载的页面:全选选到 150 笔」 |
| FR-10 | 全选之后又加载的行 | 任务 4、7 的「全选之后又加载的行」 |
| FR-10 | 按需构建的页面,内容已经全部取回 | 任务 4「按需构建、内容已经全部取回」+ 任务 10「全选选到 20 个标签」+ 任务 11「全选:列表里已经取回的分类都进选区」 |
| FR-11 | 菜单项的文字 | 任务 4「菜单项文字」+ 任务 7「菜单项文字」 |
| FR-11 | 整页一次构建的页面照常 | 任务 4「菜单项文字」+ 任务 8「账户卡,拖选后右键:菜单里写全选」+ 任务 11「近期交易上拖选后右键」 |
| FR-11 | 点了才加载的页面 | 任务 10「点了才加载的页面」 |
| FR-12 | 点行上的文字 | `transactions_page_test.dart` 现有的点行用例 + `context_menu_region_test.dart`「行左键 tap 仍走详情」 |
| FR-12 | 点卡片上的文字 | `accounts_page_test.dart` 现有的点卡片用例 |
| FR-12 | 「更多」按钮 | 任务 9「更多按钮」 |
| FR-12 | 文件链接 | 任务 11「合同链接」 |
| FR-12 | 输入框里右键 | 任务 5「输入框里右键」+ 任务 7「输入框里右键」 |
| FR-13 | 拖动手柄 | 任务 11「拖动手柄」 |
| FR-14 | 滚轮 | 任务 9「滚轮」 |
| FR-14 | 触摸拖动 | 任务 9「触摸拖动」 |
| FR-15 | 命令面板 | 任务 7「拖选了一段文字之后按 Ctrl+K」 |
| FR-16 | 按需构建的页面上长按 | 任务 6「按需构建的页面上长按」+ 任务 7「触摸屏上长按行里的描述」 |
| FR-16 | 一次性构建的页面上长按 | 任务 6「一次性构建的页面上长按」+ 任务 9「长按分区标题」 |
| FR-17 | 浅色主题 | 任务 12「浅色主题」 |
| FR-17 | 深色主题 | 任务 12「深色主题」 |
| FR-18 | 侧栏 | 任务 12「侧栏的账户名上拖选」 |
| FR-18 | 图表里的数字 | 任务 8「饼图里的数字选不中」+ 任务 9「持仓占比图里的数字选不中」 |
| FR-18 | 搜索框 | 任务 7「搜索框里选字」+ 任务 8「搜索框里选字」 |
| FR-18 | 对话框 | 任务 7「删除确认对话框开着时」 |
| FR-18 | 表单页 | 任务 12「表单里的说明文字上拖选」 |
| FR-18 | 下拉里没打开的选项 | 任务 7「下拉里没打开的选项和搜索框的占位提示」+ 任务 9「全选不选到下拉里没打开的选项」+ 任务 11「全选不选到编辑面板里的输入框和下拉」 |
| FR-19 | 长按之后拖动 | 任务 6「长按之后按住不放再拖动」 |
| NFR-1 | 质量门核对 | 本任务第 1 到 4 步 |
| NFR-1 | 真壳里三类页面各走一遍 | 本任务第 8 步(`f82_page_text_selection_e2e_test`) |
| NFR-2 | 一千八百段文字 | 任务 12「NFR-2」 |
