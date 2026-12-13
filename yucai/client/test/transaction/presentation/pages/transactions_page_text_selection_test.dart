// F82 交易记录页接线(spec 的 FR-1、FR-3 到 FR-12、FR-16、FR-18;design L10
// 「交易记录」一行、ADR-3 到 ADR-7、ADR-9、ADR-12、ADR-15)。
//
// 挂法照 transactions_page_row_menu_test.dart:真页面 + 真 bloc + 仓库替身,路由
// 用占位页。字体用应用的真字体(共用助手的 loadAppFont):拖选选到哪些格取决
// 于按下点的高度,测试字体里量不出这个差别(code-ledger.md 任务 3 的发现)。
// 所以凡是「从描述格拖出去」的手势,按下点都放在描述文字的下半部分。
import 'dart:math' as math;

import 'package:dartz/dartz.dart' as dartz;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';

import 'package:yucai_client/account/domain/entities/account_entity.dart';
import 'package:yucai_client/account/domain/repositories/account_repository.dart';
import 'package:yucai_client/account/domain/value_objects.dart';
import 'package:yucai_client/core/selection/page_text_selection.dart';
import 'package:yucai_client/core/selection/selection_tracker_scope.dart';
import 'package:yucai_client/core/theme/app_theme.dart';
import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_repository.dart';
import 'package:yucai_client/transaction/domain/value_objects.dart';
import 'package:yucai_client/transaction/presentation/bloc/transaction_bloc.dart';
import 'package:yucai_client/transaction/presentation/bloc/transaction_event.dart';
import 'package:yucai_client/transaction/presentation/pages/transactions_page.dart';

import '../../../core/selection/selection_test_support.dart';

class _FakeTxnRepo extends Mock implements TransactionRepository {}

class _FakeAccountRepo extends Mock implements AccountRepository {}

/// 示例数据的合计:两笔支出共 ¥63.00,12-12、12-13 各一笔(日表头上的笔数取它)。
const TxnTotals _sampleTotals = TxnTotals(
  expenseCents: 6300,
  activeDays: 2,
  dailyAvgCents: -3150,
  byMonth: {
    '2026-12': TxnMonthTotals(count: 2, incomeCents: 0, expenseCents: 6300),
  },
  countByDay: {'2026-12-12': 1, '2026-12-13': 1},
);

/// 描述文字的下半部分离上沿这么多逻辑像素。交易行里日期格比描述格矮、垂直
/// 居中,日期文字的上沿比描述文字低 10 个逻辑像素:按下点落在描述文字的上半
/// 部分(日期格上沿之上)时,框架把左边的日期格算进选区,落在下半部分才不带它。
const double _descLowerHalf = 14;

/// 列表接口被调用的参数:数取了几页。
List<ListTransactionsParams> _listCalls = <ListTransactionsParams>[];

/// 招行卡上的一笔支出,借 [expense]、贷招行卡;[time] 是手机卡片上显示的时分。
Transaction _expense(
  String id,
  String desc,
  int day,
  int hour,
  String expense,
  int cents, {
  DateTime? time,
}) =>
    Transaction(
      id: id,
      transactionDate: DateTime(2026, 12, day, hour),
      transactionTime: time,
      description: desc,
      entries: [
        TransactionEntry(accountId: expense, debitCents: cents, creditCents: 0),
        TransactionEntry(accountId: 'a-cmb', debitCents: 0, creditCents: cents),
      ],
    );

/// 「午餐」:12-12 12:30,餐饮,¥35.00。
Transaction _lunch() => _expense('t-lunch', '午餐', 12, 12, 'a-food', 3500,
    time: DateTime(2026, 12, 12, 12, 30));

/// 「打车」:12-13 08:00,交通,¥28.00。
Transaction _dache() => _expense('t-dache', '打车', 13, 8, 'a-traffic', 2800);

/// 第 [i] 笔(全选、分页用):12 月 1 + i ~/ 10 日,描述「第 i 笔」。
Transaction _gen(int i) => Transaction(
      id: 'g-$i',
      transactionDate: DateTime(2026, 12, 1 + i ~/ 10, 8 + i % 10),
      description: '第 $i 笔',
      entries: const [
        TransactionEntry(accountId: 'a-food', debitCents: 1000, creditCents: 0),
        TransactionEntry(accountId: 'a-cmb', debitCents: 0, creditCents: 1000),
      ],
    );

