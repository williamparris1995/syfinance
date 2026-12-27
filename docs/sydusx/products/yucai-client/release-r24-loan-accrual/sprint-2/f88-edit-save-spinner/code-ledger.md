# Code ledger: F88 编辑借款与借出款时保存后一直转圈

执行方式:就地做(用户 2026-12-27 在选项卡里选「立票现在就修」;两行 `buildWhen` 加测试,不派实现子代理、不另写设计与实现计划;评审另派全新上下文的只读评审)。控制器在本会话里按 `sydusx-debug` 先查根因,再按 `sydusx-tdd` 先写测试、看到测试失败再改实现。工作目录 `.claude/worktrees/r24-f88`,分支 `feature/r24-f88`,起点提交 `775232f9`(本地 main)。提交与合并都等用户发话。

## 裁定(先于实现入账)

- 裁定:立票现在就修 · 2026-12-27 用户在选项卡里选(推荐项),没有选「先只登记,不改」;看过根因说明(编辑路由在保存时把表单换成加载占位,数据已落库)· 做法:两条编辑路由的 builder 加 `buildWhen`,补经过真实路由保存的测试,先红后绿;票挂在哪儿另问一次 · 错了的代价:main 上多一笔可以撤回的修复。
- 裁定:票挂在 R24 下、编号 F88 · 用户同日选(推荐项),没有选「新开 R26」和「挂在 R25 下」· R24 的状态改回 pending,修完合并后再改回 done。
- 裁定:合回本地 main · 2026-12-27 用户在选项卡里选(推荐项),没有选「推送并开 PR」和「分支保持原样」(此时修复与文档已在分支上提交,工作树里的门全部通过)· 做法:以合并提交并进本地 main,不推送;合并后在主检出过门——停开发版之前先备份真库,全量、静态检查、`ui_check`、真壳端到端,再重启开发版、比对 33 张表,最后写收口文档 · 错了的代价:main 上多一笔可以撤回的合并。

## 根因(sydusx-debug 第 1 到 3 阶段,2026-12-27)

证据都在仓库外 `.tmp_forensics/f87_preview_decimals/`(查根因时 F87 刚收口,证据落在它的目录里)。

- 现象:用户在开发版里编辑微粒贷那笔借款(改成「还款日 10 + 按日计息」),点保存后界面一直转圈。
- 日志(第 1 步,先读报错):开发版这一轮的控制台日志与 `error.log` 里,当天只有一条异常——18:20:36 离开账户详情页时的调试断言(`account_detail_page.dart` 的 dispose 里同步通知全局标题,在框架锁定期触发 `markNeedsBuild`;F84 收尾时已登记的 backlog 票)。保存那一刻没有任何报错,也没有成功记录。
- 数据层:对真库做在线备份(只读)比对——那笔借款 18:32:44.599 更新(版本 1 → 2,「按日计息、还款日 10」),WAL 最后一次写入 44.606,控制台 44.650 打出列表加载完成;期表 24 期已重排。写入是成功的。
- 运行中的应用(经 Dart VM 服务做只读探针,不暂停、不改任何东西):`getIt<DebtBloc>()` 单例的状态是 `DebtsLoaded`;控件树里四个 `DebtBloc` 的 builder,第四个(编辑路由自己那个,不是单例)状态是 `DebtsLoaded`、子树里有唯一一个在转的 `CircularProgressIndicator`;`DebtFormPage` 在树里是 0 个;那条路由完全展开,前面挡着一层 `ModalBarrier`。
- 代码(第 5 步,顺着数据流往回追):编辑路由 `router.dart` 的 `/debts/:id/edit` 单独建一个 `DebtBloc`、进入时发 `LoadDebtRequested`;builder 只在 `DebtDetailLoaded` 时画表单,其余状态画加载占位。`DebtBloc._onUpdate` 先 `emit(DebtSubmitting)`,成功后 `add(LoadDebtsRequested())`(`DebtLoading` → `DebtsLoaded`)。表单页自己靠 `BlocListener`(提交之后遇到 `DebtsLoaded` 或 `DebtError` 就收尾并 pop)关页面。
- 因果链:点保存 → `DebtSubmitting` → 编辑路由的 builder 把表单换成加载占位(下一帧)→ 表单连同它的监听器一起被卸载 → 写入成功、状态走到 `DebtsLoaded` → 没有人再关页面。保存失败(`DebtError`)同样停在加载占位上,既不回表单也不提示。
- 途中被推翻的两个推断(都靠实测纠正):先以为 bloc 停在 `DebtSubmitting`、写入之后卡在数据层——读到的是列表页单例的状态;再以为表单还开着、卡在收尾——控件树里表单已经是 0 个。
- 对照物(第 2 阶段):交易记录的编辑路由(同一个文件)多了 `buildWhen`,只跟「详情加载中 / 已加载 / 出错」三种状态;表单显示出来之后,提交中、列表刷新这些状态流过去时表单原地不动。
- 来历:`git log -L` 查到编辑路由的这道门 2026-07-08 随路由一起进来(提交 `2da6fc77`),之后这几行没有动过;`DebtSubmitting` 从 bloc 的第一笔提交(2026-06-26)起就有。借出款的编辑路由同构。真库里 9 月 17 日、9 月 20 日、10 月 16 日各有一批像是从表单改过的单行更新(版本号递增、时间戳各不相同);9 月 18 日的台账里记过「编辑后提示无法正确保存、库里已落库」,很可能是同一个问题,当时归因到了详情页刷新——没有实证,只记「很可能」。
- 假设(第 3 阶段):编辑路由的 builder 不跟提交与刷新状态重建,表单在保存期间保持挂载,它的监听器就能在成功时关页面、失败时提示。运行中的应用的状态(路由 bloc 停在 `DebtsLoaded`、占位在转、表单 0 个)与这条假设逐项吻合;修法用先红后绿的测试再验一遍。
- 测试为什么没拦住:`debt_form_page_test.dart` 直接泵 `DebtFormPage`;`router_test.dart` 只断言能进到 `/debts/new`、`/debts/:id` 这些路由,没有进过编辑路由;真壳端到端没有「编辑并保存」的用例。

