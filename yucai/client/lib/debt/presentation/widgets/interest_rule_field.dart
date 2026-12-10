/// F76 按日计息规则:借款与借出款两张表单共用的文案 —— 计息规则的两个选项、
/// 选择不可用时的两串原因句,以及「年利率」输入框下方的小字提示。选择卡本身
/// (布局、灰显、点选)由各表单用自己的单选卡搭,本文件只管文字与图标。
library;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:yucai_client/debt/domain/interest_rule.dart';

/// 计息规则的一个可选项:规则、图标、名称、一句说明。
class InterestRuleOption {
  const InterestRuleOption({
    required this.rule,
    required this.icon,
    required this.label,
    required this.desc,
  });

  final InterestRule rule;
  final IconData icon;
  final String label;
  final String desc;
}

/// 两个选项,顺序固定:按期在前。
const List<InterestRuleOption> kInterestRuleOptions = [
  InterestRuleOption(
    rule: InterestRule.period,
    icon: LucideIcons.calendar,
    label: '按期',
    desc: '年利率 ÷ 12 · 每期相同',
  ),
  InterestRuleOption(
    rule: InterestRule.daily,
    icon: LucideIcons.sun,
    label: '按日计息',
    desc: '年利率 ÷ 360 · 按实际天数',
  ),
];

/// 周期不是「每月按日期」时按日计息不适用:两张卡灰显,按「按期」计算。
const String kInterestRuleNotApplyNote = '仅每月周期支持按日计息,当前按「按期」计算';

/// 登录账号且在线时保存走服务端,服务端不认识计息规则:两张卡灰显并写明原因。
const String kInterestRuleOnlineNote = '登录在线模式下暂不支持设置计息规则';

/// 日息写法(F77 抽出,表单提示与结清对话框的拆解小字共用):年利率的百分数
/// ÷ 360,至多 4 位小数、去掉末尾的 0(14.4 → '0.04',3.6 → '0.01',5 → '0.0139')。
String formatDailyRatePercent(double annualRatePercent) {
  return (annualRatePercent / 360)
      .toStringAsFixed(4)
      .replaceFirst(RegExp(r'0+$'), '')
      .replaceFirst(RegExp(r'\.$'), '');
}

/// 「年利率」输入框下方的小字提示。[daily] 为真(当前按日计息生效)→
/// 「日息 X% · 年利率 ÷ 360」,X = 年利率的百分数 ÷ 360,至多 4 位小数、去掉末尾
/// 的 0;[rateText] 空着、不是数字或不是有限数时只写「日息 = 年利率 ÷ 360」。
/// 否则原样返回 [fallbackHint]。
String interestRateHint({
  required bool daily,
  required String rateText,
  required String fallbackHint,
}) {
  if (!daily) return fallbackHint;
  final rate = double.tryParse(rateText.trim());
  if (rate == null || !rate.isFinite) return '日息 = 年利率 ÷ 360';
  final dailyRate = formatDailyRatePercent(rate);
  return '日息 $dailyRate% · 年利率 ÷ 360';
}
