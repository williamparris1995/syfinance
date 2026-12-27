import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph; // 合计折没折行
import 'package:flutter_test/flutter_test.dart';
import 'package:yucai_client/core/recurrence/recurrence_rule.dart';
import 'package:yucai_client/core/theme/app_design.dart'; // AppSpacing
import 'package:yucai_client/core/theme/app_theme.dart';
import 'package:yucai_client/core/widgets/amortization_preview.dart';
import 'package:yucai_client/debt/domain/amortization_schedule.dart';
import 'package:yucai_client/debt/domain/interest_rule.dart';
import 'package:yucai_client/debt/domain/value_objects.dart';

/// F87:新建借款 / 借出款表单右侧的预览卡,金额写到分(货币符号 + 千分位 +
/// 两位小数)。此前一律四舍五入到元(F76 的 ADR-11),微粒贷的月供 483.76
/// 显示成 484,没法在表单里核对「每期金额到分」。
void main() {
  const sectionLabel = 'LIVE PREVIEW · 还款计划预览';

  /// 微粒贷验收样本(R24 Done criteria 第 1 条):¥10,000、年利率 14.4%、起始日
  /// 2026-12-05、每月 10 日还款、24 期、等额本息。[rule] 选计息规则。金额来自
  /// 表单预览用的同一个领域函数(单位是分)。
  AmortizationPreviewData weidai(InterestRule rule) {
    final dates = [
      for (var i = 1; i <= 24; i++)
        DateTime(2027 + (i - 1) ~/ 12, (i - 1) % 12 + 1, 10),
    ];
    final rows = amortizationRows(
      method: AmortizationMethod.equalPrincipalInterest,
      dates: dates,
      principalCents: 1000000,
      annualRate: 0.144,
      rule: const RecurrenceRule(),
      interestRule: rule,
      startDate: DateTime(2026, 12, 5),
      lastPaidDate: null,
    );
    double yuan(int cents) => cents / 100.0;
    final totalInterest = rows.fold(0, (a, r) => a + r.interestCents);
    return AmortizationPreviewData(
      label: '月供',
      headlineAmount: yuan(
        rows.first.principalCents + rows.first.interestCents,
      ),
      rows: [
        for (var i = 0; i < 5; i++)
          AmortizationPreviewRow(
            index: i + 1,
            date: dates[i],
            principal: yuan(rows[i].principalCents),
            interest: yuan(rows[i].interestCents),
          ),
      ],
      n: dates.length,
      totalInterest: yuan(totalInterest),
      totalPayment: 10000 + yuan(totalInterest),
      annualRate: 14.4,
    );
  }

  /// 桌面表单右侧预览列的宽度。
  const desktopWidth = 372.0;

  /// 平板档最窄时的卡宽:640 宽的窗口里右栏按 10:16 分到的宽度。
  const tabletWidth = 217.0;

  /// 把卡单独放在 [width] 宽、可不限高度滚动的父部件里(与表单里一样取自然
  /// 高度),四周留 24。
  Future<void> pump(
    WidgetTester t,
    AmortizationPreviewData data, {
    double width = desktopWidth,
    String currencyCode = 'CNY',
    ThemeData? theme,
  }) async {
    t.view.physicalSize = Size(width + 48, 1200);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(
      MaterialApp(
        theme: theme ?? AppTheme.light(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: Align(
              alignment: Alignment.topLeft,
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: SizedBox(
                  width: width,
                  child: AmortizationPreview(
                    title: '微粒贷 · 信用贷款',
                    sectionLabel: sectionLabel,
                    currencyCode: currencyCode,
                    preview: data,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  testWidgets('微粒贷验收样本(按日计息、还款日 10):头条、标签、每行金额都到分', (t) async {
    await pump(t, weidai(InterestRule.daily));

    expect(find.text('月供'), findsOneWidget);
    expect(find.text('¥483.76'), findsNWidgets(6), reason: '头条 + 前 5 行的合计');
    expect(find.text('¥343.76'), findsOneWidget, reason: '第 01 行本金');
    expect(find.text('利息 ¥140.00'), findsOneWidget, reason: '第 01 行利息');
    expect(find.text('¥364.02'), findsOneWidget, reason: '第 02 行本金');
    expect(find.text('利息 ¥119.74'), findsOneWidget, reason: '第 02 行利息');
    expect(find.text('期数 24 期'), findsOneWidget);
    expect(find.text('总利息 ¥1,610.35'), findsOneWidget);
    expect(find.text('总还款 ¥11,610.35'), findsOneWidget);
    expect(find.text('年化 14.40%'), findsOneWidget, reason: '年化照旧两位小数');
    // 放得下:头条那一行不缩放——画出来的宽度等于排出来的宽度。
    final headline = find.descendant(
      of: find.byType(FittedBox).first,
      matching: find.byType(Row),
    );
    expect(
      t.getRect(headline).width,
      moreOrLessEquals(t.getSize(headline).width),
    );
    // 放得下:第 01 行的合计不缩、也不被拉伸(画出来的宽高都等于排出来的)。
    final total01 = find.descendant(
      of: find.byKey(const ValueKey('previewRow-01')),
      matching: find.text('¥483.76'),
    );
    final paintedTotal = t.getRect(total01).size;
    final laidOutTotal = t.getSize(total01);
    expect(paintedTotal.width, moreOrLessEquals(laidOutTotal.width));
    expect(paintedTotal.height, moreOrLessEquals(laidOutTotal.height));
  });

  testWidgets('同一笔还是「按期」:月供 482.02,首期利息 120.00', (t) async {
    await pump(t, weidai(InterestRule.period));

    expect(find.text('¥482.02'), findsNWidgets(6), reason: '头条 + 前 5 行的合计');
    expect(find.text('利息 ¥120.00'), findsOneWidget);
  });

  testWidgets('整数元与 0 元也写满两位小数', (t) async {
    await pump(
      t,
      AmortizationPreviewData(
        label: '月供',
        headlineAmount: 700,
        n: 12,
        totalInterest: 0,
        totalPayment: 8400,
        annualRate: 0,
        rows: [
          AmortizationPreviewRow(
            index: 1,
            date: DateTime(2026, 1, 15),
            principal: 700,
            interest: 0,
          ),
        ],
      ),
    );

    expect(
      find.text('¥700.00'),
      findsNWidgets(3),
      reason: '头条、第 01 行本金、第 01 行合计',
    );
    expect(find.text('利息 ¥0.00'), findsOneWidget);
    expect(find.text('总利息 ¥0.00'), findsOneWidget);
    expect(find.text('总还款 ¥8,400.00'), findsOneWidget);
  });

  testWidgets('万以上带千分位', (t) async {
    await pump(
      t,
      AmortizationPreviewData(
        label: '到期总额',
        headlineAmount: 1000000,
        n: 1,
        totalInterest: 0,
        totalPayment: 1000000,
        annualRate: 0,
        rows: [
          AmortizationPreviewRow(
            index: 1,
            date: DateTime(2026, 1, 15),
            principal: 1000000,
            interest: 0,
            isDue: true,
          ),
        ],
      ),
    );

    expect(
      find.text('¥1,000,000.00'),
      findsNWidgets(3),
      reason: '头条、第 01 行本金、第 01 行合计',
    );
  });

  testWidgets('负数:负号在货币符号前', (t) async {
    await pump(
      t,
      const AmortizationPreviewData(
        label: '月供',
        headlineAmount: -35,
        n: 1,
        totalInterest: 0,
        totalPayment: 0,
        annualRate: 0,
        rows: [],
      ),
    );

    expect(find.text('-¥35.00'), findsOneWidget);
  });

  testWidgets('头条金额在窄栏里放不下:整行等比缩小到放得下,不横向溢出', (t) async {
    await pump(
      t,
      const AmortizationPreviewData(
        label: '到期总额',
        headlineAmount: 1000000,
        n: 1,
        totalInterest: 0,
        totalPayment: 1000000,
        annualRate: 0,
        rows: [],
      ),
      width: tabletWidth,
    );

    expect(t.takeException(), isNull, reason: '头条那一行不该横向溢出');
    expect(find.text('到期总额'), findsOneWidget);
    expect(find.text('¥1,000,000.00'), findsOneWidget);
    // 画出来的宽度小于排出来的宽度 = 整行缩小了;高和宽缩得一样多(等比);
    // 整行画在栏内(卡的横向内边距是 AppSpacing.lg)。
    final headline = find.descendant(
      of: find.byType(FittedBox).first,
      matching: find.byType(Row),
    );
    final painted = t.getRect(headline);
    final laidOut = t.getSize(headline);
    expect(painted.width / laidOut.width, lessThan(1.0), reason: '放不下时整行缩小');
    expect(
      painted.height / laidOut.height,
      moreOrLessEquals(painted.width / laidOut.width, epsilon: 1e-3),
      reason: '等比:只压宽、不压高不算',
    );
    final card = t.getRect(find.byKey(const ValueKey('amortizationPreview')));
    expect(
      painted.right,
      lessThanOrEqualTo(card.right - AppSpacing.lg),
      reason: '整行画在栏内',
    );
  });

  testWidgets('本金在窄栏里放不下:等比缩小到放得下,不折行', (t) async {
    await pump(
      t,
      AmortizationPreviewData(
        label: '月供',
        headlineAmount: 10041.67,
        n: 24,
        totalInterest: 0,
        totalPayment: 0,
        annualRate: 0,
        rows: [
          AmortizationPreviewRow(
            index: 1,
            date: DateTime(2027, 1, 10),
            principal: 10000,
            interest: 41.67,
          ),
        ],
      ),
      width: tabletWidth,
    );

    expect(t.takeException(), isNull);
    expect(find.text('¥10,000.00'), findsOneWidget);
    final line = t.renderObject<RenderParagraph>(find.text('¥10,000.00'));
    final boxes = line.getBoxesForSelection(
      TextSelection(
        baseOffset: 0,
        extentOffset: line.text.toPlainText().length,
      ),
    );
    expect(boxes, hasLength(1), reason: '本金折成了两行');
  });

  testWidgets('非人民币:符号跟着币种走', (t) async {
    await pump(t, weidai(InterestRule.daily), currencyCode: 'USD');

    expect(find.text(r'$483.76'), findsNWidgets(6));
    expect(find.textContaining('¥'), findsNothing);
  });

  for (final sample in [('亮色', AppTheme.light()), ('暗色', AppTheme.dark())]) {
    final (name, theme) = sample;
    testWidgets('平板宽度(卡 $tabletWidth 宽、$name 主题):金额写全,卡上没有溢出', (t) async {
      await pump(
        t,
        weidai(InterestRule.daily),
        width: tabletWidth,
        theme: theme,
      );

      expect(t.takeException(), isNull, reason: '卡上不该有布局溢出');
      expect(find.text('¥483.76'), findsNWidgets(6));
      expect(find.text('利息 ¥140.00'), findsOneWidget);
      expect(find.text('总利息 ¥1,610.35'), findsOneWidget);
      expect(find.text('总还款 ¥11,610.35'), findsOneWidget);
      // 合计与本金不折行:金额变长后在最窄的栏里也不能断成两行(「¥483.7 / 6」)。
      List<TextBox> linesOf(Finder text) {
        final line = t.renderObject<RenderParagraph>(text);
        return line.getBoxesForSelection(
          TextSelection(
            baseOffset: 0,
            extentOffset: line.text.toPlainText().length,
          ),
        );
      }

      for (var i = 1; i <= 5; i++) {
        final row = find.byKey(ValueKey('previewRow-0$i'));
        expect(
          linesOf(find.descendant(of: row, matching: find.text('¥483.76'))),
          hasLength(1),
          reason: '第 $i 行的合计折成了两行',
        );
      }
      expect(
        linesOf(
          find.descendant(
            of: find.byKey(const ValueKey('previewRow-01')),
            matching: find.text('¥343.76'),
          ),
        ),
        hasLength(1),
        reason: '第 01 行的本金折成了两行',
      );
    });
  }
}
