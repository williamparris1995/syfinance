/// F75 独立还款日:借款与借出款两张表单共用的「还款日」数字输入框,以及输入框
/// 下方那句随状态变化的提示。标签与提示位由各表单自己的字段外壳提供,本文件
/// 只管输入框本身和提示文字。
library;

import 'package:flutter/material.dart';

import 'package:yucai_client/core/recurrence/next_after.dart';
import 'package:yucai_client/core/recurrence/recurrence_rule.dart';
import 'package:yucai_client/debt/domain/repayment_day.dart';

/// 登录账号且在线时,还款日不生效(保存走服务端,服务端不认识这个字段),输入框
/// 灰显并在下方写明原因。
const String kRepaymentDayOnlineNote = '登录在线模式下暂不支持设置还款日';

/// 还款日输入框(1 到 31,可以留空)。输入的事实源是 [controller];[decoration]
/// 由表单用自己的输入框装饰生成(带右侧后缀「日」)。输入不合法时在下方显示
/// 红字 [kRepaymentDayError] —— 输入一变,红字跟着出现或消失,不需要表单帮忙
/// 重建。
class RepaymentDayField extends StatefulWidget {
  const RepaymentDayField({
    super.key,
    required this.controller,
    required this.decoration,
    this.enabled = true,
    this.onChanged,
  });

  final TextEditingController controller;
  final InputDecoration decoration;

  /// false = 不可编辑(登录在线)。
  final bool enabled;
  final ValueChanged<String>? onChanged;

  @override
  State<RepaymentDayField> createState() => _RepaymentDayFieldState();
}

class _RepaymentDayFieldState extends State<RepaymentDayField> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_refresh);
  }

  @override
  void didUpdateWidget(RepaymentDayField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_refresh);
      widget.controller.addListener(_refresh);
    }
  }

  @override
  void dispose() {
    // 只摘自己的监听;控制器归表单所有,由表单释放。
    widget.controller.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final invalid = parseRepaymentDay(widget.controller.text) == null;
    final decoration = widget.decoration;
    return TextFormField(
      key: const ValueKey('repaymentDayField'),
      controller: widget.controller,
      enabled: widget.enabled,
      keyboardType: TextInputType.number,
      decoration: invalid
          ? decoration.copyWith(errorText: kRepaymentDayError)
          : decoration,
      onChanged: widget.onChanged,
    );
  }
}

/// 输入框下方的提示文字;返回空串 = 不显示(输入不合法时,红字由输入框自己承担)。
///
/// [startLabel] 是起始日在本表单里的叫法(「起始日」/「借出日」);[startDate]
/// 还没选时只说「每月 N 日」;[interval] 是每几个月一期,算首期日期用。
String repaymentDayHint({
  required String text,
  required String startLabel,
  DateTime? startDate,
  int interval = 1,
}) {
  final day = parseRepaymentDay(text);
  if (day == null) return '';
  if (day == 0) return '留空则跟$startLabel同一天';
  if (day == 31) return '短月自动落在月末';
  if (startDate == null) return '每月 $day 日';
  final start = DateTime.utc(startDate.year, startDate.month, startDate.day);
  final first =
      nextAfter(start, RecurrenceRule(interval: interval, billingDay: day));
  final y = first.year.toString().padLeft(4, '0');
  final m = first.month.toString().padLeft(2, '0');
  final d = first.day.toString().padLeft(2, '0');
  return '首期 $y-$m-$d · 每月 $day 日';
}
