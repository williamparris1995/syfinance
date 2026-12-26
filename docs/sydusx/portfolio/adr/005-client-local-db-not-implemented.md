# ADR-005: client 本地 DB:Drift(设计)未实施 → gRPC 直连

> 适用范围:yucai-client · 状态:Superseded-by-defer(ticket 16)
> 2026-12-16 文档布局迁移:由 `products/yucai-client/adr/index.md` 拆分迁入,正文逐字保留;全部决策见 [index.md](index.md)。

- **Decision**: spec 设计 client 用 Drift(SQlite)offline-first + 双向 sync stream;**实施时放弃**,client 直连 gRPC,无 local DB。
- **Rationale**: 云备份/多设备同步 2026-07-25 cancelled;local-first 通过 server + Postgres 持久化满足。offline 能力当时非必需。
- **Alternatives**:
  - **按 spec 实施 Drift offline-first**:双写复杂度 + sync engine/conflict resolver 工程量大,当时无多设备需求。**rejected(2026-07)**。
  - **保留 Drift 仅作缓存(不 sync)**:YAGNI,直连够用。**rejected**。
- **Cost / 重新评估**: server down 则 client 不可用(可用性 NFR 偏差)。**vision 已把多设备同步重纳入 scope(阶段二,ticket 16)**,届时 Drift/sync 重评估。
- **Status**: Superseded-by-defer — 待 ticket 16 多设备同步实施时重决策。
