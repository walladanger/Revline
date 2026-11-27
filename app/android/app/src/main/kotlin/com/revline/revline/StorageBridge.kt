package com.revline.revline

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import android.os.Build
import android.os.Environment
import android.os.StatFs
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Shared-storage folders, the write permission for Android 9 and older, and
 * free space. MethodChannel "revline/storage": info, checkWritePermission,
 * requestWritePermission, free.
 */
class StorageBridge(private val activity: Activity, messenger: BinaryMessenger) : MethodChannel.MethodCallHandler {
    private var pending: MethodChannel.Result? = null

    init {
        MethodChannel(messenger, "revline/storage").setMethodCallHandler(this)
    }

    private fun granted(): Boolean =
        Build.VERSION.SDK_INT >= 29 ||
            ContextCompat.checkSelfPermission(activity, Manifest.permission.WRITE_EXTERNAL_STORAGE) == PackageManager.PERMISSION_GRANTED

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "info" -> {
                    val sdCards = activity.getExternalFilesDirs(null)
                        .filterNotNull()
                        .filter { Environment.isExternalStorageRemovable(it) }
                        .map { it.absolutePath }
                    result.success(
                        mapOf(
                            "sdk" to Build.VERSION.SDK_INT,
                            "manufacturer" to Build.MANUFACTURER,
                            "model" to Build.MODEL,
                            "documents" to Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOCUMENTS).absolutePath,
                            "download" to Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS).absolutePath,
                            "appExternal" to activity.getExternalFilesDir(null)?.absolutePath,
                            "sdCards" to sdCards,
                        )
                    )
                }
                "checkWritePermission" -> result.success(granted())
                "requestWritePermission" -> {
                    if (granted()) {
                        result.success(true)
                    } else if (pending != null) {
                        result.error("storage", "A permission request is already open", null)
                    } else {
                        pending = result
                        ActivityCompat.requestPermissions(activity, arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE), REQUEST_CODE)
                    }
                }
                "free" -> {
                    var f: File? = File(call.argument<String>("path") ?: "")
                    while (f != null && !f.exists()) f = f.parentFile
                    result.success(if (f == null) null else StatFs(f.path).availableBytes)
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("storage", e.message ?: e.toString(), null)
        }
    }

    /** Forwarded from MainActivity.onRequestPermissionsResult. */
    fun onPermissionResult(requestCode: Int, grantResults: IntArray) {
        if (requestCode != REQUEST_CODE) return
        pending?.success(grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED)
        pending = null
    }

    companion object {
        const val REQUEST_CODE = 7421
    }
}
