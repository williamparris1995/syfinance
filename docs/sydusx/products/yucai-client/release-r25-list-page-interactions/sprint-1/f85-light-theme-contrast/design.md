# Design: F85 浅色主题文字对比度（绿字与次要文字各深一档）

prototype: 无新原型。视觉伴侣是真应用对比页——2026-12-24 在临时工作树 `r25-f85` 里用探针给亮色令牌套上候选色，12 套色板各截五屏（交易记录页、范围面板、记一笔表单、仪表盘、账户详情页），拼成绿的对比图、灰的对比图和「现状 / 选定」并排图，用户看过后选定。截图、对比图、探针与脚本在仓库外 `.tmp_forensics/light_palette/`（`shots/`、`green_compare.png`、`gray_compare.png`、`final_compare.png`、`index.html`、`contrast.py`、`compose.py`），预览服务 `http://127.0.0.1:8767/`。探针和两处临时补丁（让探针能逐个切换候选色）不入库，出完图从工作树里还原。

status: approved（2026-12-24 起草；同日用户看过真应用对比页、选定色值之后，批准规格、功能卡与设计；进入实现计划。设计里写明「我的定法」的几条随设计一并确认）

## Context

需求见 [spec.md](spec.md)。一句话：把浅色主题的绿换成 `#047857`、次要文字换成 `#5D6B80`，让五处（以及用同一组色值的所有地方）的文字对比度到 4.5 比 1 以上；加一条守卫测试；设计源和原型套件的样式表同步。深色主题、页面代码不动（2026-12-25 更正：评审之后加了 ADR-8，四处固定深色面上的字色要改页面代码）。

现状里与本设计直接相关的几件事（2026-12-24 读代码核对）：

- 浅色令牌集中在 `yucai/client/lib/core/theme/app_design.dart` 的 `YucaiTheme.light()`（const 工厂构造）：`accent` 与 `positive` 同是 `#059669`，`muted` 与 `sidebarFg` 同是 `#64748B`，`accentDeep` 与 `sidebarActiveFg` 是 `#047857`。`yucai/client/lib` 里写死这两个色值的只有这个文件。
- `app_theme.dart` 的 `AppTheme.light()` 从这套令牌派生 Material 主题（`ColorScheme.primary`、实心钮的底与字、输入框的填充与提示色、文字钮的前景等），并把同一套值映射进设计包的 `DesignTokens`（挂在 `ThemeData.extensions`）。所以改令牌一处，Material 主题与设计包组件一起跟着变。
- 同一组色值还有两处副本：过渡期的静态色 `AppColors`（accent `#059669`、accentHover `#047857`、positive `#059669`、muted `#64748B`），页面已经不用它，只剩一行注释提到；设计包的兜底值 `DesignTokens.light`（muted、accent、positive），宿主没挂主题时组件显示它。
- 五处的取色：月节头的收入小计是 `positive` 压 `accentSoft`；类型分段选中项是 `accent` 压 `accentSoft`；「应用」钮走主题的实心钮样式（`onAccent` 压 `accent`），所有实心钮同此；没选中的快捷项胶囊是 `muted` 压 `surfaceAlt`；搜索框提示走主题的输入框样式（`muted` 压 `surfaceAlt` 填充），所有输入框的提示与标签同此。
- 钉着旧色值的测试有 5 个文件：`test/core/theme/design_tokens_v2_test.dart`（令牌值、`ColorScheme.primary`、`AppColors.accent`、`context.yucai.accent`、亮暗插值）、`test/account/hero_theme_follow_test.dart`（浅色下「可用余额」小字的色）、`test/auth/hero_theme_follow_test.dart`（「总净资产」小字的色、一枚 pill 的色）、`test/core/widgets/filter_bar_theme_follow_test.dart`（没选中那一段的文字色）、`test/holding/presentation/widgets/perf_curve_chart_test.dart`（基准柱的色）。设计包的测试用的是自己构造的令牌，不依赖兜底值。
- 金图 3 张：`test/core/widgets/menu_shell_overlay_test.dart` 两张（浅色主题）、`integration_test/full_audit_test.dart` 一张。
- 设计源 `design-v2.md` 的色值表与原型套件共用的样式表 `design-output-v2/ab/assets/theme.css` 的浅色段里各有一份。

实测（脚本从 `app_design.dart` 读色值，按 WCAG 2.x 算）：

