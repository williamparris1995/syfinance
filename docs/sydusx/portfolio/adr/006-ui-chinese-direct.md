# ADR-006: i18n = 中文直写,阶段二改 i18next

> 适用范围:yucai-client · 状态:Accepted(阶段二触发)
> 2026-12-16 文档布局迁移:由 `products/yucai-client/adr/index.md` 拆分迁入,正文逐字保留;全部决策见 [index.md](index.md)。

- **Decision**: client UI **中文直写**(非 i18next)。阶段二(vision)改 i18next 全量改造。
- **Rationale**: 当前单用户/中文场景,i18n 抽象层 YAGNI;阶段二商业级分发才需要多语言。
- **Alternatives**:
  - **现在预留 i18n seam(包裹所有文案)**:增加当前复杂度,且阶段二 i18next API 可能变。**rejected(YAGNI)**。
  - **现在就全量 i18next**:与私域阶段不匹配,拖慢功能交付。**rejected**。
- **Cost**: 阶段二需全量文案抽取(所有 pages/widgets)。**接受**(vision 阶段二独立 milestone)。
- **Status**: Accepted — 阶段二触发。
