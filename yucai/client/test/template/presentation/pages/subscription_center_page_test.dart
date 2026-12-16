// F82 订阅中心:页身能拖选并复制。夹具照 template_page_test.dart。
import 'package:dartz/dartz.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';

import 'package:yucai_client/account/domain/repositories/account_repository.dart';
import 'package:yucai_client/template/domain/entities/template_entity.dart';
import 'package:yucai_client/template/domain/repositories/template_repository.dart';
import 'package:yucai_client/template/presentation/bloc/template_bloc.dart';
import 'package:yucai_client/template/presentation/pages/subscription_center_page.dart';

import '../../../core/selection/selection_test_support.dart';

class _MockRepo extends Mock implements TemplateRepository {}

class _MockAccountRepo extends Mock implements AccountRepository {}

final _sample = Template(
  id: 'tpl1',
  name: '房租',
  description: '月租',
  amountCents: 300000,
  direction: TemplateDirection.expense,
  sourceAccountId: 'acc1',
  destinationAccountId: null,
  cycle: TemplateCycle.monthly,
  cycleDays: 0,
  billingDay: 5,
  nextDate: '2026-08-05',
  startDate: '2026-01-01',
  endDate: null,
  autoRecord: true,
  paused: false,
  lastTransactionId: null,
  category: '居住',
  version: 1,
  createdAt: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 1, 1),
);

Widget _harness(TemplateRepository repo) => MaterialApp(
      home: BlocProvider<TemplateBloc>(
        create: (_) => TemplateBloc(repo),
        child: const SubscriptionCenterPage(),
      ),
    );

void main() {
  // 页面在 initState 里从 getIt 取 AccountRepository(解析账户名)。
  setUp(() {
    GetIt.instance.registerSingleton<AccountRepository>(_MockAccountRepo());
  });
  tearDown(GetIt.instance.reset);

  testWidgets('F82 页身能拖选并复制(FR-1)', (t) async {
    final repo = _MockRepo();
    when(() => repo.list()).thenAnswer((_) async => Right([_sample]));
    when(() => GetIt.instance<AccountRepository>().list())
        .thenAnswer((_) async => const Right([]));
    await t.pumpWidget(_harness(repo));
    await t.pumpAndSettle();
    await expectPageBodySelectable(t, '房租');
    await selectAllAndCopy(t);
    final String line = copiedLineStartingWith('房租');
    expect(line, startsWith('房租\t月付\t'));
    expect(line, endsWith('\t每期 ¥3,000.00 · 居住 · 下次 2026-08-05'));
  });
}
