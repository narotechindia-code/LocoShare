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

        var cacheDirUsed: File? = null
        val resolved = mutableListOf<String>()
        for (uri in uris) {
            val direct = resolveRealPathFromUri(uri)
            if (direct != null && File(direct).let { it.exists() && it.canRead() }) {
                resolved.add(direct)
            } else {
                val outDir = cacheDirUsed ?: File(cacheDir, "shared_incoming").apply { mkdirs() }.also { cacheDirUsed = it }
                copyUriToCache(uri, outDir)?.let { resolved.add(it) }
            }
        }
        return resolved
    }

    private fun resolveRealPathFromUri(uri: Uri): String? {
        return try {
            if ("file".equals(uri.scheme, ignoreCase = true)) return uri.path
            if (!"content".equals(uri.scheme, ignoreCase = true)) return null
            if (android.provider.DocumentsContract.isDocumentUri(this, uri)) {
                val docId = android.provider.DocumentsContract.getDocumentId(uri)
                when (uri.authority) {
                    "com.android.externalstorage.documents" -> {
                        val parts = docId.split(":")
                        if (parts.size >= 2 && "primary".equals(parts[0], ignoreCase = true)) {
                            return "${android.os.Environment.getExternalStorageDirectory().absolutePath}/${parts[1]}"
                        }
                    }
                    "com.android.providers.downloads.documents" -> {
                        if (docId.startsWith("raw:")) return docId.removePrefix("raw:")
                        val numericId = docId.toLongOrNull()
                        if (numericId != null) {
                            val dlUri = android.content.ContentUris.withAppendedId(
                                Uri.parse("content://downloads/public_downloads"), numericId
                            )
                            queryDataColumn(dlUri)?.let { return it }
                        }
                    }
                    "com.android.providers.media.documents" -> {
                        val parts = docId.split(":")
                        if (parts.size >= 2) {
                            val base = when (parts[0]) {
                                "image" -> android.provider.MediaStore.Images.Media.EXTERNAL_CONTENT_URI
                                "video" -> android.provider.MediaStore.Video.Media.EXTERNAL_CONTENT_URI
                                "audio" -> android.provider.MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
                                else -> android.provider.MediaStore.Files.getContentUri("external")
                            }
                            queryDataColumn(base, "_id=?", arrayOf(parts[1]))?.let { return it }
                        }
                    }
                }
            }
            queryDataColumn(uri)
        } catch (_: Exception) {
            null
        }
    }

    @Suppress("DEPRECATION")
    private fun queryDataColumn(uri: Uri, selection: String? = null, selectionArgs: Array<String>? = null): String? {
        return try {
            contentResolver.query(uri, arrayOf(android.provider.MediaStore.MediaColumns.DATA), selection, selectionArgs, null)?.use { c ->
                val idx = c.getColumnIndex(android.provider.MediaStore.MediaColumns.DATA)
                if (idx >= 0 && c.moveToFirst()) c.getString(idx) else null
            }
        } catch (_: Exception) {
            null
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
