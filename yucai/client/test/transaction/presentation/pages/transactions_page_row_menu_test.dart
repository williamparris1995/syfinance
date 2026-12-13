// F81 行上的右键:选区菜单与「复制交易」(spec FR-19 到 FR-22;design ADR-10、
// ADR-11)。
//
// 挂法照 context_menu_region_test.dart 的「交易行面」:真页面 + 真 bloc + 仓库
// 替身,路由用占位页(new / :id/edit / :id)。文字拖选照
// transactions_page_test.dart 的「反馈1a」:真实鼠标按下-拖动-抬起。右键用
// 次键按下-抬起。
//
// 这里的测试跑在 Windows 分支上(本机),与设计取证探针同一个分支。
import 'package:dartz/dartz.dart' as dartz;
import 'package:flutter/gestures.dart';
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
import 'package:yucai_client/core/theme/app_theme.dart';
import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_repository.dart';
import 'package:yucai_client/transaction/domain/value_objects.dart';
import 'package:yucai_client/transaction/presentation/bloc/transaction_bloc.dart';
import 'package:yucai_client/transaction/presentation/bloc/transaction_event.dart';
import 'package:yucai_client/transaction/presentation/pages/transactions_page.dart';

class _FakeTxnRepo extends Mock implements TransactionRepository {}

class _FakeAccountRepo extends Mock implements AccountRepository {}

/// 午饭 35.00(现金 → 餐饮),描述里带「午餐」两个字(FR-21 的场景)。
Transaction _lunch() => Transaction(
      id: 't-lunch',
      transactionDate: DateTime(2026, 9, 18, 12, 30),
      description: '午餐面条',
      entries: const [
        TransactionEntry(accountId: 'a-food', debitCents: 3500, creditCents: 0),
        TransactionEntry(accountId: 'a-cash', debitCents: 0, creditCents: 3500),
      ],
    );

Transaction _txn(String id, String desc, int day) => Transaction(
      id: id,
      transactionDate: DateTime(2026, 9, day, 8),
      description: desc,
      entries: const [
        TransactionEntry(accountId: 'a-food', debitCents: 1000, creditCents: 0),
        TransactionEntry(accountId: 'a-cash', debitCents: 0, creditCents: 1000),
      ],
    );

String? _clipData;

/// 内存剪贴板 mock(先例 context_menu_region_test._mockClipboard)。
void _mockClipboard(WidgetTester tester) {
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      switch (call.method) {
        case 'Clipboard.setData':
          _clipData = (call.arguments as Map?)?['text'] as String?;
          return null;
        case 'Clipboard.getData':
          return _clipData == null
              ? null
              : <String, Object>{'text': _clipData!};
      }
      return null;
    },
  );
}

