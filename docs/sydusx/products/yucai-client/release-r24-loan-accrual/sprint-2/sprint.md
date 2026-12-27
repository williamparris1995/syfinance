# Sprint 2 — 借出款利息记成收入;表单预览金额到分

> /sydusx-portfolio 2026-12-27 立项落档(F77 收尾之后,用户在选项卡里选「立票，开始需求分析」,并裁定这张票放进 R24 的 sprint-2、编号 F86)。
>
> 2026-12-27 追加:F86 合并、R24 收官之后,用户做微粒贷手动验收时提出表单右侧的还款计划预览没有两位小数,裁定立 F87 放进本 sprint(选项卡:现在就小修、挂在 R24 下)。

## Sprint Goal

借出去的钱每期收回来的利息记成收入:借出款账户只减本金,利息进收入账户,借入、借出两个方向的记账对称。只改本机路径;登录在线时的服务端口径另立票(见 [release.md](../release.md) 的 backlog)。2026-12-27 追加第二票 F87:借款与借出款表单右侧的预览卡金额到分,只改显示。

## Features

- [x] **F86 借出款利息记成收入** — 借出款每期收款与提前结清(F77)收到的钱拆成两段:本金冲减借出款账户,利息记进收入账户;无息期次不产生利息腿。(依赖 F76 的期表利息与 F77 的提前结清;2026-12-27 立项,同日规格与设计经用户批准,见 [feature.md](f86-receivable-interest-income/feature.md);2026-12-27 完成,本地合并提交 c0d1618e,记录见 [code-ledger.md](f86-receivable-interest-income/code-ledger.md))
- [x] **F87 表单预览金额到分** — 借款与借出款表单右侧的还款计划预览卡,所有金额改成两位小数与千分位;只改显示,计算不动。(2026-12-27 立项并开工,见 [feature.md](f87-preview-amount-decimals/feature.md);规格见 [spec.md](f87-preview-amount-decimals/spec.md);2026-12-27 完成,本地合并提交 f0d9175c,记录见 [code-ledger.md](f87-preview-amount-decimals/code-ledger.md))

## status: done(F86 ✅、F87 ✅,2026-12-27——R24 sprint-2 两票都完成并本地合并)
