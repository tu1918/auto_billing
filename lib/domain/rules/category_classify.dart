import '../model/category.dart';
import '../model/ledger_view.dart';
import '../model/op.dart';

/// 内置类目。id 一旦发布就不再变化；用户改名 / 停用 / 新增走 op，
/// 不直接改这份表。
const List<Category> builtInCategories = [
  // 支出
  Category(
    id: 'cat:expense.food',
    name: '餐饮',
    kind: CategoryKind.expense,
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.food.breakfast',
    name: '早餐',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.food',
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.food.lunch',
    name: '午餐',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.food',
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.food.dinner',
    name: '晚餐',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.food',
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.food.takeout',
    name: '外卖',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.food',
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.food.drinks',
    name: '咖啡茶饮',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.food',
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.food.snacks',
    name: '零食',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.food',
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.transport',
    name: '交通',
    kind: CategoryKind.expense,
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.transport.transit',
    name: '公交地铁',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.transport',
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.transport.taxi',
    name: '打车',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.transport',
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.transport.fuel',
    name: '加油',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.transport',
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.transport.parking',
    name: '停车',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.transport',
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.transport.travel',
    name: '长途出行',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.transport',
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.transport.bike',
    name: '单车共享',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.transport',
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.shopping',
    name: '购物',
    kind: CategoryKind.expense,
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.shopping.daily',
    name: '日用百货',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.shopping',
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.shopping.clothing',
    name: '服饰',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.shopping',
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.shopping.digital',
    name: '数码电器',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.shopping',
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.shopping.home',
    name: '家居',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.shopping',
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.shopping.beauty',
    name: '美妆',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.shopping',
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.shopping.online',
    name: '网购',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.shopping',
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.housing',
    name: '居住',
    kind: CategoryKind.expense,
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.housing.rent',
    name: '房租',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.housing',
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.housing.property',
    name: '物业',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.housing',
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.housing.utilities',
    name: '水电燃气',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.housing',
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.housing.telecom',
    name: '通讯网络',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.housing',
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.housing.repair',
    name: '家政维修',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.housing',
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.entertainment',
    name: '娱乐',
    kind: CategoryKind.expense,
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.entertainment.movies',
    name: '电影演出',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.entertainment',
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.entertainment.games',
    name: '游戏',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.entertainment',
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.entertainment.fitness',
    name: '运动健身',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.entertainment',
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.entertainment.travel',
    name: '旅游住宿',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.entertainment',
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.entertainment.subscriptions',
    name: '订阅会员',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.entertainment',
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.medical',
    name: '医疗',
    kind: CategoryKind.expense,
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.medical.clinic',
    name: '门诊住院',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.medical',
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.medical.medicine',
    name: '药品',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.medical',
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.medical.checkup',
    name: '体检',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.medical',
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.medical.insurance',
    name: '保险',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.medical',
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.education',
    name: '教育',
    kind: CategoryKind.expense,
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.education.tuition',
    name: '学费',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.education',
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.education.training',
    name: '培训',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.education',
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.education.books',
    name: '书籍文具',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.education',
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.social',
    name: '人情',
    kind: CategoryKind.expense,
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.social.redpacket',
    name: '红包',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.social',
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.social.gift',
    name: '礼物',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.social',
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.social.treat',
    name: '请客',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.social',
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.social.family',
    name: '孝敬',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.social',
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.finance',
    name: '金融',
    kind: CategoryKind.expense,
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.finance.fees',
    name: '手续费',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.finance',
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.finance.interest',
    name: '利息',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.finance',
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.finance.tax',
    name: '税费',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.finance',
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.finance.penalty',
    name: '罚款',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.finance',
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.other',
    name: '其他',
    kind: CategoryKind.expense,
    builtIn: true,
  ),
  Category(
    id: 'cat:expense.other.other',
    name: '其他支出',
    kind: CategoryKind.expense,
    parentId: 'cat:expense.other',
    builtIn: true,
  ),
  // 收入
  Category(
    id: 'cat:income.salary',
    name: '工资',
    kind: CategoryKind.income,
    builtIn: true,
  ),
  Category(
    id: 'cat:income.salary.wage',
    name: '工资',
    kind: CategoryKind.income,
    parentId: 'cat:income.salary',
    builtIn: true,
  ),
  Category(
    id: 'cat:income.salary.bonus',
    name: '奖金',
    kind: CategoryKind.income,
    parentId: 'cat:income.salary',
    builtIn: true,
  ),
  Category(
    id: 'cat:income.salary.allowance',
    name: '补贴',
    kind: CategoryKind.income,
    parentId: 'cat:income.salary',
    builtIn: true,
  ),
  Category(
    id: 'cat:income.business',
    name: '经营',
    kind: CategoryKind.income,
    builtIn: true,
  ),
  Category(
    id: 'cat:income.business.sales',
    name: '经营收入',
    kind: CategoryKind.income,
    parentId: 'cat:income.business',
    builtIn: true,
  ),
  Category(
    id: 'cat:income.business.sidejob',
    name: '副业',
    kind: CategoryKind.income,
    parentId: 'cat:income.business',
    builtIn: true,
  ),
  Category(
    id: 'cat:income.investment',
    name: '理财',
    kind: CategoryKind.income,
    builtIn: true,
  ),
  Category(
    id: 'cat:income.investment.interest',
    name: '利息',
    kind: CategoryKind.income,
    parentId: 'cat:income.investment',
    builtIn: true,
  ),
  Category(
    id: 'cat:income.investment.dividend',
    name: '分红',
    kind: CategoryKind.income,
    parentId: 'cat:income.investment',
    builtIn: true,
  ),
  Category(
    id: 'cat:income.investment.fund',
    name: '基金收益',
    kind: CategoryKind.income,
    parentId: 'cat:income.investment',
    builtIn: true,
  ),
  Category(
    id: 'cat:income.investment.deposit',
    name: '存款收益',
    kind: CategoryKind.income,
    parentId: 'cat:income.investment',
    builtIn: true,
  ),
  Category(
    id: 'cat:income.gift',
    name: '红包',
    kind: CategoryKind.income,
    builtIn: true,
  ),
  Category(
    id: 'cat:income.gift.redpacket',
    name: '红包',
    kind: CategoryKind.income,
    parentId: 'cat:income.gift',
    builtIn: true,
  ),
  Category(
    id: 'cat:income.gift.gift',
    name: '礼金',
    kind: CategoryKind.income,
    parentId: 'cat:income.gift',
    builtIn: true,
  ),
  Category(
    id: 'cat:income.reimbursement',
    name: '报销',
    kind: CategoryKind.income,
    builtIn: true,
  ),
  Category(
    id: 'cat:income.reimbursement.reimbursement',
    name: '报销',
    kind: CategoryKind.income,
    parentId: 'cat:income.reimbursement',
    builtIn: true,
  ),
  Category(
    id: 'cat:income.other',
    name: '其他',
    kind: CategoryKind.income,
    builtIn: true,
  ),
  Category(
    id: 'cat:income.other.other',
    name: '其他收入',
    kind: CategoryKind.income,
    parentId: 'cat:income.other',
    builtIn: true,
  ),
];

