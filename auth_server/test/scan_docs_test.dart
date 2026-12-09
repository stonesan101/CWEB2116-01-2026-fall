// Story #55 AC10 and SR5: what the docs and Git must say about saved scans.
import 'dart:io';

import 'package:test/test.dart';

void main() {
  test('AC10 docs/database.md explains seeding, UPLOAD_DIR and saved scans', () {
    final text = File('docs/database.md').readAsStringSync();
    final start = text.indexOf('## Saving scans (Story #55)');
    expect(start, isNot(-1));
    final rest = text.substring(start + 3);
    final end = rest.indexOf('\n## ');
    final section = end == -1 ? rest : rest.substring(0, end);
    for (final word in [
      'seed_cards.dart',
      'UPLOAD_DIR',
      'scanId',
      'model_versions',
      'predictions',
      'Not recognised',
      'nothing is saved', // the AC7 choice
      'app_admin',
    ]) {
      expect(section, contains(word));
    }
  });

  test('the example .env has UPLOAD_DIR', () {
    expect(
        File('database/for-the-server/.env example file').readAsStringSync(),
        contains('UPLOAD_DIR='));
  });

  test('SR5 no uploads or card images are tracked by Git', () async {
    final result = await Process.run('git', ['ls-files']);
    expect(result.exitCode, 0);
    final tracked = (result.stdout as String).split('\n').where((path) =>
        path.contains('uploads/') ||
        (path.startsWith('database/') &&
            RegExp(r'\.(jpe?g|png|webp)$').hasMatch(path)));
    expect(tracked, isEmpty);
  });
}
