# F83 其他表格的搜索、筛选、排序补齐 — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use sydusx-subagent-driven-development or sydusx-executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

依据:[spec.md](spec.md)(2026-12-25 用户批准)、[design.md](design.md)(2026-12-25 用户批准)、[feature.md](feature.md);裁定见 [code-ledger.md](code-ledger.md)。工作树 `.claude/worktrees/r25-f83`,分支 `feature/r25-f83`,从本地 `main`(13566a47)开;路径相对于 `yucai/client/`,另有注明的除外;行号是改动前的。本计划和另外四份文档在主检出里、都没提交,不在工作树里,别在工作树里重写。

**Goal:** 给账户、持仓、证券、预算、目标五张表各加一个排序控件(放在搜索行右端);预算、目标两页补上搜索框;名称按拼音排;游客模式的证券搜索改成匹配任意位置。

**Architecture:** 排序和搜索都是页面层的事(design ADR-1):五个页面各在自己的 State 里存「当前排序」,构建时对筛选、搜索之后的列表排一次;不选排序时各页走现在的那段代码。新增通用控件 `SortControl`(样子照 `DebtSortControl`)和名称比较工具(拼音包算排序键,带缓存)。数据块、仓库、服务端都不动;只改本地数据源的一个函数。

**Tech Stack:** Flutter 3.44、flutter_test;新依赖 `pinyin` 3.3.0(纯 Dart,无运行时依赖);真壳端到端 integration_test;Pillow 比像素。

**Spec:** [spec.md](spec.md) 的 FR-1 到 FR-6 与 NFR-1;做法与取值见 [design.md](design.md) 的 ADR-1 到 ADR-9。

## Scope check

只涉及客户端的五个页面文件、一个核心控件、一个文本工具、本地数据源的一个函数、一个依赖,加测试和一张端到端金图;服务端零改动、协议不动、没有数据库变化、Services 表不变。十来处改动都挂在同一组排序规则和同一个控件上,按顺序做,不拆成多份计划。

## Global Constraints

每个任务都隐含遵守:

- **五张表的菜单项文字逐字、顺序也是**(design ADR-3;每个字段先降序后升序,持仓的代码、证券的代码先升序后降序):账户 余额降序、余额升序、名称降序、名称升序;持仓 市值降序、市值升序、盈亏降序、盈亏升序、代码升序、代码降序;证券 代码升序、代码降序、名称降序、名称升序;预算 已用比例降序、已用比例升序、预算金额降序、预算金额升序、名称降序、名称升序;目标 截止日升序、截止日降序、进度降序、进度升序、名称降序、名称升序。菜单第一项「默认顺序」。
- **默认顺序一个字不改**:没选排序时各页走现在的代码路径;债务、债权、交易记录三页不动(`git diff --stat main -- lib/` 里没有 `debts_page.dart`、`receivables_page.dart`、`transaction/`、`debt_list_widgets.dart`)。
- **排序细则**(FR-2、FR-3):作用在筛选和搜索之后;值相同的按名称升序,名称也相同按 id 的字符编码;按截止日排时没填截止日的目标排最后,升降都一样,它们之间按名称升序;代码不分大小写(先比都转成小写的,相同再比原样);名称按拼音音序。
- **控件位置与样式**(裁定⑨、ADR-2):搜索行是 `Row[Expanded(搜索框), SizedBox(width: AppSpacing.sm), SortControl]`;`SortControl` 的样子逐项照 `DebtSortControl`(`core/widgets/debt_list_widgets.dart` L556–621)。
- **搜索**(FR-4、ADR-7):预算只搜预算名称,目标搜名称和备注;不分大小写、匹配任意位置;筛选条上的计数不随搜索变;搜索词不为空而没有结果时写「未找到匹配的预算」「未找到匹配的目标」,搜索词为空时仍是今天的空状态文字;占位文字「搜索预算名…」「搜索目标名、备注…」。证券页的即时筛(300 毫秒防抖)不动。
- **不碰真库**:真壳端到端一律带 `--dart-define=YUCAI_DB_FILE=yucai_test.db`,直接跑 `flutter test <文件> -d windows`,不经 `make client-e2e`;同一时间这棵树只跑一个 flutter 命令(任务一个接一个做,不并行);真壳端到端共用测试库,先后跑;主检出的开发版应用可以开着,别去停它,也别动安装版。
- **`--no-pub`**:工作树里的 flutter 命令一律带 `--no-pub`,只有任务 1 加依赖那一次 `flutter pub get --offline` 例外。
- **注释用中文**,密度照周围,带 `F83` 标记。英文结构化日志的规矩不变(本票不加日志)。
- **行尾**:工作树里要改的 Dart 文件和 `pubspec.yaml` 在磁盘上是 CRLF(库里存的是 LF)。先试 Edit;多行锚点匹配不到就用落盘的 Python 脚本按字节改、保留原行尾。别 `sed -i`,别用 heredoc 或内联 python 改文件。新文件用 LF。
- **提交**:只 `git add` 点名的路径,不用 `git add -A` / `git add .`;`linux/`、`macos/`、`windows/` 下显示已修改的 7 个生成文件永远不暂存;不推送。多步 git 写成带 `set -euo pipefail` 的脚本,一次绝对 `cd`。
- **质量门**(任务 0 量基线、任务 9 对照):全量 `flutter test` 不新增失败;`dart analyze` 468 条 = 409 info + 39 warning + 20 error,三级逐消息不升;真壳端到端不多于基线;`check-services.mjs` 报告不变(2 products / 2 services / 14 interfaces);服务端 `go test ./... && go build ./...` 通过。
- 测试数据全部合成;预算的月份用「当月」(页面只显示选中月份的预算),目标日期写死。
- 拼音包带进安装包的体积增量要量(任务 0 量基线,任务 9 量改后),记进 code-ledger.md。

## 页面测试的公共写法

任务 4 到 8 的新测试文件各自带上这三个辅助函数(现有测试文件里的同名辅助函数都是私有的,抄不到):

```dart
/// 每个名字在屏幕上的位置(先上后左)排出阅读顺序;列表和网格都适用。
List<String> visualOrder(WidgetTester t, List<String> names) {
  final at = [for (final n in names) (n, t.getTopLeft(find.text(n)))];
  at.sort((p, q) {
    final row = p.$2.dy.compareTo(q.$2.dy);
    return row != 0 ? row : p.$2.dx.compareTo(q.$2.dx);
  });
  return [for (final e in at) e.$1];
}

/// 打开排序菜单选一项。先把控件滚进视口(页面可能停在下面);菜单开着的项排在按钮面之后,所以取最后一个。
Future<void> pickSort(WidgetTester t, String label) async {
  await t.ensureVisible(find.byKey(const ValueKey('sortControl')));
  await t.pumpAndSettle();
  await t.tap(find.byKey(const ValueKey('sortControl')));
  await t.pumpAndSettle();
  await t.tap(find.text(label).last);
  await t.pumpAndSettle();
}

/// 往页面唯一的搜索框里输入并提交(回车)。
Future<void> search(WidgetTester t, String text) async {
  await t.enterText(find.byType(TextField), text);
  await t.testTextInput.receiveAction(TextInputAction.search);
  await t.pumpAndSettle();
}
```

页面测试的 harness 照各页现有测试文件里的抄(import、替身、夹具构造函数),页面部件多加一个 `Key` 参数——同一个 harness 再 `pumpWidget` 一次 State 会留着,换 key 才是「页面重新建立」。

## Review Focus

规格没有明写、但会先咬人的情形,每条在归属的任务里有测试:

1. 名称里有英文字母 v(`VISA卡`),被当成 ü 换成 u → 键变成 `uisa ka` → 任务 1「只有 ü 才改」。
2. 名称里有词典里收的字之外的生僻字(扩展 G 区),转拼音抛异常 → 选名称排序时整页报错 → 任务 1「词典里没有的字」。
3. 排序选着的时候,换筛选或搜索让列表变空 → 平铺分支去取第一行而崩掉 → 任务 4「排序选着、搜不到」、任务 7「搜索没有结果」。
4. 窄窗口(390 宽)下搜索行放不下搜索框加控件 → 溢出报错 → 任务 4 到 8 各一条「窄窗口」。
5. 持仓翻到第 2 页后换排序,停在第 2 页看到空列表或错位的一页 → 任务 5「换排序回到第 1 页」。

---

## Task 0 — 准备:量基线

**Files:**
- 不改仓库里的文件;输出存进仓库外的 `.tmp_forensics/f83_table_sort/gate/`(下称 `gate/`)。
- Modify(主检出):`code-ledger.md` 的「任务记录」。

- [ ] **Step 1: 核对工作树是干净的**

Run(工作树的 `yucai/client/` 下):`git status --porcelain`
Expected: 只有 7 个生成文件的幻影差异(`linux/flutter/generated_*`、`macos/Flutter/GeneratedPluginRegistrant.swift`、`windows/flutter/generated_*`),没有别的。

- [ ] **Step 2: 量静态检查的基线**

Run:`dart analyze`(整棵树,输出存 `gate/an_baseline.txt`)
Expected: 468 条 = 409 info + 39 warning + 20 error;三级各自数出来的条数加起来等于尾行总数。

- [ ] **Step 3: 量全量测试的基线**

Run:`flutter test --no-pub --reporter expanded`(约 7 到 8 分钟,输出存 `gate/test_baseline.log`)
Expected: 尾行 `+N ~1 −3`,三条失败是 `test/assistant/data/tools/` 里的存量红。

- [ ] **Step 4: 量发布构建的体积基线**(给任务 9 量拼音包的体积增量用)

Run:`flutter build windows --release --no-pub`(后台跑,约十分钟)
Expected: 构建成功。记下 `build/windows/x64/runner/Release/data/app.so` 的字节数和 `Release/` 目录的总字节数,存 `gate/size_baseline.txt`。

- [ ] **Step 5: 台账记下四个数**

code-ledger.md 的「任务记录」写全量测试的 N、静态检查的 468、两个体积数。

## Task 1 — 名称排序键

**Files:**
- Modify:`pubspec.yaml`(L47 `  fl_chart: ^1.2.0` 之后加一行)
- Modify:`pubspec.lock`(`pub get` 自己改)
- Create:`lib/core/text/name_collation.dart`
- Test:`test/core/text/name_collation_test.dart`

**Interfaces:**
- Produces(任务 4 到 8 都用):

```dart
/// 名称的排序键:汉字逐个音节转成不带声调的拼音,英文、数字、符号原样;整个键不分大小写。
String nameSortKey(String name);
/// 按名称升序比:键不同比键,键相同(同音字)按字符编码。
int compareByName(String a, String b);
/// 排序比较的收尾:[primary] 非 0 原样返回;否则按名称升序,名称也相同按 id 的字符编码。
int thenByName(int primary, String nameA, String idA, String nameB, String idB);
/// 不分大小写比代码:先比都转成小写的,相同再比原样。
int compareByCode(String a, String b);
```

