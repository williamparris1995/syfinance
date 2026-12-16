// F82 接线走查清单(spec FR-1:内容页都接在页面级组件上)。读源码、不起界面,防止
// 以后新加的页面漏接、哪一页又直接用回旧的选区组件、或者哪一页的走查用例被删。
// 各页的走查用例(expectPageBodySelectable)在各自的页面测试文件里真跑。
//
// 在包的根目录(yucai/client)下跑 flutter test;路径都相对于它。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 页面源文件 → 它的测试文件。
const Map<String, String> kPages = <String, String>{
  'lib/account/presentation/pages/account_detail_page.dart':
      'test/account/presentation/pages/account_detail_page_test.dart',
  'lib/account/presentation/pages/accounts_page.dart':
      'test/account/presentation/pages/accounts_page_text_selection_test.dart',
  'lib/auth/presentation/pages/home_page.dart':
      'test/auth/presentation/pages/home_page_test.dart',
  'lib/backup/presentation/pages/backup_page.dart':
      'test/backup/presentation/pages/backup_page_test.dart',
  'lib/backup/presentation/pages/backup_settings_page.dart':
      'test/backup/presentation/pages/backup_settings_page_test.dart',
  'lib/binding/presentation/pages/conflict_panel_page.dart':
      'test/binding/presentation/pages/conflict_panel_page_test.dart',
  'lib/budget/presentation/pages/budget_detail_page.dart':
      'test/budget/presentation/pages/budget_detail_page_test.dart',
  'lib/budget/presentation/pages/budget_list_page.dart':
      'test/budget/presentation/pages/budget_list_page_test.dart',
  'lib/debt/presentation/pages/debt_detail_page.dart':
      'test/debt/presentation/pages/debt_detail_page_test.dart',
  'lib/debt/presentation/pages/debts_page.dart':
      'test/debt/presentation/pages/debts_page_test.dart',
  'lib/debt/presentation/pages/receivable_detail_page.dart':
      'test/debt/presentation/pages/receivable_detail_page_test.dart',
  'lib/debt/presentation/pages/receivables_page.dart':
      'test/debt/presentation/pages/receivables_page_test.dart',
  'lib/goal/presentation/pages/goal_detail_page.dart':
      'test/goal/presentation/pages/goal_detail_page_test.dart',
  'lib/goal/presentation/pages/goal_list_page.dart':
      'test/goal/presentation/pages/goal_list_page_test.dart',
  'lib/holding/presentation/pages/goal_link_page.dart':
      'test/holding/presentation/pages/goal_link_page_test.dart',
  'lib/holding/presentation/pages/holding_detail_page.dart':
      'test/holding/presentation/pages/holding_detail_page_test.dart',
  'lib/holding/presentation/pages/holdings_page.dart':
      'test/holding/presentation/pages/holdings_page_test.dart',
  'lib/holding/presentation/pages/performance_page.dart':
      'test/holding/presentation/pages/performance_page_test.dart',
  'lib/holding/presentation/pages/security_page.dart':
      'test/holding/presentation/pages/security_page_test.dart',
  'lib/inbox/presentation/pages/inbox_page.dart':
      'test/inbox/presentation/pages/inbox_page_test.dart',
  'lib/report/presentation/pages/financial_report_page.dart':
      'test/report/presentation/pages/financial_report_page_test.dart',
  'lib/report/presentation/pages/report_page.dart':
      'test/report/presentation/pages/report_page_test.dart',
  'lib/settings/presentation/settings_page.dart':
      'test/settings/presentation/settings_page_test.dart',
  'lib/tag/presentation/pages/tag_page.dart':
      'test/tag/presentation/pages/tag_page_test.dart',
  'lib/template/presentation/pages/subscription_center_page.dart':
      'test/template/presentation/pages/subscription_center_page_test.dart',
  'lib/template/presentation/pages/template_page.dart':
      'test/template/presentation/pages/template_page_test.dart',
  'lib/transaction/presentation/pages/category_management_page.dart':
      'test/transaction/presentation/pages/category_management_page_test.dart',
  'lib/transaction/presentation/pages/transaction_detail_page.dart':
      'test/transaction/presentation/pages/transaction_detail_page_test.dart',
  'lib/transaction/presentation/pages/transactions_page.dart':
      'test/transaction/presentation/pages/transactions_page_text_selection_test.dart',
};

