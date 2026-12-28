// F89 FR-6:本机库的目标编辑带版本号(乐观锁)与备注。内存库,照
// test/account/data/account_local_ds_test.dart 的建法。
//
// 表单里没有备注输入框、版本号也看不见,编辑提交若不带这两项:备注被写成空、
// 版本号校验形同虚设。本机读出的视图要带行上的版本号,表单才有东西可带。
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:yucai_client/core/error/failures.dart';
import 'package:yucai_client/core/localdb/app_database.dart' as db;
import 'package:yucai_client/goal/data/goal_local_ds.dart';
import 'package:yucai_client/holding/data/holding_local_ds.dart';

class _MockHoldingsDs extends Mock implements HoldingLocalDataSource {}

void main() {
  late db.AppDatabase database;
  late GoalLocalDataSource ds;

  setUp(() {
    database = db.AppDatabase(NativeDatabase.memory());
    ds = GoalLocalDataSource(database, _MockHoldingsDs());
  });

  tearDown(() async => database.close());

  /// 直接落一行储蓄目标(无关联账户,读视图不经持仓数据源)。
  Future<String> seedGoal({String notes = '年底', int version = 3}) async {
    const id = 'g-seed';
    final now = DateTime.utc(2026, 1, 15);
    await database.goalDao.insertGoal(db.GoalsCompanion.insert(
      id: id,
      name: '旅行基金',
      goalType: 1,
      targetAmountCents: 1000000,
      currentAmountCents: 0,
      currencyCode: 'CNY',
      notes: notes,
      isCompleted: false,
      version: version,
      createdAt: now,
      updatedAt: now,
    ));
    return id;
  }

  test('本机库读出的目标带版本号(F89 FR-6)', () async {
    final id = await seedGoal(version: 7);
    expect((await ds.getGoal(id)).version, 7);
  });

  test('编辑目标带版本号与备注:本机备注不变、版本号加一(F89 FR-6)', () async {
    final id = await seedGoal(notes: '年底', version: 3);
    final view =
        await ds.updateGoal(id: id, name: '旅行基金·改', notes: '年底', version: 3);
    expect(view.notes, '年底');
    expect(view.version, 4);
    final row = await database.goalDao.getGoalById(id);
    expect(row!.notes, '年底');
    expect(row.version, 4);
  });

  test('版本号不一致时拒绝并提示数据已过期(F89 FR-6)', () async {
    final id = await seedGoal(version: 3);
    await expectLater(
      ds.updateGoal(id: id, name: '改', version: 2),
      throwsA(isA<ServerFailure>()),
    );
    final row = await database.goalDao.getGoalById(id);
    expect(row!.name, '旅行基金');
    expect(row.version, 3);
  });

  test('备注为空的目标编辑后仍为空(F89 FR-6)', () async {
    final id = await seedGoal(notes: '', version: 1);
    final view = await ds.updateGoal(id: id, name: '改个名', notes: null, version: 1);
    expect(view.notes, isNull);
    final row = await database.goalDao.getGoalById(id);
    expect(row!.notes, '');
  });
}