- [ ] **Step 1: 加依赖**

`pubspec.yaml` 在 `  fl_chart: ^1.2.0` 之后加一行 `  pinyin: ^3.3.0`。然后 Run:`flutter pub get --offline`
Expected:`Got dependencies`;`pubspec.lock` 里多出 `pinyin:`,版本 `3.3.0`;`git status --porcelain` 只多 `pubspec.yaml`、`pubspec.lock` 两行。

- [ ] **Step 2: 写红的测试**

```dart
void main() {
  test('中文名按音序,键是不带声调的拼音(F83 FR-3)', () {
    expect(nameSortKey('本月预算'), 'ben yue yu suan');
    expect(nameSortKey('ETF沪深300'), 'etf hu shen 300');
    final names = ['伙食费', '房租', '交通费', '学习基金', '娱乐开销', '本月预算'];
    expect([...names]..sort(compareByName),
        ['本月预算', '房租', '伙食费', '交通费', '学习基金', '娱乐开销']);
  });
  test('多音字按词组读(F83 FR-3)', () {
    expect(nameSortKey('重庆银行'), 'chong qing yin hang');
    expect(nameSortKey('还清房贷'), 'huan qing fang dai');
    final names = ['重庆银行', '长城卡', '成长基金', '华夏银行'];
    expect([...names]..sort(compareByName),
        ['长城卡', '成长基金', '重庆银行', '华夏银行']);
  });
  test('中英数混排:数字最前,英文不分大小写,和拼音混着排(F83 FR-3)', () {
    final names = ['余额宝', 'aliPAY', '微信零钱', 'ETF沪深300', '公积金', '2号卡'];
    expect([...names]..sort(compareByName),
        ['2号卡', 'aliPAY', 'ETF沪深300', '公积金', '微信零钱', '余额宝']);
    expect(compareByName('aliPAY', 'Alipay'), greaterThan(0), reason: '键相同按字符编码');
  });
  test('ü 排在 lu 之后、luan 之前(F83 FR-3)', () {
    expect(nameSortKey('旅行基金'), 'lua xing ji jin');
    final names = ['旅行基金', '萝北卡', '鲁菜卡'];
    expect([...names]..sort(compareByName), ['鲁菜卡', '旅行基金', '萝北卡']);
  });
  test('只有 ü 才改:英文字母 v 原样;ü 在别的音节里换成 u', () {
    expect(nameSortKey('VISA卡'), 'visa ka');
    expect(nameSortKey('lv基金'), 'lv ji jin');
    expect(nameSortKey('女王卡'), 'nua wang ka');
    expect(nameSortKey('略微'), 'lue wei');
    expect(nameSortKey('虐待'), 'nue dai');
  });
  test('繁体按简体读音;首尾空白不进键;空串与符号不坏事', () {
    expect(nameSortKey('儲蓄卡'), 'chu xu ka');
    expect(nameSortKey(' 招行 储蓄 '), 'zhao hang chu xu');
    expect(nameSortKey(''), '');
    expect(nameSortKey('---'), '---');
  });
  test('词典里没有的字不抛,按原名称排', () {
    expect(() => nameSortKey('\u{30000}卡'), returnsNormally);
    expect(nameSortKey('\u{30000}卡'), '\u{30000}卡');
  });
  test('排序键缓存:同一个名称只算一次,满 4096 条清空', () {
    expect(nameSortKey('缓存甲'), nameSortKey('缓存甲'));
    final before = nameSortKeyCacheSize;
    for (var i = 0; i < 4096; i++) {
      nameSortKey('键$i');
    }
    // 刚好在 4096 条上清空一次,所以最后还是原来那么多;不清空会是 before + 4096。
    expect(nameSortKeyCacheSize, before);
  });
  test('值相同的按名称升序,名称也相同按 id(F83 FR-2)', () {
    expect(thenByName(3, '乙', '2', '甲', '1'), 3);
    expect(thenByName(-3, '甲', '1', '乙', '2'), -3);
    expect(thenByName(0, '乙', '2', '甲', '1'), greaterThan(0));
    expect(thenByName(0, '甲', '2', '乙', '1'), lessThan(0), reason: '先比名称,名称说了算,轮不到 id');
    expect(thenByName(0, 'ab', '2', 'ab', '1'), greaterThan(0));
  });
  test('代码不分大小写:先比小写,相同再比原样(F83 design ADR-3)', () {
    expect(compareByCode('AAPL', 'aapl'), lessThan(0), reason: '小写相同,再比原样:A 在 a 前');
    expect(compareByCode('510300', '600519'), lessThan(0));
    expect(compareByCode('600519', 'AAPL'), lessThan(0));
    expect(compareByCode('aapl', 'AAPL'), greaterThan(0));
    // 下面两条只有「先比小写」才过:按原样比的话 B < a。
    expect(compareByCode('B', 'a'), greaterThan(0));
    expect(compareByCode('a', 'B'), lessThan(0));
  });
}
```

`nameSortKeyCacheSize` 是实现里给测试看的 `@visibleForTesting int getter`。

- [ ] **Step 3: 跑测试确认是红的**

Run:`flutter test --no-pub test/core/text/name_collation_test.dart`
Expected: 编译不过(`name_collation.dart` 和四个函数都不存在)。

- [ ] **Step 4: 实现 `lib/core/text/name_collation.dart`**

`compareByName`、`thenByName`、`compareByCode` 的正文由上面的注释和测试定。`nameSortKey` 的算法(2026-12-25 用探针小包实测过,`.tmp_forensics/f83_table_sort/pinyin_probe/probe6.dart`):

文件里有三个私有常量:`_sep = '\u0001'`(名称里不会有的分隔符)、`_umlauts = 'üǖǘǚǜ'`(带声调的输出里 ü 的五种写法)、`_cache`(名称到键的表)。`nameSortKey` 先查 `_cache`,查不到算一次——存之前表里已有 4096 条就先清空(design ADR-5);`nameSortKeyCacheSize` 返回表里的条数。算键的 `_collate`:

```dart
String _collate(String name) {
  final List<String> plain;   // 不带声调:ü 写成 v
  final List<String> marked;  // 带声调:ü 写成 ü、ǚ 这些,英文字母原样
  try {
    plain = PinyinHelper.getPinyin(name, separator: _sep).split(_sep);
    marked = PinyinHelper
        .getPinyin(name, separator: _sep, format: PinyinFormat.WITH_TONE_MARK)
        .split(_sep);
  } on PinyinException {
    return name.toLowerCase(); // 词典里没有的字:按原名称排
  }
  final out = <String>[];
  for (var i = 0; i < plain.length; i++) {
    final s = plain[i].trim().toLowerCase();
    if (s.isEmpty) continue; // 词组转换会留下空的音节
    // 只有带声调的输出里写着 ü 的音节才动 v——英文字母 v(VISA)原样。
    if (!_umlauts.runes.any(marked[i].runes.contains)) {
      out.add(s);
    } else {
      out.add(s switch { 'lv' => 'lua', 'nv' => 'nua', _ => s.replaceAll('v', 'u') });
    }
  }
  return out.join(' ');
}
```

两份输出的音节一一对应(同一段切分逻辑)。`lua` 让旅、女这类音排在 lu 之后、luan 之前(空格小于字母)。

- [ ] **Step 5: 跑测试确认是绿的**

Run:同 Step 3。Expected: 10 条全过。

- [ ] **Step 6: 静态检查新文件**

Run:`dart analyze lib/core/text/name_collation.dart test/core/text/name_collation_test.dart`
Expected: No issues found。

- [ ] **Step 7: 提交**

只暂存点名的路径(脚本带 `set -euo pipefail`):

```bash
git add yucai/client/pubspec.yaml yucai/client/pubspec.lock yucai/client/lib/core/text/name_collation.dart yucai/client/test/core/text/name_collation_test.dart
git commit -m "feat(client): F83 任务 1 — 名称按拼音排的排序键,加 pinyin 依赖"
```

## Task 2 — 通用排序控件 `SortControl`

**Files:**
- Create:`lib/core/widgets/sort_control.dart`
- Test:`test/core/widgets/sort_control_test.dart`

**Interfaces:**
- Consumes:无(纯 UI)。
- Produces(任务 4 到 8 都用):

```dart
class SortOption<T> {
  const SortOption({required this.value, required this.label});
  final T value;
  final String label;
}

class SortControl<T> extends StatelessWidget {
  const SortControl({super.key, required this.options, required this.value, required this.onChanged});
  final List<SortOption<T>> options; // 菜单项,不含「默认顺序」;顺序就是菜单顺序
  final T? value;                     // 当前选中的排序;null = 默认顺序
  final ValueChanged<T?> onChanged;   // 选中一项回传它的值;选「默认顺序」回传 null
}
```

- [ ] **Step 1: 写红的测试**

辅助函数 `pickSort` 从「页面测试的公共写法」抄过来。

```dart
/// 受控宿主:记下每次回调拿到的值。
class _Host extends StatefulWidget {
  const _Host({this.debtToo = false, this.label = '甲项'});
  final bool debtToo;
  final String label;
  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  int? value;
  final picked = <int?>[];
  @override
  Widget build(BuildContext context) => MaterialApp(
        home: Scaffold(
          body: Row(children: [
            if (widget.debtToo) ...[
              DebtSortControl(
                key: const ValueKey('debt'),
                sortKey: DebtSortKey.amount,
                sortDir: DebtSortDir.desc,
                onChanged: (_, __) {},
              ),
              const SizedBox(width: 20),
            ],
            SortControl<int>(
              options: [SortOption(value: 1, label: widget.label), const SortOption(value: 2, label: '乙项')],
              value: value,
              onChanged: (v) => setState(() { picked.add(v); value = v; }),
            ),
          ]),
        ),
      );
}

void main() {
  Future<_HostState> pump(WidgetTester t, {_Host host = const _Host()}) async {
    await t.pumpWidget(host);
    await t.pumpAndSettle();
    return t.state<_HostState>(find.byType(_Host));
  }
  TextStyle styleOf(WidgetTester t, String label) => t.widget<Text>(find.text(label).last).style!;

  testWidgets('默认:按钮面写「默认顺序」', (t) async {
    await pump(t);
    expect(find.text('默认顺序'), findsOneWidget);
  });
  testWidgets('菜单:第一项是「默认顺序」,之后按给定顺序;当前项加粗、用强调色', (t) async {
    await pump(t);
    await t.tap(find.byKey(const ValueKey('sortControl')));
    await t.pumpAndSettle();
    expect(t.getTopLeft(find.text('默认顺序').last).dy, lessThan(t.getTopLeft(find.text('甲项').last).dy));
    expect(t.getTopLeft(find.text('甲项').last).dy, lessThan(t.getTopLeft(find.text('乙项').last).dy));
    expect(styleOf(t, '默认顺序').fontWeight, FontWeight.w600);
    expect(styleOf(t, '默认顺序').color, isNot(styleOf(t, '甲项').color));
    expect(styleOf(t, '甲项').fontWeight, FontWeight.w400);
  });
  testWidgets('选一项:回调一次拿到值,按钮面回显;再开菜单高亮跟着走', (t) async {
    final s = await pump(t);
    await pickSort(t, '甲项');
    expect(s.picked, [1]);
    expect(find.text('甲项'), findsOneWidget);
    expect(find.text('默认顺序'), findsNothing);
    await t.tap(find.byKey(const ValueKey('sortControl')));
    await t.pumpAndSettle();
    expect(styleOf(t, '甲项').fontWeight, FontWeight.w600);
    expect(styleOf(t, '默认顺序').fontWeight, FontWeight.w400);
  });
  testWidgets('选回「默认顺序」:回调拿到 null', (t) async {
    final s = await pump(t);
    await pickSort(t, '甲项');
    await pickSort(t, '默认顺序');
    expect(s.picked, [1, null]);
    expect(find.text('默认顺序'), findsOneWidget);
  });
  testWidgets('样子同债务页的排序控件:同样四个字,尺寸相同', (t) async {
    await pump(t, host: const _Host(debtToo: true, label: '余额降序'));
    expect(t.getSize(find.byKey(const ValueKey('sortControl'))),
        t.getSize(find.byKey(const ValueKey('debt'))));
  });
}
```

