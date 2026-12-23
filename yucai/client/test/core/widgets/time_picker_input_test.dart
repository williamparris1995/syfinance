// TimePickerInput 的「现在」钮(F81 收尾裁定⑪,2026-12-23):传了 onNow 才画;
// 点钮只调 onNow、不开时间选择器;点值文字照旧开选择器。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:yucai_client/core/widgets/time_picker_input.dart';

/// 时间框里的「现在」钮。
final _nowButton = find.descendant(
    of: find.byType(TimePickerInput), matching: find.text('现在'));

void main() {
  Future<void> pump(
    WidgetTester t, {
    VoidCallback? onNow,
    ValueChanged<TimeOfDay>? onChanged,
  }) async {
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            // 与表单里的一格差不多宽(记一笔的「交易时间」框)。
            width: 260,
            child: TimePickerInput(
              label: '交易时间',
              initialTime: const TimeOfDay(hour: 8, minute: 5),
              onNow: onNow,
              onChanged: onChanged,
            ),
          ),
        ),
      ),
    ));
    await t.pumpAndSettle();
  }

  testWidgets('传 onNow:框里有一枚「现在」钮,在时间值右边;点了调 onNow,不开时间选择器',
      (t) async {
    var calls = 0;
    await pump(t, onNow: () => calls++);

    expect(_nowButton, findsOneWidget);
    expect(find.text('08:05'), findsOneWidget, reason: '时间值照旧显示');
    final button = t.getRect(_nowButton);
    final value = t.getRect(find.text('08:05'));
    final field = t.getRect(find.byType(TimePickerInput));
    expect(button.left, greaterThan(value.right), reason: '钮在时间值的右边');
    expect(button.center.dy, moreOrLessEquals(value.center.dy, epsilon: 6),
        reason: '与时间值在同一行');
    expect(field.contains(button.topLeft) && field.contains(button.bottomRight),
        isTrue, reason: '钮画在框里');

    await t.tap(_nowButton);
    await t.pumpAndSettle();

    expect(calls, 1, reason: '点钮调 onNow');
    expect(find.byType(TimePickerDialog), findsNothing, reason: '不开选择器');
  });

  testWidgets('不传 onNow:没有「现在」钮,与原来一样', (t) async {
    await pump(t);

    expect(_nowButton, findsNothing);
    expect(find.text('08:05'), findsOneWidget);
    expect(find.byIcon(LucideIcons.clock), findsOneWidget, reason: '时钟图标照旧');
  });

  testWidgets('传了 onNow:点时间值照旧开时间选择器,确定后调 onChanged', (t) async {
    TimeOfDay? got;
    await pump(t, onNow: () {}, onChanged: (v) => got = v);

    await t.tap(find.text('08:05'));
    await t.pumpAndSettle();
    expect(find.byType(TimePickerDialog), findsOneWidget);

    await t.tap(find.text('OK'));
    await t.pumpAndSettle();

    expect(got, const TimeOfDay(hour: 8, minute: 5));
    expect(find.byType(TimePickerDialog), findsNothing);
  });
}
