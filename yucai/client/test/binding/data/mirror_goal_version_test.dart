// F89 FR-6:镜像把目标的版本号原样落库(此前写死 1)。
//
// 上行按本机行的版本号区分 CREATE(version == 1)/ UPDATE,服务端又按上行载荷
// 里的版本号裁决冲突(不高于服务端版本就判冲突)。镜像来的目标写死 1,离线编辑
// 一次才到 2,一推就被判成版本冲突;写真实版本号才对得上。
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:yucai_client/binding/data/mirror_mappers.dart';
import 'package:yucai_client/core/localdb/app_database.dart' as db;
import 'package:yucai_client/goal/domain/entities/goal_entity.dart';

void main() {
  late db.AppDatabase database;

  setUp(() => database = db.AppDatabase(NativeDatabase.memory()));

  tearDown(() async => database.close());

  test('镜像带真实版本号(F89 FR-6)', () async {
    await database.goalDao.insertGoal(mirrorGoalToRow(const GoalView(
      id: 'g1',
      name: '买房',
      type: GoalType.savings,
      targetAmountCents: 1000000,
      version: 5,
    )));
    final row = await database.goalDao.getGoalById('g1');
    expect(row!.version, 5);
  });

  test('来源没带版本号(0 = 未知)时仍写 1(F89 FR-6)', () async {
    await database.goalDao.insertGoal(mirrorGoalToRow(const GoalView(
      id: 'g2',
      name: '买车',
      type: GoalType.savings,
      targetAmountCents: 2000000,
    )));
    final row = await database.goalDao.getGoalById('g2');
    expect(row!.version, 1);
  });
}