| 字色 | 底色 | 现在 | 改后 |
| --- | --- | --- | --- |
| 绿（强调色、正数色） | 白底 | 3.77 | 5.48 |
| 绿 | 页面底色 `#F8FAFC` | 3.60 | 5.24 |
| 绿 | 次级底 `#F1F5F9` | 3.44 | 5.01 |
| 绿 | 淡绿底 `#ECFDF5` | 3.58 | 5.21 |
| 白字 | 绿底 | 3.77 | 5.48 |
| 次要文字 | 白底 | 4.76 | 5.41 |
| 次要文字 | 页面底色 | 4.55 | 5.17 |
| 次要文字 | 次级底 | 4.34 | 4.94 |
| 次要文字 | 淡绿底 | 4.52 | 5.14 |

约束（来自 spec）：只改色值，不新增令牌；深色主题、页面代码不动；全量测试不新增失败、静态检查基线不升、端到端不多于基线；服务端零改动；没有数据库变化；不涉及服务与对外接口。

**使用场景设定**：主要使用者是记账人本人，桌面键鼠为主。关键路径：

- U-1 在浅色主题下翻交易记录：看月节头的收支小计、切换类型分段、开着范围面板选快捷范围。
- U-2 在浅色主题下记一笔：看表单里的提示与标签，按「保存」。
- U-3 以后给 F83 出原型：页面上的绿和灰与应用里的一样。

## Goals / Non-Goals

Goals:

- 浅色主题下五处的文字对比度都到 4.5 比 1 以上，用同一组色值的其它地方一起到线。
- 有一条测试钉住对比度，以后改色板改到线以下会红。
- 深色主题逐项不变；页面布局、其它颜色不变。
- 设计源与原型套件样式表同步，F83 的原型直接用新色板。

Non-Goals（逐条的理由在 spec 的 Out of scope）：

- 红字、警示橙、信息蓝三对；各页面的取色写法（四处固定深色面除外，见 ADR-8）；新增令牌；悬浮操作簇的渐变；两张 2026-08 的历史方向页。

## ADR

### ADR-1 直接改令牌的色值，不新增「只给文字用」的令牌

- 决定（用户 2026-12-24 选「可以，出对比页」，选项里写明的做法）：改 `YucaiTheme.light()` 里 `accent`、`positive`、`muted`、`sidebarFg` 四个值。全应用的绿（实心钮、图标、描边、悬浮钮）一起变深。
- 没选：(a) 新增只给文字用的令牌、按钮和图标保持现在的绿——「应用」钮是白字压绿底，底色不深就修不了；类型分段选中项的绿字旁边就是绿描边，拆开会出现两种绿并排。(b) 只改五处的取色——根因在色板是 F81 整功能评审的结论，而且五处里有三处是主题级的写法（实心钮、输入框、压在次级底上的灰字），逐处改等于到处打补丁。

### ADR-2 色值：绿 `#047857`、灰 `#5D6B80`；「深一档」的强调色不动

- 决定（用户看过对比页后选定）：`accent`、`positive` 改 `#047857`；`muted`、`sidebarFg` 改 `#5D6B80`；`accentDeep`、`sidebarActiveFg` 保持 `#047857`。
- 绿的两个候选：`#05805F` 刚够过线（淡绿底 4.68、白底 4.93），但在次级底上恰好 4.50 压着线；`#047857` 各种底色都在 5.0 以上，而且是主题里已有的深绿——侧栏选中项现在就是它。代价（选项里写明、用户接受）：绿明显变深；与 `accentDeep` 成了同一个颜色，悬浮操作簇的渐变 `[accent, accentDeep]` 变成纯色。
- 灰的三个候选：`#5D6B80` 在每种底色上都和选定的绿几乎同档（白底 5.41 对 5.48，淡绿底 5.14 对 5.21，次级底 4.94 对 5.01），次要文字仍明显比正文（白底 17.85）浅；`#566278`、`#475569` 更深，灰字会比绿字显眼。
- 侧栏的未选中文字（`sidebarFg`）跟着次要文字一起换：两个令牌现在是同一个灰，侧栏项停在鼠标上时底色是次级底，现状 4.34。
- 没选：`#05805F`（压线）；更深的灰（层次反过来）。

### ADR-3 三处同值：过渡期的静态色与设计包的兜底值跟着换

