# F85 浅色主题文字对比度（绿字与次要文字各深一档） — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use sydusx-subagent-driven-development or sydusx-executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

依据:[spec.md](spec.md)、[design.md](design.md)(2026-12-24 用户批准)、[feature.md](feature.md)。工作树 `.claude/worktrees/r25-f85`,分支 `feature/r25-f85`,从本地 `main`(386734e3)开;路径相对于 `yucai/client/`,另有注明的除外;行号是改动前的。

**Goal:** 浅色主题的绿换成 `#047857`、次要文字换成 `#5D6B80`,让五处文字对比度不到 4.5 比 1 的地方都到线;加一条守卫测试;设计源与原型套件的样式表同步。深色主题、页面代码不动。

**Architecture:** 只改色值,不新增令牌。`YucaiTheme.light()` 的四个值一改,`AppTheme.light()` 派生的 Material 主题和映射进设计包的 `DesignTokens` 自己跟着变;同组的两处副本(过渡期的 `AppColors`、设计包的兜底值 `DesignTokens.light`)手工同步。守卫测试从 `YucaiTheme.light()` 取色算 WCAG 对比度(design ADR-1 到 ADR-7)。

**Tech Stack:** Flutter 3.44、flutter_test;真壳端到端 integration_test(金图);Pillow 比像素。

**Spec:** [spec.md](spec.md)(MODIFIED「浅色主题的色值」、FR-1、FR-2、NFR-1);做法与取值见 [design.md](design.md) 的 ADR-1 到 ADR-7。

## Scope check

只涉及 Flutter 客户端主题层的一个文件、设计包的一个文件、六个测试文件、三张金图,加两份文档(设计源、原型套件样式表);服务端零改动、协议不动、没有数据库变化、不涉及服务与对外接口。五个任务前后依赖同一组值,按顺序做,不拆成多份计划。

## Global Constraints

每个任务都隐含遵守:

- **只改色值,页面代码不动**:`git diff --stat main -- lib/` 只有 `lib/core/theme/app_design.dart`;`yucai/packages/design_kit/` 只动 `lib/src/design_tokens.dart` 里 `DesignTokens.light` 的三个值。
- **取值逐字**:浅色的 `accent`、`positive` = `#047857`;`muted`、`sidebarFg` = `#5D6B80`。`accentDeep`、`sidebarActiveFg`、`AppColors.accentHover` 保持 `#047857`;`AppColors` 的 accent、positive、muted 与 `DesignTokens.light` 的 accent、positive、muted 跟浅色令牌同值。深色主题(`YucaiTheme.dark()`、`AppColors.sidebar*`)一个值不动。
- **守卫测试**:从 `YucaiTheme.light()` 取色,按 WCAG 2.x 算(相对亮度的拐点 0.03928,除数 12.92 与 1.055、指数 2.4;对比度 = 亮的加 0.05 除以暗的加 0.05),线是 4.5;钉 20 对组合(见任务 1);红字、警示橙、信息蓝不钉。
- **不碰真库**:真壳端到端一律带 `--dart-define=YUCAI_DB_FILE=yucai_test.db`,用内层命令 `flutter test <文件> -d windows --no-pub …`,不经 `make client-e2e`;同一时间同一棵树只跑一个 flutter 命令;工作树里一律带 `--no-pub`。主检出的开发版应用可以开着,别去停它,也别动安装版。
- **注释用中文**,密度照周围,带 `F85` 标记。
- **行尾**:`app_design.dart`、`design_tokens.dart` 和五个要改的测试文件都是 CRLF;`design-output-v2/ab/assets/theme.css` 与 `docs/sydusx/products/yucai-client/design-v2.md` 是 LF。改动先试 Edit(单行锚点),匹配不到就用落盘的 Python 脚本按字节改、保持原行尾。别 `sed -i`;含中文或反斜杠的脚本用写文件的方式落盘。新文件用 LF。
- **提交**:只 `git add` 点名的路径;工作树里 `linux/`、`macos/`、`windows/` 下显示已修改的 7 个生成文件永远不暂存;不推送。主检出里的 F85 文档和三处名册是未提交的改动,不在工作树里,别在工作树里重写。多步 git 写成带 `set -euo pipefail` 的脚本,一次绝对 `cd`。
- **质量门**(任务 0 量基线、记进台账;任务 4 对照):全量 `flutter test` 不新增失败(上一轮在本地 main 上记的是 `+4239 ~1 −3`,三条存量红都在 `test/assistant/data/tools/`;工作树里缺引擎资产,真引擎冒烟测试会跳过);`dart analyze` 468 条 = 409 info + 39 warning + 20 error,三级逐消息不升,解析出的条数等于尾行总数;设计包测试全过(上一轮 41 条);端到端不多于基线。
- **临时补丁**:工作树里为出对比页留的两处补丁和探针(任务 0 还原)不入库。
- 测试数据全部合成,不随运行当天变化。

