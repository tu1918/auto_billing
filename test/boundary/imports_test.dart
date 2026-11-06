import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const forbidden = <String>[
  'package:flutter/',
  'package:drift/',
  'package:http/',
  'dart:io',
  '/infra/',
];

List<String> scanForbiddenImports(String source, List<String> rules) =>
    rules.where(source.contains).toList();

void main() {
  test('扫描器能抓到违规 import', () {
    expect(
      scanForbiddenImports("import 'package:flutter/material.dart';", forbidden),
      ['package:flutter/'],
    );
  });

  test('lib/domain 与 lib/ports 不含禁用 import', () {
    for (final root in ['lib/domain', 'lib/ports']) {
      final dir = Directory(root);
      expect(dir.existsSync(), isTrue, reason: '$root 必须存在，否则守卫形同虚设');
      final files = dir
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'));
      for (final file in files) {
        expect(
          scanForbiddenImports(file.readAsStringSync(), forbidden),
          isEmpty,
          reason: file.path,
        );
      }
    }
  });
}
