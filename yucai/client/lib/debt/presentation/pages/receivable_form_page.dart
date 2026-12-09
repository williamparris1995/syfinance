import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:yucai_client/account/domain/entities/account_entity.dart';
import 'package:yucai_client/account/domain/repositories/account_repository.dart';
import 'package:yucai_client/account/domain/value_objects.dart';
import 'package:yucai_client/core/recurrence/next_after.dart';
import 'package:yucai_client/core/recurrence/recurrence_rule.dart';
import 'package:yucai_client/core/recurrence/recurrence_rule_editor.dart';
import 'package:yucai_client/core/recurrence/recurrence_rule_text.dart';
import 'package:yucai_client/core/theme/app_design.dart';
import 'package:yucai_client/core/widgets/amortization_preview.dart';
import 'package:yucai_client/core/widgets/detail_title_sync.dart';
import 'package:yucai_client/core/widgets/form_leave_guard.dart';
import 'package:get_it/get_it.dart';
import 'package:yucai_client/core/data_refresh.dart';
import 'package:yucai_client/core/di/injection.dart';
import 'package:yucai_client/core/session_mode/session_mode_tracker.dart';
import 'package:yucai_client/core/widgets/app_toast.dart';
import 'package:yucai_client/currency/domain/currency_convert.dart';
import 'package:yucai_client/debt/data/contract_attachment_store.dart';
import 'package:yucai_client/debt/domain/amortization_schedule.dart';
import 'package:yucai_client/debt/domain/entities/debt_entity.dart';
import 'package:yucai_client/debt/domain/interest_rule.dart';
import 'package:yucai_client/debt/domain/repayment_day.dart';
import 'package:yucai_client/debt/domain/value_objects.dart';
import 'package:yucai_client/debt/presentation/bloc/debt_bloc.dart';
import 'package:yucai_client/debt/presentation/bloc/debt_event.dart';
import 'package:yucai_client/debt/presentation/bloc/debt_state.dart';
import 'package:yucai_client/debt/presentation/widgets/debt_guarantor_contract_fields.dart';
import 'package:yucai_client/debt/presentation/widgets/interest_rule_field.dart';
import 'package:yucai_client/debt/presentation/widgets/repayment_day_field.dart';
import 'package:yucai_client/transaction/presentation/widgets/responsive_layout.dart';

/// 债权表单页（创建 + 编辑模式）。结构对齐 [DebtFormPage]，语义换成
/// BorrowedOut（别人欠我 / 应收）。对齐 OD 原型 receivable-form.html / tablet /
/// mobile。
///
/// 与 [DebtFormPage] 的关键差异（这是本页存在的全部理由）：
///  1. **type 固定 `DebtType.borrowedOut`**：不渲染债务方向选择器；提交时
///     `CreateDebtParams(type: DebtType.borrowedOut)`（[DebtFormPage] 走默认
///     borrowedIn）。编辑模式同样保持 borrowedOut（债权编辑仍是债权）。
///  2. **关联账户 = asset 应收**（category `AccountCategory.otherAsset`）：
///     收回的本息计入此资产账户。`[DebtFormPage]` 关联 liability/loan 账户
///     （我欠别人的负债侧）；本页用 `category == otherAsset` 过滤（应收/其他资产）。
///  3. **Label 收款语义**：债务人 / 借出本金 / 收款计划预览 / 收款日 /
///     创建债权 / 保存（非 债权人 / 借款本金 / 还款计划 / 记账）。
///
/// 提交 → dispatch [CreateDebtRequested] / [UpdateDebtRequested] → 成功后 pop。
/// DebtBloc 由 router provide（Task 10）；本页 `context.read<DebtBloc>()`。
///
/// - [existing] == null：创建模式（dispatch CreateDebtRequested）。
/// - [existing] != null：编辑模式（预填字段，dispatch UpdateDebtRequested）。
///   对齐 `account_form_page.dart` / `DebtFormPage` 的 existing edit 模式。
///
/// 可选 [initialStartDate] / [initialDueDate] / [initialAccountId] 供测试
/// 直接 seed 表单状态，避免在 widget test 里驱动 showDatePicker（仅创建模式生效）。
class ReceivableFormPage extends StatefulWidget {
  const ReceivableFormPage({
    super.key,
    this.existing,
    this.initialStartDate,
    this.initialDueDate,
    this.initialAccountId,
    this.initialSourceAccountId,
    this.initialCollectionAccountId,
  });

  /// 编辑模式传入的现有 Debt；null = 创建模式。
  final Debt? existing;
  final DateTime? initialStartDate;
  final DateTime? initialDueDate;
  final String? initialAccountId;
  /// 测试 seed:借出来源账户(仅创建模式生效,避免 dropdown 交互)。
  final String? initialSourceAccountId;
  final String? initialCollectionAccountId;

  @override
  State<ReceivableFormPage> createState() => _ReceivableFormPageState();
}

class _ReceivableFormPageState extends State<ReceivableFormPage> {
  final _formKey = GlobalKey<FormState>();
  final _counterpartyCtrl = TextEditingController();
  final _principalCtrl = TextEditingController();
  final _rateCtrl = TextEditingController();
  // 应收追踪字段(Task 11):联系方式 / 合同借据编号(可选自由文本)。
  final _contactCtrl = TextEditingController();
  final _contractRefCtrl = TextEditingController();

  // 担保人与合同文件(2026-09 用户需求,可选)。
  final _guarantorNameCtrl = TextEditingController();
  final _guarantorContactCtrl = TextEditingController();
  StagedContractFile? _stagedFile; // 选中即暂存(源文件可能临时失效)
  String? _existingAttachmentName; // 编辑态已有附件名(null = 无)

  /// 债权子类型 key（ReceivableSubtypes.personal / business / family / other）。
  /// 存 **key**（非中文 label）—— 判断用 const，UI 显示 labels[key]。提交时
  /// 透传 CreateDebtParams.subtype。债权无信用卡，不驱动任何字段（区别于
  /// DebtFormPage 的 credit-card 区块）。
  String _subtypeKey = ReceivableSubtypes.business;
  AmortizationMethod _amortization = AmortizationMethod.equalPrincipalInterest;

  /// 关联应收账户（asset / otherAsset）。null = 未选。
  String? _accountId;
  /// borrowedOut 双写:借出资金来源账户（cash asset,非应收）。null = 未选。
  String? _sourceAccountId;
  /// 回款关联账户(应收收回本息计入的 asset 账户)。null = 未选。
  /// 与 _accountId(关联应收账户)区分:_accountId 是 receivable 自身挂账的
  /// otherAsset 账户;collectionAccountId 是回款流入的现金/储蓄账户(可空,
  /// 后续收款记录时再指定)。对齐 proto DebtDTO.collection_account_id。
  String? _collectionAccountId;
  DateTime? _startDate;
  DateTime? _dueDate;

  // ---- 周期规则(类 Google Calendar;lumpSum 不参与)与期数双模式 ----
  RecurrenceRule _rule = const RecurrenceRule();
  bool _byPeriods = false; // true = 按期数(N 期,due 自动推导)
  final _termPeriodsCtrl = TextEditingController(text: '12');
  // F75 独立还款日(每月 1-31 日;留空 = 跟借出日同一天)。编辑时从实体回显;
  // 表单内部的周期规则始终不带固定日(见 initState)。
  final _repaymentDayCtrl = TextEditingController();
  // F76 计息规则:按期(默认)/ 按日计息。编辑时从实体回显;只在适用的周期下生效
  // (见 _interestRuleApplies),不适用时预览与保存都按期。
  InterestRule _interestRule = InterestRule.period;

  /// 应收账户候选（AccountRepository.list filter category == otherAsset）。
  List<Account> _accounts = const [];
  /// 来源账户候选（asset 且 category != otherAsset:储蓄/投资等流动资产）。
  List<Account> _sourceAccounts = const [];
  bool _accountsLoading = true;

  /// mobile step wizard 当前步（0/1/2）。
  int _step = 0;

  bool _submitted = false;

  Debt? get _existing => widget.existing;
  bool get _isEdit => _existing != null;

  // ---- F59 FR-5(ADR-3):脏态追踪(首改即脏粗粒度)+ 三级面包屑注入串 ----

  /// 首改即脏:任一字段首次用户编辑置位;净态离开(系统返回/面包屑)零摩擦,
  /// 脏态经 FormLeaveGuard 弹「未保存的修改」确认。提交成功的程序化 pop
  /// 不经 canPop 判定,不受守卫影响。编辑态预填在 initState 内(早于监听
  /// 注册)天然不置脏。
  bool _dirty = false;

