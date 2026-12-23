// TimePickerInput(F81 收尾裁定⑫,2026-12-23):时间框里只有值和时钟图标,没有
// 「现在」钮——用户裁定「现在」不放输入框里面,它在记一笔表单「交易详情」
// 标题行的右端(见 transaction_form_page_test.dart)。点值文字照旧开选择器。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:yucai_client/core/widgets/time_picker_input.dart';

void main() {
  Future<void> pump(WidgetTester t, {ValueChanged<TimeOfDay>? onChanged}) async {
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
              onChanged: onChanged,
            ),
          ),
        ),
      ),
    ));
    await t.pumpAndSettle();
  }

  testWidgets('框里只有时间值和时钟图标,没有「现在」钮', (t) async {
    await pump(t);

    expect(find.text('08:05'), findsOneWidget);
    expect(find.byIcon(LucideIcons.clock), findsOneWidget, reason: '时钟图标照旧');
    expect(find.text('现在'), findsNothing, reason: '「现在」不放输入框里面');
  });

  testWidgets('点时间值开时间选择器,确定后调 onChanged', (t) async {
    TimeOfDay? got;
    await pump(t, onChanged: (v) => got = v);

    await t.tap(find.text('08:05'));
    await t.pumpAndSettle();
    expect(find.byType(TimePickerDialog), findsOneWidget);

    await t.tap(find.text('OK'));
    await t.pumpAndSettle();

    expect(got, const TimeOfDay(hour: 8, minute: 5));
    expect(find.byType(TimePickerDialog), findsNothing);
  });
}
