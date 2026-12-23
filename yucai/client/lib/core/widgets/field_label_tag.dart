import 'package:flutter/material.dart';

import 'package:yucai_client/core/theme/app_design.dart';

/// 输入框标签旁的小字标注，给 [InputDecoration.label] 用。
///
/// [InputDecoration] 的 `labelText` 只能是一段文字。要像原型那样在标签旁
/// 再标一枚小字（复制交易表单的「取当前」，F81 收尾裁定③），就把标签换成
/// 这个部件：标签文字照旧，后面跟一枚小号、加粗、强调色的小字；标签浮到
/// 输入框上沿或缩回框里，小字都跟着走。
///
/// 取色照原型 v26 的登记（`.tl-now-tag`）：浅色主题用 [YucaiTheme.accentDeep]，
/// 深色主题用 [YucaiTheme.accent]。
class FieldLabelTag extends StatelessWidget {
  const FieldLabelTag({super.key, required this.label, required this.tag});

  final String label;

  final String tag;

  @override
  Widget build(BuildContext context) {
    final t = context.yucai;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label),
        const SizedBox(width: AppSpacing.xs),
        Text(
          tag,
          style: TextStyle(
            color: isDark ? t.accent : t.accentDeep,
            fontSize: 11,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}
