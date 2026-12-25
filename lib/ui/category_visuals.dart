import 'package:flutter/material.dart';

import '../domain/model/category.dart';

/// emoji 图标的 key 前缀：`emoji:🐱`。旧数据里的 Material 图标 key 不带前缀。
const String categoryEmojiPrefix = 'emoji:';

/// 常用 emoji 候选；用户也可以在弹层里自己输入任意 emoji。
const List<String> categoryEmojiOptions = [
  '🍔', '🍜', '🍚', '🍱', '🍕', '🥗', '🍰', '🧋', '☕', '🍺',
  '🛒', '🛍️', '👗', '👟', '💄', '🎁', '🐶', '🐱', '🐾', '👶',
  '🚗', '🚕', '🚌', '🚇', '🚲', '✈️', '⛽', '🅿️', '🏠', '💡',
  '📱', '💻', '🎮', '🎬', '🎵', '🏋️', '🏥', '💊', '📚', '✏️',
  '💰', '💳', '🧾', '📈', '💼', '🏦', '🧧', '🎉', '❤️', '⭐',
  '🍎', '🥛', '🍞', '🚿', '🧹', '🛠️', '🎨', '⚽', '📷', '🌱',
];

/// 从 iconKey 取出 emoji；不是 emoji 图标时返回 null。
String? categoryEmojiOfKey(String? key) {
  if (key == null || !key.startsWith(categoryEmojiPrefix)) return null;
  final emoji = key.substring(categoryEmojiPrefix.length).trim();
  return emoji.isEmpty ? null : emoji;
}

/// 把用户选 / 输入的 emoji 编成 iconKey。
String categoryEmojiKeyOf(String emoji) =>
    '$categoryEmojiPrefix${emoji.trim()}';

/// key 是不是一个可用的 emoji 图标。
bool isCategoryEmojiKey(String? key) => categoryEmojiOfKey(key) != null;
/// 可选的类目图标。
///
/// [key] 会随 `CategoryIconChanged` op 落库；发布后不要改名，否则旧数据
/// 找不到注册项时会退回按类目名匹配的默认图标。
final class CategoryIconOption {
  const CategoryIconOption(this.key, this.label, this.icon);

  final String key;
  final String label;
  final IconData icon;
}

const List<CategoryIconOption> categoryIconOptions = [
  // 餐饮
  CategoryIconOption('food', '餐饮', Icons.restaurant),
  CategoryIconOption('breakfast', '早餐', Icons.breakfast_dining),
  CategoryIconOption('lunch', '午餐', Icons.lunch_dining),
  CategoryIconOption('dinner', '晚餐', Icons.dinner_dining),
  CategoryIconOption('takeout', '外卖', Icons.delivery_dining),
  CategoryIconOption('drink', '饮品', Icons.local_cafe),
  CategoryIconOption('snack', '零食', Icons.cookie),
  CategoryIconOption('fruit', '水果', Icons.local_grocery_store),
  CategoryIconOption('bar', '烟酒', Icons.wine_bar),
  CategoryIconOption('cake', '甜点', Icons.cake),
  // 交通
  CategoryIconOption('transport', '交通', Icons.directions_car),
  CategoryIconOption('transit', '公交地铁', Icons.directions_subway),
  CategoryIconOption('taxi', '打车', Icons.local_taxi),
  CategoryIconOption('fuel', '加油', Icons.local_gas_station),
  CategoryIconOption('parking', '停车', Icons.local_parking),
  CategoryIconOption('bike', '单车', Icons.pedal_bike),
  CategoryIconOption('flight', '旅行', Icons.flight),
  CategoryIconOption('train', '火车', Icons.train),
  // 购物
  CategoryIconOption('shopping', '购物', Icons.shopping_bag),
  CategoryIconOption('daily', '日用', Icons.shopping_basket),
  CategoryIconOption('clothing', '服饰', Icons.checkroom),
  CategoryIconOption('digital', '数码', Icons.devices),
  CategoryIconOption('furniture', '家居', Icons.chair),
  CategoryIconOption('beauty', '美妆', Icons.spa),
  CategoryIconOption('online', '网购', Icons.local_mall),
  CategoryIconOption('store', '商户', Icons.storefront),
  // 居住
  CategoryIconOption('home', '居住', Icons.home),
  CategoryIconOption('rent', '房租', Icons.apartment),
  CategoryIconOption('utility', '水电', Icons.water_drop),
  CategoryIconOption('wifi', '通讯', Icons.wifi),
  CategoryIconOption('repair', '维修', Icons.cleaning_services),
  CategoryIconOption('laundry', '洗衣', Icons.local_laundry_service),
  // 娱乐
  CategoryIconOption('movie', '影音', Icons.movie),
  CategoryIconOption('game', '游戏', Icons.sports_esports),
  CategoryIconOption('fitness', '健身', Icons.fitness_center),
  CategoryIconOption('music', '音乐', Icons.music_note),
  CategoryIconOption('travel', '出游', Icons.luggage),
  CategoryIconOption('pet', '宠物', Icons.pets),
  CategoryIconOption('party', '聚会', Icons.celebration),
  CategoryIconOption('sport', '运动', Icons.sports_basketball),
  // 医疗 / 学习 / 人情
  CategoryIconOption('medical', '医疗', Icons.local_hospital),
  CategoryIconOption('medicine', '药品', Icons.medication),
  CategoryIconOption('education', '教育', Icons.school),
  CategoryIconOption('book', '书籍', Icons.menu_book),
  CategoryIconOption('child', '育儿', Icons.child_care),
  CategoryIconOption('gift', '人情', Icons.card_giftcard),
  CategoryIconOption('redpacket', '红包', Icons.redeem),
  // 收入 / 钱
  CategoryIconOption('salary', '工资', Icons.payments),
  CategoryIconOption('bonus', '奖金', Icons.workspace_premium),
  CategoryIconOption('savings', '储蓄', Icons.savings),
  CategoryIconOption('invest', '理财', Icons.trending_up),
  CategoryIconOption('business', '经营', Icons.business_center),
  CategoryIconOption('reimburse', '报销', Icons.receipt_long),
  CategoryIconOption('refund', '退款', Icons.currency_exchange),
  CategoryIconOption('wallet', '钱包', Icons.account_balance_wallet),
  CategoryIconOption('bank', '银行', Icons.account_balance),
  // 通用
  CategoryIconOption('other', '其他', Icons.more_horiz),
  CategoryIconOption('star', '收藏', Icons.star_outline_rounded),
  CategoryIconOption('heart', '喜爱', Icons.favorite_outline),
  CategoryIconOption('label', '标签', Icons.label_outline),
  CategoryIconOption('category', '分类', Icons.category_outlined),
  CategoryIconOption('sub', '小类', Icons.sell),
];

