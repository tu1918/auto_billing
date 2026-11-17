import '../../domain/parser/page_extension.dart';
import '../../domain/parser/page_recognition.dart';
import '../../domain/parser/page_rules.dart';

/// 管理页的一页。虚拟页（包内其他页面）没有 [entry]，不能编辑或删除。
final class PageRecognitionPage {
  const PageRecognitionPage({
    required this.key,
    required this.label,
    required this.enabled,
    required this.status,
    this.entry,
  });

  final String key;
  final String label;
  final bool enabled;

  /// 空表示正常；否则是「已停用 / 未生效 / 被更高优先级覆盖」一类说明。
  final String status;
  final PageExtensionEntry? entry;
}

final class PageRecognitionApp {
  const PageRecognitionApp({
    required this.packageName,
    required this.label,
    required this.pages,
  });

  final String packageName;
  final String label;
  final List<PageRecognitionPage> pages;

  int get enabledCount => pages.where((page) => page.enabled).length;

  bool get allEnabled => pages.isNotEmpty && pages.every((page) => page.enabled);
}

final class PageRecognitionSection {
  const PageRecognitionSection({required this.method, required this.apps});

  final PageMethod method;
  final List<PageRecognitionApp> apps;

  bool get isEmpty => apps.isEmpty;
}

final class PageRecognitionView {
  const PageRecognitionView({required this.tree, required this.ocr});

  final PageRecognitionSection tree;
  final PageRecognitionSection ocr;
}

/// 按识别方式与应用聚合页面。应用顺序跟内置来源一致，导入独有的应用排在
/// 后面并按包名排序；同一应用内按页面键去重（微信转账两页只显示一行）。
PageRecognitionView buildPageRecognition({
  required List<PageExtensionEntry> entries,
  required Set<String> disabledTree,
  required Set<String> disabledOcr,
}) {
  final byPackage = <String, Map<PageMethod, List<PageExtensionEntry>>>{};
  final labels = <String, String>{};
  for (final entry in entries) {
    final extension = entry.extension;
    if (extension == null || entry.error != null) continue;
    final packageName = entry.packageName.isEmpty
        ? extension.match.packageName
        : entry.packageName;
    final method = entry.method ?? pageMethodOf(extension);
    byPackage
        .putIfAbsent(
          packageName,
          () => {PageMethod.tree: <PageExtensionEntry>[], PageMethod.ocr: []},
        )[method]!
        .add(entry);
    labels.putIfAbsent(packageName, () => appLabelOf(extension));
  }

  final packageRows = <String, PageRecognitionPage>{};
  for (final source in pageSources) {
    if (source.packageName.startsWith('ios.')) continue;
    if (source.activities.isEmpty &&
        source.activityHints.isEmpty &&
        !source.allowAnyActivity) {
      continue;
    }
    final key = packagePageKey(source.packageName);
    final enabled = !disabledTree.contains(key);
    packageRows[source.packageName] = PageRecognitionPage(
      key: key,
      label: '其他页面',
      enabled: enabled,
      status: enabled ? '' : '已停用',
    );
    labels.putIfAbsent(source.packageName, () => source.label);
  }

  final packages = {...byPackage.keys, ...packageRows.keys};
  final builtinOrder = [
    for (final source in pageSources)
      if (packages.contains(source.packageName)) source.packageName,
  ];
  final importedOnly = packages
      .where((packageName) => !builtinOrder.contains(packageName))
      .toList()
    ..sort();
  final ordered = [...builtinOrder, ...importedOnly];

  PageRecognitionSection section(PageMethod method) {
    final apps = <PageRecognitionApp>[];
    for (final packageName in ordered) {
      final pages = <PageRecognitionPage>[];
      final seen = <String>{};
      if (method == PageMethod.tree) {
        final row = packageRows[packageName];
        if (row != null && seen.add(row.key)) pages.add(row);
      }
      final disabled = method == PageMethod.ocr ? disabledOcr : disabledTree;
      for (final entry in byPackage[packageName]?[method] ?? const []) {
        final extension = entry.extension!;
        final key = pageKeyOf(extension);
        if (!seen.add(key)) continue;
        final enabled = !disabled.contains(key);
        pages.add(
          PageRecognitionPage(
            key: key,
            label: pageLabelOf(extension),
            enabled: enabled,
            status: enabled
                ? (entry.note ?? (entry.active ? '' : '未生效'))
                : '已停用',
            entry: entry,
          ),
        );
      }
      if (pages.isEmpty) continue;
      apps.add(
        PageRecognitionApp(
          packageName: packageName,
          label: labels[packageName] ?? packageName,
          pages: List.unmodifiable(pages),
        ),
      );
    }
    return PageRecognitionSection(method: method, apps: List.unmodifiable(apps));
  }

  return PageRecognitionView(
    tree: section(PageMethod.tree),
    ocr: section(PageMethod.ocr),
  );
}
