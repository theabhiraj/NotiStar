package com.abhiraj.notistar

import android.app.Notification
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.database.ContentObserver
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.Parcelable
import android.provider.CallLog
import android.provider.Settings
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors

class NotistarListenerService : NotificationListenerService() {

    private val dbExecutor = Executors.newSingleThreadExecutor()
    private val appNameCache = ConcurrentHashMap<String, String>()
    private var callLogObserver: ContentObserver? = null

    override fun onListenerConnected() {
        super.onListenerConnected()
        isServiceConnected = true
        activeInstance = this
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            try {
                migrateNotificationFilter(
                    FLAG_FILTER_TYPE_CONVERSATIONS or
                        FLAG_FILTER_TYPE_ALERTING or
                        FLAG_FILTER_TYPE_SILENT or
                        FLAG_FILTER_TYPE_ONGOING,
                    emptyList()
                )
            } catch (_: Exception) {
                // Ignore if OS rejects migration after manual user override
            }
        }
        NotistarEventBus.emitServiceStatusChanged(true)
        if (NotistarPrefs.isKeepAliveEnabled(applicationContext)) {
            NotistarKeepAliveService.startIfPermitted(applicationContext)
        }
        registerCallLogObserverIfPermitted()
        submitDbTask {
            CallLogSyncHelper.syncRecentCalls(applicationContext, limit = 50)
        }
        try {
            activeNotifications?.forEach { sbn ->
                processPostedNotification(sbn)
            }
        } catch (_: Exception) {
            // Ignore if active notifications cannot be queried yet
        }
    }

    override fun onListenerDisconnected() {
        super.onListenerDisconnected()
        isServiceConnected = false
        NotistarEventBus.emitServiceStatusChanged(false)
        requestRebindIfNeeded(applicationContext)
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        super.onTaskRemoved(rootIntent)
        requestRebindIfNeeded(applicationContext)
        if (NotistarPrefs.isKeepAliveEnabled(applicationContext)) {
            NotistarKeepAliveService.startIfPermitted(applicationContext)
        }
    }

    override fun onDestroy() {
        isServiceConnected = false
        if (activeInstance === this) {
            activeInstance = null
        }
        unregisterCallLogObserver()
        NotistarEventBus.emitServiceStatusChanged(false)
        dbExecutor.shutdown()
        super.onDestroy()
    }

    private fun registerCallLogObserverIfPermitted() {
        if (callLogObserver != null) return
        if (!CallLogSyncHelper.isCallLogPermissionGranted(applicationContext)) return
        val observer = object : ContentObserver(Handler(Looper.getMainLooper())) {
            override fun onChange(selfChange: Boolean) {
                submitDbTask {
                    CallLogSyncHelper.syncRecentCalls(applicationContext, limit = 20)
                }
            }
        }
        try {
            contentResolver.registerContentObserver(CallLog.Calls.CONTENT_URI, true, observer)
            callLogObserver = observer
        } catch (_: Exception) {
            // Ignore if observer registration fails
        }
    }

    private fun unregisterCallLogObserver() {
        val observer = callLogObserver ?: return
        callLogObserver = null
        try {
            contentResolver.unregisterContentObserver(observer)
        } catch (_: Exception) {
            // Ignore
        }
    }

    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        processPostedNotification(sbn)
    }

    private fun processPostedNotification(sbn: StatusBarNotification?) {
        if (sbn == null) return
        val rawPkg = sbn.packageName ?: return
        if (rawPkg == applicationContext.packageName) return

        val ctx = applicationContext
        val pkg = canonicalizePackage(ctx, rawPkg)
        if (!NotistarPrefs.isCaptureEnabled(ctx)) return

        val notification = sbn.notification ?: return
        val isOngoing = (notification.flags and Notification.FLAG_ONGOING_EVENT) != 0 || !sbn.isClearable
        if (isOngoing && NotistarPrefs.isIgnoreOngoing(ctx)) return

        val isGroupSummary = (notification.flags and Notification.FLAG_GROUP_SUMMARY) != 0
        if (isGroupSummary && NotistarPrefs.isIgnoreGroupSummary(ctx)) return

        val extras = notification.extras ?: Bundle.EMPTY
        if (isOngoing) {
            val maxProgress = extras.getInt(Notification.EXTRA_PROGRESS_MAX, 0)
            val progress = extras.getInt(Notification.EXTRA_PROGRESS, 0)
            val indeterminate = extras.getBoolean(Notification.EXTRA_PROGRESS_INDETERMINATE, false)
            if (maxProgress > 0 && !indeterminate && progress in 1 until maxProgress) {
                return
            }
        }
        val callPersonName = extractCallPersonName(extras)
        val title = firstNonBlank(
            extras.getCharSequence(Notification.EXTRA_TITLE_BIG)?.toString(),
            extras.getCharSequence(Notification.EXTRA_TITLE)?.toString(),
            callPersonName,
        )
        val ticker = notification.tickerText?.toString()?.trim()?.takeIf { it.isNotEmpty() }
        val rawText = firstNonBlank(
            extras.getCharSequence(Notification.EXTRA_TEXT)?.toString(),
            ticker,
        )
        val bigText = extractExpandedText(extras)
        val subText = extras.getCharSequence(Notification.EXTRA_SUB_TEXT)?.toString()?.trim()?.takeIf { it.isNotEmpty() }
        val summaryText = extras.getCharSequence(Notification.EXTRA_SUMMARY_TEXT)?.toString()?.trim()?.takeIf { it.isNotEmpty() }
        val conversationTitle = extras.getCharSequence(Notification.EXTRA_CONVERSATION_TITLE)?.toString()?.trim()?.takeIf { it.isNotEmpty() }

        val category = notification.category
        val isCall = category == Notification.CATEGORY_CALL
        val text = rawText ?: if (isCall) subText ?: "Call" else null

        if (title == null && text == null && bigText == null) {
            return
        }

        val notificationKey = sbn.key
        val channelId = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) notification.channelId else null
        val postedAt = sbn.postTime.takeIf { it > 0 } ?: System.currentTimeMillis()
        val capturedAt = System.currentTimeMillis()
        val dedupWindowMs = NotistarPrefs.getDedupWindowMs(ctx)

        submitDbTask {
            try {
                val appName = resolveAppName(pkg)
                val hashInput = "$pkg|${title.orEmpty()}|${text.orEmpty()}|${bigText.orEmpty()}"
                val contentHash = sha256(hashInput)

                val inserted = NotificationDatabaseHelper.getInstance(ctx).insertNotificationIfNotDuplicate(
                    notificationKey = notificationKey,
                    packageName = pkg,
                    appName = appName,
                    title = title,
                    text = text,
                    bigText = bigText,
                    subText = subText,
                    summaryText = summaryText,
                    conversationTitle = conversationTitle,
                    category = category,
                    channelId = channelId,
                    postedAt = postedAt,
                    capturedAt = capturedAt,
                    isOngoing = isOngoing,
                    isGroupSummary = isGroupSummary,
                    contentHash = contentHash,
                    dedupWindowMs = dedupWindowMs,
                )

                if (inserted != null) {
                    NotistarEventBus.emitNotificationAdded(inserted)
                }
            } catch (_: Exception) {
                // Keep listener resilient against malformed notification payloads
            }
        }
    }

    override fun onNotificationRemoved(sbn: StatusBarNotification?) {
        val key = sbn?.key ?: return
        val pkg = sbn.packageName ?: return
        if (pkg == applicationContext.packageName) return

        val removedAt = System.currentTimeMillis()
        val ctx = applicationContext
        submitDbTask {
            try {
                NotificationDatabaseHelper.getInstance(ctx).markNotificationRemoved(key, removedAt)
                NotistarEventBus.emitNotificationRemoved(key, removedAt)
            } catch (_: Exception) {
                // Ignore DB errors during removal
            }
        }
    }

    private fun submitDbTask(task: Runnable) {
        if (dbExecutor.isShutdown) return
        try {
            dbExecutor.execute(task)
        } catch (_: Exception) {
            // Service is tearing down
        }
    }

    @Suppress("DEPRECATION")
    private fun extractCallPersonName(extras: Bundle): String? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) return null
        val person = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            extras.getParcelable("android.callPerson", android.app.Person::class.java)
        } else {
            extras.getParcelable("android.callPerson")
        }
        return person?.name?.toString()?.trim()?.takeIf { it.isNotEmpty() }
    }

    private fun extractExpandedText(extras: Bundle): String? {
        val explicitBigText = extras.getCharSequence(Notification.EXTRA_BIG_TEXT)?.toString()?.trim()
        if (!explicitBigText.isNullOrEmpty()) {
            return explicitBigText
        }

        val messageLines = extractMessagingStyleLines(extras)
        if (!messageLines.isNullOrEmpty()) {
            return messageLines
        }

        val textLines = extras.getCharSequenceArray(Notification.EXTRA_TEXT_LINES)
        if (textLines != null && textLines.isNotEmpty()) {
            val joined = textLines.mapNotNull { it?.toString()?.trim()?.takeIf { s -> s.isNotEmpty() } }
                .joinToString("\n")
            if (joined.isNotEmpty()) return joined
        }

        return null
    }

    @Suppress("DEPRECATION")
    private fun extractMessagingStyleLines(extras: Bundle): String? {
        val parcelables: Array<Parcelable>? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            extras.getParcelableArray(Notification.EXTRA_MESSAGES, Parcelable::class.java)
        } else {
            extras.getParcelableArray(Notification.EXTRA_MESSAGES)
        }
        if (parcelables.isNullOrEmpty()) return null

        val lines = mutableListOf<String>()
        for (item in parcelables) {
            val bundle = item as? Bundle ?: continue
            val msgText = bundle.getCharSequence("text")?.toString()?.trim()
            if (msgText.isNullOrEmpty()) continue
            var sender = bundle.getCharSequence("sender")?.toString()?.trim()
            if (sender.isNullOrEmpty() && Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                val person = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    bundle.getParcelable("sender_person", android.app.Person::class.java)
                } else {
                    bundle.getParcelable("sender_person")
                }
                sender = person?.name?.toString()?.trim()
            }
            if (!sender.isNullOrEmpty()) {
                lines.add("$sender: $msgText")
            } else {
                lines.add(msgText)
            }
        }
        return if (lines.isEmpty()) null else lines.joinToString("\n")
    }

    private fun canonicalizePackage(context: Context, pkg: String): String {
        return when (pkg) {
            "com.samsung.android.incallui",
            "com.android.incallui",
            "com.android.server.telecom" -> CallLogSyncHelper.resolveDefaultDialerPackage(context)
            else -> pkg
        }
    }

    private fun resolveAppName(packageName: String): String {
        appNameCache[packageName]?.let { return it }
        val resolved = try {
            val pm = applicationContext.packageManager
            val appInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                pm.getApplicationInfo(packageName, PackageManager.ApplicationInfoFlags.of(0))
            } else {
                @Suppress("DEPRECATION")
                pm.getApplicationInfo(packageName, 0)
            }
            pm.getApplicationLabel(appInfo).toString().ifBlank { packageName }
        } catch (_: Exception) {
            packageName
        }
        appNameCache[packageName] = resolved
        return resolved
    }

    private fun firstNonBlank(vararg values: String?): String? {
        for (v in values) {
            val trimmed = v?.trim()
            if (!trimmed.isNullOrEmpty()) return trimmed
        }
        return null
    }

    private fun sha256(input: String): String {
        val digest = MessageDigest.getInstance("SHA-256").digest(input.toByteArray(Charsets.UTF_8))
        return digest.joinToString("") { "%02x".format(it) }
    }

    companion object {
        @Volatile
        var isServiceConnected: Boolean = false

        @Volatile
        private var activeInstance: NotistarListenerService? = null

        fun onCallLogPermissionGranted() {
            val instance = activeInstance ?: return
            instance.registerCallLogObserverIfPermitted()
            instance.submitDbTask {
                CallLogSyncHelper.syncRecentCalls(instance.applicationContext, limit = 100)
            }
        }

        fun isNotificationAccessGranted(context: Context): Boolean {
            val enabledListeners = Settings.Secure.getString(
                context.contentResolver,
                "enabled_notification_listeners"
            ) ?: return false
            val componentName = ComponentName(context, NotistarListenerService::class.java)
            val flat = componentName.flattenToString()
            val shortFlat = componentName.flattenToShortString()
            return enabledListeners.split(':').any { entry ->
                entry.equals(flat, ignoreCase = true) || entry.equals(shortFlat, ignoreCase = true)
            }
        }

        fun requestRebindIfNeeded(context: Context) {
            if (!isNotificationAccessGranted(context)) return
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                try {
                    requestRebind(ComponentName(context, NotistarListenerService::class.java))
                } catch (_: Exception) {
                    // System will still bind automatically when ready
                }
            }
        }
    }
}
