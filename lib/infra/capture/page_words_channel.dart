import 'package:flutter/services.dart';

import '../../domain/parser/page_extension.dart';
import '../../domain/parser/page_recognition.dart';
import '../../domain/parser/page_rules.dart';

/// 把页面放行规则推给 Kotlin 粗筛。内置来源来自 page_rules.dart，已启用的
/// 适配文件声明的包与 Activity 也一并注入——否则新页面会在传输层就被拒，
/// 文件配置写得再准也到不了解释器。
final class PageWordsChannel {
  const PageWordsChannel({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('flowledger/capture');

  /// 规则结构变化时递增，Kotlin 侧据此判断注入的是哪一版。
  static const version = 10;

  final MethodChannel _channel;

  /// [extensions] 是全部有效页面（含被停用的）；两个停用集合按方式过滤。
  Future<void> inject({
    List<PageExtension> extensions = const [],
    Set<String> disabledTree = const {},
    Set<String> disabledOcr = const {},
  }) => _channel.invokeMethod<void>('injectPageWords', {
    'version': version,
    'prompts': _promptsOf(extensions, disabledTree, disabledOcr),
    'cancelPrompts': paymentCancelPrompts,
    'privacy': pagePrivacyWords,
    'detailTitles': pageDetailTitles,
    'historyActivity': pageHistoryActivityPattern,
    'sources': _sourcesOf(extensions, disabledTree, disabledOcr),
  });
}

bool _isDisabled(
  PageExtension extension,
  Set<String> disabledTree,
  Set<String> disabledOcr,
) {
  final disabled = pageMethodOf(extension) == PageMethod.ocr
      ? disabledOcr
      : disabledTree;
  return disabled.contains(pageKeyOf(extension));
}

/// 页面至少要命中一个提示词才会被读；只合并仍启用的页面的成功词。
List<String> _promptsOf(
  List<PageExtension> extensions,
  Set<String> disabledTree,
  Set<String> disabledOcr,
) {
  final prompts = <String>{...pagePrompts};
  for (final extension in extensions) {
    if (_isDisabled(extension, disabledTree, disabledOcr)) continue;
    prompts.addAll(extension.successWords);
  }
  return prompts.toList();
}

/// 内置来源 ∪ 适配文件声明的包与 Activity。
///
/// `explicit` 是适配文件点名的 Activity：传输层据此放行历史页正则，因为
/// 「这页算哪类结果页」已经由文件声明。黑名单与隐私词仍然不可绕过。
List<Map<String, Object?>> _sourcesOf(
  List<PageExtension> extensions,
  Set<String> disabledTree,
  Set<String> disabledOcr,
) {
  final declared = <String, Set<String>>{};
  final gatedOcr = <String, Set<String>>{};
  final labels = <String, String>{};
  final byPackage = <String, List<PageExtension>>{};
  for (final extension in extensions) {
    final packageName = extension.match.packageName;
    byPackage.putIfAbsent(packageName, () => <PageExtension>[]).add(extension);
    if (_isDisabled(extension, disabledTree, disabledOcr)) continue;
    declared
        .putIfAbsent(packageName, () => <String>{})
        .addAll(extension.match.activityContains);
    if (pageMethodOf(extension) == PageMethod.ocr) {
      // OCR 结果要过粗筛，Activity 放行不能比解析条件更窄。
      declared[packageName]!.addAll(extension.match.ocrActivityContains);
      gatedOcr
          .putIfAbsent(packageName, () => <String>{})
          .addAll(extension.match.ocrActivityContains);
    }
    labels.putIfAbsent(packageName, () => extension.name);
  }

  final registered = {
    for (final source in pageSources) source.packageName: source,
  };

  final result = <Map<String, Object?>>[];
  for (final source in pageSources) {
    final packageName = source.packageName;
    final packageExtensions = byPackage[packageName] ?? const <PageExtension>[];
    final treeOff = disabledTree.contains(packagePageKey(packageName));
    final activities = treeOff ? const <String>[] : source.activities;
    final hints = {
      if (!treeOff) ...source.activityHints,
      ...?declared[packageName],
    }.toList();
    final allowAny = !treeOff && source.allowAnyActivity;
    final explicit = declared[packageName]?.toList() ?? const <String>[];
    final ocr = _ocrHintsOf(source, packageExtensions, disabledOcr);
    final gated = gatedOcr[packageName]?.toList() ?? const <String>[];
    final blocked = {
      ...source.blockedActivityHints,
      ..._blockedActivities(
        source,
        packageExtensions,
        disabledTree,
        disabledOcr,
      ),
    }.toList();
    final hasTree = activities.isNotEmpty || hints.isNotEmpty || allowAny;
    if (!hasTree && ocr.isEmpty && gated.isEmpty) continue;
    result.add({
      'package': packageName,
      'label': source.label,
      'activities': activities,
      'hints': hints,
      'blocked': blocked,
      'allowAny': allowAny,
      'explicit': explicit,
      'ocr': ocr,
      'ocrGated': gated,
    });
  }

  for (final entry in declared.entries) {
    if (registered.containsKey(entry.key)) continue;
    final packageExtensions = byPackage[entry.key] ?? const <PageExtension>[];
    result.add({
      'package': entry.key,
      'label': labels[entry.key] ?? entry.key,
      'activities': const <String>[],
      'hints': entry.value.toList(),
      'blocked': _blockedActivities(
        null,
        packageExtensions,
        disabledTree,
        disabledOcr,
      ).toList(),
      'allowAny': entry.value.isEmpty,
      'explicit': entry.value.toList(),
      'ocr': const <String>[],
      'ocrGated': gatedOcr[entry.key]?.toList() ?? const <String>[],
    });
  }
  return result;
}

/// 内置无条件 OCR 片段：有页面规则覆盖时跟随覆盖页的启停；没有覆盖时，
/// 该包只要还有启用的 OCR 页就保留。
List<String> _ocrHintsOf(
  PageSource source,
  List<PageExtension> packageExtensions,
  Set<String> disabledOcr,
) {
  if (source.ocrActivityHints.isEmpty) return const [];
  final ocrPages = [
    for (final extension in packageExtensions)
      if (pageMethodOf(extension) == PageMethod.ocr) extension,
  ];
  if (ocrPages.isEmpty) return const [];
  final enabled = [
    for (final extension in ocrPages)
      if (!disabledOcr.contains(pageKeyOf(extension))) extension,
  ];
  return [
    for (final hint in source.ocrActivityHints)
      if (_ocrHintEnabled(hint, ocrPages, enabled, disabledOcr)) hint,
  ];
}

bool _ocrHintEnabled(
  String hint,
  List<PageExtension> allPages,
  List<PageExtension> enabledPages,
  Set<String> disabledOcr,
) {
  final needle = hint.replaceAll('.', '');
  final covering = [
    for (final extension in allPages)
      if ([
        ...extension.match.activityContains,
        ...extension.match.ocrActivityContains,
      ].any((activity) => activity.contains(needle)))
        extension,
  ];
  if (covering.isEmpty) return enabledPages.isNotEmpty;
  return covering.any(
    (extension) => !disabledOcr.contains(pageKeyOf(extension)),
  );
}

/// 停用页的独有 Activity 在传输层直接挡住；被内置来源或其它启用页覆盖的
/// Activity 留给 Dart 按页跳过，避免把仍启用的页面一起封死。
Set<String> _blockedActivities(
  PageSource? source,
  List<PageExtension> packageExtensions,
  Set<String> disabledTree,
  Set<String> disabledOcr,
) {
  final rowSource =
      source != null &&
          !disabledTree.contains(packagePageKey(source.packageName))
      ? source
      : null;
  if (rowSource != null && rowSource.allowAnyActivity) return <String>{};

  final coverage = <String>{
    if (rowSource != null) ...[
      ...rowSource.activities,
      ...rowSource.activityHints,
    ],
    for (final extension in packageExtensions)
      if (!_isDisabled(extension, disabledTree, disabledOcr)) ...[
        ...extension.match.activityContains,
        ...extension.match.ocrActivityContains,
      ],
  };

  bool covered(String activity) {
    final lower = activity.toLowerCase();
    return coverage.any((hint) {
      final candidate = hint.toLowerCase();
      return lower.contains(candidate) || candidate.contains(lower);
    });
  }

  return {
    for (final extension in packageExtensions)
      if (_isDisabled(extension, disabledTree, disabledOcr))
        for (final activity in extension.match.activityContains)
          if (!covered(activity)) activity.toLowerCase(),
  };
}
