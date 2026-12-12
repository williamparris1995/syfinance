/// F6/F7 UI 链:交易页筛选器点选(ui_list_filter)。
///
/// 链路:DS 预置多笔已知交易(跨类型:支出/收入/转账;跨账户;跨月)→
/// 交易页筛选器点选:
///   ① 类型分段(全部/支出/收入/转账)→ 列表按类型变化(F81 FR-16:一一对应);
///   ② 范围钮(F81 FR-11:页面缺省是本月;切上月 → 按月隔离);账户下拉(筛某账户)
///      → 按账户过滤;重置恢复(回到本月);
///   ③ 搜索框(F7 FR-2,回车提交制)→ 只剩匹配;清除钮 → 恢复;
///   ④ 排序控件(F7 FR-3)切金额降序 → 金额序≠日期序;切回默认;
///   ⑤ 滚动加载(F81 FR-18):没有页码控件;101 笔分三批追加,页脚写总数。
/// 断言用夹具独有描述串匹配(「筛UI*」前缀,与演示数据零耦合)。
///
/// F81 起列表一律读本机,类型按账户类型判断:支出 = 借支出账户、收入 = 贷收入
/// 账户、转账 = 两端都是资产且平衡。旧的「粗分类:两笔平衡分录一律归转账」
/// 已随 FR-16 消失,筛① 按一一对应断言。
///
/// Windows 桌面注意:请单独运行本文件(多集成文件同跑会有设备启动竞争,第二个文件 loading 失败)。
/// 运行:`flutter test integration_test/ui_list_filter_test.dart -d windows --dart-define=YUCAI_DB_FILE=yucai_test.db`
/// (属 `make client-e2e-ui` 入口 B,手动按需)。
library;

import 'package:flutter/material.dart'
    show RefreshIndicator, Scrollable, ScrollPosition, ScrollableState, Text,
        TextField, TextInputAction, ValueKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:yucai_client/account/data/account_local_ds.dart';
import 'package:yucai_client/account/domain/repositories/account_repository.dart';
import 'package:yucai_client/account/domain/value_objects.dart';
import 'package:yucai_client/core/di/injection.dart';
import 'package:yucai_client/core/localdb/app_database.dart' hide TransactionEntry;
import 'package:yucai_client/transaction/data/balance_updater.dart';
import 'package:yucai_client/transaction/data/transaction_local_ds.dart';
import 'package:yucai_client/transaction/domain/entities/transaction_entity.dart';
import 'package:yucai_client/transaction/domain/repositories/transaction_repository.dart';
import 'package:yucai_client/transaction/domain/txn_range.dart';
import 'package:yucai_client/transaction/presentation/pages/transactions_page.dart'
    show TxnTypeSeg;

