// F82 账户页接线(spec 的 FR-1、FR-7、FR-8、FR-10、FR-11、FR-18;design L10
// 「账户」一行、ADR-15)。
//
// 挂法照 accounts_page_test.dart:真页面 + 真 bloc + 用例替身。字体用应用的真
// 字体(共用助手的 loadAppFont),拖选的按下点才落在真应用里的位置上。
import 'package:dartz/dartz.dart' as dartz;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';

import 'package:yucai_client/account/domain/entities/account_entity.dart';
import 'package:yucai_client/account/domain/usecases/create_account_usecase.dart';
import 'package:yucai_client/account/domain/usecases/delete_account_usecase.dart';
import 'package:yucai_client/account/domain/usecases/get_account_usecase.dart';
import 'package:yucai_client/account/domain/usecases/list_accounts_usecase.dart';
import 'package:yucai_client/account/domain/usecases/update_account_usecase.dart';
import 'package:yucai_client/account/domain/value_objects.dart';
import 'package:yucai_client/account/presentation/bloc/account_bloc.dart';
import 'package:yucai_client/account/presentation/pages/accounts_page.dart';
import 'package:yucai_client/core/data_refresh.dart';
import 'package:yucai_client/core/selection/page_text_selection.dart';
import 'package:yucai_client/core/theme/app_theme.dart';
import 'package:yucai_client/currency/presentation/bloc/currency_bloc.dart';
import 'package:yucai_client/currency/presentation/bloc/currency_state.dart';

import '../../../core/selection/selection_test_support.dart';

class _MockList extends Mock implements ListAccountsUseCase {}
class _MockCreate extends Mock implements CreateAccountUseCase {}
class _MockDelete extends Mock implements DeleteAccountUseCase {}
class _MockGet extends Mock implements GetAccountUseCase {}
class _MockUpdate extends Mock implements UpdateAccountUseCase {}

/// 持着固定状态的货币 bloc 替身(页面要 watch 它)。
class _FakeCurrencyBloc extends Fake implements CurrencyBloc {
  _FakeCurrencyBloc(this._state);
  final CurrencyState _state;
  @override
  CurrencyState get state => _state;
  @override
  Stream<CurrencyState> get stream => Stream.value(_state);
}

/// 储蓄账户 [name],[bal] 分。
Account _savings(String id, String name, {int bal = 1200000}) => Account(
      id: id,
      name: name,
      accountType: AccountType.asset,
      category: AccountCategory.savings,
      currencyCode: 'CNY',
      initialBalanceCents: 0,
      currentBalanceCents: bal,
      ownership: Ownership.personal,
      status: AccountStatus.active,
    );

/// 信用卡:欠款 3,000、额度 5,000,带开户行和卡号尾号(卡片副行有内容)。
Account _card() => const Account(
      id: 'c1',
      name: '招行信用卡',
      accountType: AccountType.liability,
      category: AccountCategory.creditCard,
      currencyCode: 'CNY',
      institution: '招商银行',
      cardNumberTail: '2840',
      initialBalanceCents: 0,
      currentBalanceCents: 300000,
      ownership: Ownership.personal,
      status: AccountStatus.active,
      creditLimitCents: 500000,
      creditBillingDay: 5,
      creditRepaymentDay: 25,
    );

/// 推上账户页:窗口 [window](缺省桌面宽度,账户卡是完整卡),等它建完。
Future<void> _pumpPage(
  WidgetTester t,
  List<Account> accounts, {
  Size window = const Size(1400, 1000),
}) async {
  t.view.physicalSize = window;
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.resetPhysicalSize);
  installClipboardMock(t);
  resumeLifecycle(t);

  final listUc = _MockList();
  when(() => listUc.call()).thenAnswer((_) async => dartz.Right(accounts));
  // 用应用的主题:字体、字号与真应用相同,拖选的几何才对得上。
  await t.pumpWidget(MaterialApp(
    theme: AppTheme.light(),
    home: MultiBlocProvider(
      providers: [
        BlocProvider<AccountBloc>(
          create: (_) => AccountBloc(
              listUc, _MockCreate(), _MockDelete(), _MockGet(), _MockUpdate()),
        ),
        BlocProvider<CurrencyBloc>.value(
            value: _FakeCurrencyBloc(const CurrencyState())),
      ],
      child: const AccountsPage(),
    ),
  ));
  await t.pumpAndSettle();
}

