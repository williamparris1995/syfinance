# Sprint 2 — 借出款利息记成收入;表单预览金额到分;编辑保存收尾

> /sydusx-portfolio 2026-12-27 立项落档(F77 收尾之后,用户在选项卡里选「立票，开始需求分析」,并裁定这张票放进 R24 的 sprint-2、编号 F86)。
>
> 2026-12-27 追加:F86 合并、R24 收官之后,用户做微粒贷手动验收时提出表单右侧的还款计划预览没有两位小数,裁定立 F87 放进本 sprint(选项卡:现在就小修、挂在 R24 下)。
>
> 2026-12-27 再追加:F87 收口之后,用户在应用里编辑微粒贷并保存,界面一直转圈(库里已落库);查出是编辑路由把表单换成了加载占位,裁定立 F88 放进本 sprint(选项卡:立票现在就修、挂在 R24 下)。

## Sprint Goal

借出去的钱每期收回来的利息记成收入:借出款账户只减本金,利息进收入账户,借入、借出两个方向的记账对称。只改本机路径;登录在线时的服务端口径另立票(见 [release.md](../release.md) 的 backlog)。2026-12-27 追加第二票 F87:借款与借出款表单右侧的预览卡金额到分,只改显示。2026-12-27 再追加第三票 F88:借款与借出款的编辑路由在保存期间保持表单,成功后回到详情页,失败时留在表单并提示。

## Features

- [x] **F86 借出款利息记成收入** — 借出款每期收款与提前结清(F77)收到的钱拆成两段:本金冲减借出款账户,利息记进收入账户;无息期次不产生利息腿。(依赖 F76 的期表利息与 F77 的提前结清;2026-12-27 立项,同日规格与设计经用户批准,见 [feature.md](f86-receivable-interest-income/feature.md);2026-12-27 完成,本地合并提交 c0d1618e,记录见 [code-ledger.md](f86-receivable-interest-income/code-ledger.md))
- [x] **F87 表单预览金额到分** — 借款与借出款表单右侧的还款计划预览卡,所有金额改成两位小数与千分位;只改显示,计算不动。(2026-12-27 立项并开工,见 [feature.md](f87-preview-amount-decimals/feature.md);规格见 [spec.md](f87-preview-amount-decimals/spec.md);2026-12-27 完成,本地合并提交 f0d9175c,记录见 [code-ledger.md](f87-preview-amount-decimals/code-ledger.md))
- [x] **F88 编辑借款与借出款时保存后一直转圈** — 编辑路由在保存期间保持表单:成功后回到详情页,失败时留在表单并提示;不再停在加载占位上。(2026-12-27 立项并开工,见 [feature.md](f88-edit-save-spinner/feature.md);规格见 [spec.md](f88-edit-save-spinner/spec.md);2026-12-27 完成,本地合并提交 31aec184,记录见 [code-ledger.md](f88-edit-save-spinner/code-ledger.md))

## status: done(F86 ✅、F87 ✅、F88 ✅,2026-12-27——R24 sprint-2 三票都完成并本地合并)