/// 账单原始分类（支付宝「交易分类」、微信「交易类型」、京东「交易分类」、
/// 美团「交易类型」）→ 本地小类。用包含匹配，平台差异交给文本本身。
String? categoryFromBill(String? rawCategory, CategoryKind kind) {
  final raw = rawCategory?.trim() ?? '';
  if (raw.isEmpty) return null;
  if (kind == CategoryKind.income) {
    for (final rule in _incomeBillRules) {
      if (raw.contains(rule.$1)) return rule.$2;
    }
    return null;
  }
  for (final rule in _expenseBillRules) {
    if (raw.contains(rule.$1)) return rule.$2;
  }
  return null;
}

const List<(String, String)> _expenseBillRules = [
  ('餐饮', 'cat:expense.food'),
  ('美食', 'cat:expense.food'),
  ('交通', 'cat:expense.transport'),
  ('出行', 'cat:expense.transport'),
  ('日用', 'cat:expense.shopping.daily'),
  ('百货', 'cat:expense.shopping.daily'),
  ('超市', 'cat:expense.shopping.daily'),
  ('服饰', 'cat:expense.shopping.clothing'),
  ('装扮', 'cat:expense.shopping.clothing'),
  ('美容', 'cat:expense.shopping.beauty'),
  ('美发', 'cat:expense.shopping.beauty'),
  ('数码', 'cat:expense.shopping.digital'),
  ('电器', 'cat:expense.shopping.digital'),
  ('家居', 'cat:expense.shopping.home'),
  ('家装', 'cat:expense.shopping.home'),
  ('网购', 'cat:expense.shopping.online'),
  ('文化', 'cat:expense.entertainment'),
  ('休闲', 'cat:expense.entertainment'),
  ('酒店', 'cat:expense.entertainment.travel'),
  ('旅游', 'cat:expense.entertainment.travel'),
  ('医疗', 'cat:expense.medical'),
  ('健康', 'cat:expense.medical'),
  ('住房', 'cat:expense.housing'),
  ('物业', 'cat:expense.housing.property'),
  ('教育', 'cat:expense.education'),
  ('培训', 'cat:expense.education.training'),
  ('母婴', 'cat:expense.shopping'),
  ('宠物', 'cat:expense.shopping'),
  ('充值', 'cat:expense.housing.utilities'),
  ('缴费', 'cat:expense.housing.utilities'),
  ('生活服务', 'cat:expense.other'),
  ('其他', 'cat:expense.other'),
];