import 'link_support.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late String walletA; // 筛UI钱包A(支出/收入/转账均涉及)
  late String walletB; // 筛UI钱包B(仅转账借方)

  setUpAll(() async {
    // 确定性起点:删测试库 → 重建 DI → 幂等种子;跨类型/跨月夹具经 DS 铺。
    await resetTestDb();
    db = getIt<AppDatabase>();
    final txns = TransactionLocalDataSource(db, BalanceLocalUpdater(db));
    final accounts = AccountLocalDataSource(db);

    // ---- 自包含夹具(筛UI* 前缀) ----
    walletA = await fundsAccount('筛UI钱包A', 100000);
    walletB = await fundsAccount('筛UI钱包B', 50000);
    final cat = await accounts.create(const CreateAccountParams(
      name: '筛UI餐饮',
      accountType: AccountType.expense,
      category: AccountCategory.otherAsset,
      currencyCode: 'CNY',
      initialBalanceCents: 0,
      ownership: Ownership.personal,
    ));
    final incomeCat = await accounts.create(const CreateAccountParams(
      name: '筛UI进账',
      accountType: AccountType.income,
      category: AccountCategory.otherAsset,
      currencyCode: 'CNY',
      initialBalanceCents: 0,
      ownership: Ownership.personal,
    ));

    final now = DateTime.now();
    // 记一笔的复式配对照 demo_seed(支出=借分类/贷资金;收入=借资金/贷收入)。
    // 日期取月中避月界;「筛UI上月」取上月 15 日(跨月夹具)。
    await txns.recordTransaction(RecordTransactionParams(
      transactionDate: DateTime(now.year, now.month, 15),
      description: '筛UI支出',
      entries: [
        TransactionEntry(accountId: cat.id, debitCents: 8800, creditCents: 0),
        TransactionEntry(accountId: walletA, debitCents: 0, creditCents: 8800),
      ],
    ));
    await txns.recordTransaction(RecordTransactionParams(
      transactionDate: DateTime(now.year, now.month, 15),
      description: '筛UI收入',
      entries: [
        TransactionEntry(accountId: walletA, debitCents: 15000, creditCents: 0),
        TransactionEntry(accountId: incomeCat.id, debitCents: 0, creditCents: 15000),
      ],
    ));
    await txns.recordTransaction(RecordTransactionParams(
      transactionDate: DateTime(now.year, now.month, 15),
      description: '筛UI转账',
      entries: [
        TransactionEntry(accountId: walletB, debitCents: 3000, creditCents: 0),
        TransactionEntry(accountId: walletA, debitCents: 0, creditCents: 3000),
      ],
    ));
    await txns.recordTransaction(RecordTransactionParams(
      transactionDate: DateTime(now.year, now.month - 1, 15),
      description: '筛UI上月',
      entries: [
        TransactionEntry(accountId: cat.id, debitCents: 6600, creditCents: 0),
        TransactionEntry(accountId: walletA, debitCents: 0, creditCents: 6600),
      ],
    ));
    // 排序对照夹具(筛④):同月不同日,金额序与日期序刻意相反 ——
    //   甲 day 20(日期晚)金额小 2,000;乙 day 10(日期早)金额大 9,000。
    //   日期降序:甲先乙后;金额降序:乙先甲后(方向翻转)。同月不同日使两笔
    //   各占一个天分组,翻转不受 UI「按天归组」语义吞掉(列表按 MM-DD 归组,
    //   排序只决定分组首现序与组内序 —— 跨月对比会被归组重排,见筛④ oracle)。
    await txns.recordTransaction(RecordTransactionParams(
      transactionDate: DateTime(now.year, now.month, 20),
      description: '筛UI排序甲',
      entries: [
        TransactionEntry(accountId: cat.id, debitCents: 2000, creditCents: 0),
        TransactionEntry(accountId: walletA, debitCents: 0, creditCents: 2000),
      ],
    ));
    await txns.recordTransaction(RecordTransactionParams(
      transactionDate: DateTime(now.year, now.month, 10),
      description: '筛UI排序乙',
      entries: [
        TransactionEntry(accountId: cat.id, debitCents: 9000, creditCents: 0),
        TransactionEntry(accountId: walletA, debitCents: 0, creditCents: 9000),
      ],
    ));
  });

  tearDownAll(deleteTestDb);

  // 窗口放大到 1440×1100(link_support.pumpAppInTallWindow 的注释):页头的
  // 筛选控件在列表顶上,放大后点按稳定。行本身不靠窗口高度找——列表懒
  // 构建,按行的断言一律走 rowsInOrder(滚一遍收集)。
  Future<void> pumpApp(WidgetTester t) => pumpAppInTallWindow(t);

  testWidgets('筛①类型分段:一一对应(F81 FR-16;支出/收入/转账各归各)', (t) async {
    await pumpApp(t);
    await goPage(t, '交易记录');

    // 页面缺省是本月(F81 FR-11):本月五笔在列,上月那笔不在。
    expect(await rowsInOrder(t), unorderedEquals(_thisMonthRows),
        reason: '缺省本月:本月五笔在列,上月那笔不在');

    // 范围切到全部时间,上月那笔也在列。
    await pickRangePreset(t, TxnRangePreset.allTime);
    expect(await rowsInOrder(t), unorderedEquals([..._thisMonthRows, '筛UI上月']),
        reason: '全部时间:上月支出在列');

    // 支出分段:借支出账户的四笔(排序甲、支出、排序乙、上月),收入与转账不在。
    await t.tap(typeSeg('支出'));
    await settleReload(t);
    expect(await rowsInOrder(t),
        ['筛UI排序甲', '筛UI支出', '筛UI排序乙', '筛UI上月'],
        reason: '支出筛选:只有支出');

    // 收入分段:贷收入账户的那一笔。
    await t.tap(typeSeg('收入'));
    await settleReload(t);
    expect(await rowsInOrder(t), ['筛UI收入'], reason: '收入筛选:只有收入');

    // 转账分段:两端都是资产的那一笔。
    await t.tap(typeSeg('转账'));
    await settleReload(t);
    expect(await rowsInOrder(t), ['筛UI转账'], reason: '转账筛选:只有转账');

    // 全部 → 恢复。
    await t.tap(typeSeg('全部'));
    await settleReload(t);
    expect(await rowsInOrder(t), hasLength(6), reason: '全部恢复:六笔回列');
  });

  testWidgets('筛②范围钮:缺省本月 + 切上月隔离;账户下拉过滤;重置回到本月', (t) async {
    await pumpApp(t);
    await goPage(t, '交易记录');

    // 范围钮:点开面板选「上月」。
    await pickRangePreset(t, TxnRangePreset.lastMonth);
    expect(await rowsInOrder(t), ['筛UI上月'], reason: '上月筛选:只有上月那一笔');

    // 重置:范围回到本月,再独立验证账户下拉(不与范围叠加)。
    // flake 缓解:选账户后页面经 Loading→Loaded 重挂,账户下拉的选项来自
    // build 内新建的 FutureBuilder future —— 重挂后 options 有一个异步空窗,
    // DropdownButtonFormField(value≠null,items 空)会瞬时断言闪崩(ErrorWidget
    // 占位),账户 future 完成后自愈(生产缺口记报告)。给足真实时间让其愈合
    // 再做后续交互/断言。
    await t.ensureVisible(find.text('重置'));
    await t.pumpAndSettle();
    await t.tap(find.text('重置'));
    await settleReload(t);
    expect(await rowsInOrder(t), unorderedEquals(_thisMonthRows),
        reason: '重置后(本月):本月五笔回列,上月那笔不在');

    // 账户下拉:筛UI钱包B → 仅剩涉 B 的转账(其余夹具只涉 A)。
    await t.ensureVisible(find.text('全部账户'));
    await t.pumpAndSettle();
    await t.tap(find.text('全部账户'));
    await t.pumpAndSettle();
    await t.tap(find.text('筛UI钱包B').last);
    await settleReload(t);
    expect(await rowsInOrder(t), ['筛UI转账'], reason: '账户筛选:只有涉 B 的转账');

    // 重置 → 本月的五笔回列(范围回到本月,所以上月那笔不在)。
    await t.ensureVisible(find.text('重置'));
    await t.pumpAndSettle();
    await t.tap(find.text('重置'));
    await settleReload(t);
    expect(await rowsInOrder(t), unorderedEquals(_thisMonthRows),
        reason: '重置:范围是本月,本月五笔回列');
  });

  testWidgets('筛③搜索:回车提交过滤 + 清除钮恢复', (t) async {
    await pumpApp(t);
    await goPage(t, '交易记录');

    // 基线:本月的五笔夹具在列(缺省范围是本月)。
    expect(await rowsInOrder(t), hasLength(5), reason: '基线:本月五笔夹具在列');

    // 提交制(F7 FR-2):输入不触发,回车/搜索动作键才离散提交(修复逐键提交的
    // 焦点丢失缺陷)。注意顶栏另有全局搜索框(hint「搜索交易、账户…」)→
    // 用筛选条专属 hint「搜索描述…」经 ancestor 精确定位。
    final searchField = find.ancestor(
        of: find.text('搜索描述…'), matching: find.byType(TextField));
    expect(searchField, findsOneWidget, reason: 'sanity:筛选条搜索框唯一可寻');
    await t.enterText(searchField, '筛UI支出');
    await t.testTextInput.receiveAction(TextInputAction.search);
    await settleReload(t);

    expect(await rowsInOrder(t), ['筛UI支出'], reason: '搜索:只剩描述匹配的行');

    // 清除钮(suffix,提交空串)→ 本月五笔恢复。
    final clearBtn = find.byTooltip('清除搜索');
    expect(clearBtn, findsOneWidget, reason: 'sanity:有词时清除钮出现');
    await t.ensureVisible(clearBtn);
    await t.pumpAndSettle();
    await t.tap(clearBtn);
    await settleReload(t);
    expect(await rowsInOrder(t), hasLength(5), reason: '清除:本月五笔恢复');
  });

  testWidgets('筛④排序:金额降序是平铺的金额序,没有日表头(F81 FR-6)+ 切回默认',
      (t) async {
    await pumpApp(t);
    await goPage(t, '交易记录');

    // 基线(缺省范围本月,日期降序):甲(20 日)最先;同为 15 日的三笔次之
    // (同一天的先后数据层不保证,见 _expectDateDesc);乙(10 日)最后。
    // 按日期排序时有日表头。
    final firstDefault = await rowsInOrder(t);
    _expectDateDesc(firstDefault, reason: '默认日期降序');
    expect(await dayHeaders(t), isNotEmpty, reason: '日期排序:有日表头');

    // 点排序控件(显示当前态文案)弹四态菜单 → 选金额降序。
    await t.ensureVisible(find.text('日期降序'));
    await t.pumpAndSettle();
    await t.tap(find.text('日期降序'));
    await t.pumpAndSettle();
    await t.tap(find.text('金额降序').last); // .last = 弹层菜单项(按钮态是日期降序)
    await settleReload(t);

    // 金额降序(F81 FR-6):平铺的金额序,不分段 —— 收入 15,000 > 乙 9,000 >
    // 支出 8,800 > 转账 3,000 > 甲 2,000;没有日表头。
    expect(await rowsInOrder(t), _amountDescRows,
        reason: '金额降序:平铺金额序,乙(9,000)翻到甲(2,000)之前');
    expect(await dayHeaders(t), isEmpty, reason: '金额排序:没有日表头');

    // 切回默认(日期降序):日期序和日表头都回来。
    await t.ensureVisible(find.text('金额降序'));
    await t.pumpAndSettle();
    await t.tap(find.text('金额降序'));
    await t.pumpAndSettle();
    await t.tap(find.text('日期降序').last); // 按钮同名,.last 取菜单项
    await settleReload(t);
    // 同一份数据再查一遍,次序与一开始看到的逐行相同。
    expect(await rowsInOrder(t), firstDefault,
        reason: '切回默认:日期降序的次序回来');
    expect(await dayHeaders(t), isNotEmpty, reason: '切回默认:日表头回来');
  });

  testWidgets('筛⑤滚动加载(F81 FR-18):没有页码控件;101 笔分三批追加,页脚写总数',
      (t) async {
    await pumpApp(t);
    await goPage(t, '交易记录');

    // 先看「转账」段里本来有几笔(演示数据里也有按 F81 口径算转账的),
    // 铺完夹具后的总数才有确定的期望。
    await t.tap(typeSeg('转账'));
    await settleReload(t);
    final before =
        int.parse(RegExp(r'共 (\d+) 笔').firstMatch(headerSubtitle(t)!)!.group(1)!);

    // 批量铺 101 笔转账(两端都是资产、平衡),先铺后重查。日期取本月 25 日,
    // 比「筛UI转账」(15 日)晚,日期降序下都排在它前面。一页 50 条:
    // 101 笔分 50 / 50 / 1 三批。
    final txns = TransactionLocalDataSource(db, BalanceLocalUpdater(db));
    final pagerWallet = await fundsAccount('筛UI翻钱包', 1000000);
    final pagerSource = await fundsAccount('筛UI翻来源', 0);
    final now = DateTime.now();
    for (var i = 0; i < 101; i++) {
      await txns.recordTransaction(RecordTransactionParams(
        transactionDate: DateTime(now.year, now.month, 25),
        description: '筛UI翻${(i + 1).toString().padLeft(3, '0')}',
        entries: [
          TransactionEntry(
              accountId: pagerWallet, debitCents: 10000, creditCents: 0),
          TransactionEntry(
              accountId: pagerSource, debitCents: 0, creditCents: 10000),
        ],
      ));
    }
    final total = before + 101;

    // 筛选变化重置到第 1 页:切到「全部」再切回「转账」。
    await t.tap(typeSeg('全部'));
    await settleReload(t);
    await t.tap(typeSeg('转账'));
    await settleReload(t);

    // 没有页码控件:分页条已退出本页,页脚只写笔数。
    expect(find.text('第 1 页'), findsNothing, reason: '没有页码');
    expect(find.byTooltip('上一页'), findsNothing, reason: '没有上一页');
    expect(find.byTooltip('下一页'), findsNothing, reason: '没有下一页');
    expect(find.textContaining('本页'), findsNothing, reason: '没有「本页 N 条」');
    // 页头写的是符合条件的总数,不是已加载的那一页。
    expect(textContainingRich('共 $total 笔'), findsWidgets,
        reason: '页头:总数 $total;实际:${headerSubtitle(t)}');

    // 往下滚到夹具行出现,记下排在最前面的那一行。
    final batch = <String>[];
    await _scrollDown(t, into: batch, until: (s) => s.isNotEmpty);
    final firstRow = batch.first;
    expect(find.text('筛UI转账'), findsNothing,
        reason: '还在第一批里:最早的那笔夹具(15 日)排在 101 笔之后');

    // 接着逐屏往下(一步小于一屏,每行都会被建出来),一路收集夹具行,直到
    // 页脚写「已全部加载」。距底自动加载,中途的页脚文字与时序相关,不断言。
    final footer = find.text('已全部加载 · 共 $total 笔');
    final reachedEnd = await _scrollDown(t,
        into: batch, until: (_) => footer.evaluate().isNotEmpty, toTopFirst: false);
    expect(reachedEnd, isTrue, reason: '滚到底:三批都加载完');
    expect(batch, hasLength(101), reason: '101 笔逐屏都见过(追加,不是替换)');

    // 最早的那一笔夹具排在全部翻页夹具行之后。
    await _scrollDown(t,
        into: [],
        until: (_) => find.text('筛UI转账').evaluate().isNotEmpty,
        toTopFirst: false);
    final lowestBatch = find
        .byWidgetPredicate((w) =>
            w is Text && w.data != null && _batchRow.hasMatch(w.data!))
        .last;
    expect(t.getTopLeft(lowestBatch).dy,
        lessThan(t.getTopLeft(find.text('筛UI转账').first).dy),
        reason: '夹具行都在「筛UI转账」上面');

    // 回到顶部:第一批的行没有被后两批替换掉,排在最前面的仍是那一行。
    final again = <String>[];
    await _scrollDown(t, into: again, until: (s) => s.isNotEmpty);
    expect(again.first, firstRow, reason: '回到顶部:第一批的行还在');
  });
}

