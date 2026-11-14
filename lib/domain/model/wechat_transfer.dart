/// 微信转账的方向与生命周期状态。放在模型层，供证据 op、页面解析器与
/// 派生视图共用，避免 model 反过来依赖 parser。
enum WechatTransferDirection { outgoing, incoming }

enum WechatTransferEventKind { intent, initiated, confirmed, refunded, expired }
