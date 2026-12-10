// F77(9/10) 结清后的显示:统计卡按实还计 + 「比原计划少付」脚注 + 期表
// 结清期次的实还金额与「结清」小标签。期望值全部手写(单位:分),不经被测
// 代码推导。微粒贷期表手抄自任务 1 的领域测试,不经期表引擎;夹具形态照
// debt_detail_page_test 的 _debt / _entry。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:yucai_client/core/theme/app_design.dart';
import 'package:yucai_client/core/widgets/debt_detail_widgets.dart';
import 'package:yucai_client/core/widgets/debt_view_semantics.dart';
import 'package:yucai_client/debt/domain/entities/debt_entity.dart';
import 'package:yucai_client/debt/domain/value_objects.dart';

/// 微粒贷期表(分):2027-01-10 起每月 10 日到 2028-12-10,共 24 行。
/// 本金合计 1000000,利息合计 161035。
const List<(int, int)> _weidaiRows = [
  (34376, 14000),
  (36402, 11974),
  (37969, 10407),
  (37324, 11052),
  (38129, 10247),
  (38260, 10116),
  (39046, 9330),
  (39219, 9157),
  (39705, 8671),
  (40461, 7915),
  (40699, 7677),
  (41435, 6941),
  (41718, 6658),
  (42235, 6141),
  (43121, 5255),
  (43293, 5083),
  (43977, 4399),
  (44375, 4001),
  (45037, 3339),
  (45484, 2892),
  (46048, 2328),
  (46676, 1700),
  (47198, 1178),
  (47813, 574),
];

DateTime _weidaiDate(int i) => DateTime.utc(2027, 1 + i, 10);

/// 结清后的期表:全部已还;第 1 期照计划还清(tx-e1,48376);第 2–24 期挂
/// 在结清交易 txn-settle 上,实还 = 本金 + 摊到的利息(结清利息 10042 全摊
/// 给第 2 期,其余期次只还本金)。
List<PaymentEntry> _settledSchedule() => [
  for (var i = 0; i < _weidaiRows.length; i++)
    PaymentEntry(
      id: 'e${i + 1}',
      paymentDate: _weidaiDate(i),
      principalCents: _weidaiRows[i].$1,
      interestCents: _weidaiRows[i].$2,
      totalCents: _weidaiRows[i].$1 + _weidaiRows[i].$2,
      paid: true,
      paidCents: i == 0 ? 48376 : _weidaiRows[i].$1 + (i == 1 ? 10042 : 0),
      transactionId: i == 0 ? 'tx-e1' : 'txn-settle',
    ),
];

/// 没做过提前结清的贷款:正常一期期还完(全部照计划,tx-eN)。
List<PaymentEntry> _fullyPaidNoSettlementSchedule() => [
  for (var i = 0; i < _weidaiRows.length; i++)
    PaymentEntry(
      id: 'e${i + 1}',
      paymentDate: _weidaiDate(i),
      principalCents: _weidaiRows[i].$1,
      interestCents: _weidaiRows[i].$2,
      totalCents: _weidaiRows[i].$1 + _weidaiRows[i].$2,
      paid: true,
      paidCents: _weidaiRows[i].$1 + _weidaiRows[i].$2,
      transactionId: 'tx-e${i + 1}',
    ),
];

/// 评审修复 第 1 轮(窄屏用例)的夹具:结清形态同 [_settledSchedule],
/// 另给第 1 期(非结清、已还)优惠 500、第 2 期(挂结清交易)优惠 700 ——
/// 钉住「只对结清期次压掉优惠/毛额副行,金额不被优惠减」。
List<PaymentEntry> _settledScheduleWithDiscounts() => [
  for (var i = 0; i < _weidaiRows.length; i++)
    PaymentEntry(
      id: 'e${i + 1}',
      paymentDate: _weidaiDate(i),
      principalCents: _weidaiRows[i].$1,
      interestCents: _weidaiRows[i].$2,
      totalCents: _weidaiRows[i].$1 + _weidaiRows[i].$2,
      paid: true,
      paidCents: i == 0 ? 48376 : _weidaiRows[i].$1 + (i == 1 ? 10042 : 0),
      discountCents: i == 0 ? 500 : (i == 1 ? 700 : 0),
      transactionId: i == 0 ? 'tx-e1' : 'txn-settle',
    ),
];