- [ ] **Step 2: 跑测试确认是红的**

Run:`flutter test --no-pub test/core/widgets/sort_control_test.dart`
Expected: 编译不过(`sort_control.dart` 不存在)。

- [ ] **Step 3: 实现 `lib/core/widgets/sort_control.dart`**

import `flutter/material.dart`、`lucide_icons_flutter`、`core/theme/app_design.dart`、`core/widgets/debt_list_widgets.dart`(为了文档注释里的 `[DebtSortControl]` 引用)。按钮面和菜单项的样式照 `DebtSortControl`(L578–619):`PopupMenuButton`,`tooltip: '排序'`,`position: PopupMenuPosition.under`,`constraints: minWidth 128`;菜单项字号 13,当前项强调色 `w600`,其余正文色 `w400`;按钮面是 `Container(padding: 对称 12/10, decoration: AppRadius.smBorder + border 描边)` 套 `Row[arrowUpDown 14 muted, 6, 文字 13 fg, 4, chevronDown 13 muted]`。

菜单里「取消」和「值是 null 的项」拿回来的都是 null,分不开,所以菜单项一律包一层非空的对象:

```dart
class _Entry<T> {
  const _Entry(this.option); // option 为 null = 默认顺序
  final SortOption<T>? option;
}
```

`PopupMenuButton<_Entry<T>>` 带 `key: const ValueKey('sortControl')`;`initialValue` 传当前项那一个 `_Entry` 对象;`onSelected: (e) => onChanged(e.option?.value)`;`itemBuilder` 依次是默认项和 `options` 各一项,文字是 `e.option?.label ?? '默认顺序'`。按钮面的文字:当前项的 `label`,没选时「默认顺序」。

- [ ] **Step 4: 跑测试确认是绿的**

Run:同 Step 2。Expected: 5 条全过。

- [ ] **Step 5: 静态检查新文件**

Run:`dart analyze lib/core/widgets/sort_control.dart test/core/widgets/sort_control_test.dart`
Expected: No issues found。

- [ ] **Step 6: 提交**

```bash
git add yucai/client/lib/core/widgets/sort_control.dart yucai/client/test/core/widgets/sort_control_test.dart
git commit -m "feat(client): F83 任务 2 — 通用排序控件 SortControl"
```

## Task 3 — 证券本地搜索匹配任意位置

**Files:**
- Modify:`lib/holding/data/holding_local_ds.dart`(L569–578 `searchSecurities`)
- Test:`test/holding/data/holding_local_ds_security_search_test.dart`

**Interfaces:**
- Consumes:无。签名不动:`Future<List<Security>> searchSecurities(String query)`。

- [ ] **Step 1: 写红的测试**

夹具照 `test/holding/data/holding_local_ds_query_test.dart` L28–32 建内存库和数据源,种三条:`600519 / 贵州茅台 / stock`、`510300 / 沪深300ETF / etf`、`AAPL / Apple Inc. / stock`(都 `currency: 'CNY'`),`tearDown` 里 `await database.close()`。

```dart
Future<List<String>> symbolsOf(String q) async =>
    (await holding.searchSecurities(q)).map((s) => s.symbol).toList();

test('搜名称中间的字:茅台 → 600519', () async {
  expect(await symbolsOf('茅台'), ['600519']);
});
test('搜代码的一段:开头 6005、中间 005 → 都是 600519', () async {
  // 005 只出现在代码 600519 里:只把代码那一行改回「匹配开头」,这条就变红。
  expect(await symbolsOf('005'), ['600519']);
  expect(await symbolsOf('6005'), ['600519']);
});
test('不分大小写,名称末尾也命中:etf → 510300;apple → AAPL', () async {
  expect(await symbolsOf('etf'), ['510300']);
  expect(await symbolsOf('apple'), ['AAPL']);
});
test('不命中 → 空列表', () async {
  expect(await symbolsOf('zzz'), isEmpty);
});
```

- [ ] **Step 2: 跑测试确认是红的**

Run:`flutter test --no-pub test/holding/data/holding_local_ds_security_search_test.dart`
Expected:「茅台」「etf」两条失败(现在只匹配开头);`apple` 落在 `Apple Inc.` 的开头、`6005` 落在代码的开头,旧代码本来就命中,所以那两条过。

- [ ] **Step 3: 改 `searchSecurities`**

两个 `startsWith(q)` 换成 `contains(q)`。函数头上的注释补一行(F83 FR-5):游客模式与联网时口径一致,服务端不动。

- [ ] **Step 4: 跑测试确认是绿的**

Run:同 Step 2。Expected: 4 条全过。再跑 `flutter test --no-pub test/holding/data/holding_local_ds_query_test.dart`,照旧全过。

- [ ] **Step 5: 静态检查改到的文件**

Run:`dart analyze lib/holding/data/holding_local_ds.dart test/holding/data/holding_local_ds_security_search_test.dart`
Expected: 新文件零问题;`holding_local_ds.dart` 的问题数与改前相同。

- [ ] **Step 6: 提交**

```bash
git add yucai/client/lib/holding/data/holding_local_ds.dart yucai/client/test/holding/data/holding_local_ds_security_search_test.dart
git commit -m "fix(client): F83 任务 3 — 游客模式的证券搜索匹配任意位置"
```

## Task 4 — 账户页

**Files:**
- Modify:`lib/account/presentation/pages/accounts_page.dart`
- Test:`test/account/presentation/pages/accounts_page_f83_sort_test.dart`
- Modify:`test/account/presentation/pages/accounts_page_test.dart`(L585、L911 两处「全页只有一个 PopupMenuButton」的断言把排序控件排除——页面现在多了一个弹出菜单按钮;执行中补上的连带改动)

**Interfaces:**
- Consumes:任务 1 的 `compareByName`、`thenByName`;任务 2 的 `SortControl`、`SortOption`;现成的 `SearchField`。
- Produces:无(页面自己用)。

- [ ] **Step 1: 写红的测试**

harness、替身、`setUp`/`tearDown`(注册 `DataRefreshNotifier`)、import 照 `accounts_page_test.dart` L54–107 与 L213–281 抄,`AccountsPage` 带 `key` 参数;`_harness(accounts, {key})` 是 `_harnessWithCurrency(accounts, const CurrencyState(), key: key)` 的简写。夹具(七个资产账户,显示值照 spec FR-2):

```dart
Account _acct(String id, String name, AccountCategory cat, int cents, {String currency = 'CNY'}) => Account(
    id: id, name: name, accountType: AccountType.asset, category: cat,
    currencyCode: currency, initialBalanceCents: 0, currentBalanceCents: cents,
    ownership: Ownership.personal, status: AccountStatus.active);
final seven = [
  _acct('a1', '工资卡', AccountCategory.savings, 12800000),
  _acct('a2', '储蓄卡', AccountCategory.savings, 9648000),
  _acct('a3', '基金账户', AccountCategory.investment, 8000000),
  _acct('a4', '股票账户', AccountCategory.investment, 3000000),
  _acct('a5', '证券账户', AccountCategory.investment, 1100000),
  _acct('a6', '应收借款', AccountCategory.otherAsset, 200000),
  _acct('a7', '零花钱', AccountCategory.savings, 50000),
];
const names = ['工资卡', '储蓄卡', '基金账户', '股票账户', '证券账户', '应收借款', '零花钱'];
```

视口 1400×900(dpr 1)。每条用例开头 `pumpWidget(_harness(seven))`、`pumpAndSettle`。