- 决定（我的定法）：`AppColors` 的 accent、accentHover、positive、muted 与 `DesignTokens.light` 的 accent、positive、muted 改成与浅色令牌相同的值。
- 理由：兜底值是宿主没挂主题时设计包组件显示的颜色（裸 `MaterialApp` 的测试会走到），与浅色主题不同值的话，同一条用例在「挂了主题」与「没挂主题」两种挂法下会差一档颜色；静态量是过渡层，现有测试钉着它与浅色令牌同值（`design_tokens_v2_test.dart` 的「legacy AppColors re-pointed to v2 light tokens」）。`AppColors.accentHover` 本来就是 `#047857`，不用动。
- 没选：只改 `YucaiTheme.light()`——三处从此各说各话。

### ADR-4 守卫测试钉对比度

- 决定（我的定法）：新文件 `test/core/theme/light_theme_contrast_test.dart`，两条用例。
  - 「浅色主题的文字对底色都到 4.5 比 1」：从 `YucaiTheme.light()` 取色，按 WCAG 2.x 算对比度，逐对断言不小于 4.5。钉的组合：`accent`、`positive`、`accentDeep` 各压在 `surface`、`bg`、`surfaceAlt`、`accentSoft` 上；`onAccent` 压 `accent`；`muted` 压在 `surface`、`bg`、`surfaceAlt`、`accentSoft` 上；`sidebarFg` 压在 `sidebarBg`、`sidebarHover` 上；`sidebarActiveFg` 压 `sidebarActiveBg`。
  - 「过渡期静态色与设计包兜底值跟浅色令牌同值」：`AppColors` 的四个、`DesignTokens.light` 的三个逐个比。
- 不钉 `negative`、`warn`、`info`：它们在浅色下还不到线，是 spec 的 Out of scope；用例里写一行注释指明，免得以后有人以为漏了。
- 先红后绿：测试先加，在现在的色值上第一条失败（报出不到 4.5 的那几对）、第二条通过；换色值之后第一条通过、第二条失败（静态色与兜底值还没换）；ADR-3 做完两条都通过。
- 没选：只靠肉眼和对比页——以后有人再改色板，没有东西拦。

### ADR-5 钉着旧色值的测试与金图

- 决定（我的定法）：五个文件里的期望值改成新值，一处断言都不删：
  - `design_tokens_v2_test.dart`：`light.accent`、`light.positive` → `#047857`；`light.muted` → `#5D6B80`；亮暗插值那一行的起点 → `#047857`；`colorScheme.primary`、`AppColors.accent`、浅色下 `context.yucai.accent` 同此。
  - `account/hero_theme_follow_test.dart`、`auth/hero_theme_follow_test.dart`（小字）、`filter_bar_theme_follow_test.dart`、`perf_curve_chart_test.dart` 里的 `#64748B` → `#5D6B80`；`auth/hero_theme_follow_test.dart` 里 pill 的 `#059669` → `#047857`。
- 金图：`menu_shell_overlay_test.dart` 的两张在浅色主题下，绿或灰的像素会变——带 `--update-goldens` 重生成，新旧逐像素比（先转 RGB），不同的像素应当只落在用这两个色的元素上；`full_audit_test` 的 A2 金图在测试库上重跑，变了就照 F81 收尾裁定④的做法重生成，没变就不动。
- 没选：把断言改成读令牌（`expect(x, YucaiTheme.light().muted)`）——那样这些用例就不再钉具体色值，改色板时它们永远是绿的，起不到「这处确实跟着主题走」的守卫作用。

### ADR-6 设计源与原型套件同步

- 决定（用户 2026-12-24 选「跟着改」）：
  - `design-v2.md` 色值表：muted、accent、positive 三行改成新值，注明是 2026-12-24 F85 因浅色文字对比度改的、原值是什么。
  - `design-output-v2/ab/assets/theme.css` 的浅色段：`--acc`、`--pos`、`--nav-ind`、`--seg1`、`--btn-bg`、`--brand-bg`、`--bar-fill`、`--spark`、`--fab-bg` 九个变量 `#059669` → `#047857`（`--acc-deep`、`--link`、`--avatar-fg`、`--q1-fg`、`--nav-active-fg` 本来就是 `#047857`，不动）；`--muted` → `#5D6B80`；三处绿色投影 `rgba(5,150,105,…)` → `rgba(4,120,87,…)`。深色段不动。
- 后果（选项里写明）：从这份样式表取色的 45 张页面——套件自带的 12 张设计页、历史原型的 33 张——一起变成新颜色，布局不变。（2026-12-25 更正：33 张原型页里有 2 张——`prototype/v4/ui/feedback-form.html`、`prototype/v3/ui/subtype-affinity.html`——是把整份样式表内联进页面的快照，不是链它；整条分支评审后给这两张的快照打上了同一组改动，「45 张一起变」才成立。）各原型版本的 `tokens.css` 都是 `@import` 它。
- `design-output-v2/index.html`、`direction-b/dashboard.html` 不动：两张是 2026-08 选设计方向时的历史页，色值写死在页面里（我的定法）。
- 没选：不动原型套件——F83 出原型时页面上还是旧的绿和灰，和真应用对不上。