  /// 置脏(首改即脏):翻转时 setState 重建 FormLeaveGuard(PopScope 的
  /// canPop 随动)。已脏直接返回。
  void _markDirty() {
    if (_dirty) return;
    setState(() => _dirty = true);
  }

  /// 三级面包屑注入串:创建 =「新建债权」;编辑 =「编辑 · {债务人}」
  /// (existing 经构造参数注入,加载即有值)。
  String get _crumbTitle {
    final e = _existing;
    return e == null ? '新建债权' : '编辑 · ${e.counterparty}';
  }

  static const _amortizations = <AmortizationMethod>[
    AmortizationMethod.equalPrincipalInterest,
    AmortizationMethod.equalPrincipal,
    AmortizationMethod.lumpSum,
    AmortizationMethod.interestFirst,
  ];

  @override
  void initState() {
    super.initState();
    final e = _existing;
    if (e != null) {
      // 编辑模式：预填所有可编辑字段（counterparty / 本金 / 利率 / 摊还 / 日期 /
      // 关联账户）。对齐 DebtFormPage 的 existing 预填。UpdateDebtParams 仅
      // 回传 counterparty + interestRate + version，其余字段仅供预览一致性展示。
      _counterpartyCtrl.text = e.counterparty;
      _principalCtrl.text =
          (e.totalPrincipalCents / 100).toStringAsFixed(2);
      _rateCtrl.text = (e.interestRate * 100)
            .toStringAsFixed(4)
            .replaceFirst(RegExp(r'0+$'), '')
            .replaceFirst(RegExp(r'\.$'), '');
      _amortization = e.amortization;
      // F76 计息规则:库里存的是什么就回显什么(不适用的周期下显示成按期)。
      _interestRule = e.interestRule;
      _startDate = e.startDate;
      _dueDate = e.dueDate;
      // F75 独立还款日:规则里不带固定日,还款日单独回显到输入框(借出款没有
      // 卡贷,固定日一律是还款日)。
      _rule = e.rule.copyWith(billingDay: 0);
      if (e.billingDay > 0) _repaymentDayCtrl.text = '${e.billingDay}';
      _accountId = e.accountId;
      // 子类型 key 预填（空 → business 默认，避免 const 判断落空）。
      _subtypeKey = e.subtype.isEmpty ? ReceivableSubtypes.business : e.subtype;
      // 应收追踪字段(Task 11):contact / contractRef / collectionAccountId
      // 预填,使编辑模式可见当前值。空 collectionAccountId(null)→ dropdown 无选中。
      _contactCtrl.text = e.contact;
      _contractRefCtrl.text = e.contractRef;
      _collectionAccountId = e.collectionAccountId;
      _guarantorNameCtrl.text = e.guarantorName;
      _guarantorContactCtrl.text = e.guarantorContact;
    } else {
      // 创建模式：测试 seed 参数。
      _startDate = widget.initialStartDate;
      _dueDate = widget.initialDueDate;
      _accountId = widget.initialAccountId;
      _sourceAccountId = widget.initialSourceAccountId;
      _collectionAccountId = widget.initialCollectionAccountId;
      // collectionAccountId 创建模式默认 = 来源账户(借出资金同账户回款,
      // 常见场景);用户可改。null = 未选 → submit 时校验拦截。
      _collectionAccountId = _sourceAccountId;
    }
    _loadAccounts();
    _loadSourceAccounts();
    if (_isEdit) _loadAttachment();
    // 输入变化即重算预览(principal/rate/dates/amortization 都是 setState 触发)。
    // F59 FR-5:全字段首改即脏(controller 口径;预填已先行完成不置脏)。
    // setState 同时驱动 F63 FR-2 提交钮门(_canSubmit 依赖 controller 文本)
    // 重估 —— enterText 后按钮禁用态即时翻转。
    for (final c in [
      _counterpartyCtrl,
      _principalCtrl,
      _rateCtrl,
      _contactCtrl,
      _contractRefCtrl,
      _guarantorNameCtrl,
      _guarantorContactCtrl,
      _termPeriodsCtrl,
      _repaymentDayCtrl,
    ]) {
      c.addListener(() {
        _markDirty();
        setState(() {});
      });
    }
  }

