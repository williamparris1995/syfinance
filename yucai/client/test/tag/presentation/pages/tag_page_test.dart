import 'package:dartz/dartz.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';

import 'package:yucai_client/core/error/failures.dart';
import 'package:yucai_client/core/session_mode/session_mode_tracker.dart';
import 'package:yucai_client/tag/domain/entities/tag_entity.dart';
import 'package:yucai_client/tag/domain/repositories/tag_repository.dart';
import 'package:yucai_client/tag/presentation/bloc/tag_bloc.dart';
import 'package:yucai_client/tag/presentation/pages/tag_page.dart';

import '../../../core/selection/selection_test_support.dart';

class _MockRepo extends Mock implements TagRepository {}

const _sample = Tag(id: 't1', name: '日常', color: '#b08d57', version: 1);

final getIt = GetIt.instance;

Widget _harness(TagRepository repo) => MaterialApp(
      home: BlocProvider<TagBloc>(create: (_) => TagBloc(repo), child: const TagPage()),
    );

void main() {
  setUp(getIt.reset);
  tearDown(getIt.reset);

  testWidgets('renders tag name when list non-empty', (t) async {
    final repo = _MockRepo();
    when(() => repo.list()).thenAnswer((_) async => const Right([_sample]));
    await t.pumpWidget(_harness(repo));
    await t.pumpAndSettle();
    expect(find.text('日常'), findsOneWidget);
    expect(find.text('标签管理'), findsOneWidget);
  });

  testWidgets('renders empty state when no tags', (t) async {
    final repo = _MockRepo();
    when(() => repo.list()).thenAnswer((_) async => const Right([]));
    await t.pumpWidget(_harness(repo));
    await t.pumpAndSettle();
    expect(find.textContaining('暂无标签'), findsOneWidget);
  });

  testWidgets('renders error state when load fails', (t) async {
    final repo = _MockRepo();
    when(() => repo.list()).thenAnswer((_) async => const Left(ServerFailure('boom')));
    await t.pumpWidget(_harness(repo));
    await t.pumpAndSettle();
    expect(find.text('重试'), findsOneWidget);
  });

  // F59 FR-7/ADR-2:自带 topbar 返回箭头退役(回退统一走全局顶栏面包屑
  // page 级);标题/新建钮保留为内容头。
  testWidgets('F59: 返回箭头退役,标题/新建标签保留为内容头', (t) async {
    final repo = _MockRepo();
    when(() => repo.list()).thenAnswer((_) async => const Right([_sample]));
    await t.pumpWidget(_harness(repo));
    await t.pumpAndSettle();
    expect(find.byTooltip('返回'), findsNothing,
        reason: 'F59 ADR-2:工具页返回箭头退役');
    expect(find.text('标签管理'), findsOneWidget);
    expect(find.text('新建标签'), findsOneWidget);
  });

  // F8 FR-3/ADR-4:标签卡 onTap → 交易列表带 tagId 初始筛选(extra 携参,
  // GoRouter harness 捕获 push 的 extra 断言)。
  testWidgets('F8 FR-3: 点标签卡 → push /transactions 携 tagId extra', (t) async {
    final repo = _MockRepo();
    when(() => repo.list()).thenAnswer((_) async => const Right([_sample]));

    Object? capturedExtra;
    final router = GoRouter(
      initialLocation: '/settings/tags',
      routes: [
        GoRoute(
          path: '/settings/tags',
          builder: (_, __) => BlocProvider<TagBloc>(
            create: (_) => TagBloc(repo),
            child: const TagPage(),
          ),
        ),
        GoRoute(
          path: '/transactions',
          builder: (_, state) {
            capturedExtra = state.extra;
            return const Scaffold(body: Text('txns'));
          },
        ),
      ],
    );
    await t.pumpWidget(MaterialApp.router(routerConfig: router));
    await t.pumpAndSettle();
    expect(find.text('日常'), findsOneWidget);

    await t.tap(find.text('日常'));
    await t.pumpAndSettle();

    // push 是指令式压栈:目标页渲染在栈顶(currentConfiguration 仍指向
    // 基座 location),断言以渲染结果为准。
    expect(find.text('txns'), findsOneWidget);
    expect(capturedExtra, isA<Map>(),
        reason: 'extra 按 /holdings/trade Map 先例携参');
    expect((capturedExtra as Map)['tagId'], 't1');
  });

  // F81 FR-2:绑定在线时标签卡也能点进交易列表 —— 交易列表一律读本机,
  // 标签筛选在三种使用模式下都生效,入口不再按使用模式隐藏。push 的 extra
  // 仍带 tagId(FR-15:该标签加全部时间)。
  testWidgets('绑定在线:标签卡 tap 照样进交易列表(F81 FR-2)', (t) async {
    final repo = _MockRepo();
    when(() => repo.list()).thenAnswer((_) async => const Right([_sample]));
    final tracker = SessionModeTracker()
      ..isGuest = false
      ..online = true; // 绑定 + 在线 → boundRemote
    getIt.registerSingleton<SessionModeTracker>(tracker);

    Object? capturedExtra;
    final router = GoRouter(
      initialLocation: '/settings/tags',
      routes: [
        GoRoute(
          path: '/settings/tags',
          builder: (_, __) => BlocProvider<TagBloc>(
            create: (_) => TagBloc(repo),
            child: const TagPage(),
          ),
        ),
        GoRoute(
          path: '/transactions',
          builder: (_, state) {
            capturedExtra = state.extra;
            return const Scaffold(body: Text('txns'));
          },
        ),
      ],
    );
    await t.pumpWidget(MaterialApp.router(routerConfig: router));
    await t.pumpAndSettle();
    expect(find.text('日常'), findsOneWidget);

    await t.tap(find.text('日常'));
    await t.pumpAndSettle();

    expect(find.text('txns'), findsOneWidget, reason: '入口不再隐藏');
    expect((capturedExtra as Map)['tagId'], 't1');
  });

  // ───────────────────── F82: 全页面文字选中与复制 ─────────────────────

  testWidgets('F82 页身能拖选并复制(FR-1)', (t) async {
    final repo = _MockRepo();
    when(() => repo.list()).thenAnswer((_) async => const Right([_sample]));
    await t.pumpWidget(_harness(repo));
    await t.pumpAndSettle();
    await expectPageBodySelectable(t, '日常');
  });

  testWidgets('F82 按需构建、内容已经全部取回:全选选到 20 个标签,复制后 20 行是标签(FR-10)',
      (t) async {
    final repo = _MockRepo();
    final tags = List.generate(
      20,
      (i) => Tag(id: 't$i', name: '标签${i + 1}', color: '#b08d57', version: 1),
    );
    when(() => repo.list()).thenAnswer((_) async => Right(tags));
    await t.pumpWidget(_harness(repo));
    await t.pumpAndSettle();
    expect(find.text('标签20'), findsNothing, reason: '默认视口里第 20 个标签在折叠线下');

    installClipboardMock(t);
    resumeLifecycle(t);
    await selectAllAndCopy(t);

    final List<String> lines = (lastCopied ?? '').split('\n');
    expect(lines, <String>[
      '标签管理\t新建标签',
      ...List.generate(20, (i) => '标签${i + 1}'),
    ]);
  });

  testWidgets('F82 拖选跨两个标签:复制出来是两行', (t) async {
    final repo = _MockRepo();
    when(() => repo.list()).thenAnswer((_) async => const Right([
          _sample,
          Tag(id: 't2', name: '旅行', color: '#4c7a9b', version: 1),
        ]));
    await t.pumpWidget(_harness(repo));
    await t.pumpAndSettle();

    installClipboardMock(t);
    resumeLifecycle(t);
    // 起点:第一张卡名字的左沿;终点:第二张卡名字的最后一个字。
    await dragSelectPoints(
      t,
      Offset(t.getRect(find.text('日常')).left + 1,
          t.getCenter(find.text('日常')).dy),
      bottomRightOf(t, find.text('旅行')),
    );
    await markClipboard();
    await pressCtrlC(t);

    expect(lastCopied, '日常\n旅行');
  });
}
