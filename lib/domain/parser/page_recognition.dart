import '../model/page_text.dart';
import 'page_extension.dart';
import 'page_rules.dart';

const wechatTransferGroupKey = '@group:wechat.transfer';
const wechatTransferPageIds = {'wechat.transfer_in', 'wechat.transfer_out'};

String packagePageKey(String packageName) => '@package:$packageName';

/// 声明了 OCR Activity，或普通 Activity 命中所属包的内置 OCR 片段，
/// 就按截图识别处理；其余页面读无障碍节点。
PageMethod pageMethodOf(PageExtension extension) {
  final match = extension.match;
  if (match.ocrActivityContains.isNotEmpty) return PageMethod.ocr;
  final hints = pageSourceOf(match.packageName)?.ocrActivityHints ?? const [];
  if (match.activityContains.any(
    (activity) => hints.any(
      (hint) => activity.contains(hint.replaceAll('.', '')),
    ),
  )) {
    return PageMethod.ocr;
  }
  return PageMethod.tree;
}

String pageKeyOf(PageExtension extension) =>
    wechatTransferPageIds.contains(extension.id)
        ? wechatTransferGroupKey
        : extension.id;

String pageLabelOf(PageExtension extension) =>
    pageKeyOf(extension) == wechatTransferGroupKey ? '微信转账' : extension.name;

String appLabelOf(PageExtension extension) {
  final source = pageSourceOf(extension.match.packageName);
  if (source != null) return source.label;
  return extension.appName ?? extension.match.packageName;
}

/// 页面规则是否命中这条事件；同时看 OCR 与普通 Activity，用于判断
/// 被停用的页面是否需要跳过解析。
bool extensionMatchesPage(
  PageExtension extension,
  PaymentPageText page,
  List<String> lines,
) {
  final match = extension.match;
  final sourceMatch = match.sources.isEmpty
      ? page.packageName == match.packageName
      : match.sources.contains(page.packageName) ||
            page.packageName == match.packageName;
  if (!sourceMatch) return false;
  if (match.pageKinds.isNotEmpty &&
      (page.pageKind == null || !match.pageKinds.contains(page.pageKind))) {
    return false;
  }
  final activities = [...match.activityContains, ...match.ocrActivityContains];
  if (activities.isNotEmpty && !activities.any(page.activity.contains)) {
    return false;
  }
  if (match.anyLineContains.isNotEmpty &&
      !match.anyLineContains.any(
        (word) => lines.any((line) => line.contains(word)),
      )) {
    return false;
  }
  return !match.noLineContains.any(
    (word) => lines.any((line) => line.contains(word)),
  );
}
