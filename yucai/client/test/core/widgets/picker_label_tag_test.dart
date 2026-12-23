// F81 收尾裁定③(2026-12-23):输入框标签旁的小字标注。DatePickerInput 与
// TimePickerInput 带上 labelTag 时,标签换成「标签文字 + 一枚小字」
// (FieldLabelTag);不带时与原来一样。用在复制交易的表单上标「取当前」——
// 页面层的用例在 transaction_form_page_test.dart 的「复制交易」组。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:yucai_client/core/theme/app_design.dart';
import 'package:yucai_client/core/widgets/date_picker_input.dart';
import 'package:yucai_client/core/widgets/field_label_tag.dart';
import 'package:yucai_client/core/widgets/time_picker_input.dart';

typedef Pump = Future<void> Function(WidgetTester t,
    {String? labelTag, ThemeData? theme});

void main() {
  Future<void> pumpDate(WidgetTester t,
      {String? labelTag, ThemeData? theme}) async {
    await t.pumpWidget(MaterialApp(
      theme: theme,
      home: Scaffold(
        body: Form(
          child: DatePickerInput(
            label: '交易日期',
            labelTag: labelTag,
            initialValue: DateTime.utc(2026, 8, 1),
          ),
        ),
      ),
    ));
    await t.pumpAndSettle();
  }

  Future<void> pumpTime(WidgetTester t,
      {String? labelTag, ThemeData? theme}) async {
    await t.pumpWidget(MaterialApp(
      theme: theme,
      home: Scaffold(
        body: TimePickerInput(
          label: '交易时间',
          labelTag: labelTag,
          initialTime: const TimeOfDay(hour: 8, minute: 5),
        ),
      ),
    ));
    await t.pumpAndSettle();
  }

  InputDecoration decorationOf(WidgetTester t) =>
      t.widget<InputDecorator>(find.byType(InputDecorator)).decoration;

  final pickers = <String, ({String label, Pump pump})>{
    'DatePickerInput': (label: '交易日期', pump: pumpDate),
    'TimePickerInput': (label: '交易时间', pump: pumpTime),
  };

  for (final e in pickers.entries) {
    final name = e.key;
    final label = e.value.label;
    final pump = e.value.pump;
    group(name, () {
      testWidgets('带 labelTag:标签旁有一枚「取当前」小字,是标签的一部分', (t) async {
        await pump(t, labelTag: '取当前');
        expect(find.text(label), findsOneWidget, reason: '标签文字照旧');
        expect(find.text('取当前'), findsOneWidget);

        // 小字在标签里,不是字段下面的帮助文字。
        final d = decorationOf(t);
        expect(
          d.label,
          isA<FieldLabelTag>()
              .having((FieldLabelTag w) => w.label, 'label', label)
              .having((FieldLabelTag w) => w.tag, 'tag', '取当前'),
        );
        expect(d.labelText, isNull);
        expect(d.helperText, isNull);
      });

      testWidgets('带 labelTag:小字是小号、加粗、强调色', (t) async {
        await pump(t, labelTag: '取当前');
        final style = t.widget<Text>(find.text('取当前')).style!;
        expect(style.fontSize, 11);
        expect(style.fontWeight, FontWeight.w700);
        expect(style.color, YucaiTheme.light().accentDeep);
      });

      testWidgets('带 labelTag,深色主题:小字用强调色(照原型登记)', (t) async {
        await pump(
          t,
          labelTag: '取当前',
          theme: ThemeData(
              brightness: Brightness.dark, extensions: [YucaiTheme.dark()]),
        );
        final style = t.widget<Text>(find.text('取当前')).style!;
        expect(style.color, YucaiTheme.dark().accent);
      });

      testWidgets('不带 labelTag:与原来一样,只有标签', (t) async {
        await pump(t);
        expect(find.text(label), findsOneWidget);
        expect(find.text('取当前'), findsNothing);
        final d = decorationOf(t);
        expect(d.labelText, label);
        expect(d.label, isNull);
      });
    });
  }
}
