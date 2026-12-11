package com.narotech.locoshare.locoshare

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream

class MainActivity : FlutterActivity() {
    private val channelName = "com.narotech.locoshare/share_intent"
    private var methodChannel: MethodChannel? = null
    private var pendingSharedPaths: List<String> = emptyList()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
        methodChannel?.setMethodCallHandler { call, result ->
            if (call.method == "getInitialSharedFiles") {
                result.success(pendingSharedPaths)
                pendingSharedPaths = emptyList()
            } else {
                result.notImplemented()
            }
        }
        handleShareIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleShareIntent(intent)
    }

    private fun handleShareIntent(intent: Intent?) {
        if (intent == null) return
        val forwarded = intent.getStringArrayListExtra("EXTRA_SHARED_PATHS")
        if (forwarded != null && forwarded.isNotEmpty()) {
            if (methodChannel != null) {
                methodChannel?.invokeMethod("onSharedFiles", forwarded)
            } else {
                pendingSharedPaths = forwarded
            }
            return
        }
        val action = intent.action
        val uris = mutableListOf<Uri>()
        if (action == Intent.ACTION_SEND) {
            val uri = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                @Suppress("DEPRECATION")
                intent.getParcelableExtra(Intent.EXTRA_STREAM)
            }
            if (uri != null) uris.add(uri)
        } else if (action == Intent.ACTION_SEND_MULTIPLE) {
            val list = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                @Suppress("DEPRECATION")
                intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM)
            }
            if (list != null) uris.addAll(list)
        }

        if (uris.isEmpty()) return

        val resolved = mutableListOf<String>()
        val outDir = File(cacheDir, "shared_incoming").apply { mkdirs() }
        for (uri in uris) {
            copyUriToCache(uri, outDir)?.let { resolved.add(it) }
        }
        if (resolved.isEmpty()) return

        if (methodChannel != null) {
            methodChannel?.invokeMethod("onSharedFiles", resolved)
        } else {
            pendingSharedPaths = resolved
        }
    }

    private fun copyUriToCache(uri: Uri, outDir: File): String? {
        return try {
            var fileName = "shared_${System.currentTimeMillis()}"
            contentResolver.query(uri, null, null, null, null)?.use { cursor ->
                val nameIndex = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (nameIndex >= 0 && cursor.moveToFirst()) {
                    cursor.getString(nameIndex)?.let { fileName = it }
                }
            }
            val safeName = fileName.replace(Regex("[\\\\/:*?\"<>|]"), "_")
            val dest = File(outDir, safeName)
            contentResolver.openInputStream(uri)?.use { input ->
                FileOutputStream(dest).use { output ->
                    input.copyTo(output)
                }
            }
            dest.absolutePath
        } catch (_: Exception) {
            null
        }
    }
}
