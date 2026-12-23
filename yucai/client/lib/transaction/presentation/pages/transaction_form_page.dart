import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:yucai_client/account/domain/entities/account_entity.dart';
import 'package:yucai_client/account/domain/repositories/account_repository.dart';
import 'package:yucai_client/account/domain/usecases/create_account_usecase.dart';
import 'package:yucai_client/account/domain/value_objects.dart';
import 'package:yucai_client/core/di/injection.dart';
import 'package:yucai_client/core/data_refresh.dart';
import 'package:yucai_client/core/theme/app_design.dart';
import 'package:yucai_client/template/domain/entities/template_entity.dart';
import 'package:yucai_client/template/domain/repositories/template_repository.dart';
import 'package:yucai_client/core/widgets/app_toast.dart';
import 'package:yucai_client/core/widgets/date_picker_input.dart';
import 'package:yucai_client/core/widgets/time_picker_input.dart';
import 'package:yucai_client/tag/domain/entities/tag_entity.dart';
import 'package:yucai_client/tag/domain/repositories/tag_repository.dart';
import 'package:yucai_client/tag/domain/tag_color.dart';
import 'package:yucai_client/tag/presentation/widgets/tag_color_picker.dart';
import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_repository.dart';
import 'package:yucai_client/core/widgets/detail_title_sync.dart';
import 'package:yucai_client/core/widgets/form_leave_guard.dart';
import 'package:yucai_client/transaction/presentation/bloc/transaction_form_bloc.dart';
import 'package:yucai_client/transaction/presentation/bloc/transaction_form_event.dart';
import 'package:yucai_client/transaction/presentation/bloc/transaction_form_state.dart';
import 'package:yucai_client/transaction/presentation/widgets/description_suggestions_field.dart';
import 'package:yucai_client/transaction/presentation/widgets/responsive_layout.dart';

/// 记一笔表单页（支出 / 收入 / 转账）—— 严格对齐 OD `form-transaction.html`。
///
/// 布局（OD 基准）：
///   - **page-head**：返回链接 + h1(新增/编辑) + 取消 btn + 保存 btn-primary(gold ✓)。
///   - **2-col grid**（desktop ≥1200）：左 form(1fr 流体) + 右 preview(360px 固定,
///     sticky —— form 滚动时 preview 钉住)。mobile/tablet → 1-col 堆叠。
///   - LEFT：type tabs(3 分段) + amount hero(¥+46px mono+quick chips) + card1
///     「1 账户与分类」(numbered, 2-col field-grid, **3 mode 互斥**) + card2
///     「2 交易详情」(field-grid 日期/时间 + 商户 + 备注 + 标签 chip-row)。
///   - RIGHT：复式分录预览(**live 随 form 实时更新**：pv-head/body/bal-strip/
///     foot/note) + hint-card(💡 录入提示)。
///
/// account-as-category：分类下拉是按 [AccountType] 过滤的账户（支出→expense
/// 账户、收入→income 账户）。服务端 FindByAccountType 未在客户端 stub 中生成，
/// 故这里走 list() 客户端过滤 —— 同结果。dev 反馈⑧:
///   - ⑧b 分类选项由 bloc 订阅 [AccountRepository.watchAccounts] 本地漂移
///     watch 实时刷新 —— 表单打开期间别处新建的分类下拉即时出现;
///   - ⑧a 支出/收入分类字段带「+ 新建分类」入口(小对话框:名称,账类按表单
///     方向),走分类页同一创建链([CreateAccountUseCase] → AccountRepository
///     .create,参数与 CategoryBloc 新建分支同构),建完自动选中。
///
/// 标签 chip-row：真 tag 多选 + 持久化（ListTags 加载、编辑预选 GetTransactionTags、
/// 保存 diff → AddTag/RemoveTag）。色取自 [Tag.color]。
///
/// [bloc] 可选注入：生产留空，页面自建（触发账户加载）；测试传入预构造 bloc。
/// [initialAccountId] / [initialType]：从账户入口进入时预选账户 + 默认类型。
/// [existing]：编辑模式（提交走 [UpdateTransactionRequested]）。
class TransactionFormPage extends StatelessWidget {
  const TransactionFormPage({
    super.key,
    this.bloc,
    this.initialAccountId,
    this.initialType,
    this.existing,
    this.isCopy = false,
  });

  final TransactionFormBloc? bloc;
  final String? initialAccountId;
  final TxnType? initialType;
  final Transaction? existing;

  /// 复制模式(true):existing 仅用于预填,提交走创建;日期与时间不预填,
  /// 默认取当前。
  final bool isCopy;

  @override
  Widget build(BuildContext context) {
    final injected = bloc;
    if (injected != null) {
      return BlocProvider<TransactionFormBloc>.value(
        value: injected,
        child: _TransactionFormView(
          initialAccountId: initialAccountId,
          initialType: initialType,
          existing: existing,
          isCopy: isCopy,
        ),
      );
    }
    return BlocProvider<TransactionFormBloc>(
      create: (_) {
        final b = TransactionFormBloc(
          getIt<TransactionRepository>(),
          getIt<AccountRepository>(),
        );
        b.add(const LoadAccountsRequested());
        return b;
      },
      child: _TransactionFormView(
        initialAccountId: initialAccountId,
        initialType: initialType,
        existing: existing,
        isCopy: isCopy,
      ),
    );
  }
}

/// 记一笔类型（支出/收入/转账）。对应 TypeTabs 顶部选择。
enum TxnType { expense, income, transfer }

extension TxnTypeX on TxnType {
  String get label {
    switch (this) {
      case TxnType.expense:
        return '支出';
      case TxnType.income:
        return '收入';
      case TxnType.transfer:
        return '转账';
    }
  }
}

class _TransactionFormView extends StatefulWidget {
  const _TransactionFormView({
    this.initialAccountId,
    this.initialType,
    this.existing,
    this.isCopy = false,
  });

  final String? initialAccountId;
  final TxnType? initialType;
  final Transaction? existing;

  /// 复制模式(true):existing 仅用于预填,提交走创建;日期与时间不预填,
  /// 默认取当前。
  final bool isCopy;

  @override
  State<_TransactionFormView> createState() => _TransactionFormViewState();
}

class _TransactionFormViewState extends State<_TransactionFormView> {
  final _formKey = GlobalKey<FormState>();
  final _amountCtrl = TextEditingController();

  // ---- F63 FR-3:脏态追踪(首改即脏)+ 三级面包屑注入串 ----
  /// 首改即脏:任何字段首次用户编辑置位;脏态离开(面包屑/系统返回)经
  /// FormLeaveGuard 弹「未保存的修改」确认(六表单族第七员,闭环)。
  /// 编辑预填在 initState(早于监听注册)天然不置脏。
  bool _dirty = false;

  void _markDirty() {
    if (_dirty) return;
    setState(() => _dirty = true);
  }

  /// 三级面包屑注入串:创建 =「记一笔」;编辑 =「编辑交易」。
  String get _crumbTitle => _existingId == null ? '记一笔' : '编辑交易';
  final _payeeCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();

  late TxnType _type;

  /// v6 关联订阅(仅支出新建):选中后提交成功时调用
  /// TemplateRepository.markRecorded 把本笔交易挂到模板并推进下次续费。
  /// 金额/账户语义完全以表单为准(优惠券实付、储值卡付款均成立)。
  String? _linkedTemplateId;
  List<Template> _linkableTemplates = const [];
  DateTime _date = DateTime.now();
  TimeOfDay _time = TimeOfDay.now();

  /// 日期框的 state:时间框里的「现在」钮要从外面把日期改成今天(日期框是
  /// FormField,经它的 state 改值才会跟着显示)。
  final _dateFieldKey = GlobalKey<FormFieldState<DateTime>>();
  String? _assetAccountId;
  String? _categoryAccountId; // 支出→expense 账户；收入→income 账户
  String? _toAccountId; // 转账：转入账户

  /// 真 tag chip-row 状态:当前选中 IDs + ListTags 全量 + 编辑模式原始快照(diff 基准)。
  Set<String> _selectedTagIds = {}; // 多选 toggle 的当前选中集合
  Set<String> _originalTagIds = {}; // 编辑模式:_loadTransactionTags 缓存,save diff 基准
  List<Tag> _allTags = const []; // ListTags 加载的可用 tag(驱动 chip-row 渲染)

  String? _existingId;
  int _existingVersion = 0;
  bool _appliedExistingInference = false;

  bool get _isEdit => _existingId != null;