```dart
testWidgets('默认:按类别分组,带组标题和小计;控件面写「默认顺序」(F83 FR-1)', (t) async {
  expect(find.text('默认顺序'), findsOneWidget);
  // 「储蓄」「投资」「其他资产」各出现两次:筛选片一次、组标题一次。
  for (final label in ['储蓄', '投资', '其他资产']) {
    expect(find.text(label), findsNWidgets(2), reason: label);
  }
  expect(find.text('3 个账户'), findsNWidgets(2));
  expect(find.text('1 个账户'), findsOneWidget);
  expect(visualOrder(t, names), ['工资卡', '储蓄卡', '零花钱', '基金账户', '股票账户', '证券账户', '应收借款']);
});
testWidgets('选「余额降序」:平铺,从大到小,没有组标题(F83 FR-1、FR-2)', (t) async {
  await pickSort(t, '余额降序');
  expect(visualOrder(t, names), names);
  expect(find.text('3 个账户'), findsNothing);
  expect(find.text('1 个账户'), findsNothing);
  expect(find.text('储蓄'), findsOneWidget, reason: '只剩筛选片');
});
testWidgets('选「名称升序」:按拼音平铺(F83 FR-1、FR-3)', (t) async {
  await pickSort(t, '名称升序');
  expect(visualOrder(t, names), ['储蓄卡', '工资卡', '股票账户', '基金账户', '零花钱', '应收借款', '证券账户']);
});
testWidgets('余额先换算到首选货币再排(F83 FR-2)', (t) async {
  // 汇率以 EUR 为基准:USD → CNY = 7.2 / 0.72 = 10。美元卡 $20,000 合 ¥200,000,大于储蓄卡 ¥96,480;
  // 不换算的话是 2,000,000 分 < 9,648,000 分,顺序反过来。
  await t.pumpWidget(_harnessWithCurrency([
    _acct('c1', '储蓄卡', AccountCategory.savings, 9648000),
    _acct('u1', '美元卡', AccountCategory.savings, 2000000, currency: 'USD'),
  ], const CurrencyState(rates: {'USD': 0.72, 'CNY': 7.2})));
  await t.pumpAndSettle();
  await pickSort(t, '余额降序');
  expect(visualOrder(t, ['美元卡', '储蓄卡']), ['美元卡', '储蓄卡']);
});
testWidgets('排序和筛选、搜索一起用;排序是页面的状态(F83 FR-2、FR-6)', (t) async {
  await pickSort(t, '余额降序');
  await t.tap(find.text('投资'));
  await t.pumpAndSettle();
  expect(visualOrder(t, ['基金账户', '股票账户', '证券账户']), ['基金账户', '股票账户', '证券账户']);
  await t.tap(find.text('全部'));
  await t.pumpAndSettle();
  await search(t, '卡');
  expect(visualOrder(t, ['工资卡', '储蓄卡']), ['工资卡', '储蓄卡']);
  expect(find.text('零花钱'), findsNothing);
  expect(find.text('余额降序'), findsOneWidget);
  await t.tap(find.byTooltip('清除搜索'));
  await t.pumpAndSettle();
  expect(visualOrder(t, names), names);
});
testWidgets('排序选着、搜不到:仍是「该筛选下暂无账户」', (t) async {
  await pickSort(t, '余额降序');
  await search(t, 'zzz');
  expect(find.text('该筛选下暂无账户'), findsOneWidget);
});
testWidgets('选回「默认顺序」:分组和小计回来(F83 FR-1)', (t) async {
  await pickSort(t, '余额降序');
  await pickSort(t, '默认顺序');
  expect(find.text('1 个账户'), findsOneWidget);
  expect(visualOrder(t, names), ['工资卡', '储蓄卡', '零花钱', '基金账户', '股票账户', '证券账户', '应收借款']);
});
testWidgets('页面重新建立回到默认(F83 FR-6)', (t) async {
  await pickSort(t, '余额降序');
  await t.pumpWidget(_harness(seven, key: const ValueKey('reborn')));
  await t.pumpAndSettle();
  expect(find.text('默认顺序'), findsOneWidget);
  expect(find.text('1 个账户'), findsOneWidget);
});
testWidgets('窄窗口:搜索行放得下', (t) async {
  t.view.physicalSize = const Size(390, 844);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  await t.pumpAndSettle(); // 设完尺寸要出一帧,才按新宽度重排
  expect(t.takeException(), isNull);
  expect(find.byType(SearchField), findsOneWidget);
  expect(find.byKey(const ValueKey('sortControl')), findsOneWidget);
});
```

- [ ] **Step 2: 跑测试确认是红的**

Run:`flutter test --no-pub test/account/presentation/pages/accounts_page_f83_sort_test.dart`
Expected: 编译不过(`sort_control.dart`、`name_collation.dart` 的 import 还没有);补上之后九条全失败(找不到排序控件)。

- [ ] **Step 3: 改页面**

- import 加 `core/text/name_collation.dart`、`core/widgets/sort_control.dart`。
- `AccountDebtInfo` 之后、`_AccountsPageState` 之前(L139)加枚举,标签逐字:

```dart
/// F83:账户页的排序项,声明顺序就是菜单顺序(design ADR-3)。
enum _AccountSort {
  balanceDesc('余额降序'),
  balanceAsc('余额升序'),
  nameDesc('名称降序'),
  nameAsc('名称升序');
  const _AccountSort(this.label);
  final String label;
}
```

- `String _search = '';`(L149)之后加字段 `_AccountSort? _sort;`(注释:选中的排序,null = 默认顺序;页面自己的状态,和搜索、筛选一起留着,FR-6)。
- `_content` 里 `final filtered = …` 之后(L741)加 `final sorted = _sortedOf(filtered, cstate.rates, cstate.preferred);`。
- 搜索框(L787–791)换成搜索行:`Row[Expanded(SearchField,原样), SizedBox(width: AppSpacing.sm), SortControl<_AccountSort>(options: [for (final s in _AccountSort.values) SortOption(value: s, label: s.label)], value: _sort, onChanged: (v) => setState(() => _sort = v))]`。
- 列表那段(L815–848)改成三个分支:`sorted.isEmpty` → 今天的「该筛选下暂无账户」;`_sort != null` → 一个 `_GroupBlock(type: sorted.first.category, accounts: sorted, showHeader: false, …)`;否则照今天的 `for (final entry in groups.entries)`。`_GroupBlock` 的那十来个回调参数抽成一个局部函数 `Widget block(AccountCategory type, List<Account> accounts, {bool showHeader = true})`,两个分支共用。
- `_searchedOf` 之后加三个方法:
  - `List<Account> _sortedOf(List<Account> accounts, Map<String, double> rates, String preferred)`:`_sort == null` 原样返回(分组渲染);否则复制一份排,比较是 `thenByName(_primaryOf(a, b, s, rates, preferred), a.name, a.id, b.name, b.id)`。
  - `int _primaryOf(Account a, Account b, _AccountSort s, Map<String, double> rates, String preferred)`:`balanceDesc`、`balanceAsc` 比 `_balanceOf`;`nameDesc`、`nameAsc` 比 `compareByName(a.name, b.name)`。降序是把升序的结果取负。
  - `int _balanceOf(Account a, Map<String, double> rates, String preferred)`:`_cardValueCents`(带 `_debtInfoFor`、`_derivedValueFor`)经 `toPreferredCents` 换算到首选货币——卡面主数字同一个式子(design ADR-3)。

- 顶层加 `_cardValueCents`,`_GroupBlock` 小计的 fold 里逐账户那一项改成调它(纯提取,行为不变——小计与排序用同一个式子):

```dart
/// 卡面主数字口径的余额(分,账户原货币):负债类挂了债的走派生估值或债务聚合,其余走 [_displayValueCents]。
int _cardValueCents(Account a, {required AccountDebtInfo? Function(Account) debtInfoFor, int? Function(Account)? derivedValueFor}) =>
    a.accountType == AccountType.liability
        ? (derivedValueFor?.call(a) ?? debtInfoFor(a)?.remainingCents ?? a.currentBalanceCents)
        : _displayValueCents(a, derivedValueFor: derivedValueFor);
```

- `_GroupBlock`(L1516)加 `this.showHeader = true` 和字段 `final bool showHeader;`,组标题那个 `Padding`(L1594–1652)包在 `if (showHeader)` 里;网格不动。
- `accounts_page_test.dart` L585、L911 两处的 `find.byWidgetPredicate((w) => w is PopupMenuButton)` 改成同时排除排序控件(`w.key != const ValueKey('sortControl')`),各加一行 F83 注释。那两条断言原先数的是「全页唯一的弹出菜单按钮」;排序控件是第二个。那个文件别处不动。

- [ ] **Step 4: 跑测试确认是绿的**

Run:`flutter test --no-pub test/account/presentation/pages`
Expected: 新文件 9 条全过;`accounts_page_test.dart` 的两处断言排除排序控件之后照旧全过;同目录其余文件(含 F82 的三条全选复制用例)不动、照旧全过。

- [ ] **Step 5: 静态检查改到的文件**

Run:`dart analyze lib/account/presentation/pages/accounts_page.dart test/account/presentation/pages/accounts_page_f83_sort_test.dart`
Expected: 新文件零问题;`accounts_page.dart` 的问题数与改前相同。

- [ ] **Step 6: 提交**

```bash
git add yucai/client/lib/account/presentation/pages/accounts_page.dart yucai/client/test/account/presentation/pages/accounts_page_f83_sort_test.dart yucai/client/test/account/presentation/pages/accounts_page_test.dart
git commit -m "feat(client): F83 任务 4 — 账户页排序控件与平铺"
```

## Task 5 — 持仓页

**Files:**
- Modify:`lib/holding/presentation/pages/holdings_page.dart`
- Test:`test/holding/presentation/pages/holdings_page_test.dart` 同目录新文件 `holdings_page_f83_sort_test.dart`

**Interfaces:**
- Consumes:任务 1 的 `compareByName`、`compareByCode`、`thenByName`;任务 2 的 `SortControl`、`SortOption`。

- [ ] **Step 1: 写红的测试**

import、`_routed`、`_MockRepo`、`_FakeCurrencyBloc`、`_holding`、`_harness` 照 `holdings_page_test.dart` L10–97 抄,`HoldingsPage` 带 `key` 参数。视口 1400×900。

