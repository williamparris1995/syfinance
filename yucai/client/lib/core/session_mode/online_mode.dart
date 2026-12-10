import 'package:get_it/get_it.dart';

import 'package:yucai_client/core/session_mode/session_mode_tracker.dart';

/// F77 是否「登录在线」(登录账号且在线,写操作走服务端):与
/// debt_form_page 的 `_localFieldLocked` 同一条件,多处共用。没注册
/// 会话模式判定器时(测试环境)按否处理,不抛。
bool isBoundOnline() =>
    GetIt.instance.isRegistered<SessionModeTracker>() &&
    GetIt.instance<SessionModeTracker>().resolveDataRoute() ==
        DataRoute.boundRemote;
