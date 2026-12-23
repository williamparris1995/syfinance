import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:yucai_client/core/theme/app_design.dart';
import 'package:yucai_client/core/widgets/field_label_tag.dart';

/// 日期选择输入框：FormField<DateTime>，点击弹出 showDatePicker。
/// 对应 Task 12 设计规范 —— 参考 AmountInput 的 FormField 风格。
/// [labelTag]：标签旁的小字标注（见 [FieldLabelTag]），不传时与原来一样。
class DatePickerInput extends FormField<DateTime> {
  DatePickerInput({
    super.key,
    required String label,
    String? labelTag,
    super.initialValue,
    super.onSaved,
    super.validator,
  }) : super(
          builder: (state) {
            return InputDecorator(
              decoration: InputDecoration(
                // labelText 与 label 不能同时给：带 labelTag 时标签换成
                // 「标签文字 + 小字」。
                labelText: labelTag == null ? label : null,
                label: labelTag == null
                    ? null
                    : FieldLabelTag(label: label, tag: labelTag),
                errorText: state.errorText,
                suffixIcon:
                    const Icon(LucideIcons.calendar, size: 18),
              ),
              child: InkWell(
                onTap: () async {
                  final picked = await showDatePicker(
                    context: state.context,
                    initialDate: state.value ?? DateTime.now(),
                    firstDate: DateTime(2000),
                    lastDate: DateTime(2100),
                  );
                  // F38:日期字段统一归一化 UTC 零点(消除本地/UTC 混用的
                  // 8 小时偏移;civil 日期全链一致)。
                  if (picked != null) {
                    state.didChange(DateTime.utc(
                        picked.year, picked.month, picked.day));
                  }
                },
                child: Text(
                  state.value == null
                      ? '请选择日期'
                      : '${state.value!.year}-${state.value!.month.toString().padLeft(2, '0')}-${state.value!.day.toString().padLeft(2, '0')}',
                  style: TextStyle(
                    // F4-P2:占位/正文色走语义令牌(FormField builder 无直接
                    // context 形参,经 state.context 取,暗色跟随主题)。
                    color: state.value == null
                        ? state.context.yucai.muted
                        : state.context.yucai.fg,
                  ),
                ),
              ),
            );
          },
        );
}
