// F83 任务 1(design ADR-5)— 名称按拼音排的排序键单元测。
//
// FR-3 名称音序:汉字逐个音节转成不带声调的拼音,英文、数字、符号原样,键
// 相同按字符编码;另钉住缓存、生僻字兜底、排序收尾(FR-2)和代码比较(ADR-3)。
import 'package:flutter_test/flutter_test.dart';

import 'package:yucai_client/core/text/name_collation.dart';

void main() {
  test('中文名按音序,键是不带声调的拼音(F83 FR-3)', () {
    expect(nameSortKey('本月预算'), 'ben yue yu suan');
    expect(nameSortKey('ETF沪深300'), 'etf hu shen 300');
    final names = ['伙食费', '房租', '交通费', '学习基金', '娱乐开销', '本月预算'];
    expect([...names]..sort(compareByName), [
      '本月预算',
      '房租',
      '伙食费',
      '交通费',
      '学习基金',
      '娱乐开销',
    ]);
  });
  test('多音字按词组读(F83 FR-3)', () {
    expect(nameSortKey('重庆银行'), 'chong qing yin hang');
    expect(nameSortKey('还清房贷'), 'huan qing fang dai');
    final names = ['重庆银行', '长城卡', '成长基金', '华夏银行'];
    expect([...names]..sort(compareByName), ['长城卡', '成长基金', '重庆银行', '华夏银行']);
  });
  test('中英数混排:数字最前,英文不分大小写,和拼音混着排(F83 FR-3)', () {
    final names = ['余额宝', 'aliPAY', '微信零钱', 'ETF沪深300', '公积金', '2号卡'];
    expect([...names]..sort(compareByName), [
      '2号卡',
      'aliPAY',
      'ETF沪深300',
      '公积金',
      '微信零钱',
      '余额宝',
    ]);
    expect(
      compareByName('aliPAY', 'Alipay'),
      greaterThan(0),
      reason: '键相同按字符编码',
    );
  });
  test('ü 排在 lu 之后、luan 之前(F83 FR-3)', () {
    expect(nameSortKey('旅行基金'), 'lua xing ji jin');
    final names = ['旅行基金', '萝北卡', '鲁菜卡'];
    expect([...names]..sort(compareByName), ['鲁菜卡', '旅行基金', '萝北卡']);
  });
  test('只有 ü 才改:英文字母 v 原样;ü 在别的音节里换成 u', () {
    expect(nameSortKey('VISA卡'), 'visa ka');
    expect(nameSortKey('lv基金'), 'lv ji jin');
    expect(nameSortKey('女王卡'), 'nua wang ka');
    expect(nameSortKey('略微'), 'lue wei');
    expect(nameSortKey('虐待'), 'nue dai');
    // 同一段拉丁文字里既有 ü 又有 v:只改上面这些音节,其余原样(v 不动)。
    expect(nameSortKey('Müller visa卡'), 'müller visa ka');
  });
  test('繁体按简体读音;首尾空白不进键;空串与符号不坏事', () {
    expect(nameSortKey('儲蓄卡'), 'chu xu ka');
    expect(nameSortKey(' 招行 储蓄 '), 'zhao hang chu xu');
    expect(nameSortKey(''), '');
    expect(nameSortKey('---'), '---');
    // 名称里有 emoji(增补平面,一个字占两个码元):拼音包会把结果末尾多截一个
    // 码元,最后一个音节缺尾(「yin han」)。入参末尾补一个制表符规避。
    expect(nameSortKey('😀银行'), '😀 yin hang');
    expect(nameSortKey('😀😀银行'), '😀😀 yin hang');
  });
  test('词典里没有的字不抛,按原名称排', () {
    expect(() => nameSortKey('\u{30000}卡'), returnsNormally);
    expect(nameSortKey('\u{30000}卡'), '\u{30000}卡');
    // 带一个大写字母:回退时「整个名称转小写」这一步也钉住。
    expect(nameSortKey('A\u{30000}'), 'a\u{30000}');
  });
  test('排序键缓存:同一个名称只算一次,满 4096 条清空', () {
    expect(nameSortKey('缓存甲'), nameSortKey('缓存甲'));
    final before = nameSortKeyCacheSize;
    // 前面的用例已经往缓存里存过:里面有条目(把存的那一行删掉,它就恒为 0)。
    expect(before, greaterThan(0));
    for (var i = 0; i < 4096; i++) {
      nameSortKey('键$i');
    }
    // 刚好在 4096 条上清空一次,所以最后还是原来那么多;不清空会是 before + 4096。
    expect(nameSortKeyCacheSize, before);
  });
  test('值相同的按名称升序,名称也相同按 id(F83 FR-2)', () {
    expect(thenByName(3, '乙', '2', '甲', '1'), 3);
    expect(thenByName(-3, '甲', '1', '乙', '2'), -3);
    expect(thenByName(0, '乙', '2', '甲', '1'), greaterThan(0));
    expect(
      thenByName(0, '甲', '2', '乙', '1'),
      lessThan(0),
      reason: '先比名称,名称说了算,轮不到 id',
    );
    expect(thenByName(0, 'ab', '2', 'ab', '1'), greaterThan(0));
  });
  test('代码不分大小写:先比小写,相同再比原样(F83 design ADR-3)', () {
    expect(
      compareByCode('AAPL', 'aapl'),
      lessThan(0),
      reason: '小写相同,再比原样:A 在 a 前',
    );
    expect(compareByCode('510300', '600519'), lessThan(0));
    expect(compareByCode('600519', 'AAPL'), lessThan(0));
    expect(compareByCode('aapl', 'AAPL'), greaterThan(0));
    // 下面两条只有「先比小写」才过:按原样比的话 B < a。
    expect(compareByCode('B', 'a'), greaterThan(0));
    expect(compareByCode('a', 'B'), lessThan(0));
  });
}