/// 账户卡的名字那一格的文字。
Finder _name(Account a) => find.text(a.name);

/// 剪贴板的文字里,以「账户」加序号加一个空格开头的那几行:账户卡(整页全选时
/// 数得出选到了几张卡)。
Iterable<String> _cardNumbers(String copied) => RegExp(
      r'^账户(\d+) ',
      multiLine: true,
    )
        .allMatches(copied)
        .map((RegExpMatch m) => m.group(1)!);

/// 选区菜单:[selectAllLabel] 的全选一项和「复制」;没有账户卡的菜单。
void _expectSelectionMenu(String selectAllLabel) {
  expect(find.text('复制'), findsOneWidget);
  expect(find.text(selectAllLabel), findsOneWidget);
  expect(find.text('账户详情'), findsNothing,
      reason: '点在选中的文字上,弹的是选区菜单');
  expect(find.text('记一笔'), findsNothing);
}

void main() {
  setUpAll(loadAppFont);

  setUp(() {
    // 本页 initState 订阅 DataRefreshNotifier(交易跨 branch 变更后重拉)。
    GetIt.instance.registerLazySingleton<DataRefreshNotifier>(
        DataRefreshNotifier.new);
  });

  tearDown(GetIt.instance.reset);

  testWidgets('列表页上拖选一个格:七个字成为选区(FR-1)', (t) async {
    final Account a = _savings('a1', '招商银行信用卡');
    await _pumpPage(t, <Account>[a]);
    expect(find.byType(PageTextSelection), findsOneWidget,
        reason: '页身接在页面级组件上');
    await markClipboard();

    await dragSelectText(t, _name(a));
    await pressCtrlC(t);

    expect(lastCopied, '招商银行信用卡');
  });

  testWidgets('账户卡:右键落在选中的文字上出选区菜单,没有「账户详情」「记一笔」(FR-7)',
      (t) async {
    final Account a = _card();
    await _pumpPage(t, <Account>[a]);
    final PageSelectionController c = pageControllerOf(t);
    // 只选名字的前两个字。
    await dragSelectPoints(
        t,
        charPointAt(t, _name(a), 0, fx: 0.2),
        charPointAt(t, _name(a), 1, fx: 0.8));
    await markClipboard();

    await rightClickAt(t, pointOnSelected(c, '招行'));

    _expectSelectionMenu('全选');
    await t.tap(find.text('复制'));
    await t.pumpAndSettle();

    expect(lastCopied, '招行');
  });

  testWidgets('账户卡上没有选区:出「账户详情」「记一笔」(FR-8)', (t) async {
    final Account a = _card();
    await _pumpPage(t, <Account>[a]);

    await rightClickAt(t, t.getCenter(_name(a)));

    expect(find.text('账户详情'), findsOneWidget);
    expect(find.text('记一笔'), findsOneWidget);
    expect(find.text('复制'), findsNothing);
  });

  testWidgets('整页一次构建的页面:全选选到 10 张卡,复制后 10 行是账户(FR-10)',
      (t) async {
    await _pumpPage(t, <Account>[
      for (var i = 1; i <= 10; i++) _savings('a$i', '账户$i', bal: 100000 * i),
    ]);
    await markClipboard();

    await selectAllFromController(t);
    await pressCtrlC(t);

    final String copied = lastCopied!;
    expect(_cardNumbers(copied), unorderedEquals(<String>[
      for (var i = 1; i <= 10; i++) '$i',
    ]));
    // 横向分类条是滚动区,里面套了登记处:标签与计数各是一格。
    expect(copied, contains('全部\t10\t储蓄\t10\t'));
    // 搜索框的占位提示不在里面:输入框不参与选字。
    expect(copied, isNot(contains('搜索账户名')));
  });

  testWidgets('账户卡,拖选后右键:菜单里写「全选」(FR-11)', (t) async {
    final Account a = _card();
    await _pumpPage(t, <Account>[a]);
    final PageSelectionController c = pageControllerOf(t);
    await dragSelectPoints(
        t,
        charPointAt(t, _name(a), 0, fx: 0.2),
        charPointAt(t, _name(a), 1, fx: 0.8));

    await rightClickAt(t, pointOnSelected(c, '招行'));

    // 一次性构建的页面不带范围说明:不是「全选已加载的 N 张」。
    _expectSelectionMenu('全选');
    expect(find.textContaining('全选已加载'), findsNothing);
  });

  testWidgets('账户卡整张选中:复制成一行,图标圈不在里面', (t) async {
    final Account a = _card();
    await _pumpPage(t, <Account>[a]);
    await markClipboard();

    // 从名字的第一个字拖到操作栏最后一项「更多」的最后一个字。
    await dragSelectPoints(
        t,
        charPointAt(t, _name(a), 0, fx: 0.2),
        bottomRightOf(t, find.text('更多')),
        steps: 150);
    await pressCtrlC(t);

    final String copied = lastCopied!;
    // 名字和副行是一个格(空格连接),与右边的欠款是一个格;操作栏的五项都在。
    expect(copied,
        '招行信用卡 招商银行 · 尾号 2840\t当前欠款 ¥3,000.00\t额度 ¥5,000.00 · 账单5日 / 还款25日\t'
        '已用 ¥3,000.00 / ¥5,000.00\t60.0%\t详情\t编辑\t记账\t还款\t更多',
        reason: '一张卡复制出来占一行,格与格之间是制表符');
    // 分类图标是图标字体里的字(私有区码位):一个都没有。
    expect(RegExp(r'[\uE000-\uF8FF]').hasMatch(copied), isFalse);
  });

  testWidgets('手机宽度的账户卡也复制成一行', (t) async {
    final Account a = _card();
    await _pumpPage(t, <Account>[a], window: const Size(500, 1200));
    await markClipboard();

    // 紧凑卡没有操作栏:从名字的第一个字拖到卡片下半部分靠右的地方。
    final Rect name = t.getRect(_name(a));
    await dragSelectPoints(
        t,
        charPointAt(t, _name(a), 0, fx: 0.2),
        Offset(name.left + 240, name.bottom + 150),
        steps: 150);
    await pressCtrlC(t);

    expect(lastCopied,
        '招行信用卡 招商银行 · 尾号 2840\t当前欠款 ¥3,000.00\t额度 ¥5,000.00 · 账单5日 / 还款25日');
  });

  testWidgets('搜索框里选字:页面上没有选区(FR-18)', (t) async {
    await _pumpPage(t, <Account>[_card()]);
    final PageSelectionController c = pageControllerOf(t);
    final Finder search = find.byType(TextField);
    expect(search, findsOneWidget, reason: '夹具前提:页面上只有搜索框一个输入框');

    await t.enterText(search, '招行');
    await pressCtrlA(t);

    expect(
        t.widget<EditableText>(find.byType(EditableText)).controller.selection,
        const TextSelection(baseOffset: 0, extentOffset: 2),
        reason: '夹具前提:搜索框里的字全选了');
    expect(c.hasSelection, isFalse, reason: '页面上没有选区');
  });
  // 走查(spec FR-1「页身能拖选并复制」):共用助手的量法。
  testWidgets('F82 页身能拖选并复制(FR-1)', (t) async {
    await _pumpPage(t, <Account>[_savings('a1', '招商银行储蓄')]);
    await expectPageBodySelectable(t, '招商银行储蓄');
  });

  // 空状态的列表也套着登记处(design L10「账户」一行):上下两行各是一行,拖选跨过
  // 两行时复制出来中间是换行,不是连成一串(FR-5)。
  testWidgets('空状态:从第一行拖到第二行,复制出来是两行(FR-5)', (t) async {
    await _pumpPage(t, <Account>[]);
    expect(find.text('还没有账户'), findsOneWidget, reason: '夹具前提:空状态');
    final Rect first = t.getRect(find.text('还没有账户'));
    final Rect second = t.getRect(find.text('点击右上角「新建账户」开始记录'));

    await markClipboard();
    await dragSelectPoints(
        t, Offset(first.left + 1, first.center.dy), Offset(second.right - 1, second.center.dy));
    await pressCtrlC(t);
    expect(lastCopied, '还没有账户\n点击右上角「新建账户」开始记录',
        reason: '上下相接的两行,行间是换行');
  });

}