  @override
  void dispose() {
    // F59 FR-5:离开表单清注入标题(guarded getIt:harness 未注册时跳过)。
    scheduleDetailTitleClear();
    _counterpartyCtrl.dispose();
    _principalCtrl.dispose();
    _rateCtrl.dispose();
    _contactCtrl.dispose();
    _contractRefCtrl.dispose();
    _guarantorNameCtrl.dispose();
    _guarantorContactCtrl.dispose();
    _termPeriodsCtrl.dispose();
    _repaymentDayCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadAccounts() async {
    // 对齐 DebtFormPage._loadAccounts：getIt<AccountRepository>()，
    // 避免依赖 router provide。
    //
    // 关键差异：DebtFormPage 过滤 `accountType == liability`（我欠别人的负债）；
    // 本页过滤 `category == otherAsset`（应收 / 其他资产 —— 收回的本息计入的
    // 资产侧账户）。category 粒度比 accountType 更精确：otherAsset 是应收账款
    // 归属的具体分类（label「其他资产」，含「古董、字画、收藏品、保险现金价值」
    // 及应收语义），accountType.asset 会带上储蓄/投资等无关资产。
    try {
      final repo = GetIt.instance<AccountRepository>();
      final result = await repo.list();
      final list = result.fold((_) => const <Account>[], (l) => l);
      if (!mounted) return;
      setState(() {
        _accounts = list
            .where((a) => a.category == AccountCategory.otherAsset)
            .toList();
        _accountsLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _accountsLoading = false);
    }
  }

  Future<void> _loadSourceAccounts() async {
    // 来源账户 = 流动资产（储蓄/投资/黄金等 asset），排除应收（otherAsset）。
    // 借出本金从这类账户扣减；应收账户不应作为自己的来源。
    try {
      final repo = GetIt.instance<AccountRepository>();
      final result = await repo.list();
      final list = result.fold((_) => const <Account>[], (l) => l);
      if (!mounted) return;
      setState(() {
        _sourceAccounts = list
            .where((a) =>
                a.accountType == AccountType.asset &&
                a.category != AccountCategory.otherAsset)
            .toList();
      });
    } catch (_) {
      // 加载失败静默（_sourceAccounts 保持空，提交时校验会拦截）。
    }
  }

  // ===================== 收款计划预览（client-side） =====================

  /// F75 独立还款日:这笔借出款能否指定还款日(周期是月度按日期、不是一次性
  /// 还本付息;借出款没有信用卡分期和卡贷)。
  bool get _repaymentDayApplies => repaymentDayApplies(
      subtype: _subtypeKey, rule: _rule, amortization: _amortization);

  /// 生效的还款日(1 到 31;0 = 跟借出日同一天,或不适用)。输入不合法时按 0
  /// 处理,此时表单不可提交。
  int get _effectiveBillingDay => _repaymentDayApplies
      ? (parseRepaymentDay(_repaymentDayCtrl.text) ?? 0)
      : 0;

  /// 登录账号且在线时保存走服务端,服务端不认识还款日与计息规则 → 输入框灰显、
  /// 选择卡不可点,并写明原因。没注册会话模式判定器时(测试环境)按可编辑处理。
  bool get _localFieldLocked =>
      GetIt.instance.isRegistered<SessionModeTracker>() &&
      GetIt.instance<SessionModeTracker>().resolveDataRoute() ==
          DataRoute.boundRemote;

  /// F76 计息规则:这笔借出款能否指定计息规则(周期是每月按日期;借出款的分类
  /// 不会是卡贷或信用卡分期)。判断与借款表单同一个函数。
  bool get _interestRuleApplies =>
      interestRuleApplies(subtype: _subtypeKey, rule: _rule);

  /// 生效的计息规则:适用时取选中的值,否则按期。预览与提交参数都用它。
  InterestRule get _effectiveInterestRule =>
      _interestRuleApplies ? _interestRule : InterestRule.period;

  /// 表单规则带上生效的还款日(F75):预览、周期入口文字、提交参数都用它。
  RecurrenceRule get _effectiveRule =>
      _rule.copyWith(billingDay: _effectiveBillingDay);

  /// 月数 = (due - start) 的整月差。due ≤ start → 0。
  /// 当前生效的发生日序列(按期数模式含推导;空 = 输入不全)。
  List<DateTime> _effectiveDates() {
    if (_startDate == null) return const [];
    final term = _termPeriods();
    if (_byPeriods) {
      if (term <= 0) return const [];
      return scheduleDatesFrom(_effectiveRule, _startDate!, _startDate!, term);
    }
    if (_dueDate == null) return const [];
    return scheduleDatesFrom(_effectiveRule, _startDate!, _dueDate!, 0);
  }

  int _termPeriods() => int.tryParse(_termPeriodsCtrl.text.trim()) ?? 0;

  Future<void> _pickReceivableRule() async {
    final rule = await showRecurrenceRuleEditor(
      context,
      initial: _rule,
      anchor: RecurrenceAnchor.startDate, // 债权按日期锚定借出日
    );
    if (rule != null) {
      _markDirty(); // F59 FR-5:周期规则 = 用户编辑
      setState(() => _rule = rule);
    }
  }

  /// 收款计划预览数据(规则驱动;镜像 DebtFormPage,收款语义 label)。
  AmortizationPreviewData? _computePreview() {
    final p = double.tryParse(_principalCtrl.text) ?? 0;
    final annualRate = double.tryParse(_rateCtrl.text) ?? 0;
    if (p <= 0 || _startDate == null) return null;
    final dates = _effectiveDates();
    if (dates.isEmpty) return null;
    final n = dates.length;
    final rate = annualRate / 100;
    // F76:逐期金额来自领域层的共用计算(与保存后的期表同一个来源),单位是分;
    // 新建表单没有已还期次,借出款没有利息减免。
    final rows = amortizationRows(
      method: _amortization,
      dates: dates,
      principalCents: (p * 100).round(),
      annualRate: rate,
      rule: _effectiveRule,
      interestRule: _effectiveInterestRule,
      startDate: _startDate!,
      lastPaidDate: null,
    );
    double yuan(int cents) => cents / 100.0;
    final totalInterest = rows.fold(0, (a, r) => a + r.interestCents);
    final totalPayment = p + yuan(totalInterest);
    final firstPayment = yuan(rows.first.principalCents + rows.first.interestCents);
    // 前 5 行。一次性还本付息只有一行,不走这里(按分支调用)。
    List<AmortizationPreviewRow> previewRows() => [
          for (var i = 0; i < (n < 5 ? n : 5); i++)
            AmortizationPreviewRow(
              index: i + 1,
              date: dates[i],
              principal: yuan(rows[i].principalCents),
              interest: yuan(rows[i].interestCents),
            ),
        ];

    switch (_amortization) {
      case AmortizationMethod.equalPrincipalInterest:
        return AmortizationPreviewData(
          label: '每期收款',
          headlineAmount: firstPayment,
          rows: previewRows(),
          n: n,
          totalInterest: yuan(totalInterest),
          totalPayment: totalPayment,
          annualRate: annualRate,
        );
      case AmortizationMethod.equalPrincipal:
        return AmortizationPreviewData(
          label: '首期收款',
          headlineAmount: firstPayment,
          rows: previewRows(),
          n: n,
          totalInterest: yuan(totalInterest),
          totalPayment: totalPayment,
          annualRate: annualRate,
        );
      case AmortizationMethod.interestFirst:
        // 先息后本:标题是每期利息;末期一次还本。
        return AmortizationPreviewData(
          label: '每期利息',
          headlineAmount: yuan(rows.first.interestCents),
          rows: previewRows(),
          n: n,
          totalInterest: yuan(totalInterest),
          totalPayment: totalPayment,
          annualRate: annualRate,
        );
      case AmortizationMethod.lumpSum:
        // 一次性还本付息只有一行,落在末个日期上。
        return AmortizationPreviewData(
          label: '到期总额',
          headlineAmount: p + yuan(totalInterest),
          rows: [
            AmortizationPreviewRow(
              index: 1,
              date: dates.last,
              principal: p,
              interest: yuan(totalInterest),
              isDue: true,
            ),
          ],
          n: n,
          totalInterest: yuan(totalInterest),
          totalPayment: p + yuan(totalInterest),
          annualRate: annualRate,
        );
    }
  }

  // ===================== 提交 =====================

  /// F63 FR-2:可提交聚合(原 toast 逐条条件合集;提交钮随本门禁用,
  /// 字段级原因由行内 validator 承载)。
  bool get _canSubmit {
    if (_counterpartyCtrl.text.trim().isEmpty) return false;
    if (_accountId == null) return false;
    final principal = double.tryParse(_principalCtrl.text) ?? 0;
    if (_principalCtrl.text.isEmpty || principal <= 0) return false;
    final rate = (double.tryParse(_rateCtrl.text) ?? 0) / 100;
    if (_rateCtrl.text.isEmpty || rate < 0) return false;
    if (_startDate == null) return false;
    // F75:还款日适用且输入不合法 → 不可提交(原因由输入框下方的红字说明)。
    if (_repaymentDayApplies &&
        parseRepaymentDay(_repaymentDayCtrl.text) == null) {
      return false;
    }
    if (_effectiveDates().isEmpty) return false;
    if (!_isEdit && _sourceAccountId == null) return false;
    if (!_isEdit &&
        (_collectionAccountId == null || _collectionAccountId!.isEmpty)) {
      return false;
    }
    return true;
  }

  void _submit() {
    // F63 FR-2:toast 逐条校验退役(行内 validator + 按钮门承载)。
    if (!_canSubmit) return;
    final principal = double.tryParse(_principalCtrl.text) ?? 0;
    // 输入为百分数(5=5%),存储小数(与 debt 表单同口径)。
    final rate = (double.tryParse(_rateCtrl.text) ?? 0) / 100;
    final dates = _effectiveDates();
    final effectiveDue = dates.last;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    _formKey.currentState?.save();
    _submitted = true;
    final principalCents = (principal * 100).round();
    final e = _existing;
    if (e != null) {
      // 编辑模式:UpdateDebtParams 回传 id / counterparty / interestRate / version
      // + Task 11 应收追踪字段(contact / contractRef / collectionAccountId)。
      // 后端暂不支持改本金/摊还/日期;type 保持 borrowedOut(债权编辑仍是债权)。
      context.read<DebtBloc>().add(UpdateDebtRequested(UpdateDebtParams(
            id: e.id,
            counterparty: _counterpartyCtrl.text.trim(),
            interestRate: rate,
            version: e.version,
            contact: _contactCtrl.text.trim(),
            contractRef: _contractRefCtrl.text.trim(),
            guarantorName: _guarantorNameCtrl.text.trim(),
            guarantorContact: _guarantorContactCtrl.text.trim(),
            collectionAccountId: _collectionAccountId,
            amortizationIndex: _amortization.index,
            dueDate: effectiveDue,
            termPeriods: _byPeriods ? dates.length : 0,
            cycle: _rule.cycleInt,
            interval: _rule.interval,
            weekdayMask: _rule.weekdayMask,
            monthlyMode: _rule.monthlyModeInt,
            nth: _rule.nth,
            // F75 还款日:新建和编辑都传生效值(不适用时为 0)。
            billingDay: _effectiveBillingDay,
            // F76 计息规则:新建和编辑都传生效值(不适用时为按期)。
            interestRule: _effectiveInterestRule,
          )));
    } else {
      // 创建模式：type 显式 borrowedOut（Task 6 的 CreateDebtParams.type）。
      // 这是从 DebtFormPage 的关键差异 —— 后者走默认 borrowedIn。
      // subtype 来自 _subtypeKey（const key），透传到 params.subtype（Task 6）。
      // Task 11:contact / contractRef / collectionAccountId 透传(应收追踪字段)。
      // collectionAccountId 已在上方校验非空(创建模式必填)。
      context.read<DebtBloc>().add(CreateDebtRequested(CreateDebtParams(
            accountId: _accountId!,
            counterparty: _counterpartyCtrl.text.trim(),
            interestRate: rate,
            amortizationIndex: _amortization.index,
            startDateOption: _startDate,
            dueDateOption: effectiveDue,
            totalPrincipalCents: principalCents,
            type: DebtType.borrowedOut,
            subtype: _subtypeKey,
            sourceAccountId: _sourceAccountId,
            contact: _contactCtrl.text.trim(),
            contractRef: _contractRefCtrl.text.trim(),
            guarantorName: _guarantorNameCtrl.text.trim(),
            guarantorContact: _guarantorContactCtrl.text.trim(),
            collectionAccountId: _collectionAccountId,
            cycle: _rule.cycleInt,
            interval: _rule.interval,
            weekdayMask: _rule.weekdayMask,
            monthlyMode: _rule.monthlyModeInt,
            nth: _rule.nth,
            termPeriods: _byPeriods ? dates.length : 0,
            billingDay: _effectiveBillingDay,
            // F76 计息规则:新建和编辑都传生效值(不适用时为按期)。
            interestRule: _effectiveInterestRule,
          )));
    }
  }

  String? _required(String? v, String label) =>
      (v == null || v.trim().isEmpty) ? '请输入$label' : null;

  // ===================== 合同文件(本地附件 v1) =====================

  Future<void> _loadAttachment() async {
    // 测试 harness 可能不注册 GetIt;缺注册 = 无已有附件,吞错保持表单可用。
    try {
      final a = await GetIt.instance<ContractAttachmentStore>()
          .forDebt(_existing!.id);
      if (mounted) setState(() => _existingAttachmentName = a?.originalName);
    } catch (_) {}
  }

  Future<void> _pickContractFile() async {
    final res = await FilePicker.pickFiles(
      dialogTitle: '选择合同文件',
      allowMultiple: false,
    );
    final f = res?.files.singleOrNull;
    if (f == null || f.path == null) return;
    final staged =
        await GetIt.instance<ContractAttachmentStore>().stage(f.path!, f.name);
    if (mounted) {
      _markDirty(); // F59 FR-5:暂存新合同文件 = 用户编辑
      setState(() => _stagedFile = staged);
    }
  }

  /// 移除仅作用于编辑态已有附件;已暂存新文件时重新选择即替换。
  Future<void> _removeExistingAttachment() async {
    final e = _existing;
    if (e == null || _stagedFile != null) return;
    await GetIt.instance<ContractAttachmentStore>().remove(e.id);
    if (mounted) {
      _markDirty(); // F59 FR-5:移除既有附件 = 用户编辑
      setState(() => _existingAttachmentName = null);
    }
  }

  /// 提交成功后把暂存文件绑定到债务 id(创建态 id 由 bloc.lastCreated 提供)。
  Future<void> _bindAttachment(String debtId) async {
    final staged = _stagedFile;
    if (staged == null) return;
    await GetIt.instance<ContractAttachmentStore>().bind(debtId, staged);
    _stagedFile = null;
  }

  Widget _guarantorContractFields() => DebtGuarantorContractFields(
        guarantorNameCtrl: _guarantorNameCtrl,
        guarantorContactCtrl: _guarantorContactCtrl,
        attachmentLabel: _stagedFile?.originalName ?? _existingAttachmentName,
        onPickFile: _pickContractFile,
        onRemoveFile: (_existingAttachmentName != null && _stagedFile == null)
            ? _removeExistingAttachment
            : null,
      );

  // ===================== build =====================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.yucai.bg,
      // F59 FR-5:自带 AppBar 导航退役(BackButton/mobile 标题)—— 回退统一走
      // 顶栏面包屑 page 级 + 系统返回(均经守卫);标题语义移交三级面包屑注入
      // 串([_crumbTitle],mobile 原标题串同源)。body 经 FormLeaveGuard 包裹:
      // 脏态任何离开路径弹确认,净态直走;提交成功的程序化 pop 不经 canPop
      // 判定,不受守卫影响。
      body: FormLeaveGuard(
        isDirty: () => _dirty,
        child: Stack(
          children: [
            BlocListener<DebtBloc, DebtState>(
              listenWhen: (prev, curr) => _submitted &&
                  (curr is DebtsLoaded || curr is DebtError),
              listener: (context, state) async {
                if (state is DebtError) {
                  // 写失败不再静默:toast 提示后留在表单,用户可改后重试。
                  _submitted = false;
                  AppToast.show(context, state.message, type: ToastType.error);
                  return;
                }
                _submitted = false;
                // 跨页广播:账户页负债/总览数字随之刷新。
                try {
                  getIt<DataRefreshNotifier>().bump();
                } catch (_) {}
                // 创建态新债务 id 来自 bloc.lastCreated(绑定本地合同附件用)。
                // 附件绑定是本地 best-effort:任何失败(历史 FK 版本表/磁盘/占用)
                // 都不得阻断 pop —— 债务本体已保存成功(「上传卡住」缺陷根因)。
                final bloc = context.read<DebtBloc>();
                final debtId = _existing?.id ?? bloc.lastCreated?.id;
                try {
                  if (debtId != null) await _bindAttachment(debtId);
                } catch (_) {}
                if (context.mounted) Navigator.of(context).pop(true);
              },
              child: BlocBuilder<DebtBloc, DebtState>(
                builder: (context, state) {
                  final submitting = state is DebtSubmitting;
                  return AbsorbPointer(
                    absorbing: submitting,
                    child: ResponsiveLayout(
                      mobile: _mobileLayout(submitting),
                      tablet: _wideLayout(submitting),
                      desktop: _wideLayout(submitting),
                    ),
                  );
                },
              ),
            ),
            // 三级面包屑注入串(新建/编辑两态);放滚动容器外。
            DetailTitleSync(title: _crumbTitle),
          ],
        ),
      ),
    );
  }