## Review Focus

规格没有明写、但会先咬人的情形,每条在归属的任务里有测试:

1. 以后有人把绿或灰改回浅色,五处又不到线 → 守卫测试报出不到线的组合 → 任务 1。
2. 守卫自己被写松(线写成 4.0、漏掉淡绿底这一种底色) → 自检用例(旧的次要文字压次级底 4.34 要判不到线)与 20 对的计数 → 任务 1。
3. 改了令牌、忘了过渡期的静态色或设计包的兜底值 → 同值用例 → 任务 1。
4. 改完之后真应用里还有地方是旧色(哪处写死、哪处没跟上) → 改后五屏截图与对比页「选定」一列逐像素比 → 任务 4。
5. 原型样式表改漏(九个绿变量、三处绿色投影散在不同行) → 新旧色值的计数核对,加浅色下截一张套件页看 → 任务 3。

---

## Task 0 — 准备:还原临时补丁,量基线

**Files:**
- 还原:`lib/core/theme/app_design.dart`、`lib/core/theme/theme_settings.dart`(出对比页的临时补丁)
- 删除:`integration_test/zz_palette_probe_test.dart`(副本在仓库外 `.tmp_forensics/light_palette/zz_palette_probe_test.dart.keep`)

- [ ] **Step 1: 还原两处补丁,删探针**

工作树的 `yucai/client/` 下,一条命令、单独一行:

```bash
git checkout -- lib/core/theme/app_design.dart lib/core/theme/theme_settings.dart
rm integration_test/zz_palette_probe_test.dart
```

- [ ] **Step 2: 核对工作树是干净的**

Run: `git status --porcelain`
Expected: 只有 7 个生成文件的幻影差异(`linux/flutter/generated_*`、`macos/Flutter/GeneratedPluginRegistrant.swift`、`windows/flutter/generated_*`),没有别的。

- [ ] **Step 3: 量静态检查的基线**

Run: `dart analyze`(整棵树,输出存进仓库外的 `.tmp_forensics/light_palette/gate/an_baseline.txt`)
Expected: 468 条 = 409 info + 39 warning + 20 error;逐级数出来的条数等于尾行总数(数法照 `.tmp_forensics/f84_recent_txn/evidence/an_counts.py`)。数字写进 code-ledger.md。

- [ ] **Step 4: 量全量测试的基线**

Run: `flutter test --no-pub --reporter expanded`(约 7 到 8 分钟,输出存进 `.tmp_forensics/light_palette/gate/test_baseline.log`)
Expected: 尾行 `+N ~1 −3`,三条失败是 `test/assistant/data/tools/` 里的存量红。N 写进 code-ledger.md。

不提交(工作树没有变化)。

## Task 1 — 换色值,加对比度守卫

**Files:**
- Create: `test/core/theme/light_theme_contrast_test.dart`
- Modify: `lib/core/theme/app_design.dart`(头注 L7;`YucaiTheme.light()` 的 muted L77、accent L78、positive L82、sidebarFg L88;`AppColors` 的 muted L265、accent L268、positive L272)
- Modify: `yucai/packages/design_kit/lib/src/design_tokens.dart`(`DesignTokens.light` 的 muted、accent、positive L62-64)
- Modify(钉着旧色值的期望):`test/core/theme/design_tokens_v2_test.dart`(L18、L22、L23、L58、L80、L103、L146)、`test/account/hero_theme_follow_test.dart`(L250)、`test/auth/hero_theme_follow_test.dart`(L305、L309)、`test/core/widgets/filter_bar_theme_follow_test.dart`(L50)、`test/holding/presentation/widgets/perf_curve_chart_test.dart`(L177)

**Interfaces:**
- Produces:`light_theme_contrast_test.dart` 里三个用例名「对比度的算法与线:…」「浅色主题的文字对底色都到 4.5 比 1(F85)」「过渡期静态色与设计包兜底值跟浅色令牌同值(F85)」;任务 4 的变异核对按这三个用例判断杀死。

- [ ] **Step 1: 写守卫测试**

```dart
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
}
```

- [ ] **Step 2: 跑它,确认先红**

