package online.jjji.flowledger.capture

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class CaptureServiceControlTest {
    @Test
    fun `permission without listener connection is not running`() {
        val status = captureServiceStatus(
            service = CaptureServiceKind.NOTIFICATION,
            permissionGranted = true,
            connected = false,
            pending = 2,
        )

        assertEquals(false, status["running"])
        assertEquals(true, status["permissionGranted"])
        assertEquals(2, status["pending"])
    }

    @Test
    fun `sms permission is active without a bound service`() {
        val status = captureServiceStatus(
            service = CaptureServiceKind.SMS,
            permissionGranted = true,
            connected = false,
            pending = 0,
        )

        assertEquals(true, status["running"])
    }

    @Test
    fun `service is not running after permission is revoked`() {
        val status = captureServiceStatus(
            service = CaptureServiceKind.PAGE,
            permissionGranted = false,
            connected = true,
            pending = 0,
        )

        assertEquals(false, status["running"])
    }

    @Test
    fun `maintenance is needed only for a granted disconnected service`() {
        assertTrue(
            captureServiceNeedsMaintenance(
                service = CaptureServiceKind.NOTIFICATION,
                permissionGranted = true,
                connected = false,
            ),
        )
        assertFalse(
            captureServiceNeedsMaintenance(
                service = CaptureServiceKind.NOTIFICATION,
                permissionGranted = true,
                connected = true,
            ),
        )
        assertFalse(
            captureServiceNeedsMaintenance(
                service = CaptureServiceKind.NOTIFICATION,
                permissionGranted = false,
                connected = false,
            ),
        )
        assertFalse(
            captureServiceNeedsMaintenance(
                service = CaptureServiceKind.SMS,
                permissionGranted = false,
                connected = false,
            ),
        )
    }
}