/// 类型分段里的某一格(汇总卡的标题也叫「收入」「支出」,要限定范围)。
Finder typeSeg(String label) =>
    find.descendant(of: find.byType(TxnTypeSeg), matching: find.text(label));

/// 真壳里的 settle:步长 300 毫秒、最多 20 秒。真壳里 pump(时长) 是真等,
/// 默认的 10 分钟超时会把一处卡死拖成十分钟。
Future<void> _settle(WidgetTester t) => t.pumpAndSettle(
    const Duration(milliseconds: 300), EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 20));

/// 等一次重载落地(Loading → Loaded;真壳里是真实异步)。
Future<void> settleReload(WidgetTester t) async {
  await t.pump(const Duration(seconds: 1));
  await _settle(t);
}

/// 范围钮(F81 FR-11):点开面板,点一枚快捷项。
Future<void> pickRangePreset(WidgetTester t, TxnRangePreset preset) async {
  await t.ensureVisible(find.byTooltip('范围'));
  await t.pumpAndSettle();
  await t.tap(find.byTooltip('范围'));
  await t.pumpAndSettle();
  await t.tap(find.byKey(ValueKey('txn-range-preset-${preset.name}')));
  await settleReload(t);
}

/// 本月的五笔夹具(不排序)。
const _thisMonthRows = {
  '筛UI支出', '筛UI收入', '筛UI转账', '筛UI排序甲', '筛UI排序乙'
};