/// 日期从早到晚的 [count] 笔(列表按日期倒序显示时交上去的次序无所谓,这里
/// 每页五十笔、页码小的在前面)。
List<Transaction> _genRows(int count) =>
    <Transaction>[for (int i = 1; i <= count; i++) _gen(i)];

/// 挂交易记录页。[rows] 每五十笔一页交给页面;之后从 [rows] 里删掉一行,页面
/// 重新取列表时就没有那一行了。返回仓库替身(有的用例还要给它桩别的方法)。
Future<_FakeTxnRepo> _pumpPage(
  WidgetTester t, {
  required List<Transaction> rows,
  Size window = const Size(1440, 1100),
  TxnTotals? totals,
}) async {
  t.view.physicalSize = window;
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  installClipboardMock(t);
  resumeLifecycle(t);

  final txnRepo = _FakeTxnRepo();
  final accountRepo = _FakeAccountRepo();
  const int pageSize = TransactionsPage.listPageSize;
  _listCalls = <ListTransactionsParams>[];
  when(() => txnRepo.list(any())).thenAnswer((invocation) async {
    final p = invocation.positionalArguments.single as ListTransactionsParams;
    _listCalls.add(p);
    final String token = p.pageToken ?? '';
    final int page = token.isEmpty ? 0 : int.parse(token.substring(1));
    final int start = page * pageSize;
    return dartz.Right(ListTransactionsResult(
      transactions:
          rows.sublist(start, math.min(start + pageSize, rows.length)),
      nextPageToken: start + pageSize < rows.length ? 'p${page + 1}' : '',
      totalCount: rows.length,
      totals: totals,
    ));
  });
  when(() => accountRepo.list()).thenAnswer((_) async => const dartz.Right(
        <Account>[
          Account(
            id: 'a-cmb',
            name: '招行卡',
            accountType: AccountType.asset,
            category: AccountCategory.savings,
            currencyCode: 'CNY',
            initialBalanceCents: 0,
            currentBalanceCents: 0,
            ownership: Ownership.personal,
            status: AccountStatus.active,
          ),
          Account(
            id: 'a-food',
            name: '餐饮',
            accountType: AccountType.expense,
            category: AccountCategory.otherAsset,
            currencyCode: 'CNY',
            initialBalanceCents: 0,
            currentBalanceCents: 0,
            ownership: Ownership.personal,
            status: AccountStatus.active,
          ),
          Account(
            id: 'a-traffic',
            name: '交通',
            accountType: AccountType.expense,
            category: AccountCategory.otherAsset,
            currencyCode: 'CNY',
            initialBalanceCents: 0,
            currentBalanceCents: 0,
            ownership: Ownership.personal,
            status: AccountStatus.active,
          ),
        ],
      ));
  GetIt.instance.allowReassignment = true;
  GetIt.instance.registerSingleton<TransactionRepository>(txnRepo);
  GetIt.instance.registerSingleton<AccountRepository>(accountRepo);
  addTearDown(GetIt.instance.reset);

  final router = GoRouter(initialLocation: '/transactions', routes: <RouteBase>[
    GoRoute(
      path: '/transactions',
      builder: (_, __) => BlocProvider<TransactionBloc>(
        create: (_) => TransactionBloc(txnRepo)
          ..add(const LoadTransactionsRequested(
              pageSize: TransactionsPage.listPageSize)),
        child: const TransactionsPage(),
      ),
      routes: <RouteBase>[
        GoRoute(
          path: ':id',
          builder: (_, __) =>
              const Scaffold(body: Center(child: Text('详情占位'))),
        ),
        GoRoute(
          path: ':id/edit',
          builder: (_, __) =>
              const Scaffold(body: Center(child: Text('编辑表单占位'))),
        ),
      ],
    ),
  ]);
  await t.pumpWidget(MaterialApp.router(routerConfig: router, theme: AppTheme.light()));
  await t.pumpAndSettle();
  return txnRepo;
}

/// 往剪贴板替身里放一个记号:复制什么都不写的时候,读出来的是它。
Future<void> _markClipboard() =>
    Clipboard.setData(const ClipboardData(text: '@'));

