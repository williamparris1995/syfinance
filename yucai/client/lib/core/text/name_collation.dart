// F83 FR-3、design ADR-5:名称按拼音音序排的排序工具。账户、持仓、证券、预算、
// 目标五张表排序时共用;拼音字典在第一次调用时才加载。
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:pinyin/pinyin.dart';

/// 名称里不会有的分隔符:拼音包用它隔开各个音节,名称里的空格不受影响。
const _sep = '\u0001';

/// 带声调的输出里 ü 的五种写法(ü、ǖ、ǘ、ǚ、ǜ)。
const _umlauts = 'üǖǘǚǜ';

/// 名称到键的表:页面重建时不重算;存之前已有 4096 条就先清空(design ADR-5)。
final _cache = <String, String>{};

/// 名称的排序键:汉字逐个音节转成不带声调的拼音,英文、数字、符号原样;整个键不分大小写。
String nameSortKey(String name) {
  final cached = _cache[name];
  if (cached != null) return cached;
  final key = _collate(name);
  if (_cache.length >= 4096) _cache.clear();
  _cache[name] = key;
  return key;
}

/// 缓存里的条数,给测试看。
@visibleForTesting
int get nameSortKeyCacheSize => _cache.length;

/// 按名称升序比:键不同比键,键相同(同音字)按字符编码。
int compareByName(String a, String b) {
  final byKey = nameSortKey(a).compareTo(nameSortKey(b));
  return byKey != 0 ? byKey : a.compareTo(b);
}

/// 排序比较的收尾:[primary] 非 0 原样返回;否则按名称升序,名称也相同按 id 的字符编码。
int thenByName(
  int primary,
  String nameA,
  String idA,
  String nameB,
  String idB,
) {
  if (primary != 0) return primary;
  final byName = compareByName(nameA, nameB);
  return byName != 0 ? byName : idA.compareTo(idB);
}

/// 不分大小写比代码:先比都转成小写的,相同再比原样。
int compareByCode(String a, String b) {
  final byLower = a.toLowerCase().compareTo(b.toLowerCase());
  return byLower != 0 ? byLower : a.compareTo(b);
}

/// 算键:不带声调的音节用空格连起来;词典里没有的字,整个名称转小写当键。
///
/// F83 评审修复:入参末尾补一个制表符。拼音包 3.3.0 在结果以分隔符结尾时,拿
/// 「码点数」去截字符串的「码元」下标 —— 名称里有增补平面的字符(emoji)时每个
/// 多截一个码元,最后一个音节缺尾(「yin han」)。末尾是制表符,结果就不以分隔符
/// 结尾,包里那段截断不执行;制表符自己那一格 trim 之后是空的,被下面的
/// `s.isEmpty` 丢掉,不进键。
String _collate(String name) {
  final List<String> plain; // 不带声调:ü 写成 v
  final List<String> marked; // 带声调:ü 写成 ü、ǚ 这些,英文字母原样
  final padded = '$name\t';
  try {
    plain = PinyinHelper.getPinyin(padded, separator: _sep).split(_sep);
    marked = PinyinHelper.getPinyin(
      padded,
      separator: _sep,
      format: PinyinFormat.WITH_TONE_MARK,
    ).split(_sep);
  } on PinyinException {
    return name.toLowerCase(); // 词典里没有的字:按原名称排
  }
  final out = <String>[];
  for (var i = 0; i < plain.length; i++) {
    final s = plain[i].trim().toLowerCase();
    if (s.isEmpty) continue; // 词组转换会留下空的音节
    // 两份输出的音节一一对应(同一段切分逻辑),带声调的按下标取。
    // 只有带声调的输出里写着 ü 的音节才动 v——英文字母 v(VISA)原样;
    // lv、nv 写成 lua、nua,让旅、女这类音排在 lu 之后、luan 之前(空格小于字母)。
    // F83 评审修复:带 ü 的音节就这几个,逐个写出来;拉丁文字里的 ü(Müller)
    // 所在的那一格原样放行,不再把同一格里的 v 也换成 u。
    if (!_umlauts.runes.any(marked[i].runes.contains)) {
      out.add(s);
    } else {
      out.add(switch (s) {
        'lv' => 'lua',
        'nv' => 'nua',
        'lve' => 'lue',
        'nve' => 'nue',
        'cvan' => 'cuan',
        'lvn' => 'lun',
        _ => s,
      });
    }
  }
  return out.join(' ');
}