Run: `flutter test --no-pub test/core/theme/light_theme_contrast_test.dart`
Expected: 3 条里 1 条失败——「浅色主题的文字对底色都到 4.5 比 1(F85)」,失败信息里列着 11 对(accent、positive 各 4 对,onAccent on accent,muted on surfaceAlt,sidebarFg on sidebarHover);另两条通过。

- [ ] **Step 3: 换色值**

`lib/core/theme/app_design.dart` 的 `YucaiTheme.light()`:`muted`、`sidebarFg` 改 `Color(0xFF5D6B80)`,`accent`、`positive` 改 `Color(0xFF047857)`;`AppColors` 的 `muted` 改 `0xFF5D6B80`,`accent`、`positive` 改 `0xFF047857`;头注 L7 里的「翡翠绿 #059669」改成 `#047857` 并注明 F85 深一档、原 `#059669`。`yucai/packages/design_kit/lib/src/design_tokens.dart` 的 `DesignTokens.light`:muted 改 `0xFF5D6B80`,accent、positive 改 `0xFF047857`。这四处改动各留一行中文注释,写明 F85、深一档的原因(文字对比度到 4.5 比 1)。

- [ ] **Step 4: 跑守卫测试,确认变绿**

Run: `flutter test --no-pub test/core/theme/light_theme_contrast_test.dart`
Expected: 3 条全过。

- [ ] **Step 5: 跑钉着旧色值的五个文件,确认它们变红**

Run: `flutter test --no-pub test/core/theme/design_tokens_v2_test.dart test/account/hero_theme_follow_test.dart test/auth/hero_theme_follow_test.dart test/core/widgets/filter_bar_theme_follow_test.dart test/holding/presentation/widgets/perf_curve_chart_test.dart`
Expected: 有失败,都是色值断言(期望旧色、实际新色);别的断言不失败。

- [ ] **Step 6: 把期望值改成新值,一处断言都不删**

`design_tokens_v2_test.dart`:`light.accent`、`light.positive` → `0xFF047857`;`light.muted` → `0xFF5D6B80`;L58 插值的起点 → `0xFF047857`;`colorScheme.primary`、`AppColors.accent`、浅色下 `context.yucai.accent` → `0xFF047857`。另外四个文件里的 `0xFF64748B` → `0xFF5D6B80`(共 4 处),`auth/hero_theme_follow_test.dart` L309 的 `0xFF059669` → `0xFF047857`。

- [ ] **Step 7: 重跑六个文件,确认全绿**

Run: 与 Step 5 同一条命令,加上 `test/core/theme/light_theme_contrast_test.dart`
Expected: 全过。

- [ ] **Step 8: 静态检查改到的文件**

Run: `dart analyze lib/core/theme/app_design.dart ../packages/design_kit/lib/src/design_tokens.dart test/core/theme/light_theme_contrast_test.dart test/core/theme/design_tokens_v2_test.dart test/account/hero_theme_follow_test.dart test/auth/hero_theme_follow_test.dart test/core/widgets/filter_bar_theme_follow_test.dart test/holding/presentation/widgets/perf_curve_chart_test.dart`
Expected: 新文件零问题;另外几个文件的问题数与改前相同(不新增)。

- [ ] **Step 9: 提交**

只暂存点名的路径(脚本带 `set -euo pipefail`):

```bash
git add yucai/client/lib/core/theme/app_design.dart yucai/packages/design_kit/lib/src/design_tokens.dart yucai/client/test/core/theme/light_theme_contrast_test.dart yucai/client/test/core/theme/design_tokens_v2_test.dart yucai/client/test/account/hero_theme_follow_test.dart yucai/client/test/auth/hero_theme_follow_test.dart yucai/client/test/core/widgets/filter_bar_theme_follow_test.dart yucai/client/test/holding/presentation/widgets/perf_curve_chart_test.dart
git commit -m "fix(client): F85 任务 1 — 浅色的绿换成 #047857、次要文字换成 #5D6B80,加对比度守卫测试"
```

## Task 2 — 金图

**Files:**
- Regenerate(变了才动):`test/core/widgets/goldens/menu_nearest_overlay_ok.png`、`test/core/widgets/goldens/menu_root_overlay_drift.png`(`menu_shell_overlay_test.dart`,浅色主题)
- Regenerate(变了才动):`integration_test/goldens/audit_menu_open.png`(`full_audit_test.dart` 的 A2)

**Interfaces:**
- Consumes:任务 1 的新色值。

