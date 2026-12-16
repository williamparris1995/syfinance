// F82 可建完的列表(design.md 的 L3、ADR-8):ListView 的子类,全选期间把缓存
// 范围放大到一个有限的大数,已加载的行全部建出来;平时与 ListView 相同。
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show CacheExtentStyle, ScrollCacheExtent;
import 'package:flutter_test/flutter_test.dart';
import 'package:yucai_client/core/selection/tracked_list_view.dart';

Widget row(_, int i) => SizedBox(
      key: ValueKey<int>(i),
      height: 40,
      child: Align(alignment: Alignment.centerLeft, child: Text('行 $i')),
    );

Widget host({required ValueNotifier<bool> buildAll, required Widget list}) =>
    MaterialApp(
      home: Scaffold(
        body: BuildAllRowsScope(notifier: buildAll, child: list),
      ),
    );

/// 已经构建出来的行数(连预建区里的一起数)。
int built(WidgetTester t) => find
    .byWidgetPredicate((Widget w) => w is Text && (w.data ?? '').startsWith('行 '),
        skipOffstage: false)
    .evaluate()
    .length;

void main() {
  testWidgets('全选期间已加载的行全部建出来;开关关掉后恢复', (t) async {
    final ValueNotifier<bool> buildAll = ValueNotifier<bool>(false);
    addTearDown(buildAll.dispose);
    await t.pumpWidget(host(
        buildAll: buildAll, list: TrackedListView.builder(itemCount: 300, itemBuilder: row)));
    expect(built(t), lessThan(60));

    buildAll.value = true;
    await t.pump();
    expect(built(t), 300);

    buildAll.value = false;
    await t.pumpAndSettle();
    expect(built(t), lessThan(60));
  });

  testWidgets('缓存范围:平时与 ListView 相同——没设就是默认值,设了就是设的值', (t) async {
    final ValueNotifier<bool> buildAll = ValueNotifier<bool>(false);
    addTearDown(buildAll.dispose);
    const ScrollCacheExtent fixed = ScrollCacheExtent.pixels(120);
    await t.pumpWidget(host(
        buildAll: buildAll,
        list: Column(children: <Widget>[
          const Text('页头'),
          Expanded(child: TrackedListView.builder(itemCount: 300, itemBuilder: row)),
          Expanded(
              child: TrackedListView.builder(
                  scrollCacheExtent: fixed, itemCount: 300, itemBuilder: row)),
        ])));
    // 视口上的缓存范围:第一个没设(框架的默认值),第二个是设的那个值。
    final List<Viewport> viewports =
        t.widgetList<Viewport>(find.byType(Viewport)).toList();
    expect(viewports, hasLength(2));
    expect(viewports[0].scrollCacheExtent, isNull);
    expect(viewports[1].scrollCacheExtent, same(fixed));
  });

  testWidgets('缓存范围:全选期间是 10 的 7 次方个像素', (t) async {
    final ValueNotifier<bool> buildAll = ValueNotifier<bool>(false);
    addTearDown(buildAll.dispose);
    await t.pumpWidget(host(
        buildAll: buildAll,
        list: TrackedListView.builder(itemCount: 300, itemBuilder: row)));
    buildAll.value = true;
    await t.pump();
    final ScrollCacheExtent? extent =
        t.widget<Viewport>(find.byType(Viewport)).scrollCacheExtent;
    expect(extent!.style, CacheExtentStyle.pixel);
    expect(extent.value, kBuildAllRowsCacheExtent);
  });

  testWidgets('自适应高度的列表(shrinkWrap)全选期间也换上放大的缓存范围', (t) async {
    final ValueNotifier<bool> buildAll = ValueNotifier<bool>(false);
    addTearDown(buildAll.dispose);
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: BuildAllRowsScope(
                notifier: buildAll,
                child: Column(children: <Widget>[
                  TrackedListView.builder(
                      shrinkWrap: true, itemCount: 3, itemBuilder: row),
                ])))));
    ScrollCacheExtent? extentOf() => t
        .widget<ShrinkWrappingViewport>(find.byType(ShrinkWrappingViewport))
        .scrollCacheExtent;

    expect(extentOf(), isNull);
    buildAll.value = true;
    await t.pump();
    expect(extentOf()!.value, kBuildAllRowsCacheExtent);
    buildAll.value = false;
    await t.pump();
    expect(extentOf(), isNull);
  });

  testWidgets('children:子项照常渲染,padding 原样生效', (t) async {
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: TrackedListView(
      padding: const EdgeInsets.all(20),
      children: const <Widget>[
        SizedBox(key: Key('a'), height: 40, child: Text('行 甲')),
        SizedBox(key: Key('b'), height: 40, child: Text('行 乙')),
      ],
    ))));
    expect(find.text('行 甲'), findsOneWidget);
    expect(find.text('行 乙'), findsOneWidget);
    expect(t.getTopLeft(find.byKey(const Key('a'))), const Offset(20, 20));
    expect(t.getTopLeft(find.byKey(const Key('b'))), const Offset(20, 60));
    // 与 ListView 同名同参:没给语义子项数时,它就是子项数。
    expect(t.widget<TrackedListView>(find.byType(TrackedListView)).semanticChildCount, 2);
  });

  testWidgets('builder:行数由 itemCount 管住,controller 原样生效', (t) async {
    // 五行放得下:建出来的正好是五行,没有第六行。
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SizedBox(
                height: 300,
                child: TrackedListView.builder(itemCount: 5, itemBuilder: row)))));
    expect(built(t), 5);
    expect(find.text('行 5', skipOffstage: false), findsNothing);

    final ScrollController controller = ScrollController();
    addTearDown(controller.dispose);
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: TrackedListView.builder(
                controller: controller, itemCount: 50, itemBuilder: row))));
    expect(built(t), lessThan(50));
    controller.jumpTo(200);
    await t.pump();
    expect(controller.offset, 200);
    expect(find.text('行 0'), findsNothing);
  });

  testWidgets('separated:分隔条渲染在每两项之间', (t) async {
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
      body: TrackedListView.separated(
        itemCount: 3,
        separatorBuilder: (_, __) => const SizedBox(key: Key('sep'), height: 6),
        itemBuilder: (_, int i) => SizedBox(height: 40, child: Text('行 $i')),
      ),
    )));
    expect(find.byKey(const Key('sep')), findsNWidgets(2));
    expect(t.getTopLeft(find.byKey(const Key('sep')).first).dy, 40);
  });

  testWidgets('BuildAllRows 随开关重建,把当前的标记交给 builder', (t) async {
    final ValueNotifier<bool> buildAll = ValueNotifier<bool>(false);
    addTearDown(buildAll.dispose);
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: BuildAllRowsScope(
      notifier: buildAll,
      child: BuildAllRows(builder: (_, bool on) => Text('标记:$on')),
    ))));
    expect(find.text('标记:false'), findsOneWidget);
    buildAll.value = true;
    await t.pump();
    expect(find.text('标记:true'), findsOneWidget);
  });

  testWidgets('BuildAllRows 上面没有开关时,交给 builder 的是「否」', (t) async {
    await t.pumpWidget(MaterialApp(
        home: Scaffold(body: BuildAllRows(builder: (_, bool on) => Text('标记:$on')))));
    expect(find.text('标记:false'), findsOneWidget);
  });
}
