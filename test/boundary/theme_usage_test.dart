import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('lib/ui 不直接引用 LedgerColors，主题才能整体替换', () {
    final files = Directory('lib/ui')
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'));
    for (final file in files) {
      if (file.path.endsWith('theme/ledger_theme.dart')) continue;
      expect(
        file.readAsStringSync().contains('LedgerColors.'),
        isFalse,
        reason: file.path,
      );
    }
  });
}
