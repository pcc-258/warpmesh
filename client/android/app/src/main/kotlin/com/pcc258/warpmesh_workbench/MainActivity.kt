package com.pcc258.warpmesh_workbench

import android.content.ContentValues
import android.content.Intent
import android.net.Uri
import android.os.Environment
import android.provider.MediaStore
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private val channelName = "com.pcc258.warpmesh_workbench/updater"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                if (call.method == "saveDownload") {
                    val srcPath = call.argument<String>("path")
                    val displayName = call.argument<String>("name")
                    if (srcPath.isNullOrEmpty() || displayName.isNullOrEmpty()) {
                        result.error("bad_path", "source path or name is missing", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val src = File(srcPath)
                        if (!src.exists()) {
                            result.error("missing_file", "source file was not found", null)
                            return@setMethodCallHandler
                        }
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                            val mime = when {
                                displayName.endsWith(".txt", true) -> "text/plain"
                                displayName.endsWith(".png", true) -> "image/png"
                                displayName.endsWith(".jpg", true) || displayName.endsWith(".jpeg", true) -> "image/jpeg"
                                displayName.endsWith(".pdf", true) -> "application/pdf"
                                else -> "application/octet-stream"
                            }
                            val values = ContentValues().apply {
                                put(MediaStore.Downloads.DISPLAY_NAME, displayName)
                                put(MediaStore.Downloads.MIME_TYPE, mime)
                                put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS)
                                put(MediaStore.Downloads.IS_PENDING, 1)
                            }
                            val resolver = contentResolver
                            val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                            if (uri == null) {
                                result.error("save_failed", "could not create Downloads entry", null)
                                return@setMethodCallHandler
                            }
                            resolver.openOutputStream(uri)?.use { out -> src.inputStream().use { input -> input.copyTo(out) } }
                            values.clear()
                            values.put(MediaStore.Downloads.IS_PENDING, 0)
                            resolver.update(uri, values, null, null)
                            val publicDir = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
                            result.success("${publicDir.absolutePath}/$displayName")
                            return@setMethodCallHandler
                        }
                        val publicDir = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
                        publicDir.mkdirs()
                        val dest = File(publicDir, displayName)
                        src.copyTo(dest, overwrite = true)
                        result.success(dest.absolutePath)
                    } catch (error: Exception) {
                        result.error("save_failed", error.message ?: "Download save failed", null)
                    }
                    return@setMethodCallHandler
                }
                if (call.method == "abi") {
                    result.success(Build.SUPPORTED_ABIS.firstOrNull() ?: "arm64-v8a")
                    return@setMethodCallHandler
                }
                if (call.method != "installApk") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val path = call.argument<String>("path")
                if (path.isNullOrEmpty()) {
                    result.error("bad_path", "APK path is missing", null)
                    return@setMethodCallHandler
                }
                try {
                    val apk = File(path)
                    if (!apk.exists()) {
                        result.error("missing_file", "APK file was not found", null)
                        return@setMethodCallHandler
                    }
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                        !packageManager.canRequestPackageInstalls()
                    ) {
                        val settings = Intent(
                            Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                            Uri.parse("package:$packageName")
                        )
                        startActivity(settings)
                        result.success("permission")
                        return@setMethodCallHandler
                    }
                    val uri = FileProvider.getUriForFile(
                        this,
                        "$packageName.fileprovider",
                        apk
                    )
                    val install = Intent(Intent.ACTION_VIEW).apply {
                        setDataAndType(uri, "application/vnd.android.package-archive")
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    startActivity(install)
                    result.success("launched")
                } catch (error: Exception) {
                    result.error("install_failed", error.message ?: "APK install failed", null)
                }
            }
    }
}
