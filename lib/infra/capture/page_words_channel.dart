import 'package:flutter/services.dart';

import '../../domain/parser/page_extension.dart';
import '../../domain/parser/page_rules.dart';

/// 把页面放行规则推给 Kotlin 粗筛。内置来源来自 page_rules.dart，已启用的
/// 适配文件声明的包与 Activity 也一并注入——否则新页面会在传输层就被拒，
/// 文件配置写得再准也到不了解释器。
final class PageWordsChannel {
  const PageWordsChannel({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('flowledger/capture');

  /// 规则结构变化时递增，Kotlin 侧据此判断注入的是哪一版。
  static const version = 9;

  final MethodChannel _channel;

  Future<void> inject({List<PageExtension> extensions = const []}) =>
      _channel.invokeMethod<void>('injectPageWords', {
        'version': version,
        'prompts': _promptsOf(extensions),
        'privacy': pagePrivacyWords,
        'detailTitles': pageDetailTitles,
        'historyActivity': pageHistoryActivityPattern,
        'sources': _sourcesOf(extensions),
      });
}

/// 页面至少要命中一个提示词才会被读；适配文件里的成功词同样是提示词。
List<String> _promptsOf(List<PageExtension> extensions) {
  final prompts = <String>{...pagePrompts};
  for (final extension in extensions) {
    prompts.addAll(extension.successWords);
  }
  return prompts.toList();
}

/// 内置来源 ∪ 适配文件声明的包与 Activity。
///
/// `explicit` 是适配文件点名的 Activity：传输层据此放行历史页正则，因为
/// 「这页算哪类结果页」已经由文件声明。黑名单与隐私词仍然不可绕过。
List<Map<String, Object?>> _sourcesOf(List<PageExtension> extensions) {
  final declared = <String, Set<String>>{};
  final gatedOcr = <String, Set<String>>{};
  final labels = <String, String>{};
  for (final extension in extensions) {
    final packageName = extension.match.packageName;
    declared
        .putIfAbsent(packageName, () => <String>{})
        .addAll(extension.match.activityContains);
    if (extension.match.ocrActivityContains.isNotEmpty) {
      // 声明 OCR 的 Activity 同时也是这个文件的页面声明：OCR 结果要过粗筛，
      // 粗筛的 Activity 放行不能比解析条件更窄。
      declared
          .putIfAbsent(packageName, () => <String>{})
          .addAll(extension.match.ocrActivityContains);
      gatedOcr
          .putIfAbsent(packageName, () => <String>{})
          .addAll(extension.match.ocrActivityContains);
    }
    labels[packageName] = extension.name;
  }

  final registered = {
    for (final source in pageSources) source.packageName: source,
  };

  return [
    for (final source in pageSources)
      {
        'package': source.packageName,
        'label': source.label,
        'activities': source.activities,
        'hints': {
          ...source.activityHints,
          ...?declared[source.packageName],
        }.toList(),
        'blocked': source.blockedActivityHints,
        'allowAny': source.allowAnyActivity,
        'explicit': declared[source.packageName]?.toList() ?? const [],
        'ocr': source.ocrActivityHints,
        'ocrGated': gatedOcr[source.packageName]?.toList() ?? const [],
      },
    for (final entry in declared.entries)
      if (!registered.containsKey(entry.key))
        {
          'package': entry.key,
          'label': labels[entry.key] ?? entry.key,
          'activities': const <String>[],
          'hints': entry.value.toList(),
          'blocked': const <String>[],
          'allowAny': entry.value.isEmpty,
          'explicit': entry.value.toList(),
          'ocr': const <String>[],
          'ocrGated': gatedOcr[entry.key]?.toList() ?? const [],
        },
  ];
}
