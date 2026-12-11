package com.narotech.locoshare.locoshare

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.OpenableColumns
import android.widget.Toast
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream

class ShareProxyActivity : Activity() {
    private val channelName = "com.narotech.locoshare/share_intent"
    private var engine: FlutterEngine? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        val paths = extractSharedPaths(intent)
        if (paths.isEmpty()) {
            finish()
            return
        }

        Toast.makeText(this, "LocoShare: Preparing transfer...", Toast.LENGTH_SHORT).show()

        val flutterEngine = FlutterEngine(this)
        engine = flutterEngine

        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "getInitialSharedFiles" -> {
                    result.success(emptyList<String>())
                }
                "getHeadlessSharedFiles" -> {
                    result.success(paths)
                }
                "headlessDone" -> {
                    val msg = call.arguments as? String ?: "Transfer complete"
                    runOnUiThread {
                        Toast.makeText(applicationContext, msg, Toast.LENGTH_LONG).show()
                        cleanupAndFinish()
                    }
                    result.success(null)
                }
                "openMainWithFiles" -> {
                    val forward = Intent(this, MainActivity::class.java).apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                        putStringArrayListExtra("EXTRA_SHARED_PATHS", ArrayList(paths))
                    }
                    startActivity(forward)
                    runOnUiThread { cleanupAndFinish() }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        val bundlePath = FlutterInjector.instance().flutterLoader().findAppBundlePath()
        flutterEngine.dartExecutor.executeDartEntrypoint(
            DartExecutor.DartEntrypoint(bundlePath, "main")
        )
    }

    private fun cleanupAndFinish() {
        engine?.destroy()
        engine = null
        finish()
    }

    override fun onDestroy() {
        engine?.destroy()
        engine = null
        super.onDestroy()
    }

    private fun extractSharedPaths(intent: Intent?): List<String> {
        if (intent == null) return emptyList()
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
        if (uris.isEmpty()) return emptyList()

        val outDir = File(cacheDir, "shared_incoming").apply { mkdirs() }
        val resolved = mutableListOf<String>()
        for (uri in uris) {
            copyUriToCache(uri, outDir)?.let { resolved.add(it) }
        }
        return resolved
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