/// 文字最后一个字的右下(离下沿 1 个逻辑像素)。
Offset _bottomRightOf(WidgetTester t, Finder text) {
  final Text widget = t.widget<Text>(text);
  final int length = (widget.data ?? widget.textSpan!.toPlainText()).length;
  return charPointAt(t, text, length - 1,
      fx: 0.8, fromTop: t.getRect(text).height - 1);
}

/// 在描述文字第 [char] 个字的下半部分、靠左的一点(拖选的起点)。
Offset _inDesc(WidgetTester t, Finder desc, int char) =>
    charPointAt(t, desc, char, fx: 0.2, fromTop: _descLowerHalf);

/// 在描述文字第 [char] 个字的下半部分、靠右的一点(拖选的终点:过了字的中线,
/// 这个字才选得进去)。
Offset _endInDesc(WidgetTester t, Finder desc, int char) =>
    charPointAt(t, desc, char, fx: 0.8, fromTop: _descLowerHalf);

/// 拖选整段描述:从第一个字的前半拖到最后一个字的后半,都在下半部分。
Future<void> _dragSelectDesc(WidgetTester t, Finder desc) async {
  final Text widget = t.widget<Text>(desc);
  final int length = (widget.data ?? widget.textSpan!.toPlainText()).length;
  await dragSelectPoints(t, _inDesc(t, desc, 0), _endInDesc(t, desc, length - 1));
}

/// 整行:从日期格第一个字的左上拖到金额格最后一个字的右下。
Future<void> _dragWholeRow(WidgetTester t, Finder date, Finder amount) =>
    dragSelectPoints(
        t, charPointAt(t, date, 0, fx: 0.2, fromTop: 1), _bottomRightOf(t, amount),
        steps: 150);

/// 选中的各段里文字是 [text] 的那一段里的一点(窗口坐标;滚动之后取,就是
/// 滚动之后的位置)。
Offset _pointOnSelected(PageSelectionController c, String text) {
  for (final SelectionPiece piece in c.selectedPieces) {
    final SelectedText? selected = selectedTextOf(piece);
    if (selected != null && selected.text == text) {
      return selected.rects.first.center;
    }
  }
  throw StateError('选区里没有「$text」');
}

/// 页面主滚动(列表的滚动位置;下拉刷新里第一个滚动区)。
ScrollPosition _listPosition(WidgetTester t) => t
    .state<ScrollableState>(find
        .descendant(
            of: find.byType(RefreshIndicator),
            matching: find.byType(Scrollable))
        .first)
    .position;

