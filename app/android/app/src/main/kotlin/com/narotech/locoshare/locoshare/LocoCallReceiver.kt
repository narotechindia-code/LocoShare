package com.narotech.locoshare.locoshare

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.telephony.TelephonyManager

class LocoCallReceiver : BroadcastReceiver() {
    companion object {
        var onPhoneStateCallback: ((state: String, number: String) -> Unit)? = null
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
        val number = intent.getStringExtra(TelephonyManager.EXTRA_INCOMING_NUMBER) ?: "Incoming Call"
        onPhoneStateCallback?.invoke(state, number)
    }
}
