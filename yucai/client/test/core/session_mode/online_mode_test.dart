// F77 任务 5:isBoundOnline 的直接测试(控制器裁定补)—— 登录账号且在线
// (写操作走服务端)才为真;没注册会话模式判定器(测试环境)按否处理,
// 不抛。照 accounts_page_f49_visibility_test 的 GetIt 注册/reset 写法,
// 结束必须清干净注册,不影响别的测试。
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:yucai_client/core/session_mode/online_mode.dart';
import 'package:yucai_client/core/session_mode/session_mode_tracker.dart';

void main() {
  tearDown(() => GetIt.instance.reset());

  test('没注册会话模式判定器(测试环境)→ 否', () {
    expect(isBoundOnline(), isFalse);
  });

  test('注册了且路由是登录在线(boundRemote)→ 是', () {
    GetIt.instance.registerLazySingleton<SessionModeTracker>(
        () => SessionModeTracker()..isGuest = false);
    expect(isBoundOnline(), isTrue);
  });

  test('注册了但游客(guestLocal)→ 否', () {
    GetIt.instance
        .registerLazySingleton<SessionModeTracker>(SessionModeTracker.new);
    expect(isBoundOnline(), isFalse);
  });

  test('注册了但登录离线(boundOfflineLocal)→ 否', () {
    GetIt.instance.registerLazySingleton<SessionModeTracker>(
        () => SessionModeTracker()
          ..isGuest = false
          ..online = false);
    expect(isBoundOnline(), isFalse);
  });
}
