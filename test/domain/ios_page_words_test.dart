import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/parser/page_rules.dart';

void main() {
  test('I-12 iOS 词表由 page_rules 生成，不能手改漂移', () {
    final raw = jsonDecode(
      File('assets/ios/page_words.json').readAsStringSync(),
    );
    expect(raw, isA<Map>());
    final json = (raw as Map).cast<String, Object?>();

    expect(json['successWords'], pagePrompts);
    expect(json['privacyWords'], pagePrivacyWords);
    expect(
      (json['channels'] as Map).cast<String, Object?>(),
      iosChannelKeywords,
    );
    final pageKinds = (json['pageKinds'] as Map).cast<String, Object?>();
    expect(pageKinds['transferDetail'], iosTransferDetailWords);
    expect(pageKinds['detail'], pageDetailTitles);
    expect(pageKinds['history'], iosHistoryWords);
  });
}