## 做法

- 先红:`test/app/router_test.dart` 里加经过真实路由的用例——夹具沿用同一个文件里既有的 `buildRouter` + 注册进 getIt 的 mock 仓库,直接进编辑路由,等表单出来后点表单里的「保存」。
- 后绿:最终形态是两条编辑路由各套一个有状态的小部件 `_DebtEditGate`(原来的 `BlocBuilder` 挪进它里面,`buildWhen` 写在它那里)——表单显示过一次之后不再跟着提交与刷新状态重建,表单在保存期间保持挂载,它的监听器就能在成功时关页面、失败时提示。第一版是两条路由共用的谓词函数 `_editRouteBuildWhen`,评审之后换成这一版,经过见下面的任务记录与「评审与修复轮」。
- 真壳:新文件 `integration_test/ui_debt_edit_save_test.dart`,建一笔借款 → 债务管理 → 详情 → 编辑 → 保存 → 回到详情页。

## 任务记录(2026-12-27)

证据在仓库外 `.tmp_forensics/f88_edit_save_spinner/`。

- 先红 · 四条用例,改前 `+1 ~0 -3`(`red_router.log`):加载占位那条钉的是不变的行为,改前就是绿的;借款成功、借款失败、借出款成功三条都红在「点完保存的那一帧,表单在树里是 0 个」(`Expected: exactly one matching candidate / Found 0 widgets with type "DebtFormPage"`)。借出款那条同时在测试里复现了「借出款编辑路由同构」的说法。
- 后绿第一版,错 · 先写的是 `buildWhen: (prev, curr) => prev is! DebtDetailLoaded`,以为 `prev` 是上一次被放行的状态;三条照旧红在同一步(`green_router.log`,仍是 `+1 ~0 -3`)。读 flutter_bloc 8.1.6 的源码(`bloc_listener.dart` 的 `_subscribe`):每收到一个状态都无条件更新 `_previousState`,所以 `prev` 是上一个发出来的状态——`DebtSubmitting` 被挡掉了,随后写后刷新的 `DebtLoading → DebtsLoaded` 里 `prev` 是 `DebtLoading`,照旧放行、照旧换成占位。从备份按字节还原 `router.dart`(`cmp` 相同)再改,没有在错的版本上叠改。
- 后绿第二版 · `_editRouteBuildWhen(prev, curr)` = `curr is DebtDetailLoaded || prev is DebtInitial || (prev is DebtLoading && curr is DebtError)`:只跟详情加载完成之前(含加载失败那一帧)与详情刚加载完成那一帧,之后一律不跟。与交易编辑路由那行的差别:它放行自己的 Error 状态,在这里不能照搬——保存失败也是 `DebtError`,放行就会把表单换成占位。四条全过(`green_router2.log`,`+4 ~0 -0`);整份 `router_test.dart` 54 条全过。
- 变异核对的预演(写用例时想到的) · 谓词里的 `prev is DebtInitial` 管的是「初态 → 加载中」那一帧:去掉它界面不变(本来就在占位上),是等价变异;`prev is DebtLoading && curr is DebtError` 管的是初次加载失败那一帧,只有借出款路由的「加载失败」页能看出来——当时没有用例盖住,补了第五条(FR-3「借出款,加载失败」)。
- 真壳端到端 · 新文件 `integration_test/ui_debt_edit_save_test.dart`:DS 建一笔借款 → 债务管理 → 卡片点入详情 → 「编辑」(经真实的 `/debts/:id/edit`)→ 不改内容点「保存」→ 断言表单关掉、没有转圈的加载占位、详情页与它的「编辑」按钮回来,DS 侧版本号 +1。在修复后的树上通过(`e2e_ui_debt_edit_save_test.log`,`+1`,含构建 125 秒)。全新工作树先 `flutter pub get --offline` 一次(Windows 构建要它生成的插件软链接),留下七个生成文件的换行符幻影差异,收尾时还原。
- 变异核对(五条用例;先原样跑基线 `+5 ~0 -0`;每个变异都从按字节的参照件施加,跑完还原并与参照件比对相同)· 去掉借款编辑路由的 `buildWhen` 被杀(借款成功、借款失败两条);去掉借出款编辑路由的被杀(借出款成功那条);换回第一版的错谓词被杀(三条保存用例);谓词恒真被杀(同上三条);去掉「加载中 → 加载失败」那一帧被杀(借出款加载失败那条——就是为它补的);去掉「初态 → 加载中」那一帧存活,记等价:builder 第一次 build 时状态本来就是初态、画的已经是占位,这一帧放不放行界面相同。日志 `mut_baseline.log`、`mut_M1.log` 到 `mut_M6.log`。
- 静态检查(最终树)· 补第五条用例时 `dartz.Left(const ServerFailure(…))` 又多出 1 条 info,改成整体 const;之后 `dart analyze` 463 = 20 error + 39 warning + 404 info,与基线(同一棵树 F87 收口之后的 463)逐消息相同。
- 全量 · 工作树里 6 分 55 秒:4494 过 / 1 跳过 / 3 条存量红(基线 4489 加本票新增的 5 条;红的仍是 `test/assistant/data/tools/` 的那三条;跳过的是工作树里没有引擎资产的「真引擎冒烟」)。全量之后只动了一处测试里的 const 写法,改动所在的 `router_test.dart` 整份重跑 55 条全过。
- `ui_check`(工具与基线拷进工作树跑,跑完删掉)· 输出与主检出 F87 收口后的输出逐字相同,本票改的文件不在名单上,零新增。服务表检查 `OK: 2 products, 2 services, 14 interfaces`;`yucai/server` 与 `yucai/proto` 相对起点没有改动。

