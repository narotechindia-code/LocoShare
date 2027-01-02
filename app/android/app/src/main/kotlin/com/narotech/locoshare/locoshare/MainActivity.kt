package com.narotech.locoshare.locoshare

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.app.KeyguardManager
import android.content.BroadcastReceiver
import android.content.ClipData
import android.content.ClipboardManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.database.ContentObserver
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Point
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.view.Display
import android.view.Surface
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.ImageReader
import android.media.MediaRecorder
import android.media.MediaScannerConnection
import android.media.Ringtone
import android.media.RingtoneManager
import android.media.ThumbnailUtils
import android.webkit.MimeTypeMap
import android.net.wifi.WifiManager
import android.os.Bundle
import android.util.Base64
import android.view.KeyEvent
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.provider.Settings
import android.app.DownloadManager
import android.service.notification.NotificationListenerService
import android.telecom.TelecomManager
import android.util.Size
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import kotlin.concurrent.thread

class MainActivity : FlutterActivity() {
    private val channelName = "com.narotech.locoshare/share_intent"
    private val liveMediaChannelName = "com.narotech.locoshare/live_media"
    private val permChannelName = "com.narotech.locoshare/permissions"

    private var methodChannel: MethodChannel? = null
    private var liveMediaChannel: MethodChannel? = null
    private var permChannel: MethodChannel? = null
    private var pendingSharedPaths: List<String> = emptyList()

    // Screen Mirror (MediaProjection)
    private val reqScreenCapture = 9101
    private val reqRuntimePerms = 9102
    private val reqPickZeroCache = 9103
    private var pendingScreenResult: MethodChannel.Result? = null
    private var pendingPermResult: MethodChannel.Result? = null
    private var pendingPickResult: MethodChannel.Result? = null
    private val uriStreamMap = java.util.concurrent.ConcurrentHashMap<Int, java.io.InputStream>()
    private val uriStreamSeq = java.util.concurrent.atomic.AtomicInteger(1)
    private var mediaProjection: MediaProjection? = null
    private var virtualDisplay: VirtualDisplay? = null
    private var imageReader: ImageReader? = null
    private var screenThread: android.os.HandlerThread? = null
    private var lastFrameMs = 0L
    private var lastScreenError: String? = null
    private var reusableScreenBmp: Bitmap? = null
    private var reusableCropBmp: Bitmap? = null
    private val reusableJpegOut = ByteArrayOutputStream(96 * 1024)
    private var displayListener: DisplayManager.DisplayListener? = null
    private var lockReceiver: BroadcastReceiver? = null
    @Volatile private var mirrorWidth = 0
    @Volatile private var mirrorHeight = 0
    @Volatile private var mirrorMaxFps = 60
    @Volatile private var mirrorMaxRes = 720
    @Volatile private var mirrorLocked = false
    @Volatile private var mirrorResizing = false
    @Volatile private var lastOrientCheckMs = 0L
    @Volatile private var mirrorSending = false

    // Screenshot detector (MediaStore ContentObserver)
    private var screenshotObserver: ContentObserver? = null
    @Volatile private var lastScreenshotId = -1L
    @Volatile private var lastScreenshotTimeMs = 0L

    // Multicast lock for reliable Mobile-to-Mobile UDP LAN discovery
    private var multicastLock: WifiManager.MulticastLock? = null

    private fun isKeepAliveEnabled(): Boolean {
        val prefs = getSharedPreferences("locoshare_prefs", Context.MODE_PRIVATE)
        return prefs.getBoolean("keep_alive_enabled", true)
    }

    private fun setKeepAlivePref(enabled: Boolean) {
        val prefs = getSharedPreferences("locoshare_prefs", Context.MODE_PRIVATE)
        prefs.edit().putBoolean("keep_alive_enabled", enabled).apply()
    }

    private fun releaseMulticastLock() {
        try {
            if (multicastLock?.isHeld == true) multicastLock?.release()
        } catch (_: Exception) {}
    }

