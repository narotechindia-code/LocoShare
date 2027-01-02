package com.narotech.locoshare.locoshare

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.telephony.TelephonyManager

class LocoCallReceiver : BroadcastReceiver() {
    companion object {
        var onPhoneStateCallback: ((state: String, number: String) -> Unit)? = null
        @Volatile private var lastState = ""
        @Volatile private var lastNumber = ""
        @Volatile private var lastEmitMs = 0L
    }

    override fun onReceive(context: Context?, intent: Intent?) {
        if (intent?.action != TelephonyManager.ACTION_PHONE_STATE_CHANGED) return
        val state = intent.getStringExtra(TelephonyManager.EXTRA_STATE) ?: return
        if (state == TelephonyManager.EXTRA_STATE_IDLE) {
            LocoNotificationListenerService.activeAnswerIntent = null
            LocoNotificationListenerService.activeDeclineIntent = null
        } else if (state == TelephonyManager.EXTRA_STATE_OFFHOOK) {
            LocoNotificationListenerService.activeAnswerIntent = null
        }
        @Suppress("DEPRECATION")
        val rawNumber = intent.getStringExtra(TelephonyManager.EXTRA_INCOMING_NUMBER)?.trim().orEmpty()
        val number = if (rawNumber.isNotEmpty()) rawNumber else "Incoming Call"
        val now = System.currentTimeMillis()

        // BUG-001: Many OEM/dual-SIM Android builds fire two identical RINGING broadcasts
        // within a few hundred ms. Suppress exact duplicates (still allow upgrading generic label to real number).
        val isDupRinging = state == TelephonyManager.EXTRA_STATE_RINGING &&
            lastState == TelephonyManager.EXTRA_STATE_RINGING &&
            (now - lastEmitMs) < 3500L &&
            (number == lastNumber || (number == "Incoming Call" && lastNumber.isNotEmpty() && lastNumber != "Incoming Call"))
        if (isDupRinging) return

        val isDupSame = state == lastState && number == lastNumber && (now - lastEmitMs) < 1200L
        if (isDupSame) return

        lastState = state
        lastNumber = number
        lastEmitMs = now
        onPhoneStateCallback?.invoke(state, number)
    }
}