  @override
  void initState() {
    super.initState();
    _type = widget.initialType ?? TxnType.expense;
    _assetAccountId = widget.initialAccountId;
    _loadTags();
    if (widget.existing == null || widget.isCopy) {
      _loadLinkableTemplates();
    }
    final ex = widget.existing;
    if (ex != null) {
      // 复制模式:预填字段但 _existingId 留空 → _isEdit=false → 提交走创建。
      if (!widget.isCopy) _existingId = ex.id;
      _existingVersion = ex.version;
      _amountCtrl.text = (ex.totalDebitCents / 100).toStringAsFixed(2);
      _payeeCtrl.text = ex.description;
      // 日期与时间:编辑、复制都沿用原交易(F81 收尾裁定⑪,2026-12-23)。复制
      // 原先取当前(2026-12-11 的开发反馈),用户在开发版上看过之后改成沿用,
      // 要当前时间就点时间框里的「现在」钮。原交易没有时间时,时间框仍是
      // 当前时刻(与编辑一样)。
      _date = ex.transactionDate;
      if (ex.transactionTime != null) {
        _time = TimeOfDay.fromDateTime(ex.transactionTime!);
      }
      // dev 反馈:编辑不带入历史备注。取值口径 = 详情页 meta-list「备注」
      // 行(首条非空 entry note)——详情看到什么,编辑就带出什么;且必须带出:
      // 保存是全分录替换,不带出会把原 note 冲掉(数据丢失)。
      _noteCtrl.text = _firstNoteOf(ex);
      _inferTypeAndAccountsFromExisting(ex);
      _loadTransactionTags(ex.id);
    }
    // F63 FR-3:全字段首改即脏(编辑预填已先行,不置脏)。
    for (final c in [_amountCtrl, _payeeCtrl, _noteCtrl]) {
      c.addListener(_markDirty);
    }
  }

  /// 首条非空 entry note(与详情页 meta-list「备注」/rel-row sub 同口径)。
  String _firstNoteOf(Transaction t) => t.entries.isEmpty
      ? ''
      : t.entries
          .firstWhere((e) => e.note.isNotEmpty,
              orElse: () => t.entries.first)
          .note;

  /// v6 关联订阅:支出向、未暂停的模板 = 可关联订阅。失败静默(下拉不渲染)。
  Future<void> _loadLinkableTemplates() async {
    try {
      final r = await getIt<TemplateRepository>().list();
      r.fold((_) {}, (list) {
        if (mounted) {
          setState(() => _linkableTemplates = list
              .where((t) =>
                  t.direction == TemplateDirection.expense && !t.paused)
              .toList());
        }
      });
    } catch (_) {}
  }

  /// 交易已入账后把本笔挂到订阅并推进下次续费。失败只 toast,不阻断
  /// pop(交易本体已成功,关联可重试)。
  Future<void> _linkSubscription(String templateId, String txnId) async {
    try {
      final r =
          await getIt<TemplateRepository>().markRecorded(templateId, txnId, _date);
      if (!mounted) return;
      r.fold(
        (_) => AppToast.show(context, '交易已记录,但订阅推进失败',
            type: ToastType.error),
        (t) => AppToast.show(context, '已关联订阅,下次续费 ${t.nextDate ?? '-'}',
            type: ToastType.success),
      );
    } catch (_) {}
  }

  /// ListTags → _allTags(驱动 chip-row 渲染)。失败静默降级(空 list → chip-row 不渲染)。
  Future<void> _loadTags() async {
    try {
      final result = await getIt<TagRepository>().list();
      result.fold((_) {}, (tags) {
        if (mounted) setState(() => _allTags = tags);
      });
    } catch (_) {}
  }

  /// 编辑模式:GetTransactionTags → _selectedTagIds(预选) + _originalTagIds(diff 基准)。
  Future<void> _loadTransactionTags(String txnId) async {
    try {
      final result = await getIt<TagRepository>().getTransactionTags(txnId);
      result.fold((_) {}, (tags) {
        final ids = tags.map((t) => t.id).toSet();
        if (mounted) {
          setState(() {
            _selectedTagIds = ids;
            _originalTagIds = {...ids};
          });
        }
      });
    } catch (_) {}
  }

  /// 同步 tag diff:[existingTagIds](原始) vs _selectedTagIds(当前) → AddTag/RemoveTag。
  /// 新建 transaction 传 existingTagIds={} → 全部 _selectedTagIds 为新增。
  /// 单次 RPC 失败不回滚(transaction 已持久化,tag 为附属 metadata);repo 方法
  /// 返回 Either<Failure, void>(不抛),fold Left 侧 debugPrint 便于诊断 + 汇总
  /// 一次 user-facing warning toast([AppToast] 走 root overlay,页面 pop 后仍可见)。
  Future<void> _syncTags(String txnId,
      {required Set<String> existingTagIds}) async {
    final repo = getIt<TagRepository>();
    final toAdd = _selectedTagIds.difference(existingTagIds);
    final toRemove = existingTagIds.difference(_selectedTagIds);
    bool anyFailed = false;
    for (final tagId in toAdd) {
      final result =
          await repo.addTagToTransaction(tagId: tagId, transactionId: txnId);
      result.fold((f) {
        anyFailed = true;
        debugPrint('tag sync add failed: $f');
      }, (_) {});
    }
    for (final tagId in toRemove) {
      final result = await repo.removeTagFromTransaction(
          tagId: tagId, transactionId: txnId);
      result.fold((f) {
        anyFailed = true;
        debugPrint('tag sync remove failed: $f');
      }, (_) {});
    }
    if (anyFailed && mounted) {
      AppToast.show(context, '交易已保存,但部分标签同步失败',
          type: ToastType.warning);
    }
  }

  Future<void> _inferTypeAndAccountsFromExisting(Transaction t) async {
    List<Account> accounts = const [];
    try {
      final repo = getIt<AccountRepository>();
      final result = await repo.list();
      result.fold((_) {}, (list) => accounts = list);
    } catch (_) {}
    if (!mounted) return;
    setState(() => _applyInference(t, accounts));
  }

  void _applyInference(Transaction t, List<Account> accounts) {
    if (_appliedExistingInference) return;
    _appliedExistingInference = true;
    AccountType? typeOf(String id) => accounts
        .firstWhere((a) => a.id == id, orElse: () => _anon(id))
        .accountType;
    TransactionEntry? dr, cr;
    for (final e in t.entries) {
      if (dr == null && e.debitCents > 0) dr = e;
      if (cr == null && e.creditCents > 0) cr = e;
    }
    final drType = dr == null ? null : typeOf(dr.accountId);
    final crType = cr == null ? null : typeOf(cr.accountId);
    if (drType == AccountType.expense && crType == AccountType.asset) {
      _type = TxnType.expense;
      _categoryAccountId = dr!.accountId;
      _assetAccountId = cr!.accountId;
    } else if (drType == AccountType.asset && crType == AccountType.income) {
      _type = TxnType.income;
      _assetAccountId = dr!.accountId;
      _categoryAccountId = cr!.accountId;
    } else if (drType == AccountType.asset && crType == AccountType.asset) {
      _type = TxnType.transfer;
      _toAccountId = dr!.accountId;
      _assetAccountId = cr!.accountId;
    } else if (dr != null && cr != null) {
      _type = TxnType.expense;
      _categoryAccountId = dr.accountId;
      _assetAccountId = cr.accountId;
    }
  }