  // ----- desktop / tablet：双列（表单 | 预览） -----
  Widget _wideLayout(bool submitting) {
    // OD `.content` 内:`.page-head`(serif 标题 + sub)铺满 `.form-grid` 上方;
    // `.form-grid` = `1fr 372px`(desktop fixed 372 preview,gap 20)。
    // tablet(600-1200)preview 用 flex 响应(避免 600px 屏 fixed 372 挤压 form)。
    //
    // IntrinsicHeight 包 Row:SingleChildScrollView(vertical)给 Row 无限纵向,
    // CrossAxisAlignment.start 下 Expanded child 依赖 intrinsic 高度;
    // AmortizationPreview(含 gradient/shadow)在无限纵向下 intrinsic 计算为 0
    // → 不渲染。IntrinsicHeight 让 Row 取 form 列 intrinsic 高度(bounded),
    // preview 才渲染。
    final isDesktop = Breakpoints.of(context) == Breakpoint.desktop;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _pageHead(),
          const SizedBox(height: AppSpacing.md), // OD .page-head margin-bottom 20
          Form(
            key: _formKey,
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                      flex: isDesktop ? 1 : 16, child: _formColumn()),
                  const SizedBox(width: AppSpacing.md), // OD .form-grid gap 20
                  if (isDesktop)
                    SizedBox(width: 372, child: _previewColumn())
                  else
                    Expanded(flex: 10, child: _previewColumn()),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ----- mobile：step wizard -----
  Widget _mobileLayout(bool submitting) {
    // mobile 标题在 AppBar(节省纵向空间,step wizard 字段多);无 page-head。
    return Column(
      children: [
        _StepIndicator(current: _step),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(
                AppSpacing.md, AppSpacing.sm, AppSpacing.md, AppSpacing.xl),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_step == 0) ..._basicInfoFields(),
                  if (_step == 1) ..._amountRateFields(),
                  if (_step == 2) ...[
                    ..._dateFields(),
                    const SizedBox(height: 18),
                    _guarantorContractFields(),
                  ],
                  const SizedBox(height: AppSpacing.lg),
                  _stepActions(submitting),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// OD `.page-head`:.page-title serif 26px letter-spacing -.01em(新建/编辑债权)
  /// + .page-sub 13px muted margin-top 5。compact(mobile):serif 20,无 sub。
  Widget _pageHead({bool compact = false}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _isEdit ? '编辑债权' : '新建债权',
          style: TextStyle(
            fontFamily: AppTypography.displayFamily,
            fontFamilyFallback: AppTypography.displayFallback,
            fontSize: compact ? 20 : 26,
            letterSpacing: -0.01,
            fontWeight: FontWeight.w600,
          ),
        ),
        if (!compact) ...[
          const SizedBox(height: 5), // OD .page-sub margin-top 5
          Text(
            _isEdit
                ? '编辑这笔债权 · 调整债务人 / 利率 / 收款账户'
                : '记录一笔借出 · 别人欠我的钱 · 自动生成收款计划',
            style: TextStyle(color: context.yucai.muted, fontSize: 13),
          ),
        ],
      ],
    );
  }

