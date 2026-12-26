// F76 计息规则:借款与借出款两张表单共用的文案 —— 选项、两串原因句、年利率
// 输入框下方的提示。期望串按 spec FR-8 与设计稿的原型文案手写。
import 'package:flutter_test/flutter_test.dart';
import 'package:yucai_client/debt/presentation/widgets/interest_rule_field.dart';

void main() {
  test('两个选项的文案', () {
    expect(kInterestRuleOptions.map((o) => '${o.label} · ${o.desc}'), [
      '按期 · 年利率 ÷ 12 · 每期相同',
      '按日计息 · 年利率 ÷ 360 · 按实际天数',
    ]);
  });

  test('两串原因句', () {
    expect(kInterestRuleNotApplyNote, '仅每月周期支持按日计息,当前按「按期」计算');
    expect(kInterestRuleOnlineNote, '登录在线模式下暂不支持设置计息规则');
  });

  test('interestRateHint:按日计息时给日息', () {
    expect(
      interestRateHint(daily: true, rateText: '14.4', fallbackHint: 'F'),
      '日息 0.04% · 年利率 ÷ 360',
    );
    expect(
      interestRateHint(daily: true, rateText: '7.2', fallbackHint: 'F'),
      '日息 0.02% · 年利率 ÷ 360',
    );
    expect(
      interestRateHint(daily: true, rateText: '24', fallbackHint: 'F'),
      '日息 0.0667% · 年利率 ÷ 360',
    );
    expect(
      interestRateHint(daily: true, rateText: '3.6', fallbackHint: 'F'),
      '日息 0.01% · 年利率 ÷ 360',
    );
    expect(
      interestRateHint(daily: true, rateText: '0', fallbackHint: 'F'),
      '日息 0% · 年利率 ÷ 360',
    );
    expect(
      interestRateHint(daily: true, rateText: '', fallbackHint: 'F'),
      '日息 = 年利率 ÷ 360',
    );
    expect(
      interestRateHint(daily: true, rateText: 'abc', fallbackHint: 'F'),
      '日息 = 年利率 ÷ 360',
    );
    // 不是有限数的输入算不出日息,同样只写公式。
    expect(
      interestRateHint(daily: true, rateText: 'Infinity', fallbackHint: 'F'),
      '日息 = 年利率 ÷ 360',
    );
    expect(
      interestRateHint(daily: false, rateText: '14.4', fallbackHint: 'F'),
      'F',
    );
  });

  // F77:日息换算抽成公开函数(结清对话框的拆解小字复用),输出与
  // interestRateHint 里的写法逐字相同。
  test('formatDailyRatePercent', () {
    expect(formatDailyRatePercent(14.4), '0.04');
    expect(formatDailyRatePercent(3.6), '0.01');
    expect(formatDailyRatePercent(5), '0.0139');
  });
}
