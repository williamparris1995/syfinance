// F77 右键场景菜单宽度兜底(客户端任务 7 说明行触发):
//   ① 17 个汉字的说明行 —— 菜单宽 336(56 一档进位),不报布局溢出
//      (改动前上限 280,项内预算 256,内容 256.2 溢出 0.2px);
//   ② 远超上限的标签(30 字)—— 以省略号截断,不报布局溢出(兜底);
//   ③ 短文案菜单 —— 宽度与放宽上限前逐位相同(仍 112,宽度由内容决定)。
// 写法照客户端 test/core/widgets/context_menu_region_test.dart(真实右键手势)。
// 组件包不进宿主常量(ADR-007):说明行文案作为测试字面量自带。
import 'package:flutter/gestures.dart' show PointerDeviceKind, kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:design_kit/design_kit.dart';

/// F77 客户端「登录在线不支持撤销提前结清」说明行,17 个汉字。
const _note = '登录在线模式下暂不支持撤销提前结清';

/// 30 个汉字的超长标签(远超任何合理菜单宽)。
const _longLabel = '一二三四五六七八九十一二三四五六七八九十一二三四五六七八九十';

Future<void> _rightClick(WidgetTester tester, Finder target) async {
  final gesture = await tester.startGesture(
    tester.getCenter(target),
    kind: PointerDeviceKind.mouse,
    buttons: kSecondaryButton,
  );
  await gesture.up();
  await tester.pump();
  await tester.pumpAndSettle();
}

Future<void> _pumpMenu(WidgetTester tester, List<MenuItemData> items) async {
  tester.view.physicalSize = const Size(800, 600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: Center(
        child: ContextMenuRegion(
          items: items,
          child: const Padding(
              padding: EdgeInsets.all(24), child: Text('目标面')),
        ),
      ),
    ),
  ));
  await _rightClick(tester, find.text('目标面'));
}

/// 菜单内容宽:showMenu 弹层内部 `IntrinsicWidth(stepWidth: 56)` 的盒宽
/// (56 一档进位、受 constraints 上下限钳制后的宽度)。
double _menuWidth(WidgetTester tester) =>
    tester.getRect(find.byType(IntrinsicWidth).first).width;

void main() {
  testWidgets('17 字说明行:菜单宽 336,不报布局溢出', (tester) async {
    await _pumpMenu(tester, [
      const MenuItemData(label: '编辑', icon: Icons.edit),
      const MenuItemData(
          label: '删除', icon: Icons.delete_outlined, destructive: true),
      const MenuItemData(label: _note, icon: Icons.info, enabled: false),
      const MenuItemData(label: '复制备注', icon: Icons.copy),
    ]);

    // 文字完整在列(287 的文字预算 ≥ 17 字自然宽 231.2,不触省略号)。
    expect(find.text(_note), findsOneWidget);
    // 17 字说明行内容 280.2 → 56 一档进位 → 336(改动前 280 封顶,溢出)。
    expect(_menuWidth(tester), closeTo(336, 0.01));
  });

  testWidgets('超长标签(30 字):以省略号截断,不报布局溢出', (tester) async {
    await _pumpMenu(tester, [
      const MenuItemData(label: _longLabel, icon: Icons.info),
    ]);

    // 菜单到放宽后的上限 336;文字被 Expanded 收进 287 的剩余预算。
    expect(_menuWidth(tester), closeTo(336, 0.01));
    // 兜底契约:单行 + 省略号 —— 以后更长的标签截断显示而非布局溢出。
    final text = tester.widget<Text>(find.text(_longLabel));
    expect(text.maxLines, 1);
    expect(text.overflow, TextOverflow.ellipsis);
  });

  testWidgets('短文案菜单:宽度与放宽上限前相同(仍 112)', (tester) async {
    await _pumpMenu(tester, [
      const MenuItemData(label: '编辑', icon: Icons.edit),
      const MenuItemData(
          label: '删除', icon: Icons.delete_outlined, destructive: true),
      const MenuItemData(label: '复制备注', icon: Icons.copy),
    ]);

    // 最宽项「复制备注」远低于下限 → 菜单取下限 112(放宽上限只影响
    // 超过原 280 的长项;短菜单宽度由内容决定,逐位不变)。
    expect(_menuWidth(tester), closeTo(112, 0.01));
  });
}
