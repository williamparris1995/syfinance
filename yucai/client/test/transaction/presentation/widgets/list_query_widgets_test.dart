// TDD RED → GREEN:F7 T2 列表查询四件套的 UI widget 层。
//
// 覆盖:
//   - TxnFilterBar 搜索框(FR-2):**onSubmitted 提交**(逐键提交会导致整页
//     Loading 替换卸载 filter_bar、输入焦点丢失 —— fix round 1 改提交制);
//     连续输入+提交后仍可继续输入/回调收到完整词;清除钮离散提交;
//     未提交缓冲不因无关重建被清空;重置一并回默认并清空输入框。
//   - TxnFilterBar 排序控件(FR-3):点选四态 → 回调带对应 sortKey/sortDir;
//     按钮显示当前态。
//   - TxnPagerBar(FR-4)3 测:F9-T1 随组件泛化**迁移**至
//     `test/core/widgets/pager_bar_test.dart`(共享 PagerBar,断言语义
//     逐字未改),本文件不再覆盖分页条。
//   - MobileFilterSheet:搜索 + 排序进草稿(逐键 onChanged 草稿模式,不动),
//     「应用筛选」一次性回传;时间范围是三段(F81 FR-11、FR-23),同样只动草稿。
//   - TxnFilterBar 范围钮(F81 FR-11):替换月份下拉;重置的目标是 resetState,
//     当前选择与它逐项相同时重置钮不可点。
//
// 主题:AppTheme.light() 注入 R8 语义令牌(context.yucai),禁裸色。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:yucai_client/core/theme/app_theme.dart';
import 'package:yucai_client/transaction/domain/txn_range.dart';
import 'package:yucai_client/transaction/domain/value_objects.dart';
import 'package:yucai_client/transaction/presentation/pages/transactions_page.dart';
import 'package:yucai_client/transaction/presentation/widgets/filter_bar.dart';
import 'package:yucai_client/transaction/presentation/widgets/txn_range_button.dart'
    show TxnRangeButton;

Widget _harness(Widget child,
    {Size size = const Size(1440, 900),
    Brightness brightness = Brightness.light}) {
  return MaterialApp(
    theme:
        brightness == Brightness.dark ? AppTheme.dark() : AppTheme.light(),
    home: MediaQuery(
      data: MediaQueryData(size: size),
      child: Scaffold(body: child),
    ),
  );
}

/// 筛选抽屉里的主滚动(内容比窗口高,「重置」「应用筛选」在底部,点之前
/// 先滚进来)。
final _sheetScrollable = find
    .descendant(
      of: find.byType(SingleChildScrollView),
      matching: find.byType(Scrollable),
    )
    .first;