## 评审与修复轮(2026-12-27)

- 评审方式:全新上下文的任务级评审(子代理,只读、不跑 flutter),规格与质量两轴;报告在仓库外 `.tmp_forensics/f88_edit_save_spinner/review/report.md`,不入库。结论「修完之后可以合并」:Critical 没有,Important 三条(I-1 到 I-3),Minor 八条。评审者读源码独立核过 `buildWhen` 的 `prev` 语义,并把谓词在这条路由自己的 bloc 所有可能的状态序列上推了一遍(初次加载成功 / 失败、保存成功 / 失败、失败后重试、写后刷新失败)。
- I-1(Important)· 谓词分不开「初次加载失败」与「写后列表刷新失败」:两者都是 `DebtLoading → DebtError`,第三项照样放行,builder 用 `DebtError` 重建,表单被换成占位(借款路由是裸转圈,借出款路由是「加载失败」页)——本票的症状在一条少见的路径上还在。控制器对照 `debt_bloc.dart` 的 `_onLoadDebts` 核实属实:写入成功后 `add(LoadDebtsRequested())`,列表读失败就发 `DebtError`。绑定在线时写入与刷新是两次 RPC,第二次瞬时失败并不罕见 · 处理:照评审建议把门改成有状态的小部件(表单显示过一次之后一律不跟;标志不放在路由 builder 的闭包里,go_router 重建时会重新调 builder 而子树留着),先补「写入成功、刷新失败」的用例看它红,再改。
- I-2(Important)· 失败用例没断言「保存按钮恢复可点」;成功用例里「提交期间表单还在」那条断言分不开「提交中」与「已在退场」(桩在微任务里就走完,退场动画没完表单还在树里)· 控制器核实属实 · 处理:用 `Completer` 把 `update` 拦住,拦着的时候断言表单在、没有占位、整页 absorbing;放开后分别断言提示与恢复可点、详情页回来。宽布局下按钮不看提交中,「可点」从表单自己的 `AbsorbPointer` 上断言。
- I-3(Important)· 评审时 analyze 多 1 条 info、全量的证据还没落 · 核实:是门跑到一半时的日志;那处 const 随后已改,全量 4494 过 / 1 跳过 / 3 条存量红已落(见上)。修复轮之后在最终树上重跑。
- Minor 的处置:M-1(注释「之后一律不跟」在 I-1 那条上说过头)随 I-1 成真;M-2(`prev is DebtInitial` 是等价变异)随 I-1 去掉;M-3(用例块「下面四条」的数目、`pumpUntil` 参数顺序、`dart:async` 导入后缺空行)、M-4(新用例没像邻座那样设 1400×900)一并改;M-6(真壳用例在回归树上会等满 `pumpAndSettle` 的十分钟才失败)改成有界等待;M-8(规格里「新建一笔借款」改成「DS 预置」)改。M-5(保存后到页面关掉之间再点一次会带旧版本号再发一次更新——表单层、规格「不做的」,新建路由一直如此,评审者读代码推出来、没有实测)与 M-7(借款编辑路由初次加载失败仍是裸转圈,改前如此、FR-3 明说不改)不在本票,留给用户判断。