  @override
  void dispose() {
    // F63 FR-3:离开表单清注入标题。照 F59 先例延到帧末清:dispose 发生在
    // 元素树拆除锁定期,同步 notify 会打顶栏的 markNeedsBuild during lock
    // (真壳 e2e 实测硬失败;裸 harness 单测不现形)。
    scheduleDetailTitleClear();
    _amountCtrl.dispose();
    _payeeCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  int get _amountCents =>
      ((double.tryParse(_amountCtrl.text.replaceAll(',', '')) ?? 0) * 100)
          .round();

  /// 千分位 + 两位小数格式化（对齐 OD `fmt()`：1,126.00）。+1,000 chip 也能
  /// 显示千分位。解析时 [replaceAll] 去逗号，故可重复 +add。
  String _formatAmount(double yuan) {
    final rounded = (yuan * 100).round() / 100;
    final abs = rounded.abs();
    final yuanPart = abs.floor();
    final frac = ((abs - yuanPart) * 100).round().toString().padLeft(2, '0');
    final grouped = yuanPart.toString().replaceAllMapped(
        RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},');
    return '$grouped.$frac';
  }

  void _addQuick(int yuanCents) {
    final cur = (double.tryParse(_amountCtrl.text.replaceAll(',', '')) ?? 0) *
        100;
    setState(() {
      _amountCtrl.text = _formatAmount((cur + yuanCents) / 100);
    });
  }

  void _clearAmount() {
    setState(() => _amountCtrl.clear());
  }

  void _toggleTag(String tagId) {
    setState(() {
      if (_selectedTagIds.contains(tagId)) {
        _selectedTagIds.remove(tagId);
      } else {
        _selectedTagIds.add(tagId);
      }
    });
  }

  /// dev 反馈⑧a:表单内新建分类。小对话框只收名称;账类按当前表单方向
  /// (支出→Expense 账户 / 收入→Income 账户),创建走分类页同一服务
  /// ([CreateAccountUseCase],参数与 CategoryBloc 新建分支同构),成功后
  /// 自动选中 —— 选项列表本身由 ⑧b 的 watch 流自动补上该新分类。
  Future<void> _showNewCategoryDialog() async {
    final isIncome = _type == TxnType.income;
    final name = await showDialog<String>(
      context: context,
      builder: (dialogContext) => _NewCategoryDialog(isIncome: isIncome),
    );
    if (name == null || name.isEmpty) return; // 取消/留空不落库
    final result = await getIt<CreateAccountUseCase>()(
      CreateAccountParams(
        name: name,
        accountType: isIncome ? AccountType.income : AccountType.expense,
        // 与 CategoryBloc 新建分支同构:expense/income 分类账户走
        // NewCategoryAccount(category 字段对分类账户无意义,服务端忽略)。
        category: AccountCategory.otherAsset,
        currencyCode: 'CNY',
        initialBalanceCents: 0,
        ownership: Ownership.personal,
      ),
    );
    if (!mounted) return;
    result.fold(
      (failure) =>
          AppToast.show(context, failure.displayMessage, type: ToastType.error),
      (created) {
        // 建完自动选中;下拉选项由 watch 流(watchAccounts)即时补上。
        setState(() => _categoryAccountId = created.id);
        AppToast.show(context, '分类「${created.name}」已创建并选中',
            type: ToastType.success);
      },
    );
  }

  List<TransactionEntry> _buildEntries() {
    final amt = _amountCents;
    // update 是全分录替换(本地/远端同语义),note 必须随包携带 —— 否则编辑
    // 保存会把原 entry note 冲掉。新建路径不走这里(note 经各 Record* 事件传)。
    final note = _noteCtrl.text.trim();
    switch (_type) {
      case TxnType.expense:
        return [
          TransactionEntry(
              accountId: _categoryAccountId ?? '',
              debitCents: amt,
              creditCents: 0,
              note: note),
          TransactionEntry(
              accountId: _assetAccountId ?? '',
              debitCents: 0,
              creditCents: amt,
              note: note),
        ];
      case TxnType.income:
        return [
          TransactionEntry(
              accountId: _assetAccountId ?? '',
              debitCents: amt,
              creditCents: 0,
              note: note),
          TransactionEntry(
              accountId: _categoryAccountId ?? '',
              debitCents: 0,
              creditCents: amt,
              note: note),
        ];
      case TxnType.transfer:
        return [
          TransactionEntry(
              accountId: _toAccountId ?? '',
              debitCents: amt,
              creditCents: 0,
              note: note),
          TransactionEntry(
              accountId: _assetAccountId ?? '',
              debitCents: 0,
              creditCents: amt,
              note: note),
        ];
    }
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    _formKey.currentState!.save();

    final bloc = context.read<TransactionFormBloc>();
    final s = bloc.state;
    final accounts = s is TransactionFormReady
        ? s.accounts
        : (s is TransactionFormSubmitting ? s.accounts : const <Account>[]);
    final description = _resolveDescription(accounts);
    final transactionTime = _transactionTimeRfc3339();
    if (_isEdit) {
      switch (_type) {
        case TxnType.expense:
          if (_assetAccountId == null || _categoryAccountId == null) return;
          break;
        case TxnType.income:
          if (_assetAccountId == null || _categoryAccountId == null) return;
          break;
        case TxnType.transfer:
          if (_assetAccountId == null || _toAccountId == null) return;
          break;
      }
      bloc.add(UpdateTransactionRequested(
        id: _existingId!,
        version: _existingVersion,
        transactionDate: _date,
        description: description,
        entries: _buildEntries(),
      ));
      return;
    }
    switch (_type) {
      case TxnType.expense:
        if (_assetAccountId == null || _categoryAccountId == null) return;
        bloc.add(RecordExpenseRequested(
          transactionDate: _date,
          assetAccountId: _assetAccountId!,
          expenseAccountId: _categoryAccountId!,
          amountCents: _amountCents,
          description: description,
          note: _noteCtrl.text.trim(),
          transactionTime: transactionTime,
        ));
        break;
      case TxnType.income:
        if (_assetAccountId == null || _categoryAccountId == null) return;
        bloc.add(RecordIncomeRequested(
          transactionDate: _date,
          assetAccountId: _assetAccountId!,
          incomeAccountId: _categoryAccountId!,
          amountCents: _amountCents,
          description: description,
          note: _noteCtrl.text.trim(),
          transactionTime: transactionTime,
        ));
        break;
      case TxnType.transfer:
        if (_assetAccountId == null || _toAccountId == null) return;
        bloc.add(RecordTransferRequested(
          transactionDate: _date,
          fromAccountId: _assetAccountId!,
          toAccountId: _toAccountId!,
          amountCents: _amountCents,
          description: description,
          note: _noteCtrl.text.trim(),
          transactionTime: transactionTime,
        ));
        break;
    }
  }

  /// 商户留空 → 自动以分类账户名作为描述(用户拍板方案 2):描述即列表行/
  /// 详情页的标题,补全后不再出现「(无描述)」;编辑模式对旧空描述同样生效
  /// (下次保存时补写)。转账无分类账户 → 「转账」字面;账户名解析不到
  /// (下拉未选中走不到提交,理论兜底)→ 退回类型文案,保证描述永不为空。
  String _resolveDescription(List<Account> accounts) {
    final text = _payeeCtrl.text.trim();
    if (text.isNotEmpty) return text;
    String nameOf(String? id) {
      for (final a in accounts) {
        if (a.id == id) return a.name;
      }
      return '';
    }

    switch (_type) {
      case TxnType.expense:
      case TxnType.income:
        final name = nameOf(_categoryAccountId);
        return name.isNotEmpty ? name : _type.label;
      case TxnType.transfer:
        return '转账';
    }
  }

  String _transactionTimeRfc3339() {
    final local = DateTime(
      _date.year,
      _date.month,
      _date.day,
      _time.hour,
      _time.minute,
    );
    return local.toUtc().toIso8601String();
  }

  /// 实时复式预览分录（type/amount/account/category 变 → 重建）。preview widget
  /// 据此渲染借/贷/合计/平衡/sum 文案。entry.note 注入账户名（preview widget
  /// 副标回退用 note）。
  List<TransactionEntry> _previewEntries(List<Account> accounts) {
    final amt = _amountCents;
    String nameOf(String? id) => accounts
        .firstWhere((a) => a.id == id, orElse: () => _anon(id ?? ''))
        .name;
    switch (_type) {
      case TxnType.expense:
        return [
          TransactionEntry(
              accountId: _categoryAccountId ?? '',
              debitCents: amt,
              creditCents: 0,
              note: nameOf(_categoryAccountId)),
          TransactionEntry(
              accountId: _assetAccountId ?? '',
              debitCents: 0,
              creditCents: amt,
              note: nameOf(_assetAccountId)),
        ];
      case TxnType.income:
        return [
          TransactionEntry(
              accountId: _assetAccountId ?? '',
              debitCents: amt,
              creditCents: 0,
              note: nameOf(_assetAccountId)),
          TransactionEntry(
              accountId: _categoryAccountId ?? '',
              debitCents: 0,
              creditCents: amt,
              note: nameOf(_categoryAccountId)),
        ];
      case TxnType.transfer:
        return [
          TransactionEntry(
              accountId: _toAccountId ?? '',
              debitCents: amt,
              creditCents: 0,
              note: nameOf(_toAccountId)),
          TransactionEntry(
              accountId: _assetAccountId ?? '',
              debitCents: 0,
              creditCents: amt,
              note: nameOf(_assetAccountId)),
        ];
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.yucai.bg,
      // F63 FR-3:FormLeaveGuard 包 body(脏态弹确认,净态直走;提交成功的
      // 程序化 pop 不经 canPop 不受影响)+ DetailTitleSync 三级面包屑注入。
      body: FormLeaveGuard(
        isDirty: () => _dirty,
        child: Stack(
          children: [
            BlocConsumer<TransactionFormBloc, TransactionFormState>(
        listenWhen: (prev, curr) =>
            curr is TransactionFormSuccess || curr is TransactionFormError,
        listener: (context, state) async {
          if (state is TransactionFormSuccess) {
            // transaction 已持久化 → 同步 tag diff(AddTag/RemoveTag)后再 pop。
            // 新建:_originalTagIds 为空(全部选中为新增);编辑:_originalTagIds
            // 为加载时快照。txnId 来自 bloc success(create 拿新 id / update 用 e.id)。
            // 跨页刷新:本页可能从任意 branch push而来,仪表盘/账户列表等
            // 驻留页(IndexedStack 分支,不重建不 didPopNext)依赖全局通知器
            // 重拉页面级缓存 —— 照设置页导入存档 bump 先例。
            getIt<DataRefreshNotifier>().bump();
            final navigator = Navigator.of(context);
            final txnId = state.transactionId;
            if (txnId != null) {
              await _syncTags(txnId,
                  existingTagIds:
                      _isEdit ? _originalTagIds : const <String>{});
              // v6 关联订阅:交易已入账,推进订阅的下次续费(失败不阻断
              // pop —— 交易本体已成功,关联可重试)。
              if (!_isEdit &&
                  _type == TxnType.expense &&
                  _linkedTemplateId != null) {
                await _linkSubscription(_linkedTemplateId!, txnId);
              }
            }
            if (mounted) navigator.pop(true);
          } else if (state is TransactionFormError) {
            AppToast.show(context, state.message, type: ToastType.error);
          }
        },
        builder: (context, state) {
          if (state is TransactionFormLoading ||
              state is TransactionFormInitial) {
            return const Center(child: CircularProgressIndicator());
          }
          final accounts = state is TransactionFormReady
              ? state.accounts
              : (state is TransactionFormSubmitting
                  ? state.accounts
                  : const <Account>[]);
          // 反馈⑦:描述「最近使用」建议(Ready 一次性快照;Submitting 期
          // AbsorbPointer 已锁表单,空表即可)。
          final suggestions = state is TransactionFormReady
              ? state.descriptionSuggestions
              : const <String>[];
          final submitting = state is TransactionFormSubmitting;
          final inlineError =
              state is TransactionFormReady ? state.error : null;

          return SafeArea(
            child: Column(
              children: [
                // page-head（固定顶部，不随内容滚动）—— OD .page-head。
                _PageHead(
                  title: _isEdit ? '编辑交易' : '记一笔',
                  submitting: submitting,
                  onCancel: () => Navigator.of(context).maybePop(),
                  onSubmit: _submit,
                ),
                Divider(height: 1, color: context.yucai.border),
                Expanded(
                  child: AbsorbPointer(
                    absorbing: submitting,
                    child: ResponsiveLayout(
                      mobile: _stacked(accounts, suggestions, inlineError),
                      tablet: _stacked(accounts, suggestions, inlineError),
                      desktop: _twoColumn(accounts, suggestions, inlineError),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
            ),
            // F63 FR-3:三级面包屑注入串;放滚动容器外。
            DetailTitleSync(title: _crumbTitle),
          ],
        ),
      ),
    );
  }

  static Account _anon(String id) => Account(
        id: id,
        name: id.isEmpty
            ? '(未选)'
            : (id.length > 6 ? '#${id.substring(0, 6)}' : '#$id'),
        accountType: AccountType.asset,
        category: AccountCategory.savings,
        currencyCode: 'CNY',
        initialBalanceCents: 0,
        currentBalanceCents: 0,
        ownership: Ownership.personal,
        status: AccountStatus.active,
      );

  // ───────────────────────── 响应式布局 ─────────────────────────

  /// Mobile/tablet：1-col 堆叠（form 各 card → preview → hint）。
  Widget _stacked(
      List<Account> accounts, List<String> suggestions, String? inlineError) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
          AppSpacing.md, AppSpacing.md, AppSpacing.md, AppSpacing.xl),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildForm(accounts, suggestions, inlineError),
              const SizedBox(height: AppSpacing.md),
              _buildPreview(accounts),
              const SizedBox(height: AppSpacing.md),
              const _HintCard(),
            ],
          ),
        ),
      ),
    );
  }

  /// Desktop：2-col —— 左 form(流体 1fr) 自行滚动 + 右 preview(360px 固定 sticky)
  /// 独立滚动。form 滚动时 preview 钉在顶部（OD position:sticky top:84px 语义）。
  Widget _twoColumn(
      List<Account> accounts, List<String> suggestions, String? inlineError) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.xl),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1240),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 左：form（流体，可滚动）
              Expanded(
                child: SingleChildScrollView(
                  child: _buildForm(accounts, suggestions, inlineError),
                ),
              ),
              const SizedBox(width: AppSpacing.lg),
              // 右：preview + hint（固定 360px，与 form 独立滚动 → sticky）
              SizedBox(
                width: 360,
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildPreview(accounts),
                      const SizedBox(height: AppSpacing.md),
                      const _HintCard(),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ───────────────────────── LEFT: form ─────────────────────────

  Widget _buildForm(
      List<Account> accounts, List<String> suggestions, String? inlineError) {
    final assetAccounts =
        accounts.where((a) => a.accountType == AccountType.asset).toList();
    // F34:支出支付方式放开信用卡——支付账户 = asset ∪ 信用卡类负债
    // (刷卡消费 = 借:支出 / 贷:信用卡,余额更新器 liability=credit−debit
    // 既有语义,余额向欠款方向累积)。转账/收入维持 asset-only。
    final paymentAccounts = [
      ...assetAccounts,
      ...accounts.where((a) =>
          a.accountType == AccountType.liability &&
          a.category == AccountCategory.creditCard),
    ];
    final expenseAccounts =
        accounts.where((a) => a.accountType == AccountType.expense).toList();
    final incomeAccounts =
        accounts.where((a) => a.accountType == AccountType.income).toList();

    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // type tabs（OD .tabs —— 无外层标题，直接分段控件）
          _FormTypeTabs(
            selected: _type,
            onChanged: (v) => setState(() {
              _type = v;
              _categoryAccountId = null;
              _toAccountId = null;
              // F34:支付账户选项集随类型变化(支出=asset∪信用卡,其余
              // asset-only)。已选 id 不在新选项集则清空,保下拉
              // value ⊆ items(T5 同款守卫,防 Dropdown 断言崩溃)。
              final paymentOptions =
                  v == TxnType.expense ? paymentAccounts : assetAccounts;
              if (_assetAccountId != null &&
                  !paymentOptions.any((a) => a.id == _assetAccountId)) {
                _assetAccountId = null;
              }
            }),
          ),
          const SizedBox(height: AppSpacing.lg),

          // hero amount panel
          _HeroAmount(
            controller: _amountCtrl,
            validator: (v) {
              final cents = ((double.tryParse((v ?? '').replaceAll(',', '')) ??
                      0) *
                  100).round();
              return cents <= 0 ? '金额必须大于 0' : null;
            },
            onQuickAdd: _addQuick,
            onClear: _clearAmount,
          ),
          const SizedBox(height: AppSpacing.lg),

          // card1 「1 账户与分类」（2-col field-grid，3 mode 互斥）
          _OdCard(
            child: _NumberedSection(
              number: 1,
              title: '账户与分类',
              child: _accountCategoryGrid(
                assetAccounts,
                paymentAccounts,
                expenseAccounts,
                incomeAccounts,
                accounts),
            ),
          ),
          const SizedBox(height: AppSpacing.lg),

          // card2 「2 交易详情」
          _OdCard(
            child: _NumberedSection(
              number: 2,
              title: '交易详情',
              // 「现在」钮在标题行的右端、两个输入框外面(F81 收尾裁定⑫:
              // 用户裁定不放输入框里面);样式照金额下面那排快捷钮。
              trailing: Tooltip(
                message: '把日期和时间设成当前',
                child: _QuickChip(label: '现在', onTap: _setNow),
              ),
              child: _detailsFields(suggestions),
            ),
          ),
          if (inlineError != null) ...[
            const SizedBox(height: AppSpacing.md),
            Text(inlineError,
                style:
                    TextStyle(color: context.yucai.negative, fontSize: 13)),
          ],
        ],
      ),
    );
  }

  /// card1 字段 —— 按 type 切换 3 mode（互斥），每 mode = 2-col field-grid。
  Widget _accountCategoryGrid(
    List<Account> assetAccounts,
    List<Account> paymentAccounts,
    List<Account> expenseAccounts,
    List<Account> incomeAccounts,
    List<Account> allAccounts,
  ) {
    final List<Widget> fields;
    switch (_type) {
      case TxnType.expense:
        fields = [
          // F34:转出账户(支付方式)= asset ∪ 信用卡,刷卡消费落
          // 借:支出 / 贷:信用卡。
          _accountField('转出账户', '例如：招商银行、现金', paymentAccounts,
              _assetAccountId, (v) => setState(() => _assetAccountId = v),
              allAccounts: allAccounts),
          _accountField('支出分类', '例如：餐饮、交通', expenseAccounts,
              _categoryAccountId, (v) => setState(() => _categoryAccountId = v),
              allAccounts: allAccounts, onNew: _showNewCategoryDialog),
          // v6 关联订阅(可选):提交成功后推进该订阅的下次续费。
          // 金额/账户以表单为准 —— 优惠券实付、储值卡付款均直接成立。
          if (_linkableTemplates.isNotEmpty)
            DropdownButtonFormField<String>(
              initialValue: _linkedTemplateId,
              decoration: const InputDecoration(
                labelText: '关联订阅(可选)',
                helperText: '提交后推进该订阅的下次续费',
              ),
              items: [
                const DropdownMenuItem(value: '', child: Text('不关联')),
                for (final t in _linkableTemplates)
                  DropdownMenuItem(value: t.id, child: Text(t.name)),
              ],
              onChanged: (v) =>
                  setState(() => _linkedTemplateId = (v == '' ? null : v)),
            ),
        ];
        break;
      case TxnType.income:
        fields = [
          _accountField('转入账户', '例如：招商银行、现金', assetAccounts,
              _assetAccountId, (v) => setState(() => _assetAccountId = v),
              allAccounts: allAccounts),
          _accountField('收入分类', '例如：工资、理财收益', incomeAccounts,
              _categoryAccountId, (v) => setState(() => _categoryAccountId = v),
              allAccounts: allAccounts, onNew: _showNewCategoryDialog),
        ];
        break;
      case TxnType.transfer:
        fields = [
          _accountField('转出账户', '钱从哪来', assetAccounts, _assetAccountId,
              (v) => setState(() => _assetAccountId = v),
              allAccounts: allAccounts),
          _accountField('转入账户', '钱到哪去', assetAccounts, _toAccountId,
              (v) => setState(() => _toAccountId = v),
              excludeId: _assetAccountId, allAccounts: allAccounts),
        ];
        break;
    }
    return Column(
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: fields[0]),
            const SizedBox(width: AppSpacing.md),
            Expanded(child: fields[1]),
          ],
        ),
        // 第 3+ 字段纵向补排(v6 关联订阅下拉;两列网格放不下的扩展位)。
        for (final f in fields.skip(2)) ...[
          const SizedBox(height: AppSpacing.md),
          f,
        ],
      ],
    );
  }

  /// 单个账户字段：label(标题 + 类型 tag) + 下拉 + bal-hint。
  /// [onNew] 非空 = 分类字段(dev 反馈⑧a):下拉尾部附「+ 新建分类」入口。
  Widget _accountField(
    String title,
    String hint,
    List<Account> options,
    String? selected,
    ValueChanged<String?> onChanged, {
    String? excludeId,
    required List<Account> allAccounts,
    VoidCallback? onNew,
  }) {
    final items = options.where((a) => a.id != excludeId).toList();
    Account? selectedAcct;
    if (selected != null) {
      for (final a in allAccounts) {
        if (a.id == selected) {
          selectedAcct = a;
          break;
        }
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(title,
                style: TextStyle(
                    color: context.yucai.muted, fontSize: 12.5)),
            const SizedBox(width: 6),
            _accountFieldTag(options),
          ],
        ),
        const SizedBox(height: 7),
        DropdownButtonFormField<String>(
          value: (selected != null && items.any((a) => a.id == selected))
              ? selected
              : null,
          isExpanded: true,
          decoration: InputDecoration(
            isDense: true,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            // ⑧a:「+」新建分类入口 —— suffix 常驻下拉框内右侧,零裸色(accent)。
            suffixIcon: onNew == null
                ? null
                : IconButton(
                    key: const ValueKey('txn_form_new_category'),
                    tooltip: '新建分类',
                    icon: Icon(LucideIcons.plus,
                        size: 17, color: context.yucai.accent),
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                        minWidth: 34, minHeight: 34),
                    onPressed: onNew,
                  ),
            border: OutlineInputBorder(
              borderRadius: AppRadius.smBorder,
              borderSide: BorderSide(color: context.yucai.border),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: AppRadius.smBorder,
              borderSide: BorderSide(color: context.yucai.border),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: AppRadius.smBorder,
              borderSide: BorderSide(color: context.yucai.accent),
            ),
            hintText: hint,
          ),
          items: items
              .map((a) => DropdownMenuItem(value: a.id, child: Text(a.name)))
              .toList(),
          onChanged: onChanged,
          validator: (v) => (v == null || v.isEmpty) ? '请选择$title' : null,
        ),
        _balanceHint(selectedAcct),
      ],
    );
  }

  /// OD .field>label .tag：资产(灰) / 费用·收入(金)。按 options 推断类型。
  Widget _accountFieldTag(List<Account> options) {
    if (options.isEmpty) return const SizedBox.shrink();
    final type = options.first.accountType;
    final String label;
    final bool isAsset;
    switch (type) {
      case AccountType.asset:
        label = '资产';
        isAsset = true;
        break;
      case AccountType.expense:
        label = '费用';
        isAsset = false;
        break;
      case AccountType.income:
        label = '收入';
        isAsset = false;
        break;
      default:
        return const SizedBox.shrink();
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: isAsset ? context.yucai.surfaceAlt : context.yucai.accentSoft,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(label,
          style: TextStyle(
              color: isAsset ? context.yucai.muted : context.yucai.accent,
              fontSize: 10,
              fontWeight: FontWeight.w500,
              letterSpacing: 0.5)),
    );
  }

  /// OD .bal-hint：资产「当前余额」/ expense「累计支出」/ income「累计收入」。
  /// 月度汇总 backend 未返回 → 用 lifetime currentBalanceCents 近似（保留语义）。
  Widget _balanceHint(Account? acct) {
    if (acct == null) return const SizedBox.shrink();
    final cents = acct.currentBalanceCents;
    final String label;
    switch (acct.accountType) {
      case AccountType.asset:
        label = '当前余额';
        break;
      case AccountType.expense:
        label = '累计支出';
        break;
      case AccountType.income:
        label = '累计收入';
        break;
      default:
        return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        children: [
          Text('$label ',
              style: TextStyle(color: context.yucai.muted, fontSize: 12)),
          Text(_fmtCents(cents),
              style: TextStyle(
                  color: context.yucai.fg,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  fontFeatures: AppTypography.tabularFigures)),
        ],
      ),
    );
  }

  /// 「现在」钮(F81 收尾裁定⑪,位置由裁定⑫定):日期、时间一起设成当前。
  /// 时间由本页持有;日期框是 FormField,经它的 state 改值。
  void _setNow() {
    final now = DateTime.now();
    setState(() => _time = TimeOfDay.fromDateTime(now));
    // 与在日期框里选日期同口径:归一化成 UTC 零点(F38)。
    _dateFieldKey.currentState
        ?.didChange(DateTime.utc(now.year, now.month, now.day));
  }

  /// card2 字段：field-grid(日期 | 时间) + 商户 + 备注 textarea + 标签 chip-row。
  /// [suggestions]:描述(交易对象/商户)字段的「最近使用」历史建议(反馈⑦)。
  Widget _detailsFields(List<String> suggestions) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 交易日期 | 交易时间（field-grid 2-col，mono）。窄的时候上下排:
        // 并排放不下完整的日期和时间框里的「现在」钮(390 宽实测值被折成
        // 两行);原型的 .frow 在窄屏也是单列。440 是两个框并排各留 212
        // 像素(值、钮、图标都放得下)的界线。
        LayoutBuilder(builder: (context, constraints) {
          final dateField = DatePickerInput(
            key: _dateFieldKey,
            label: '交易日期',
            initialValue: _date,
            onSaved: (v) => _date = v ?? DateTime.now(),
          );
          final timeField = TimePickerInput(
            label: '交易时间',
            initialTime: _time,
            onChanged: (t) => setState(() => _time = t),
          );
          if (constraints.maxWidth < 440) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                dateField,
                const SizedBox(height: AppSpacing.md),
                timeField,
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: dateField),
              const SizedBox(width: AppSpacing.md),
              Expanded(child: timeField),
            ],
          );
        }),
        const SizedBox(height: AppSpacing.md),
        // 交易对象 / 商户(反馈⑦:输入时下拉「最近使用」历史建议,点击/回车填入)
        DescriptionSuggestionsField(
          controller: _payeeCtrl,
          suggestions: suggestions,
        ),
        const SizedBox(height: AppSpacing.md),
        // 备注 textarea
        TextFormField(
          controller: _noteCtrl,
          maxLines: 3,
          decoration: const InputDecoration(
            labelText: '备注',
            hintText: '补充说明，例如：聚餐人数、报销事由…',
            alignLabelWithHint: true,
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        // 标签 chip-row（OD .tag-row —— 真 tag 多选 + 持久化）
        _tagsChipRow(),
      ],
    );
  }

  /// OD .tag-row：真 tag multi-select toggle。chip 背景/边框/文字色取自
  /// [Tag.color](#RRGGBB)；选中 = 实色背景 + ✓，未选 = 透明背景 + 彩色边框。
  /// dev 反馈:此前 _allTags 为空(ListTags 失败/无 tag)时整行不渲染 →
  /// 没有任何入口能新建/选中标签。现恒渲染:trailing「+ 新建」chip 内联
  /// 创建(建完自动选中),行尾「管理」进 /settings/tags 编辑/删除。
  Widget _tagsChipRow() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text('标签',
                style: TextStyle(color: context.yucai.muted, fontSize: 12.5)),
            SizedBox(width: 6),
            Text('（可多选）',
                style: TextStyle(color: context.yucai.muted, fontSize: 12)),
            const Spacer(),
            InkWell(
              onTap: () => context.push('/settings/tags'),
              borderRadius: BorderRadius.circular(4),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(LucideIcons.settings2,
                        size: 12, color: context.yucai.muted),
                    const SizedBox(width: 3),
                    Text('管理',
                        style: TextStyle(
                            color: context.yucai.muted, fontSize: 12)),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final tag in _allTags)
              _RealTagChip(
                tag: tag,
                on: _selectedTagIds.contains(tag.id),
                onTap: () => _toggleTag(tag.id),
              ),
            _AddTagChip(onTap: _showCreateTagDialog),
          ],
        ),
      ],
    );
  }

  /// 表单内新建标签(小对话框:名称 + 颜色,与标签管理页同构)。表单无
  /// TagBloc,直接走 [TagRepository.create](与 _loadTags 的取数同源);
  /// 成功后追加进 _allTags 并自动选中 —— 闭环「创建即选择」。
  Future<void> _showCreateTagDialog() async {
    final nameCtrl = TextEditingController();
    var color = '#b08d57';
    final ok = await showDialog<bool>(
      context: context,
      builder: (dctx) => StatefulBuilder(
        builder: (dctx, setSt) => AlertDialog(
          title: const Text('新建标签'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('名称',
                  style:
                      TextStyle(color: context.yucai.muted, fontSize: 12)),
              const SizedBox(height: AppSpacing.xs),
              TextField(
                controller: nameCtrl,
                autofocus: true,
                decoration: const InputDecoration(
                    border: OutlineInputBorder(),
                    isDense: true,
                    hintText: '例如：日常'),
              ),
              const SizedBox(height: AppSpacing.md),
              Text('颜色',
                  style:
                      TextStyle(color: context.yucai.muted, fontSize: 12)),
              const SizedBox(height: AppSpacing.xs),
              TagColorPicker(
                  selected: color, onChanged: (c) => setSt(() => color = c)),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dctx, false),
                child: const Text('取消')),
            FilledButton(
              onPressed: () {
                if (nameCtrl.text.trim().isEmpty) {
                  ScaffoldMessenger.of(dctx).showSnackBar(
                      const SnackBar(content: Text('名称不能为空')));
                  return;
                }
                Navigator.pop(dctx, true);
              },
              child: const Text('创建'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    // nameCtrl 不手动 dispose:对话框 pop 动画期间 TextField 仍挂树,提前
    // dispose 会触发 used-after-dispose 断言(标签管理页对话框同款惯例)。
    final name = nameCtrl.text.trim();
    final result =
        await getIt<TagRepository>().create(name: name, color: color);
    if (!mounted) return;
    result.fold(
      (f) => AppToast.show(context, f.displayMessage, type: ToastType.error),
      (tag) {
        setState(() {
          _allTags = [..._allTags, tag];
          _selectedTagIds.add(tag.id);
        });
        AppToast.show(context, '标签「${tag.name}」已创建并选中',
            type: ToastType.success);
      },
    );
  }

  // ───────────────────────── RIGHT: preview ─────────────────────────

  Widget _buildPreview(List<Account> accounts) {
    return _FormJournalPreview(
      entries: _previewEntries(accounts),
      amountCents: _amountCents,
      accountNameOf: (id) =>
          accounts.firstWhere((a) => a.id == id, orElse: () => _anon(id)).name,
      accountTypeOf: (id) => accounts
          .firstWhere((a) => a.id == id, orElse: () => _anon(id))
          .accountType,
    );
  }
}

// ───────────────────────── OD 对齐组件 ─────────────────────────

/// 分 → 「¥1,234.56」（千分位 + 两位小数）。
String _fmtCents(int cents) {
  final abs = cents.abs();
  final yuan = abs ~/ 100;
  final frac = (abs % 100).toString().padLeft(2, '0');
  final yuanStr = yuan.toString().replaceAllMapped(
      RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},');
  return '¥$yuanStr.$frac';
}

/// OD .card .card-pad：白底 + 14px 圆角 + 边框 + 极淡阴影 + 22×24 内边距。
/// 左列各 card（账户与分类 / 交易详情）的外壳。
class _OdCard extends StatelessWidget {
  const _OdCard({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 22),
      decoration: BoxDecoration(
        color: context.yucai.surface,
        borderRadius: AppRadius.lgBorder,
        border: Border.all(color: context.yucai.border),
        // 黑阴影豁免(暗底不可见 = v2 暗色无阴影),保原值。
        boxShadow: const [
          BoxShadow(
              color: Color(0x09000000),
              blurRadius: 20,
              offset: Offset(0, 6)),
        ],
      ),
      child: child,
    );
  }
}

/// page-head:h1(serif 26px) + 右侧 actions(取消 btn + 保存(F63 返回链接退役
/// btn-primary gold ✓)。固定在顶部，不随内容滚动。
class _PageHead extends StatelessWidget {
  const _PageHead({
    required this.title,
    required this.submitting,
    required this.onCancel,
    required this.onSubmit,
  });

  final String title;
  final bool submitting;
  final VoidCallback onCancel;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.md),
      child: Row(
        children: [
          // F63 FR-3:「‹ 返回」链接退役(规范 D 禁项;回退走顶栏面包屑/
          // 系统返回,经脏态守卫确认)。
          const SizedBox(width: AppSpacing.xs),
          DefaultTextStyle(
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w600,
              fontFamily: AppTypography.displayFamily,
              fontFamilyFallback: AppTypography.displayFallback,
              color: context.yucai.fg,
            ),
            child: Text(title),
          ),
          const Spacer(),
          // 取消 btn（OD .btn）
          _TextBtn(label: '取消', onTap: onCancel),
          const SizedBox(width: AppSpacing.sm),
          // 保存 btn-primary（gold 实心 + ✓ 图标）
          _GoldSaveBtn(onTap: submitting ? null : onSubmit),
        ],
      ),
    );
  }
}

