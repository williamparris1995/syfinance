# ADR-008: 多租户 `tenant_id`;vision 降为个人优先(预留)

> 适用范围:yucai-server · 状态:Accepted(演进)
> **改号说明**:原编号 ADR-007,与 client 的 ADR-007(组件命名产品中立化,2026-10-08)撞号;2026-12-16 文档布局迁移时改为 008;引用处以本文件为准。
> 2026-12-16 文档布局迁移:由 `products/yucai-server/adr/index.md` 拆分迁入,正文逐字保留;全部决策见 [index.md](index.md)。

- **Decision**: 全表 `tenant_id` + `TenantMixin`(spec multi-tenant SaaS 设计)**保留实施**,但 vision 演进为「个人专业理财优先」,tenant 作预留扩展。
- **Rationale**: 审计 01 已为 tenant 隔离投入(IDOR 修 + 跨租户拒绝矩阵 CI 门);撤回浪费。vision 把家庭共享 defer 到远期,tenant 架构正好预留。
- **Alternatives**:
  - **撤回 tenant 简化为单租户**:丢审计 01 投资 + 堵死家庭/多设备演进。**rejected**。
  - **现在就做家庭共享(多租户主力)**:vision 明确个人优先,家庭 defer。**rejected**。
- **Note**: 近期 feature 以单用户为现实主力,但所有数据层仍带 tenant_id;阶段三家庭共享落地时无需 schema 迁移。
- **Status**: Accepted(演进)。
