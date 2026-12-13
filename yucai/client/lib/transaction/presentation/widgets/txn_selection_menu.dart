/// F81 行上的右键落在选中的文字上时弹的选区菜单(「复制」「全选」)。
///
/// 行上的右键手势在快速右键时总是赢过选区组件自己的右键处理(让位之后快速
/// 右键什么都弹不出来),所以由行菜单自己判断落点、自己弹(design ADR-10)。
/// 判断与两个动作只用框架的公开接口,都收在这个文件里;升级时先红再改。
///
/// 三条同时成立才算「落在选中的文字上」:
///  1. 选区里有「复制」这一项 —— 说明有选区(没有选区时取起止点会抛空值
///     错误,所以先看这一条);
///  2. 落点在选区起止点围成的范围里 —— 起止点是相对选区组件的本地坐标、
///     取在字的底边,换算到窗口坐标后向上各扩一个字高;
///  3. 落点的命中路径里有文字段落(选区范围里也可能有留白)。
///
/// 已知限制:跨多行的选区用的是首末两点围成的范围,中间的行有文字伸到这个
/// 范围之外时,伸出去的那部分右键出的是行菜单。
library;

import 'dart:math' as math;

import 'package:design_kit/design_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// 落点在当前选中的文字上:返回选区菜单的两项;否则 null(调用方弹行菜单)。
///
/// [rowContext] 是行内的上下文(在选区组件之下):从它向上找选区组件,两个
/// 动作也从它调用 —— 从选区组件自己的上下文调找不到这两个动作。
List<MenuItemData>? txnSelectionMenuItemsAt({
  required BuildContext rowContext,
  required Offset globalPosition,
}) {
  final state = rowContext.findAncestorStateOfType<SelectableRegionState>();
  if (state == null) return null;
  final selection = _selectionRectOf(state);
  if (selection == null || !selection.contains(globalPosition)) return null;

  final hit = HitTestResult();
  WidgetsBinding.instance.hitTestInView(
      hit, globalPosition, View.of(state.context).viewId);
  if (!hit.path.any((entry) => entry.target is RenderParagraph)) return null;

  return [
    MenuItemData(
      label: '复制',
      icon: LucideIcons.copy,
      onTap: () {
        Actions.maybeInvoke(rowContext, CopySelectionTextIntent.copy);
      },
    ),
    MenuItemData(
      label: '全选',
      icon: LucideIcons.textSelect,
      onTap: () {
        Actions.maybeInvoke(
            rowContext, const SelectAllTextIntent(SelectionChangedCause.toolbar));
      },
    ),
  ];
}

/// 当前选区在窗口坐标里围成的范围;没有选区时 null。
Rect? _selectionRectOf(SelectableRegionState state) {
  if (!state.contextMenuButtonItems
      .any((item) => item.type == ContextMenuButtonType.copy)) {
    return null;
  }
  final box = state.context.findRenderObject() as RenderBox;
  final endpoints = state.selectionEndpoints;
  final start = box.localToGlobal(endpoints.first.point);
  final end = box.localToGlobal(endpoints.last.point);
  return Rect.fromLTRB(
    math.min(start.dx, end.dx),
    math.min(start.dy - state.startGlyphHeight, end.dy - state.endGlyphHeight),
    math.max(start.dx, end.dx),
    math.max(start.dy, end.dy),
  );
}