## 修复轮收尾(2026-12-27)

- I-1 先红 · 补第六条用例「写入成功,但随后的列表刷新失败」:`update` 直接放行成 `Right`,`list` 桩成 `Left(ServerFailure('刷新失败'))`。在第一版的谓词上红——断言「表单还在」时报 `Found 0 widgets with type "DebtFormPage"`(`red2_router.log`,`+5 ~0 -1`)。
- I-1 后绿 · `_DebtEditGate`:一个有状态的小部件,原来的 `BlocBuilder<DebtBloc, DebtState>` 挪到它里面,`buildWhen` 只做两件事——表单显示过一次(`_formShown`)就一律不跟;收到的状态是 `DebtDetailLoaded` 时先记下「表单已经出来过」再放行。写成有状态的原因:单看收到的状态分不出是初次加载还是写后刷新(两次都是 `DebtLoading → DebtError`),只有 builder 自己记得「表单出来过没有」才分得开。标志放在这个部件的 State 里,不放在路由 builder 的闭包里——go_router 重建时会重新调 builder,下面的子树却留着,闭包里的变量会跟着重建丢掉。整份 `router_test.dart` 56 条全过(`green2_router.log`,`+56 ~0 -0`)。
- 真壳用例改有界等待(M-6)· 保存后不再 `pumpAndSettle`,改成每 250 毫秒泵一帧、最多 40 帧,泵到表单关掉为止,再补半秒一帧。修复后的树上通过(`e2e_edit_save_v2.log`,`+1`,含构建 69 秒)。
- 真壳变异 · 借款编辑路由绕过门(换回没有 `buildWhen` 的 `BlocBuilder`):84 秒内红在「没有停在路由的加载占位上」那一行——树里有 1 个在转的 `CircularProgressIndicator`(`e2e_gate_mut_G4.log`)。改有界等待之前同一个变异 533 秒都没跑完(`e2e_mut_M1.log`):`pumpAndSettle` 要等满自己的十分钟超时才肯失败。
- 变异核对(最终形态,六条用例;先原样跑基线 `+6 ~0 -0`;每个变异都从按字节的参照件施加,跑完还原并与参照件比对相同):
  - 门不再停(去掉「表单出来过就一律不跟」)被杀:借款成功、借款失败、借款刷新失败、借出款成功四条红;`mut2_G1.log`。
  - 门不记「表单出来过」被杀:同上四条;`mut2_G2.log`。
  - 记错时刻(把「加载失败」当成表单出来过)被杀:同上四条;加载占位与借出款加载失败两条照旧绿。`mut2_G3.log`。
  - 借款编辑路由绕过门被杀:借款的成功、失败、刷新失败三条;`mut2_G4.log`。
  - 借出款编辑路由绕过门被杀:借出款成功一条;`mut2_G5.log`。
  - 这一轮没有等价变异:第一轮那条(`prev is DebtInitial`)的分支已经不在了。