/// 日期降序(缺省)下的五行:甲(20 日)最先,15 日的三笔在中间,乙(10 日)
/// 最后。规格 FR-1 只规定日期依次不增大;同一天之间数据层按随机 id
/// 排,先后不固定,所以中间三笔只断言「都在」,不断言次序(整功能评审
/// G1-Sp-4:原先写死一种次序,六次里错五次)。
void _expectDateDesc(List<String> rows, {required String reason}) {
  expect(rows, hasLength(5), reason: reason);
  expect(rows.first, '筛UI排序甲', reason: '$reason:20 日的甲最先');
  expect(rows.last, '筛UI排序乙', reason: '$reason:10 日的乙最后');
  expect(
    rows.skip(1).take(3).toSet(),
    {'筛UI支出', '筛UI收入', '筛UI转账'},
    reason: '$reason:15 日的三笔在中间',
  );
}

/// 金额降序(F81 FR-6 平铺):收入 15,000 > 乙 9,000 > 支出 8,800 >
/// 转账 3,000 > 甲 2,000。
const _amountDescRows = [
  '筛UI收入', '筛UI排序乙', '筛UI支出', '筛UI转账', '筛UI排序甲'
];

/// 「筛UI*」夹具行的描述本体(排除同前缀的账户名)。
const _fixtureRows = {
  '筛UI支出', '筛UI收入', '筛UI转账', '筛UI上月', '筛UI排序甲', '筛UI排序乙'
};