- [ ] **Step 1: 跑两张部件金图**

先把两张旧金图拷到仓库外的 `.tmp_forensics/light_palette/goldens_before/`。Run: `flutter test --no-pub test/core/widgets/menu_shell_overlay_test.dart`
Expected: 金图比对失败(绿或灰的像素变了);若是全过,说明这两张图里没有这两个色,记进台账、不动它们。

- [ ] **Step 2: 重生成并比新旧**

Run: `flutter test --no-pub --update-goldens test/core/widgets/menu_shell_overlay_test.dart`
然后:不带参数再跑一遍,全过。用 Pillow 把新旧金图逐像素比(先转 RGB,任一通道不同就算不同):记下不同的像素数和外接框,不同的像素只应落在用绿或灰的元素上;两张新图各完整看一遍。

- [ ] **Step 3: 跑端到端的 A2 金图**

Run: `flutter test --no-pub integration_test/full_audit_test.dart -d windows --dart-define=YUCAI_DB_FILE=yucai_test.db`
Expected: 13 条全过,或只有 A2 的金图比对失败(差异只在绿或灰的元素上)。窗口落在 100% 缩放的副屏会报「尺寸对不上」、A2 的「更多」菜单偶尔没点开——这两种重跑。

- [ ] **Step 4: A2 变了才重生成**

同一条命令加 `--update-goldens`;新旧 `audit_menu_open.png` 逐像素比并完整看新图;再不带参数跑一遍,13 条全过。没变就不动它。

- [ ] **Step 5: 提交(只提交变了的金图)**

金图文件早已入库,按路径普通暂存就进了:

```bash
git add yucai/client/test/core/widgets/goldens/menu_nearest_overlay_ok.png yucai/client/test/core/widgets/goldens/menu_root_overlay_drift.png yucai/client/integration_test/goldens/audit_menu_open.png
git commit -m "test(client): F85 任务 2 — 金图跟上新的浅色色值"
```

## Task 3 — 设计源与原型套件同步

**Files:**
- Modify: `docs/sydusx/products/yucai-client/design-v2.md`(色值表 L20、L21、L23;图表序列色那一行 L30)
- Modify: `design-output-v2/ab/assets/theme.css`(浅色段 L44-78)

**Interfaces:**
- Consumes:任务 1 的色值。

- [ ] **Step 1: 改设计源的色值表(LF 文件;落盘脚本或单行 Edit)**

- L20:`| muted 次级文字 | \`#8B93A3\` | \`#64748B\` |` → 亮色一格写成 `` `#5D6B80`(2026-12-24 F85 由 `#64748B` 深一档) ``
- L21:亮色一格 `` 翡翠绿 `#059669`(深 `#047857`) `` → `` 翡翠绿 `#047857`(2026-12-24 F85 由 `#059669` 深一档;原「深」一档与之同值) ``
- L23:positive 的亮色 `#059669` → `#047857`
- L30:`亮 \`#059669/#0EA5E9/…\`` → `亮 \`#047857/#0EA5E9/…\``(序列 1 就是这个绿)

- [ ] **Step 2: 改原型套件样式表的浅色段(LF 文件;落盘脚本,每个锚点恰好命中一次)**

九个变量 `--acc`、`--pos`、`--nav-ind`、`--seg1`、`--btn-bg`、`--brand-bg`、`--bar-fill`、`--spark`、`--fab-bg` 的 `#059669` → `#047857`;`--muted:#64748B` → `#5D6B80`;L62、L64、L74 三处 `rgba(5,150,105,` → `rgba(4,120,87,`。深色段不动。

- [ ] **Step 3: 计数核对**

Run: `git grep -c -i -E "059669|64748B|rgba\(5,150,105" -- design-output-v2/ab/assets/theme.css`
Expected: 没有输出(0 处)。再读一遍浅色段:`--acc`、`--pos`、`--fab-bg` 是 `#047857`,`--acc-deep`、`--link`、`--nav-active-fg` 仍是 `#047857`,`--muted` 是 `#5D6B80`;`git diff -U0` 的改动都落在 L44 到 L78 之间。

- [ ] **Step 4: 浅色下截一张套件页看一眼**

把 `design-output-v2/ab/transactions.html` 拷一份到临时目录,页内那行 `|| 'dark'` 改成 `|| 'light'`(相对路径按拷贝后的层级补齐),用无头 Chrome 截图(`chrome --headless=new --disable-gpu --hide-scrollbars --window-size=1440,900 --screenshot=<png> file:///…`),完整看一遍:绿是深一档的,灰字比原来深,布局没变。无头 Chrome 不可用就只认 Step 3,并记进台账。

