import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const forbiddenForCore = <String>[
  'package:flutter/',
  'package:drift/',
  'package:http/',
  'dart:io',
  '/infra/',
];

/// 最可能退化的两条边是 ui → infra 与 application → infra。
const forbiddenForApplication = <String>[
  'package:flutter/',
  'package:drift/',
  'package:http/',
  'dart:io',
  '/infra/',
  '/ui/',
];

List<String> scanForbiddenImports(String source, List<String> rules) {
  final hits = <String>[];
  for (final line in source.split('\n')) {
    final trimmed = line.trim();
    if (!trimmed.startsWith('import ') && !trimmed.startsWith('export ')) {
      continue;
    }
    for (final rule in rules) {
      if (trimmed.contains(rule)) hits.add(rule);
    }
  }
  return hits;
}

void scanTree(String root, List<String> rules) {
  final dir = Directory(root);
  expect(dir.existsSync(), isTrue, reason: '$root 必须存在，否则守卫形同虚设');
  final files = dir
      .listSync(recursive: true)
      .whereType<File>()
      .where((file) => file.path.endsWith('.dart'));
  for (final file in files) {
    expect(
      scanForbiddenImports(file.readAsStringSync(), rules),
      isEmpty,
      reason: file.path,
    );
  }
}

void main() {
  test('扫描器能抓到违规 import', () {
    expect(
      scanForbiddenImports(
        "import 'package:flutter/material.dart';",
        forbiddenForCore,
      ),
      ['package:flutter/'],
    );
  });

  test('只扫 import/export 行，不误伤注释与字符串', () {
    const source = '// import \'package:flutter/material.dart\';\n'
        'const path = "lib/infra/x.dart";';
    expect(scanForbiddenImports(source, forbiddenForCore), isEmpty);
  });

  test('lib/domain 与 lib/ports 不依赖外部框架与 infra', () {
    scanTree('lib/domain', forbiddenForCore);
    scanTree('lib/ports', forbiddenForCore);
  });

  test('lib/application 不直接依赖 infra 与 ui', () {
    scanTree('lib/application', forbiddenForApplication);
  });
}
