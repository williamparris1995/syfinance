import 'package:design_kit/design_kit.dart'
    show AnchoredPanel, AnchoredPanelScope;
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:yucai_client/core/theme/app_design.dart';
import 'package:yucai_client/transaction/domain/txn_range.dart';

/// 范围钮(F81 FR-11、FR-16;design ADR-8、ADR-13):钮面写着当前范围,
/// 点开是三段选择面板(快捷范围 / 选择月份 / 自定义起止)。面板里的选择
/// 一经上报就收起。
///
/// 桌面的筛选行用这个钮;手机的筛选抽屉直接放面板里的 [TxnRangeSections]。
/// 面板用键盘走得完(整功能评审 E-Sp-2、G2-St-1):回车打开后焦点进面板,
/// Tab 在面板里循环,Esc 收起并把焦点还给范围钮;聚焦的控件描边是强调色。
class TxnRangeButton extends StatelessWidget {
  const TxnRangeButton({
    super.key,
    required this.value,
    required this.onChanged,
    this.now = DateTime.now,
  });

  /// 当前范围。
  final TxnRange value;

  /// 用户在面板里选定了一个范围。
  final ValueChanged<TxnRange> onChanged;

  /// 「现在」。年份的初始值、日期框的初值按它算;测试里固定。
  final DateTime Function() now;

  /// 面板的宽度。翻转判断与面板本体用的是同一个数。
  static const panelWidth = 300.0;

  /// 面板高度的估计值,只给锚定浮层判断下方放不放得下(实测 367:日期框
  /// 加了「开始」「结束」小标之后高了约 19)。估大了会不必要地向上弹,
  /// 估小了会触发面板限高、内容滚动,所以贴着实测值。
  static const estimatedPanelHeight = 368.0;

  @override
  Widget build(BuildContext context) {
    final t = context.yucai;
    return AnchoredPanel(
      offset: const Offset(0, 6),
      panelWidth: panelWidth,
      estimatedHeight: estimatedPanelHeight,
      // F81(整功能评审 E-Sp-2、G2-St-1):键盘走得完——打开后焦点进面板,
      // Tab 不出去,Esc 收起(见类注释)。
      focusOnOpen: true,
      panelBuilder: (context, close) => SizedBox(
        width: panelWidth,
        child: TxnRangeSections(
          value: value,
          now: now,
          onChanged: (range) {
            close();
            onChanged(range);
          },
        ),
      ),
      builder: (context, toggle) => Tooltip(
        message: '范围',
        child: _FocusInk(
          onTap: toggle,
          borderRadius: AppRadius.smBorder,
          decoration: BoxDecoration(
            color: t.surface,
            borderRadius: AppRadius.smBorder,
            border: Border.all(color: t.border),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: LayoutBuilder(builder: (context, constraints) {
            // 三种宽度约束:定宽(外层给定了宽度)拉满、箭头靠右;有上界但
            // 可以更窄(筛选行里)随文字伸缩、放不下时省略;没有上界紧挨着
            // 文字。
            final bounded = constraints.hasBoundedWidth;
            final tight = bounded && constraints.minWidth >= constraints.maxWidth;
            final label = Text(
              value.label(now()),
              style: TextStyle(fontSize: 14, color: t.fg),
              overflow: TextOverflow.ellipsis,
            );
            return Row(
              mainAxisSize: tight ? MainAxisSize.max : MainAxisSize.min,
              children: [
                if (tight)
                  Expanded(child: label)
                else if (bounded)
                  Flexible(child: label)
                else
                  label,
                const SizedBox(width: 6),
                Icon(LucideIcons.chevronDown, size: 16, color: t.muted),
              ],
            );
          }),
        ),
      ),
    );
  }
}

/// 钮面、胶囊、月份格、日期框共用的一层(F81 整功能评审 G2-St-1):底色与
/// 描边画在 [Ink] 上,InkWell 的悬停、按压、焦点高亮才盖得住(原先是不
/// 透明的 Container 压在高亮上面);聚焦时描边换成强调色,键盘走到哪看
/// 得出。点击与 [InkWell] 一致:鼠标、触摸、回车与空格键。
class _FocusInk extends StatefulWidget {
  const _FocusInk({
    super.key,
    required this.onTap,
    required this.decoration,
    required this.borderRadius,
    required this.child,
    this.padding,
    this.height,
  });

  final VoidCallback onTap;

  /// 没聚焦时的装饰;聚焦时只换描边的颜色。
  final BoxDecoration decoration;

