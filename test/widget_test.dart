import 'package:flutter_test/flutter_test.dart';
import 'package:survey_kang_heri/core/util.dart';

void main() {
  test('Prefix ID dari nama surveyor', () {
    expect(idPrefixFrom('Heri Darmadi'), 'HERIDARMAD');
    expect(idPrefixFrom('heri'), 'HERI');
    expect(idPrefixFrom('  '), 'SURVEY');
  });
}
