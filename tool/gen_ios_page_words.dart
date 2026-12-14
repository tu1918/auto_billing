import 'dart:convert';
import 'dart:io';

import 'package:flowledger/domain/parser/page_rules.dart';

/// 生成 iOS 适配层用的词表，避免 Swift 再维护第二份隐私词/页面提示词。
///
/// 用法：dart run tool/gen_ios_page_words.dart
void main() {
  final payload = <String, Object?>{
    'version': 1,
    'privacyWords': pagePrivacyWords,
    'channels': iosChannelKeywords,
    'pageKinds': <String, Object?>{
      'transferDetail': iosTransferDetailWords,
      'detail': pageDetailTitles,
    },
  };
  final file = File(
    '${Directory.current.path}${Platform.pathSeparator}assets'
    '${Platform.pathSeparator}ios${Platform.pathSeparator}page_words.json',
  );
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(
    '${const JsonEncoder.withIndent('  ').convert(payload)}\n',
  );
  stdout.writeln('已写入 ${file.path}');
}