  final BorderRadius borderRadius;

  final EdgeInsetsGeometry? padding;

  final double? height;

  final Widget child;

  @override
  State<_FocusInk> createState() => _FocusInkState();
}

class _FocusInkState extends State<_FocusInk> {
  final _states = WidgetStatesController();

  @override
  void dispose() {
    _states.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: widget.onTap,
      borderRadius: widget.borderRadius,
      statesController: _states,
      child: ListenableBuilder(
        listenable: _states,
        builder: (context, _) => Ink(
          height: widget.height,
          padding: widget.padding,
          decoration: _states.value.contains(WidgetState.focused)
              ? widget.decoration.copyWith(
                  border: Border.all(color: context.yucai.accent))
              : widget.decoration,
          child: widget.child,
        ),
      ),
    );
  }
}

String _two(int n) => n.toString().padLeft(2, '0');

/// 日期框里的写法:`YYYY-MM-DD`。
String _ymd(DateTime d) => '${d.year}-${_two(d.month)}-${_two(d.day)}';

/// 快捷项胶囊的圆角:两端全圆。
const _pillRadius = BorderRadius.all(Radius.circular(999));

/// 范围钮面板里的三段:快捷范围、选择月份、自定义起止。
///
/// 年份停在当前范围那一年(当前范围不是某年某月时停在「现在」那一年);
/// 自定义的起止初值取当前范围换算出的起止,全部时间时取本月。
class TxnRangeSections extends StatefulWidget {
  const TxnRangeSections({
    super.key,
    required this.value,
    required this.onChanged,
    this.now = DateTime.now,
    this.padding = const EdgeInsets.all(14),
    this.monthColumns = 6,
    this.applyOnPick = false,
  });

  /// 当前范围;决定哪一枚胶囊、哪个月份格是选中态。
  final TxnRange value;

  /// 点快捷项、点月份格、点「应用」都会带上选定的范围调它;传 [applyOnPick]
  /// 时选日期也会。
  final ValueChanged<TxnRange> onChanged;

  final DateTime Function() now;

  /// 整段内容的外边距。范围钮的面板用缺省值;手机筛选抽屉自己排间距,
  /// 传零。
  final EdgeInsets padding;

  /// 月份格的列数(十二个月按行排,排满一行换行)。范围钮的面板照原型
  /// v26 的桌面稿是 6 列 × 2 行;手机的筛选抽屉照原型的手机稿传 4,
  /// 排成 4 列 × 3 行,格子更宽、好点(F81 收尾裁定⑤)。
  final int monthColumns;

  /// 自定义起止选好就上报、不画「应用」钮。手机筛选抽屉传 true:原型手机稿的
  /// 这一段没有「应用」钮,抽屉里每选一个日期,范围就换成两个框里的这段起止,
  /// 底部的「应用筛选」统一应用(F81 收尾裁定⑨)。范围钮的面板不传:面板里点
  /// 任何一项面板就关,要等两个日期都选齐,所以留着「应用」钮。
  final bool applyOnPick;

  @override
  State<TxnRangeSections> createState() => _TxnRangeSectionsState();
}

class _TxnRangeSectionsState extends State<TxnRangeSections> {
  /// 月份格里高亮的那个月:范围是「某年某月」就是它;「本月」「上月」这两个
  /// 快捷项正好是一个自然月,也对上(照原型 v26;F81 收尾裁定⑥——原先只有
  /// 点过月份格才描边,选着「本月」时十二个格子都是白板)。其余范围没有。
  ({int year, int month})? get _highlightedMonth {
    final asMonth = widget.value.asMonth;
    if (asMonth != null) return asMonth;
    final preset = widget.value.asPreset;
    if (preset != TxnRangePreset.thisMonth &&
        preset != TxnRangePreset.lastMonth) {
      return null;
    }
    final from = widget.value.resolve(widget.now()).from!;
    return (year: from.year, month: from.month);
  }

  /// 月份那一段停在的年份:高亮那个月所在的年;没有高亮的月份时停在「现在」
  /// 那一年。
  late int _year = _highlightedMonth?.year ?? widget.now().year;

  /// 自定义那一段的起止草稿。
  late ({DateTime? from, DateTime? to}) _draft = _draftOf(widget.value);

  ({DateTime? from, DateTime? to}) _draftOf(TxnRange value) {
    final bounds = value.resolve(widget.now());
    if (bounds.from != null && bounds.to != null) return bounds;
    return const TxnRange.preset(TxnRangePreset.thisMonth).resolve(widget.now());
  }