/// 挂页面,列表里是 [txns]。[onNew] 收到新建表单路由拿到的路由参数。
Future<void> _pumpRows(
  WidgetTester t,
  List<Transaction> txns, {
  void Function(Object? extra)? onNew,
}) async {
  t.view.physicalSize = const Size(1600, 1200);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  // 剪贴板换成内存替身:读「选中的文字」和断言复制结果都靠它。
  _clipData = null;
  _mockClipboard(t);

  final txnRepo = _FakeTxnRepo();
  final accountRepo = _FakeAccountRepo();
  when(() => txnRepo.list(any())).thenAnswer(
      (_) async => dartz.Right(ListTransactionsResult(transactions: txns, nextPageToken: '')));
  when(() => accountRepo.list()).thenAnswer((_) async => const dartz.Right([
        Account(
          id: 'a-cash',
          name: '现金',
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
      ]));
  GetIt.instance.allowReassignment = true;
  GetIt.instance.registerSingleton<TransactionRepository>(txnRepo);
  GetIt.instance.registerSingleton<AccountRepository>(accountRepo);
  addTearDown(GetIt.instance.reset);

  final router = GoRouter(initialLocation: '/transactions', routes: [
    GoRoute(
      path: '/transactions',
      builder: (_, __) => BlocProvider<TransactionBloc>(
        create: (_) => TransactionBloc(txnRepo)
          ..add(const LoadTransactionsRequested()),
        child: const TransactionsPage(),
      ),
      routes: [
        GoRoute(
          path: 'new',
          builder: (_, state) {
            onNew?.call(state.extra);
            return const Scaffold(body: Center(child: Text('新建表单占位')));
          },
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
}

/// 选中的文字:从选区内部的上下文调一次复制动作,让选区组件把选区写进剪贴板
/// (用例里剪贴板是内存替身),再读出来。选区组件没有公开「读选中文字」的
/// 接口;它的 `copySelection` 已弃用而且会清掉选区,复制动作不清。
Future<String?> _selectedText(WidgetTester t, Finder inside) async {
  Actions.invoke(t.element(inside.first), CopySelectionTextIntent.copy);
  await t.pump();
  return _clipData;
}

/// 描述文字第 [from] 个字到第 [to] 个字(不含)在屏幕上围成的范围。测试字体
/// 里每个字一样宽。
Rect _charRect(WidgetTester t, String description, int from, int to) {
  final box = t.getRect(find.text(description));
  final charWidth = box.width / description.length;
  return Rect.fromLTWH(
      box.left + from * charWidth, box.top, (to - from) * charWidth, box.height);
}

/// 用鼠标从 [a] 拖到 [b]。
Future<void> _mouseDrag(WidgetTester t, Offset a, Offset b) async {
  final gesture = await t.startGesture(a, kind: PointerDeviceKind.mouse);
  await t.pump(const Duration(milliseconds: 100));
  final distance = (b - a).distance;
  final steps = (distance / 8).ceil().clamp(1, 200);
  for (var i = 1; i <= steps; i++) {
    await gesture.moveTo(Offset.lerp(a, b, i / steps)!);
    await t.pump(const Duration(milliseconds: 20));
  }
  await gesture.up();
  await t.pump(const Duration(milliseconds: 200));
}

/// 一行描述里某个字的范围上的拖选起止点:落在两个字中间时往前取整,所以
/// 起点取第一个字靠左、终点取最后一个字靠右。
Offset _charEdge(WidgetTester t, String description, int char, bool right) {
  final box = t.getRect(find.text(description));
  final w = box.width / description.length;
  return Offset(box.left + char * w + (right ? w * 0.8 : w * 0.2), box.center.dy);
}

/// 拖选 [description] 的第 [from] 个字到第 [to] 个字(不含)。
Future<void> _dragSelectChars(WidgetTester t, String description, int from, int to) =>
    _mouseDrag(t, _charEdge(t, description, from, false),
        _charEdge(t, description, to - 1, true));

/// 在 [at] 快速右键(按下就抬起)。
Future<void> _rightClick(WidgetTester t, Offset at) async {
  final gesture = await t.startGesture(at,
      kind: PointerDeviceKind.mouse, buttons: kSecondaryButton);
  await gesture.up();
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
}

Finder _menuItem(String label) => find.text(label);

void main() {
  setUp(() {
    registerFallbackValue(const ListTransactionsParams());
  });

  testWidgets('没有选中:行菜单四项,自上而下是编辑、复制交易、复制备注、删除(FR-20)', (t) async {
    await _pumpRows(t, [_lunch()]);

    await _rightClick(t, t.getRect(find.text('午餐面条')).center);

    for (final label in ['编辑', '复制交易', '复制备注', '删除']) {
      expect(_menuItem(label), findsOneWidget, reason: '行菜单里有「$label」');
    }
    expect(_menuItem('复制'), findsNothing, reason: '没有选区,不弹选区菜单');
    expect(_menuItem('全选'), findsNothing);
    // 顺序。
    final ys = ['编辑', '复制交易', '复制备注', '删除']
        .map((l) => t.getTopLeft(_menuItem(l)).dy)
        .toList();
    expect(ys, orderedEquals(ys.toList()..sort()),
        reason: '四项自上而下:编辑、复制交易、复制备注、删除');
    await t.pumpAndSettle(const Duration(seconds: 5));
  });

  testWidgets('拖选后右键点在选中的文字上:弹「复制」「全选」;点「复制」后剪贴板是选中的文字(FR-21)',
      (t) async {
    await _pumpRows(t, [_lunch()]);
    final lunchText = find.text('午餐面条');
    final lunch = _charRect(t, '午餐面条', 0, 2);
    await _dragSelectChars(t, '午餐面条', 0, 2);
    expect(await _selectedText(t, lunchText), '午餐',
        reason: '夹具前提:拖选选中的是「午餐」两个字');
    // 前提检查用掉了一次复制:清空,再看菜单里的「复制」写进剪贴板的是什么。
    _clipData = null;

    await _rightClick(t, lunch.center);

    expect(_menuItem('复制'), findsOneWidget);
    expect(_menuItem('全选'), findsOneWidget);
    expect(_menuItem('编辑'), findsNothing, reason: '点在选中的文字上,弹的是选区菜单');
    expect(_menuItem('复制交易'), findsNothing);

    await t.tap(_menuItem('复制'));
    await t.pumpAndSettle();
    expect(_clipData, '午餐', reason: '剪贴板是选中的文字');
    await t.pump(const Duration(seconds: 5));
    await t.pumpAndSettle();
  });

  testWidgets('选中一段后右键同一行的别的字:行菜单(FR-21)', (t) async {
    await _pumpRows(t, [_lunch()]);
    await _dragSelectChars(t, '午餐面条', 0, 2);
    expect(await _selectedText(t, find.text('午餐面条')), '午餐');

    // 点在没选中的「面条」上。
    await _rightClick(t, _charRect(t, '午餐面条', 2, 4).center);

    expect(_menuItem('编辑'), findsOneWidget);
    expect(_menuItem('复制交易'), findsOneWidget);
    expect(_menuItem('复制'), findsNothing);
    await t.pumpAndSettle(const Duration(seconds: 5));
  });

  testWidgets('跨多行选区,右键中间行的文字:选区菜单', (t) async {
    // 列表按日期倒序:18 日(午饭)在最上面,其次 10 日、3 日。
    await _pumpRows(t, [
      _lunch(),
      _txn('t-mid', '第二行午餐', 10),
      _txn('t-last', '第三行流水', 3),
    ]);
    final top = find.text('午餐面条');
    final mid = find.text('第二行午餐');
    final last = find.text('第三行流水');
    expect(t.getTopLeft(top).dy, lessThan(t.getTopLeft(mid).dy));
    expect(t.getTopLeft(mid).dy, lessThan(t.getTopLeft(last).dy));

    // 从第一行描述的开头拖到第三行描述的末尾。
    await _mouseDrag(t, _charEdge(t, '午餐面条', 0, false),
        _charEdge(t, '第三行流水', 4, true));
    expect(await _selectedText(t, mid), contains('第二行'));

    await _rightClick(t, _charRect(t, '第二行午餐', 1, 3).center);

    expect(_menuItem('复制'), findsOneWidget, reason: '中间行被选中的文字上右键,弹选区菜单');
    expect(_menuItem('编辑'), findsNothing);
    await t.pumpAndSettle(const Duration(seconds: 5));
  });

  testWidgets('选中一段后右键同一行左边的格子(日期):行菜单', (t) async {
    await _pumpRows(t, [_lunch()]);
    await _dragSelectChars(t, '午餐面条', 0, 2);
    expect(await _selectedText(t, find.text('午餐面条')), '午餐');

    await _rightClick(t, t.getRect(find.text('09-18')).center);

    expect(_menuItem('编辑'), findsOneWidget);
    expect(_menuItem('复制'), findsNothing, reason: '日期格子在选区范围之外');
    // 点菜单外面收起。
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();
  });

  testWidgets('跨行选区,右键两行之间的留白:行菜单(范围里没有文字)', (t) async {
    // 同一天的两笔:行与行之间没有日表头。
    await _pumpRows(t, [_lunch(), _txn('t-morning', '早餐豆浆', 18)]);
    final lunch = t.getRect(find.text('午餐面条'));
    final morning = t.getRect(find.text('早餐豆浆'));
    expect(morning.top, greaterThan(lunch.bottom), reason: '夹具前提:早饭在下一行');
    await _mouseDrag(t, _charEdge(t, '午餐面条', 0, false),
        _charEdge(t, '早餐豆浆', 3, true));
    expect(await _selectedText(t, find.text('早餐豆浆')), contains('早餐'));

    // 下一行描述上方的行内留白:在选区起止点围成的范围里,但那里没有文字。
    await _rightClick(t, Offset(morning.left + 10, morning.top - 5));

    expect(_menuItem('编辑'), findsOneWidget, reason: '留白上右键出的是行菜单');
    expect(_menuItem('复制'), findsNothing);
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();
  });

  testWidgets('点「全选」:整页文字被选中', (t) async {
    await _pumpRows(t, [
      _lunch(),
      _txn('t-last', '第三行流水', 3),
    ]);
    await _dragSelectChars(t, '午餐面条', 0, 2);
    expect(await _selectedText(t, find.text('午餐面条')), '午餐');

    await _rightClick(t, _charRect(t, '午餐面条', 0, 2).center);
    await t.tap(_menuItem('全选'));
    await t.pumpAndSettle();

    final selected = (await _selectedText(t, find.text('第三行流水'))) ?? '';
    expect(selected, contains('第三行流水'), reason: '全选后选区扩到下面的行');
    expect(selected.length, greaterThan('午餐'.length));
    await t.pump(const Duration(seconds: 5));
    await t.pumpAndSettle();
  });

  testWidgets('拖选后按 Ctrl+C:剪贴板是选中的文字;搜索框里按 Ctrl+V 出现这段文字(FR-22)',
      (t) async {
    await _pumpRows(t, [_lunch()]);
    await _dragSelectChars(t, '午餐面条', 0, 2);
    expect(await _selectedText(t, find.text('午餐面条')), '午餐');
    // 前提检查用掉了一次复制:清空,再看 Ctrl+C 写进剪贴板的是什么。
    _clipData = null;

    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyDownEvent(LogicalKeyboardKey.keyC);
    await t.sendKeyUpEvent(LogicalKeyboardKey.keyC);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
    expect(_clipData, '午餐');

    final search = find.byType(TextField).first;
    await t.tap(search);
    await t.pump();
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyDownEvent(LogicalKeyboardKey.keyV);
    await t.sendKeyUpEvent(LogicalKeyboardKey.keyV);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
    final controller = t.widget<EditableText>(find.descendant(
        of: search, matching: find.byType(EditableText))).controller;
    expect(controller.text, '午餐');
    await t.pumpAndSettle();
  });

  testWidgets('「复制交易」:带着这一笔打开新建表单(FR-19)', (t) async {
    final lunch = _lunch();
    Object? openedWith;
    await _pumpRows(t, [lunch], onNew: (extra) => openedWith = extra);

    await _rightClick(t, t.getRect(find.text('午餐面条')).center);
    await t.tap(_menuItem('复制交易'));
    await t.pumpAndSettle();

    expect(find.text('新建表单占位'), findsOneWidget, reason: '打开的是「记一笔」的新建表单');
    expect(openedWith, same(lunch), reason: '带着这一笔');
  });
}