  Widget _stepActions(bool submitting) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        if (_step > 0)
          TextButton(
            key: const ValueKey('prevStepButton'),
            onPressed: submitting ? null : () => setState(() => _step--),
            child: const Text('上一步'),
          )
        else
          const SizedBox(width: 0),
        if (_step < 2)
          FilledButton(
            key: const ValueKey('nextStepButton'),
            onPressed: submitting ? null : () => setState(() => _step++),
            child: const Text('下一步'),
          )
        else
          FilledButton(
            key: const ValueKey('submitButtonMobile'),
            onPressed: (submitting || !_canSubmit) ? null : _submit,
            // OD .btn-primary(gold)—— mobile commit 按钮与 desktop 一致。
            style: FilledButton.styleFrom(
              backgroundColor: context.yucai.accent,
              // F27 FR-1①:accent 面提交按钮前景 → onAccent(暗=金底深墨)。
              foregroundColor: context.yucai.onAccent,
              disabledBackgroundColor: context.yucai.accent.withValues(alpha: 0.5),
            ),
            child: submitting
                ? SizedBox(
                    height: 18,
                    width: 18,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: context.yucai.onAccent),
                  )
                : Text(_isEdit ? '保存' : '创建债权'),
          ),
      ],
    );
  }

  // ----- 表单列（desktop / tablet） -----
  // OD `.form-grid` form 列:3 个 `.sec` 卡(独立白卡)+ `.actions` 卡。.sec 间
  // margin-bottom 16。每个 _ODFormSection 已含 .sec 卡容器(surface + border +
  // radius 14 + shadow-sm + padding 20/22)+ .sec-head(金方块 sec-num + serif
  // sec-title + 右对齐 sec-sub)。
  Widget _formColumn() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _ODFormSection(
          num: '1',
          title: '基本信息',
          sub: '债务人 · 类型 · 关联账户',
          children: _basicInfoFields(),
        ),
        const SizedBox(height: 16), // OD .sec margin-bottom 16
        _ODFormSection(
          num: '2',
          title: '金额与利率',
          sub: '本金 · 年利率 · 摊还方法',
          children: _amountRateFields(),
        ),
        const SizedBox(height: 16),
        _ODFormSection(
          num: '3',
          title: '日期',
          sub: '借出日期 · 到期日期 · 决定期数',
          children: _dateFields(),
        ),
        const SizedBox(height: 16),
        _ODFormSection(
          num: '4',
          title: '担保人与合同',
          sub: '全部选填 · 合同文件保存在本机',
          children: [_guarantorContractFields()],
        ),
        const SizedBox(height: 16),
        _actionsCard(),
      ],
    );
  }

  /// OD `.actions`:独立白卡(surface + border + radius 14 + shadow-sm + padding
  /// 16/22),flex-end,gap 10。`.btn-ghost`(取消:surface + border + fg)+
  /// `.btn-primary`(创建债权:gold + white + check icon + 金色阴影)。
  Widget _actionsCard() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
      decoration: BoxDecoration(
        color: context.yucai.surface,
        border: Border.all(color: context.yucai.border),
        borderRadius: AppRadius.lgBorder,
        boxShadow: const [
          // 深灰黑阴影豁免(暗底不可见 = v2 暗色无阴影),保原值。
          BoxShadow(
              color: Color(0x0A1C1E21), blurRadius: 3, offset: Offset(0, 1)),
        ],
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          // 取消 ghost:OD .btn-ghost。
          OutlinedButton(
            onPressed: () => Navigator.of(context).pop(),
            style: OutlinedButton.styleFrom(
              foregroundColor: context.yucai.fg,
              backgroundColor: context.yucai.surface,
              side: BorderSide(color: context.yucai.border),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10)),
              padding:
                  const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              textStyle: const TextStyle(
                  fontSize: 13.5, fontWeight: FontWeight.w600),
            ),
            child: const Text('取消'),
          ),
          const SizedBox(width: 10), // OD .actions gap 10
          // 创建债权 primary:OD .btn-primary(gold + check icon)。
          FilledButton.icon(
            key: const ValueKey('submitButton'),
            onPressed: _canSubmit ? _submit : null,
            style: FilledButton.styleFrom(
              backgroundColor: context.yucai.accent,
              // F27 FR-1①:accent 面提交按钮前景 → onAccent(暗=金底深墨)。
              foregroundColor: context.yucai.onAccent,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10)),
              padding:
                  const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              textStyle: const TextStyle(
                  fontSize: 13.5, fontWeight: FontWeight.w600),
            ),
            icon: const Icon(LucideIcons.check, size: 16),
            label: Text(_isEdit ? '保存' : '创建债权'),
          ),
        ],
      ),
    );
  }

  // ----- 字段：基本信息（Step 1） -----
  // OD `.field`:label 上方块标签(12.5 w600 fg + req 红 `*` margin-bottom 7)
  // + `.input`(border 1 + radius 10 + padding 11/13 + font 14)+ 可选 `.hint`
  // (11.5 muted margin-top 6)。债务人 + 关联应收账户 OD `.grid-2c` 并排(gap 14)。
  // 字段间距由 _ODFormSection fieldSpacing 提供(OD .field margin-bottom 18)。
  List<Widget> _basicInfoFields() {
    return [
      // .grid-2c:债务人 + 关联应收账户(OD 并排)。
      _ODGrid2(children: [
        _ODField(
          label: '债务人（借入方）',
          required: true,
          hint: '对方按期归还本息，计入「应收账款」',
          child: TextFormField(
            key: const ValueKey('counterpartyField'),
            controller: _counterpartyCtrl,
            decoration: _odDec(context, hint: '请输入姓名 / 企业名称'),
            validator: (v) => _required(v, '债务人'),
          ),
        ),
        _ODField(
          label: '关联应收账户',
          required: true,
          hint: '收回的本息计入此资产账户',
          child: DropdownButtonFormField<String>(
            key: const ValueKey('accountDropdown'),
            value: _accountId,
            decoration:
                _odDec(context, hint: _accountsLoading ? '加载中…' : '选择应收账户'),
            items: [
              for (final a in _accounts)
                DropdownMenuItem(value: a.id, child: Text(a.name)),
            ],
            onChanged: (v) {
              _markDirty(); // F59 FR-5
              setState(() => _accountId = v);
            },
            validator: (v) => v == null || v.isEmpty ? '请选择关联应收账户' : null,
          ),
        ),
      ]),
      // 债权类型(4 卡):OD .radio-row.c4。
      _ODField(
        label: '债权类型',
        required: true,
        child: _ResponsiveRadioRow(
          children: [
            for (final key in ReceivableSubtypes.all)
              _RadioCard(
                key: ValueKey('receivableType-$key'),
                icon: _receivableTypeIcon(key),
                label: ReceivableSubtypes.labels[key]!,
                selected: _subtypeKey == key,
                onTap: () {
                  _markDirty(); // F59 FR-5
                  setState(() => _subtypeKey = key);
                },
              ),
          ],
        ),
      ),
      // 借出来源账户(创建模式,borrowedOut 双写:现金来源 asset 非 otherAsset)。
      // 编辑模式不展示(UpdateDebt 不改账户关联)。
      if (!_isEdit)
        _ODField(
          label: '借出来源账户',
          required: true,
          child: DropdownButtonFormField<String>(
            value: _sourceAccountId,
            decoration: _odDec(context, hint: '选择来源账户'),
            items: [
              for (final a in _sourceAccounts)
                DropdownMenuItem(value: a.id, child: Text(a.name)),
            ],
            onChanged: (v) {
              _markDirty(); // F59 FR-5
              setState(() => _sourceAccountId = v);
            },
            validator: (v) => v == null || v.isEmpty ? '请选择借出来源账户' : null,
          ),
        ),
      // 回款关联账户(收回本息计入的 asset 账户)。创建模式必填(服务端 borrowedOut
      // 强制 collection_account_id;_submit 前置 toast 拦截);编辑可改。默认=来源。
      _ODField(
        label: '回款关联账户',
        required: !_isEdit,
        hint: '收回本息计入此资产账户',
        child: DropdownButtonFormField<String>(
          key: const ValueKey('collectionAccountDropdown'),
          value: _collectionAccountId,
          decoration: _odDec(context, hint: '选择回款账户'),
          items: [
            for (final a in _sourceAccounts)
              DropdownMenuItem(value: a.id, child: Text(a.name)),
          ],
          onChanged: (v) {
            _markDirty(); // F59 FR-5
            setState(() => _collectionAccountId = v);
          },
        ),
      ),
      // 联系方式 + 合同/借据编号(应收追踪,可选,Task 11)。.grid-2c 并排。
      _ODGrid2(children: [
        _ODField(
          label: '联系方式',
          child: TextFormField(
            key: const ValueKey('contactField'),
            controller: _contactCtrl,
            decoration: _odDec(context, hint: '电话 / 邮箱(可选)'),
          ),
        ),
        _ODField(
          label: '合同 / 借据编号',
          child: TextFormField(
            key: const ValueKey('contractRefField'),
            controller: _contractRefCtrl,
            decoration: _odDec(context, hint: '借条编号 / 合同号(可选)'),
          ),
        ),
      ]),
    ];
  }

  // ----- 字段：金额利率（Step 2） -----
  List<Widget> _amountRateFields() {
    return [
      // .grid-2c:借出本金(¥ 前缀 mono) + 年利率(% 后缀 mono + hint)。
      _ODGrid2(children: [
        _ODField(
          label: '借出本金',
          required: true,
          child: TextFormField(
            key: const ValueKey('principalField'),
            controller: _principalCtrl,
            decoration:
                _odDec(context, prefix: '${currencySymbol('CNY')} ', hint: '0.00'),
            style: TextStyle(
                fontSize: 14,
                color: context.yucai.fg,
                fontFeatures: AppTypography.tabularFigures),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            validator: (v) => _required(v, '借出本金'),
          ),
        ),
        _ODField(
          label: '年利率',
          required: true,
          // F76:按日计息生效时,提示换成日息。
          hint: interestRateHint(
              daily: _effectiveInterestRule == InterestRule.daily,
              rateText: _rateCtrl.text,
              fallbackHint: '亲友无息借款可填 0'),
          child: TextFormField(
            key: const ValueKey('rateField'),
            controller: _rateCtrl,
            decoration: _odDec(context, suffix: '%', hint: '0.0'),
            style: TextStyle(
                fontSize: 14,
                color: context.yucai.fg,
                fontFeatures: AppTypography.tabularFigures),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            validator: (v) => _required(v, '年利率'),
          ),
        ),
      ]),
      // F76 计息规则:「借出本金 / 年利率」那一行下面、摊还方法上面,单独一行。
      _interestRuleField(),
      // 摊还方法(3 卡 + desc):OD .radio-row.c3。
      _ODField(
        label: '摊还方法',
        required: true,
        child: _ResponsiveRadioRow(
          children: [
            for (final m in _amortizations)
              _RadioCard(
                key: ValueKey('amortization-${m.name}'),
                icon: _amortizationIcon(m),
                label: _amortizationLabel(m),
                desc: _amortizationDesc(m),
                selected: _amortization == m,
                onTap: () {
                  _markDirty(); // F59 FR-5
                  setState(() => _amortization = m);
                },
              ),
          ],
        ),
      ),
    ];
  }

  // ----- 字段：日期（Step 3;含周期规则入口与期数双模式） -----
  List<Widget> _dateFields() {
    final dates = _effectiveDates();
    final periods = dates.length;
    final derivedDue = dates.isEmpty ? null : dates.last;
    return [
      // 周期规则入口(lumpSum 单期不参与)。
      if (_amortization != AmortizationMethod.lumpSum)
        _ODField(
          label: '周期',
          required: true,
          child: InkWell(
            key: const ValueKey('receivableRuleEntry'),
            onTap: _pickReceivableRule,
            child: InputDecorator(
              decoration: _odDec(context).copyWith(
                  suffixIcon: Icon(LucideIcons.chevronRight,
                      size: 16, color: context.yucai.muted)),
              child: Text(
                // F75:带出生效的还款日,显示「每月 20 日」。
                recurrenceRuleText(_effectiveRule),
                style:
                    TextStyle(color: context.yucai.fg, fontSize: 13.5),
              ),
            ),
          ),
        ),
      if (_amortization != AmortizationMethod.lumpSum) ...[
        const SizedBox(height: AppSpacing.sm),
        SegmentedButton<bool>(
          key: const ValueKey('termModeToggle'),
          segments: const [
            ButtonSegment(value: false, label: Text('按到期日')),
            ButtonSegment(value: true, label: Text('按期数')),
          ],
          selected: {_byPeriods},
          onSelectionChanged: (sel) {
            _markDirty(); // F59 FR-5
            setState(() => _byPeriods = sel.first);
          },
        ),
      ],
      const SizedBox(height: AppSpacing.sm),
      _ODGrid2(children: [
        _ODField(
          label: '借出日期',
          required: true,
          child: _ODDateField(
            key: const ValueKey('startDatePicker'),
            value: _startDate,
            onChanged: (d) {
              _markDirty(); // F59 FR-5
              setState(() => _startDate = d);
            },
          ),
        ),
        if (_byPeriods)
          _ODField(
            label: '期数',
            required: true,
            hint: derivedDue == null ? null : '到期 ${_fmtDate(derivedDue)}',
            child: TextFormField(
              key: const ValueKey('termPeriodsField'),
              controller: _termPeriodsCtrl,
              decoration: _odDec(context, hint: '例如：12'),
              keyboardType: TextInputType.number,
              onChanged: (_) => setState(() {}),
            ),
          )
        else
          _ODField(
            label: '到期日期',
            required: true,
            hint: periods > 0 ? '共 $periods 期' : null,
            child: _ODDateField(
              key: const ValueKey('dueDatePicker'),
              value: _dueDate,
              onChanged: (d) {
                _markDirty(); // F59 FR-5
                setState(() => _dueDate = d);
              },
            ),
          ),
      ]),
      // F75 独立还款日:单独一行,紧跟在「借出日期 / 期数或到期日期」那一行下面
      // (那一行已经占满;design ADR-7)。
      if (_repaymentDayApplies) ...[
        const SizedBox(height: AppSpacing.sm),
        _repaymentDayField(),
      ],
    ];
  }

  /// F75 还款日输入(单独一行):标签「还款日」,右侧后缀「日」,下方提示随状态
  /// 变化;登录在线时输入框灰显(原因句保持正常亮度,读得清)。
  Widget _repaymentDayField() {
    final locked = _localFieldLocked;
    final hint = locked
        ? kRepaymentDayOnlineNote
        : repaymentDayHint(
            text: _repaymentDayCtrl.text,
            startLabel: '借出日',
            startDate: _startDate,
            interval: _rule.interval);
    final input = RepaymentDayField(
      controller: _repaymentDayCtrl,
      enabled: !locked,
      decoration: _odDec(context, hint: '1-31', suffix: '日'),
    );
    return _ODField(
      label: '还款日',
      hint: hint.isEmpty ? null : hint,
      child: locked ? Opacity(opacity: 0.55, child: input) : input,
    );
  }

  /// F76 计息规则选择:两张单选卡。周期不是「每月按日期」时不适用 —— 两张卡
  /// 灰显、按「按期」显示选中、写明原因;登录在线时同样灰显并写明原因,但显示
  /// 已有的值。原因句保持正常亮度,读得清。
  Widget _interestRuleField() {
    final applies = _interestRuleApplies;
    final locked = _localFieldLocked;
    final editable = applies && !locked;
    final cards = _ResponsiveRadioRow(
      children: [
        for (final o in kInterestRuleOptions)
          _RadioCard(
            key: ValueKey('interestRule-${o.rule.name}'),
            icon: o.icon,
            label: o.label,
            desc: o.desc,
            selected: (applies ? _interestRule : InterestRule.period) == o.rule,
            onTap: !editable
                ? null
                : () {
                    _markDirty(); // F59 FR-5
                    setState(() => _interestRule = o.rule);
                  },
          ),
      ],
    );
    return _ODField(
      label: '计息规则',
      required: true,
      hint: !applies
          ? kInterestRuleNotApplyNote
          : (locked ? kInterestRuleOnlineNote : null),
      child: editable ? cards : Opacity(opacity: 0.55, child: cards),
    );
  }

  String _fmtDate(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  // ----- 预览列 -----
  Widget _previewColumn() {
    // 与 debt form 共享同一深色 gradient 预览卡;语义切收款侧(sectionLabel
    // 收款计划预览 + 列头「期次 / 收款日」「收回本金 / 利息」+ 空态/底部文案)。
    // title = 债务人 · 债权类型 label(对齐 debt form 的 counterparty · subtype)。
    final counterparty = _counterpartyCtrl.text.trim().isEmpty
        ? '未命名'
        : _counterpartyCtrl.text.trim();
    final subtypeLabel = ReceivableSubtypes.labels[_subtypeKey] ?? '';
    return AmortizationPreview(
      title: '$counterparty · $subtypeLabel',
      sectionLabel: 'LIVE PREVIEW · 收款计划预览',
      dateColumnLabel: '期次 / 收款日',
      principalColumnLabel: '收回本金 / 利息',
      emptyHint: '填写借出本金与借出/到期日期后\n实时生成收款计划',
      footNote: '前 5 期预览 · 实际以收款记录为准',
      preview: _computePreview(),
    );
  }
}

