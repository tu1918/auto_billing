package online.jjji.flowledger.capture

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PaymentMethodWatcherTest {
    @Test
    fun `payment method click is relevant`() {
        assertTrue(
            PaymentMethodClickGate.accepts(
                eventType = 1,
                lines = listOf(
                    "工商银行",
                    "储蓄卡(5590)",
                    "优先使用此方式，按支付顺序完成付款",
                ),
            ),
        )
    }

    @Test
    fun `password page is ignored`() {
        assertFalse(
            PaymentMethodClickGate.accepts(
                eventType = 1,
                lines = listOf("请输入支付密码"),
            ),
        )
    }

    @Test
    fun `unrelated click is ignored`() {
        assertFalse(
            PaymentMethodClickGate.accepts(
                eventType = 1,
                lines = listOf("返回", "完成"),
            ),
        )
    }
}