### ADR-7 真应用验收：改后截图与对比页「选定」一列逐像素比

- 决定（我的定法）：实现之后，把探针里切换候选色那一段去掉（它就只截现状），在同一个工作树里对测试库重截五屏，与出对比页时的 P09（绿 `#047857` + 灰 `#5D6B80`）逐像素比（先转 RGB，任一通道不同就算不同）。预期一张都不差：对比页就是用同样的四个令牌覆盖渲染出来的。有差异就说明还有地方依赖旧值，查清再算完。
- 这一步代替「实现者自己看一眼差不多」：spec NFR-1 的第二个场景以它为证。

### ADR-8 固定深色面上的绿与灰取深色主题的同名令牌

- 决定（用户 2026-12-25 看过真应用对比页后选「四处都修」）：报表两个图表的提示框、负债详情页顶部大卡、还款预览卡这四处固定深色面上，`context.yucai.positive`、`context.yucai.muted` 换成 `YucaiTheme.dark().positive`、`YucaiTheme.dark().muted`（`#34D399`、`#8B93A3`）；红字不动。四个文件 15 处：`monthly_comparison_bar.dart` 与 `income_expense_trend_chart.dart` 各 1 处（提示框的「收入」）、`debt_detail_widgets.dart` 7 处（大卡的趋势胶囊与 5 处辅助文字）、`amortization_preview.dart` 6 处。
- 理由：这些底色两个主题一致，面上的字要过线只有一套颜色可选——深色主题本来就用这一套，所以深色主题零变化，也不用新增令牌。对比度：提示框的「收入」9.76；大卡胶囊 5.51 到 5.73、灰字 5.22 到 5.41；预览卡灰字 4.66 到 5.16。
- 范围：大卡类后面的顶层函数 `buildDebtDetailStats`（统计卡在页面底色上）的绿不动。
- 没选：(a) 只修两个提示框——大卡与预览卡原本就不到线，这次一并过线。(b) 新增一对「深面上用」的令牌——深色主题的同名令牌就是这个值，多一个名字只会让两处可能各说各话。(c) 写死色值——以后改深色主题的绿时这里会掉队。
- 测试：提示框、大卡、预览卡各一个新文件，亮暗两个主题各一条，断言取色等于深色主题的同名令牌、整块面上没有字再用浅色主题的绿或灰；`light_theme_contrast_test.dart` 加一条，把深色主题的绿与灰压在六个固定深色上算 18 组对比度。先红后绿（修复前 +8 −4）。变异核对 15 个全被杀。

## 测试策略

- **新增**：`light_theme_contrast_test.dart` 两条（ADR-4）；评审之后三个新文件与一条对比度用例（ADR-8）。
- **改期望**：五个文件（ADR-5），断言数不减。
- **设计包**：`yucai/packages/design_kit` 的测试照跑（兜底值变了，确认没有用例钉着旧兜底值）。
- **变异核对**至少盯住：把 `accent` 改回旧值；把 `muted` 改回旧值；只改 `accent` 不改 `positive`；不同步 `AppColors`；不同步 `DesignTokens.light`；守卫里的线写成 4.0；守卫里漏掉 `accentSoft` 这种底色。每个都要被杀。
- **端到端**：`integration_test/` 里没有断言色值的用例；`full_audit` 的 A2 金图见 ADR-5。
- **真应用截图**：ADR-7。

## 已知限制

- 浅色令牌里另外三对还不到线：红字对页面底色 4.49、对次级底 4.29；警示橙对白底 3.19；信息蓝对白底 2.77。不在本票范围，没有登记成票。
- 禁用态的实心钮是白字压在四成透明的绿上，不到线；WCAG 对禁用控件不设对比度的线，不动。
- 悬浮操作簇的渐变变成纯色（ADR-2）。
- 固定深面上的红字还不到线：负债大卡趋势上升时的红胶囊 3.43 到 3.56、报表提示框里的「支出」3.99。红字是范围外，没有随 ADR-8 一起改（整条分支评审的 Minor 3）。
- 把灰降透明度当字色的地方不过线：侧栏分组标题是 `sidebarFg` 的 60%，对白底 2.45（改前 2.30）。同一处评审建议登记，这里随 ADR-8 记下。
