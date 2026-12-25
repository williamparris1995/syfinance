import 'dart:math' as math;

import 'package:design_kit/design_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yucai_client/core/theme/app_design.dart';

/// WCAG 2.x 的相对亮度(sRGB)。
double _luminance(Color c) {
  double lin(double s) => s <= 0.03928
      ? s / 12.92
      : math.pow((s + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b);
}

/// WCAG 2.x 的对比度:亮的加 0.05 除以暗的加 0.05。
double _contrast(Color a, Color b) {
  final la = _luminance(a), lb = _luminance(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

/// 文字对比度的线(WCAG 2.x AA)。
const _line = 4.5;

void main() {
  final t = YucaiTheme.light();

  test('对比度的算法与线:黑白 21;旧的次要文字压次级底 4.34 判不到线,新的 4.94 判过线',
      () {
    expect(_contrast(const Color(0xFFFFFFFF), const Color(0xFF000000)),
        closeTo(21, 0.01));
    expect(_contrast(const Color(0xFF64748B), const Color(0xFFF1F5F9)),
        closeTo(4.34, 0.01));
    expect(_contrast(const Color(0xFF5D6B80), const Color(0xFFF1F5F9)),
        closeTo(4.94, 0.01));
    expect(_contrast(const Color(0xFF64748B), const Color(0xFFF1F5F9)) < _line,
        isTrue);
    expect(_contrast(const Color(0xFF5D6B80), const Color(0xFFF1F5F9)) < _line,
        isFalse);
  });

  test('浅色主题的文字对底色都到 4.5 比 1(F85)', () {
    // 钉 20 对:三个绿各压四种底色(12),白字压绿底(1),次要文字压四种底色(4),
    // 侧栏文字压两种底色(2),侧栏选中文字(1)。红字、警示橙、信息蓝在浅色下
    // 还不到线,是 F85 的范围外,不在这里钉。
    final checked = <String>[];
    final below = <String>[];
    void check(String label, Color fg, Color bg) {
      checked.add(label);
      final ratio = _contrast(fg, bg);
      if (ratio < _line) below.add('$label ${ratio.toStringAsFixed(2)}');
    }

    final grounds = <(String, Color)>[
      ('surface', t.surface),
      ('bg', t.bg),
      ('surfaceAlt', t.surfaceAlt),
      ('accentSoft', t.accentSoft),
    ];
    for (final (name, green) in [
      ('accent', t.accent),
      ('positive', t.positive),
      ('accentDeep', t.accentDeep),
    ]) {
      for (final (ground, bg) in grounds) {
        check('$name on $ground', green, bg);
      }
    }
    check('onAccent on accent', t.onAccent, t.accent);
    for (final (ground, bg) in grounds) {
      check('muted on $ground', t.muted, bg);
    }
    check('sidebarFg on sidebarBg', t.sidebarFg, t.sidebarBg);
    check('sidebarFg on sidebarHover', t.sidebarFg, t.sidebarHover);
    check('sidebarActiveFg on sidebarActiveBg', t.sidebarActiveFg,
        t.sidebarActiveBg);

    expect(checked, hasLength(20));
    expect(below, isEmpty,
        reason: '浅色主题下文字对比度不到 $_line 比 1 的组合:\n${below.join('\n')}');
  });

  test('过渡期静态色与设计包兜底值跟浅色令牌同值(F85)', () {
    expect(AppColors.accent, t.accent);
    expect(AppColors.accentHover, t.accentDeep);
    expect(AppColors.positive, t.positive);
    expect(AppColors.muted, t.muted);
    expect(DesignTokens.light.accent, t.accent);
    expect(DesignTokens.light.positive, t.positive);
    expect(DesignTokens.light.muted, t.muted);
  });

  test('固定深色面上取暗色主题的绿与灰,对比度都到 4.5 比 1(F85)', () {
    // 报表提示框、负债大卡、还款预览卡是两个主题一致的固定深色面,面上的绿字与
    // 灰字恒取暗色主题的令牌(亮色主题的绿与灰压在这些底上不到线)。趋势胶囊的
    // 底是绿的两成叠在大卡上。
    final d = YucaiTheme.dark();
    final surfaces = <(String, Color)>[
      ('提示框', const Color(0xFF0E1219)),
      ('负债大卡 1', const Color(0xFF1F2126)),
      ('负债大卡 2', const Color(0xFF24201A)),
      ('负债大卡 3', const Color(0xFF1C1E21)),
      ('预览卡 1', const Color(0xFF1F2228)),
      ('预览卡 2', const Color(0xFF262A31)),
    ];
    final checked = <String>[];
    final below = <String>[];
    void check(String label, Color fg, Color bg) {
      checked.add(label);
      final ratio = _contrast(fg, bg);
      if (ratio < _line) below.add('$label ${ratio.toStringAsFixed(2)}');
    }

    for (final (name, bg) in surfaces) {
      check('positive on $name', d.positive, bg);
      check('muted on $name', d.muted, bg);
      final pill = Color.alphaBlend(d.positive.withValues(alpha: 0.20), bg);
      check('positive on pill over $name', d.positive, pill);
    }

    expect(checked, hasLength(18));
    expect(below, isEmpty,
        reason: '固定深色面下文字对比度不到 $_line 比 1 的组合:\n${below.join('\n')}');
  });
}