const List<(String, String)> _incomeBillRules = [
  ('工资', 'cat:income.salary.wage'),
  ('薪', 'cat:income.salary.wage'),
  ('奖金', 'cat:income.salary.bonus'),
  ('绩效', 'cat:income.salary.bonus'),
  ('补贴', 'cat:income.salary.allowance'),
  ('津贴', 'cat:income.salary.allowance'),
  ('经营', 'cat:income.business.sales'),
  ('副业', 'cat:income.business.sidejob'),
  ('理财', 'cat:income.investment.fund'),
  ('收益', 'cat:income.investment.fund'),
  ('利息', 'cat:income.investment.interest'),
  ('分红', 'cat:income.investment.dividend'),
  ('存款', 'cat:income.investment.deposit'),
  ('红包', 'cat:income.gift.redpacket'),
  ('礼金', 'cat:income.gift.gift'),
  ('报销', 'cat:income.reimbursement.reimbursement'),
];

/// 商户 / 说明关键词 → 小类。按 map 插入顺序匹配，先具体后笼统。
const Map<String, List<String>> _expenseKeywordRules = {
  'cat:expense.food.drinks': ['咖啡', '奶茶', '瑞幸', '星巴克', '喜茶', '茶饮'],
  'cat:expense.food.takeout': ['外卖', '美团外卖', '饿了么'],
  'cat:expense.food': [
    '餐厅',
    '饭店',
    '火锅',
    '烧烤',
    '食堂',
    '早餐',
    '午餐',
    '晚餐',
    '小吃',
    '肯德基',
    '麦当劳',
  ],
  'cat:expense.transport.taxi': ['打车', '滴滴', '出租', '高德打车'],
  'cat:expense.transport.transit': ['地铁', '公交', '通勤', '轨道交通'],
  'cat:expense.transport.fuel': ['加油', '中国石化', '中国石油'],
  'cat:expense.transport.parking': ['停车', '高速'],
  'cat:expense.transport.travel': ['铁路', '12306', '航空', '机票', '火车'],
  'cat:expense.transport.bike': ['单车', '哈啰', '青桔'],
  'cat:expense.shopping.online': ['京东', '淘宝', '天猫', '拼多多', '唯品会', '商城'],
  'cat:expense.shopping.daily': ['超市', '便利店', '百货', '盒马', '永辉'],
  'cat:expense.shopping.clothing': ['服饰', '服装', '优衣库', '鞋'],
  'cat:expense.shopping.digital': ['数码', '电器', '小米', '华为', '苹果'],
  'cat:expense.housing.rent': ['房租', '租金', '公寓'],
  'cat:expense.housing.property': ['物业', '小区'],
  'cat:expense.housing.utilities': ['水费', '电费', '燃气', '供暖', '缴费'],
  'cat:expense.housing.telecom': ['话费', '流量', '宽带', '中国移动', '中国联通', '中国电信'],
  'cat:expense.entertainment.movies': ['电影', '影院', '演出', '大麦'],
  'cat:expense.entertainment.games': ['游戏', 'steam', '腾讯游戏', '网易游戏'],
  'cat:expense.entertainment.fitness': ['健身', '瑜伽', '游泳', '球馆'],
  'cat:expense.entertainment.travel': ['酒店', '民宿', '携程', '去哪儿', '飞猪'],
  'cat:expense.entertainment.subscriptions': ['会员', '订阅'],
  'cat:expense.medical': ['医院', '诊所', '药房', '药店', '体检', '挂号'],
  'cat:expense.education': ['学费', '培训', '教育', '书店', '图书', '文具', '课程'],
  'cat:expense.social.redpacket': ['红包'],
  'cat:expense.social.gift': ['礼物', '礼品'],
  'cat:expense.social.treat': ['请客', '聚餐'],
  'cat:expense.finance.fees': ['手续费', '服务费'],
  'cat:expense.finance.interest': ['利息'],
  'cat:expense.finance.tax': ['税费', '社保', '公积金'],
  'cat:expense.finance.penalty': ['罚款', '违章'],
};

