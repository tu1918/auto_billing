package online.jjji.flowledger

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.util.UUID
import org.json.JSONObject

/**
 * 系统分享到寄己记的原始账单。主进程先落在私有目录，Dart 导入进账单
 * 收件箱后再回执删除；中途退出不会丢掉用户分享的文件。
 */
object BillFileQueue {
    private const val MAX_BYTES = 32 * 1024 * 1024
    private const val MAX_FILES = 5
    private val supportedExtensions = setOf("zip", "csv", "xlsx", "pdf")

    fun importIntent(context: Context, intent: Intent?): Int {
        if (intent == null ||
            intent.action != Intent.ACTION_SEND &&
            intent.action != Intent.ACTION_SEND_MULTIPLE
        ) {
            return 0
        }
        val uris = urisOf(intent).distinct().take(MAX_FILES)
        var saved = 0
        for (uri in uris) {
            try {
                if (copy(context, uri)) saved++
            } catch (_: Exception) {
                // 单个文件失败不影响同批其他账单；保留系统原文件。
            }
        }
        return saved
    }

    fun pending(context: Context): List<Map<String, Any?>> {
        val directory = directory(context)
        val files = directory.listFiles { file ->
            file.isFile && file.extension == "json"
        } ?: return emptyList()
        return files.mapNotNull { metaFile ->
            try {
                val meta = JSONObject(metaFile.readText())
                val id = meta.getString("id")
                val payload = File(directory, "$id.bin")
                if (!isSafeID(id) || !payload.isFile || payload.length() == 0L) {
                    return@mapNotNull null
                }
                mapOf(
                    "id" to id,
                    "fileName" to meta.getString("fileName"),
                    "receivedAtMs" to meta.getLong("receivedAtMs"),
                    "bytes" to payload.readBytes(),
                )
            } catch (_: Exception) {
                null
            }
        }.sortedBy { it["receivedAtMs"] as Long }
    }

    fun ack(context: Context, ids: List<String>) {
        val directory = directory(context)
        for (id in ids) {
            if (!isSafeID(id)) continue
            File(directory, "$id.bin").delete()
            File(directory, "$id.json").delete()
        }
    }

    private fun copy(context: Context, uri: Uri): Boolean {
        var name = displayName(context, uri)
            ?.substringAfterLast('/')
            ?.substringAfterLast('\\')
            ?.replace("\u0000", "")
            ?.trim()
            .orEmpty()
        if (name.isEmpty()) name = "bill"

        val mime = context.contentResolver.getType(uri)
        if (File(name).extension.isEmpty() && mime != null) {
            val ext = MimeTypeMap.getSingleton()
                .getExtensionFromMimeType(mime)
                ?.lowercase()
            if (!ext.isNullOrEmpty()) name = "$name.$ext"
        }
        val extension = File(name).extension.lowercase()
        if (extension !in supportedExtensions) return false

        val bytes = context.contentResolver.openInputStream(uri)?.use { input ->
            val output = ByteArrayOutputStream()
            val buffer = ByteArray(64 * 1024)
            var total = 0
            while (true) {
                val read = input.read(buffer)
                if (read < 0) break
                total += read
                if (total > MAX_BYTES) {
                    throw IOException("账单文件超过 32MB")
                }
                output.write(buffer, 0, read)
            }
            output.toByteArray()
        } ?: throw IOException("无法读取账单文件")
        if (bytes.isEmpty()) return false

        val directory = directory(context)
        val id = UUID.randomUUID().toString()
        val payload = File(directory, "$id.bin")
        val meta = File(directory, "$id.json")
        try {
            payload.writeBytes(bytes)
            meta.writeText(
                JSONObject()
                    .put("id", id)
                    .put("fileName", name)
                    .put("receivedAtMs", System.currentTimeMillis())
                    .toString(),
            )
            return true
        } catch (error: Exception) {
            payload.delete()
            meta.delete()
            throw error
        }
    }

    private fun displayName(context: Context, uri: Uri): String? {
        context.contentResolver.query(
            uri,
            arrayOf(OpenableColumns.DISPLAY_NAME),
            null,
            null,
            null,
        )?.use { cursor ->
            if (cursor.moveToFirst()) {
                val column = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (column >= 0) return cursor.getString(column)
            }
        }
        return uri.lastPathSegment
    }

    private fun urisOf(intent: Intent): List<Uri> {
        val uris = mutableListOf<Uri>()
        val clip = intent.clipData
        if (clip != null) {
            for (index in 0 until clip.itemCount) {
                clip.getItemAt(index).uri?.let(uris::add)
            }
        }
        if (uris.isEmpty()) {
            @Suppress("DEPRECATION")
            intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)?.let(uris::add)
        }
        return uris
    }

    private fun directory(context: Context): File =
        File(context.filesDir, "bills/share-inbox").apply { mkdirs() }

    private fun isSafeID(id: String): Boolean =
        id.isNotEmpty() &&
            id != "." &&
            id != ".." &&
            !id.contains('/') &&
            !id.contains('\\')
}
