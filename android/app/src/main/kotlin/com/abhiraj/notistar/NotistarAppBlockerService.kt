package com.abhiraj.notistar

import android.accessibilityservice.AccessibilityService
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.text.TextUtils
import android.view.accessibility.AccessibilityEvent

class NotistarAppBlockerService : AccessibilityService() {

    private var lastBlockedPkg: String? = null
    private var lastBlockedAt: Long = 0L
    private var currentForegroundPkg: String? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private var monitorScheduled = false

    private val periodicCheckRunnable = object : Runnable {
        override fun run() {
            monitorScheduled = false
            val pkg = currentForegroundPkg ?: return
            val limitMinutes = NotistarPrefs.getAppScreenGoalMinutes(this@NotistarAppBlockerService)[pkg] ?: 0
            if (limitMinutes <= 0) return
            checkAndBlockIfOverLimit(pkg)
            schedulePeriodicCheck()
        }
    }

    override fun onServiceConnected() {
        super.onServiceConnected()
        isServiceConnected = true
        NotistarEventBus.emitPermissionsRefresh()
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        if (event == null || event.eventType != AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED) return
        val pkg = event.packageName?.toString()?.trim()?.takeIf { it.isNotEmpty() } ?: return

        if (pkg == packageName || pkg == "android" || pkg == "com.android.systemui") return

        currentForegroundPkg = pkg
        val appGoals = NotistarPrefs.getAppScreenGoalMinutes(this)
        val limitMinutes = appGoals[pkg] ?: 0
        if (limitMinutes <= 0) {
            cancelPeriodicCheck()
            return
        }

        checkAndBlockIfOverLimit(pkg)
        schedulePeriodicCheck()
    }

    private fun checkAndBlockIfOverLimit(pkg: String) {
        val appGoals = NotistarPrefs.getAppScreenGoalMinutes(this)
        val limitMinutes = appGoals[pkg] ?: 0
        if (limitMinutes <= 0) return

        val now = System.currentTimeMillis()
        val snoozedUntil = NotistarPrefs.getAppTempSnoozeUntil(this, pkg)
        if (snoozedUntil > now) return

        val limitMs = limitMinutes.toLong() * 60_000L
        val usedTodayMs = ScreenTimeHelper.getTodayPackageUsageMs(this, pkg)
        if (usedTodayMs < limitMs) return

        // Avoid rapid duplicate launches for the same window transition.
        if (lastBlockedPkg == pkg && (now - lastBlockedAt) < 1200L) return
        lastBlockedPkg = pkg
        lastBlockedAt = now

        val blockIntent = Intent(this, AppLimitBlockedActivity::class.java).apply {
            addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_NO_HISTORY or
                    Intent.FLAG_ACTIVITY_EXCLUDE_FROM_RECENTS
            )
            putExtra(EXTRA_BLOCKED_PACKAGE, pkg)
            putExtra(EXTRA_USED_MS, usedTodayMs)
            putExtra(EXTRA_LIMIT_MINUTES, limitMinutes)
        }
        try {
            startActivity(blockIntent)
        } catch (_: Exception) {
        }
    }

    private fun schedulePeriodicCheck() {
        if (monitorScheduled) return
        monitorScheduled = true
        mainHandler.postDelayed(periodicCheckRunnable, 15_000L)
    }

    private fun cancelPeriodicCheck() {
        if (!monitorScheduled) return
        mainHandler.removeCallbacks(periodicCheckRunnable)
        monitorScheduled = false
    }

    override fun onInterrupt() {
        cancelPeriodicCheck()
    }

    override fun onDestroy() {
        cancelPeriodicCheck()
        mainHandler.removeCallbacksAndMessages(null)
        isServiceConnected = false
        NotistarEventBus.emitPermissionsRefresh()
        super.onDestroy()
    }

    companion object {
        @Volatile
        var isServiceConnected: Boolean = false
            private set

        const val EXTRA_BLOCKED_PACKAGE = "blocked_package"
        const val EXTRA_USED_MS = "used_ms"
        const val EXTRA_LIMIT_MINUTES = "limit_minutes"

        fun isAccessibilityEnabled(context: Context): Boolean {
            if (isServiceConnected) return true
            return try {
                val enabled = Settings.Secure.getInt(
                    context.contentResolver,
                    Settings.Secure.ACCESSIBILITY_ENABLED,
                    0
                )
                if (enabled != 1) return false
                val settingValue = Settings.Secure.getString(
                    context.contentResolver,
                    Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES
                ) ?: return false
                val expected = ComponentName(context, NotistarAppBlockerService::class.java).flattenToString()
                val splitter = TextUtils.SimpleStringSplitter(':')
                splitter.setString(settingValue)
                while (splitter.hasNext()) {
                    if (splitter.next().equals(expected, ignoreCase = true)) {
                        return true
                    }
                }
                false
            } catch (_: Exception) {
                false
            }
        }
    }
}