// ===================== 私有 widgets =====================

/// mobile step wizard 顶部进度指示（3 圆点 + 连线）。
/// step 标签换收款语义（基本信息 / 金额利率 / 日期）—— 与 DebtFormPage 同结构。
class _StepIndicator extends StatelessWidget {
  const _StepIndicator({required this.current});
  final int current;

  static const _labels = ['基本信息', '金额利率', '日期'];

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('stepIndicator'),
      padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md, vertical: AppSpacing.sm),
      decoration: BoxDecoration(
        color: context.yucai.surface,
        border: Border(bottom: BorderSide(color: context.yucai.border)),
      ),
      child: Row(
        children: [
          for (var i = 0; i < 3; i++) ...[
            _dot(context, i == current, i < current, _labels[i]),
            if (i < 2)
              Expanded(
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 4),
                  child: Divider(color: context.yucai.border, thickness: 1),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _dot(BuildContext context, bool active, bool done, String label) {
    final color = active
        ? context.yucai.accent
        : (done ? context.yucai.positive : context.yucai.border);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 22,
          height: 22,
          decoration: BoxDecoration(
            color: active ? context.yucai.accent : context.yucai.surface,
            border: Border.all(color: color, width: 1.5),
            borderRadius: BorderRadius.circular(6),
          ),
          alignment: Alignment.center,
          // 完成态 check 白字:done 且非 active 时落在 surface 上,亮板沿原
          // 样(白,现状),暗板墨面上可辨识 —— 豁免双板共用。
          child: done
              ? const Icon(LucideIcons.check, size: 14, color: Colors.white) // 豁免:step-dot done 档白 check(surface 底,历史裁定;亮档辨识靠 positive 描边——存量瑕疵票在案)
              : Text(
                  // active 序号在 accent 底上 → onAccent(暗=鎏金深墨)。
                  '${_labels.indexOf(label) + 1}',
                  style: TextStyle(
                    color: active ? context.yucai.onAccent : context.yucai.muted,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    fontFeatures: AppTypography.tabularFigures,
                  ),
                ),
        ),
        const SizedBox(width: 6),
        Text(label,
            style: TextStyle(
              color: active ? context.yucai.fg : context.yucai.muted,
              fontSize: 12,
              fontWeight: active ? FontWeight.w600 : FontWeight.w400,
            )),
      ],
    );
  }
}

