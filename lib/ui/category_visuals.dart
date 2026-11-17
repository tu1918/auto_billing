import 'package:flutter/material.dart';

import '../domain/model/category.dart';

/// 类目的默认图标。账单不带图标，按内置类目名与常见关键词给出稳定标记；
/// 用户自建类目命中不了关键词时退回通用图标。
IconData categoryIconOf(Category category) =>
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