```dart
final three = [
  _holding(id: 'h1', symbol: '600519', name: '贵州茅台', type: SecurityType.stock,
      quantity: 100, avgCostCents: 1350000, marketValueCents: 1500000, unrealizedPnlCents: 150000),
  _holding(id: 'h2', symbol: 'AAPL', name: '苹果', type: SecurityType.stock,
      quantity: 10, avgCostCents: 100000, marketValueCents: 1200000, unrealizedPnlCents: 200000),
  _holding(id: 'h3', symbol: '510300', name: '沪深300ETF', type: SecurityType.etf,
      quantity: 1000, avgCostCents: 84, marketValueCents: 800000, unrealizedPnlCents: -40000),
];
const byMv = ['600519', 'AAPL', '510300'];

/// 25 只,代码 S01..S25、市值递增:默认(市值降序)第 2 页是 S05..S01。
List<Holding> many() => [
      for (var i = 1; i <= 25; i++)
        _holding(id: 'h$i', symbol: 'S${i.toString().padLeft(2, '0')}', name: '证券$i',
            type: SecurityType.stock, quantity: 1, avgCostCents: 100,
            marketValueCents: i * 1000, unrealizedPnlCents: 0),
    ];

testWidgets('默认:市值从大到小;说明行「3 笔 · 按市值」;控件面「默认顺序」', (t) async {
  await t.pumpWidget(_harness(three));
  await t.pumpAndSettle();
  expect(visualOrder(t, byMv), byMv);
  expect(find.text('3 笔 · 按市值'), findsOneWidget);
  expect(find.text('默认顺序'), findsOneWidget);
});
testWidgets('盈亏降序;代码升序;说明行跟着排序变(F83 FR-2)', (t) async {
  await t.pumpWidget(_harness(three));
  await t.pumpAndSettle();
  await pickSort(t, '盈亏降序');
  expect(visualOrder(t, byMv), ['AAPL', '600519', '510300']);
  expect(find.text('3 笔 · 盈亏降序'), findsOneWidget);
  expect(find.text('3 笔 · 按市值'), findsNothing);
  await pickSort(t, '代码升序');
  expect(visualOrder(t, byMv), ['510300', '600519', 'AAPL']);
  expect(find.text('3 笔 · 代码升序'), findsOneWidget);
});
testWidgets('换排序回到第 1 页;翻页接着排(F83 FR-2)', (t) async {
  await t.pumpWidget(_harness(many()));
  await t.pumpAndSettle();
  await t.ensureVisible(find.byTooltip('下一页'));
  await t.pumpAndSettle();
  await t.tap(find.byTooltip('下一页'));
  await t.pumpAndSettle();
  expect(find.text('第 2 页'), findsOneWidget);
  await pickSort(t, '代码升序');
  expect(find.text('第 2 页'), findsNothing);
  expect(find.text('25 笔 · 代码升序'), findsOneWidget);
  for (var i = 1; i <= 20; i++) {
    expect(find.text('S${i.toString().padLeft(2, '0')}'), findsOneWidget);
  }
  expect(find.text('S21'), findsNothing);
  await t.ensureVisible(find.byTooltip('下一页'));
  await t.pumpAndSettle();
  await t.tap(find.byTooltip('下一页'));
  await t.pumpAndSettle();
  expect(visualOrder(t, ['S21', 'S23', 'S25']), ['S21', 'S23', 'S25']);
  expect(find.text('S20'), findsNothing);
});
testWidgets('排序和搜索一起用,搜索词清掉后仍是这个排序(F83 FR-2、FR-6)', (t) async {
  await t.pumpWidget(_harness(three));
  await t.pumpAndSettle();
  await pickSort(t, '代码升序');
  await search(t, 'etf');
  expect(find.text('510300'), findsOneWidget);
  expect(find.text('600519'), findsNothing);
  await t.tap(find.byTooltip('清除搜索'));
  await t.pumpAndSettle();
  expect(visualOrder(t, byMv), ['510300', '600519', 'AAPL']);
  expect(find.text('代码升序'), findsOneWidget);
});
testWidgets('页面重新建立回到默认(F83 FR-6)', (t) async {
  await t.pumpWidget(_harness(three));
  await t.pumpAndSettle();
  await pickSort(t, '盈亏降序');
  await t.pumpWidget(_harness(three, key: const ValueKey('reborn')));
  await t.pumpAndSettle();
  expect(find.text('3 笔 · 按市值'), findsOneWidget);
  expect(visualOrder(t, byMv), byMv);
});
testWidgets('窄窗口:搜索行放得下', (t) async {
  t.view.physicalSize = const Size(390, 844);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  await t.pumpWidget(_harness(three));
  await t.pumpAndSettle();
  // 上面的统计四格在 390 宽下本来就竖向溢出几像素(改之前就有的版面问题,与本票无关,已登记候选 backlog):
  // 照 F82 窄窗口用例的办法把溢出异常取走,再查搜索行自己——清除钮出来、菜单开过之后都不报错。
  while (t.takeException() != null) {}
  await search(t, 'etf');
  await pickSort(t, '代码升序');
  expect(t.takeException(), isNull);
  expect(find.byType(SearchField), findsOneWidget);
  expect(find.byKey(const ValueKey('sortControl')), findsOneWidget);
});
```

- [ ] **Step 2: 跑测试确认是红的**

Run:`flutter test --no-pub test/holding/presentation/pages/holdings_page_f83_sort_test.dart`
Expected: 编译不过(`sort_control.dart`、`name_collation.dart` 的 import 还没有);补上之后六条全失败(找不到排序控件)。

- [ ] **Step 3: 改页面**

- import 加 `core/text/name_collation.dart`、`core/widgets/sort_control.dart`。
- `_HoldingsPageState` 之前(L53)加枚举 `_HoldingSort { mvDesc('市值降序'), mvAsc('市值升序'), pnlDesc('盈亏降序'), pnlAsc('盈亏升序'), codeAsc('代码升序'), codeDesc('代码降序') }`(写法同任务 4 的 `_AccountSort`)。
- `String _search = '';`(L61)之后加 `_HoldingSort? _sort;`。
- `_content` 里 L259–263 那段 `final sorted = [...searched]..sort(…)` 换成 `final sorted = _sortedOf(searched, toPreferred);`;`_sortedOf` 在没选排序时走原来那个比较器(`bv - av`),一个字不改。
- 搜索框(L311–318)换成搜索行(`Row[Expanded(SearchField,原样), SizedBox(width: AppSpacing.sm), SortControl<_HoldingSort>(…)]`),`onChanged: (v) => setState(() { _sort = v; _resetPaging(); })`。
- `_SectionHead(count: searched.length)`(L333)加 `sortLabel: _sort?.label`;`_SectionHead`(L843)加 `final String? sortLabel;`,文字改成 `'$count 笔 · ${sortLabel ?? '按市值'}'`。
- `_searchedOf` 之后加两个方法:
  - `List<Holding> _sortedOf(List<Holding> source, int Function(int, String) toPreferred)`:`_sort == null` 时复制一份、用 L259–263 原来那个比较器(`bv - av`),一个字不改;否则 `thenByName(_primaryOf(a, b, s, toPreferred), a.securityName, a.id, b.securityName, b.id)`。
  - `int _primaryOf(Holding a, Holding b, _HoldingSort s, int Function(int, String) toPreferred)`:`mvDesc`、`mvAsc` 比 `toPreferred(市值, 币种)`,`pnlDesc`、`pnlAsc` 比 `toPreferred(盈亏, 币种)`(币种缺省 `'CNY'`),`codeAsc`、`codeDesc` 比 `compareByCode(securitySymbol)`。降序是把升序的结果取负。

- [ ] **Step 4: 跑测试确认是绿的**

Run:`flutter test --no-pub test/holding/presentation/pages/holdings_page_f83_sort_test.dart test/holding/presentation/pages/holdings_page_test.dart test/core/selection/page_wiring_sweep_test.dart`
Expected: 新文件 6 条全过;另两个文件照旧全过。

- [ ] **Step 5: 静态检查改到的文件**

Run:`dart analyze lib/holding/presentation/pages/holdings_page.dart test/holding/presentation/pages/holdings_page_f83_sort_test.dart`
Expected: 新文件零问题;`holdings_page.dart` 的问题数与改前相同。

- [ ] **Step 6: 提交**

```bash
git add yucai/client/lib/holding/presentation/pages/holdings_page.dart yucai/client/test/holding/presentation/pages/holdings_page_f83_sort_test.dart
git commit -m "feat(client): F83 任务 5 — 持仓页排序控件,换排序回第 1 页"
```

## Task 6 — 证券页

**Files:**
- Modify:`lib/holding/presentation/pages/security_page.dart`
- Test:`test/holding/presentation/pages/security_page_f83_sort_test.dart`

**Interfaces:**
- Consumes:任务 1 的 `compareByName`、`compareByCode`、`thenByName`;任务 2 的 `SortControl`、`SortOption`。

- [ ] **Step 1: 写红的测试**

import、`_routed`、`_MockRepo`、`_sec`、`_stubRepo`、`_harness`、`setViewport`、`pumpToastFrames` 照 `security_page_test.dart` L14–134 抄,`SecurityPage` 带 `key` 参数;辅助函数 `search300(t, text)` = `enterText(find.byKey(const ValueKey('searchField')), text)` + `pump(350ms)` + `pumpAndSettle`。视口 900×1600(dpr 1),证券卡排成两列的网格。

```dart
final three = [
  _sec(id: 's1', symbol: '600519', name: '贵州茅台'),
  _sec(id: 's2', symbol: '510300', name: '沪深300ETF'),
  _sec(id: 's3', symbol: 'AAPL', name: '苹果'),
];
const byCreation = ['600519', '510300', 'AAPL'];

testWidgets('默认:按建立的先后;说明行「证券列表 共 3 个」;控件面「默认顺序」', (t) async {
  await setViewport(t);
  _stubRepo(repo, securities: three, searchResult: three);
  await t.pumpWidget(_harness(repo: repo));
  await t.pumpAndSettle();
  expect(visualOrder(t, byCreation), byCreation);
  expect(find.text('共 3 个'), findsOneWidget);
  expect(find.text('默认顺序'), findsOneWidget);
});
testWidgets('名称降序;代码升序(F83 FR-2)', (t) async {
  await setViewport(t);
  _stubRepo(repo, securities: three, searchResult: three);
  await t.pumpWidget(_harness(repo: repo));
  await t.pumpAndSettle();
  await pickSort(t, '名称降序');
  expect(visualOrder(t, byCreation), ['AAPL', '510300', '600519']);
  await pickSort(t, '代码升序');
  expect(visualOrder(t, byCreation), ['510300', '600519', 'AAPL']);
});
testWidgets('代码不分大小写(F83 design ADR-3)', (t) async {
  await setViewport(t);
  final mixed = [
    _sec(id: 'x1', symbol: 'sh600000', name: '浦发银行'),
    _sec(id: 'x2', symbol: 'SH600519', name: '贵州茅台'),
    _sec(id: 'x3', symbol: 'SZ000001', name: '平安银行'),
  ];
  _stubRepo(repo, securities: mixed, searchResult: mixed);
  await t.pumpWidget(_harness(repo: repo));
  await t.pumpAndSettle();
  await pickSort(t, '代码升序');
  // 不分大小写:sh600000 < sh600519 < sz000001。区分大小写的话大写的 SH600519 排到最前。
  expect(visualOrder(t, ['sh600000', 'SH600519', 'SZ000001']), ['sh600000', 'SH600519', 'SZ000001']);
});
testWidgets('排序作用在搜索结果上;搜索词清掉后仍是这个排序(F83 FR-5、FR-6)', (t) async {
  await setViewport(t);
  _stubRepo(repo, securities: three, searchResult: [three[2], three[1]]);
  await t.pumpWidget(_harness(repo: repo));
  await t.pumpAndSettle();
  await pickSort(t, '代码升序');
  await search300(t, '沪深');
  expect(visualOrder(t, ['AAPL', '510300']), ['510300', 'AAPL']);
  await search300(t, '');
  expect(visualOrder(t, byCreation), ['510300', '600519', 'AAPL']);
});
testWidgets('页面重新建立回到默认(F83 FR-6)', (t) async {
  await setViewport(t);
  _stubRepo(repo, securities: three, searchResult: three);
  await t.pumpWidget(_harness(repo: repo));
  await t.pumpAndSettle();
  await pickSort(t, '名称降序');
  await t.pumpWidget(_harness(repo: repo, key: const ValueKey('reborn')));
  await t.pumpAndSettle();
  expect(find.text('默认顺序'), findsOneWidget);
  expect(visualOrder(t, byCreation), byCreation);
});
testWidgets('窄窗口:搜索行放得下', (t) async {
  t.view.physicalSize = const Size(390, 1600);
  addTearDown(t.view.resetPhysicalSize);
  _stubRepo(repo, securities: three, searchResult: three);
  await t.pumpWidget(_harness(repo: repo));
  await t.pumpAndSettle();
  expect(t.takeException(), isNull);
  expect(find.byKey(const ValueKey('searchField')), findsOneWidget);
  expect(find.byKey(const ValueKey('sortControl')), findsOneWidget);
});
```

