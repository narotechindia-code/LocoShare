package com.narotech.locoshare.locoshare

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.GestureDescription
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.graphics.Path
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.DisplayMetrics
import android.util.Log
import android.view.WindowManager
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo

/**
 * AccessibilityService enabling reliable remote touch/swipe/scroll/typing and
 * Recents / Home / Back navigation from a paired PC's Screen Mirror window.
 */
class LocoRemoteControlService : AccessibilityService() {
    companion object {
        private const val TAG = "LocoRemoteCtrl"
        @Volatile var instance: LocoRemoteControlService? = null
        @Volatile var lastError: String = ""

        fun isConnected(): Boolean = instance != null

        fun dispatchGestureAtomic(
            nx1: Double,
            ny1: Double,
            nx2: Double,
            ny2: Double,
            durationMs: Long
        ): Boolean {
            val svc = instance
            if (svc == null) {
                lastError = "Accessibility service not bound. Toggle LocoShare Remote Control OFF then ON."
                Log.w(TAG, lastError)
                return false
            }
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) {
                lastError = "Requires Android 7.0+"
                return false
            }
            return svc.performAtomicGesture(nx1, ny1, nx2, ny2, durationMs)
        }

        fun dispatchMouse(normX: Double, normY: Double, action: String): Boolean {
            val svc = instance
            if (svc == null) {
                lastError = "Accessibility service not bound. Toggle LocoShare Remote Control OFF then ON."
                Log.w(TAG, lastError)
                return false
            }
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) {
                lastError = "Requires Android 7.0+"
                return false
            }
            return svc.handleMouse(normX, normY, action)
        }

        fun dispatchNav(action: String): Boolean {
            val svc = instance
            if (svc == null) {
                lastError = "Accessibility service not bound. Toggle LocoShare Remote Control OFF then ON."
                Log.w(TAG, lastError)
                return false
            }
            lastError = ""
            return when (action.lowercase()) {
                "back" -> svc.performGlobalAction(GLOBAL_ACTION_BACK)
                "home" -> svc.performGlobalAction(GLOBAL_ACTION_HOME)
                "recents" -> svc.performGlobalAction(GLOBAL_ACTION_RECENTS)
                else -> false
            }
        }

        fun dispatchKey(vk: Int, ch: String): Boolean {
            val svc = instance
            if (svc == null) {
                lastError = "Accessibility service not bound. Toggle LocoShare Remote Control OFF then ON."
                Log.w(TAG, lastError)
                return false
            }
            lastError = ""
            if (vk == 0x1B) { // Escape -> Back
                return svc.performGlobalAction(GLOBAL_ACTION_BACK)
            }
            if (vk == 0x24) { // Home key -> Home
                return svc.performGlobalAction(GLOBAL_ACTION_HOME)
            }
            if (vk == 0x08) { // Backspace -> delete char in focused box, else Back
                if (svc.editFocusedText(append = null, backspace = true, submit = false)) return true
                return svc.performGlobalAction(GLOBAL_ACTION_BACK)
            }
            if (vk == 0x0D) { // Enter -> IME action / newline inside focused box
                return svc.editFocusedText(append = "\n", backspace = false, submit = true)
            }
            if (ch.isNotEmpty()) {
                return svc.editFocusedText(append = ch, backspace = false, submit = false)
            }
            return false
        }
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private var downX = -1f
    private var downY = -1f
    private var downTimeMs = 0L

    override fun onServiceConnected() {
        super.onServiceConnected()
        instance = this
        lastError = ""
        Log.i(TAG, "LocoRemoteControlService connected & bound")
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        // Used solely so Android keeps interactive windows & focused input available.
    }

    override fun onInterrupt() {}

    override fun onDestroy() {
        if (instance === this) instance = null
        super.onDestroy()
    }

    private fun findFocusedInputNode(): AccessibilityNodeInfo? {
        try {
            rootInActiveWindow?.findFocus(AccessibilityNodeInfo.FOCUS_INPUT)?.let { return it }
        } catch (_: Exception) {}
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
            try {
                for (win in windows) {
                    val f = win.root?.findFocus(AccessibilityNodeInfo.FOCUS_INPUT)
                    if (f != null) return f
                }
            } catch (_: Exception) {}
        }
        return null
    }

    private fun editFocusedText(append: String?, backspace: Boolean, submit: Boolean): Boolean {
        val focused = findFocusedInputNode()
        if (focused == null) {
            lastError = "Tap an editable text field on the phone first."
            return false
        }
        return try {
            if (submit && Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                val ok = focused.performAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_IME_ENTER.id)
                if (ok) return true
            }
            val current = focused.text?.toString() ?: ""
            // Ignore hint placeholder text when field says showingHintText
            val existing = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && focused.isShowingHintText) {
                ""
            } else {
                current
            }
            val updated = when {
                backspace -> if (existing.isNotEmpty()) existing.substring(0, existing.length - 1) else ""
                append != null -> existing + append
                else -> return false
            }
            val args = Bundle().apply {
                putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, updated)
            }
            val setOk = focused.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)
            if (setOk) return true

            // Fallback for WebViews/custom editors: clipboard paste (single char insert)
            if (!backspace && append != null) {
                val cm = getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                cm?.setPrimaryClip(ClipData.newPlainText("loco_key", append))
                return focused.performAction(AccessibilityNodeInfo.ACTION_PASTE)
            }
            false
        } catch (e: Exception) {
            lastError = e.message ?: "Text input failed"
            false
        }
    }

    private fun screenSize(): Pair<Float, Float> {
        val wm = getSystemService(WINDOW_SERVICE) as? WindowManager ?: return Pair(1080f, 2400f)
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val bounds = wm.maximumWindowMetrics.bounds
            Pair(bounds.width().toFloat(), bounds.height().toFloat())
        } else {
            val dm = DisplayMetrics()
            @Suppress("DEPRECATION")
            wm.defaultDisplay.getRealMetrics(dm)
            Pair(dm.widthPixels.toFloat(), dm.heightPixels.toFloat())
        }
    }

    private fun performAtomicGesture(
        nx1: Double,
        ny1: Double,
        nx2: Double,
        ny2: Double,
        durationMs: Long
    ): Boolean {
        val (w, h) = screenSize()
        val x1 = (nx1.coerceIn(0.0, 1.0) * w).toFloat().coerceIn(1f, w - 2f)
        val y1 = (ny1.coerceIn(0.0, 1.0) * h).toFloat().coerceIn(1f, h - 2f)
        val x2 = (nx2.coerceIn(0.0, 1.0) * w).toFloat().coerceIn(1f, w - 2f)
        val y2 = (ny2.coerceIn(0.0, 1.0) * h).toFloat().coerceIn(1f, h - 2f)
        val dx = x2 - x1
        val dy = y2 - y1
        val distSq = dx * dx + dy * dy
        val path = Path()
        val dur: Long
        if (distSq < 225f) {
            // Clean 1px stroke tap (never zero-length!)
            path.moveTo(x2, y2)
            path.lineTo((x2 + 1f).coerceAtMost(w - 1f), (y2 + 1f).coerceAtMost(h - 1f))
            dur = 65L
        } else {
            path.moveTo(x1, y1)
            path.lineTo(x2, y2)
            dur = durationMs.coerceIn(90L, 600L)
        }
        return dispatchStroke(path, dur)
    }

    private fun handleMouse(normX: Double, normY: Double, action: String): Boolean {
        val (w, h) = screenSize()
        val x = (normX.coerceIn(0.0, 1.0) * w).toFloat().coerceIn(1f, w - 2f)
        val y = (normY.coerceIn(0.0, 1.0) * h).toFloat().coerceIn(1f, h - 2f)

        return when (action) {
            "down" -> {
                downX = x
                downY = y
                downTimeMs = System.currentTimeMillis()
                true
            }
            "up" -> {
                val startX = if (downX >= 0f) downX else x
                val startY = if (downY >= 0f) downY else y
                val dt = if (downTimeMs > 0L) System.currentTimeMillis() - downTimeMs else 65L
                downX = -1f
                downY = -1f
                downTimeMs = 0L
                val dx = x - startX
                val dy = y - startY
                val path = Path()
                if (dx * dx + dy * dy < 225f) {
                    path.moveTo(x, y)
                    path.lineTo((x + 1f).coerceAtMost(w - 1f), (y + 1f).coerceAtMost(h - 1f))
                    dispatchStroke(path, 65L)
                } else {
                    path.moveTo(startX, startY)
                    path.lineTo(x, y)
                    dispatchStroke(path, dt.coerceIn(90L, 600L))
                }
            }
            "rightClick" -> performGlobalAction(GLOBAL_ACTION_BACK)
            "scrollUp" -> {
                val path = Path().apply {
                    moveTo(x, h * 0.30f)
                    lineTo(x, h * 0.72f)
                }
                dispatchStroke(path, 220L)
            }
            "scrollDown" -> {
                val path = Path().apply {
                    moveTo(x, h * 0.72f)
                    lineTo(x, h * 0.30f)
                }
                dispatchStroke(path, 220L)
            }
            else -> false
        }
    }

    private fun dispatchStroke(path: Path, durationMs: Long): Boolean {
        return try {
            lastError = ""
            val stroke = GestureDescription.StrokeDescription(path, 0L, durationMs)
            val gesture = GestureDescription.Builder().addStroke(stroke).build()
            var accepted = false
            val dispatchCall = {
                accepted = dispatchGesture(
                    gesture,
                    object : GestureResultCallback() {
                        override fun onCancelled(gestureDescription: GestureDescription?) {
                            lastError = "Gesture cancelled by Android system"
                            Log.w(TAG, lastError)
                        }
                    },
                    mainHandler
                )
                if (!accepted) {
                    lastError = "Android rejected gesture (check screen lock / restricted settings)"
                    Log.w(TAG, lastError)
                }
            }
            if (Looper.myLooper() == Looper.getMainLooper()) {
                dispatchCall()
                accepted
            } else {
                mainHandler.post { dispatchCall() }
                true
            }
        } catch (e: Exception) {
            lastError = e.message ?: "dispatchGesture exception"
            Log.e(TAG, lastError, e)
            false
        }
    }
}
