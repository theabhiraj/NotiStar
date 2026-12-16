package com.abhiraj.notistar

import android.accessibilityservice.AccessibilityService
import android.app.ActivityOptions
import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import android.text.TextUtils
import android.view.accessibility.AccessibilityEvent
import android.view.inputmethod.InputMethodManager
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
    private var pendingVerifyRunnable: Runnable? = null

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
        activeInstance = this
        NotistarEventBus.emitPermissionsRefresh()
        if (NotistarPrefs.getAppScreenGoalMinutes(this).isNotEmpty()) {
            evaluateForegroundLimitsAsync(periodicTrigger = false)
        }
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        if (event == null || event.eventType != AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED) return
        val pkg = event.packageName?.toString()?.trim()?.takeIf { it.isNotEmpty() } ?: return

        if (pkg == packageName) return
        if (TRANSIENT_OVERLAY_PACKAGES.contains(pkg) || isInputMethodPackage(pkg)) {
            // Do not overwrite active foreground app when keyboard or system UI overlays appear.
            evaluateForegroundLimitsAsync(periodicTrigger = false)
            return
        }

        if (ScreenTimeHelper.resolveHomeLauncherPackagesSet(this).contains(pkg)) {
            currentForegroundPkg = null
            evaluateForegroundLimitsAsync(periodicTrigger = false)
            return
        }

        currentForegroundPkg = pkg
        evaluateForegroundLimitsAsync(periodicTrigger = false)
    }

    private fun isInputMethodPackage(pkg: String): Boolean {
        return try {
            val imm = getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager ?: return false
            imm.enabledInputMethodList.any { it.packageName == pkg }
        } catch (_: Exception) {
            false
        }
    }

    private fun isScreenInteractive(): Boolean {
        return try {
            val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager ?: return true
            pm.isInteractive
        } catch (_: Exception) {
            true
        }
    }

    private fun evaluateForegroundLimitsAsync(periodicTrigger: Boolean) {
        if (serviceDestroyed) return
        val appGoals = NotistarPrefs.getAppScreenGoalMinutes(this)
        if (appGoals.isEmpty()) {
            mainHandler.post { cancelPeriodicCheck() }
            return
        }
        if (periodicTrigger && !isScreenInteractive()) {
            mainHandler.post { cancelPeriodicCheck() }
            return
        }

        val snapshotPkg = currentForegroundPkg
        try {
            workerExecutor.execute {
                if (serviceDestroyed) return@execute
                val usageByPkg = ScreenTimeHelper.getTodayUsageByPackageMap(
                    context = this,
                    forceSync = !periodicTrigger,
                )
                val candidates = LinkedHashSet<String>()
                if (snapshotPkg != null && (appGoals[snapshotPkg] ?: 0) > 0) {
                    candidates.add(snapshotPkg)
                }
                for (activePkg in ScreenTimeHelper.getActiveForegroundPackages()) {
                    if ((appGoals[activePkg] ?: 0) > 0) {
                        candidates.add(activePkg)
                    }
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

                    val blockerAlreadyOnTop = AppLimitBlockedActivity.isCurrentlyVisible &&
                        AppLimitBlockedActivity.activeBlockedPackage == pkg
                    if (blockerAlreadyOnTop) continue

                    val prevBlockedAt = lastBlockedAtByPkg[pkg] ?: 0L
                    if (periodicTrigger && (now - prevBlockedAt) < 1_000L) continue
                    lastBlockedAtByPkg[pkg] = now
                    pkgToBlock = pkg
                    blockedUsedMs = usedTodayMs
                    blockedLimitMinutes = limitMinutes
                    break
                }

                mainHandler.post {
                    if (serviceDestroyed) return@post
                    if (pkgToBlock != null) {
                        enforceBlockOnMainThread(pkgToBlock, blockedUsedMs, blockedLimitMinutes)
                    }
                    if (isScreenInteractive()) {
                        schedulePeriodicCheck()
                    }
                }
            }
        } catch (_: Exception) {
        }
    }

    private fun enforceBlockOnMainThread(
        pkgToBlock: String,
        usedMs: Long,
        limitMinutes: Int,
    ) {
        launchBlockerActivity(pkgToBlock, usedMs, limitMinutes)
        pendingVerifyRunnable?.let { mainHandler.removeCallbacks(it) }
        val verify = Runnable {
            pendingVerifyRunnable = null
            if (serviceDestroyed) return@Runnable
            val snoozedUntil = NotistarPrefs.getAppTempSnoozeUntil(this, pkgToBlock)
            if (snoozedUntil > System.currentTimeMillis()) return@Runnable
            val blockerVisible = AppLimitBlockedActivity.isCurrentlyVisible &&
                AppLimitBlockedActivity.activeBlockedPackage == pkgToBlock
            val stillActive = currentForegroundPkg == pkgToBlock ||
                ScreenTimeHelper.getActiveForegroundPackages().contains(pkgToBlock)
            if (!blockerVisible && stillActive) {
                // Fallback for BAL restrictions or delayed splash transitions: eject app to Home first.
                performGlobalAction(GLOBAL_ACTION_HOME)
                mainHandler.postDelayed({
                    if (!serviceDestroyed && !AppLimitBlockedActivity.isCurrentlyVisible) {
                        launchBlockerActivity(pkgToBlock, usedMs, limitMinutes)
                    }
                }, 140L)
            }
        }
        pendingVerifyRunnable = verify
        mainHandler.postDelayed(verify, 380L)
    }

    private fun launchBlockerActivity(
        pkgToBlock: String,
        usedMs: Long,
        limitMinutes: Int,
    ) {
        val blockIntent = Intent(this, AppLimitBlockedActivity::class.java).apply {
            addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP or
                    Intent.FLAG_ACTIVITY_EXCLUDE_FROM_RECENTS
            )
            putExtra(EXTRA_BLOCKED_PACKAGE, pkgToBlock)
            putExtra(EXTRA_USED_MS, usedMs)
            putExtra(EXTRA_LIMIT_MINUTES, limitMinutes)
        }
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                val opts = ActivityOptions.makeBasic()
                    .setPendingIntentBackgroundActivityStartMode(
                        ActivityOptions.MODE_BACKGROUND_ACTIVITY_START_ALLOWED
                    )
                    .toBundle()
                val pi = PendingIntent.getActivity(
                    this,
                    pkgToBlock.hashCode(),
                    blockIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                )
                pi.send(this, 0, null, null, null, null, opts)
            } else {
                startActivity(blockIntent)
            }
        } catch (_: Exception) {
            try {
                startActivity(blockIntent)
            } catch (_: Exception) {
            }
        }
    }

    private fun schedulePeriodicCheck() {
        if (serviceDestroyed || monitorScheduled) return
        monitorScheduled = true
        mainHandler.postDelayed(periodicCheckRunnable, 3_000L)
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
        if (activeInstance === this) {
            activeInstance = null
        }
        pendingVerifyRunnable?.let { mainHandler.removeCallbacks(it) }
        pendingVerifyRunnable = null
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

        @Volatile
        private var activeInstance: NotistarAppBlockerService? = null

        fun triggerImmediateCheck() {
            activeInstance?.let { instance ->
                if (!instance.serviceDestroyed) {
                    instance.evaluateForegroundLimitsAsync(periodicTrigger = false)
                }
            }
        }

        private val TRANSIENT_OVERLAY_PACKAGES = setOf(
            "android",
            "com.android.systemui",
            "com.android.permissioncontroller",
            "com.google.android.permissioncontroller",
            "com.android.intentresolver",
        )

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