    private fun scanMediaFileForGallery(rawPath: String, mainHandler: Handler, result: MethodChannel.Result) {
        try {
            val file = File(rawPath)
            if (!file.exists()) {
                mainHandler.post { result.success(false) }
                return
            }
            val ext = file.extension.lowercase()
            val mime = MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext)
                ?: when (ext) {
                    "jpg", "jpeg" -> "image/jpeg"
                    "png" -> "image/png"
                    "webp" -> "image/webp"
                    "gif" -> "image/gif"
                    "heic", "heif" -> "image/heif"
                    "mp4", "m4v" -> "video/mp4"
                    "mkv" -> "video/x-matroska"
                    "mov" -> "video/quicktime"
                    "webm" -> "video/webm"
                    "mp3" -> "audio/mpeg"
                    "m4a" -> "audio/mp4"
                    "wav" -> "audio/wav"
                    "pdf" -> "application/pdf"
                    else -> null
                }
            val mimes = if (mime != null) arrayOf(mime) else null
            var replied = false
            MediaScannerConnection.scanFile(
                applicationContext,
                arrayOf(file.absolutePath),
                mimes
            ) { _, uri ->
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
                    try {
                        @Suppress("DEPRECATION")
                        sendBroadcast(Intent(Intent.ACTION_MEDIA_SCANNER_SCAN_FILE, Uri.fromFile(file)))
                    } catch (_: Exception) {}
                }
                if (!replied) {
                    replied = true
                    mainHandler.post { result.success(uri != null) }
                }
            }
            mainHandler.postDelayed({
                if (!replied) {
                    replied = true
                    result.success(true)
                }
            }, 3000L)
        } catch (_: Exception) {
            mainHandler.post { result.success(false) }
        }
    }

    // Transfer locks for uninterrupted 250GB+ high-speed Wi-Fi transfers
    private var transferWakeLock: PowerManager.WakeLock? = null
    private var transferWifiLock: WifiManager.WifiLock? = null
    private var activeTransferLockCount = 0

    // Voice Call Audio (16kHz 16-bit mono PCM)
    @Volatile private var audioRunning = false
    private var audioRecord: AudioRecord? = null
    private var audioTrack: AudioTrack? = null
    private var prevAudioMode: Int? = null
    private var prevSpeakerphoneOn: Boolean? = null
    private var activeRingtone: Ringtone? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val mainHandler = Handler(Looper.getMainLooper())

        methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
        methodChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "getInitialSharedFiles" -> {
                    result.success(pendingSharedPaths)
                    pendingSharedPaths = emptyList()
                }
                "getHeadlessSharedFiles" -> result.success(emptyList<String>())
                else -> result.notImplemented()
            }
        }

        liveMediaChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, liveMediaChannelName)
        liveMediaChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "startScreenCapture" -> {
                    val args = call.arguments as? Map<*, *>
                    mirrorMaxFps = ((args?.get("maxFps") as? Number)?.toInt() ?: 60).coerceIn(15, 120)
                    mirrorMaxRes = (args?.get("maxRes") as? Number)?.toInt() ?: 720
                    if (ScreenCaptureService.isRunning && mediaProjection != null) {
                        result.success(true)
                    } else {
                        val mgr = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
                        pendingScreenResult = result
                        try {
                            startActivity(Intent(this, MainActivity::class.java).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT)
                            })
                        } catch (_: Exception) {}
                        mainHandler.postDelayed({
                            try {
                                startActivityForResult(mgr.createScreenCaptureIntent(), reqScreenCapture)
                            } catch (e: Exception) {
                                lastScreenError = e.message ?: "Failed to open screen capture prompt"
                                pendingScreenResult = null
                                result.success(false)
                            }
                        }, 180)
                    }
                }
                "getLastScreenCaptureError" -> {
                    result.success(lastScreenError)
                }
                "replyToNotification" -> {
                    val args = call.arguments as? Map<*, *>
                    val notifKey = args?.get("notifKey") as? String ?: ""
                    val replyText = args?.get("replyText") as? String ?: ""
                    val (ok, err) = LocoNotificationListenerService.sendReplyWithReason(this, notifKey, replyText)
                    result.success(mapOf("ok" to ok, "error" to err))
                }
                "getActiveNotifications" -> {
                    thread(isDaemon = true) {
                        val list = LocoNotificationListenerService.getActivePayloads()
                        mainHandler.post { result.success(list) }
                    }
                }
                "dismissNotification" -> {
                    val key = call.arguments as? String ?: ""
                    result.success(LocoNotificationListenerService.cancelNotificationByKey(key))
                }
                "getDeviceStatus" -> {
                    thread(isDaemon = true) {
                        val status = collectDeviceStatus()
                        mainHandler.post { result.success(status) }
                    }
                }
                "setRingerMode" -> {
                    val mode = call.arguments as? String ?: "normal"
                    result.success(applyRingerMode(mode))
                }
                "setCallSpeakerphone" -> {
                    val on = call.arguments as? Boolean ?: true
                    result.success(applySpeakerphone(on))
                }
                "openSystemPanel" -> {
                    val panel = call.arguments as? String ?: "internet"
                    result.success(openSystemSettingsPanel(panel))
                }
                "clearTempShareCache" -> {
                    val paths = (call.arguments as? List<*>)?.mapNotNull { it as? String }
                    thread(isDaemon = true) {
                        try {
                            val roots = listOf(File(cacheDir, "shared_incoming"), File(cacheDir, "file_picker"))
                            if (paths != null && paths.isNotEmpty()) {
                                for (pStr in paths) {
                                    val f = File(pStr)
                                    val canon = try { f.canonicalPath } catch (_: Exception) { f.absolutePath }
                                    if (roots.any { r ->
                                            val rCanon = try { r.canonicalPath } catch (_: Exception) { r.absolutePath }
                                            canon.startsWith(rCanon)
                                        }) {
                                        try { f.delete() } catch (_: Exception) {}
                                    }
                                }
                            } else {
                                for (dir in roots) {
                                    if (dir.exists()) {
                                        try { dir.deleteRecursively() } catch (_: Exception) {}
                                    }
                                }
                            }
                        } catch (_: Exception) {}
                        mainHandler.post { result.success(true) }
                    }
                }
                "pickFilesZeroCache" -> {
                    if (pendingPickResult != null) {
                        result.error("BUSY", "File picker already open", null)
                    } else {
                        pendingPickResult = result
                        try {
                            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                                addCategory(Intent.CATEGORY_OPENABLE)
                                type = "*/*"
                                putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
                            }
                            @Suppress("DEPRECATION")
                            startActivityForResult(intent, reqPickZeroCache)
                        } catch (e: Exception) {
                            pendingPickResult = null
                            result.error("PICK_FAILED", e.message, null)
                        }
                    }
                }
                "openContentUriStream" -> {
                    val uriStr = call.arguments as? String ?: ""
                    thread(isDaemon = true) {
                        val handle = try {
                            val uri = Uri.parse(uriStr)
                            val stream = contentResolver.openInputStream(uri)
                            if (stream == null) {
                                -1
                            } else {
                                val id = uriStreamSeq.getAndIncrement()
                                uriStreamMap[id] = java.io.BufferedInputStream(stream, 2 * 1024 * 1024)
                                id
                            }
                        } catch (_: Exception) {
                            -1
                        }
                        mainHandler.post { result.success(handle) }
                    }
                }
                "readContentUriChunk" -> {
                    val args = call.arguments as? Map<*, *>
                    val handle = (args?.get("handle") as? Number)?.toInt() ?: -1
                    val maxBytes = ((args?.get("maxBytes") as? Number)?.toInt() ?: (2 * 1024 * 1024)).coerceIn(65536, 4 * 1024 * 1024)
                    thread(isDaemon = true) {
                        val stream = uriStreamMap[handle]
                        val bytes: ByteArray? = if (stream == null) {
                            null
                        } else {
                            try {
                                val buf = ByteArray(maxBytes)
                                var offset = 0
                                while (offset < maxBytes) {
                                    val n = stream.read(buf, offset, maxBytes - offset)
                                    if (n < 0) break
                                    offset += n
                                }
                                if (offset == 0) ByteArray(0)
                                else if (offset == buf.size) buf
                                else buf.copyOf(offset)
                            } catch (_: Exception) {
                                null
                            }
                        }
                        mainHandler.post { result.success(bytes) }
                    }
                }
                "closeContentUriStream" -> {
                    val handle = (call.arguments as? Number)?.toInt() ?: -1
                    thread(isDaemon = true) {
                        val stream = uriStreamMap.remove(handle)
                        try { stream?.close() } catch (_: Exception) {}
                        mainHandler.post { result.success(true) }
                    }
                }
                "openFolder" -> {
                    val path = call.arguments as? String ?: ""
                    result.success(openFolderSafely(path))
                }
                "stopScreenCapture" -> {
                    stopScreenMirror()
                    result.success(null)
                }
                "startCallAudio" -> {
                    startPcmAudio()
                    result.success(null)
                }
                "stopCallAudio" -> {
                    stopPcmAudio()
                    result.success(null)
                }
                "playCallAudio" -> {
                    val bytes = call.arguments as? ByteArray
                    if (bytes != null && audioRunning) {
                        audioTrack?.write(bytes, 0, bytes.size)
                    }
                    result.success(null)
                }
                "answerPhoneCall" -> {
                    result.success(answerRingingPhoneCall())
                }
                "endPhoneCall" -> {
                    result.success(endCurrentPhoneCall())
                }
                "dialPhoneNumber" -> {
                    val number = call.arguments as? String ?: ""
                    result.success(dialPhoneNumber(number))
                }
                "startIncomingRingtone" -> {
                    startIncomingRingtone()
                    result.success(true)
                }
                "stopIncomingRingtone" -> {
                    stopIncomingRingtone()
                    result.success(true)
                }
                "setKeepAliveEnabled" -> {
                    val enabled = call.arguments as? Boolean ?: true
                    setKeepAlivePref(enabled)
                    if (enabled) {
                        LocoKeepAliveService.stopAfterTransfer = false
                        acquireMulticastLock()
                        LocoKeepAliveService.start(this)
                    } else if (!LocoKeepAliveService.transferActive) {
                        LocoKeepAliveService.stop(this)
                        releaseMulticastLock()
                    }
                    result.success(true)
                }
                "scanMediaFile" -> {
                    val path = call.arguments as? String
                    if (path.isNullOrEmpty()) {
                        result.success(false)
                    } else {
                        scanMediaFileForGallery(path, mainHandler, result)
                    }
                }
                "getPdfPageCount" -> {
                    val path = call.arguments as? String ?: ""
                    thread(name = "loco-pdf-count") {
                        var pfd: ParcelFileDescriptor? = null
                        var renderer: PdfRenderer? = null
                        val count = try {
                            val file = File(path)
                            if (file.exists()) {
                                pfd = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
                                renderer = PdfRenderer(pfd)
                                renderer.pageCount
                            } else 0
                        } catch (_: Exception) {
                            0
                        } finally {
                            try { renderer?.close() } catch (_: Exception) {}
                            try { pfd?.close() } catch (_: Exception) {}
                        }
                        mainHandler.post { result.success(count) }
                    }
                }
                "renderPdfPage" -> {
                    val args = call.arguments as? Map<*, *>
                    val path = (args?.get("path") as? String) ?: ""
                    val pageIndex = (args?.get("page") as? Number)?.toInt() ?: 0
                    val maxWidth = ((args?.get("maxWidth") as? Number)?.toInt() ?: 1200).coerceIn(320, 1800)
                    thread(name = "loco-pdf-render") {
                        var pfd: ParcelFileDescriptor? = null
                        var renderer: PdfRenderer? = null
                        var page: PdfRenderer.Page? = null
                        var bmp: Bitmap? = null
                        val bytes: ByteArray? = try {
                            val file = File(path)
                            if (!file.exists()) null
                            else {
                                pfd = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
                                renderer = PdfRenderer(pfd)
                                if (pageIndex < 0 || pageIndex >= renderer.pageCount) null
                                else {
                                    page = renderer.openPage(pageIndex)
                                    val srcW = page.width.coerceAtLeast(1)
                                    val srcH = page.height.coerceAtLeast(1)
                                    val scale = maxWidth.toFloat() / srcW.toFloat()
                                    val outW = maxWidth
                                    val outH = (srcH * scale).toInt().coerceIn(1, 3200)
                                    bmp = Bitmap.createBitmap(outW, outH, Bitmap.Config.ARGB_8888)
                                    bmp.eraseColor(Color.WHITE)
                                    page.render(bmp, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                                    val out = ByteArrayOutputStream(64 * 1024)
                                    bmp.compress(Bitmap.CompressFormat.JPEG, 92, out)
                                    out.toByteArray()
                                }
                            }
                        } catch (_: Exception) {
                            null
                        } finally {
                            try { page?.close() } catch (_: Exception) {}
                            try { renderer?.close() } catch (_: Exception) {}
                            try { pfd?.close() } catch (_: Exception) {}
                            try { bmp?.recycle() } catch (_: Exception) {}
                        }
                        mainHandler.post { result.success(bytes) }
                    }
                }
                "dispatchRemoteInput" -> {
                    val args = call.arguments as? Map<*, *>
                    val kind = (args?.get("inputKind") as? String) ?: ""
                    val ok = when (kind) {
                        "gesture" -> {
                            val x1 = (args?.get("x1") as? Number)?.toDouble() ?: 0.5
                            val y1 = (args?.get("y1") as? Number)?.toDouble() ?: 0.5
                            val x2 = (args?.get("x2") as? Number)?.toDouble() ?: x1
                            val y2 = (args?.get("y2") as? Number)?.toDouble() ?: y1
                            val dur = (args?.get("dur") as? Number)?.toLong() ?: 65L
                            LocoRemoteControlService.dispatchGestureAtomic(x1, y1, x2, y2, dur)
                        }
                        "mouse" -> {
                            val x = (args?.get("x") as? Number)?.toDouble() ?: 0.5
                            val y = (args?.get("y") as? Number)?.toDouble() ?: 0.5
                            val action = (args?.get("action") as? String) ?: ""
                            LocoRemoteControlService.dispatchMouse(x, y, action)
                        }
                        "nav" -> {
                            val action = (args?.get("action") as? String) ?: ""
                            LocoRemoteControlService.dispatchNav(action)
                        }
                        "key" -> {
                            val vk = (args?.get("vk") as? Number)?.toInt() ?: 0
                            val ch = (args?.get("char") as? String) ?: ""
                            LocoRemoteControlService.dispatchKey(vk, ch)
                        }
                        else -> false
                    }
                    result.success(mapOf("ok" to ok, "error" to LocoRemoteControlService.lastError))
                }
                "getMediaThumbnail" -> {
                    val args = call.arguments as? Map<*, *>
                    val path = args?.get("path") as? String
                    val isVideo = args?.get("isVideo") as? Boolean ?: false
                    if (path.isNullOrEmpty()) {
                        result.success(null)
                    } else {
                        thread(isDaemon = true) {
                            val bytes = extractMediaThumbnail(path, isVideo)
                            mainHandler.post { result.success(bytes) }
                        }
                    }
                }
                "listMediaStoreFiles" -> {
                    val args = call.arguments as? Map<*, *>
                    val category = (args?.get("category") as? String) ?: "Recent"
                    val limit = (args?.get("limit") as? Int) ?: 160
                    val includeHidden = (args?.get("includeHidden") as? Boolean) ?: false
                    thread(isDaemon = true) {
                        val items = queryMediaStoreFiles(category, limit, includeHidden)
                        mainHandler.post { result.success(items) }
                    }
                }
                "acquireTransferLocks" -> {
                    acquireTransferLocks()
                    result.success(true)
                }
                "releaseTransferLocks" -> {
                    releaseTransferLocks()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }

        try {
            val cm = getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
            cm?.addPrimaryClipChangedListener {
                try {
                    val clip = cm.primaryClip
                    if (clip != null && clip.itemCount > 0) {
                        val txt = clip.getItemAt(0).coerceToText(this)?.toString()
                        if (!txt.isNullOrEmpty()) {
                            mainHandler.post {
                                liveMediaChannel?.invokeMethod("onAndroidClipboardChanged", txt)
                            }
                        }
                    }
                } catch (_: Exception) {}
            }
        } catch (_: Exception) {}

        permChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, permChannelName)
        permChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "getPermissionStatus" -> result.success(queryRealPermissions())
                "requestAllRuntimePermissions" -> {
                    val needed = mutableListOf(
                        Manifest.permission.RECORD_AUDIO,
                        Manifest.permission.READ_PHONE_STATE,
                        Manifest.permission.READ_CALL_LOG,
                        Manifest.permission.CALL_PHONE,
                        Manifest.permission.CAMERA
                    )
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        needed.add(Manifest.permission.ANSWER_PHONE_CALLS)
                    }
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        needed.add(Manifest.permission.POST_NOTIFICATIONS)
                        needed.add(Manifest.permission.NEARBY_WIFI_DEVICES)
                    } else {
                        needed.add(Manifest.permission.ACCESS_FINE_LOCATION)
                    }
                    val missing = needed.filter {
                        ContextCompat.checkSelfPermission(this, it) != PackageManager.PERMISSION_GRANTED
                    }
                    if (missing.isEmpty()) {
                        result.success(queryRealPermissions())
                    } else {
                        pendingPermResult = result
                        ActivityCompat.requestPermissions(this, missing.toTypedArray(), reqRuntimePerms)
                    }
                }
                "openAllFilesSettings" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                        try {
                            startActivity(
                                Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION).apply {
                                    data = Uri.parse("package:$packageName")
                                }
                            )
                        } catch (_: Exception) {
                            startActivity(Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION))
                        }
                    }
                    result.success(null)
                }
                "openNotificationListenerSettings" -> {
                    startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
                    result.success(null)
                }
                "openBatterySettings" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        try {
                            @SuppressLint("BatteryLife")
                            val i = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS).apply {
                                data = Uri.parse("package:$packageName")
                            }
                            startActivity(i)
                        } catch (_: Exception) {
                            startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
                        }
                    }
                    result.success(null)
                }
                "openAccessibilitySettings" -> {
                    try {
                        startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
                    } catch (_: Exception) {}
                    result.success(null)
                }
                "canInstallPackages" -> {
                    val allowed = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        packageManager.canRequestPackageInstalls()
                    } else true
                    result.success(allowed)
                }
                "openInstallUnknownAppsSettings" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        try {
                            startActivity(
                                Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES).apply {
                                    data = Uri.parse("package:$packageName")
                                }
                            )
                        } catch (_: Exception) {
                            startActivity(Intent(Settings.ACTION_SECURITY_SETTINGS))
                        }
                    }
                    result.success(null)
                }
                "installApk" -> {
                    val path = (call.arguments as? Map<*, *>)?.get("path") as? String
                    if (path.isNullOrEmpty()) {
                        result.success(mapOf("ok" to false, "error" to "APK path is empty."))
                    } else {
                        result.success(launchApkInstaller(path))
                    }
                }
                else -> result.notImplemented()
            }
        }

        // Wire Android Notification Listener & Call Receiver callbacks
        val notifCb: (Map<String, Any>) -> Unit = { payload ->
            mainHandler.post {
                liveMediaChannel?.invokeMethod("onSystemNotification", payload)
            }
        }
        LocoNotificationListenerService.onNotificationPostedCallback = notifCb
        LocoNotificationListenerService.onNotificationRemovedCallback = { key ->
            mainHandler.post {
                liveMediaChannel?.invokeMethod("onSystemNotificationRemoved", key)
            }
        }
        LocoNotificationListenerService.drainPending(notifCb)
        rebindNotificationListenerIfGranted()
        registerScreenshotObserver(mainHandler)
        if (isKeepAliveEnabled()) {
            acquireMulticastLock()
            LocoKeepAliveService.start(this)
        } else {
            LocoKeepAliveService.stop(this)
            releaseMulticastLock()
        }
        LocoCallReceiver.onPhoneStateCallback = { state, number ->
            mainHandler.post {
                liveMediaChannel?.invokeMethod(
                    "onPhoneCallState",
                    mapOf("state" to state, "number" to number)
                )
            }
        }

        handleShareIntent(intent)
    }

    override fun onResume() {
        super.onResume()
        rebindNotificationListenerIfGranted()
        LocoNotificationListenerService.onNotificationPostedCallback?.let { cb ->
            LocoNotificationListenerService.drainPending(cb)
        }
    }

    override fun onStop() {
        super.onStop()
        // Do NOT kill the service or network locks on minimize / screen-off.
        // Background stop only happens when the app is actually closed (onTaskRemoved / onDestroy)
        // AND no file transfer is currently running.
    }

    private fun rebindNotificationListenerIfGranted() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            val enabledListeners = Settings.Secure.getString(contentResolver, "enabled_notification_listeners") ?: ""
            val nlComponent = ComponentName(this, LocoNotificationListenerService::class.java)
            if (enabledListeners.contains(nlComponent.flattenToString()) || enabledListeners.contains(packageName)) {
                try {
                    NotificationListenerService.requestRebind(nlComponent)
                } catch (_: Exception) {}
            }
        }
    }

    private fun queryRealPermissions(): Map<String, Boolean> {
        val allFiles = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            Environment.isExternalStorageManager()
        } else {
            ContextCompat.checkSelfPermission(this, Manifest.permission.READ_EXTERNAL_STORAGE) == PackageManager.PERMISSION_GRANTED
        }

        val enabledListeners = Settings.Secure.getString(contentResolver, "enabled_notification_listeners") ?: ""
        val nlComponent = ComponentName(this, LocoNotificationListenerService::class.java).flattenToString()
        val notifListener = enabledListeners.contains(nlComponent) || enabledListeners.contains(packageName)

        val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
        val batteryExempt = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            pm?.isIgnoringBatteryOptimizations(packageName) == true
        } else true

        val notifications = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
        } else true

        val nearby = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            ContextCompat.checkSelfPermission(this, Manifest.permission.NEARBY_WIFI_DEVICES) == PackageManager.PERMISSION_GRANTED
        } else true

        val mic = ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
        val phone = ContextCompat.checkSelfPermission(this, Manifest.permission.READ_PHONE_STATE) == PackageManager.PERMISSION_GRANTED
        val answerCalls = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            ContextCompat.checkSelfPermission(this, Manifest.permission.ANSWER_PHONE_CALLS) == PackageManager.PERMISSION_GRANTED
        } else true
        val callPhone = ContextCompat.checkSelfPermission(this, Manifest.permission.CALL_PHONE) == PackageManager.PERMISSION_GRANTED
        val callLog = ContextCompat.checkSelfPermission(this, Manifest.permission.READ_CALL_LOG) == PackageManager.PERMISSION_GRANTED
        val camera = ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED
        val remoteControl = isRemoteAccessibilityEnabled()

        return mapOf(
            "allFiles" to allFiles,
            "notificationListener" to notifListener,
            "notificationListenerConnected" to LocoNotificationListenerService.isConnected,
            "batteryOptimization" to batteryExempt,
            "notifications" to notifications,
            "nearbyWifi" to nearby,
            "microphone" to mic,
            "phone" to phone,
            "answerPhoneCalls" to answerCalls,
            "callPhone" to callPhone,
            "callLog" to callLog,
            "camera" to camera,
            "remoteControl" to remoteControl
        )
    }

    @SuppressLint("MissingPermission")
    private fun answerRingingPhoneCall(): Boolean {
        // 1. Primary (Android 12-15 & Vivo/FuntouchOS compatible without Default Dialer):
        // Trigger the active incoming call notification's Answer PendingIntent.
        val answerIntent = LocoNotificationListenerService.activeAnswerIntent
        if (answerIntent != null) {
            try {
                answerIntent.send()
                LocoNotificationListenerService.activeAnswerIntent = null
                return true
            } catch (_: Exception) {
                LocoNotificationListenerService.activeAnswerIntent = null
            }
        }
        // 2. Secondary: TelecomManager (requires ANSWER_PHONE_CALLS and may be blocked by OEM).
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            if (ContextCompat.checkSelfPermission(this, Manifest.permission.ANSWER_PHONE_CALLS) == PackageManager.PERMISSION_GRANTED) {
                try {
                    val tm = getSystemService(Context.TELECOM_SERVICE) as? TelecomManager
                    @Suppress("DEPRECATION")
                    tm?.acceptRingingCall()
                    return true
                } catch (_: Exception) {}
            }
        }
        // 3. Tertiary fallback: Dispatch headset hook media key event.
        return try {
            val am = getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return false
            am.dispatchMediaKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_HEADSETHOOK))
            am.dispatchMediaKeyEvent(KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_HEADSETHOOK))
            true
        } catch (_: Exception) {
            false
        }
    }

    @SuppressLint("MissingPermission")
    private fun endCurrentPhoneCall(): Boolean {
        // 1. Primary: Trigger the active incoming call notification's Decline PendingIntent.
        val declineIntent = LocoNotificationListenerService.activeDeclineIntent
        if (declineIntent != null) {
            try {
                declineIntent.send()
                LocoNotificationListenerService.activeDeclineIntent = null
                return true
            } catch (_: Exception) {
                LocoNotificationListenerService.activeDeclineIntent = null
            }
        }
        // 2. Secondary: TelecomManager.endCall() (API 28+).
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            if (ContextCompat.checkSelfPermission(this, Manifest.permission.ANSWER_PHONE_CALLS) == PackageManager.PERMISSION_GRANTED) {
                try {
                    val tm = getSystemService(Context.TELECOM_SERVICE) as? TelecomManager
                    @Suppress("DEPRECATION")
                    return tm?.endCall() == true
                } catch (_: Exception) {}
            }
        }
        return false
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == reqRuntimePerms) {
            val res = pendingPermResult
            pendingPermResult = null
            res?.success(queryRealPermissions())
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == reqPickZeroCache) {
            val res = pendingPickResult
            pendingPickResult = null
            if (res == null) return
            if (resultCode != Activity.RESULT_OK || data == null) {
                res.success(emptyList<Map<String, Any>>())
                return
            }
            thread(isDaemon = true) {
                val uris = mutableListOf<Uri>()
                val clip = data.clipData
                if (clip != null) {
                    for (i in 0 until clip.itemCount) {
                        clip.getItemAt(i)?.uri?.let { uris.add(it) }
                    }
                } else {
                    data.data?.let { uris.add(it) }
                }
                val out = mutableListOf<Map<String, Any>>()
                for (uri in uris) {
                    try {
                        contentResolver.takePersistableUriPermission(
                            uri,
                            Intent.FLAG_GRANT_READ_URI_PERMISSION
                        )
                    } catch (_: Exception) {}
                    var name = "file_${System.currentTimeMillis()}"
                    var size = 0L
                    try {
                        contentResolver.query(
                            uri,
                            arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE),
                            null,
                            null,
                            null
                        )?.use { c ->
                            if (c.moveToFirst()) {
                                val ni = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                                val si = c.getColumnIndex(OpenableColumns.SIZE)
                                if (ni >= 0) c.getString(ni)?.let { name = it }
                                if (si >= 0 && !c.isNull(si)) size = c.getLong(si)
                            }
                        }
                    } catch (_: Exception) {}
                    val directPath = resolveRealPathFromUri(uri)
                    val usablePath = if (directPath != null && File(directPath).let { it.exists() && it.canRead() }) {
                        if (size <= 0L) size = File(directPath).length()
                        directPath
                    } else {
                        // Stream directly from content:// URI — ZERO bytes written to cacheDir!
                        uri.toString()
                    }
                    out.add(
                        mapOf<String, Any>(
                            "name" to name,
                            "size" to size,
                            "path" to usablePath
                        )
                    )
                }
                Handler(Looper.getMainLooper()).post { res.success(out) }
            }
            return
        }
        if (requestCode == reqScreenCapture) {
            val res = pendingScreenResult
            pendingScreenResult = null
            if (resultCode == Activity.RESULT_OK && data != null) {
                lastScreenError = null
                val handler = Handler(Looper.getMainLooper())
                var handled = false
                fun finishOnce(ok: Boolean, err: String?) {
                    if (handled) return
                    handled = true
                    ScreenCaptureService.onStartedCallback = null
                    lastScreenError = err
                    res?.success(ok)
                }

                ScreenCaptureService.onStartedCallback = { projection, err ->
                    handler.post {
                        if (projection == null) {
                            stopScreenMirror()
                            finishOnce(false, err ?: "Screen capture foreground service failed")
                            return@post
                        }
                        try {
                            startScreenMirrorWithProjection(projection)
                            finishOnce(true, null)
                        } catch (e: Exception) {
                            stopScreenMirror()
                            finishOnce(false, e.message ?: e.javaClass.simpleName)
                        }
                    }
                }

                try {
                    val svcIntent = Intent(this, ScreenCaptureService::class.java).apply {
                        putExtra(ScreenCaptureService.EXTRA_RESULT_CODE, resultCode)
                        putExtra(ScreenCaptureService.EXTRA_RESULT_DATA, data)
                    }
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        startForegroundService(svcIntent)
                    } else {
                        startService(svcIntent)
                    }
                } catch (e: Exception) {
                    finishOnce(false, e.message ?: "Could not start screen capture service")
                    return
                }

                handler.postDelayed({
                    if (!handled) {
                        val proj = ScreenCaptureService.activeProjection
                        if (proj != null) {
                            try {
                                startScreenMirrorWithProjection(proj)
                                finishOnce(true, null)
                            } catch (e: Exception) {
                                stopScreenMirror()
                                finishOnce(false, e.message ?: e.javaClass.simpleName)
                            }
                        } else {
                            finishOnce(false, ScreenCaptureService.lastError ?: "Timed out starting screen projection")
                        }
                    }
                }, 3000)
            } else {
                lastScreenError = "Permission cancelled or denied on phone"
                res?.success(false)
            }
        }
    }

    private fun isPhoneLockedNow(): Boolean {
        return try {
            val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
            val km = getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
            val screenOff = pm != null && !pm.isInteractive
            val keyguard = km != null && km.isKeyguardLocked
            screenOff || keyguard
        } catch (_: Exception) {
            false
        }
    }

    private fun computeMirrorSize(): Pair<Int, Int> {
        // Read GLOBAL physical default display (NOT Activity bounds!) so fullscreen
        // landscape games like BGMI are detected accurately even when LocoShare is in background.
        val dm = getSystemService(Context.DISPLAY_SERVICE) as? DisplayManager
        val display = dm?.getDisplay(Display.DEFAULT_DISPLAY)
        val pt = Point()
        var rot = Surface.ROTATION_0
        if (display != null) {
            @Suppress("DEPRECATION")
            display.getRealSize(pt)
            rot = display.rotation
        } else {
            val m = resources.displayMetrics
            pt.x = m.widthPixels
            pt.y = m.heightPixels
        }
        var rawW = pt.x.coerceAtLeast(1)
        var rawH = pt.y.coerceAtLeast(1)
        // Cross-check with global display rotation & WindowMetrics so landscape games
        // are detected accurately on Android 12–15 even when LocoShare is backgrounded.
        val rotIsLandscape = (rot == Surface.ROTATION_90 || rot == Surface.ROTATION_270)
        val cfgLandscape = resources.configuration.orientation == android.content.res.Configuration.ORIENTATION_LANDSCAPE
        val effectiveLandscape = rotIsLandscape || (cfgLandscape && display == null)
        if (effectiveLandscape && rawW < rawH) {
            val tmp = rawW; rawW = rawH; rawH = tmp
        } else if (!effectiveLandscape && rawW > rawH) {
            val tmp = rawW; rawW = rawH; rawH = tmp
        }

        val isLand = rawW > rawH
        val targetShort = when (mirrorMaxRes) {
            480 -> 480
            720 -> 720
            1080 -> 1080
            else -> minOf(rawW, rawH).coerceAtMost(1440) // native max
        }
        val rawShort = minOf(rawW, rawH).coerceAtLeast(1)
        val scale = (targetShort.toDouble() / rawShort.toDouble()).coerceAtMost(1.0)
        var w = ((rawW * scale).toInt().coerceAtLeast(2) / 2) * 2
        var h = ((rawH * scale).toInt().coerceAtLeast(2) / 2) * 2
        if (isLand && w < h) { val t = w; w = h; h = t }
        return Pair(w, h)
    }

    private fun attachImageReader(bgHandler: Handler, mainHandler: Handler, width: Int, height: Int): ImageReader {
        mirrorWidth = width
        mirrorHeight = height
        val reader = ImageReader.newInstance(width, height, PixelFormat.RGBA_8888, 4)
        val minIntervalMs = (1000L / mirrorMaxFps.coerceIn(15, 120)).coerceAtLeast(8L)
        // Aggressive fast JPEG quality tuned for real high-FPS Wi-Fi streaming
        val jpegQuality = when {
            mirrorMaxFps >= 110 -> 40
            mirrorMaxFps >= 85 -> 46
            mirrorMaxRes >= 1080 -> 60
            else -> 52
        }
        reader.setOnImageAvailableListener({ r ->
            // ALWAYS evaluate live OS lock state (never stay latched after unlock!)
            val lockedNow = isPhoneLockedNow()
            if (lockedNow != mirrorLocked) {
                mirrorLocked = lockedNow
                mainHandler.post {
                    liveMediaChannel?.invokeMethod("onScreenLockChanged", lockedNow)
                }
            }
            if (lockedNow) {
                r.acquireLatestImage()?.close()
                return@setOnImageAvailableListener
            }

            val now = System.currentTimeMillis()
            // Periodically re-check global display rotation so landscape games resize instantaneously
            if (!mirrorResizing && now - lastOrientCheckMs > 180) {
                lastOrientCheckMs = now
                val (wantW, wantH) = computeMirrorSize()
                if (wantW != mirrorWidth || wantH != mirrorHeight) {
                    r.acquireLatestImage()?.close()
                    val vd = virtualDisplay
                    if (vd != null) {
                        mirrorResizing = true
                        bgHandler.post {
                            try {
                                val oldReader = imageReader
                                val nextReader = attachImageReader(bgHandler, mainHandler, wantW, wantH)
                                imageReader = nextReader
                                vd.resize(wantW, wantH, resources.displayMetrics.densityDpi)
                                vd.setSurface(nextReader.surface)
                                oldReader?.close()
                            } catch (_: Exception) {
                            } finally {
                                mirrorResizing = false
                            }
                        }
                    }
                    return@setOnImageAvailableListener
                }
            }
            if (now - lastFrameMs < minIntervalMs || mirrorSending) {
                r.acquireLatestImage()?.close()
                return@setOnImageAvailableListener
            }
            val image = r.acquireLatestImage() ?: return@setOnImageAvailableListener
            val w = image.width
            val h = image.height
            try {
                lastFrameMs = now
                mirrorSending = true
                val plane = image.planes[0]
                val buffer = plane.buffer
                val pixelStride = plane.pixelStride
                val rowStride = plane.rowStride
                val rowPadding = rowStride - pixelStride * w
                val bufW = w + rowPadding / pixelStride
                var bmp = reusableScreenBmp
                if (bmp == null || bmp.isRecycled || bmp.width != bufW || bmp.height != h) {
                    bmp?.recycle()
                    bmp = Bitmap.createBitmap(bufW, h, Bitmap.Config.ARGB_8888)
                    reusableScreenBmp = bmp
                }
                bmp.copyPixelsFromBuffer(buffer)
                // Reuse crop bitmap instead of allocating a full RGBA Bitmap every frame!
                val encodeBmp: Bitmap
                if (rowPadding > 0) {
                    var crop = reusableCropBmp
                    if (crop == null || crop.isRecycled || crop.width != w || crop.height != h) {
                        crop?.recycle()
                        crop = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
                        reusableCropBmp = crop
                    }
                    val canvas = android.graphics.Canvas(crop)
                    canvas.drawBitmap(bmp, 0f, 0f, null)
                    encodeBmp = crop
                } else {
                    encodeBmp = bmp
                }
                reusableJpegOut.reset()
                encodeBmp.compress(Bitmap.CompressFormat.JPEG, jpegQuality, reusableJpegOut)
                val bytes = reusableJpegOut.toByteArray()
                // Release flag immediately after posting so encoder pipelines the next frame without stalling
                mainHandler.post {
                    liveMediaChannel?.invokeMethod("onScreenFrame", bytes)
                }
                mirrorSending = false
            } catch (_: Exception) {
                mirrorSending = false
            } finally {
                image.close()
            }
        }, bgHandler)
        return reader
    }

    private fun startScreenMirrorWithProjection(projection: MediaProjection) {
        stopScreenMirrorListenersOnly()
        virtualDisplay?.release()
        virtualDisplay = null
        imageReader?.close()
        imageReader = null
        mediaProjection = projection
        mirrorLocked = isPhoneLockedNow()

        val (width, height) = computeMirrorSize()
        val mainHandler = Handler(Looper.getMainLooper())
        val bgThread = android.os.HandlerThread("LocoScreenEncode").apply { start() }
        screenThread = bgThread
        val bgHandler = Handler(bgThread.looper)

        val reader = attachImageReader(bgHandler, mainHandler, width, height)
        imageReader = reader

        projection.registerCallback(object : MediaProjection.Callback() {
            override fun onStop() {
                mainHandler.post { stopScreenMirror() }
            }
        }, mainHandler)

        virtualDisplay = projection.createVirtualDisplay(
            "LocoShareMirror",
            width,
            height,
            resources.displayMetrics.densityDpi,
            DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR,
            reader.surface,
            null,
            bgHandler
        )

        val dm = getSystemService(Context.DISPLAY_SERVICE) as? DisplayManager
        val resizeMirrorIfNeeded = {
            val vd = virtualDisplay
            if (vd != null) {
                val (newW, newH) = computeMirrorSize()
                if (newW != mirrorWidth || newH != mirrorHeight) {
                    bgHandler.post {
                        try {
                            val oldReader = imageReader
                            val nextReader = attachImageReader(bgHandler, mainHandler, newW, newH)
                            imageReader = nextReader
                            vd.resize(newW, newH, resources.displayMetrics.densityDpi)
                            vd.setSurface(nextReader.surface)
                            oldReader?.close()
                        } catch (_: Exception) {}
                    }
                }
            }
        }
        val listener = object : DisplayManager.DisplayListener {
            override fun onDisplayAdded(displayId: Int) {}
            override fun onDisplayRemoved(displayId: Int) {}
            override fun onDisplayChanged(displayId: Int) {
                resizeMirrorIfNeeded()
                mainHandler.postDelayed(resizeMirrorIfNeeded, 350)
                mainHandler.postDelayed(resizeMirrorIfNeeded, 850)
            }
        }
        dm?.registerDisplayListener(listener, mainHandler)
        displayListener = listener

        // Register lock / unlock receiver with delayed re-check so unlocking ALWAYS clears "Phone Locked"
        val checkUnlock = {
            val locked = isPhoneLockedNow()
            if (locked != mirrorLocked) {
                mirrorLocked = locked
                liveMediaChannel?.invokeMethod("onScreenLockChanged", locked)
            }
        }
        val recv = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                when (intent?.action) {
                    Intent.ACTION_SCREEN_OFF -> {
                        mirrorLocked = true
                        mainHandler.post {
                            liveMediaChannel?.invokeMethod("onScreenLockChanged", true)
                        }
                    }
                    Intent.ACTION_USER_PRESENT, Intent.ACTION_SCREEN_ON -> {
                        mainHandler.post(checkUnlock)
                        mainHandler.postDelayed(checkUnlock, 300)
                        mainHandler.postDelayed(checkUnlock, 850)
                        mainHandler.postDelayed(checkUnlock, 1600)
                    }
                }
            }
        }
        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_SCREEN_OFF)
            addAction(Intent.ACTION_SCREEN_ON)
            addAction(Intent.ACTION_USER_PRESENT)
        }
        try {
            registerReceiver(recv, filter)
            lockReceiver = recv
        } catch (_: Exception) {}
        if (mirrorLocked) {
            mainHandler.post {
                liveMediaChannel?.invokeMethod("onScreenLockChanged", true)
            }
        }
    }

    private fun stopScreenMirrorListenersOnly() {
        displayListener?.let { l ->
            try {
                val dm = getSystemService(Context.DISPLAY_SERVICE) as? DisplayManager
                dm?.unregisterDisplayListener(l)
            } catch (_: Exception) {}
        }
        displayListener = null
        lockReceiver?.let { r ->
            try { unregisterReceiver(r) } catch (_: Exception) {}
        }
        lockReceiver = null
        mirrorLocked = false
    }

    private fun openFolderSafely(rawPath: String): Boolean {
        val extRoot = Environment.getExternalStorageDirectory().absolutePath.trimEnd('/')
        val clean = rawPath.trimEnd('/')
        val rel = if (clean.startsWith(extRoot)) {
            clean.removePrefix(extRoot).trimStart('/')
        } else {
            "Download/LocoShare"
        }

        // 1. Target Android's native DocumentsUI / Files app directly with a directory document URI
        val docUri = DocumentsContract.buildDocumentUri(
            "com.android.externalstorage.documents",
            "primary:$rel"
        )
        val fileManagerPkgs = listOf(
            "com.google.android.documentsui",
            "com.android.documentsui",
            "com.android.filemanager",
            "com.vivo.filemanager",
            "com.mi.android.globalFileexplorer",
            "com.sec.android.app.myfiles"
        )
        for (pkg in fileManagerPkgs) {
            try {
                val i = Intent(Intent.ACTION_VIEW).apply {
                    setDataAndType(docUri, DocumentsContract.Document.MIME_TYPE_DIR)
                    setPackage(pkg)
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
                if (i.resolveActivity(packageManager) != null) {
                    startActivity(i)
                    return true
                }
            } catch (_: Exception) {}
        }

        // 2. Fallback for Downloads folder: system DownloadManager UI (never shows Instagram/Launcher/etc.)
        if (rel.startsWith("Download", ignoreCase = true)) {
            try {
                val dl = Intent(DownloadManager.ACTION_VIEW_DOWNLOADS).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                startActivity(dl)
                return true
            } catch (_: Exception) {}
        }

        // 3. Final fallback: directory MIME type only (never */*)
        return try {
            val i = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(docUri, DocumentsContract.Document.MIME_TYPE_DIR)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivity(i)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun stopScreenMirror() {
        stopScreenMirrorListenersOnly()
        mirrorSending = false
        virtualDisplay?.release()
        virtualDisplay = null
        imageReader?.close()
        imageReader = null
        reusableScreenBmp?.recycle()
        reusableScreenBmp = null
        reusableCropBmp?.recycle()
        reusableCropBmp = null
        screenThread?.quitSafely()
        screenThread = null
        mediaProjection?.stop()
        mediaProjection = null
        stopService(Intent(this, ScreenCaptureService::class.java))
    }

    private fun startPcmAudio() {
        if (audioRunning) return
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            return
        }
        val sampleRate = 16000
        val minRec = AudioRecord.getMinBufferSize(
            sampleRate,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT
        ).coerceAtLeast(1280)

        try {
            val am = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
            if (am != null) {
                if (prevAudioMode == null) prevAudioMode = am.mode
                if (prevSpeakerphoneOn == null) {
                    @Suppress("DEPRECATION")
                    prevSpeakerphoneOn = am.isSpeakerphoneOn
                }
                am.mode = AudioManager.MODE_IN_COMMUNICATION
                // BUG-007: Default LAN Voice to loud speakerphone so two-way audio is immediately audible
                @Suppress("DEPRECATION")
                am.isSpeakerphoneOn = true
            }
            val rec = AudioRecord(
                MediaRecorder.AudioSource.VOICE_COMMUNICATION,
                sampleRate,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
                minRec * 2
            )
            if (rec.state != AudioRecord.STATE_INITIALIZED) {
                rec.release()
                stopPcmAudio()
                return
            }
            val minPlay = AudioTrack.getMinBufferSize(
                sampleRate,
                AudioFormat.CHANNEL_OUT_MONO,
                AudioFormat.ENCODING_PCM_16BIT
            ).coerceAtLeast(1280)
            val track = AudioTrack.Builder()
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                        .build()
                )
                .setAudioFormat(
                    AudioFormat.Builder()
                        .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                        .setSampleRate(sampleRate)
                        .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                        .build()
                )
                .setBufferSizeInBytes(minPlay * 2)
                .setTransferMode(AudioTrack.MODE_STREAM)
                .build()
            if (track.state != AudioTrack.STATE_INITIALIZED) {
                rec.release()
                track.release()
                stopPcmAudio()
                return
            }

            audioRecord = rec
            audioTrack = track
            audioRunning = true
            rec.startRecording()
            track.play()

            val mainHandler = Handler(Looper.getMainLooper())
            thread(isDaemon = true) {
                val buf = ByteArray(640)
                while (audioRunning) {
                    val read = rec.read(buf, 0, buf.size)
                    if (read > 0) {
                        val copy = buf.copyOf(read)
                        mainHandler.post {
                            if (audioRunning) {
                                liveMediaChannel?.invokeMethod("onMicAudio", copy)
                            }
                        }
                    }
                }
            }
        } catch (_: Exception) {
            stopPcmAudio()
        }
    }

    private fun stopPcmAudio() {
        audioRunning = false
        try {
            audioRecord?.stop()
            audioRecord?.release()
        } catch (_: Exception) {}
        audioRecord = null
        try {
            audioTrack?.stop()
            audioTrack?.release()
        } catch (_: Exception) {}
        audioTrack = null
        prevSpeakerphoneOn?.let { spk ->
            try {
                @Suppress("DEPRECATION")
                (getSystemService(Context.AUDIO_SERVICE) as? AudioManager)?.isSpeakerphoneOn = spk
            } catch (_: Exception) {}
        }
        prevSpeakerphoneOn = null
        prevAudioMode?.let { mode ->
            try {
                (getSystemService(Context.AUDIO_SERVICE) as? AudioManager)?.mode = mode
            } catch (_: Exception) {}
        }
        prevAudioMode = null
    }

    private fun collectDeviceStatus(): Map<String, Any> {
        val status = mutableMapOf<String, Any>()
        // Battery % + Charging + Health (FEAT-001)
        try {
            val bIntent = registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
            val level = bIntent?.getIntExtra(android.os.BatteryManager.EXTRA_LEVEL, -1) ?: -1
            val scale = bIntent?.getIntExtra(android.os.BatteryManager.EXTRA_SCALE, 100) ?: 100
            val pct = if (level >= 0 && scale > 0) ((level * 100f) / scale).toInt() else -1
            val plugged = bIntent?.getIntExtra(android.os.BatteryManager.EXTRA_PLUGGED, 0) ?: 0
            val healthCode = bIntent?.getIntExtra(android.os.BatteryManager.EXTRA_HEALTH, 0) ?: 0
            val healthLabel = when (healthCode) {
                android.os.BatteryManager.BATTERY_HEALTH_GOOD -> "Good"
                android.os.BatteryManager.BATTERY_HEALTH_OVERHEAT -> "Overheat"
                android.os.BatteryManager.BATTERY_HEALTH_DEAD -> "Poor"
                android.os.BatteryManager.BATTERY_HEALTH_OVER_VOLTAGE -> "Over Voltage"
                android.os.BatteryManager.BATTERY_HEALTH_COLD -> "Cold"
                else -> "Normal"
            }
            status["batteryPct"] = pct
            status["charging"] = plugged != 0
            status["batteryHealth"] = healthLabel
        } catch (_: Exception) {
            status["batteryPct"] = -1
            status["charging"] = false
            status["batteryHealth"] = "Normal"
        }

        // SIM & Carrier status
        try {
            val tm = getSystemService(Context.TELEPHONY_SERVICE) as? android.telephony.TelephonyManager
            val carrier = tm?.networkOperatorName?.trim().orEmpty()
            val simReady = tm?.simState == android.telephony.TelephonyManager.SIM_STATE_READY
            val dataEnabled = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                try { tm?.isDataEnabled ?: false } catch (_: Exception) { false }
            } else {
                false
            }
            status["simReady"] = simReady
            status["carrierName"] = if (carrier.isNotEmpty()) carrier else (if (simReady) "SIM Active" else "No SIM")
            status["mobileDataEnabled"] = dataEnabled
        } catch (_: Exception) {
            status["simReady"] = false
            status["carrierName"] = "Unknown"
            status["mobileDataEnabled"] = false
        }

        // Wi-Fi & Network type
        try {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? android.net.ConnectivityManager
            val net = cm?.activeNetwork
            val caps = if (net != null) cm.getNetworkCapabilities(net) else null
            status["wifiConnected"] = caps?.hasTransport(android.net.NetworkCapabilities.TRANSPORT_WIFI) == true
            status["cellularConnected"] = caps?.hasTransport(android.net.NetworkCapabilities.TRANSPORT_CELLULAR) == true
        } catch (_: Exception) {
            status["wifiConnected"] = true
            status["cellularConnected"] = false
        }

        // Ringer & DND state (FEAT-002)
        try {
            val am = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
            val ringer = when (am?.ringerMode) {
                AudioManager.RINGER_MODE_SILENT -> "silent"
                AudioManager.RINGER_MODE_VIBRATE -> "vibrate"
                else -> "normal"
            }
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? android.app.NotificationManager
            val dndOn = (nm?.currentInterruptionFilter ?: android.app.NotificationManager.INTERRUPTION_FILTER_ALL) !=
                android.app.NotificationManager.INTERRUPTION_FILTER_ALL
            status["ringerMode"] = ringer
            status["dndEnabled"] = dndOn
            status["dndAccessGranted"] = nm?.isNotificationPolicyAccessGranted == true
            @Suppress("DEPRECATION")
            status["speakerphoneOn"] = am?.isSpeakerphoneOn == true
        } catch (_: Exception) {
            status["ringerMode"] = "normal"
            status["dndEnabled"] = false
            status["dndAccessGranted"] = false
            status["speakerphoneOn"] = false
        }
        return status
    }

    private fun applyRingerMode(mode: String): Map<String, Any> {
        val am = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
            ?: return mapOf("ok" to false, "error" to "AudioManager unavailable")
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? android.app.NotificationManager
        return try {
            when (mode) {
                "dnd" -> {
                    if (nm == null || !nm.isNotificationPolicyAccessGranted) {
                        val i = Intent(Settings.ACTION_NOTIFICATION_POLICY_ACCESS_SETTINGS)
                            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        startActivity(i)
                        return mapOf("ok" to false, "error" to "Grant Do Not Disturb access on phone")
                    }
                    nm.setInterruptionFilter(android.app.NotificationManager.INTERRUPTION_FILTER_PRIORITY)
                    mapOf("ok" to true)
                }
                "dnd_off" -> {
                    if (nm != null && nm.isNotificationPolicyAccessGranted) {
                        nm.setInterruptionFilter(android.app.NotificationManager.INTERRUPTION_FILTER_ALL)
                        return mapOf("ok" to true)
                    }
                    mapOf("ok" to false, "error" to "DND access required")
                }
                "silent" -> {
                    if (nm != null && !nm.isNotificationPolicyAccessGranted) {
                        return mapOf("ok" to false, "error" to "Grant DND access on phone to silence")
                    }
                    am.ringerMode = AudioManager.RINGER_MODE_SILENT
                    mapOf("ok" to true)
                }
                "vibrate" -> {
                    am.ringerMode = AudioManager.RINGER_MODE_VIBRATE
                    mapOf("ok" to true)
                }
                else -> {
                    if (nm != null && nm.isNotificationPolicyAccessGranted) {
                        nm.setInterruptionFilter(android.app.NotificationManager.INTERRUPTION_FILTER_ALL)
                    }
                    am.ringerMode = AudioManager.RINGER_MODE_NORMAL
                    mapOf("ok" to true)
                }
            }
        } catch (e: Exception) {
            mapOf("ok" to false, "error" to (e.message ?: "Failed to change ringer mode"))
        }
    }

    private fun applySpeakerphone(on: Boolean): Boolean {
        return try {
            val am = getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return false
            @Suppress("DEPRECATION")
            am.isSpeakerphoneOn = on
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun openSystemSettingsPanel(panel: String): Boolean {
        return try {
            val intent = when (panel) {
                "data" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    Intent(Settings.Panel.ACTION_INTERNET_CONNECTIVITY)
                } else {
                    Intent(Settings.ACTION_DATA_ROAMING_SETTINGS)
                }
                "wifi" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    Intent(Settings.Panel.ACTION_WIFI)
                } else {
                    Intent(Settings.ACTION_WIFI_SETTINGS)
                }
                "bluetooth" -> Intent(Settings.ACTION_BLUETOOTH_SETTINGS)
                "sound" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    Intent(Settings.Panel.ACTION_VOLUME)
                } else {
                    Intent(Settings.ACTION_SOUND_SETTINGS)
                }
                "dnd" -> Intent(Settings.ACTION_NOTIFICATION_POLICY_ACCESS_SETTINGS)
                "battery" -> Intent(Intent.ACTION_POWER_USAGE_SUMMARY)
                else -> Intent(Settings.ACTION_SETTINGS)
            }.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            startActivity(intent)
            true
        } catch (_: Exception) {
            try {
                startActivity(Intent(Settings.ACTION_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                true
            } catch (_: Exception) {
                false
            }
        }
    }

    private fun registerScreenshotObserver(mainHandler: Handler) {
        if (screenshotObserver != null) return
        val obs = object : ContentObserver(mainHandler) {
            override fun onChange(selfChange: Boolean, uri: Uri?) {
                super.onChange(selfChange, uri)
                val now = System.currentTimeMillis()
                if (now - lastScreenshotTimeMs < 900) return
                lastScreenshotTimeMs = now
                mainHandler.postDelayed({
                    thread(isDaemon = true) { checkLatestScreenshot(mainHandler) }
                }, 320)
            }
        }
        try {
            contentResolver.registerContentObserver(
                MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                true,
                obs
            )
            screenshotObserver = obs
        } catch (_: Exception) {}
    }

    private fun checkLatestScreenshot(mainHandler: Handler) {
        try {
            val cols = arrayOf(
                MediaStore.Images.Media._ID,
                MediaStore.Images.Media.DISPLAY_NAME,
                MediaStore.Images.Media.DATA,
                MediaStore.Images.Media.DATE_ADDED
            )
            val queryUri = MediaStore.Images.Media.EXTERNAL_CONTENT_URI
            contentResolver.query(
                queryUri,
                cols,
                null,
                null,
                "${MediaStore.Images.Media.DATE_ADDED} DESC"
            )?.use { cursor ->
                if (!cursor.moveToFirst()) return
                val id = cursor.getLong(0)
                if (id == lastScreenshotId) return
                val name = cursor.getString(1) ?: ""
                val dataPath = cursor.getString(2) ?: ""
                val dateAddedSec = cursor.getLong(3)
                val ageSec = (System.currentTimeMillis() / 1000L) - dateAddedSec
                if (ageSec > 15) return
                val looksLikeShot = name.contains("screenshot", ignoreCase = true) ||
                    dataPath.contains("screenshot", ignoreCase = true)
                if (!looksLikeShot) return
                lastScreenshotId = id

                val file = File(dataPath)
                if (!file.exists()) return
                val opts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeFile(dataPath, opts)
                var sample = 1
                while (opts.outWidth / sample > 480 || opts.outHeight / sample > 480) {
                    sample *= 2
                }
                val bmp = BitmapFactory.decodeFile(
                    dataPath,
                    BitmapFactory.Options().apply { inSampleSize = sample }
                ) ?: return
                val out = ByteArrayOutputStream()
                bmp.compress(Bitmap.CompressFormat.JPEG, 72, out)
                bmp.recycle()
                val b64 = Base64.encodeToString(out.toByteArray(), Base64.NO_WRAP)

                mainHandler.post {
                    liveMediaChannel?.invokeMethod(
                        "onScreenshotTaken",
                        mapOf(
                            "path" to dataPath,
                            "name" to name.ifEmpty { file.name },
                            "thumbBase64" to b64
                        )
                    )
                }
            }
        } catch (_: Exception) {}
    }

    private fun acquireMulticastLock() {
        try {
            if (multicastLock?.isHeld == true) return
            val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager ?: return
            val lock = wifi.createMulticastLock("LocoShareDiscovery").apply {
                setReferenceCounted(false)
                acquire()
            }
            multicastLock = lock
        } catch (_: Exception) {}
    }

    private fun acquireTransferLocks() {
        activeTransferLockCount++
        LocoKeepAliveService.transferActive = true
        LocoKeepAliveService.stopAfterTransfer = false
        // Always promote to foreground service during an active transfer so Android
        // cannot kill it while minimized — even when Background Run is toggled OFF.
        LocoKeepAliveService.start(this)
        try {
            if (transferWakeLock == null) {
                val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
                transferWakeLock = pm?.newWakeLock(
                    PowerManager.PARTIAL_WAKE_LOCK,
                    "LocoShare:TransferWake"
                )?.apply {
                    setReferenceCounted(false)
                }
            }
            if (transferWakeLock?.isHeld == false) {
                // Up to 6 hours timeout for massive 250GB+ transfers
                transferWakeLock?.acquire(6L * 60L * 60L * 1000L)
            }
        } catch (_: Exception) {}
        try {
            if (transferWifiLock == null) {
                val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
                val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    WifiManager.WIFI_MODE_FULL_LOW_LATENCY
                } else {
                    @Suppress("DEPRECATION")
                    WifiManager.WIFI_MODE_FULL_HIGH_PERF
                }
                transferWifiLock = wifi?.createWifiLock(mode, "LocoShare:TransferWifi")?.apply {
                    setReferenceCounted(false)
                }
            }
            if (transferWifiLock?.isHeld == false) {
                transferWifiLock?.acquire()
            }
        } catch (_: Exception) {}
    }

    private fun releaseTransferLocks() {
        if (activeTransferLockCount > 0) activeTransferLockCount--
        if (activeTransferLockCount > 0) return
        LocoKeepAliveService.transferActive = false
        try {
            if (transferWakeLock?.isHeld == true) transferWakeLock?.release()
        } catch (_: Exception) {}
        try {
            if (transferWifiLock?.isHeld == true) transferWifiLock?.release()
        } catch (_: Exception) {}
        if (!isKeepAliveEnabled() && (LocoKeepAliveService.stopAfterTransfer || isFinishing)) {
            LocoKeepAliveService.stopAfterTransfer = false
            LocoKeepAliveService.stop(this)
            releaseMulticastLock()
        }
    }

    override fun onDestroy() {
        stopIncomingRingtone()
        val finishingClose = isFinishing
        val hadActiveTransfer = activeTransferLockCount > 0
        if (!finishingClose || hadActiveTransfer) {
            // Keep transfer locks alive if a transfer is still in progress or Activity is only recreating.
            if (finishingClose && !isKeepAliveEnabled() && hadActiveTransfer) {
                LocoKeepAliveService.stopAfterTransfer = true
            }
        } else {
            activeTransferLockCount = 0
            LocoKeepAliveService.transferActive = false
            releaseTransferLocks()
            if (!isKeepAliveEnabled()) {
                LocoKeepAliveService.stop(this)
                releaseMulticastLock()
            }
        }
        try {
            if (finishingClose && !hadActiveTransfer && !isKeepAliveEnabled()) {
                if (multicastLock?.isHeld == true) multicastLock?.release()
                multicastLock = null
            }
        } catch (_: Exception) {}
        screenshotObserver?.let {
            try { contentResolver.unregisterContentObserver(it) } catch (_: Exception) {}
        }
        screenshotObserver = null
        LocoNotificationListenerService.onNotificationPostedCallback = null
        LocoNotificationListenerService.onNotificationRemovedCallback = null
        LocoCallReceiver.onPhoneStateCallback = null
        stopScreenMirror()
        stopPcmAudio()
        super.onDestroy()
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
        for (uri in uris) {
            val directPath = resolveRealPathFromUri(uri)
            if (directPath != null && File(directPath).let { it.exists() && it.canRead() }) {
                resolved.add(directPath)
            } else {
                // Zero-cache: pass content:// URI straight to Dart so sendFile() streams directly!
                try {
                    contentResolver.takePersistableUriPermission(
                        uri,
                        Intent.FLAG_GRANT_READ_URI_PERMISSION
                    )
                } catch (_: Exception) {}
                resolved.add(uri.toString())
            }
        }
        if (resolved.isEmpty()) return

        if (methodChannel != null) {
            methodChannel?.invokeMethod("onSharedFiles", resolved)
        } else {
            pendingSharedPaths = resolved
        }
    }

    private fun resolveRealPathFromUri(uri: Uri): String? {
        return try {
            if ("file".equals(uri.scheme, ignoreCase = true)) {
                return uri.path
            }
            if (!"content".equals(uri.scheme, ignoreCase = true)) return null
            // 1. DocumentsContract primary/external storage URIs
            if (DocumentsContract.isDocumentUri(this, uri)) {
                val docId = DocumentsContract.getDocumentId(uri)
                when (uri.authority) {
                    "com.android.externalstorage.documents" -> {
                        val parts = docId.split(":")
                        if (parts.size >= 2 && "primary".equals(parts[0], ignoreCase = true)) {
                            return "${Environment.getExternalStorageDirectory().absolutePath}/${parts[1]}"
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
                                "image" -> MediaStore.Images.Media.EXTERNAL_CONTENT_URI
                                "video" -> MediaStore.Video.Media.EXTERNAL_CONTENT_URI
                                "audio" -> MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
                                else -> MediaStore.Files.getContentUri("external")
                            }
                            queryDataColumn(base, "_id=?", arrayOf(parts[1]))?.let { return it }
                        }
                    }
                }
            }
            // 2. Direct MediaStore / _data column fallback
            queryDataColumn(uri)
        } catch (_: Exception) {
            null
        }
    }

    @Suppress("DEPRECATION")
    private fun queryDataColumn(uri: Uri, selection: String? = null, selectionArgs: Array<String>? = null): String? {
        return try {
            contentResolver.query(uri, arrayOf(MediaStore.MediaColumns.DATA), selection, selectionArgs, null)?.use { c ->
                val idx = c.getColumnIndex(MediaStore.MediaColumns.DATA)
                if (idx >= 0 && c.moveToFirst()) c.getString(idx) else null
            }
        } catch (_: Exception) {
            null
        }
    }

    @Suppress("DEPRECATION")
    private fun queryMediaStoreFiles(
        category: String,
        limit: Int,
        includeHidden: Boolean = false
    ): List<Map<String, Any>> {
        val result = mutableListOf<Map<String, Any>>()
        val uri: Uri = when (category) {
            "Images" -> MediaStore.Images.Media.EXTERNAL_CONTENT_URI
            "Videos" -> MediaStore.Video.Media.EXTERNAL_CONTENT_URI
            "Audio" -> MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
            else -> MediaStore.Files.getContentUri("external")
        }
        val projection = arrayOf(
            MediaStore.MediaColumns.DISPLAY_NAME,
            MediaStore.MediaColumns.DATA,
            MediaStore.MediaColumns.SIZE,
            MediaStore.MediaColumns.DATE_MODIFIED
        )
        val selection: String? = when (category) {
            "Downloads" -> "${MediaStore.MediaColumns.DATA} LIKE ?"
            "Documents" -> "(${MediaStore.MediaColumns.MIME_TYPE} LIKE 'application/%' OR ${MediaStore.MediaColumns.MIME_TYPE} LIKE 'text/%')"
            "Recent" -> "${MediaStore.MediaColumns.SIZE} > 0"
            else -> null
        }
        val selectionArgs: Array<String>? = when (category) {
            "Downloads" -> arrayOf("%/Download/%")
            else -> null
        }
        try {
            contentResolver.query(
                uri,
                projection,
                selection,
                selectionArgs,
                "${MediaStore.MediaColumns.DATE_MODIFIED} DESC"
            )?.use { cursor ->
                val nameCol = cursor.getColumnIndex(MediaStore.MediaColumns.DISPLAY_NAME)
                val dataCol = cursor.getColumnIndex(MediaStore.MediaColumns.DATA)
                val sizeCol = cursor.getColumnIndex(MediaStore.MediaColumns.SIZE)
                val modCol = cursor.getColumnIndex(MediaStore.MediaColumns.DATE_MODIFIED)
                while (cursor.moveToNext() && result.size < limit) {
                    val path = if (dataCol >= 0) cursor.getString(dataCol) ?: "" else ""
                    if (path.isEmpty()) continue
                    if (!includeHidden && (path.contains("/Android/data/") || path.contains("/."))) {
                        continue
                    }
                    val name = (if (nameCol >= 0) cursor.getString(nameCol) else null)
                        ?.takeIf { it.isNotEmpty() } ?: path.substringAfterLast('/')
                    val size = if (sizeCol >= 0) cursor.getLong(sizeCol) else 0L
                    val modifiedMs = (if (modCol >= 0) cursor.getLong(modCol) else 0L) * 1000L
                    val ext = name.substringAfterLast('.', "").lowercase()
                    if (size <= 0L) continue
                    result.add(
                        mapOf(
                            "name" to name,
                            "path" to path,
                            "size" to size,
                            "ext" to ext,
                            "modified" to modifiedMs
                        )
                    )
                }
            }
        } catch (_: Exception) {}
        return result
    }

    @Suppress("DEPRECATION")
    private fun extractMediaThumbnail(path: String, isVideo: Boolean): ByteArray? {
        return try {
            val file = File(path)
            if (!file.exists()) return null
            val ext = file.extension.lowercase()
            val bmp: Bitmap? = if (ext == "pdf") {
                var pfd: ParcelFileDescriptor? = null
                var renderer: PdfRenderer? = null
                var page: PdfRenderer.Page? = null
                try {
                    pfd = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
                    renderer = PdfRenderer(pfd)
                    if (renderer.pageCount > 0) {
                        page = renderer.openPage(0)
                        val w = 320
                        val h = ((page.height.toFloat() / page.width.coerceAtLeast(1)) * w).toInt().coerceIn(64, 520)
                        val pdfBmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
                        pdfBmp.eraseColor(Color.WHITE)
                        page.render(pdfBmp, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                        pdfBmp
                    } else null
                } catch (_: Exception) {
                    null
                } finally {
                    try { page?.close() } catch (_: Exception) {}
                    try { renderer?.close() } catch (_: Exception) {}
                    try { pfd?.close() } catch (_: Exception) {}
                }
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                if (isVideo) {
                    ThumbnailUtils.createVideoThumbnail(file, Size(320, 320), null)
                } else {
                    ThumbnailUtils.createImageThumbnail(file, Size(320, 320), null)
                }
            } else {
                if (isVideo) {
                    ThumbnailUtils.createVideoThumbnail(path, MediaStore.Images.Thumbnails.MINI_KIND)
                } else {
                    val opts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                    BitmapFactory.decodeFile(path, opts)
                    var sample = 1
                    while (opts.outWidth / sample > 480 || opts.outHeight / sample > 480) {
                        sample *= 2
                    }
                    val decOpts = BitmapFactory.Options().apply { inSampleSize = sample }
                    BitmapFactory.decodeFile(path, decOpts)
                }
            }
            if (bmp == null) return null
            val out = ByteArrayOutputStream()
            bmp.compress(Bitmap.CompressFormat.JPEG, 78, out)
            bmp.recycle()
            out.toByteArray()
        } catch (_: Exception) {
            null
        }
    }

    private fun isRemoteAccessibilityEnabled(): Boolean {
        // Honest check: only report Granted when Android has actually bound the live service!
        return LocoRemoteControlService.isConnected()
    }

    private fun startIncomingRingtone() {
        stopIncomingRingtone()
        try {
            val uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
                ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
                ?: return
            val ring = RingtoneManager.getRingtone(applicationContext, uri) ?: return
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                ring.isLooping = true
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
                ring.audioAttributes = AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build()
            }
            ring.play()
            activeRingtone = ring
        } catch (_: Exception) {}
    }

    private fun stopIncomingRingtone() {
        try {
            activeRingtone?.stop()
        } catch (_: Exception) {}
        activeRingtone = null
    }

    @SuppressLint("MissingPermission")
    private fun dialPhoneNumber(raw: String): Boolean {
        val clean = raw.trim().replace(Regex("[^0-9+*#]"), "")
        if (clean.isEmpty()) return false
        // Use Uri.fromParts so '+' and '*' are NEVER double-encoded into %2B / %2A
        val telUri = Uri.fromParts("tel", clean, null)
        val hasCall = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.CALL_PHONE
        ) == PackageManager.PERMISSION_GRANTED

        // 1. Primary (Android 10-15 background-safe!): TelecomManager.placeCall
        if (hasCall && Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            try {
                val tm = getSystemService(Context.TELECOM_SERVICE) as? TelecomManager
                if (tm != null) {
                    tm.placeCall(telUri, Bundle())
                    return true
                }
            } catch (_: Exception) {}
        }

        // 2. Direct ACTION_CALL fallback
        if (hasCall) {
            try {
                val intent = Intent(Intent.ACTION_CALL, telUri).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                startActivity(intent)
                return true
            } catch (_: Exception) {}
        }

        // 3. Final fallback: open dialer with number pre-filled
        return try {
            val intent = Intent(Intent.ACTION_DIAL, telUri).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun launchApkInstaller(apkPath: String): Map<String, Any?> {
        return try {
            val file = File(apkPath)
            if (!file.exists() || file.length() <= 0L) {
                return mapOf("ok" to false, "error" to "Downloaded APK file is missing or empty.")
            }

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !packageManager.canRequestPackageInstalls()) {
                try {
                    startActivity(
                        Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES).apply {
                            data = Uri.parse("package:$packageName")
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                    )
                } catch (_: Exception) {
                    try {
                        startActivity(
                            Intent(Settings.ACTION_SECURITY_SETTINGS).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                        )
                    } catch (_: Exception) {}
                }
                return mapOf(
                    "ok" to false,
                    "needsPermission" to true,
                    "error" to "Allow 'Install unknown apps' for LocoShare, then tap Install APK."
                )
            }

            val authority = "${applicationContext.packageName}.updateprovider"
            val contentUri = FileProvider.getUriForFile(this, authority, file)
            val installIntent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(contentUri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                clipData = ClipData.newRawUri("LocoShare Update", contentUri)
            }

            val resolved = packageManager.queryIntentActivities(installIntent, PackageManager.MATCH_DEFAULT_ONLY)
            for (info in resolved) {
                try {
                    grantUriPermission(
                        info.activityInfo.packageName,
                        contentUri,
                        Intent.FLAG_GRANT_READ_URI_PERMISSION
                    )
                } catch (_: Exception) {}
            }

            startActivity(installIntent)
            mapOf("ok" to true)
        } catch (e: Exception) {
            mapOf("ok" to false, "error" to (e.message ?: "Could not launch Android package installer."))
        }
    }
}