const Map<String, List<String>> _incomeKeywordRules = {
  'cat:income.salary.wage': ['工资', '薪资', '薪水', '薪酬'],
  'cat:income.salary.bonus': ['奖金', '绩效', '年终奖'],
  'cat:income.salary.allowance': ['补贴', '津贴', '补助'],
  'cat:income.business.sales': ['经营', '货款', '收款'],
  'cat:income.business.sidejob': ['副业', '兼职'],
  'cat:income.investment.interest': ['利息'],
  'cat:income.investment.dividend': ['分红'],
  'cat:income.investment.fund': ['基金', '理财收益', '收益'],
  'cat:income.investment.deposit': ['存款', '定存'],
  'cat:income.gift.redpacket': ['红包'],
  'cat:income.gift.gift': ['礼金', '礼物'],
  'cat:income.reimbursement.reimbursement': ['报销'],
};

String? categoryFromKeywords(String text, CategoryKind kind) {
  final haystack = text.toLowerCase();
  final rules = kind == CategoryKind.income
      ? _incomeKeywordRules
      : _expenseKeywordRules;
  for (final entry in rules.entries) {
    for (final word in entry.value) {
      if (haystack.contains(word.toLowerCase())) return entry.key;
    }
  }
  return null;
}

/// 商户记忆的键：优先对方，没对方时退回说明；去掉空白并小写。
String merchantCategoryKey(Txn txn) {
  final raw = txn.counterparty.trim().isNotEmpty
      ? txn.counterparty
      : txn.description;
  return raw.trim().toLowerCase().replaceAll(RegExp(r'\s+'), '');
}

CategoryKind? categoryKindOfTxn(Txn txn) {
  switch (txn.advanceRole) {
    case AdvanceRole.settlement:
      return null;
    case AdvanceRole.none:
    case AdvanceRole.origin:
      break;
  }
  return switch (txn.flow) {
    FlowKind.expense => CategoryKind.expense,
    FlowKind.income || FlowKind.yieldIncome => CategoryKind.income,
    _ => null,
  };
}

typedef CategoryMatch = ({String? id, CategorySource source});

/// 自动归类：商户记忆 > 账单原始分类 > 关键词。
/// 返回 null 表示没有命中；`id == null` 且来源为 merchant 表示用户曾把这
/// 个商户显式设为「未分类」，不要再继续猜。
CategoryMatch? autoCategoryOf(
  Txn txn,
  CategoryTree tree,
  Map<String, String?> merchantRules,
) {
  final kind = categoryKindOfTxn(txn);
  if (kind == null) return null;

  final key = merchantCategoryKey(txn);
  if (key.isNotEmpty && merchantRules.containsKey(key)) {
    final id = merchantRules[key];
    if (id == null) return (id: null, source: CategorySource.merchant);
    final node = tree.byId(id);
    if (node != null && node.kind == kind && !tree.isArchived(id)) {
      return (id: id, source: CategorySource.merchant);
    }
    // 类目已停用或类型不匹配：不要再用旧记忆，继续往下找。
  }

  final billId = categoryFromBill(txn.billCategoryHint, kind);
  if (billId != null && tree.isSelectable(billId)) {
    return (id: billId, source: CategorySource.bill);
  }

  final text = '${txn.counterparty} ${txn.description}';
  final keywordId = categoryFromKeywords(text, kind);
  if (keywordId != null && tree.isSelectable(keywordId)) {
    return (id: keywordId, source: CategorySource.keyword);
  }
  return null;
}

/// 内置类目 + 用户 op 合成树。
CategoryTree categoryTreeOf(Iterable<Op> decisions) {
  final byId = {
    for (final category in builtInCategories) category.id: category,
  };
  for (final op in decisions) {
    switch (op) {
      case CategoryAdded():
        byId.putIfAbsent(
          op.categoryId,
          () => Category(
            id: op.categoryId,
            name: op.name,
            kind: op.categoryKind,
            parentId: op.parentId,
            iconKey: op.iconKey,
          ),
        );
      case CategoryRenamed():
        final current = byId[op.categoryId];
        if (current != null) {
          byId[op.categoryId] = current.copyWith(name: op.name);
        }
      case CategoryArchived():
        final current = byId[op.categoryId];
        if (current != null) {
          byId[op.categoryId] = current.copyWith(archived: op.archived);
        }
      case CategoryIconChanged():
        final current = byId[op.categoryId];
        if (current != null) {
          byId[op.categoryId] = current.copyWith(iconKey: op.iconKey);
        }
      default:
        break;
    }
  }
  return CategoryTree(nodes: byId.values.toList());
}