class _TextBtn extends StatelessWidget {
  const _TextBtn({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: AppRadius.smBorder,
      child: Container(
        height: 38,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: context.yucai.surface,
          border: Border.all(color: context.yucai.border),
          borderRadius: AppRadius.smBorder,
        ),
        child: Text(label,
            style: TextStyle(
                color: context.yucai.fg, fontSize: 13.5, fontWeight: FontWeight.w500)),
      ),
    );
  }
}

class _GoldSaveBtn extends StatelessWidget {
  const _GoldSaveBtn({required this.onTap});
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return InkWell(
      onTap: onTap,
      borderRadius: AppRadius.smBorder,
      child: Container(
        height: 38,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: enabled ? context.yucai.accent : context.yucai.accent.withValues(alpha: 0.5),
          border: Border.all(color: context.yucai.accent),
          borderRadius: AppRadius.smBorder,
        ),
        // F27 FR-1①:保存按钮为 accent 面 —— icon/文字全部 onAccent
        // (暗=金底深墨;disabled 档底色 0.5 派生不变)。
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(LucideIcons.check, size: 16, color: context.yucai.onAccent),
            const SizedBox(width: 7),
            Text('保存',
                style: TextStyle(
                    color: context.yucai.onAccent,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500)),
          ],
        ),
      ),
    );
  }
}

