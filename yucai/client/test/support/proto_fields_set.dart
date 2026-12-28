// F89 FR-8:「全字段置位」往返测试的公共辅助(客户端侧,对应服务端的
// internal/shared/testutil/protofields)。只给测试用,不进业务代码。
import 'package:fixnum/fixnum.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:protobuf/protobuf.dart';

/// 断言 [message] 的每个字段(除 [exempt] 里的)都被置成了非默认值:
/// repeated / map 要非空,message 要有值,标量不等于该类型的默认值
/// (0、''、false、首枚举值;显式置成默认值也算没置位)。
///
/// [exempt]:字段的 Dart 名(`info_.byName` 的键)→ 不置位的理由。理由为空直接
/// 判失败;写了消息里没有的字段名也判失败(防拼错)。问题一次收集完再 fail。
void expectAllFieldsSet(GeneratedMessage message,
    {Map<String, String> exempt = const {}}) {
  final problems = <String>[];
  final names = <String>{};
  for (final fi in message.info_.byIndex) {
    names.add(fi.name);
    final reason = exempt[fi.name];
    if (reason != null) {
      if (reason.trim().isEmpty) problems.add('${fi.name}: 在 exempt 里却没有写理由');
      continue;
    }
    final value = message.getFieldOrNull(fi.tagNumber);
    if (value == null) {
      problems.add('${fi.name}: 没置位');
      continue;
    }
    if (value is Map) {
      if (value.isEmpty) problems.add('${fi.name}: map 是空的');
      continue;
    }
    if (value is List) {
      if (value.isEmpty) problems.add('${fi.name}: repeated 是空的');
      continue;
    }
    if (value is GeneratedMessage) continue;
    if (_isDefaultValue(fi, value)) problems.add('${fi.name}: 仍是默认值($value)');
  }
  for (final name in exempt.keys) {
    if (!names.contains(name)) problems.add('$name: 在 exempt 里但消息里没有这个字段');
  }
  if (problems.isNotEmpty) {
    fail('请求字段没有全部置位:\n- ${problems.join('\n- ')}');
  }
}

/// 标量是否等于该字段的默认值。
bool _isDefaultValue(FieldInfo fi, Object value) {
  if (value is Int64) return value == Int64.ZERO;
  final d = fi.makeDefault!();
  if (d is List) return (value as List).isEmpty;
  return value == d;
}
