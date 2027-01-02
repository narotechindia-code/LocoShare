package com.narotech.locoshare.locoshare

import android.app.Notification
import android.app.PendingIntent
import android.app.RemoteInput
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.BitmapDrawable
import android.os.Build
import android.os.Bundle
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import android.util.Base64
import java.io.ByteArrayOutputStream
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ConcurrentLinkedQueue

class LocoNotificationListenerService : NotificationListenerService() {
    data class ReplyTarget(
        val pendingIntent: PendingIntent,
        val remoteInput: RemoteInput,
        val resultKey: String
    )

    companion object {
        @Volatile var isConnected = false
        @Volatile var capturedCount = 0
        @Volatile var instance: LocoNotificationListenerService? = null
        @Volatile var onNotificationPostedCallback: ((payload: Map<String, Any>) -> Unit)? = null
        @Volatile var onNotificationRemovedCallback: ((notifKey: String) -> Unit)? = null
        @Volatile var activeAnswerIntent: PendingIntent? = null
        @Volatile var activeDeclineIntent: PendingIntent? = null
        val replyTargets = ConcurrentHashMap<String, ReplyTarget>()
        val pendingQueue = ConcurrentLinkedQueue<Map<String, Any>>()
        private val iconCache = ConcurrentHashMap<String, String>()

        fun drainPending(cb: (payload: Map<String, Any>) -> Unit) {
            while (true) {
                val item = pendingQueue.poll() ?: break
                cb(item)
            }
        }

        fun cancelNotificationByKey(notifKey: String): Boolean {
            if (notifKey.isEmpty()) return false
            val svc = instance ?: return false
            return try {
                svc.cancelNotification(notifKey)
                replyTargets.remove(notifKey)
                true
            } catch (_: Exception) {
                false
            }
        }

        fun getActivePayloads(): List<Map<String, Any>> {
            val svc = instance ?: return emptyList()
            return try {
                val list = svc.activeNotifications ?: return emptyList()
                list.mapNotNull { svc.buildPayload(it, trackTargets = true) }
            } catch (_: Exception) {
                emptyList()
            }
        }

        fun sendReplyWithReason(context: Context, notifKey: String, replyText: String): Pair<Boolean, String> {
            if (notifKey.isEmpty() || replyText.isEmpty()) {
                return Pair(false, "Missing reply target or text")
            }
            var target = replyTargets[notifKey]
            // Fallback: re-scan active notifications if reply cache was cleared or service restarted
            if (target == null) {
                val svc = instance
                if (svc != null) {
                    try {
                        val sbn = svc.activeNotifications?.firstOrNull { it.key == notifKey }
                        if (sbn != null) {
                            svc.buildPayload(sbn, trackTargets = true)
                            target = replyTargets[notifKey]
                        }
                    } catch (_: Exception) {}
                }
            }
            if (target == null) {
                return Pair(false, "Notification is no longer active or reply action expired")
            }
            return try {
                val intent = Intent()
                val bundle = Bundle()
                bundle.putCharSequence(target.resultKey, replyText)
                RemoteInput.addResultsToIntent(arrayOf(target.remoteInput), intent, bundle)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                    RemoteInput.setResultsSource(intent, RemoteInput.SOURCE_FREE_FORM_INPUT)
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                    val opts = android.app.ActivityOptions.makeBasic()
                        .setPendingIntentBackgroundActivityStartMode(
                            android.app.ActivityOptions.MODE_BACKGROUND_ACTIVITY_START_ALLOWED
                        )
                    target.pendingIntent.send(context, 0, intent, null, null, null, opts.toBundle())
                } else {
                    target.pendingIntent.send(context, 0, intent)
                }
                Pair(true, "")
            } catch (e: PendingIntent.CanceledException) {
                replyTargets.remove(notifKey)
                Pair(false, "Notification was dismissed on phone")
            } catch (e: Exception) {
                Pair(false, e.message ?: e.javaClass.simpleName)
            }
        }