/// OD type tabs：三等宽分段，每段 = colored dot + 标签 + sub-caption。
class _FormTypeTabs extends StatelessWidget {
  const _FormTypeTabs({required this.selected, required this.onChanged});

  final TxnType selected;
  final ValueChanged<TxnType> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: context.yucai.bg,
        border: Border.all(color: context.yucai.border),
        borderRadius: BorderRadius.circular(11),
      ),
      child: Row(
        children: [
          for (final t in TxnType.values)
            Expanded(
              child: _TypeTab(
                type: t,
                selected: selected == t,
                onTap: () => onChanged(t),
              ),
            ),
        ],
      ),
    );
  }
}

class _TypeTab extends StatefulWidget {
  const _TypeTab({
    required this.type,
    required this.selected,
    required this.onTap,
  });

  final TxnType type;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_TypeTab> createState() => _TypeTabState();
}

class _TypeTabState extends State<_TypeTab> {
  bool _hover = false;

  (Color, String) get _styling {
    switch (widget.type) {
      case TxnType.expense:
        return (context.yucai.negative, '花出去的钱');
      case TxnType.income:
        return (context.yucai.positive, '收进来的钱');
      case TxnType.transfer:
        return (context.yucai.accent, '账户间划转');
    }
  }

  @override
  Widget build(BuildContext context) {
    final (dotColor, sub) = _styling;
    final selected = widget.selected;
    final fg = selected ? context.yucai.fg : context.yucai.muted;
    final subColor = selected ? context.yucai.muted : context.yucai.muted;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(vertical: 11),
          decoration: BoxDecoration(
            color: selected
                ? context.yucai.surface
                : (_hover ? context.yucai.surfaceAlt : Colors.transparent),
            borderRadius: BorderRadius.circular(8),
            // 黑阴影豁免(暗底不可见 = v2 暗色无阴影),保原值。
            boxShadow: selected
                ? const [
                    BoxShadow(
                        color: Color(0x14000000),
                        blurRadius: 3,
                        offset: Offset(0, 1))
                  ]
                : null,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: selected ? dotColor : subColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(widget.type.label,
                      style: TextStyle(
                          color: fg,
                          fontSize: 14,
                          fontWeight: selected
                              ? FontWeight.w600
                              : FontWeight.w500)),
                ],
              ),
              const SizedBox(height: 2),
              Text(sub, style: TextStyle(color: subColor, fontSize: 11)),
            ],
          ),
        ),
      ),
    );
  }
}

