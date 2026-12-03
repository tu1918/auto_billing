package online.jjji.flowledger.capture

/**
 * 采集来源注册表。来源彼此并列，没有优先级：
 * 通知、短信、支付页面各有一个 watcher，队列名与它的 [BillingWatcher.id] 相同。
 */
object WatcherRegistry {
    val notification: NotificationWatcher = NotificationWatcher
    val sms: SmsWatcher = SmsWatcher
    val page: PageWatcher = PageWatcher

    val all: List<BillingWatcher> = listOf(notification, sms, page)

    fun byId(id: String): BillingWatcher? = all.firstOrNull { it.id == id }
}