final _dayHeader = RegExp(r'^\d{1,2} 月 \d{1,2} 日');

final RegExp _batchRow = RegExp(r'^筛UI翻\d{3}$');

/// 页面主 ListView 的 Scrollable(RefreshIndicator 子树;裸 byType(Scrollable)
/// .first 会命中树序在前的侧栏,拖动无效)。
final _listScrollable = find
    .descendant(
      of: find.byType(RefreshIndicator),
      matching: find.byType(Scrollable),
    )
    .first;

ScrollPosition _listPosition(WidgetTester t) =>
    t.state<ScrollableState>(_listScrollable).position;

/// 等列表建出来(进页、改筛选之后是真实异步),最多 15 秒。
Future<void> _waitList(WidgetTester t) async {
  for (var i = 0; i < 15 && _listScrollable.evaluate().isEmpty; i++) {
    await t.pump(const Duration(seconds: 1));
    await _settle(t);
  }
  expect(_listScrollable, findsOneWidget, reason: 'sanity:交易列表在');
}

/// 把列表往下拖一屏(400px,小于窗口高度,每一行都会经过视口)。到头了也照
/// 拖,列表自己会停住;不按剩余距离拖——几十像素的拖动落在触摸死区里,
/// 列表不动。
Future<void> _dragListDown(WidgetTester t) async {
  await t.drag(_listScrollable, const Offset(0, -400));
  await t.pump(const Duration(milliseconds: 300));
  await _settle(t);
}