/// OD .amount-wrap：label「交易金额」+ ¥(serif 30px) + 46px mono 输入 +
/// quick chips(+50/+100/+500/+1,000/清零)。
class _HeroAmount extends StatelessWidget {
  const _HeroAmount({
    required this.controller,
    this.validator,
    this.onQuickAdd,
    this.onClear,
  });

  final TextEditingController controller;
  final String? Function(String?)? validator;
  final void Function(int yuanCents)? onQuickAdd;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(22, 24, 22, 22),
      decoration: BoxDecoration(
        color: context.yucai.bg,
        border: Border.all(color: context.yucai.border),
        borderRadius: AppRadius.lgBorder,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('交易金额',
              style: TextStyle(
                  color: context.yucai.muted, fontSize: 12, letterSpacing: 0.6)),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text('¥',
                  style: TextStyle(
                      fontFamily: AppTypography.displayFamily,
                      fontFamilyFallback: AppTypography.displayFallback,
                      fontSize: 30,
                      color: context.yucai.muted)),
              Expanded(
                child: TextFormField(
                  key: const ValueKey('hero_amount'),
                  controller: controller,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(
                        RegExp(r'^-?\d*\.?\d*')),
                  ],
                  style: TextStyle(
                    fontSize: 46,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.02,
                    fontFeatures: AppTypography.tabularFigures,
                    color: context.yucai.fg,
                  ),
                  decoration: InputDecoration(
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    hintText: '0.00',
                    hintStyle: TextStyle(
                        color: context.yucai.muted,
                        fontSize: 46,
                        fontWeight: FontWeight.w500),
                    contentPadding: EdgeInsets.zero,
                    isDense: true,
                  ),
                  validator: validator,
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _chip(context, '+50', () => onQuickAdd?.call(5000)),
              _chip(context, '+100', () => onQuickAdd?.call(10000)),
              _chip(context, '+500', () => onQuickAdd?.call(50000)),
              _chip(context, '+1,000', () => onQuickAdd?.call(100000)),
              _chip(context, '清零', onClear, isClear: true),
            ],
          ),
        ],
      ),
    );
  }

  /// F4-P2:方法补 context 穿线。
  Widget _chip(BuildContext context, String label, VoidCallback? onTap,
      {bool isClear = false}) {
    return _QuickChip(label: label, onTap: onTap, isClear: isClear);
  }
}

