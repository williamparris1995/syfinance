# ADR-002: DDD 四层 + Hexagonal port + CQRS

> 适用范围:全仓库(cross-cutting) · 状态:Accepted
> 2026-12-16 文档布局迁移:由 `portfolio/adr/index.md` 拆分迁入,正文逐字保留;全部决策见 [index.md](index.md)。

- **Decision**: server + client 均采用 Explicit Architecture(DDD 限界上下文 + Hexagonal 端口适配器 + CQRS command/query)。
- **Rationale**: 复杂金融领域需要严格的聚合/值对象/不变量;port 模式保证跨模块不直接 import(可测、可替换)。
- **Alternatives**:
  - **简单分层(MVC/三层)**:不足以表达 double-entry 不变量与聚合边界。**rejected**。
  - **Clean Architecture**:与 Explicit Architecture 同源但少了 CQRS command/query 显式映射。**rejected**。
  - **Event-driven 微服务**:MVP 过度,NATS 后置(spec 决策)。**rejected for MVP**。
- **产品落地**:server 见 [server architecture](../../products/yucai-server/architecture.md);client 见 [client architecture](../../products/yucai-client/architecture.md)。Port 范式实现(server 端):networth 3 port / goal `AccountMarketValueSource` / budget `entryFunc` 闭包 / debt `CreateDebtCashRecorder`。