Debt _weidaiDebt({String? settlementTxn}) => Debt(
  id: 'd-wd',
  accountId: 'a1',
  counterparty: '微粒贷',
  interestRate: 0.144,
  amortization: AmortizationMethod.equalPrincipalInterest,
  startDate: DateTime(2026, 12, 5),
  dueDate: DateTime(2028, 12, 10),
  totalPrincipalCents: 1000000,
  remainingPrincipalCents: 0,
  version: 1,
  subtype: '',
  settlementTransactionId: settlementTxn,
  createdAt: DateTime(2026, 12, 5),
  updatedAt: DateTime(2027, 2, 5),
);

/// 挂一个裸 MaterialApp 取 [BuildContext],在里面构建五张统计卡。
Future<List<DebtStatCardData>> _pumpStats(
  WidgetTester t,
  DebtDetail detail,
) async {
  late List<DebtStatCardData> stats;
  await t.pumpWidget(
    MaterialApp(
      builder: (context, _) {
        stats = buildDebtDetailStats(
          context,
          detail,
          'CNY',
          DebtViewSemantics.debt,
        );
        return const SizedBox.shrink();
      },
    ),
  );
  return stats;
}

void main() {
  testWidgets(
    '结清后的五张统计卡:已还合计 10,240.42,累计还息 240.42,脚注「年化 14.40% · 比原计划少付 1,369.93」',
    (t) async {
      final stats = await _pumpStats(
        t,
        DebtDetail(
          debt: _weidaiDebt(settlementTxn: 'txn-settle'),
          schedule: _settledSchedule(),
        ),
      );
      // 已还本金照旧(计划本金合计 1,000,000);已还利息按实还:
      //   第 1 期 14000(照计划)+ 第 2 期 10042(46444−36402)+ 其余 0
      //   = 24042 → 已还合计 1,024,042。
      expect(stats[0].value, '¥10,000.00');
      expect(stats[1].value, '¥10,240.42');
      expect(stats[1].sub, '本金 ¥10,000.00 + 利息 ¥240.42');
      expect(stats[2].value, '¥0.00');
      // 累计还息 = 实还利息 24042;少付 = 161035 − 24042 = 136993。
      expect(stats[3].value, '¥240.42');
      expect(stats[3].sub, '年化 14.40%');
      expect(stats[3].subHighlight, '比原计划少付 1,369.93');
      // 其余三张卡没有脚注。
      expect(stats[0].subHighlight, isNull);
      expect(stats[1].subHighlight, isNull);
      expect(stats[2].subHighlight, isNull);
      expect(stats[4].subHighlight, isNull);
      expect(stats[4].sub, '无逾期');
    },
  );

  // NFR-2 回归守卫:期次全部还清、没做过提前结清的贷款(正常一期期还完),
  // 五张卡与结清功能引入前逐位相同 —— paidInterest 换了取法但数字不变,
  // 少付利息是 0,按任务 1 的约定 savedInterestCents 返回空 → 没有脚注。
  testWidgets('没做过提前结清的贷款:五张卡与现在逐位相同(没有 subHighlight)', (t) async {
    final stats = await _pumpStats(
      t,
      DebtDetail(
        debt: _weidaiDebt(),
        schedule: _fullyPaidNoSettlementSchedule(),
      ),
    );
    expect(stats[0].label, '借款本金');
    expect(stats[0].value, '¥10,000.00');
    expect(stats[0].sub, '2026-12-05 放款');
    expect(stats[1].label, '已还合计');
    expect(stats[1].value, '¥11,610.35');
    expect(stats[1].sub, '本金 ¥10,000.00 + 利息 ¥1,610.35');
    expect(stats[2].label, '待还合计');
    expect(stats[2].value, '¥0.00');
    expect(stats[2].sub, '本金 ¥0.00 + 利息 ¥0.00');
    expect(stats[3].label, '累计还息');
    expect(stats[3].value, '¥1,610.35');
    expect(stats[3].sub, '年化 14.40%');
    expect(stats[4].label, '逾期应付');
    expect(stats[4].value, '¥0.00');
    expect(stats[4].sub, '无逾期');
    for (final s in stats) {
      expect(s.subHighlight, isNull, reason: '${s.label} 不应有少付利息脚注');
    }
  });

  // 期表行(design L12、ADR-8):挂在结清交易上的期次显示实还并带「结清」
  // 小标签 —— 本金照计划,利息 = 实还 − 本金,合计 = 实还;其余行照旧。
  // 桌面尺寸下断言表格行(构造参数照两个详情页里传的)。
  testWidgets('期表行:结清期次显示实还并带「结清」小标签;其余行照旧', (t) async {
    final debt = _weidaiDebt(settlementTxn: 'txn-settle');
    // 24 行的表在真实页面里住 ListView(详情页根滚动容器);桌面尺寸下断言
    // 表格行,挂 SingleChildScrollView 镜像同一布局契约。
    t.view.physicalSize = const Size(1400, 900);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: DebtDetailSchedule(
              sem: DebtViewSemantics.debt,
              schedule: _settledSchedule(),
              debt: debt,
              preferred: 'CNY',
              isMobile: false,
              collectionAccountId: debt.collectionAccountId,
              onConfirmInline: (_) {},
              onOpenDialog: (_) {},
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    // 结清期次(第 2–24 期,共 23 行)各带一枚「结清」小标签;第 1 期不带。
    expect(find.text('结清'), findsNWidgets(23));
    // 第 2 期(挂结清交易):利息 = 46444 − 36402 = 100.42,合计 = 464.44。
    expect(find.text('¥100.42'), findsOneWidget);
    expect(find.text('¥464.44'), findsOneWidget);
    // 第 3–24 期(挂结清交易,只还本金):利息都是 ¥0.00(22 行);第 3 期
    // 合计 = 实还 = 本金 37969 → 本金格与合计格同为 ¥379.69(两处)。
    expect(find.text('¥0.00'), findsNWidgets(22), reason: '第 3–24 期实还利息为 0');
    expect(
      find.text('¥379.69'),
      findsNWidgets(2),
      reason: '只还本金的结清期次,合计格与本金格同值',
    );
    // 第 1 期(照计划还清,不挂结清交易):照旧显示计划口径
    // 利息 ¥140.00、合计 ¥483.76。
    expect(find.text('¥140.00'), findsOneWidget);
    expect(find.text('¥483.76'), findsOneWidget);
    // 结清期次行底色 = accent 6% 派生(第 2 期行 = 表头后第 2 行)。
    final theme = Theme.of(t.element(find.byType(Scaffold)));
    final accent = (theme.extension<YucaiTheme>() ?? YucaiTheme.light()).accent;
    final table = t.widget<Table>(find.byType(Table));
    final row2 = table.children[2];
    expect(
      (row2.decoration as BoxDecoration?)?.color,
      accent.withValues(alpha: 0.06),
      reason: '结清期次表格行底色 accent 6%',
    );
  });

  // F77(9/10) 脚注渲染(Produces 契约):subHighlight 非空时,统计卡 sub
  // 渲染成一行「sub · subHighlight」(Text.rich);后半句加粗、accentDeep。
  testWidgets('统计卡脚注渲染:累计还息一行「年化 14.40% · 比原计划少付 1,369.93」', (t) async {
    final detail = DebtDetail(
      debt: _weidaiDebt(settlementTxn: 'txn-settle'),
      schedule: _settledSchedule(),
    );
    late List<DebtStatCardData> stats;
    await t.pumpWidget(
      MaterialApp(
        builder: (context, _) {
          stats = buildDebtDetailStats(
            context,
            detail,
            'CNY',
            DebtViewSemantics.debt,
          );
          return Scaffold(body: DebtDetailStatsRow(stats: stats));
        },
      ),
    );
    // Text.rich 的整行文字(findRichText 覆盖富文本)。
    expect(
      find.textContaining('年化 14.40% · 比原计划少付 1,369.93', findRichText: true),
      findsOneWidget,
    );
    // 其余卡照旧渲染普通 sub(本金卡「2026-12-05 放款」)。
    expect(find.text('2026-12-05 放款'), findsOneWidget);
  });

  // 评审修复 第 1 轮(Important MISSING):窄屏卡片(_scheduleCard)的结清行
  // 此前无测试 —— 桌面表格那条只走 _scheduleRow。两页的 isMobile =
  // MediaQuery 宽 ≤ 720(页面算好传参),这里用 mobile 视口 + isMobile: true
  // 走同一条渲染路径。夹具自带优惠(第 1 期非结清 500、第 2 期结清 700),
  // 断言与桌面那条同构,且「优惠/毛额」副行只对非结清期次显示。
  testWidgets('窄屏卡片:结清期次显示实还、带「结清」标签、accent 6% 底;优惠/毛额副行只对非结清期次', (t) async {
    final debt = _weidaiDebt(settlementTxn: 'txn-settle');
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: DebtDetailSchedule(
              sem: DebtViewSemantics.debt,
              schedule: _settledScheduleWithDiscounts(),
              debt: debt,
              preferred: 'CNY',
              isMobile: true,
              collectionAccountId: debt.collectionAccountId,
              onConfirmInline: (_) {},
              onOpenDialog: (_) {},
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    // 结清期次(第 2–24 期)各带一枚「结清」小标签;第 1 期不带。
    expect(find.text('结清'), findsNWidgets(23));
    // 第 2 期(挂结清交易,优惠 700):利息/合计按实还,不被优惠减。
    expect(find.text('¥100.42'), findsOneWidget);
    expect(find.text('¥464.44'), findsOneWidget);
    // 「优惠 …」「毛额 …」副行只出现在非结清的带优惠期次(第 1 期);
    // 结清期次(第 2 期)即使有优惠也不显示副行。
    expect(
      find.textContaining('优惠 '),
      findsOneWidget,
      reason: '只有第 1 期(非结清)显示优惠副行',
    );
    expect(
      find.textContaining('毛额 '),
      findsOneWidget,
      reason: '只有第 1 期(非结清)显示毛额副行',
    );
    // 第 1 期(非结清、已还、优惠 500)照旧:利息 = 14000 − 500,带副行。
    expect(find.text('¥135.00'), findsOneWidget);
    expect(find.text('优惠 ¥5.00'), findsOneWidget);
    // 第 2 期卡片:底色 accent 6%(取法照桌面那条);状态徽标在,小标签在
    // 它右边(卡片 Container = 日期文字最近的 Container 祖先 —— 卡内其余
    // Container 都在徽标/标签里,不是日期文字的祖先)。
    final theme = Theme.of(t.element(find.byType(Scaffold)));
    final accent = (theme.extension<YucaiTheme>() ?? YucaiTheme.light()).accent;
    final card2 = find
        .ancestor(
          of: find.text('第 2 期 · 2027-02-10'),
          matching: find.byType(Container),
        )
        .first;
    expect(
      (t.widget<Container>(card2).decoration as BoxDecoration).color,
      accent.withValues(alpha: 0.06),
      reason: '结清期次卡片底色 accent 6%',
    );
    final badge2 = find.descendant(of: card2, matching: find.text('已还'));
    final tag2 = find.descendant(of: card2, matching: find.text('结清'));
    expect(badge2, findsOneWidget);
    expect(tag2, findsOneWidget);
    expect(
      t.getTopLeft(tag2).dx,
      greaterThan(t.getTopRight(badge2).dx),
      reason: '小标签在状态徽标右边(间距 6)',
    );
  });
}
