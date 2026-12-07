// F75 独立还款日:借款与借出款两张表单共用的还款日输入框,以及输入框下方的
// 提示文字。
//
// 期望文案与日期按 design.md 的 L4 状态表手写,不经被测函数推导。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:yucai_client/debt/domain/repayment_day.dart';
import 'package:yucai_client/debt/presentation/widgets/repayment_day_field.dart';

Widget _wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

/// 能从测试里看到「还有没有监听者」的控制器(hasListeners 是受保护成员,
/// 只能在子类的实例成员里读)。
class _ProbeController extends TextEditingController {
  _ProbeController({String text = ''}) : super(text: text);

  bool get listened => hasListeners;
}

void main() {
  const decoration = InputDecoration(suffixText: '日');
  final field = find.byKey(const ValueKey('repaymentDayField'));

  testWidgets('显示后缀「日」,数字键盘', (t) async {
    final ctrl = TextEditingController(text: '10');
    await t.pumpWidget(_wrap(
        RepaymentDayField(controller: ctrl, decoration: decoration)));
    final widget = t.widget<TextField>(
        find.descendant(of: field, matching: find.byType(TextField)));
    expect(widget.keyboardType, TextInputType.number);
    expect(widget.decoration!.suffixText, '日');
    expect(find.text('10'), findsOneWidget);
    expect(find.text(kRepaymentDayError), findsNothing);
  });

  testWidgets('enabled 为假时不能输入', (t) async {
    final ctrl = TextEditingController(text: '10');
    await t.pumpWidget(_wrap(RepaymentDayField(
        controller: ctrl, decoration: decoration, enabled: false)));
    await t.enterText(field, '15');
    await t.pump();
    expect(ctrl.text, '10');
  });

  testWidgets('不合法时输入框下方显示红字;改合法后消失', (t) async {
    final ctrl = TextEditingController(text: '32');
    await t.pumpWidget(_wrap(
        RepaymentDayField(controller: ctrl, decoration: decoration)));
    expect(find.text(kRepaymentDayError), findsOneWidget);
    await t.enterText(field, '15');
    await t.pump();
    expect(find.text(kRepaymentDayError), findsNothing);
  });

  testWidgets('换控制器后红字跟着新控制器走;旧控制器的监听已摘掉', (t) async {
    final first = _ProbeController(text: '32');
    final second = _ProbeController();
    addTearDown(() {
      first.dispose();
      second.dispose();
    });
    await t.pumpWidget(_wrap(
        RepaymentDayField(controller: first, decoration: decoration)));
    expect(find.text(kRepaymentDayError), findsOneWidget);

    await t.pumpWidget(_wrap(
        RepaymentDayField(controller: second, decoration: decoration)));
    await t.pump();
    expect(find.text(kRepaymentDayError), findsNothing,
        reason: '新控制器是空的,不该沿用旧控制器的红字');

    await t.enterText(field, '0');
    await t.pump();
    expect(find.text(kRepaymentDayError), findsOneWidget);

    // 旧控制器上的监听已经摘掉;红字只看新控制器。
    expect(first.listened, isFalse);
    expect(second.listened, isTrue);
    first.text = '32';
    second.text = '15';
    await t.pump();
    expect(find.text(kRepaymentDayError), findsNothing);
  });

  test('repaymentDayHint:各状态', () {
    expect(repaymentDayHint(text: '', startLabel: '起始日'), '留空则跟起始日同一天');
    expect(
        repaymentDayHint(
            text: '10',
            startLabel: '起始日',
            startDate: DateTime.utc(2026, 12, 5)),
        '首期 2027-01-10 · 每月 10 日');
    expect(repaymentDayHint(text: '10', startLabel: '起始日'), '每月 10 日');
    expect(
        repaymentDayHint(
            text: '31',
            startLabel: '起始日',
            startDate: DateTime.utc(2027, 1, 15)),
        '短月自动落在月末');
    expect(repaymentDayHint(text: '32', startLabel: '起始日'), '');
    // 借出款表单里起始日叫「借出日」。
    expect(repaymentDayHint(text: '', startLabel: '借出日'), '留空则跟借出日同一天');
    // 每 3 个月一笔:首期在起始月加 3 个月的还款日。
    expect(
        repaymentDayHint(
            text: '10',
            startLabel: '起始日',
            startDate: DateTime.utc(2026, 12, 5),
            interval: 3),
        '首期 2027-03-10 · 每月 10 日');
  });

  test('登录在线的原因句', () {
    expect(kRepaymentDayOnlineNote, '登录在线模式下暂不支持设置还款日');
  });
}