/// 图标 key → 图标；未知 key 返回 null，由调用方退回默认图标。
IconData? categoryIconDataOfKey(String? key) {
  if (key == null || key.isEmpty) return null;
  for (final option in categoryIconOptions) {
    if (option.key == key) return option.icon;
  }
  return null;
}

/// 类目图标：自选 emoji 用文字显示，其余用 Material 图标 / 名称默认图标。
///
/// [size] 同时作为 Material 图标边长和 emoji 字号。
Widget categoryIconWidget(
  Category category, {
  required double size,
  Color? color,
}) => categoryIconPreview(
  name: category.name,
  kind: category.kind,
  iconKey: category.iconKey,
  size: size,
  color: color,
);

/// 编辑中的类目图标预览：还没保存成 [Category] 时按名称 + iconKey 渲染。
Widget categoryIconPreview({
  required String name,
  required CategoryKind kind,
  required String? iconKey,
  required double size,
  Color? color,
}) {
  final emoji = categoryEmojiOfKey(iconKey);
  if (emoji != null) {
    return Center(
      widthFactor: 1,
      heightFactor: 1,
      child: Text(
        emoji,
        maxLines: 1,
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: size, height: 1.1, color: color),
      ),
    );
  }
  return Icon(
    categoryIconDataOfKey(iconKey) ?? categoryIconOfName(name, kind: kind),
    size: size,
    color: color,
  );
}

/// 类目的图标：用户自选优先，否则按内置类目名与常见关键词给出稳定标记；
/// 用户自建类目命中不了关键词时退回通用图标。
IconData categoryIconOf(Category category) =>
    categoryIconDataOfKey(category.iconKey) ??
    categoryIconOfName(category.name, kind: category.kind);

IconData categoryIconOfName(
  String name, {
  CategoryKind kind = CategoryKind.expense,
}) {
  bool has(String key) => name.contains(key);

  if (has('早餐')) return Icons.breakfast_dining;
  if (has('午餐')) return Icons.lunch_dining;
  if (has('晚餐')) return Icons.dinner_dining;
  if (has('外卖')) return Icons.delivery_dining;
  if (has('咖啡') || has('茶')) return Icons.local_cafe;
  if (has('零食')) return Icons.cookie;
  if (has('水果')) return Icons.local_grocery_store;
  if (has('烟酒')) return Icons.wine_bar;
  if (has('餐')) return Icons.restaurant;

  if (has('公交') || has('地铁')) return Icons.directions_subway;
  if (has('打车')) return Icons.local_taxi;
  if (has('加油')) return Icons.local_gas_station;
  if (has('停车')) return Icons.local_parking;
  if (has('单车')) return Icons.pedal_bike;
  if (has('长途') || has('旅行')) return Icons.flight;
  if (has('交通')) return Icons.directions_car;

  if (has('日用')) return Icons.shopping_basket;
  if (has('服饰')) return Icons.checkroom;
  if (has('数码') || has('电器')) return Icons.devices;
  if (has('家居')) return Icons.chair;
  if (has('美妆')) return Icons.spa;
  if (has('网购')) return Icons.local_mall;
  if (has('购物')) return Icons.shopping_bag;

  if (has('房租')) return Icons.apartment;
  if (has('物业')) return Icons.business;
  if (has('水电') || has('燃气')) return Icons.water_drop;
  if (has('通讯') || has('网络')) return Icons.wifi;
  if (has('家政') || has('维修')) return Icons.cleaning_services;
  if (has('居住') || has('住房')) return Icons.home;

  if (has('电影') || has('演出')) return Icons.movie;
  if (has('游戏')) return Icons.sports_esports;
  if (has('健身')) return Icons.fitness_center;
  if (has('娱乐')) return Icons.sports_esports;

  if (has('医疗') || has('药')) return Icons.local_hospital;
  if (has('教育') || has('学')) return Icons.school;
  if (has('人情') || has('礼')) return Icons.card_giftcard;
  if (has('红包')) return Icons.redeem;
  if (has('报销')) return Icons.receipt_long;
  if (has('工资') || has('薪')) return Icons.payments;
  if (has('经营') || has('生意')) return Icons.storefront;
  if (has('理财') || has('投资')) return Icons.trending_up;
  if (has('金融')) return Icons.account_balance;
  if (has('其他')) return Icons.more_horiz;

  return switch (kind) {
    CategoryKind.income => Icons.savings,
    CategoryKind.expense => Icons.sell,
  };
}
