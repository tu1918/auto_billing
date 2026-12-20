import '../model/page_text.dart';
import 'page_extension.dart';

enum PageIdentityEvidence { activity, ocr, activityAndOcr }

sealed class PageIdentityResolution {
  const PageIdentityResolution();
}

final class PageIdentityUnknown extends PageIdentityResolution {
  const PageIdentityUnknown();
}

final class PageIdentityIncomplete extends PageIdentityResolution {
  const PageIdentityIncomplete(this.message);

  final String message;
}

final class PageIdentityIdentified extends PageIdentityResolution {
  const PageIdentityIdentified(
    this.extension, {
    required this.evidence,
    this.patterns = const [],
  });

  final PageExtension extension;
  final PageIdentityEvidence evidence;
  final List<PageIdentityPattern> patterns;
}

final class PageIdentityAmbiguous extends PageIdentityResolution {
  const PageIdentityAmbiguous(this.candidates);

  final List<PageExtension> candidates;

  List<String> get pageIds => [for (final item in candidates) item.id];
}

final _identityWhitespace = RegExp(r'[\s\u00A0\u3000]+');
const _identityTextMaxLength = 8000;
const _identityRegexBudget = Duration(milliseconds: 50);

/// 把页面文字变成身份正则使用的稳定文本：行内空白清掉、保留行边界。
String pageIdentityText(List<String> lines) => [
  for (final line in lines)
    if (line.trim().isNotEmpty) line.replaceAll(_identityWhitespace, ''),
].join('\n');

/// 先收集页面身份证据，再决定这是哪个页面。同一个页面类型命中多条表征
/// 仍然只有一个候选；不同页面类型都有证据时返回冲突，不按 priority 猜。
PageIdentityResolution resolvePageIdentity(
  PaymentPageText page,
  List<PageExtension> extensions,
) {
  if (extensions.isEmpty) return const PageIdentityUnknown();

  final activityCandidates = [
    for (final extension in extensions)
      if (extension.identity.isNotEmpty &&
          _matchesActivityScope(extension, page))
        extension,
  ];
  final patternHits = _patternHits(page, extensions);
  if (patternHits == null) {
    return const PageIdentityIncomplete('页面文字超过身份识别上限，无法确认页面类型');
  }
  if (patternHits.budgetExceeded) {
    return const PageIdentityIncomplete('页面身份匹配超过时间预算，无法确认页面类型');
  }
  final hits = patternHits.hits;

  if (activityCandidates.isNotEmpty) {
    final patternIds = {for (final hit in hits) hit.extension.id};
    final corroborated = [
      for (final extension in activityCandidates)
        if (patternIds.contains(extension.id)) extension,
    ];
    if (corroborated.length == 1) {
      return PageIdentityIdentified(
        corroborated.single,
        evidence: PageIdentityEvidence.activityAndOcr,
        patterns: hits
            .where((hit) => hit.extension.id == corroborated.single.id)
            .expand((hit) => hit.patterns)
            .toList(growable: false),
      );
    }
    if (corroborated.length > 1) {
      return PageIdentityAmbiguous(corroborated);
    }
    if (activityCandidates.length == 1 && hits.isEmpty) {
      return PageIdentityIdentified(
        activityCandidates.single,
        evidence: PageIdentityEvidence.activity,
      );
    }
    final conflictIds = <String>{};
    final conflict = <PageExtension>[];
    for (final extension in [
      ...activityCandidates,
      for (final hit in hits) hit.extension,
    ]) {
      if (conflictIds.add(extension.id)) conflict.add(extension);
    }
    return PageIdentityAmbiguous(conflict);
  }

  if (hits.isEmpty) return const PageIdentityUnknown();
  if (hits.length > 1) {
    return PageIdentityAmbiguous([for (final hit in hits) hit.extension]);
  }
  final hit = hits.single;
  return PageIdentityIdentified(
    hit.extension,
    evidence: PageIdentityEvidence.ocr,
    patterns: hit.patterns,
  );
}

bool _matchesActivityScope(PageExtension extension, PaymentPageText page) {
  if (page.activity.isEmpty) return false;
  final match = extension.match;
  if (!_matchesSource(extension, page)) return false;
  if (match.pageKinds.isNotEmpty &&
      (page.pageKind == null || !match.pageKinds.contains(page.pageKind))) {
    return false;
  }
  final activities = [...match.activityContains, ...match.ocrActivityContains];
  return activities.any(page.activity.contains);
}

bool _matchesSource(PageExtension extension, PaymentPageText page) {
  final match = extension.match;
  return match.sources.isEmpty
      ? page.packageName == match.packageName
      : match.sources.contains(page.packageName) ||
            page.packageName == match.packageName;
}

({
  List<({PageExtension extension, List<PageIdentityPattern> patterns})> hits,
  bool budgetExceeded,
})?
_patternHits(PaymentPageText page, List<PageExtension> extensions) {
  final configured = [
    for (final extension in extensions)
      if (extension.identity.isNotEmpty) extension,
  ];
  if (configured.isEmpty) return (hits: const [], budgetExceeded: false);
  final text = pageIdentityText(page.lines);
  if (text.isEmpty) return (hits: const [], budgetExceeded: false);
  if (text.length > _identityTextMaxLength) return null;
  // 有明确来源时，OCR 只在同来源的页面中识别；iOS/Android 分享在尚未
  // 得到来源线索时仍允许所有表征竞争，命中冲突会明确报错。
  final hasKnownSource = configured.any(
    (extension) => _matchesSource(extension, page),
  );
  final clock = Stopwatch()..start();
  final result =
      <({PageExtension extension, List<PageIdentityPattern> patterns})>[];
  var budgetExceeded = false;
  for (final extension in configured) {
    if (hasKnownSource && !_matchesSource(extension, page)) continue;
    final matched = <PageIdentityPattern>[];
    for (final pattern in extension.identity) {
      if (clock.elapsed >= _identityRegexBudget) {
        budgetExceeded = true;
        break;
      }
      if (pattern.pattern.hasMatch(text)) matched.add(pattern);
    }
    if (matched.isNotEmpty) {
      result.add((extension: extension, patterns: matched));
    }
    if (clock.elapsed >= _identityRegexBudget) {
      budgetExceeded = true;
      break;
    }
  }
  return (hits: result, budgetExceeded: budgetExceeded);
}