/// 回到顶:直接写滚动位置。不往上拖——拖过头顶会拉出下拉刷新。
Future<void> _scrollListToTop(WidgetTester t) async {
  await _waitList(t);
  if (_listPosition(t).pixels > 0) {
    _listPosition(t).jumpTo(0);
    await t.pump(const Duration(milliseconds: 300));
    await _settle(t);
  }
}

/// 从顶逐屏往下滚,把文字满足 [match] 的按首次出现的顺序收进 [into],直到
/// [until] 对着 [into] 成立(返回真)或到底(返回假)。列表懒构建,首屏之外
/// 的行要滚到才建得出来。
Future<bool> _scrollDown(WidgetTester t,
    {required List<String> into,
    bool Function(String)? match,
    bool Function(List<String>)? until,
    bool toTopFirst = true}) async {
  if (toTopFirst) await _scrollListToTop(t);
  await _waitList(t);
  final take = match ?? _batchRow.hasMatch;
  void collect() {
    for (final w in t.widgetList<Text>(find.byType(Text))) {
      final s = (w.data ?? '') + (w.textSpan?.toPlainText() ?? '');
      if (take(s) && !into.contains(s)) into.add(s);
    }
  }
  collect();
  // idle:在底上连续等了几轮(距底的自动加载可能正在追加下一批,等它);
  // stuck:拖了列表却没动的次数(保险,不让循环空转)。
  var idle = 0, stuck = 0, last = -1.0;
  for (var i = 0; i < 200 && idle < 4 && stuck < 2; i++) {
    if (until?.call(into) ?? false) return true;
    final pos = _listPosition(t);
    if (pos.pixels >= pos.maxScrollExtent - 1) {
      idle++;
      await t.pump(const Duration(milliseconds: 700));
      await _settle(t);
      continue;
    }
    idle = 0;
    await _dragListDown(t);
    final now = _listPosition(t).pixels;
    stuck = now == last ? stuck + 1 : 0;
    last = now;
    collect();
  }
  return until?.call(into) ?? false;
}

/// 滚一遍列表(收尾拖回顶——页头的筛选控件在列表顶上,后续点按要用)。
Future<List<String>> _collectAll(WidgetTester t, bool Function(String) match) async {
  final out = <String>[];
  await _scrollDown(t, into: out, match: match);
  await _scrollListToTop(t);
  return out;
}

/// 「筛UI*」夹具行的渲染顺序。
Future<List<String>> rowsInOrder(WidgetTester t) =>
    _collectAll(t, _fixtureRows.contains);

/// 列表里日表头的文字(「12 月 20 日 · …」);按日期排序才有(F81 FR-6)。
Future<List<String>> dayHeaders(WidgetTester t) =>
    _collectAll(t, _dayHeader.hasMatch);

/// 页头副标题(「范围 · 共 N 笔」)。
String? headerSubtitle(WidgetTester t) {
  for (final w in t.widgetList<Text>(find.byType(Text))) {
    final d = w.data;
    if (d != null && d.contains('共') && d.endsWith('笔')) return d;
  }
  return null;
}