/// 表单里的快捷小钮(OD .chip:白底、边框、8 像素圆角):金额下面的
/// +50 / 清零,和「交易详情」标题行的「现在」。
class _QuickChip extends StatelessWidget {
  const _QuickChip({
    required this.label,
    required this.onTap,
    this.isClear = false,
  });

  final String label;
  final VoidCallback? onTap;

  /// 「清零」那枚用次要文字色。
  final bool isClear;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
          decoration: BoxDecoration(
            color: context.yucai.surface,
            border: Border.all(color: context.yucai.border),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: isClear ? context.yucai.muted : context.yucai.fg,
              fontSize: 13,
              fontWeight: FontWeight.w500,
              fontFeatures: AppTypography.tabularFigures,
            ),
          ),
        ),
      ),
    );
  }
}

/// OD numbered section：序号 badge(金浅底) + 标题 + 单个 child（由调用方决定
/// 内部布局：card1 传 2-col Row；card2 传 field-stack Column）。
class _NumberedSection extends StatelessWidget {
  const _NumberedSection({
    required this.number,
    required this.title,
    required this.child,
    this.trailing,
  });

  final int number;
  final String title;
  final Widget child;

  /// 标题行右端的一枚操作(如「交易详情」的「现在」钮),与标题同一行。
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 18,
              height: 18,
              decoration: BoxDecoration(
                color: context.yucai.accentSoft,
                borderRadius: BorderRadius.circular(5),
              ),
              alignment: Alignment.center,
              child: Text('$number',
                  style: TextStyle(
                      color: context.yucai.accent,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      fontFeatures: AppTypography.tabularFigures)),
            ),
            const SizedBox(width: 8),
            Text(title,
                style: TextStyle(
                    color: context.yucai.muted,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    letterSpacing: 1)),
            if (trailing != null) ...[const Spacer(), trailing!],
          ],
        ),
        const SizedBox(height: 14),
        child,
      ],
    );
  }
}

/// OD .tag（card2 标签 chip-row 单元）：on/off toggle，色取自 [Tag.color]。
/// on = 实色背景 + 白字 + ✓；off = 透明背景 + 彩色边框/文字。
/// 「+ 新建」ghost chip —— 标签行 trailing 的内联创建入口(尺寸/圆角对齐
/// [_RealTagChip];虚线边框在 Flutter 无原生支持,以 muted 细边框近似)。
class _AddTagChip extends StatelessWidget {
  const _AddTagChip({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
          decoration: BoxDecoration(
            color: Colors.transparent,
            border: Border.all(color: context.yucai.border),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(LucideIcons.plus,
                  size: 13, color: context.yucai.muted),
              const SizedBox(width: 6),
              Text('新建',
                  style: TextStyle(
                      color: context.yucai.muted, fontSize: 13)),
            ],
          ),
        ),
      ),
    );
  }
}

class _RealTagChip extends StatelessWidget {
  const _RealTagChip({
    required this.tag,
    required this.on,
    required this.onTap,
  });

  final Tag tag;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // F4-P2:回退色注入主题 accent(暗色自动切鎏金)。
    final c = tagColor(tag.color, fallback: context.yucai.accent);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
          decoration: BoxDecoration(
            color: on ? c : Colors.transparent,
            border: Border.all(color: c),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // F27 FR-1② 豁免:选中态 chip 底为 tag 类目身份彩底(用户定义
              // hex,中饱和)—— ✓ 与文字固定白,双板可辨识(非 accent 面)。
              if (on) ...[
                const Text('✓',
                    style: TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w600)),
                const SizedBox(width: 6),
              ],
              Text(tag.name,
                  style: TextStyle(
                    color: on ? Colors.white : c, // 同上:类目身份彩底固定白(F27 豁免)
                    fontSize: 13,
                  )),
            ],
          ),
        ),
      ),
    );
  }
}

// ───────────────────────── RIGHT: 复式分录预览（live） ─────────────────────────

/// OD .preview card —— 复式分录预览（form 专用精简版，与 detail JournalEntry
/// 区别：标题「复式分录预览」+ pv-bal-strip 双列 + pv-foot sum/bal 并列 + pv-note
/// account-as-category 说明）。
///
/// **live 实时**：父页 setState（type/amount/account/category 变）→ 重建本 widget
/// → 借/贷/合计/平衡/sum 全部刷新。无独立 bloc，纯 props 驱动。
class _FormJournalPreview extends StatelessWidget {
  const _FormJournalPreview({
    required this.entries,
    required this.amountCents,
    required this.accountNameOf,
    required this.accountTypeOf,
  });

  final List<TransactionEntry> entries;
  final int amountCents;
  final String Function(String accountId) accountNameOf;
  final AccountType? Function(String accountId) accountTypeOf;

