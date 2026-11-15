import 'parser/page_extension.dart';
import 'parser/page_rules.dart';

/// 设置页「按应用设置默认账户」的一行。
final class AppDefaultEntry {
  const AppDefaultEntry({
    required this.key,
    required this.label,
    required this.packages,
    required this.builtinAccount,
  });

  /// 与流水上的 `channel` 对应；页面扩展没写渠道时用包名。
  final String key;
  final String label;
  final List<String> packages;

  /// 没有配置时使用的内置兜底账户名。
  final String builtinAccount;
}

/// 应用列表来自内置页面规则，再并入已启用适配文件声明的包。
/// 同一渠道的多个包（例如美团与美团外卖）合成一行。
List<AppDefaultEntry> appDefaultEntries(Iterable<PageExtension> extensions) {
  final entries =
      <String, ({String label, Set<String> packages, String account})>{};

  for (final source in pageSources) {
    final current = entries[source.channel];
    if (current == null) {
      entries[source.channel] = (
        label: source.label,
        packages: {source.packageName},
        account: source.defaultAccount,
      );
    } else {
      current.packages.add(source.packageName);
    }
  }

  for (final extension in extensions) {
    final named = extension.channel?.trim();
    final source = pageSourceOf(extension.match.packageName);
    final key = named != null && named.isNotEmpty
        ? named
        : (source?.channel ?? extension.match.packageName);
    final current = entries[key];
    if (current == null) {
      entries[key] = (
        label: extension.name,
        packages: {extension.match.packageName},
        account: extension.account.defaultAccount,
      );
    } else {
      current.packages.add(extension.match.packageName);
    }
  }

  final list = [
    for (final entry in entries.entries)
      AppDefaultEntry(
        key: entry.key,
        label: entry.value.label,
        packages: entry.value.packages.toList()..sort(),
        builtinAccount: entry.value.account,
      ),
  ];
  list.sort((left, right) => left.label.compareTo(right.label));
  return list;
}
