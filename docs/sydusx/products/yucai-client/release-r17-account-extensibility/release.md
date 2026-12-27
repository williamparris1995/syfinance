# Release R17 — 账户扩展性(account-extensibility)

> /sydusx-portfolio 2026-10-09 立项。product checkpoint:重读 [vision.md](../vision.md),Product Goal(可分发的商业级个人专业理财客户端、19 模块行业级)ongoing;账户模块扩展性在 vision「功能对标模块」路径内。
> 起因:用户 2026-10-09 三轮设计对谈——①平安现金分期(并入卡账单)vs e招贷(独立账户)行为区分(已随 `b6205457` 落 main);②行业调研(Beancount/GnuCash/钱迹/小星记账/YNAB/Monarch/Firefly III)验证御财「负债载体户+卡镜像账单」结构为复式账主流;③账户字段审计定案:体系不重构,通电休眠扩展点(parentId/isSystem 有 transaction 分类模块先例),死列(sortOrder/chartCode)留待契约变更顺带清理。

## Release Goal

账户体系在不重构 schema 的前提下具备产品扩展能力:花呗/白条等常见信用产品经预设模板一键接入(creditCard 类别);卡贷载体户退出用户视野(isSystem 激活);挂接卡的已用/可用额度计入未出账分期占用(银行口径);loan/invest 字段组在挂债/持仓时降级只读,消除双重表示漂移。

## Decisions(用户拍板 2026-10-09)

- **编号 = R17**:账户扩展性包用 R17;R16 立项时「待摊引擎 R17 候选」仅为备忘,顺延为 R18 候选。
- **Sprint = 两段,治欠账先行**:sprint-1 = F49/F50/F51 三张独立小票(依赖 `b6205457` 的 e招贷解挂);sprint-2 = F52 预设层(含花呗/白条产品口径调研,体量独立)。小票先落地不被大票阻塞。
- **前置 WIP 处置 = 验证后落 main**:`ee57fefa`(e招贷独立账单账户 + design_kit 治理复合提交;2496 测全绿 + analyze 20 error 全 pbserver 基线;design_kit 生成产物已出索引+包级 .gitignore)。
- **结构定案(对谈+调研+审计支撑)**:账户体系与分类不重构;花呗/白条走 creditCard 类别+预设,零 schema 改动;per-product 属性(如「不参与支付推荐」)不加 STI 列,metadata JSON 方向仅在 F52 spec 评估(需 proto 变更,默认不做)。依据存项目记忆 `account-fields-audit`。
- **F57 期表首期锚点选项(sprint-2 候选,2026-10-10 立)**:根因=F50 对账定位的「四笔期表各晚一期」——生成器 `_cardLoanScheduleDates` 假设「起始日==账单日→本期账单已出,首期顺延下月」,而平安现金分期/财智金在「放款日==账单日」形态下**当期即扣**(银行侧剩余 4/4 精确差一期月供;分歧窗口仅此一天,其余形态两语义同归)。票面:①建债表单(分期类目)加「首期当期即扣/次期起扣」选项,默认次期(现约定);②生成器按选项分叉(不动 recurrence 引擎 nextAfter pinned 契约,分叉在本层);③存量不迁移(TS4 已人工对齐);④与 F52 可组合——预设模板按银行产品携带默认值(平安/广发现金分期模板默认当期即扣)。验收:当期即扣新建 → 首期=放款当月账单日;默认路径逐分不变(回归钉死)。

## Sprint roster

- [x] [sprint-1](sprint-1/sprint.md) — F49 isSystem 激活·载体户隐藏 / F50 卡贷额度占用重落 / F51 loan·invest 双重表示规则化 ✅(2026-10-10 三票收官;sprint-2 F52+F57 待立项)
- [x] [sprint-2](sprint-2/sprint.md) — F52 花呗/白条等建户预设模板层 + F57 期表首期锚点选项 ✅(2026-10-12 两票收官=R17 功能面 done;已随 v1.1.1 发布 2026-10-21,2026-12-27 补记)

## Done criteria

1. 载体户不再以平级账户行露出:卡贷自动建户置 isSystem=true,账户页列表/建户下拉/相关聚合过滤;卡详情还款计划面板与债务页「信用卡账单分期」分组既有露出保留;净资产计算不受过滤影响。
2. 挂接卡(平安/广发口径,并入模式)的「已用/可用额度」计入卡贷未出账占用;占用口径(银行全额 vs 钱迹本金)F50 spec 拍板;e招贷独立账单户不计入任何卡占用。
3. loan/invest 字段组在账户挂债/持仓时只读降级(以债务/holding 数据为准,UI 提示来源),无挂接时维持手动编辑;不迁移不删列。
4. F52:花呗/白条(及常见银行)预设模板,creditCard 类别,预填额度/账单日/还款日;零 proto 改动(F49-F51 预计同,若镜像链确需 server 透传 isSystem 则在对应 spec 显式拍板)。
5. 全门:flutter test 全绿 + analyze 基线 + `make client-e2e`(零 proto 改动免 go 门)。

## status: done(2026-10-12 两 sprint 五票全落=R17 功能面收官;已随 v1.1.1 发布 2026-10-21,2026-12-27 补记)