- 静态检查(最终树)· `dart analyze` 463 = 20 error + 39 warning + 404 info,与基线逐消息相同(`an_f88_gate_final_compare.txt`)。
- 全量(最终树)· 9 分 07 秒:4495 过 / 1 跳过 / 3 条存量红(基线 4489 加本票的 6 条;红的仍是 `test/assistant/data/tools/` 的那三条;跳过的仍是工作树里没有引擎资产的「真引擎冒烟」)。`ui_check` 输出与主检出 F87 收口后的逐字相同;服务表检查 `OK: 2 products, 2 services, 14 interfaces`;`yucai/server` 与 `yucai/proto` 相对起点没有改动。整轮门跑完,工作树的状态与开跑前相同,`router.dart` 与参照件比对相同。

## 收口记录(2026-12-27)

- 裁定先入账:用户在选项卡里选「合回本地 main」,记在上面的裁定里(分支提交 905c7104),再合并。
- 合并:以合并提交 31aec184 并进本地 main(父提交 775232f9、905c7104),合并树与分支树相同;不推送。主检出里另一个会话未提交的 `AGENTS.md`、`CLAUDE.md` 与未入库的文件没有动。
- 停开发版之前:对真库做在线备份(`yucai_f88_pre_stop.db`:完整性 ok、结构版本 18、33 张表)并打快照,先跟用户说了一声,再只停开发版那一个进程(按可执行文件的路径核对过,安装版没有开)。开发版里停在加载占位上的那条编辑路由随重启消失。
- 主检出的门(合并后):全量 7 分 59 秒,4496 过 / 0 跳过 / 3 条存量红——分支上 4495 过 / 1 跳过,主检出里真跑并通过的是「真引擎冒烟」,红的仍是 `test/assistant/data/tools/` 的那三条;`dart analyze` 464 = 20 error + 40 warning + 404 info,与合并前逐消息相同;`ui_check` 输出与合并前逐字相同;整轮跑完主检出的状态与开跑前相同。真壳端到端(共用测试库,先后跑):`ui_debt_edit_save_test` 1 条、`ui_collect_form_test` 1 条、`link_receivable_collect_test` 3 条全过。
- 重启开发版与真库比对:用合并后的 main 重启开发版;启动稳定之后再做一次在线备份(`yucai_f88_post_restart.db`),停机前与重启后的 33 张表逐表相同。
- 留给用户的:在重启后的开发版里再编辑保存任意一笔借款或借出款,确认回到详情页;评审留下的两条观察(M-5 保存后到页面关掉之间再点一次保存、M-7 借款编辑路由初次加载失败仍是裸转圈)记在 feature 页的「不做的」里,要不要另立票等用户说。
- 裁定:收口文档的提交 · 2026-12-27 用户在选项卡里选「提交收口文档」(推荐项),没有选「先不提交」· 做法:六份文件(portfolio progress、R24 release、sprint-2 sprint、本票的 feature / spec / 台账)按点名路径提交到本地 main,一笔 docs 提交,不推送;这条裁定随同一笔进 · 错了的代价:main 上多一笔可以撤回的文档提交。
- 手动验收 · 2026-12-27 用户在重启后的开发版(合并后的 main)里编辑保存之后答复「通过」,「保存后回到详情页」由用户亲手确认。评审留下的两条观察,用户问的是什么意思;控制器重读实现核实后解释——连点那一条,没选合同附件时页面在同一个事件循环里就关掉、第二次点击插不进来,带了附件要先拷文件时窗口才真的存在,且带旧版本号的第二次写入会被数据层拒掉(`debt_local_ds.dart` 的「数据已过期，请刷新后重试」);两条都不在本票,立不立票等用户说。