/// 单选卡(债权类型 4 / 摊还方法 3)。对齐 OD .radio:32px icon tile(选中金实心)
/// + label + 可选 desc。复用 TypeTabs 金选中态视觉。
///
/// 与旧 `_RadioChip` 的差异:加 32px icon tile(选中 gold 实心,未选 gold-soft
/// 描边),可选 desc(摊还方法用),卡内纵向居中。类型 4 卡 desc == null(仅 icon +
/// label),摊还 3 卡 desc 非空(等额本息「每期合计相同」等)。
/// [onTap] 传空 = 禁用态视觉(F76 计息规则在周期不适用或登录在线时传空,调用处
/// 再套一层半透明;与借款表单的单选卡同一约定)。
class _RadioCard extends StatelessWidget {
  const _RadioCard({
    super.key,
    required this.icon,
    required this.label,
    this.desc,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String? desc;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final disabled = onTap == null;
    final cardBg = selected ? context.yucai.accentSoft : context.yucai.surface;
    final cardBorder = selected ? context.yucai.accent : context.yucai.border;
    // icon tile:选中金实心(白图标),未选 gold-soft 底 + gold-press 图标。
    final tileBg =
        selected ? context.yucai.accent : context.yucai.accentSoft;
    // F27 FR-1①:选中 icon tile 为 accent 面 → onAccent(暗=金底深墨)。
    final tileFg = selected ? context.yucai.onAccent : context.yucai.accentDeep;
    final labelColor = disabled
        ? context.yucai.muted.withValues(alpha: 0.7)
        : (selected ? context.yucai.accentDeep : context.yucai.fg);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(11),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        // OD `.radio label{padding:13px 6px;border-radius:11px}`
        // → vertical 13 / horizontal 6。
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 13),
        decoration: BoxDecoration(
          color: cardBg,
          border: Border.all(color: cardBorder, width: selected ? 1.4 : 1),
          borderRadius: BorderRadius.circular(11),
          boxShadow: selected
              ? [
                  // OD `:checked box-shadow 0 0 0 3px rgba(gold,.12)`
                  // → spreadRadius 3 blur 0(0 0 0 = ring,等同 OD 写法)。
                  BoxShadow(
                    color: context.yucai.accent.withValues(alpha: 0.12),
                    blurRadius: 0,
                    spreadRadius: 3,
                  ),
                ]
              : null,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: tileBg,
                borderRadius: BorderRadius.circular(9),
              ),
              alignment: Alignment.center,
              child: Icon(icon, size: 17, color: tileFg),
            ),
            const SizedBox(height: 7),
            Text(label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: labelColor,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                )),
            if (desc != null) ...[
              const SizedBox(height: 2),
              Text(desc!,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: context.yucai.muted,
                    fontSize: 10.5,
                    height: 1.3,
                  )),
            ],
          ],
        ),
      ),
    );
  }
}

/// OD `.field`:label 上方块标签(12.5 w600 fg + req 红 `*` margin-bottom 7)
/// + input + 可选 `.hint`(11.5 muted margin-top 6)。receivable form 专用 OD 块
/// 标签(非全 app InputDecoration floating label)—— form 页 OD 对齐优先。
class _ODField extends StatelessWidget {
  const _ODField({
    required this.label,
    required this.child,
    this.required = false,
    this.hint,
  });

  final String label;
  final Widget child; // TextFormField / DropdownButtonFormField / RadioRow
  final bool required;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 7),
          // Text.rich(非 RichText)—— find.text/find.textContaining 匹配 Text
          // 子类,_ODField label 才能被 widget test 的 find.textContaining 命中。
          child: Text.rich(
            TextSpan(
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: context.yucai.fg,
              ),
              children: [
                TextSpan(text: label),
                if (required)
                  TextSpan(
                      text: ' *', style: TextStyle(color: context.yucai.negative)),
              ],
            ),
          ),
        ),
        child,
        if (hint != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(hint!,
                style: TextStyle(
                    color: context.yucai.muted, fontSize: 11.5, height: 1.4)),
          ),
      ],
    );
  }
}

/// OD `.input`/`.select` InputDecoration 工厂:border 1 border-color + radius 10
/// + padding 11/13 + font 14(placeholder muted)。聚焦金边(OD :focus border-color
/// gold;box-shadow ring Flutter 无法直接复刻,以金边近似)。prefix ¥ 金 w700,
/// suffix % muted。errorBorder 红(_submit toast 前置校验后 form.validate 兜底)。
/// F4-P2:顶层工厂无 context → 补形参穿线(调用点全量更新);
/// 配色全部令牌化,暗色跟随主题。
InputDecoration _odDec(
  BuildContext context, {
  String? hint,
  String? prefix,
  String? suffix,
}) {
  return InputDecoration(
    hintText: hint,
    hintStyle: TextStyle(color: context.yucai.muted, fontSize: 14),
    prefixText: prefix,
    prefixStyle: TextStyle(
        color: context.yucai.accent, fontWeight: FontWeight.w700, fontSize: 14),
    suffixText: suffix,
    suffixStyle: TextStyle(color: context.yucai.muted, fontSize: 13),
    isDense: true,
    contentPadding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
    filled: true,
    fillColor: context.yucai.surface,
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(color: context.yucai.border, width: 1),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(color: context.yucai.accent, width: 1),
    ),
    errorBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(color: context.yucai.negative, width: 1),
    ),
    focusedErrorBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(color: context.yucai.negative, width: 1),
    ),
    errorStyle: TextStyle(color: context.yucai.negative, fontSize: 11.5),
  );
}

/// OD `.input[type=date]`:label 由 _ODField 提供,本控件仅渲染带边框的日期行
/// (border radius 10 + padding 11/13)+ 右侧 calendar icon + mono 数字日期。
/// 无 InputDecoration(避免 floating label 偏离 OD 块标签)。
class _ODDateField extends StatelessWidget {
  const _ODDateField({super.key, required this.value, required this.onChanged});