- [ ] **Step 5: 提交**

```bash
git add docs/sydusx/products/yucai-client/design-v2.md design-output-v2/ab/assets/theme.css
git commit -m "docs(design): F85 任务 3 — 设计源与原型套件的浅色色值跟上新色板"
```

## Task 4 — 质量门、变异核对、真应用验收、台账

**Files:**
- 一次性(不入库):`integration_test/zz_palette_probe_test.dart`(从仓库外的副本裁出来)、仓库外的比像素脚本
- Modify(主检出):`docs/…/f85-light-theme-contrast/code-ledger.md`

**Interfaces:**
- Consumes:任务 1 的三个用例名;出对比页时的 P09 截图(仓库外 `.tmp_forensics/light_palette/shots/P09_g047857_m5D6B80_{txn,range,form,home,acct}.png`)。

- [ ] **Step 1: 全量测试**

Run: `flutter test --no-pub --reporter expanded`
Expected: 过的数比任务 0 的基线多 3(新用例),跳过与失败的数不变,失败的仍是那三条存量红。

- [ ] **Step 2: 静态检查三级逐消息对比**

Run: `dart analyze`,与任务 0 的 `an_baseline.txt` 按(级别、文件、消息)逐项比。
Expected: 468 条 = 409 + 39 + 20,三级逐消息相同。

- [ ] **Step 3: 设计包的测试**

在 `yucai/packages/design_kit/` 下 Run: `flutter test --no-pub`
Expected: 全过(41 条)。

- [ ] **Step 4: 变异核对(先原样跑一遍守卫测试,全绿才开始)**

一个变异只改一处,锚点恰好命中一次,编译不过或加载失败的不算杀死,按字节还原并核哈希;做法照仓库外 `.tmp_forensics/f84_recent_txn/evidence/` 里历次的变异脚本(`c760_mutate.py`、`r3b_mutate.py`):

| 改了什么 | 应被哪条杀死 |
| --- | --- |
| `YucaiTheme.light()` 的 `accent` 改回 `#059669` | 「浅色主题的文字对底色都到 4.5 比 1(F85)」 |
| `muted` 改回 `#64748B` | 同上 |
| 只改回 `positive`(accent 留新值) | 同上 |
| `AppColors.muted` 不同步 | 「过渡期静态色与设计包兜底值跟浅色令牌同值(F85)」 |
| `DesignTokens.light.accent` 不同步 | 同上 |
| 守卫里的 `_line` 写成 4.0 | 「对比度的算法与线:…」 |
| 守卫里去掉淡绿底那一种底色 | 「浅色主题的文字对底色都到 4.5 比 1(F85)」(计数 16 不等于 20) |

- [ ] **Step 5: 真应用验收(design ADR-7)**

从仓库外的副本裁出探针放回 `integration_test/zz_palette_probe_test.dart`:去掉切换候选色的那段(`applyPalette` 里设 `kProbeGreen`、`kProbeGray` 和两次 `setThemeModeForProbe`),只截一轮,文件名用 `P09_` 前缀;先 `dart analyze` 这个文件,过了再跑:

Run: `flutter test --no-pub integration_test/zz_palette_probe_test.dart -d windows --dart-define=YUCAI_DB_FILE=yucai_test.db --dart-define=YUCAI_E2E_SHOTS_DIR=<仓库外>/.tmp_forensics/light_palette/shots_after`
Expected: 通过;日志里 `devicePixelRatio=1.25`。用 Pillow 把 `shots_after/P09_*.png` 与 `shots/P09_*.png` 逐像素比(先转 RGB):五张都是 0 个像素不同。跑的日期若不是 2026-12-24,演示种子里「今天」的几笔会变——那就只比不随日期变的裁切区(类型分段、三个钮、搜索框、快捷项胶囊),并记进台账。有别的差异就查清是哪里还依赖旧值。截完删掉探针。

- [ ] **Step 6: 服务与接口**

Run: `node <sydusx-architecture 技能目录>/scripts/check-services.mjs`(仓库根)
Expected: 基线不变(2 products / 2 services / 14 interfaces)。

- [ ] **Step 7: 台账**

code-ledger.md 的「任务记录」写每个任务的提交号与出入;「质量门」写全量、静态检查、设计包、端到端、变异核对的结果与日志路径(仓库外 `.tmp_forensics/light_palette/gate/`)。实现方自己判的轻微问题汇总时告诉用户。
