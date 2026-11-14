import 'package:flutter/services.dart';

import '../../domain/parser/page_rules.dart';

/// 把页面提示词推给 Kotlin 粗筛。传输层只认 Dart 这一份列表，
/// 不再有第二份会漂移的词表。
final class PageWordsChannel {
  const PageWordsChannel({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('flowledger/capture');

  /// 规则结构变化时递增，Kotlin 侧据此判断注入的是哪一版。
  static const version = 6;

  final MethodChannel _channel;

  Future<void> inject() => _channel.invokeMethod<void>('injectPageWords', {
    'version': version,
    'prompts': pagePrompts,
    'privacy': pagePrivacyWords,
    'detailTitles': pageDetailTitles,
    'historyActivity': pageHistoryActivityPattern,
    'sources': [
      for (final source in pageSources)
        {
          'package': source.packageName,
          'label': source.label,
          'activities': source.activities,
          'hints': source.activityHints,
          'blocked': source.blockedActivityHints,
          'allowAny': source.allowAnyActivity,
        },
    ],
  });
}
