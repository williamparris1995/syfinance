# ADR-004: DI(Go)= Wire,wire_gen.go 手维护

> 适用范围:yucai-server · 状态:Accepted(债务,audit 10)
> 2026-12-16 文档布局迁移:由 `products/yucai-server/adr/index.md` 拆分迁入,正文逐字保留;全部决策见 [index.md](index.md)。

- **Decision**: server 用 Google Wire 编译期 DI,**但 `wire_gen.go` 手维护**,不跑 wire CLI。
- **Rationale**: wire 工具链 tree-wide 坏(ent schema 空 + wire.go stale + Go 版本);手改成本低于修工具链(镜像现有 provider 顺序,消费方在依赖方后声明)。
- **Alternatives**:
  - **修 wire 工具链再跑 CLI**:投入大、风险高(ent schema/codegen 链路)。**defer**(audit 10 ticket)。
  - **换 fx(uber,运行时 DI)**:反射 + 启动开销,丢编译期检查。**rejected**。
  - **手写 DI(无框架)**:provider 一多就失控。**rejected**。
- **Status**: Accepted 但为债务 → audit 10(wire/schema 技债)归属。