  @override
  void didUpdateWidget(TxnRangeSections oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != oldWidget.value) {
      // 范围换成有高亮月份的取值(某年某月、「本月」、「上月」)时年份跟过去;
      // 换成别的取值时停在用户正在看的那一年。
      _year = _highlightedMonth?.year ?? _year;
      _draft = _draftOf(widget.value);
    }
  }

  Future<void> _pickDate({required bool isStart}) async {
    final current = isStart ? _draft.from : _draft.to;
    // 不用 showDatePicker:面板开着时,它弹出的对话框会排在面板与面板的
    // 全屏屏障之下,点不到。这里自己建日期选择器的路由,交给
    // AnchoredPanelScope——在面板里时面板先退场、对话框关掉再回来;不在
    // 面板里(手机筛选抽屉)时就是弹到根导航的一次普通 push。
    final navigator = Navigator.of(context, rootNavigator: true);
    final picked = await AnchoredPanelScope.push(
      context,
      DialogRoute<DateTime>(
        context: context,
        themes: InheritedTheme.capture(from: context, to: navigator.context),
        builder: (_) => DatePickerDialog(
          initialDate: current ?? widget.now(),
          firstDate: DateTime(2000),
          lastDate: DateTime(2100),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    final next = isStart
        ? (from: picked, to: _draft.to)
        : (from: _draft.from, to: picked);
    setState(() => _draft = next);
    // 抽屉里没有「应用」钮(applyOnPick):选好就上报。两个框始终都有日期(初值
    // 取当前范围的起止),所以每选一次上报的都是一段完整的起止。
    if (widget.applyOnPick && next.from != null && next.to != null) {
      widget.onChanged(TxnRange.custom(next.from!, next.to!));
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = widget.now();
    return Padding(
      padding: widget.padding,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionTitle('快捷范围'),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final p in TxnRangePreset.values) _presetPill(p, now),
            ],
          ),
          const SizedBox(height: 14),
          _sectionTitle('选择月份'),
          const SizedBox(height: 2),
          _yearRow(),
          GridView.count(
            crossAxisCount: widget.monthColumns,
            shrinkWrap: true,
            mainAxisExtent: 34,
            mainAxisSpacing: 6,
            crossAxisSpacing: 6,
            physics: const NeverScrollableScrollPhysics(),
            children: [for (var m = 1; m <= 12; m++) _monthCell(m)],
          ),
          const SizedBox(height: 14),
          _sectionTitle('自定义起止'),
          const SizedBox(height: 8),
          _customRow(),
        ],
      ),
    );
  }

  Widget _sectionTitle(String title) {
    final t = context.yucai;
    return Text(
      title,
      style: TextStyle(
          fontSize: 12, color: t.muted, fontWeight: FontWeight.w600),
    );
  }

  /// 胶囊照原型:描边、次要底色、灰字;当前项强调色淡底、强调色描边、强调色
  /// 文字(accentDeep 在深浅两套主题下都压得住淡底)。
  Widget _presetPill(TxnRangePreset p, DateTime now) {
    final t = context.yucai;
    final range = TxnRange.preset(p);
    final selected = range == widget.value;
    return _FocusInk(
      key: ValueKey('txn-range-preset-${p.name}'),
      borderRadius: _pillRadius,
      onTap: () => widget.onChanged(range),
      decoration: BoxDecoration(
        color: selected ? t.accentSoft : t.surfaceAlt,
        border: Border.all(color: selected ? t.accent : t.border),
        borderRadius: _pillRadius,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
      child: Text(
        range.label(now),
        style: TextStyle(
          fontSize: 13,
          color: selected ? t.accentDeep : t.muted,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _yearRow() {
    final t = context.yucai;
    return Row(children: [
      _iconButton(
        key: 'txn-range-prev-year',
        icon: LucideIcons.chevronLeft,
        tip: '上一年',
        onTap: () => setState(() => _year -= 1),
      ),
      Expanded(
        child: Text(
          '$_year',
          textAlign: TextAlign.center,
          style: TextStyle(
              fontSize: 14, color: t.fg, fontWeight: FontWeight.w600),
        ),
      ),
      _iconButton(
        key: 'txn-range-next-year',
        icon: LucideIcons.chevronRight,
        tip: '下一年',
        onTap: () => setState(() => _year += 1),
      ),
    ]);
  }

  Widget _iconButton({
    required String key,
    required IconData icon,
    required String tip,
    required VoidCallback onTap,
  }) {
    final t = context.yucai;
    return IconButton(
      key: ValueKey(key),
      tooltip: tip,
      icon: Icon(icon, size: 16),
      color: t.muted,
      visualDensity: VisualDensity.compact,
      onPressed: onTap,
    );
  }

  /// 月份格,样式照原型 v26(F81 收尾裁定⑥):没选中是次级底色、无描边、
  /// 次要文字色;高亮的那个月是强调色淡底、强调色描边、强调色文字——与快捷项
  /// 胶囊同一套。聚焦时 [_FocusInk] 自己补上强调色描边。
  Widget _monthCell(int month) {
    final t = context.yucai;
    final selected = _highlightedMonth == (year: _year, month: month);
    return _FocusInk(
      key: ValueKey('txn-range-month-$month'),
      borderRadius: BorderRadius.circular(8),
      onTap: () => widget.onChanged(TxnRange.month(_year, month)),
      decoration: BoxDecoration(
        color: selected ? t.accentSoft : t.surfaceAlt,
        borderRadius: BorderRadius.circular(8),
        border: selected ? Border.all(color: t.accent, width: 1.5) : null,
      ),
      child: Center(
        child: Text(
          '$month 月',
          style: TextStyle(
            fontSize: 12,
            color: selected ? t.accentDeep : t.muted,
            fontWeight: selected ? FontWeight.w600 : null,
          ),
        ),
      ),
    );
  }

  Widget _customRow() {
    final canApply = _draft.from != null && _draft.to != null;
    return Row(
      // 「应用」与值框底边对齐(照原型:小标在上,值框与按钮一排)。
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: _dateField(
            key: 'txn-range-start',
            label: '开始',
            date: _draft.from,
            onTap: () => _pickDate(isStart: true),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _dateField(
            key: 'txn-range-end',
            label: '结束',
            date: _draft.to,
            onTap: () => _pickDate(isStart: false),
          ),
        ),
        // 抽屉里不画这枚钮(applyOnPick):选好就上报,底部的「应用筛选」统一应用。
        if (!widget.applyOnPick) ...[
          const SizedBox(width: 8),
          // 两个日期都有才能点;起止选反时 TxnRange.custom 自己对调。
          // 主按钮照原型:与日期框同高,不吃主题给主按钮的大内边距;密度写死,
          // 桌面与手机上一样高。字号从主题的 labelLarge 起(带着正文的字体族;
          // FilledButton 主题里的 textStyle 不带字体族)。
          FilledButton(
            key: const ValueKey('txn-range-apply'),
            onPressed: canApply
                ? () => widget.onChanged(TxnRange.custom(_draft.from!, _draft.to!))
                : null,
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              minimumSize: const Size(0, 34),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              visualDensity: VisualDensity.standard,
              textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
                  fontSize: 13, fontWeight: FontWeight.w600),
            ),
            child: const Text('应用'),
          ),
        ],
      ],
    );
  }

  /// 一个日期框连同它上面的小标(照原型:小标在上、值框在下)。
  Widget _dateField({
    required String key,
    required String label,
    required DateTime? date,
    required VoidCallback onTap,
  }) {
    final t = context.yucai;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // F81(整功能评审 G2-Sp-1):小标一直在。原先「开始」「结束」只在
        // 日期为空时当提示,可草稿的初值永远有日期,这两个字在界面上
        // 一次也不出现,两个框分不出哪个是起点哪个是终点。
        Text(
          label,
          style: TextStyle(
              fontSize: 11, color: t.muted, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 4),
        _dateBox(key: key, date: date, label: label, onTap: onTap),
      ],
    );
  }

  Widget _dateBox({
    required String key,
    required DateTime? date,
    required String label,
    required VoidCallback onTap,
  }) {
    final t = context.yucai;
    // 读屏念得出这是哪一头:标签与日期挂在框自己身上。
    return Semantics(
      key: ValueKey(key),
      label: label,
      value: date == null ? null : _ymd(date),
      button: true,
      enabled: true,
      onTap: onTap,
      excludeSemantics: true,
      child: _FocusInk(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: t.border),
        ),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(
            date == null ? label : _ymd(date),
            style:
                TextStyle(fontSize: 12, color: date == null ? t.muted : t.fg),
          ),
        ),
      ),
    );
  }
}