        fun sendReply(context: Context, notifKey: String, replyText: String): Boolean {
            return sendReplyWithReason(context, notifKey, replyText).first
        }
    }

    override fun onListenerConnected() {
        super.onListenerConnected()
        instance = this
        isConnected = true
    }

    override fun onListenerDisconnected() {
        super.onListenerDisconnected()
        isConnected = false
        if (instance === this) instance = null
    }

    private fun resolveAppName(pkg: String): String {
        return try {
            val ai = packageManager.getApplicationInfo(pkg, 0)
            packageManager.getApplicationLabel(ai).toString().trim().ifEmpty { pkg }
        } catch (_: Exception) {
            pkg.substringAfterLast('.').replaceFirstChar { it.uppercase() }.ifEmpty { pkg }
        }
    }

    private fun resolveAppIconBase64(pkg: String): String {
        iconCache[pkg]?.let { return it }
        return try {
            val drawable = packageManager.getApplicationIcon(pkg)
            val size = 64
            val bmp = if (drawable is BitmapDrawable && drawable.bitmap != null &&
                drawable.bitmap.width == size && drawable.bitmap.height == size
            ) {
                drawable.bitmap
            } else {
                val out = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
                val canvas = Canvas(out)
                drawable.setBounds(0, 0, size, size)
                drawable.draw(canvas)
                out
            }
            val baos = ByteArrayOutputStream()
            bmp.compress(Bitmap.CompressFormat.PNG, 90, baos)
            val encoded = Base64.encodeToString(baos.toByteArray(), Base64.NO_WRAP)
            if (iconCache.size < 120) iconCache[pkg] = encoded
            encoded
        } catch (_: Exception) {
            ""
        }
    }

    private fun buildPayload(sbn: StatusBarNotification, trackTargets: Boolean): Map<String, Any>? {
        val pkg = sbn.packageName ?: return null
        if (pkg == packageName) return null // Never mirror LocoShare's own notifications
        val notif = sbn.notification ?: return null
        val extras = notif.extras
        val notifKey = sbn.key ?: "$pkg:${sbn.id}"

        // 1. Capture CallStyle PendingIntents (Android 12+) regardless of language/OEM
        if (trackTargets && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && extras != null) {
            val extraAnswer = extras.getParcelable(Notification.EXTRA_ANSWER_INTENT, PendingIntent::class.java)
            val extraDecline = extras.getParcelable(Notification.EXTRA_DECLINE_INTENT, PendingIntent::class.java)
            val extraHangUp = extras.getParcelable(Notification.EXTRA_HANG_UP_INTENT, PendingIntent::class.java)
            if (extraAnswer != null) activeAnswerIntent = extraAnswer
            if (extraDecline != null) activeDeclineIntent = extraDecline
            else if (extraHangUp != null) activeDeclineIntent = extraHangUp
        }

        // 2. Inspect notification actions for calls & inline RemoteInput replies
        val actions = notif.actions
        val isCallNotif = notif.category == Notification.CATEGORY_CALL ||
            pkg.contains("dialer", ignoreCase = true) ||
            pkg.contains("telecom", ignoreCase = true) ||
            pkg.contains("incallui", ignoreCase = true) ||
            pkg.contains("callui", ignoreCase = true) ||
            pkg.equals("com.android.phone", ignoreCase = true)

        var canReply = false
        if (actions != null && actions.isNotEmpty()) {
            for (action in actions) {
                val label = action.title?.toString()?.lowercase() ?: ""
                if (trackTargets && isCallNotif) {
                    val isAccept = label.contains("answer") ||
                        label.contains("accept") ||
                        label.contains("pick up")
                    val isReject = label.contains("decline") ||
                        label.contains("reject") ||
                        label.contains("dismiss") ||
                        label.contains("hang up") ||
                        label.contains("end call")
                    if (isAccept && action.actionIntent != null) {
                        activeAnswerIntent = action.actionIntent
                    } else if (isReject && action.actionIntent != null) {
                        activeDeclineIntent = action.actionIntent
                    }
                }
                val rInputs = action.remoteInputs
                if (rInputs != null && rInputs.isNotEmpty() && action.actionIntent != null) {
                    val first = rInputs.firstOrNull { it.allowFreeFormInput } ?: rInputs[0]
                    if (first.resultKey != null) {
                        if (trackTargets) {
                            replyTargets[notifKey] = ReplyTarget(
                                pendingIntent = action.actionIntent,
                                remoteInput = first,
                                resultKey = first.resultKey
                            )
                        }
                        canReply = true
                    }
                }
            }
        }

        // Bound reply target cache to avoid unbounded memory growth
        if (trackTargets && replyTargets.size > 60) {
            val iter = replyTargets.keys.iterator()
            if (iter.hasNext()) {
                iter.next()
                iter.remove()
            }
        }

        // BUG-001: Call state popup is already delivered by LocoCallReceiver.
        // We still extracted CallStyle Answer/Decline PendingIntents above so PC buttons work,
        // then suppress mirroring the duplicate dialer notification.
        if (isCallNotif) return null

        val cat = notif.category ?: ""
        val importantCat = cat == Notification.CATEGORY_CALL ||
            cat == Notification.CATEGORY_MESSAGE ||
            cat == Notification.CATEGORY_EMAIL ||
            cat == Notification.CATEGORY_SOCIAL ||
            cat == Notification.CATEGORY_REMINDER ||
            cat == Notification.CATEGORY_ALARM

        if (!importantCat && (notif.flags and Notification.FLAG_ONGOING_EVENT) != 0) return null
        if ((notif.flags and Notification.FLAG_GROUP_SUMMARY) != 0) return null
        if (extras == null) return null

        var title = (extras.getCharSequence(Notification.EXTRA_TITLE)
            ?: extras.getCharSequence(Notification.EXTRA_TITLE_BIG)
            ?: extras.getCharSequence(Notification.EXTRA_CONVERSATION_TITLE))?.toString()?.trim() ?: ""

        var text = (extras.getCharSequence(Notification.EXTRA_BIG_TEXT)
            ?: extras.getCharSequence(Notification.EXTRA_TEXT)
            ?: extras.getCharSequence(Notification.EXTRA_SUB_TEXT))?.toString()?.trim() ?: ""

        // Extract MessagingStyle (WhatsApp, Telegram, SMS/Messages, Signal)
        if (text.isEmpty() && Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            try {
                @Suppress("DEPRECATION")
                val msgs = extras.getParcelableArray(Notification.EXTRA_MESSAGES)
                if (msgs != null && msgs.isNotEmpty()) {
                    val last = msgs.last() as? Bundle
                    val msgText = last?.getCharSequence("text")?.toString()?.trim() ?: ""
                    val sender = last?.getCharSequence("sender")?.toString()?.trim() ?: ""
                    if (msgText.isNotEmpty()) text = msgText
                    if (title.isEmpty() && sender.isNotEmpty()) title = sender
                }
            } catch (_: Exception) {}
        }

        // Extract InboxStyle (Gmail / multi-line alerts)
        if (text.isEmpty()) {
            try {
                val lines = extras.getCharSequenceArray(Notification.EXTRA_TEXT_LINES)
                if (lines != null && lines.isNotEmpty()) {
                    text = lines.last().toString().trim()
                }
            } catch (_: Exception) {}
        }

        if (title.isEmpty() && text.isEmpty()) return null

        // Detect Android 15 OTP/2FA redaction so we don't show a broken Reply input
        val isRedactedSensitive = text.contains("Sensitive notification content hidden", ignoreCase = true) ||
            text.contains("Content hidden", ignoreCase = true)
        if (isRedactedSensitive) {
            canReply = false
            text = "Hidden by Android 15 OTP privacy protection. Open Messages on your phone to view it."
        }

        val appName = resolveAppName(pkg)
        val appIconBase64 = resolveAppIconBase64(pkg)
        return mapOf<String, Any>(
            "pkg" to pkg,
            "appName" to appName,
            "appIconBase64" to appIconBase64,
            "notifKey" to notifKey,
            "canReply" to canReply,
            "title" to if (title.isEmpty()) appName else title,
            "text" to text,
            "timestampMs" to sbn.postTime
        )
    }

    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        if (sbn == null) return
        val payload = buildPayload(sbn, trackTargets = true) ?: return
        capturedCount++
        val cb = onNotificationPostedCallback
        if (cb != null) {
            cb.invoke(payload)
        } else {
            pendingQueue.add(payload)
            while (pendingQueue.size > 30) pendingQueue.poll()
        }
    }

    override fun onNotificationRemoved(sbn: StatusBarNotification?) {
        if (sbn == null) return
        val key = sbn.key ?: return
        replyTargets.remove(key)
        onNotificationRemovedCallback?.invoke(key)
        val notif = sbn.notification ?: return
        if (notif.category == Notification.CATEGORY_CALL) {
            activeAnswerIntent = null
            activeDeclineIntent = null
        }
    }
}
