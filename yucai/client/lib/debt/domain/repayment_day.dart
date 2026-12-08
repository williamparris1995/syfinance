/// F75 独立还款日:还款日(每月固定哪一天还款)的领域规则。
///
/// 借款与借出款在「周期是月度按日期」时可以指定还款日;留空(0)= 跟起始日
/// 同一天。放在 domain 层:只依赖共享内核的规则类型与本模块的枚举,两张
/// 表单和数据层都能直接用。
library;

import 'package:yucai_client/core/recurrence/recurrence_rule.dart';
import 'package:yucai_client/debt/domain/value_objects.dart';

/// 还款日输入不合法时,显示在输入框下方的提示。
const String kRepaymentDayError = '还款日需为 1–31 的整数';

/// 这笔债务(分类 [subtype]、周期 [rule]、还款方式 [amortization])能否指定
/// 还款日。
///
/// 适用 = 周期是「月度、按日期」∧ 不是信用卡分期 ∧ 不是卡贷(同一列对卡贷
/// 是账单日)∧ 不是一次性还本付息。间隔(每 N 个月)不影响。
bool repaymentDayApplies({
  required String subtype,
  required RecurrenceRule rule,
  required AmortizationMethod amortization,
}) =>
    rule.cycle == RecurrenceCycle.monthly &&
    rule.monthlyMode == RecurrenceMonthlyMode.byDate &&
    subtype != DebtSubtypes.creditCard &&
    subtype != DebtSubtypes.cardLoan &&
    amortization != AmortizationMethod.lumpSum;

final RegExp _digitsOnly = RegExp(r'^[0-9]+$');

/// 解析还款日输入。
///
/// 返回 1 到 31 的整数;空串(含纯空白)返回 0(留空 = 跟起始日同一天);
/// 其余(0、32、带正负号、小数、全角数字、非数字)返回 null。
int? parseRepaymentDay(String text) {
  final t = text.trim();
  if (t.isEmpty) return 0;
  if (!_digitsOnly.hasMatch(t)) return null;
  final n = int.tryParse(t);
  return n == null || n < 1 || n > 31 ? null : n;
}
