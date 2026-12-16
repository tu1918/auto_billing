package online.jjji.flowledger.capture

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * 分享截图入口的纯逻辑部分：mime 判定与降采样倍数。
 * 解码、OCR 与入队都要真机，见 docs/page-adaptation.md 的验收清单。
 */
class SharedImageCaptureTest {
    @Test
    fun imageMimesAreAcceptedRegardlessOfCase() {
        assertTrue(SharedImageCapture.isImageMime("image/png"))
        assertTrue(SharedImageCapture.isImageMime("image/jpeg"))
        assertTrue(SharedImageCapture.isImageMime("IMAGE/WEBP"))
        assertTrue(SharedImageCapture.isImageMime("image/*"))
    }

    @Test
    fun nonImageMimesAreLeftToBillFileQueue() {
        assertFalse(SharedImageCapture.isImageMime("application/octet-stream"))
        assertFalse(SharedImageCapture.isImageMime("application/zip"))
        assertFalse(SharedImageCapture.isImageMime("text/plain"))
        assertFalse(SharedImageCapture.isImageMime(""))
        assertFalse(SharedImageCapture.isImageMime(null))
    }

    @Test
    fun phoneScreenshotsKeepOriginalResolution() {
        // 16M 像素预算：常见手机截图（含 2K/QHD+ 屏）都不该被降采样。
        assertEquals(1, SharedImageCapture.sampleSizeFor(1080, 2400, 16_000_000))
        assertEquals(1, SharedImageCapture.sampleSizeFor(1148, 2492, 16_000_000))
        assertEquals(1, SharedImageCapture.sampleSizeFor(1440, 3200, 16_000_000))
        assertEquals(1, SharedImageCapture.sampleSizeFor(4000, 3000, 16_000_000))
    }

    @Test
    fun oversizedImagesAreDownsampledByPowersOfTwo() {
        assertEquals(2, SharedImageCapture.sampleSizeFor(5000, 4000, 16_000_000))
        assertEquals(2, SharedImageCapture.sampleSizeFor(8000, 6000, 16_000_000))
        assertEquals(4, SharedImageCapture.sampleSizeFor(12000, 9000, 16_000_000))
    }

    @Test
    fun degenerateSizesNeverUpscale() {
        assertEquals(1, SharedImageCapture.sampleSizeFor(0, 0, 16_000_000))
        assertEquals(1, SharedImageCapture.sampleSizeFor(-1, 800, 16_000_000))
        assertEquals(1, SharedImageCapture.sampleSizeFor(800, 600, 0))
    }

    @Test
    fun sourceKeyMatchesIosManualConvention() {
        // Dart 的 resolvedPagePackage 靠这个 key 认出「用户主动提交、没有前台包名」。
        assertEquals("android.share", SharedImageCapture.SOURCE_KEY)
    }
}
