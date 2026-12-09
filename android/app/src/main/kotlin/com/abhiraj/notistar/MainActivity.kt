package com.abhiraj.notistar

import android.Manifest
import android.app.Activity
import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.Drawable
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {

    private val ioExecutor = Executors.newCachedThreadPool()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val iconCache = ConcurrentHashMap<String, ByteArray>()

    private var pendingExportResult: MethodChannel.Result? = null
    private var pendingExportFile: File? = null
    private var pendingImportResult: MethodChannel.Result? = null
    @Volatile
    private var lastPermissionSnapshot: String? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, METHOD_CHANNEL)
            .setMethodCallHandler { call, result ->
                handleMethodCall(call, result)
            }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, EVENT_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    NotistarEventBus.attach(events)
                }

                override fun onCancel(arguments: Any?) {
                    NotistarEventBus.attach(null)
                }
            })
    }

    override fun onResume() {
        super.onResume()
        refreshSystemBindings()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) {
            refreshSystemBindings()
            emitPermissionsIfChanged()
            mainHandler.postDelayed({ emitPermissionsIfChanged() }, 400L)
            mainHandler.postDelayed({ emitPermissionsIfChanged() }, 1100L)
        }
    }

    private fun currentPermissionSnapshot(): String {
        val status = buildStatusMap()
        val usage = ScreenTimeHelper.isUsageAccessGranted(this)
        val guard = NotistarAppBlockerService.isAccessibilityEnabled(this)
        return "${status["notificationAccessGranted"]}|${status["listenerConnected"]}|" +
            "${status["batteryOptimizationIgnored"]}|${status["keepAliveRunning"]}|" +
            "${status["postNotificationsGranted"]}|${status["callLogGranted"]}|$usage|$guard"
    }

    private fun emitPermissionsIfChanged() {
        val snap = currentPermissionSnapshot()
        if (snap != lastPermissionSnapshot) {
            lastPermissionSnapshot = snap
            NotistarEventBus.emitPermissionsRefresh()
        }
    }

    private fun refreshSystemBindings() {
        NotistarListenerService.requestRebindIfNeeded(this)
        if (NotistarPrefs.isKeepAliveEnabled(this)) {
            NotistarKeepAliveService.startIfPermitted(this)
        }
        if (CallLogSyncHelper.isCallLogPermissionGranted(this)) {
            NotistarListenerService.onCallLogPermissionGranted()
            safeExecute {
                CallLogSyncHelper.syncRecentCalls(this, limit = 100)
            }
        }
        safeExecute {
            ScreenTimeHelper.syncRecentUsageEventsToDb(this, force = true)
            NotistarEventBus.emitScreenTimeRefresh()
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQUEST_CODE_CALL_LOG && CallLogSyncHelper.isCallLogPermissionGranted(this)) {
            NotistarListenerService.onCallLogPermissionGranted()
            safeExecute {
                CallLogSyncHelper.syncRecentCalls(this, limit = 100)
            }
        }
        if (NotistarPrefs.isKeepAliveEnabled(this)) {
            NotistarKeepAliveService.startIfPermitted(this)
        }
        emitPermissionsIfChanged()
        mainHandler.postDelayed({ emitPermissionsIfChanged() }, 400L)
    }

    override fun onDestroy() {
        mainHandler.removeCallbacksAndMessages(null)
        ioExecutor.shutdownNow()
        super.onDestroy()
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQUEST_CODE_EXPORT_JSON) {
            val result = pendingExportResult
            val tempFile = pendingExportFile
            pendingExportResult = null
            pendingExportFile = null

            if (result == null) {
                tempFile?.delete()
                return
            }
            if (resultCode != Activity.RESULT_OK || data?.data == null || tempFile == null) {
                tempFile?.delete()
                result.success(mapOf("exported" to false, "cancelled" to true, "count" to 0))
                return
            }

            val destUri = data.data!!
            ioExecutor.execute {
                try {
                    contentResolver.openOutputStream(destUri)?.use { out ->
                        tempFile.inputStream().use { input ->
                            input.copyTo(out)
                        }
                    } ?: throw IllegalStateException("Unable to open destination file")
                    val count = exportCountCache
                    tempFile.delete()
                    mainHandler.post {
                        result.success(mapOf("exported" to true, "cancelled" to false, "count" to count))
                    }
                } catch (e: Exception) {
                    tempFile.delete()
                    mainHandler.post {
                        result.error("EXPORT_FAILED", e.message, null)
                    }
                }
            }
        } else if (requestCode == REQUEST_CODE_IMPORT_JSON) {
            val result = pendingImportResult
            pendingImportResult = null
            if (result == null) return

            if (resultCode != Activity.RESULT_OK || data?.data == null) {
                result.success(mapOf("imported" to 0, "skipped" to 0, "cancelled" to true))
                return
            }
            val srcUri = data.data!!
            ioExecutor.execute {
                try {
                    val counts = contentResolver.openInputStream(srcUri)?.use { input ->
                        NotificationDatabaseHelper.getInstance(this).importFromJsonStream(input)
                    } ?: throw IllegalStateException("Unable to read selected file")
                    mainHandler.post {
                        result.success(
                            mapOf(
                                "imported" to counts.first,
                                "skipped" to counts.second,
                                "cancelled" to false,
                            )
                        )
                    }
                } catch (e: Exception) {
                    mainHandler.post {
                        result.error("IMPORT_FAILED", e.message, null)
                    }
                }
            }
        }
    }

    private var exportCountCache: Int = 0

    private fun handleMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getStatus" -> {
                result.success(buildStatusMap())
            }
            "openNotificationAccessSettings" -> {
                val started = startActivitySafely(
                    Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS).apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                )
                result.success(started)
            }
            "openNotificationAccessDetailSettings" -> {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    val cn = ComponentName(this, NotistarListenerService::class.java).flattenToString()
                    val detailIntent = Intent(Settings.ACTION_NOTIFICATION_LISTENER_DETAIL_SETTINGS).apply {
                        putExtra(Settings.EXTRA_NOTIFICATION_LISTENER_COMPONENT_NAME, cn)
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    if (startActivitySafely(detailIntent)) {
                        result.success(true)
                        return
                    }
                }
                val started = startActivitySafely(
                    Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS).apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                )
                result.success(started)
            }
            "requestIgnoreBatteryOptimizations" -> {
                val direct = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS).apply {
                    data = Uri.parse("package:$packageName")
                }
                if (!startActivitySafely(direct)) {
                    startActivitySafely(
                        Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                    )
                }
                result.success(true)
            }
            "openAppDetailsSettings" -> {
                val started = startActivitySafely(
                    Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                        data = Uri.parse("package:$packageName")
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                )
                result.success(started)
            }
            "requestPostNotificationsPermission" -> {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    requestPermissions(
                        arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                        REQUEST_CODE_POST_NOTIFICATIONS
                    )
                }
                result.success(true)
            }
            "requestCallLogPermission" -> {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    requestPermissions(
                        arrayOf(
                            Manifest.permission.READ_CALL_LOG,
                            Manifest.permission.READ_PHONE_STATE
                        ),
                        REQUEST_CODE_CALL_LOG
                    )
                }
                result.success(true)
            }
            "syncCallLog" -> {
                runAsync(result) {
                    CallLogSyncHelper.syncRecentCalls(this, limit = 100)
                }
            }
            "ensureListenerBound" -> {
                NotistarListenerService.requestRebindIfNeeded(this)
                if (NotistarPrefs.isKeepAliveEnabled(this)) {
                    NotistarKeepAliveService.startIfPermitted(this)
                } else {
                    NotistarKeepAliveService.stop(this)
                }
                lastPermissionSnapshot = currentPermissionSnapshot()
                result.success(buildStatusMap())
            }
            "getNotifications" -> {
                val limit = (call.argument<Number>("limit")?.toInt()) ?: 100
                val offset = (call.argument<Number>("offset")?.toInt()) ?: 0
                val search = call.argument<String>("search")
                val searchField = call.argument<String>("searchField")
                val pkg = call.argument<String>("packageName")
                val pkgList = call.argument<List<*>>("packageNames")?.mapNotNull { it?.toString() }
                val filterMode = call.argument<String>("filterMode")
                val starredOnly = call.argument<Boolean>("starredOnly") ?: false
                val includeMuted = call.argument<Boolean>("includeMuted") ?: false
                val fromMs = call.argument<Number>("fromMs")?.toLong()
                val toMs = call.argument<Number>("toMs")?.toLong()
                val sortOrder = call.argument<String>("sortOrder")
                val excluded = NotistarPrefs.getIgnoredPackages(this)

                runAsync(result) {
                    NotificationDatabaseHelper.getInstance(this).queryNotifications(
                        limit = limit,
                        offset = offset,
                        search = search,
                        searchField = searchField,
                        packageName = pkg,
                        packageNames = pkgList,
                        filterMode = filterMode,
                        starredOnly = starredOnly,
                        excludedPackages = excluded,
                        includeMuted = includeMuted,
                        fromMs = fromMs,
                        toMs = toMs,
                        sortOrder = sortOrder,
                    )
                }
            }
            "countNotifications" -> {
                val search = call.argument<String>("search")
                val searchField = call.argument<String>("searchField")
                val pkg = call.argument<String>("packageName")
                val pkgList = call.argument<List<*>>("packageNames")?.mapNotNull { it?.toString() }
                val filterMode = call.argument<String>("filterMode")
                val starredOnly = call.argument<Boolean>("starredOnly") ?: false
                val includeMuted = call.argument<Boolean>("includeMuted") ?: false
                val fromMs = call.argument<Number>("fromMs")?.toLong()
                val toMs = call.argument<Number>("toMs")?.toLong()
                val excluded = NotistarPrefs.getIgnoredPackages(this)

                runAsync(result) {
                    NotificationDatabaseHelper.getInstance(this).countNotifications(
                        search = search,
                        searchField = searchField,
                        packageName = pkg,
                        packageNames = pkgList,
                        filterMode = filterMode,
                        starredOnly = starredOnly,
                        excludedPackages = excluded,
                        includeMuted = includeMuted,
                        fromMs = fromMs,
                        toMs = toMs,
                    )
                }
            }
            "getPersonCallHistory" -> {
                val personName = call.argument<String>("personName")
                val phoneNumber = call.argument<String>("phoneNumber")
                val limit = (call.argument<Number>("limit")?.toInt()) ?: 200
                val excluded = NotistarPrefs.getIgnoredPackages(this)
                runAsync(result) {
                    NotificationDatabaseHelper.getInstance(this).queryPersonCallHistory(
                        personName = personName,
                        phoneNumber = phoneNumber,
                        excludedPackages = excluded,
                        limit = limit,
                    )
                }
            }
            "getAppSummaries" -> {
                val onlyMuted = call.argument<Boolean>("onlyMuted") ?: false
                val ignored = NotistarPrefs.getIgnoredPackages(this)
                runAsync(result) {
                    NotificationDatabaseHelper.getInstance(this).getAppSummaries(
                        excludedPackages = if (onlyMuted) emptySet() else ignored,
                        onlyPackages = if (onlyMuted) ignored else null,
                    )
                }
            }
            "getStats" -> {
                val ignored = NotistarPrefs.getIgnoredPackages(this)
                runAsync(result) {
                    NotificationDatabaseHelper.getInstance(this).getStats(ignored)
                }
            }
            "setStarred" -> {
                val id = call.argument<Number>("id")?.toLong()
                val starred = call.argument<Boolean>("starred") ?: false
                if (id == null) {
                    result.error("INVALID_ARGS", "Missing notification id", null)
                    return
                }
                runAsync(result) {
                    NotificationDatabaseHelper.getInstance(this).setStarred(id, starred)
                }
            }
            "deleteNotification" -> {
                val id = call.argument<Number>("id")?.toLong()
                if (id == null) {
                    result.error("INVALID_ARGS", "Missing notification id", null)
                    return
                }
                runAsync(result) {
                    NotificationDatabaseHelper.getInstance(this).deleteById(id)
                }
            }
            "deleteNotifications" -> {
                val rawIds = call.argument<List<*>>("ids")
                val ids = rawIds?.mapNotNull { (it as? Number)?.toLong() } ?: emptyList()
                runAsync(result) {
                    NotificationDatabaseHelper.getInstance(this).deleteByIds(ids)
                }
            }
            "deleteOlderThan" -> {
                val days = (call.argument<Number>("days")?.toLong()) ?: 30L
                val cutoff = System.currentTimeMillis() - (days * 24L * 60L * 60L * 1000L)
                runAsync(result) {
                    NotificationDatabaseHelper.getInstance(this).deleteOlderThan(cutoff)
                }
            }
            "clearAll" -> {
                val keepStarred = call.argument<Boolean>("keepStarred") ?: true
                runAsync(result) {
                    NotificationDatabaseHelper.getInstance(this).clearAll(keepStarred)
                }
            }
            "getSettings" -> {
                result.success(NotistarPrefs.toMap(this))
            }
            "updateSettings" -> {
                call.argument<Boolean>("captureEnabled")?.let {
                    NotistarPrefs.setCaptureEnabled(this, it)
                }
                call.argument<Boolean>("keepAliveEnabled")?.let { enabled ->
                    NotistarPrefs.setKeepAliveEnabled(this, enabled)
                    if (enabled) {
                        NotistarKeepAliveService.startIfPermitted(this)
                    } else {
                        NotistarKeepAliveService.stop(this)
                    }
                }
                call.argument<Number>("dedupWindowMs")?.let {
                    NotistarPrefs.setDedupWindowMs(this, it.toLong())
                }
                call.argument<String>("defaultFeedFilter")?.let {
                    NotistarPrefs.setDefaultFeedFilter(this, it)
                }
                call.argument<String>("themeMode")?.let {
                    NotistarPrefs.setThemeMode(this, it)
                }
                val togglePkg = call.argument<String>("togglePackageName")
                val toggleIgnored = call.argument<Boolean>("toggleIgnored")
                if (!togglePkg.isNullOrBlank() && toggleIgnored != null) {
                    NotistarPrefs.setPackageIgnored(this, togglePkg, toggleIgnored)
                }
                result.success(NotistarPrefs.toMap(this))
            }
            "getAppIcon" -> {
                val pkg = call.argument<String>("packageName")
                if (pkg.isNullOrBlank()) {
                    result.success(null)
                    return
                }
                iconCache[pkg]?.let { cached ->
                    result.success(cached)
                    return
                }
                runAsync(result) {
                    loadAppIconBytes(pkg)
                }
            }
            "moveTaskToBack" -> {
                moveTaskToBack(true)
                result.success(null)
            }
            "openUsageAccessSettings" -> {
                val started = startActivitySafely(ScreenTimeHelper.openUsageAccessSettingsIntent(this))
                result.success(started)
            }
            "openAccessibilitySettings" -> {
                val started = startActivitySafely(
                    Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS).apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                )
                result.success(started)
            }
            "getScreenTimeReport" -> {
                val dayOffset = (call.argument<Number>("dayOffset")?.toInt()) ?: 0
                val dayStartMs = call.argument<Number>("dayStartMs")?.toLong()
                runAsync(result) {
                    ScreenTimeHelper.getScreenTimeReport(
                        this,
                        dayOffset = dayOffset,
                        requestedDayStartMs = dayStartMs,
                    )
                }
            }
            "setScreenTimeGoal" -> {
                val pkg = call.argument<String>("packageName")
                val goalMinutes = (call.argument<Number>("goalMinutes")?.toInt()) ?: 0
                if (pkg.isNullOrBlank()) {
                    NotistarPrefs.setDailyScreenGoalMinutes(this, goalMinutes)
                } else {
                    NotistarPrefs.setAppScreenGoalMinutes(this, pkg, goalMinutes)
                }
                result.success(true)
            }
            "setStrictLimitMode" -> {
                val strict = call.argument<Boolean>("strict") ?: false
                NotistarPrefs.setStrictLimitMode(this, strict)
                result.success(true)
            }
            "getInstalledApps" -> {
                runAsync(result) {
                    ScreenTimeHelper.getManageableApps(this)
                }
            }
            "exportJson" -> {
                if (pendingExportResult != null) {
                    result.error("EXPORT_IN_PROGRESS", "An export is already in progress", null)
                    return
                }
                pendingExportResult = result
                safeExecute(
                    onRejected = {
                        pendingExportResult = null
                        result.error("ACTIVITY_DESTROYED", "Activity is closing", null)
                    }
                ) {
                    try {
                        val tempFile = File(cacheDir, "notistar-export-temp.json")
                        val count = NotificationDatabaseHelper.getInstance(this).exportToJsonFile(tempFile)
                        exportCountCache = count
                        pendingExportFile = tempFile
                        val stamp = SimpleDateFormat("yyyyMMdd-HHmm", Locale.US).format(Date())
                        mainHandler.post {
                            try {
                                val createIntent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                                    addCategory(Intent.CATEGORY_OPENABLE)
                                    type = "application/json"
                                    putExtra(Intent.EXTRA_TITLE, "notistar-backup-$stamp.json")
                                }
                                @Suppress("DEPRECATION")
                                startActivityForResult(createIntent, REQUEST_CODE_EXPORT_JSON)
                            } catch (e: Exception) {
                                pendingExportResult = null
                                pendingExportFile?.delete()
                                pendingExportFile = null
                                result.error("EXPORT_LAUNCH_FAILED", e.message, null)
                            }
                        }
                    } catch (e: Exception) {
                        pendingExportResult = null
                        pendingExportFile?.delete()
                        pendingExportFile = null
                        mainHandler.post {
                            result.error("EXPORT_PREPARE_FAILED", e.message, null)
                        }
                    }
                }
            }
            "importJson" -> {
                if (pendingImportResult != null) {
                    result.error("IMPORT_IN_PROGRESS", "An import is already in progress", null)
                    return
                }
                pendingImportResult = result
                try {
                    val openIntent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "application/json"
                        putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("application/json", "text/plain"))
                    }
                    @Suppress("DEPRECATION")
                    startActivityForResult(openIntent, REQUEST_CODE_IMPORT_JSON)
                } catch (e: Exception) {
                    pendingImportResult = null
                    result.error("IMPORT_LAUNCH_FAILED", e.message, null)
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun buildStatusMap(): Map<String, Any> {
        val powerManager = getSystemService(POWER_SERVICE) as? PowerManager
        val batteryIgnored = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            powerManager?.isIgnoringBatteryOptimizations(packageName) ?: false
        } else {
            true
        }
        val postNotifGranted = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
        } else {
            true
        }

        return mapOf(
            "notificationAccessGranted" to NotistarListenerService.isNotificationAccessGranted(this),
            "listenerConnected" to NotistarListenerService.isServiceConnected,
            "batteryOptimizationIgnored" to batteryIgnored,
            "keepAliveRunning" to NotistarKeepAliveService.isRunning,
            "postNotificationsGranted" to postNotifGranted,
            "callLogGranted" to CallLogSyncHelper.isCallLogPermissionGranted(this),
            "androidSdkInt" to Build.VERSION.SDK_INT,
            "manufacturer" to (Build.MANUFACTURER ?: ""),
            "model" to (Build.MODEL ?: ""),
        )
    }

    private fun loadAppIconBytes(pkg: String): ByteArray? {
        return try {
            val drawable = packageManager.getApplicationIcon(pkg)
            val bitmap = drawableToScaledBitmap(drawable, 96)
            val stream = ByteArrayOutputStream()
            bitmap.compress(Bitmap.CompressFormat.PNG, 90, stream)
            val bytes = stream.toByteArray()
            if (iconCache.size > 200) {
                iconCache.clear()
            }
            iconCache[pkg] = bytes
            bytes
        } catch (_: Exception) {
            null
        }
    }

    private fun drawableToScaledBitmap(drawable: Drawable, maxSize: Int): Bitmap {
        if (drawable is BitmapDrawable) {
            val src = drawable.bitmap
            if (src != null && !src.isRecycled && src.width > 0 && src.height > 0) {
                return if (src.width > maxSize || src.height > maxSize) {
                    Bitmap.createScaledBitmap(src, maxSize, maxSize, true)
                } else {
                    src
                }
            }
        }
        val width = drawable.intrinsicWidth.takeIf { it > 0 }?.coerceAtMost(maxSize) ?: maxSize
        val height = drawable.intrinsicHeight.takeIf { it > 0 }?.coerceAtMost(maxSize) ?: maxSize
        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        drawable.setBounds(0, 0, canvas.width, canvas.height)
        drawable.draw(canvas)
        return bitmap
    }

    private fun startActivitySafely(intent: Intent): Boolean {
        return try {
            startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun safeExecute(onRejected: (() -> Unit)? = null, block: () -> Unit) {
        if (ioExecutor.isShutdown) {
            onRejected?.invoke()
            return
        }
        try {
            ioExecutor.execute(block)
        } catch (_: Exception) {
            onRejected?.invoke()
        }
    }

    private fun <T> runAsync(result: MethodChannel.Result, block: () -> T) {
        safeExecute(
            onRejected = {
                mainHandler.post { result.error("ACTIVITY_DESTROYED", "Activity is closing", null) }
            }
        ) {
            try {
                val data = block()
                mainHandler.post { result.success(data) }
            } catch (e: Exception) {
                mainHandler.post { result.error("NATIVE_ERROR", e.message, null) }
            }
        }
    }

    companion object {
        private const val METHOD_CHANNEL = "com.abhiraj.notistar/methods"
        private const val EVENT_CHANNEL = "com.abhiraj.notistar/events"
        private const val REQUEST_CODE_POST_NOTIFICATIONS = 1001
        private const val REQUEST_CODE_EXPORT_JSON = 1002
        private const val REQUEST_CODE_IMPORT_JSON = 1003
        private const val REQUEST_CODE_CALL_LOG = 1004
    }
}
