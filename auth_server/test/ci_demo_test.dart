// CI demo (#59 C2): fails on purpose so the Server job's
// `dart test auth_server/test/` step goes red. Do not merge.

import 'package:test/test.dart';

void main() {
  test('CI demo: this test fails on purpose (#59 C2)', () {
    expect(1 + 1, 3);
  });
}