# ADR-003: ORM = entGo(schema-first)

> 适用范围:yucai-server · 状态:Accepted
> 2026-12-16 文档布局迁移:由 `products/yucai-server/adr/index.md` 拆分迁入,正文逐字保留;全部决策见 [index.md](index.md)。

- **Decision**: server 用 entGo(Meta)作 ORM,schema-first code generation。
- **Rationale**: 类型安全 + schema 即真理 + mixin(TenantMixin/TimeMixin)+ 自动 migration。
- **Alternatives**:
  - **gorm**:运行时反射,类型安全弱,schema 非代码生成。**rejected**。
  - **sqlc**:查询优先(写 SQL 生成 Go),但 schema 演进 + 关系遍历不如 ent。**rejected**。
  - **raw sqlx**(Tauri 原栈):无类型安全,51 个手写 SQL 文件难维护。**rejected**。
