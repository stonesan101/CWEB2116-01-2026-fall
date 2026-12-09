// CI demo (#59 C2): fails on purpose so the Flutter job's
// `flutter test` step goes red. Do not merge.
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('CI demo: this test fails on purpose (#59 C2)', () {
    expect(1 + 1, 3);
  });
}