- [ ] **Step 2: 跑测试确认是红的**

Run:`flutter test --no-pub test/holding/presentation/pages/security_page_f83_sort_test.dart`
Expected: 编译不过(import 还没有);补上之后六条全失败(找不到排序控件)。

- [ ] **Step 3: 改页面**

- import 加 `core/text/name_collation.dart`、`core/widgets/sort_control.dart`。
- `_SecurityPageState` 之前(L54)加枚举 `_SecuritySort { codeAsc('代码升序'), codeDesc('代码降序'), nameDesc('名称降序'), nameAsc('名称升序') }`。
- `SecurityType? _typeFilter;`(L59)之后加 `_SecuritySort? _sort;`。
- `_content` 里 `filtered` 之后(L161)加 `final sorted = _sortedOf(filtered);`,列表换成 `_SecurityList(securities: sorted, submitting: …)`。
- `_searchField(),`(L179)换成搜索行:`Row(children: [Expanded(child: _searchField()), const SizedBox(width: AppSpacing.sm), SortControl<_SecuritySort>(…)])`。输入框上的 `ValueKey('searchField')` 不动。
- `_securitiesOf` 之后加 `_sortedOf(List<Security> source)`(`_sort == null` 原样返回)和 `_primaryOf(Security a, Security b, _SecuritySort s)`:`codeAsc` → `compareByCode(a.symbol, b.symbol)`,`codeDesc` 取负,`nameDesc` → `-compareByName(a.name, b.name)`,`nameAsc` → `compareByName(a.name, b.name)`;`thenByName(…, a.name, a.id, b.name, b.id)`。

- [ ] **Step 4: 跑测试确认是绿的**

Run:`flutter test --no-pub test/holding/presentation/pages/security_page_f83_sort_test.dart test/holding/presentation/pages/security_page_test.dart test/core/selection/page_wiring_sweep_test.dart`
Expected: 新文件 6 条全过;另两个文件照旧全过。

- [ ] **Step 5: 静态检查改到的文件**

Run:`dart analyze lib/holding/presentation/pages/security_page.dart test/holding/presentation/pages/security_page_f83_sort_test.dart`
Expected: 新文件零问题;`security_page.dart` 的问题数与改前相同。

- [ ] **Step 6: 提交**

```bash
git add yucai/client/lib/holding/presentation/pages/security_page.dart yucai/client/test/holding/presentation/pages/security_page_f83_sort_test.dart
git commit -m "feat(client): F83 任务 6 — 证券页排序控件"
```

## Task 7 — 预算页

**Files:**
- Modify:`lib/budget/presentation/pages/budget_list_page.dart`
- Test:`test/budget/presentation/pages/budget_list_page_f83_search_sort_test.dart`

**Interfaces:**
- Consumes:任务 1 的 `compareByName`、`thenByName`;任务 2 的 `SortControl`、`SortOption`;现成的 `SearchField`。

- [ ] **Step 1: 写红的测试**

import、`_MockRepo`、`_budget`、`_currentMonth`、`_harness` 照 `budget_list_page_test.dart` L15–74 抄,`BudgetListPage` 带 `key` 参数。视口 1400×900。夹具(本月六张,照 spec FR-1):

```dart
final month = _currentMonth();
final six = [
  _budget(id: 'b1', name: '伙食费', month: month, totalAmountCents: 300000, totalActualCents: 360000, usagePct: 120.0),
  _budget(id: 'b2', name: '学习基金', month: month, totalAmountCents: 80000, totalActualCents: 90000, usagePct: 113.0),
  _budget(id: 'b3', name: '房租', month: month, totalAmountCents: 450000, totalActualCents: 450000, usagePct: 100.0),
  _budget(id: 'b4', name: '交通费', month: month, totalAmountCents: 50000, totalActualCents: 32000, usagePct: 64.0),
  _budget(id: 'b5', name: '娱乐开销', month: month, totalAmountCents: 60000, totalActualCents: 15000, usagePct: 25.0),
  _budget(id: 'b6', name: '本月预算', month: month, totalAmountCents: 300000, totalActualCents: 5000, usagePct: 2.0),
];
const byName = ['本月预算', '房租', '伙食费', '交通费', '学习基金', '娱乐开销'];
```

```dart
testWidgets('默认:先「超支」组后「正常」组,带组标题;搜索框和控件在(F83 FR-1、FR-4)', (t) async {
  expect(find.text('搜索预算名…'), findsOneWidget);
  expect(find.text('默认顺序'), findsOneWidget);
  expect(find.text('超支'), findsNWidgets(2)); // 筛选片 + 组标题
  expect(find.text('正常'), findsNWidgets(2));
  expect(visualOrder(t, sixNames), ['伙食费', '学习基金', '房租', '交通费', '娱乐开销', '本月预算']);
});
testWidgets('名称升序:平铺,卡片自带的标记都在(F83 FR-1、FR-3)', (t) async {
  await pickSort(t, '名称升序');
  expect(visualOrder(t, sixNames), byName);
  expect(find.text('超支'), findsOneWidget);
  expect(find.text('正常'), findsOneWidget);
  expect(find.text('120%'), findsWidgets);
  expect(find.text('113%'), findsWidgets);
  expect(find.text('超支 ¥600.00'), findsWidgets);
  expect(find.text('超支 ¥100.00'), findsWidgets);
});
testWidgets('已用比例升序;预算金额降序,值相同的按名称(F83 FR-2)', (t) async {
  await pickSort(t, '已用比例升序');
  expect(visualOrder(t, sixNames), ['本月预算', '娱乐开销', '交通费', '房租', '学习基金', '伙食费']);
  await pickSort(t, '预算金额降序');
  expect(visualOrder(t, sixNames), ['房租', '本月预算', '伙食费', '学习基金', '娱乐开销', '交通费']);
});
testWidgets('搜名称,清除恢复;和状态筛选、排序一起用(F83 FR-4)', (t) async {
  await pickSort(t, '名称升序');
  await search(t, '费');
  expect(visualOrder(t, ['伙食费', '交通费']), ['伙食费', '交通费']);
  expect(find.text('房租'), findsNothing);
  await t.tap(find.byTooltip('清除搜索'));
  await t.pumpAndSettle();
  expect(visualOrder(t, sixNames), byName);
  await t.tap(find.text('正常'));
  await t.pumpAndSettle();
  // 排序还选着「名称升序」(FR-6),平铺按拼音:ben < fang < jiao < yu。
  expect(visualOrder(t, ['本月预算', '交通费', '房租', '娱乐开销']), ['本月预算', '房租', '交通费', '娱乐开销']);
});
testWidgets('搜索没有结果:「未找到匹配的预算」,搜索框和筛选条还在;筛选条计数不变', (t) async {
  await search(t, 'zzz');
  expect(find.text('未找到匹配的预算'), findsOneWidget);
  expect(find.text('该状态本月无预算'), findsNothing);
  expect(find.text('搜索预算名…'), findsOneWidget);
  expect(find.text('6'), findsOneWidget, reason: '「全部」片的计数是单独一个 Text,仍按本月全部算');
  await t.tap(find.byTooltip('清除搜索'));
  await t.pumpAndSettle();
  expect(find.text('未找到匹配的预算'), findsNothing);
  expect(visualOrder(t, sixNames), ['伙食费', '学习基金', '房租', '交通费', '娱乐开销', '本月预算']);
});
testWidgets('空状态的两句话随搜索词切换;排序选着、筛选后为空不崩', (t) async {
  // 只有正常预算的月份:选「超支」一片都没有。
  await t.pumpWidget(_harness([six[2], six[3], six[4], six[5]]));
  await t.pumpAndSettle();
  await pickSort(t, '名称升序');
  await t.tap(find.text('超支'));
  await t.pumpAndSettle();
  expect(find.text('该状态本月无预算'), findsOneWidget);
  expect(find.text('未找到匹配的预算'), findsNothing);
  await search(t, 'zzz');
  expect(find.text('未找到匹配的预算'), findsOneWidget);
  await t.tap(find.byTooltip('清除搜索'));
  await t.pumpAndSettle();
  expect(find.text('该状态本月无预算'), findsOneWidget);
});
testWidgets('页面重新建立回到默认(F83 FR-6)', (t) async {
  await pickSort(t, '名称升序');
  await t.pumpWidget(_harness(six, key: const ValueKey('reborn')));
  await t.pumpAndSettle();
  expect(find.text('默认顺序'), findsOneWidget);
  expect(find.text('超支'), findsNWidgets(2));
});
testWidgets('窄窗口:搜索行放得下', (t) async {
  t.view.physicalSize = const Size(390, 844);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  await t.pumpAndSettle(); // 设完尺寸要出一帧,才按新宽度重排
  expect(t.takeException(), isNull);
  expect(find.byType(SearchField), findsOneWidget);
  expect(find.byKey(const ValueKey('sortControl')), findsOneWidget);
});
```

`sixNames` 是六张卡名字的列表(同 `six` 的顺序)。每条用例开头 `pumpWidget(_harness(six))`、`pumpAndSettle`,「空状态的两句话」那条用自己的夹具。

- [ ] **Step 2: 跑测试确认是红的**

Run:`flutter test --no-pub test/budget/presentation/pages/budget_list_page_f83_search_sort_test.dart`
Expected: 编译不过(`sort_control.dart`、`name_collation.dart`、`search_field.dart` 的 import 还没有);补上之后八条全失败(找不到搜索框和排序控件)。

- [ ] **Step 3: 改页面**