/// 靠滚动把列表取到第 [pages] 页(往下滚才加载):每挪一次等加载收尾。挪完
/// 停在离最下面 450 像素的地方——最下面十来行露不出来,但离底还远(距底不足
/// 400 像素才加载下一页),后面还有没取回的页时不会把它们一并取回来。直接
/// 挪滚动位置,不带指针事件。
Future<void> _loadPages(WidgetTester t, int pages) async {
  for (int round = 0; round < 10 && _listCalls.length < pages; round++) {
    _jumpToBottom(t);
    await t.pump();
    for (int i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    await t.pump();
  }
  expect(_listCalls.length, pages, reason: '挪到最下面之后应该取回下一页');
  await _parkNearBottom(t);
}

void _jumpToBottom(WidgetTester t) {
  final ScrollPosition position = _listPosition(t);
  // 先往上挪一点再挪到底:已经贴着底的时候,原地再挪一次不算滚动。
  position.jumpTo(math.max(0, position.pixels - 300));
  position.jumpTo(position.maxScrollExtent);
}

/// 列表挪到离最下面还有 450 像素的地方。
Future<void> _parkNearBottom(WidgetTester t) async {
  _listPosition(t)
      .jumpTo(math.max(0, _listPosition(t).maxScrollExtent - 450));
  await t.pump();
}

/// 选区菜单:有「复制」和写着 [selectAllLabel] 的全选一项,没有行菜单。
void _expectSelectionMenu(String selectAllLabel) {
  expect(find.text('复制'), findsOneWidget);
  expect(find.text(selectAllLabel), findsOneWidget);
  expect(find.text('编辑'), findsNothing, reason: '点在选中的文字上,弹的是选区菜单');
}

/// 剪贴板的文字里,以「月-日」加制表符开头的那几行:交易行。
int _txnLines(String copied) =>
    RegExp(r'^\d\d-\d\d\t', multiLine: true).allMatches(copied).length;

void main() {
  setUpAll(() async {
    registerFallbackValue(const ListTransactionsParams());
    await loadAppFont();
  });

  testWidgets('已有选区的一页照旧能拖选(FR-1)', (t) async {
    await _pumpPage(t, rows: <Transaction>[_lunch()]);
    final PageSelectionController c = pageControllerOf(t);
    final Finder name = find.text('午餐');

    await _dragSelectDesc(t, name);

    expect(selectedTexts(c), '午餐');
  });

  testWidgets('整行复制(FR-4)', (t) async {
    await _pumpPage(t, rows: <Transaction>[_lunch()], totals: _sampleTotals);
    final PageSelectionController c = pageControllerOf(t);
    await _dragWholeRow(t, find.text('12-12'), find.text('¥35.00'));
    await _markClipboard();

    // 选「复制」:右键落在选中的文字上,点选区菜单里的「复制」。
    await rightClickAt(t, _pointOnSelected(c, '餐饮'));
    await t.tap(find.text('复制'));
    await t.pumpAndSettle();

    expect(lastCopied, '12-12\t午餐 招行卡\t餐饮\t招行卡\t¥35.00');
  });

  testWidgets('一行里只选中间几个格(FR-4)', (t) async {
    await _pumpPage(t, rows: <Transaction>[_lunch()], totals: _sampleTotals);
    final Finder name = find.text('午餐');
    final Finder category = find.text('餐饮');
    await _markClipboard();

    await dragSelectPoints(t, _inDesc(t, name, 0), _bottomRightOf(t, category));
    await pressCtrlC(t);

    // 描述格下面的小字没有被拖到,不在里面;左边的日期格也不在。
    expect(lastCopied, '午餐\t餐饮');
  });

  testWidgets('两行整行复制(FR-5)', (t) async {
    await _pumpPage(t,
        rows: <Transaction>[_dache(), _lunch()], totals: _sampleTotals);
    await _markClipboard();

    await _dragWholeRow(t, find.text('12-13'), find.text('¥35.00'));
    await pressCtrlC(t);

    expect(
        lastCopied,
        '12-13\t打车 招行卡\t交通\t招行卡\t¥28.00\n'
        '12 月 12 日 · 周六 · 1 笔\n'
        '12-12\t午餐 招行卡\t餐饮\t招行卡\t¥35.00');
  });

  testWidgets('两行各只选到一部分(FR-5)', (t) async {
    await _pumpPage(t,
        rows: <Transaction>[_dache(), _lunch()], totals: _sampleTotals);
    await _markClipboard();

    await dragSelectPoints(
        t,
        _inDesc(t, find.text('打车'), 1),
        _bottomRightOf(t, find.text('¥35.00')));
    await pressCtrlC(t);

    expect(
        lastCopied,
        '车 招行卡\t交通\t招行卡\t¥28.00\n'
        '12 月 12 日 · 周六 · 1 笔\n'
        '12-12\t午餐 招行卡\t餐饮\t招行卡\t¥35.00');
  });

  testWidgets('描述格里的账户小字(FR-6)', (t) async {
    await _pumpPage(t, rows: <Transaction>[_lunch()], totals: _sampleTotals);
    await _markClipboard();

    await dragSelectPoints(
        t,
        _inDesc(t, find.text('午餐'), 1),
        _bottomRightOf(t, find.text('¥35.00')));
    await pressCtrlC(t);

    // 描述格里选到的「餐」与下面的小字之间是一个空格,不是换行。
    expect(lastCopied, '餐 招行卡\t餐饮\t招行卡\t¥35.00');
  });

  testWidgets('图标、头像字、行尾按钮不算文字(FR-6)', (t) async {
    await _pumpPage(t, rows: <Transaction>[_lunch()], totals: _sampleTotals);
    final PageSelectionController c = pageControllerOf(t);

    // 图标、行尾按钮根本不进选区(界面上不会有高亮):Icon 部件自己建的富文本
    // 不向选区登记,是框架的做法,页面上没有给它们包排除。这里钉住这个事实,
    // 将来框架改了这条会红,到时再决定要不要排除。判法:选中的各段里没有图标
    // 字体里的字。剪贴板那一边另有兜底(拼装时剔除私有区码位),光看剪贴板
    // 分不出它们进没进选区。
    void expectNoIconGlyph() {
      for (final SelectionPiece piece in c.selectedPieces) {
        final SelectedText? selected = selectedTextOf(piece);
        if (selected == null) continue;
        expect(RegExp(r'[\uE000-\uF8FF]').hasMatch(selected.text), isFalse,
            reason: '选中的段里不该有图标字体里的字');
      }
    }

    await _markClipboard();
    await _dragWholeRow(t, find.text('12-12'), find.text('¥35.00'));
    expectNoIconGlyph();
    await pressCtrlC(t);

    final String copied = lastCopied!;
    expect(copied, '12-12\t午餐 招行卡\t餐饮\t招行卡\t¥35.00',
        reason: '只有示例数据那一行的文字');
    // 分类图标、行尾按钮是图标字体里的字(私有区码位):一个都没有。
    expect(RegExp(r'[\uE000-\uF8FF]').hasMatch(copied), isFalse);
    // 「招」只出现在两个「招行卡」里:账户格前面的头像字「招」不算。
    expect('招'.allMatches(copied), hasLength(2));

    // 再拖一次,一直拖到行尾按钮的右边:按钮(图标字体里的字)也不进去。
    final Rect amount = t.getRect(find.text('¥35.00'));
    await dragSelectPoints(
        t,
        charPointAt(t, find.text('12-12'), 0, fx: 0.2, fromTop: 1),
        Offset(amount.right + 70, amount.bottom - 1),
        steps: 150);
    expectNoIconGlyph();
    await _markClipboard();
    await pressCtrlC(t);

    expect(lastCopied, '12-12\t午餐 招行卡\t餐饮\t招行卡\t¥35.00');
  });

  testWidgets('月份节头占一行:月份与右侧的小计是两个格,小计里的几段用空格连接(FR-5、FR-6)', (t) async {
    await _pumpPage(t,
        rows: <Transaction>[_dache(), _lunch()], totals: _sampleTotals);
    await _markClipboard();

    await dragSelectPoints(
        t,
        charPointAt(t, find.text('2026 年 12 月'), 0, fx: 0.2),
        _bottomRightOf(t, find.text('支出 63.00')),
        steps: 100);
    await pressCtrlC(t);

    expect(lastCopied, '2026 年 12 月\t2 笔 · 收入 0.00 · 支出 63.00');
  });

  testWidgets('手机宽度的行也打了标记:整张卡复制成一行', (t) async {
    await _pumpPage(t,
        rows: <Transaction>[_lunch()],
        window: const Size(375, 900),
        totals: _sampleTotals);
    await _markClipboard();

    await dragSelectPoints(
        t,
        charPointAt(t, find.text('午餐'), 0, fx: 0.2),
        _bottomRightOf(t, find.text('¥35.00')));

    await pressCtrlC(t);
    final String copied = lastCopied!;
    expect(copied, isNot(contains('\n')), reason: '整张卡是一行');
    expect(
        copied.split('\t'),
        unorderedEquals(<String>['午餐', '招行卡', '· 12:30', '餐饮', '¥35.00']));

    // 手机宽度的月份节头是一段文字,全选之后占一行。
    final PageSelectionController c = pageControllerOf(t);
    await rightClickAt(t, _pointOnSelected(c, '午餐'));
    await t.tap(find.text('全选已加载的 1 笔'));
    await t.pump();
    await t.pump();
    await _markClipboard();
    await pressCtrlC(t);
    expect(lastCopied, contains('\n2026 年 12 月 · 2 笔\n'));
  });

  testWidgets('交易行:右键落在选中的文字上(FR-7)', (t) async {
    await _pumpPage(t, rows: <Transaction>[_lunch()]);
    final PageSelectionController c = pageControllerOf(t);
    final Finder name = find.text('午餐');
    await _dragSelectDesc(t, name);
    await _markClipboard();

    await rightClickAt(t, _pointOnSelected(c, '午餐'));
    _expectSelectionMenu('全选已加载的 1 笔');
    await t.tap(find.text('复制'));
    await t.pumpAndSettle();

    expect(lastCopied, '午餐');
  });

  testWidgets('跨多行、每行只选一部分,右键点在中间一行(FR-7)', (t) async {
    await _pumpPage(t, rows: <Transaction>[
      _dache(),
      _lunch(),
      _expense('t-cai', '买菜', 11, 19, 'a-food', 1860),
    ]);
    final PageSelectionController c = pageControllerOf(t);
    await dragSelectPoints(
        t,
        _inDesc(t, find.text('打车'), 1),
        _inDesc(t, find.text('买菜'), 1));

    await rightClickAt(t, _pointOnSelected(c, '午餐'));

    _expectSelectionMenu('全选已加载的 3 笔');
  });

  testWidgets('跨行选区,右键两行之间的留白:行菜单', (t) async {
    // 同一天的两笔:行与行之间没有日表头。
    await _pumpPage(t, rows: <Transaction>[
      _lunch(),
      _expense('t-morning', '早餐', 12, 8, 'a-food', 1200),
    ]);
    final PageSelectionController c = pageControllerOf(t);
    final Finder morning = find.text('早餐');
    await dragSelectPoints(
        t, _inDesc(t, find.text('午餐'), 0), _endInDesc(t, morning, 1));
    expect(selectedTexts(c), contains('早餐'), reason: '夹具前提:下一行也选到了');

    // 下一行描述上方的行内留白:在选区起止点围成的范围里,但那里没有文字。
    final Rect below = t.getRect(morning);
    await rightClickAt(t, Offset(below.left + 10, below.top - 5));

    expect(find.text('编辑'), findsOneWidget, reason: '留白上右键出的是行菜单');
    expect(find.text('复制'), findsNothing);
  });

  testWidgets('同一行没被选中的格上右键:行菜单(FR-8)', (t) async {
    await _pumpPage(t, rows: <Transaction>[_lunch()], totals: _sampleTotals);
    final PageSelectionController c = pageControllerOf(t);
    final Finder name = find.text('午餐');
    await _dragSelectDesc(t, name);

    await rightClickAt(t, t.getCenter(find.text('¥35.00')));

    expect(find.text('编辑'), findsOneWidget);
    expect(find.text('复制'), findsNothing, reason: '金额格不在选区里,出行菜单');
    expect(c.hasSelection, isFalse, reason: '点在选区之外,选区消失');
  });

  testWidgets('快速右键只出现选区菜单(FR-9)', (t) async {
    await _pumpPage(t, rows: <Transaction>[_lunch()]);
    final PageSelectionController c = pageControllerOf(t);
    final Finder name = find.text('午餐');
    await _dragSelectDesc(t, name);

    await rightClickAt(t, _pointOnSelected(c, '午餐'));

    _expectSelectionMenu('全选已加载的 1 笔');
    expect(find.byType(PopupMenuItem<String>), findsNWidgets(2),
        reason: '页面上只有一个菜单,两项');
  });

  testWidgets('按住右键半秒:只出现选区菜单,过程中没有别的菜单闪现(FR-9)', (t) async {
    await _pumpPage(t, rows: <Transaction>[_lunch()]);
    final PageSelectionController c = pageControllerOf(t);
    final Finder name = find.text('午餐');
    await _dragSelectDesc(t, name);

    await rightClickHoldAt(
      t,
      _pointOnSelected(c, '午餐'),
      whileHeld: () {
        // 选区菜单在右键按下的时候就出来(页面级组件在按下时裁决);按着的时候
        // 不能再冒出行菜单。
        expect(find.text('编辑'), findsNothing, reason: '按着的时候没有行菜单');
        expect(find.byType(PopupMenuItem<String>), findsNWidgets(2),
            reason: '按着的时候只有选区菜单');
      },
    );

    _expectSelectionMenu('全选已加载的 1 笔');
    expect(find.byType(PopupMenuItem<String>), findsNWidgets(2),
        reason: '松开之后仍然只有一个菜单');
  });

  testWidgets('滚动之后右键落在选中的文字上:选区菜单', (t) async {
    await _pumpPage(t, rows: _genRows(30));
    final PageSelectionController c = pageControllerOf(t);
    final Finder fifth = find.text('第 5 笔');
    await _dragSelectDesc(t, fifth);
    final Offset before = _pointOnSelected(c, '第 5 笔');

    _listPosition(t).jumpTo(_listPosition(t).pixels + 200);
    await t.pump();
    expect(_pointOnSelected(c, '第 5 笔').dy, lessThan(before.dy - 100),
        reason: '夹具前提:选中的文字跟着列表往上走了');

    await rightClickAt(t, _pointOnSelected(c, '第 5 笔'));

    _expectSelectionMenu('全选已加载的 30 笔');
  });

  testWidgets('菜单项文字(FR-11)', (t) async {
    // 首屏五十笔,往下滚又取回两批:一共一百五十笔,停在还没取完的位置。
    await _pumpPage(t, rows: _genRows(150), window: const Size(1440, 900));
    await _loadPages(t, 3);
    final PageSelectionController c = pageControllerOf(t);
    final Finder row = find.text('第 136 笔');
    await _dragSelectDesc(t, row);

    await rightClickAt(t, _pointOnSelected(c, '第 136 笔'));

    expect(find.text('全选已加载的 150 笔'), findsOneWidget);
    expect(find.text('全选'), findsNothing);
    // 夹具前提:一百五十笔都取回来了,页脚写着全部加载完。
    _jumpToBottom(t);
    await t.pump();
    await t.pump();
    expect(find.text('已全部加载 · 共 150 笔'), findsOneWidget);
  });

  testWidgets('往下滚才加载的页面:全选选到 150 笔(FR-10)', (t) async {
    await _pumpPage(t, rows: _genRows(150), window: const Size(1440, 900));
    await _loadPages(t, 3);
    final PageSelectionController c = pageControllerOf(t);
    final Finder row = find.text('第 136 笔');
    await _dragSelectDesc(t, row);
    await rightClickAt(t, _pointOnSelected(c, '第 136 笔'));
    await _markClipboard();

    await t.tap(find.text('全选已加载的 150 笔'));
    await t.pump();
    await t.pump();
    await pressCtrlC(t);

    // 屏幕上只画得出一部分,一百五十笔都在选区里:最前面的和最后面的都选到了
    // (登记的先后是屏幕上的行先、补建出来的行后,所以只看在不在)。
    expect(selectedTexts(c), contains('第 1 笔'));
    expect(selectedTexts(c), contains('第 150 笔'));
    expect(_txnLines(lastCopied!), 150);
  });

  testWidgets('全选之后又加载的行不在选区里(FR-10)', (t) async {
    await _pumpPage(t, rows: _genRows(200), window: const Size(1440, 900));
    await _loadPages(t, 3);
    final PageSelectionController c = pageControllerOf(t);
    final Finder row = find.text('第 136 笔');
    await _dragSelectDesc(t, row);
    await rightClickAt(t, _pointOnSelected(c, '第 136 笔'));
    await t.tap(find.text('全选已加载的 150 笔'));
    await t.pump();
    await t.pump();

    // 继续向下滚动,又加载了五十笔。
    await _loadPages(t, 4);
    _jumpToBottom(t);
    await t.pump();
    await t.pump();
    expect(find.text('已全部加载 · 共 200 笔'), findsOneWidget);
    await _markClipboard();
    await pressCtrlC(t);
    expect(_txnLines(lastCopied!), 150, reason: '新加载的五十笔不在选区里');
    expect(lastCopied, isNot(contains('第 151 笔')));

    // 再按一次全选:新加载的行也选进去。
    await pressCtrlA(t);
    await t.pump();
    await t.pump();
    await pressCtrlC(t);
    expect(_txnLines(lastCopied!), 200);
  });

  testWidgets('下拉里没打开的选项和搜索框的占位提示不在剪贴板里(FR-18)', (t) async {
    await _pumpPage(t, rows: <Transaction>[_lunch()], totals: _sampleTotals);
    final PageSelectionController c = pageControllerOf(t);
    final Finder name = find.text('午餐');
    await _dragSelectDesc(t, name);
    await rightClickAt(t, _pointOnSelected(c, '午餐'));
    await _markClipboard();

    await t.tap(find.text('全选已加载的 1 笔'));
    await t.pump();
    await t.pump();
    await pressCtrlC(t);

    final String copied = lastCopied!;
    expect(copied, contains('12-12\t午餐 招行卡\t餐饮\t招行卡\t¥35.00'));
    for (final String hidden in <String>[
      '全部账户', // 账户下拉里没打开的选项「招行卡」与交易行里的同名,另在下面数次数
      '全部分类',
      '全部标签',
      '搜索描述',
    ]) {
      expect(copied, isNot(contains(hidden)),
          reason: '「$hidden」是没打开的下拉里的文字,或者是占位提示');
    }
    expect('招行卡'.allMatches(copied), hasLength(2),
        reason: '「招行卡」只出现在交易行里:描述下面的小字和账户格');
  });

  testWidgets('搜索框里选字:只有搜索框里有选区,页身上没有(FR-18)', (t) async {
    await _pumpPage(t, rows: <Transaction>[_lunch()]);
    final PageSelectionController c = pageControllerOf(t);
    final Finder search = find.byType(TextField).first;

    await t.enterText(search, '午餐');
    await pressCtrlA(t);

    expect(
        t
            .widget<EditableText>(find.byType(EditableText))
            .controller
            .selection,
        const TextSelection(baseOffset: 0, extentOffset: 2),
        reason: '夹具前提:搜索框里的字全选了');
    expect(c.hasSelection, isFalse, reason: '页身上没有选区');
  });

  testWidgets('输入框里右键:输入框自己的菜单(FR-12)', (t) async {
    await _pumpPage(t, rows: <Transaction>[_lunch()]);
    final PageSelectionController c = pageControllerOf(t);
    final Finder search = find.byType(TextField).first;
    await t.enterText(search, '午餐');

    await rightClickAt(t, t.getCenter(search));

    expect(find.byType(AdaptiveTextSelectionToolbar), findsOneWidget,
        reason: '输入框自己的菜单');
    expect(find.text('编辑'), findsNothing, reason: '页面级的裁决不管输入框里面');
    expect(c.hasSelection, isFalse);
  });

  testWidgets('删除确认对话框开着时,在对话框的文字上拖选:选不中(FR-18)', (t) async {
    await _pumpPage(t, rows: <Transaction>[_lunch()]);
    final PageSelectionController c = pageControllerOf(t);

    await rightClickAt(t, t.getCenter(find.text('午餐')));
    await t.tap(find.text('删除'));
    await t.pumpAndSettle();
    final Finder content = find.textContaining('将生成一条冲销分录');
    expect(content, findsOneWidget);

    await dragSelectPoints(
        t,
        Offset(t.getTopLeft(content).dx + 2, t.getCenter(content).dy),
        Offset(t.getTopRight(content).dx - 2, t.getCenter(content).dy));

    expect(c.hasSelection, isFalse, reason: '对话框里的文字不参与页身的选字');
  });

  testWidgets('删除一笔之后再复制:结果里没有被删的那一行', (t) async {
    final List<Transaction> rows = <Transaction>[_dache(), _lunch()];
    final _FakeTxnRepo repo = await _pumpPage(t, rows: rows);
    when(() => repo.delete(any())).thenAnswer((invocation) async {
      final String id = invocation.positionalArguments.single as String;
      rows.removeWhere((Transaction row) => row.id == id);
      return const dartz.Right(null);
    });
    final PageSelectionController c = pageControllerOf(t);

    await rightClickAt(t, t.getCenter(find.text('午餐')));
    await t.tap(find.text('删除'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(TextButton, '删除'));
    await t.pumpAndSettle();
    expect(find.text('午餐'), findsNothing, reason: '列表重新取过,那一行没了');
    // 删除成功的提示条自己有计时器:等它走完,用例结束时不留下计时中的东西。
    await t.pump(const Duration(seconds: 6));
    await t.pumpAndSettle();

    final Finder dache = find.text('打车');
    await _dragSelectDesc(t, dache);
    await rightClickAt(t, _pointOnSelected(c, '打车'));
    await _markClipboard();
    await t.tap(find.text('全选已加载的 1 笔'));
    await t.pump();
    await t.pump();
    await pressCtrlC(t);

    expect(lastCopied, contains('打车'));
    expect(lastCopied, isNot(contains('午餐')));
  });

  testWidgets('触摸屏上长按行里的描述:选中一个字(FR-16)', (t) async {
    await _pumpPage(t, rows: <Transaction>[_lunch()]);
    final PageSelectionController c = pageControllerOf(t);

    await longPressAt(t, charPointAt(t, find.text('午餐'), 0));

    expect(selectedTexts(c), '午');
    expect(find.text('复制'), findsOneWidget, reason: '长按之后有工具条');
  });
}
