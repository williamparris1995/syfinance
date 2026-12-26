# ADR-001: 整体重写 Tauri+Rust+React → Go+Flutter

> 适用范围:全仓库(cross-cutting) · 状态:Accepted(2026-06-09)
> 2026-12-16 文档布局迁移:由 `portfolio/adr/index.md` 拆分迁入,正文逐字保留;全部决策见 [index.md](index.md)。

- **Date**: 2026-06-09
- **Decision**: 将御财从 Tauri/Rust/SQLite 单用户桌面应用**整体重写**为 Go + Flutter + PostgreSQL 的 C/S 分离架构。
- **Rationale**: 多租户 SaaS 能力 + 跨平台(desktop+mobile)+ 类型安全全栈(gRPC/protobuf codegen)+ Go 生态对后端 DDD/ent/wire 的契合。
- **Alternatives**(named):
  - **继续 Tauri+Rust+React**:保留已完成的 Phase 1-8 + Sprint 1-8 工作,但 Rust 后端 DDD 生态不如 Go 成熟、multi-tenant + gRPC 集成成本高。**rejected**:生态 + C/S 分离诉求。
  - **Electron + Node**:跨平台 + JS 全栈,但性能/资源占用差,Node 后端类型安全弱。**rejected**。
  - **渐进迁移(保留 Tauri shell + 加 Go 后端)**:混合复杂度高于整体重写。**rejected**。
- **Cost**: Tauri 时代 Phase/Sprint 工作(specs/plans 2026-05~06-08)全部废弃。
