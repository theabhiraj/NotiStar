package com.abhiraj.notistar

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.telephony.TelephonyManager
import java.util.concurrent.Executors

class PhoneCallReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent?) {
        if (intent?.action != TelephonyManager.ACTION_PHONE_STATE_CHANGED) return
        val state = intent.getStringExtra(TelephonyManager.EXTRA_STATE) ?: return
        if (state != TelephonyManager.EXTRA_STATE_IDLE) return
        if (!CallLogSyncHelper.isCallLogPermissionGranted(context)) return

        val pendingResult = goAsync()
        val appContext = context.applicationContext
        Handler(Looper.getMainLooper()).postDelayed({
            syncExecutor.execute {
                try {
                    CallLogSyncHelper.syncRecentCalls(appContext, limit = 15)
                } finally {
                    pendingResult.finish()
                }
            }
        }, 1500L)
    }

    companion object {
        private val syncExecutor = Executors.newSingleThreadExecutor()
    }
}