/// 页面级组件自己(它里面包着旧的选区组件)和旧组件的定义:lib 里只有这两处
/// 还写着旧组件的名字。
const List<String> kOldComponentHomes = <String>[
  'core/selection/page_text_selection.dart',
  'core/widgets/current_route_selection_area.dart',
];

void main() {
  late String root;
  setUp(() {
    root = Directory.current.path;
    expect(File('$root/pubspec.yaml').existsSync(), isTrue,
        reason: '夹具前提:在包的根目录(yucai/client)下跑');
  });

  String read(String rel) => File('$root/$rel').readAsStringSync();

  /// 去掉注释之后的源码:注释里提到某个写法,不算用到它。
  String code(String rel) => read(rel).replaceAll(RegExp(r'//[^\n]*'), '');

  test('29 个内容页的源文件都有 PageTextSelection,都不再直接用 CurrentRouteSelectionArea',
      () {
    expect(kPages, hasLength(29));
    for (final MapEntry<String, String> page in kPages.entries) {
      final String source = code(page.key);
      expect(source, contains('PageTextSelection('),
          reason: '${page.key} 没接页面级组件');
      expect(source, isNot(contains('CurrentRouteSelectionArea(')),
          reason: '${page.key} 直接用了旧的选区组件');
    }
    // 清单之外:lib 里除了上面两处,没有别处直接用旧组件。新加的页面接错了,在
    // 这里现形。
    final List<String> users = <String>[];
    for (final File file
        in Directory('$root/lib').listSync(recursive: true).whereType<File>()) {
      final String rel = file.path.replaceAll('\\', '/').split('/lib/').last;
      if (!rel.endsWith('.dart')) continue;
      if (code('lib/$rel').contains('CurrentRouteSelectionArea(')) {
        users.add(rel);
      }
    }
    expect(users, unorderedEquals(kOldComponentHomes));
  });

  test('29 个内容页的测试文件都有走查用例 expectPageBodySelectable', () {
    for (final MapEntry<String, String> page in kPages.entries) {
      expect(code(page.value), contains('expectPageBodySelectable('),
          reason: '${page.value} 里没有走查用例');
    }
  });

  // TrackedListView 是 ListView 的子类,find.byType(ListView) 找不到它:这样的断言
  // 要么恒真、要么找的是别的列表。替换成 TrackedListView 的页面,测试里不再写它。
  // 三种写法都算:TrackedListView(、TrackedListView.builder(、TrackedListView.separated(。
  test('替换成 TrackedListView 的页面测试里不再有 find.byType(ListView)', () {
    final RegExp usesTracked =
        RegExp(r'TrackedListView(\.builder|\.separated)?\(');
    final List<String> tracked = <String>[
      for (final MapEntry<String, String> page in kPages.entries)
        if (usesTracked.hasMatch(code(page.key))) page.key,
    ];
    expect(tracked, isNotEmpty, reason: '夹具前提:清单里有换成 TrackedListView 的页面');
    for (final String page in tracked) {
      final String testFile = kPages[page]!;
      expect(code(testFile), isNot(contains('find.byType(ListView)')),
          reason: '$testFile 里还有 find.byType(ListView):它找不到 TrackedListView');
    }
  });
  // 裸 RichText 不会把自己登记进选区(只有 Text 会):页身上用了它,那段文字就选不中、
  // 复制不到(FR-1)。要富文本就用 Text.rich。lib 里一处都不许有。
  test('lib 里没有裸 RichText(', () {
    final List<String> bare = <String>[];
    for (final File file
        in Directory('$root/lib').listSync(recursive: true).whereType<File>()) {
      final String rel = file.path.replaceAll('\\', '/').split('/lib/').last;
      if (!rel.endsWith('.dart')) continue;
      if (code('lib/$rel').contains('RichText(')) {
        bare.add(rel);
      }
    }
    expect(bare, isEmpty,
        reason: '这几处用了裸 RichText,文字选不中:改成 Text.rich');
  });
}