- import 加 `core/text/name_collation.dart`、`core/widgets/search_field.dart`、`core/widgets/sort_control.dart`。
- `_StatusFilter` 之后(L53)加枚举 `_BudgetSort { usageDesc('已用比例降序'), usageAsc('已用比例升序'), amountDesc('预算金额降序'), amountAsc('预算金额升序'), nameDesc('名称降序'), nameAsc('名称升序') }`。
- `_StatusFilter _statusFilter = _StatusFilter.all;`(L58)之后加 `String _search = '';` 和 `_BudgetSort? _sort;`。
- `_content`(L196–217)改成:先算 `final searched = _searchedOf(_applyStatusFilter(monthBudgets)); final sorted = _sortedOf(searched);`,滚动区的 `Column` 是 `[_searchRow(), SizedBox(height: AppSpacing.sm), _statusFilterRow(monthBudgets), SizedBox(height: AppSpacing.sm), 列表]`;列表是三个分支:`sorted.isEmpty` → `_noMatch()`;`_sort != null` → `_flat(sorted)`;否则 `_groups(sorted)`。筛选条的计数仍传 `monthBudgets`(design ADR-7)。
- `_groups` 里开头那段空分支(L248–257)删掉(空的情况在 `_content` 里已经接走)。
- 新方法:
  - `Widget _searchRow()`:`Row[Expanded(SearchField(value: _search, onCommit: setState 写 _search, hintText: '搜索预算名…')), SizedBox(width: AppSpacing.sm), SortControl<_BudgetSort>(options 同任务 4 的写法, value: _sort, onChanged: setState 写 _sort)]`。
  - `List<BudgetView> _searchedOf(List<BudgetView> source)`:照账户页 `_searchedOf`(L868–872)的写法,匹配 `b.name`。
  - `List<BudgetView> _sortedOf(List<BudgetView> source)`、`int _primaryOf(BudgetView a, BudgetView b, _BudgetSort s)`:`_sort == null` 原样返回;`usageDesc`、`usageAsc` 比 `usagePct`,`amountDesc`、`amountAsc` 比 `totalAmountCents`,`nameDesc`、`nameAsc` 比 `compareByName(a.name, b.name)`;收尾 `thenByName(…, a.name, a.id, b.name, b.id)`。
  - `Widget _flat(List<BudgetView> budgets)`:拉伸的 `Column`,依次 `_BudgetCard`,卡间 `SizedBox(height: AppSpacing.sm)`(design ADR-4)。
  - `Widget _noMatch()`:`Padding(vertical: AppSpacing.xl)` 居中一行 13 号次要色的字,`_search.trim()` 为空写「该状态本月无预算」,否则「未找到匹配的预算」(design ADR-7)。

- [ ] **Step 4: 跑测试确认是绿的**

Run:`flutter test --no-pub test/budget/presentation/pages`
Expected: 新文件 8 条全过;`budget_list_page_test.dart` 照旧全过。

- [ ] **Step 5: 静态检查改到的文件**

Run:`dart analyze lib/budget/presentation/pages/budget_list_page.dart test/budget/presentation/pages/budget_list_page_f83_search_sort_test.dart`
Expected: 新文件零问题;`budget_list_page.dart` 的问题数与改前相同。

- [ ] **Step 6: 提交**

```bash
git add yucai/client/lib/budget/presentation/pages/budget_list_page.dart yucai/client/test/budget/presentation/pages/budget_list_page_f83_search_sort_test.dart
git commit -m "feat(client): F83 任务 7 — 预算页搜索框与排序控件"
```

## Task 8 — 目标页

**Files:**
- Modify:`lib/goal/presentation/pages/goal_list_page.dart`
- Test:`test/goal/presentation/pages/goal_list_page_f83_search_sort_test.dart`

**Interfaces:**
- Consumes:同任务 7。

- [ ] **Step 1: 写红的测试**

import、`_MockRepo`、`_goal`、`_harness` 照 `goal_list_page_test.dart` L15–76 抄,`GoalListPage` 带 `key` 参数。视口 1400×900。夹具(七张,照 spec FR-1、FR-2、FR-4):

```dart
final seven = [
  _goal(id: 'g1', name: '旅行基金', type: GoalType.savings, targetAmountCents: 1000000, deadline: DateTime(2027, 1, 15)),
  _goal(id: 'g2', name: '换车', type: GoalType.savings, targetAmountCents: 2000000, deadline: DateTime(2027, 3, 15), notes: '五年内换新能源'),
  _goal(id: 'g3', name: '还清房贷', type: GoalType.debtPayoff, targetAmountCents: 5000000, deadline: DateTime(2027, 11, 15)),
  _goal(id: 'g4', name: '购房首付', type: GoalType.savings, targetAmountCents: 1000000, currentAmountCents: 190000),
  _goal(id: 'g5', name: '应急备用金', type: GoalType.savings, targetAmountCents: 3000000),
  _goal(id: 'g6', name: '给孩子存教育金', type: GoalType.savings, targetAmountCents: 1000000, isCompleted: true),
  _goal(id: 'g7', name: '买台新电脑', type: GoalType.investment, targetAmountCents: 800000, isCompleted: true, deadline: DateTime(2026, 11, 15)),
];
const byName = ['给孩子存教育金', '购房首付', '换车', '还清房贷', '旅行基金', '买台新电脑', '应急备用金'];
```

```dart
testWidgets('默认:先「进行中」后「已完成」,带组标题;搜索框和控件在(F83 FR-1、FR-4)', (t) async {
  expect(find.text('搜索目标名、备注…'), findsOneWidget);
  expect(find.text('默认顺序'), findsOneWidget);
  expect(find.text('进行中'), findsOneWidget);
  expect(find.text('已完成'), findsOneWidget);
  final o = visualOrder(t, sevenNames);
  // 进行中的在前(截止日近的在前),已完成的两张在后;没填截止日的两张之间不钉先后。
  expect(o.indexOf('旅行基金'), lessThan(o.indexOf('换车')));
  expect(o.indexOf('换车'), lessThan(o.indexOf('还清房贷')));
  expect(o.indexOf('还清房贷'), lessThan(o.indexOf('给孩子存教育金')));
});
testWidgets('名称升序:平铺,已完成的仍带「已达成」(F83 FR-1、FR-3)', (t) async {
  await pickSort(t, '名称升序');
  expect(visualOrder(t, sevenNames), byName);
  expect(find.text('进行中'), findsNothing);
  expect(find.text('已完成'), findsNothing);
  expect(find.text('已达成'), findsWidgets);
  // 选回「默认顺序」:回到分组渲染(F83 FR-1)。
  await pickSort(t, '默认顺序');
  expect(find.text('进行中'), findsOneWidget);
  expect(find.text('已完成'), findsOneWidget);
});
testWidgets('截止日升序、降序:没填的在后,先后不变(F83 FR-2)', (t) async {
  await pickSort(t, '截止日升序');
  expect(visualOrder(t, sevenNames), ['买台新电脑', '旅行基金', '换车', '还清房贷', '给孩子存教育金', '购房首付', '应急备用金']);
  await pickSort(t, '截止日降序');
  expect(visualOrder(t, sevenNames), ['还清房贷', '换车', '旅行基金', '买台新电脑', '给孩子存教育金', '购房首付', '应急备用金']);
});
testWidgets('进度降序:购房首付在第一个,其余接着按名称(F83 FR-2)', (t) async {
  await pickSort(t, '进度降序');
  expect(visualOrder(t, sevenNames),
      ['购房首付', '给孩子存教育金', '换车', '还清房贷', '旅行基金', '买台新电脑', '应急备用金']);
  // 六个排序项都点到:进度升序(其余六张都是 0%,按名称;购房首付 19% 在最后)、名称降序。
  await pickSort(t, '进度升序');
  expect(visualOrder(t, sevenNames), ['给孩子存教育金', '换车', '还清房贷', '旅行基金', '买台新电脑', '应急备用金', '购房首付']);
  await pickSort(t, '名称降序');
  expect(visualOrder(t, sevenNames), ['应急备用金', '买台新电脑', '旅行基金', '还清房贷', '换车', '购房首付', '给孩子存教育金']);
});
testWidgets('搜备注(F83 FR-4)', (t) async {
  await search(t, '新能源');
  expect(find.text('换车'), findsOneWidget);
  expect(find.text('旅行基金'), findsNothing);
  expect(find.text('应急备用金'), findsNothing);
  // 任意位置:再取备注中间的字(「新能源」在备注的末尾,钉不住 contains)。
  await search(t, '内换新');
  expect(find.text('换车'), findsOneWidget);
  expect(find.text('旅行基金'), findsNothing);
});
testWidgets('搜索和类型筛选一起用(F83 FR-4)', (t) async {
  await t.tap(find.text('储蓄'));
  await t.pumpAndSettle();
  await search(t, '基金');
  expect(find.text('旅行基金'), findsOneWidget);
  expect(find.text('应急备用金'), findsNothing);
  expect(find.text('换车'), findsNothing);
  // 任意位置:再取名称中间的字(「基金」在名称的末尾)。
  await search(t, '行基');
  expect(find.text('旅行基金'), findsOneWidget);
  expect(find.text('应急备用金'), findsNothing);
});
testWidgets('搜索没有结果:「未找到匹配的目标」,筛选条和搜索框还在(F83 FR-4)', (t) async {
  await search(t, 'zzz');
  expect(find.text('未找到匹配的目标'), findsOneWidget);
  expect(find.text('该类型下无目标'), findsNothing);
  expect(find.text('全部'), findsOneWidget);
  // 「全部」片的计数是单独一个 Text,仍按全部目标算,不随搜索变(F83 FR-4)。
  expect(find.text('7'), findsOneWidget);
  expect(find.text('搜索目标名、备注…'), findsOneWidget);
  await t.tap(find.byTooltip('清除搜索'));
  await t.pumpAndSettle();
  expect(find.text('进行中'), findsOneWidget);
});
testWidgets('排序是页面的状态;页面重新建立回到默认(F83 FR-6)', (t) async {
  await pickSort(t, '截止日降序');
  await t.tap(find.text('储蓄'));
  await t.pumpAndSettle();
  await t.tap(find.text('全部'));
  await t.pumpAndSettle();
  expect(find.text('截止日降序'), findsOneWidget);
  expect(visualOrder(t, ['还清房贷', '旅行基金']), ['还清房贷', '旅行基金']);
  await t.pumpWidget(_harness(seven, key: const ValueKey('reborn')));
  await t.pumpAndSettle();
  expect(find.text('默认顺序'), findsOneWidget);
  expect(find.text('进行中'), findsOneWidget);
  // 回到的是原来的顺序:排序没动上游的列表(已完成的两张仍是给孩子存教育金在前;
  // 按「截止日降序」排过时是买台新电脑在前)(F83 FR-1、FR-6)。
  expect(visualOrder(t, ['买台新电脑', '给孩子存教育金']), ['给孩子存教育金', '买台新电脑']);
});
testWidgets('空状态的两句话随搜索词切换;排序选着、筛选后为空,那句话照出(F83 FR-1、FR-4)', (t) async {
  // 七张里「投资」只有买台新电脑一张:去掉它的六张,选「投资」一片都没有。
  await t.pumpWidget(_harness(seven.take(6).toList()));
  await t.pumpAndSettle();
  await pickSort(t, '截止日升序');
  await t.tap(find.text('投资'));
  await t.pumpAndSettle();
  expect(find.text('该类型下无目标'), findsOneWidget);
  expect(find.text('未找到匹配的目标'), findsNothing);
  await search(t, 'zzz');
  expect(find.text('截止日升序'), findsOneWidget);
  expect(find.text('未找到匹配的目标'), findsOneWidget);
  await t.tap(find.byTooltip('清除搜索'));
  await t.pumpAndSettle();
  expect(find.text('该类型下无目标'), findsOneWidget);
});
testWidgets('窄窗口:搜索行放得下', (t) async {
  t.view.physicalSize = const Size(390, 844);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  await t.pumpAndSettle(); // 设完尺寸要出一帧,才按新宽度重排
  expect(t.takeException(), isNull);
  expect(find.byType(SearchField), findsOneWidget);
  expect(find.byKey(const ValueKey('sortControl')), findsOneWidget);
});
```