  final DateTime? value;
  final ValueChanged<DateTime> onChanged;

  @override
  Widget build(BuildContext context) {
    final has = value != null;
    final text = has
        ? '${value!.year}-${value!.month.toString().padLeft(2, '0')}-${value!.day.toString().padLeft(2, '0')}'
        : '请选择日期';
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () async {
          final picked = await showDatePicker(
            context: context,
            initialDate: value ?? DateTime.now(),
            firstDate: DateTime(2000),
            lastDate: DateTime(2100),
          );
          // F38:归一化 UTC 零点(同 date_picker_input 惯例)。
          if (picked != null) {
            onChanged(DateTime.utc(picked.year, picked.month, picked.day));
          }
        },
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
          decoration: BoxDecoration(
            color: context.yucai.surface,
            border: Border.all(color: context.yucai.border, width: 1),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  text,
                  style: TextStyle(
                    color: has ? context.yucai.fg : context.yucai.muted,
                    fontSize: 14,
                    fontFeatures: AppTypography.tabularFigures,
                  ),
                ),
              ),
              Icon(LucideIcons.calendar, size: 16, color: context.yucai.muted),
            ],
          ),
        ),
      ),
    );
  }
}

/// OD `.grid-2c`(2 等宽列 gap 14)。Breakpoints(MediaQuery)切换:
/// tablet/desktop → Row + Expanded(2 等宽列);mobile(≤600)→ Column 垂直堆叠
/// (OD @media max-width:1080 .form-grid 单列 → 字段堆叠)。避免窄屏 2-col 挤压
/// dropdown/input(原 FormRow 在 mobile 390px 每列 ~175px → dropdown overflow)。
class _ODGrid2 extends StatelessWidget {
  const _ODGrid2({required this.children, this.spacing = 14});

  final List<Widget> children;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    if (children.length <= 1) return children.first;
    if (Breakpoints.of(context) == Breakpoint.mobile) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            children[i],
            if (i < children.length - 1) const SizedBox(height: 18),
          ],
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) SizedBox(width: spacing),
          Expanded(child: children[i]),
        ],
      ],
    );
  }
}

/// OD `.radio-row.c4`/`.c3` 等宽列(gap 9)。Breakpoints(MediaQuery)切换:
/// tablet/desktop → Row + Expanded(等宽列,与 OD grid 等价);mobile(≤600)→
/// Wrap(卡自然宽 + 自动换行)。**不用 LayoutBuilder** —— wide layout 用
/// IntrinsicHeight 包 Row(preview Stack 需 bounded 高度),LayoutBuilder 不支持
/// intrinsic 计算 → 在 IntrinsicHeight 下会抛异常。MediaQuery 无此问题。
class _ResponsiveRadioRow extends StatelessWidget {
  const _ResponsiveRadioRow({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    const gap = 9.0; // OD .radio-row gap 9
    if (Breakpoints.of(context) == Breakpoint.mobile) {
      return Wrap(spacing: gap, runSpacing: gap, children: children);
    }
    final n = children.length;
    return Row(
      children: [
        for (var i = 0; i < n; i++) ...[
          if (i > 0) const SizedBox(width: gap),
          Expanded(child: children[i]),
        ],
      ],
    );
  }
}

// ===================== 纯函数 helpers =====================

String _amortizationLabel(AmortizationMethod m) {
  switch (m) {
    case AmortizationMethod.equalPrincipalInterest:
      return '等额本息';
    case AmortizationMethod.equalPrincipal:
      return '等额本金';
    case AmortizationMethod.lumpSum:
      return '一次性还本付息';
    case AmortizationMethod.interestFirst:
      return '先息后本';
  }
}

/// 摊还方法 icon(对齐 OD .radio .ri svg:趋势上升 / 柱状递减 / 圆环)。
IconData _amortizationIcon(AmortizationMethod m) {
  switch (m) {
    case AmortizationMethod.equalPrincipalInterest:
      return LucideIcons.trendingUp;
    case AmortizationMethod.equalPrincipal:
      return LucideIcons.barChart3;
    case AmortizationMethod.lumpSum:
      return LucideIcons.circle;
    case AmortizationMethod.interestFirst:
      return LucideIcons.landmark;
  }
}

/// 摊还方法 desc(对齐 OD .radio .rd 文案)。type 卡无 desc,仅摊还 3 卡用。
String _amortizationDesc(AmortizationMethod m) {
  switch (m) {
    case AmortizationMethod.equalPrincipalInterest:
      return '每期合计相同';
    case AmortizationMethod.equalPrincipal:
      return '本金相同 利息递减';
    case AmortizationMethod.lumpSum:
      return '到期一次结清';
    case AmortizationMethod.interestFirst:
      return '每期收息 到期收本';
  }
}

/// 债权类型 icon(对齐 OD .radio .ri svg:私人 user / 商业 briefcase /
/// 亲友 users / 其他 helpCircle)。key 来自 ReceivableSubtypes const。
IconData _receivableTypeIcon(String key) {
  switch (key) {
    case ReceivableSubtypes.personal:
      return LucideIcons.user;
    case ReceivableSubtypes.business:
      return LucideIcons.briefcase;
    case ReceivableSubtypes.family:
      return LucideIcons.users;
    case ReceivableSubtypes.other:
    default:
      return LucideIcons.helpCircle;
  }
}

/// OD 对齐 receivable-form.html `.sec` + `.sec-head`:
///  - `.sec`:surface(#fff) + border + radius 14 + shadow-sm + padding 20/22。
///    每个 section 独立白卡。
///  - `.sec-head`:26×26 金(#b08d57)圆角 8 sec-num + 白字数字(mono 12.5 w700)
///    + sec-title serif 16px + sec-sub 12px muted margin-left:auto(右对齐)
///    + flex row gap 11 + margin-bottom 18 + padding-bottom 14 + border-bottom。
///  - `.field{margin-bottom:18px}` → 字段间距 18(fieldSpacing)。
///
/// receivable 专用,不改动 shared FormSection(account/debt form 仍用 §3.3)。
class _ODFormSection extends StatelessWidget {
  const _ODFormSection({
    required this.num,
    required this.title,
    required this.sub,
    required this.children,
    this.fieldSpacing = 18, // OD .field margin-bottom 18
  });

  final String num;
  final String title;
  final String sub;
  final List<Widget> children;
  final double fieldSpacing;

  @override
  Widget build(BuildContext context) {
    return Container(
      // OD .sec padding 20 22。
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 20),
      decoration: BoxDecoration(
        color: context.yucai.surface,
        border: Border.all(color: context.yucai.border),
        borderRadius: AppRadius.lgBorder, // 14
        // OD --shadow-sm:0 1px 2px / 0 1px 3px rgba(28,30,33,.04)。
        boxShadow: const [
          // 深灰黑阴影豁免(暗底不可见 = v2 暗色无阴影),保原值。
          BoxShadow(
              color: Color(0x0A1C1E21), blurRadius: 3, offset: Offset(0, 1)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // sec-head:flex row, gap 11, mb 18, pb 14, border-bottom
          Container(
            padding: const EdgeInsets.only(bottom: 14),
            decoration: BoxDecoration(
              border: Border(
                  bottom: BorderSide(color: context.yucai.border, width: 1)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // sec-num:26×26 金色 圆角 8 + 白字(mono 12.5 w700)
                Container(
                  width: 26,
                  height: 26,
                  decoration: BoxDecoration(
                    color: context.yucai.accent,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    num,
                    style: TextStyle(
                      // F27 FR-1①:accent 面序号块前景 → onAccent(暗=金底深墨)。
                      color: context.yucai.onAccent,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      fontFeatures: AppTypography.tabularFigures,
                    ),
                  ),
                ),
                const SizedBox(width: 11),
                // sec-title:serif 16px
                Text(title,
                    style: TextStyle(
                        fontSize: 16,
                        fontFamily: AppTypography.displayFamily,
                        fontFamilyFallback: AppTypography.displayFallback)),
                const SizedBox(width: 11),
                // sec-sub:右对齐(margin-left:auto)
                Expanded(
                  child: Text(sub,
                      textAlign: TextAlign.end,
                      style: TextStyle(
                          fontSize: 12, color: context.yucai.muted)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          // 字段列(OD .field margin-bottom 18)
          for (var i = 0; i < children.length; i++) ...[
            children[i],
            if (i < children.length - 1) SizedBox(height: fieldSpacing),
          ],
        ],
      ),
    );
  }
}
