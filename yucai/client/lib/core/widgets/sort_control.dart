import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:yucai_client/core/theme/app_design.dart';
import 'package:yucai_client/core/widgets/debt_list_widgets.dart';

/// F83 FR-2 排序控件的一个菜单项:一个排序字段配一个方向;[value] 归页面
/// 用来排,[label] 是菜单项和按钮面上的文字。
class SortOption<T> {
  const SortOption({required this.value, required this.label});

  final T value;
  final String label;
}

/// F83 FR-1 / FR-2 通用排序控件(账户、持仓、证券、预算、目标五张表共用),
/// 样子逐项照债务页的 [DebtSortControl]。菜单第一项恒为「默认顺序」(FR-1:
/// 选回它 = 列表现状序,各页走现在的代码路径,design ADR-1),其后按
/// [options] 给定的顺序(排序字段见 FR-2)。
///
/// **受控组件**:当前排序 [value] 由页面 State 持有,本控件只管菜单和回显。
class SortControl<T> extends StatelessWidget {
  const SortControl({
    super.key,
    required this.options,
    required this.value,
    required this.onChanged,
  });

  /// 菜单项,不含「默认顺序」;顺序就是菜单顺序。
  final List<SortOption<T>> options;

  /// 当前选中的排序;null = 默认顺序。
  final T? value;

  /// 选中一项回传它的值;选「默认顺序」回传 null。
  final ValueChanged<T?> onChanged;

  @override
  Widget build(BuildContext context) {
    // 菜单里「取消」和「值是 null 的项」拿回来的都是 null,分不开,所以菜单项
    // 一律包一层非空的对象;「默认顺序」记作包着 null 的 _Entry,排在第一。
    final entries = <_Entry<T>>[
      const _Entry(null),
      for (final o in options) _Entry(o),
    ];
    // 当前项:取 entries 里那一个对象(菜单靠它定位和高亮);没选、或值不在
    // 选项里,都算「默认顺序」。
    final index = options.indexWhere((o) => o.value == value);
    final current = index < 0 ? entries.first : entries[index + 1];
    return PopupMenuButton<_Entry<T>>(
      key: const ValueKey('sortControl'),
      tooltip: '排序',
      position: PopupMenuPosition.under,
      initialValue: current,
      onSelected: (e) => onChanged(e.option?.value),
      constraints: const BoxConstraints(minWidth: 128),
      itemBuilder: (_) => [
        for (final e in entries)
          PopupMenuItem(
            value: e,
            child: Text(
              e.option?.label ?? '默认顺序',
              style: TextStyle(
                color: e == current ? context.yucai.accent : context.yucai.fg,
                fontSize: 13,
                fontWeight: e == current ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          borderRadius: AppRadius.smBorder,
          border: Border.all(color: context.yucai.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(LucideIcons.arrowUpDown, size: 14, color: context.yucai.muted),
            const SizedBox(width: 6),
            // 当前项文案;没选时写「默认顺序」。
            Text(
              current.option?.label ?? '默认顺序',
              style: TextStyle(color: context.yucai.fg, fontSize: 13),
            ),
            const SizedBox(width: 4),
            Icon(LucideIcons.chevronDown, size: 13, color: context.yucai.muted),
          ],
        ),
      ),
    );
  }
}

/// 菜单项的值:一律是非空对象(缘由见 [SortControl]);option 为 null 表示
/// 「默认顺序」。
class _Entry<T> {
  const _Entry(this.option);

  final SortOption<T>? option;
}