`sevenNames` 是七张卡名字的列表(同 `seven` 的顺序)。每条用例开头 `pumpWidget(_harness(seven))`、`pumpAndSettle`。

- [ ] **Step 2: 跑测试确认是红的**

Run:`flutter test --no-pub test/goal/presentation/pages/goal_list_page_f83_search_sort_test.dart`
Expected: 编译不过(import 还没有);补上之后十条全失败(找不到搜索框和排序控件)。

- [ ] **Step 3: 改页面**

照任务 7 的同一套写法:`_TypeFilter` 之后(L52)加枚举 `_GoalSort { deadlineAsc('截止日升序'), deadlineDesc('截止日降序'), progressDesc('进度降序'), progressAsc('进度升序'), nameDesc('名称降序'), nameAsc('名称升序') }`;`_TypeFilter _typeFilter = _TypeFilter.all;`(L55)之后加两个状态字段;`_content`(L174–195)的 `Column` 是 `[_searchRow(), SizedBox(height: AppSpacing.sm), _typeFilterRow(allGoals), SizedBox(height: AppSpacing.sm), 列表]`,列表三个分支同任务 7;`_groups` 开头的空分支(L229–238)删掉;`_searchRow()` 的占位文字「搜索目标名、备注…」;`_noMatch()` 的两句是「该类型下无目标」「未找到匹配的目标」;`_GoalCard` 间距 `AppSpacing.sm`。

与预算页不同的三处:

- `List<GoalView> _searchedOf(List<GoalView> source)`:名称或备注 `contains`(`g.notes` 为空不匹配)。
- `int _primaryOf(GoalView a, GoalView b, _GoalSort s)`:`deadlineAsc`、`deadlineDesc` 调 `_byDeadline(a, b, desc: false / true)`;`progressDesc`、`progressAsc` 比 `progressPct`;`nameDesc`、`nameAsc` 比 `compareByName(a.name, b.name)`。
- 按截止日比的规则(算法):

```dart
/// 按截止日比:没填的排最后,升序降序都一样(F83 FR-2);收尾交给 thenByName。
static int _byDeadline(GoalView a, GoalView b, {required bool desc}) {
  final da = a.deadline;
  final db = b.deadline;
  if (da == null && db == null) return 0;
  if (da == null) return 1;
  if (db == null) return -1;
  final c = da.compareTo(db);
  return desc ? -c : c;
}
```

`_groups` 默认顺序用的 `_byDeadlineAsc`(L271–278)不动。

- [ ] **Step 4: 跑测试确认是绿的**

Run:`flutter test --no-pub test/goal/presentation/pages`
Expected: 新文件 10 条全过;`goal_list_page_test.dart` 照旧全过。

- [ ] **Step 5: 静态检查改到的文件**

Run:`dart analyze lib/goal/presentation/pages/goal_list_page.dart test/goal/presentation/pages/goal_list_page_f83_search_sort_test.dart`
Expected: 新文件零问题;`goal_list_page.dart` 的问题数与改前相同。

- [ ] **Step 6: 提交**

```bash
git add yucai/client/lib/goal/presentation/pages/goal_list_page.dart yucai/client/test/goal/presentation/pages/goal_list_page_f83_search_sort_test.dart
git commit -m "feat(client): F83 任务 8 — 目标页搜索框与排序控件"
```

## Task 9 — 质量门、变异核对、真应用验收、台账

**Files:**
- Regenerate(变了才动):`integration_test/goldens/audit_menu_open.png`(`full_audit_test.dart` 的 A2 拍的是账户页)
- 一次性(不入库):`integration_test/zz_f83_accept_probe_test.dart`、仓库外的比像素脚本
- Modify(主检出):`code-ledger.md`

**Interfaces:**
- Consumes:任务 0 的四个基线数;出对比页时的参考图 `layout_run1/<页面>_A.png`(仓库外 `.tmp_forensics/f83_table_sort/`)和探针副本 `gate/zz_f83_layout_demo_test.dart.keep`。

- [ ] **Step 1: 全量测试**

Run:`flutter test --no-pub --reporter expanded`(输出存 `gate/test_after.log`)
Expected: 过的数比任务 0 的基线多 58(任务 1 到 8 新增条数的和:10 + 5 + 4 + 9 + 6 + 6 + 8 + 10),跳过与失败的数不变,失败的仍是那三条存量红。

- [ ] **Step 2: 静态检查三级逐消息对比**

Run:`dart analyze`(输出存 `gate/an_after.txt`),与 `gate/an_baseline.txt` 按(级别、文件、消息)逐项比。
Expected: 不新增任何一条;五个页面和 `holding_local_ds.dart` 的条数与改前相同;新文件零问题。

- [ ] **Step 3: 真壳端到端**(四个文件先后跑,共用测试库)

Run:
```bash
flutter test --no-pub integration_test/full_audit_test.dart -d windows --dart-define=YUCAI_DB_FILE=yucai_test.db
flutter test --no-pub integration_test/ui_list_unify_test.dart -d windows --dart-define=YUCAI_DB_FILE=yucai_test.db
flutter test --no-pub integration_test/ui_budget_page_test.dart -d windows --dart-define=YUCAI_DB_FILE=yucai_test.db
flutter test --no-pub integration_test/app_pages_test.dart -d windows --dart-define=YUCAI_DB_FILE=yucai_test.db
```
Expected: 后三个全过;`full_audit` 13 条里只有 A2 的金图比对失败(账户页搜索行多了排序控件)。窗口落在 100% 缩放的副屏会报「尺寸对不上」,重跑。

- [ ] **Step 4: A2 金图重生成**

先把旧的 `audit_menu_open.png` 拷到仓库外 `gate/goldens_before/`。`full_audit` 那条命令加 `--update-goldens` 跑一遍;新旧逐像素比(先转 RGB):不同的像素只应落在账户页搜索行那一块;新图完整看一遍。然后不带参数再跑,13 条全过。

- [ ] **Step 5: 提交金图**(没变就不提交)

```bash
git add yucai/client/integration_test/goldens/audit_menu_open.png
git commit -m "test(client): F83 任务 9 — A2 金图跟上账户页的排序控件"
```

- [ ] **Step 6: 变异核对**(先原样跑一遍相关测试,全绿才开始)

一个变异只改一处,锚点恰好命中一次,编译不过或加载失败的不算杀死,按字节还原并核哈希;做法照仓库外 `.tmp_forensics/f84_recent_txn/evidence/` 里历次的变异脚本。

| 改了什么 | 应被哪条杀死 |
| --- | --- |
| `name_collation.dart` 去掉 ü 的改写(`_umlauts` 换成空串) | 「ü 排在 lu 之后、luan 之前」 |
| `name_collation.dart` 去掉 `PinyinException` 的捕获 | 「词典里没有的字不抛」 |
| `name_collation.dart` 的 `compareByName` 改成直接比原名称 | 「中文名按音序」 |
| `sort_control.dart` 菜单里不放默认项 | 「选回「默认顺序」」 |
| `holding_local_ds.dart` 改回 `startsWith` | 「搜名称中间的字」 |
| `accounts_page.dart` 平铺分支恒不走 | 「选「余额降序」:平铺」 |
| `accounts_page.dart` `_balanceOf` 不换算到首选货币 | 「余额先换算到首选货币再排」 |
| `holdings_page.dart` `onChanged` 里不调 `_resetPaging` | 「换排序回到第 1 页」 |
| `security_page.dart` `_primaryOf` 里代码比较改成区分大小写 | 「代码不分大小写」 |
| `budget_list_page.dart` 搜索改成只匹配开头 | 「搜名称,清除恢复」 |
| `budget_list_page.dart` `_noMatch()` 恒返回今天的文字 | 「搜索没有结果」 |
| `goal_list_page.dart` `_searchedOf` 不搜备注 | 「搜备注」 |
| `goal_list_page.dart` `_byDeadline` 里 null 不再排最后(当成最早) | 「截止日升序、降序」 |

存活的先查清为什么(等价变异还是用例太松),再决定补用例还是记台账。

- [ ] **Step 7: 真应用验收(design ADR-9)**

从 `gate/zz_f83_layout_demo_test.dart.keep` 裁出探针放回 `integration_test/zz_f83_accept_probe_test.dart`:去掉演示开关那一段,窗口 1440×920、摆在 (120, 60),每张截图前重新 `setSize/setPosition`;五个页面各拍控件是「默认顺序」的那一张(找真控件 `find.byKey(const ValueKey('sortControl'))`),文件名沿用 `<页面>_A.png`,输出到仓库外 `gate/accept_run/`。探针里再加一段真壳核对:进证券页,输入种子证券名称中间的两个字,350 毫秒后断言那张卡还在(F83 FR-5,游客模式)。先 `dart analyze` 探针,过了再跑:

Run:`flutter test --no-pub integration_test/zz_f83_accept_probe_test.dart -d windows --dart-define=YUCAI_DB_FILE=yucai_test.db --dart-define=YUCAI_E2E_SHOTS_DIR=<仓库外>/gate/accept_run`
Expected: 通过;日志里 `devicePixelRatio=1.25`。

用 Pillow 裁出新旧两张图里排序控件那一块比:位置和尺寸(逻辑坐标)相差不超过 1 个物理像素;块内不同的像素不超过 0.5%(先转 RGB)。超了就查原因,不带着过。另拍五张选了排序之后的整页给用户看(每页完整看一遍)。截完删掉探针。

- [ ] **Step 8: 拼音包的体积增量**

Run:`flutter build windows --release --no-pub`
Expected: 构建成功。记下 `data/app.so` 的字节数和 `Release/` 目录的总字节数,减去任务 0 的基线,写进 code-ledger.md 的「质量门」(NFR-1;差额里也含本票自己的新代码,如实写)。

- [ ] **Step 9: 服务与接口、服务端**

Run:`node <sydusx-architecture 技能目录>/scripts/check-services.mjs`(仓库根)→ Expected: 基线不变(2 products / 2 services / 14 interfaces)。
Run:`cd yucai/server && go test ./... && go build ./...` → Expected: 通过(没动也跑一遍留证)。

- [ ] **Step 10: 台账**

code-ledger.md 的「任务记录」写每个任务的提交号与出入;「质量门」写全量、静态检查、端到端、变异核对、真应用验收、体积增量的结果与日志路径(仓库外 `gate/`)。实现方自己判的轻微问题汇总时告诉用户。顺带登记一条候选 backlog:证券页搜索没有结果时显示的是「还没有证券」的空状态(改之前就这样,不在本票范围)。
