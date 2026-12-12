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
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors

class NotistarAppBlockerService : AccessibilityService() {

    private val lastBlockedAtByPkg = ConcurrentHashMap<String, Long>()
    @Volatile
    private var currentForegroundPkg: String? = null
    @Volatile
    private var serviceDestroyed = false
    private val mainHandler = Handler(Looper.getMainLooper())
    private val workerExecutor = Executors.newSingleThreadExecutor()
    private var monitorScheduled = false

    private val periodicCheckRunnable = object : Runnable {
        override fun run() {
            monitorScheduled = false
            if (serviceDestroyed) return
            evaluateForegroundLimitsAsync(periodicTrigger = true)
        }
    }

    override fun onServiceConnected() {
        super.onServiceConnected()
        serviceDestroyed = false
        isServiceConnected = true
        NotistarEventBus.emitPermissionsRefresh()
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        if (event == null || event.eventType != AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED) return
        val pkg = event.packageName?.toString()?.trim()?.takeIf { it.isNotEmpty() } ?: return

        if (pkg == packageName || pkg == "android" || pkg == "com.android.systemui") return

        currentForegroundPkg = pkg
        evaluateForegroundLimitsAsync(periodicTrigger = false)
    }

    private fun evaluateForegroundLimitsAsync(periodicTrigger: Boolean) {
        if (serviceDestroyed) return
        val appGoals = NotistarPrefs.getAppScreenGoalMinutes(this)
        if (appGoals.isEmpty()) {
            mainHandler.post { cancelPeriodicCheck() }
            return
        }

        val snapshotPkg = currentForegroundPkg
        try {
            workerExecutor.execute {
                if (serviceDestroyed) return@execute
                val usageByPkg = ScreenTimeHelper.getTodayUsageByPackageMap(this)
                val candidates = LinkedHashSet<String>()
                if (snapshotPkg != null && (appGoals[snapshotPkg] ?: 0) > 0) {
                    candidates.add(snapshotPkg)
                }
                for (activePkg in ScreenTimeHelper.getActiveForegroundPackages()) {
                    if ((appGoals[activePkg] ?: 0) > 0) {
                        candidates.add(activePkg)
                    }
                }

                if (candidates.isEmpty()) {
                    mainHandler.post { cancelPeriodicCheck() }
                    return@execute
                }

                val now = System.currentTimeMillis()
                var pkgToBlock: String? = null
                var blockedUsedMs = 0L
                var blockedLimitMinutes = 0

                for (pkg in candidates) {
                    val limitMinutes = appGoals[pkg] ?: 0
                    if (limitMinutes <= 0) continue
                    val snoozedUntil = NotistarPrefs.getAppTempSnoozeUntil(this, pkg)
                    if (snoozedUntil > now) continue

                    val limitMs = limitMinutes.toLong() * 60_000L
                    val usedTodayMs = usageByPkg[pkg] ?: 0L
                    if (usedTodayMs < limitMs) continue

                    val prevBlockedAt = lastBlockedAtByPkg[pkg] ?: 0L
                    if ((now - prevBlockedAt) < 1200L) continue
                    lastBlockedAtByPkg[pkg] = now
                    pkgToBlock = pkg
                    blockedUsedMs = usedTodayMs
                    blockedLimitMinutes = limitMinutes
                    break
                }

                mainHandler.post {
                    if (serviceDestroyed) return@post
                    if (pkgToBlock != null) {
                        val blockIntent = Intent(this, AppLimitBlockedActivity::class.java).apply {
                            addFlags(
                                Intent.FLAG_ACTIVITY_NEW_TASK or
                                    Intent.FLAG_ACTIVITY_CLEAR_TOP or
                                    Intent.FLAG_ACTIVITY_NO_HISTORY or
                                    Intent.FLAG_ACTIVITY_EXCLUDE_FROM_RECENTS
                            )
                            putExtra(EXTRA_BLOCKED_PACKAGE, pkgToBlock)
                            putExtra(EXTRA_USED_MS, blockedUsedMs)
                            putExtra(EXTRA_LIMIT_MINUTES, blockedLimitMinutes)
                        }
                        try {
                            startActivity(blockIntent)
                        } catch (_: Exception) {
                        }
                    }
                    if (!periodicTrigger || pkgToBlock == null) {
                        schedulePeriodicCheck()
                    }
                }
            }
        } catch (_: Exception) {
        }
    }

    private fun schedulePeriodicCheck() {
        if (serviceDestroyed || monitorScheduled) return
        monitorScheduled = true
        mainHandler.postDelayed(periodicCheckRunnable, 10_000L)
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
        serviceDestroyed = true
        cancelPeriodicCheck()
        mainHandler.removeCallbacksAndMessages(null)
        workerExecutor.shutdownNow()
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