  @override
  Widget build(BuildContext context) {
    final totalDebit = entries.fold<int>(0, (s, e) => s + e.debitCents);
    final totalCredit = entries.fold<int>(0, (s, e) => s + e.creditCents);
    final balanced = totalDebit == totalCredit;
    final amtStr = _fmtCents(amountCents);

    // 借/贷腿（首借/首贷）
    TransactionEntry? dr, cr;
    for (final e in entries) {
      if (dr == null && e.debitCents > 0) dr = e;
      if (cr == null && e.creditCents > 0) cr = e;
    }
    final drName = dr == null ? '(未选)' : _labelOf(dr.accountId);
    final crName = cr == null ? '(未选)' : _labelOf(cr.accountId);
    final drTypeLabel = dr == null ? null : _typeLabel(accountTypeOf(dr.accountId));
    final crTypeLabel = cr == null ? null : _typeLabel(accountTypeOf(cr.accountId));

    return Container(
      decoration: BoxDecoration(
        color: context.yucai.surface,
        borderRadius: AppRadius.lgBorder,
        border: Border.all(color: context.yucai.border),
        // 黑阴影豁免(暗底不可见 = v2 暗色无阴影),保原值。
        boxShadow: const [
          BoxShadow(
              color: Color(0x09000000), blurRadius: 20, offset: Offset(0, 6)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // pv-head
          Container(
            padding: EdgeInsets.fromLTRB(20, 16, 20, 16),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: context.yucai.border)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text('复式分录预览',
                      style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          fontFamily: AppTypography.displayFamily,
                          fontFamilyFallback: AppTypography.displayFallback,
                          color: context.yucai.fg)),
                ),
                Text('DOUBLE-ENTRY',
                    style: TextStyle(
                        fontSize: 11,
                        color: context.yucai.muted,
                        letterSpacing: 0.5,
                        fontFeatures: AppTypography.tabularFigures)),
              ],
            ),
          ),
          // pv-body：借 row + sep + 贷 row
          _PvRow(
              side: '借', sideColor: context.yucai.negative, name: drName, typeLabel: drTypeLabel, amt: amtStr),
          const _PvSep(),
          _PvRow(
              side: '贷', sideColor: context.yucai.positive, name: crName, typeLabel: crTypeLabel, amt: amtStr),
          // pv-bal-strip：借方合计 / 贷方合计 两列
          Container(
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: context.yucai.border)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: _BalCol(
                      label: '借方合计',
                      value: _fmtCents(totalDebit),
                      valueColor: context.yucai.negative),
                ),
                Expanded(
                  child: Container(
                    decoration: BoxDecoration(
                      border: Border(
                          left: BorderSide(color: context.yucai.border)),
                    ),
                    child: _BalCol(
                        label: '贷方合计',
                        value: _fmtCents(totalCredit),
                        valueColor: context.yucai.positive),
                  ),
                ),
              ],
            ),
          ),
          // pv-foot：sum 文案 + ✓ 借贷平衡
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            decoration: BoxDecoration(
              color: context.yucai.surfaceAlt,
              border: Border(top: BorderSide(color: context.yucai.border)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '$drName +${_fmtBody(totalDebit)}　·　$crName −${_fmtBody(totalCredit)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: context.yucai.muted, fontSize: 12.5),
                  ),
                ),
                const SizedBox(width: 8),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 16,
                      height: 16,
                      decoration: BoxDecoration(
                        color: balanced ? context.yucai.positive : context.yucai.negative,
                        shape: BoxShape.circle,
                      ),
                      alignment: Alignment.center,
                      // F27 FR-1② 豁免:平衡指示圆底为 positive/negative
                      // 状态身份彩底 —— 固定白 icon 双板可辨识。
                      child: Icon(
                        balanced ? LucideIcons.check : LucideIcons.alertTriangle,
                        size: 10,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(balanced ? '借贷平衡' : '不平衡',
                        style: TextStyle(
                            color: balanced
                                ? context.yucai.positive
                                : context.yucai.negative,
                            fontSize: 13,
                            fontWeight: FontWeight.w500)),
                  ],
                ),
              ],
            ),
          ),
          // pv-note：account-as-category 说明
          Container(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.rich(
                  TextSpan(children: [
                    TextSpan(
                        text: 'account-as-category 方案A：',
                        style: TextStyle(
                            color: context.yucai.fg,
                            fontSize: 12,
                            fontWeight: FontWeight.w600)),
                  ]),
                ),
                const SizedBox(height: 4),
                Text(
                  '支出分类「$drName」本质是 Expense 类型账户。每笔交易生成一条借贷平衡的复式分录，确保资产 = 负债 + 权益始终成立。',
                  style: TextStyle(
                      color: context.yucai.muted, fontSize: 12, height: 1.6),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _labelOf(String id) {
    final n = accountNameOf(id);
    if (n.isEmpty || n.startsWith('#')) return '(未选)';
    return n;
  }
}

/// OD .pv-row：side(借/贷 serif 17px) + acc(名 + 类型副标) + amt(mono 17px)。
class _PvRow extends StatelessWidget {
  const _PvRow({
    required this.side,
    required this.sideColor,
    required this.name,
    required this.typeLabel,
    required this.amt,
  });

  final String side;
  final Color sideColor;
  final String name;
  final String? typeLabel;
  final String amt;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      child: Row(
        children: [
          SizedBox(
            width: 34,
            child: Text(side,
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontFamily: AppTypography.displayFamily,
                    fontFamilyFallback: AppTypography.displayFallback,
                    fontSize: 17,
                    color: sideColor)),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: context.yucai.fg)),
                if (typeLabel != null) ...[
                  const SizedBox(height: 2),
                  Text(typeLabel!,
                      style: TextStyle(
                          fontSize: 11, color: context.yucai.muted)),
                ],
              ],
            ),
          ),
          const SizedBox(width: 14),
          Text(amt,
              style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                  color: sideColor,
                  letterSpacing: -0.01,
                  fontFeatures: AppTypography.tabularFigures)),
        ],
      ),
    );
  }
}

class _PvSep extends StatelessWidget {
  const _PvSep();

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 20),
      height: 1,
      color: context.yucai.border,
    );
  }
}

class _BalCol extends StatelessWidget {
  const _BalCol({
    required this.label,
    required this.value,
    required this.valueColor,
  });

  final String label;
  final String value;
  final Color valueColor;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        children: [
          Text(label,
              style: TextStyle(
                  color: context.yucai.muted,
                  fontSize: 11,
                  letterSpacing: 0.6)),
          const SizedBox(height: 3),
          Text(value,
              style: TextStyle(
                  color: valueColor,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  fontFeatures: AppTypography.tabularFigures)),
        ],
      ),
    );
  }
}

/// OD .hint-card：💡 录入提示（虚线边框灰底小字）。
class _HintCard extends StatelessWidget {
  const _HintCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: BoxDecoration(
        color: context.yucai.surface,
        border: Border.all(color: context.yucai.border), // OD dashed；Flutter 无原生虚线边框，实线近似
        borderRadius: AppRadius.lgBorder,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(LucideIcons.lightbulb,
              size: 16, color: context.yucai.accent),
          SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('录入提示',
                    style: TextStyle(
                        color: context.yucai.fg,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600)),
                SizedBox(height: 4),
                Text(
                  '金额支持小数与千分位；保存后该分录将自动过账至对应账户，并在月度报表与对账单中体现。',
                  style: TextStyle(
                      color: context.yucai.muted, fontSize: 12.5, height: 1.6),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// ⑧a 新建分类小对话框:名称输入 + 方向 tag(只读,按表单方向)。
/// 自持 [TextEditingController](route 退出动画期间仍被引用,须由本
/// StatefulWidget 的 dispose 释放,不能在 showDialog 调用方手动 dispose)。
/// 空名称点创建 → 不出栈(等有效输入);取消/回车提交 → pop(trimmed|nil)。
class _NewCategoryDialog extends StatefulWidget {
  const _NewCategoryDialog({required this.isIncome});

  final bool isIncome;

  @override
  State<_NewCategoryDialog> createState() => _NewCategoryDialogState();
}

class _NewCategoryDialogState extends State<_NewCategoryDialog> {
  final _nameCtrl = TextEditingController();

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    if (_nameCtrl.text.trim().isEmpty) return; // 名称必填:留空不出栈
    Navigator.of(context).pop(_nameCtrl.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    final isIncome = widget.isIncome;
    return AlertDialog(
      backgroundColor: context.yucai.surface,
      shape: const RoundedRectangleBorder(borderRadius: AppRadius.lgBorder),
      title: Text(
        '新建${isIncome ? '收入' : '支出'}分类',
        style: TextStyle(
            fontSize: 16, fontWeight: FontWeight.w700, color: context.yucai.fg),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            key: const ValueKey('txn_form_new_category_name'),
            controller: _nameCtrl,
            autofocus: true,
            decoration: InputDecoration(
              labelText: '分类名称',
              hintText: isIncome ? '例如：工资、理财收益' : '例如：餐饮、交通',
              border:
                  const OutlineInputBorder(borderRadius: AppRadius.smBorder),
              isDense: true,
            ),
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: context.yucai.accentSoft,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(isIncome ? '收入' : '支出',
                    style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: context.yucai.accent)),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '与当前表单方向一致 · 图标与颜色可稍后在「分类管理」中补充',
                  style: TextStyle(fontSize: 11.5, color: context.yucai.muted),
                ),
              ),
            ],
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          style: TextButton.styleFrom(foregroundColor: context.yucai.muted),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey('txn_form_new_category_submit'),
          style: FilledButton.styleFrom(
            backgroundColor: context.yucai.accent,
            foregroundColor: context.yucai.onAccent,
          ),
          onPressed: _submit,
          child: const Text('创建'),
        ),
      ],
    );
  }
}

/// AccountType → OD 副标文案（「费用账户·Expense」）。null → null。
String? _typeLabel(AccountType? type) {
  switch (type) {
    case AccountType.asset:
      return '资产账户 · Asset';
    case AccountType.expense:
      return '费用账户 · Expense';
    case AccountType.income:
      return '收入账户 · Income';
    case AccountType.liability:
      return '负债账户 · Liability';
    case AccountType.equity:
      return '权益账户 · Equity';
    case null:
      return null;
  }
}

/// 分 → 「1,234.56」（千分位 + 两位小数），用于 pv-foot sum 文案。
String _fmtBody(int cents) {
  final abs = cents.abs();
  final yuan = abs ~/ 100;
  final frac = (abs % 100).toString().padLeft(2, '0');
  final yuanStr = yuan.toString().replaceAllMapped(
      RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},');
  return '$yuanStr.$frac';
}
