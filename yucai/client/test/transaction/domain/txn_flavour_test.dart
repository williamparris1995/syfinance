// F81 按账户类型判断交易的类型(spec FR-3,design ADR-5):把行渲染用的那段
// 计算挪到领域层,行渲染、列表筛选、合计聚合三处都调它。四笔交易是规格
// FR-3 的场景数据:现金→餐饮 35.00、工资→现金 8,000.00、储蓄卡→理财卡
// 500.00、储蓄卡→信用卡 2,000.00(还款)。
import 'package:flutter_test/flutter_test.dart';

import 'package:yucai_client/account/domain/value_objects.dart';
import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/domain/txn_flavour.dart';
import 'package:yucai_client/transaction/domain/value_objects.dart';

AccountType? _typeOf(String accountId) => switch (accountId) {
      'cash' || 'debit' || 'wealth' => AccountType.asset,
      'food' => AccountType.expense,
      'salary' => AccountType.income,
      'credit' => AccountType.liability,
      _ => null,
    };

/// 一腿:(账户, 借方分, 贷方分)。
TxnFlavour _flavour(List<(String, int, int)> legs) => txnFlavourOfTypes(
      Transaction(
        transactionDate: DateTime(2026, 10, 24),
        entries: [
          for (final (account, debit, credit) in legs)
            TransactionEntry(
                accountId: account, debitCents: debit, creditCents: credit),
        ],
      ),
      _typeOf,
    );

void main() {
  group('按账户类型判断类型(F81 / FR-3)', () {
    test('四笔场景交易:支出、收入、转账、还款是复式', () {
      expect(_flavour([('cash', 3500, 0), ('food', 0, 3500)]),
          TxnFlavour.expense);
      expect(_flavour([('salary', 800000, 0), ('cash', 0, 800000)]),
          TxnFlavour.income);
      expect(_flavour([('debit', 50000, 0), ('wealth', 0, 50000)]),
          TxnFlavour.transfer);
      expect(_flavour([('debit', 200000, 0), ('credit', 0, 200000)]),
          TxnFlavour.compound);
    });

    test('分录的先后决定类型;都没落在收支账户上是复式', () {
      // 支出在前 → 支出(收入腿在后不改变结论)。
      expect(_flavour([('food', 10000, 0), ('salary', 0, 2000), ('cash', 0, 8000)]),
          TxnFlavour.expense);
      // 两条分录但不都是资产:一条落在收入账户上 → 收入,不算转账。
      expect(_flavour([('salary', 2000, 0), ('food', 0, 2000)]),
          TxnFlavour.income);
      // 资产与负债之间、再多一条资产腿:没有收支账户 → 复式。
      expect(_flavour([('cash', 100, 0), ('credit', 0, 60), ('cash', 0, 40)]),
          TxnFlavour.compound);
    });

    test('有一条分录的账户查不到:两条且平衡算转账,否则按其余分录判断', () {
      expect(_flavour([('cash', 100, 0), ('ghost', 0, 100)]),
          TxnFlavour.transfer);
      // 平衡就先算转账——另一条落在支出账户上也不改变结论(与行显示的现行口径一致)。
      expect(_flavour([('food', 100, 0), ('ghost', 0, 100)]),
          TxnFlavour.transfer);
      // 不平衡:按查得到的那条分录判断。
      expect(_flavour([('cash', 100, 0), ('ghost', 0, 60)]),
          TxnFlavour.compound);
      expect(_flavour([('food', 100, 0), ('ghost', 0, 60)]),
          TxnFlavour.expense);
    });
  });
}
