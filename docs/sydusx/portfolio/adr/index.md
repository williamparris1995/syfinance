# ADR 索引 — 御财架构决策

> 一个决策一个文件(`NNN-<英文短名>.md`),仓库级与产品特定的决策都放在这个目录,不再按产品分目录。2026-12-16 文档布局迁移:由原 `portfolio/adr/index.md`、`products/yucai-server/adr/index.md`、`products/yucai-client/adr/index.md` 三份索引拆分而来。
> 本文件只放链接;决策正文以各文件为准。编号沿用它在这里的三位写法(`ADR-001`)。
> ADR-001 / 002 是回填的决策,依据是当时的现有实施和 2026-06-09 的重写设计;那份设计属于旧流程产物,已随 `docs/superpowers/` 在 2026-12-16 移出仓库,需要时查 git 历史。

| # | 决策 | 适用范围 | 状态 |
|---|---|---|---|
| [ADR-001](001-rewrite-to-go-flutter.md) | 整体重写 Tauri+Rust+React → Go+Flutter | 全仓库(cross-cutting) | Accepted(2026-06-09) |
| [ADR-002](002-explicit-architecture-ddd-hexagonal-cqrs.md) | DDD 四层 + Hexagonal port + CQRS | 全仓库(cross-cutting) | Accepted |
| [ADR-003](003-orm-entgo.md) | ORM = entGo(schema-first) | yucai-server | Accepted |
| [ADR-004](004-di-wire-hand-maintained.md) | DI(Go)= Wire,**wire_gen.go 手维护** | yucai-server | Accepted(债务,audit 10) |
| [ADR-005](005-client-local-db-not-implemented.md) | client 本地 DB:Drift(设计)**未实施** → gRPC 直连 | yucai-client | Superseded-by-defer(ticket 16) |
| [ADR-006](006-ui-chinese-direct.md) | i18n:中文直写(当前),阶段二 i18next | yucai-client | Accepted(阶段二触发) |
| [ADR-007](007-product-neutral-component-naming.md) | 组件命名产品中立化 + 公共组件库方向 | yucai-client | Accepted |
| [ADR-008](008-multi-tenant-tenant-id.md) | 多租户 `tenant_id`;vision 降为个人优先(预留)(原编号 007) | yucai-server | Accepted(演进) |

> 各功能自己的技术决策写在功能目录的 `design.md`(Decisions 一节,编号从 ADR-1 起算),不在这个目录;两边编号互不相干。
