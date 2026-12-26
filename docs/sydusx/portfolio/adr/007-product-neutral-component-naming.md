# ADR-007: 组件命名产品中立化 + 公共组件库方向

> 适用范围:yucai-client · 状态:Accepted
> 2026-12-16 文档布局迁移:由 `products/yucai-client/adr/index.md` 拆分迁入,正文逐字保留;全部决策见 [index.md](index.md)。

- **Decision**(2026-10-08 用户拍板):**共享 UI 原语禁止产品绑定前缀(`Yucai`)**,产品中立命名,为抽取公共组件库(供其他产品复用)做准备。三层规范(CLAUDE.md 约束 #8 single source):共享原语无前缀(`AnchoredMenu`/`ContextMenuRegion`/`MenuItemData`)/ `App` 前缀 = 应用级部件 / 领域前缀 = 模块部件。存量 `Yucai*` 可复用组件已即刻改名并抽入包。**治理(用户拍板 2026-10-08)**:组件需求选取次序 = ① design_kit 有则直接用 → ② 通用新组件先进包(中立命名 + 只读 DesignTokens,测试随包)→ ③ 仅产品特定(读业务模型/路由/bloc)才留 app。
- **Rationale**: 组件若嵌其他产品,类名带 `Yucai` 即泄漏实现方品牌;package 命名空间(import 路径)足以承载来源,类名应中立。改名即刻做,未来抽库=纯搬移零改名。
- **Alternatives**:
  - **保留 `Yucai` 前缀到抽库时再改**:累积更多引用面,改名成本随时间上涨。**rejected**。
  - **前缀改为其他品牌词**: 换个产品绑定词不解决泄漏。**rejected**。
- **Cost / 抽库时的剩余工作**: ~~组件直读 `context.yucai` 令牌~~ **已解决(2026-10-08 阶段1)**:共享原语已抽入独立包 `yucai/packages/design_kit/`(app path 依赖),包内 `DesignTokens` ThemeExtension 即依赖倒置缝 —— 组件只读 `context.designTokens`,AppTheme 从 YucaiTheme 同源映射注册(双主题视觉零变化)。剩余:产品身份类(`YucaiApp`/`YucaiTheme`)仍产品侧(本应如此);后续组件(Toast/输入类等)按需渐进入包;分发(git 依赖/私有 pub + SemVer)按需。
- **Status**: Accepted(阶段1 已落地:design_kit 包 + 令牌倒置缝 + 纯组件测试入包)。
