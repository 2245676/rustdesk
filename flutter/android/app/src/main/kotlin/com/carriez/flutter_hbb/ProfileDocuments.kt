package com.carriez.flutter_hbb

import android.app.Activity
import android.content.Intent
import io.flutter.plugin.common.MethodChannel
import kotlin.concurrent.thread

private const val PROFILE_REQUEST = 27871
private const val PROFILE_LIMIT = 512 * 1024

internal class ProfileDocuments(private val activity: Activity) {
    private var pending: MethodChannel.Result? = null
    private var export: ByteArray? = null

    fun pick(result: MethodChannel.Result, json: String?) {
        if (pending != null) {
            result.error("busy", "Picker in use", null)
            return
        }
        val bytes = json?.toByteArray()
        if (bytes != null && bytes.size > PROFILE_LIMIT) {
            result.error("size", "Profile too large", null)
            return
        }
        val intent = Intent(if (bytes == null) Intent.ACTION_OPEN_DOCUMENT else Intent.ACTION_CREATE_DOCUMENT)
        intent.addCategory(Intent.CATEGORY_OPENABLE)
        intent.type = if (bytes == null) "*/*" else "application/json"
        if (bytes != null) intent.putExtra(Intent.EXTRA_TITLE, "XNRemote-profile.json")
        pending = result
        export = bytes
        try {
            activity.startActivityForResult(intent, PROFILE_REQUEST)
        } catch (e: RuntimeException) {
            pending = null
            export = null
            result.error("picker", "Document picker unavailable", null)
        }
    }

    fun close() {
        pending?.success(null)
        pending = null
        export = null
    }

    fun onResult(code: Int, status: Int, data: Intent?): Boolean {
        if (code != PROFILE_REQUEST) return false
        val result = pending ?: return true
        val bytes = export
        pending = null
        export = null
        val uri = data?.data
        if (status != Activity.RESULT_OK || uri == null || uri.scheme != "content") {
            result.success(null)
            return true
        }
        thread {
            try {
                val resolver = activity.contentResolver
                val value = if (bytes == null) {
                    checkNotNull(resolver.openInputStream(uri)).use { stream ->
                        val buffer = ByteArray(PROFILE_LIMIT + 1)
                        var total = 0
                        while (total < buffer.size) {
                            val n = stream.read(buffer, total, buffer.size - total)
                            if (n < 0) break
                            check(n > 0)
                            total += n
                        }
                        check(total in 1..PROFILE_LIMIT)
                        String(buffer, 0, total, Charsets.UTF_8)
                    }
                } else {
                    checkNotNull(resolver.openOutputStream(uri, "wt")).use { it.write(bytes) }
                    "ok"
                }
                activity.runOnUiThread { result.success(value) }
            } catch (e: Exception) {
                activity.runOnUiThread { result.error("profile_io", "Profile read or write failed", null) }
            }
        }
        return true
    }
}
