# Sprint 2 — 借出款利息记成收入

> /sydusx-portfolio 2026-12-27 立项落档(F77 收尾之后,用户在选项卡里选「立票，开始需求分析」,并裁定这张票放进 R24 的 sprint-2、编号 F86)。

## Sprint Goal

借出去的钱每期收回来的利息记成收入:借出款账户只减本金,利息进收入账户,借入、借出两个方向的记账对称。只改本机路径;登录在线时的服务端口径另立票(见 [release.md](../release.md) 的 backlog)。

## Features

- [x] **F86 借出款利息记成收入** — 借出款每期收款与提前结清(F77)收到的钱拆成两段:本金冲减借出款账户,利息记进收入账户;无息期次不产生利息腿。(依赖 F76 的期表利息与 F77 的提前结清;2026-12-27 立项,同日规格与设计经用户批准,见 [feature.md](f86-receivable-interest-income/feature.md);2026-12-27 完成,本地合并提交 c0d1618e,记录见 [code-ledger.md](f86-receivable-interest-income/code-ledger.md))

## status: done(F86 ✅,2026-12-27——R24 sprint-2 收官)
