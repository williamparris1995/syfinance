// F89 FR-8:expectAllFieldsSet 的自测。样本用债务更新请求(全是标量、枚举、
// optional)与预算更新请求(repeated + 嵌套 message)。
import 'package:fixnum/fixnum.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:yucai_client/proto/budget/v1/budget.pb.dart' as budgetpb;
import 'package:yucai_client/proto/common/v1/recurrence.pbenum.dart' as pbcommon;
import 'package:yucai_client/proto/debt/v1/debt.pb.dart' as pb;

import 'proto_fields_set.dart';

/// 债务更新请求,19 个字段全部置成非默认值(枚举别取首个值:monthly_mode
/// 的首个值是 BY_DATE,取了会被判成默认值)。
pb.UpdateDebtRequest fullDebtRequest() => pb.UpdateDebtRequest(
      id: 'd-1',
      counterparty: '银行',
      interestRate: 0.05,
      version: Int64(3),
      subtype: 'credit_loan',
      collectionAccountId: 'acc-1',
      contact: '张三',
      contractRef: 'HT-1',
      guarantorName: '李四',
      guarantorContact: '13800000000',
      amortizationMethod: pb.AmortizationMethod.AMORTIZATION_EQUAL_PRINCIPAL,
      dueDate: '2027-01-15',
      termPeriods: 12,
      cycle: pbcommon.RecurrenceCycle.RECURRENCE_CYCLE_MONTHLY,
      interval: 1,
      weekdayMask: 3,
      monthlyMode:
          pbcommon.RecurrenceMonthlyMode.MONTHLY_MODE_BY_NTH_WEEKDAY,
      nth: 2,
      interestWaivedCents: Int64(500),
    );

/// 预算更新请求:4 个字段,repeated 里放一条嵌套 message。
budgetpb.UpdateBudgetRequest fullBudgetRequest() => budgetpb.UpdateBudgetRequest(
      id: 'b-1',
      name: '七月预算',
      currencyCode: 'CNY',
      items: [
        budgetpb.BudgetItemInput(
          accountId: 'acc-1',
          plannedAmountCents: Int64(300),
          notes: '双十一',
        ),
      ],
    );

void main() {
  test('全部字段置位时通过', () {
    expectAllFieldsSet(fullDebtRequest());
    expectAllFieldsSet(fullBudgetRequest());
  });

  test('有字段没置位时失败并点名该字段', () {
    // 债务请求只给 id:其余 18 个字段都该被点名。
    expect(
      () => expectAllFieldsSet(pb.UpdateDebtRequest(id: 'd-1')),
      throwsA(isA<TestFailure>()
          .having((e) => e.message, 'message', contains('counterparty'))
          .having((e) => e.message, 'message', contains('interestWaivedCents'))
          .having((e) => e.message, 'message', isNot(contains('- id:')))),
    );
    // 显式置成默认值(0、空串、首枚举)也算没置位。
    expect(
      () => expectAllFieldsSet(pb.UpdateDebtRequest(
        id: 'd-1',
        interestWaivedCents: Int64.ZERO,
      )),
      throwsA(isA<TestFailure>().having(
          (e) => e.message, 'message', contains('interestWaivedCents'))),
    );
  });

  test('repeated 是空的、嵌套 message 没填都判失败', () {
    expect(
      () => expectAllFieldsSet(budgetpb.UpdateBudgetRequest(
        id: 'b-1',
        name: '七月预算',
        currencyCode: 'CNY',
      )),
      throwsA(isA<TestFailure>()
          .having((e) => e.message, 'message', contains('items'))),
    );
    // 显式传空列表:列表有值(非 null)但是空的,同样判失败。
    expect(
      () => expectAllFieldsSet(budgetpb.UpdateBudgetRequest(
        id: 'b-1',
        name: '七月预算',
        currencyCode: 'CNY',
        items: const [],
      )),
      throwsA(isA<TestFailure>()
          .having((e) => e.message, 'message', contains('items'))),
    );
  });

  test('exempt 里的字段跳过;理由为空判失败', () {
    // 只有 contact 没置位:豁免它就通过。
    final req = fullDebtRequest()..clearContact();
    expectAllFieldsSet(req, exempt: {'contact': '有意不发'});
    expect(
      () => expectAllFieldsSet(req, exempt: {'contact': '  '}),
      throwsA(isA<TestFailure>().having(
          (e) => e.message, 'message', contains('contact'))),
    );
    // exempt 里写了消息里没有的字段名(拼错)也判失败。
    expect(
      () => expectAllFieldsSet(fullDebtRequest(), exempt: {'contactt': '拼错'}),
      throwsA(isA<TestFailure>().having(
          (e) => e.message, 'message', contains('contactt'))),
    );
  });
}