void main() {
  group('TxnFilterBar 搜索框 (FR-2)', () {
    testWidgets(
        '逐键输入不提交(修复:逐键整页重载致焦点丢失),提交动作回调整词',
        (tester) async {
      TxnFilterState? captured;
      await tester.pumpWidget(_harness(TxnFilterBar(
        state: const TxnFilterState(),
        onChanged: (s) => captured = s,
      )));

      // 连续两次输入(未提交):onChanged 不应被触发。
      await tester.enterText(find.byType(TextField), '午');
      await tester.pump();
      expect(captured, isNull, reason: '逐键输入不应逐键提交(列表筛选条)');
      await tester.enterText(find.byType(TextField), '午餐');
      await tester.pump();
      expect(captured, isNull);

      // 提交动作(回车/完成键):回调收到完整词。
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      expect(captured?.searchText, '午餐', reason: '提交动作应携带完整输入词');

      // 提交后仍可继续输入并再次提交(焦点/控制器不被提交重载打断)。
      await tester.enterText(find.byType(TextField), '晚餐');
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      expect(captured?.searchText, '晚餐');
    });

    testWidgets('清除钮 → 离散提交 searchText 归 null', (tester) async {
      TxnFilterState? captured;
      await tester.pumpWidget(_harness(TxnFilterBar(
        state: const TxnFilterState(searchText: '午餐'),
        onChanged: (s) => captured = s,
      )));

      // 非空输入时渲染 suffix 清除钮。
      final clear = find.byIcon(LucideIcons.x);
      expect(clear, findsOneWidget);
      await tester.tap(clear);
      await tester.pump();

      expect(captured?.searchText, isNull, reason: '清除后不应再视为过滤');
    });

    testWidgets('未提交的输入缓冲不因无关重建被清空(账户下拉变更不打断输入)', (tester) async {
      // 场景:用户输入到一半,另一个筛选维度(账户下拉)先变化触发重建 ——
      // 未提交的搜索缓冲应保留在输入框里。
      var state = const TxnFilterState();
      late StateSetter setSheetState;
      await tester.pumpWidget(_harness(StatefulBuilder(
        builder: (context, setState) {
          setSheetState = setState;
          return TxnFilterBar(
            state: state,
            onChanged: (s) => state = s,
            accountOptions: const [FilterOption('a1', '招商银行')],
          );
        },
      )));

      await tester.enterText(find.byType(TextField), '午');
      await tester.pump();

      // 模拟用户改账户下拉(父级以同 searchText 重建,value 未变)。
      setSheetState(() {});
      await tester.pump();

      // 输入缓冲仍在(uncommitted buffer 不被回写覆盖)。
      expect(find.widgetWithText(TextField, '午'), findsOneWidget,
          reason: '无关重建不应清空未提交的搜索输入');
    });

    testWidgets('重置按钮 → 搜索/排序一并回默认', (tester) async {
      TxnFilterState? captured;
      await tester.pumpWidget(_harness(TxnFilterBar(
        state: const TxnFilterState(
          searchText: '午餐',
          sortKey: TxnSortKey.amount,
          sortDir: TxnSortDir.asc,
        ),
        onChanged: (s) => captured = s,
      )));

      await tester.tap(find.text('重置'));
      await tester.pump();

      expect(captured?.searchText, isNull);
      expect(captured?.sortKey, TxnSortKey.date);
      expect(captured?.sortDir, TxnSortDir.desc);
    });

    testWidgets('重置后输入框被清空(value 外部变更回写)', (tester) async {
      var state = const TxnFilterState(searchText: '午餐');
      await tester.pumpWidget(_harness(StatefulBuilder(
        builder: (context, setState) => TxnFilterBar(
          state: state,
          onChanged: (s) => setState(() => state = s),
        ),
      )));
      expect(find.widgetWithText(TextField, '午餐'), findsOneWidget);

      await tester.tap(find.text('重置'));
      await tester.pump();

      expect(find.widgetWithText(TextField, ''), findsOneWidget,
          reason: '外部重置应把输入框同步回空');
    });
  });

  group('TxnFilterBar 排序控件 (FR-3)', () {
    Future<void> pumpBar(WidgetTester tester, TxnFilterState initial,
        void Function(TxnFilterState) onChanged) async {
      await tester.pumpWidget(_harness(TxnFilterBar(
        state: initial,
        onChanged: onChanged,
      )));
    }

    testWidgets('当前态显示在按钮上(默认 日期降序)', (tester) async {
      await pumpBar(tester, const TxnFilterState(), (_) {});
      expect(find.text('日期降序'), findsOneWidget);
    });

    testWidgets('点选 金额降序 → 回调 amount/desc', (tester) async {
      TxnFilterState? captured;
      await pumpBar(tester, const TxnFilterState(), (s) => captured = s);

      await tester.tap(find.text('日期降序'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('金额降序'));
      await tester.pumpAndSettle();

      expect(captured?.sortKey, TxnSortKey.amount);
      expect(captured?.sortDir, TxnSortDir.desc);
    });

    testWidgets('点选 金额升序 → 回调 amount/asc', (tester) async {
      TxnFilterState? captured;
      await pumpBar(tester, const TxnFilterState(), (s) => captured = s);

      await tester.tap(find.text('日期降序'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('金额升序'));
      await tester.pumpAndSettle();

      expect(captured?.sortKey, TxnSortKey.amount);
      expect(captured?.sortDir, TxnSortDir.asc);
    });

    testWidgets('点选 日期升序 → 回调 date/asc', (tester) async {
      TxnFilterState? captured;
      await pumpBar(
          tester,
          const TxnFilterState(
              sortKey: TxnSortKey.amount, sortDir: TxnSortDir.desc),
          (s) => captured = s);

      await tester.tap(find.text('金额降序'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('日期升序'));
      await tester.pumpAndSettle();

      expect(captured?.sortKey, TxnSortKey.date);
      expect(captured?.sortDir, TxnSortDir.asc);
    });

    testWidgets('点选当前态同项 → 回调仍触发(date/desc 幂等)', (tester) async {
      TxnFilterState? captured;
      await pumpBar(tester, const TxnFilterState(), (s) => captured = s);

      await tester.tap(find.text('日期降序'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('日期升序'));
      await tester.pumpAndSettle();

      expect(captured?.sortKey, TxnSortKey.date);
      expect(captured?.sortDir, TxnSortDir.asc);
    });
  });

  group('TxnFilterBar 范围钮与重置目标 (F81 FR-11)', () {
    /// 重置钮此刻可不可点(私有的 _ResetButton:可点 = 不透明、有 onTap)。
    bool resetEnabled(WidgetTester tester) {
      final opacity = tester.widget<Opacity>(
          find.ancestor(of: find.text('重置'), matching: find.byType(Opacity)));
      final detector = tester.widget<GestureDetector>(find
          .ancestor(of: find.text('重置'), matching: find.byType(GestureDetector)));
      return opacity.opacity == 1.0 && detector.onTap != null;
    }

    testWidgets(
        '范围是全部时间的缺省筛选:重置钮不可点;改了范围之后可点,点了回到 resetState',
        (tester) async {
      TxnFilterState? captured;
      await tester.pumpWidget(_harness(TxnFilterBar(
        state: const TxnFilterState(),
        onChanged: (s) => captured = s,
      )));

      // 「月份」下拉没有了,换成范围钮:面写着当前范围。
      expect(find.text('月份'), findsNothing);
      expect(find.text('全部时间'), findsOneWidget);
      expect(resetEnabled(tester), isFalse, reason: '与缺省逐项相同');

      // 点开面板选「上月」:只上报,收起。
      await tester.tap(find.byTooltip('范围'));
      await tester.pumpAndSettle();
      await tester
          .tap(find.byKey(const ValueKey('txn-range-preset-lastMonth')));
      await tester.pumpAndSettle();
      expect(find.text('快捷范围'), findsNothing, reason: '选完收起');
      expect(captured?.range, const TxnRange.preset(TxnRangePreset.lastMonth));

      // 父级以新状态重建:重置钮可点,点了回到缺省。
      await tester.pumpWidget(_harness(TxnFilterBar(
        state: captured!,
        onChanged: (s) => captured = s,
      )));
      expect(find.text('上月'), findsOneWidget, reason: '面跟着当前范围变');
      expect(resetEnabled(tester), isTrue);
      await tester.tap(find.text('重置'));
      await tester.pump();
      expect(captured?.range, TxnRange.allTime);
      expect(captured?.sameSelection(const TxnFilterState()), isTrue);
    });

    testWidgets('resetState 是本月:范围回到本月,其余筛选一并清空', (tester) async {
      TxnFilterState? captured;
      await tester.pumpWidget(_harness(TxnFilterBar(
        state: TxnFilterState.listPageDefault.copyWith(
          accountId: 'a1',
          searchText: '午餐',
          sortKey: TxnSortKey.amount,
          sortDir: TxnSortDir.asc,
        ),
        onChanged: (s) => captured = s,
        resetState: TxnFilterState.listPageDefault,
        accountOptions: const [FilterOption('a1', '现金')],
      )));
      expect(find.text('本月'), findsOneWidget);
      expect(resetEnabled(tester), isTrue, reason: '范围之外还有筛选');

      await tester.tap(find.text('重置'));
      await tester.pump();
      expect(captured?.sameSelection(TxnFilterState.listPageDefault), isTrue);
      expect(captured?.range,
          const TxnRange.preset(TxnRangePreset.thisMonth));

      // 恰好就是「本月、其余不限」:重置钮不可点。
      await tester.pumpWidget(_harness(TxnFilterBar(
        state: captured!,
        onChanged: (s) => captured = s,
        resetState: TxnFilterState.listPageDefault,
      )));
      expect(resetEnabled(tester), isFalse);
    });

    testWidgets('范围钮随文字伸缩:短文字窄、长文字宽,最宽不超过上限', (tester) async {
      Future<double> widthOf(TxnRange range) async {
        await tester.pumpWidget(_harness(TxnFilterBar(
          state: TxnFilterState(range: range),
          onChanged: (_) {},
        )));
        return tester.getSize(find.byType(TxnRangeButton)).width;
      }

      final short = await widthOf(const TxnRange.preset(TxnRangePreset.thisMonth));
      final medium = await widthOf(const TxnRange.month(2026, 10));
      final long = await widthOf(
          TxnRange.custom(DateTime(2026, 11, 10), DateTime(2026, 11, 20)));

      expect(short, TxnFilterBar.rangeButtonConstraints.minWidth,
          reason: '「本月」很短:取最窄');
      expect(medium, greaterThan(short), reason: '「2026 年 10 月」更宽');
      expect(long, TxnFilterBar.rangeButtonConstraints.maxWidth,
          reason: '自定义起止的文字最长:到上限为止,再长就省略');
    });
  });

  group('MobileFilterSheet 搜索+排序 (FR-2/3 mobile 草稿)', () {
    testWidgets('输入搜索 + 选排序 → 「应用筛选」一次性回传', (tester) async {
      TxnFilterState? applied;
      await tester.pumpWidget(_harness(
        MobileFilterSheet(
          initial: const TxnFilterState(),
          accountOptions: const [],
          categoryOptions: const [],
          onApply: (s) => applied = s,
        ),
        size: const Size(375, 900),
      ));

      await tester.enterText(find.byType(TextField), '地铁');
      await tester.pump();

      await tester.tap(find.text('日期降序'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('金额升序'));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(find.text('应用筛选'), 200,
          scrollable: _sheetScrollable);
      await tester.tap(find.text('应用筛选'));
      await tester.pumpAndSettle();

      expect(applied?.searchText, '地铁');
      expect(applied?.sortKey, TxnSortKey.amount);
      expect(applied?.sortDir, TxnSortDir.asc);
    });

    // F27(R12 sprint-2)FR-3 theme-follow 探针:「应用筛选」accent 主按钮
    // 前景迁 onAccent 后随主题 —— 暗 = 金底深墨 #1A1408(非等值修正,
    // design-v2 语义本意);亮 = 绿底白 #FFFFFF(等值)。不削既有断言。
    testWidgets(
        'F27 探针:dark「应用筛选」前景 = onAccent 深墨,light = 白(随主题)',
        (tester) async {
      Future<void> pumpSheet(Brightness b) async {
        await tester.pumpWidget(_harness(
          MobileFilterSheet(
            initial: const TxnFilterState(),
            accountOptions: const [],
            categoryOptions: const [],
            onApply: (_) {},
          ),
          size: const Size(375, 900),
          brightness: b,
        ));
        await tester.pumpAndSettle();
      }

      await pumpSheet(Brightness.dark);
      var btn = tester
          .widget<ElevatedButton>(find.widgetWithText(ElevatedButton, '应用筛选'));
      expect(btn.style?.foregroundColor?.resolve(const <WidgetState>{}),
          const Color(0xFF1A1408),
          reason: '暗色 accent 面前景应为 onAccent 金底深墨(F27 FR-1①)');

      await pumpSheet(Brightness.light);
      btn = tester
          .widget<ElevatedButton>(find.widgetWithText(ElevatedButton, '应用筛选'));
      expect(btn.style?.foregroundColor?.resolve(const <WidgetState>{}),
          const Color(0xFFFFFFFF),
          reason: '亮色 accent 面前景应为 onAccent 白(等值迁移)');
    });

    // ───── F81 FR-11、FR-23:时间范围进抽屉 ─────

    testWidgets('时间范围是三段(快捷范围 / 选择月份 / 自定义起止),改的是草稿',
        (tester) async {
      TxnFilterState? applied;
      await tester.pumpWidget(_harness(
        MobileFilterSheet(
          initial: const TxnFilterState(),
          accountOptions: const [],
          categoryOptions: const [],
          onApply: (s) => applied = s,
        ),
        size: const Size(375, 900),
      ));

      expect(find.text('时间范围'), findsOneWidget);
      expect(find.text('快捷范围'), findsOneWidget);
      expect(find.text('选择月份'), findsOneWidget);
      expect(find.text('自定义起止'), findsOneWidget);
      expect(find.text('月份'), findsNothing, reason: '原来的月份胶囊段没有了');

      // 点「上月」:只进草稿,还没上报。
      await tester.tap(find.text('上月'));
      await tester.pump();
      expect(applied, isNull, reason: '选范围不等于应用');

      await tester.scrollUntilVisible(find.text('应用筛选'), 200,
          scrollable: _sheetScrollable);
      await tester.tap(find.text('应用筛选'));
      await tester.pumpAndSettle();

      expect(applied?.range, const TxnRange.preset(TxnRangePreset.lastMonth));
      expect(applied?.sameSelection(
          const TxnFilterState(range: TxnRange.preset(TxnRangePreset.lastMonth))),
          isTrue);
    });

    testWidgets('重置:范围回到 resetState 的范围,其余筛选清空', (tester) async {
      TxnFilterState? applied;
      await tester.pumpWidget(_harness(
        MobileFilterSheet(
          initial: const TxnFilterState(
            range: TxnRange.month(2025, 3),
            accountId: 'a1',
            searchText: '午餐',
          ),
          accountOptions: const [],
          categoryOptions: const [],
          resetState: TxnFilterState.listPageDefault,
          onApply: (s) => applied = s,
        ),
        size: const Size(375, 900),
      ));

      await tester.scrollUntilVisible(find.text('重置'), 200,
          scrollable: _sheetScrollable);
      await tester.tap(find.text('重置'));
      await tester.pumpAndSettle();
      expect(applied, isNull, reason: '重置也只动草稿');

      await tester.tap(find.text('应用筛选'));
      await tester.pumpAndSettle();

      expect(applied?.sameSelection(TxnFilterState.listPageDefault), isTrue);
      expect(find.text('本月'), findsWidgets, reason: '快捷项里当前是本月');
    });
  });
}
