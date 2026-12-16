package com.abhiraj.notistar

import android.Manifest
import android.app.Activity
import android.app.ActivityOptions
import android.app.PendingIntent
import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.Drawable
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import android.widget.Toast
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.text.SimpleDateFormat
import java.util.Collections
import java.util.Date
import java.util.Locale
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {

    private val ioExecutor = Executors.newCachedThreadPool()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val iconCache: MutableMap<String, ByteArray> = Collections.synchronizedMap(
        object : LinkedHashMap<String, ByteArray>(256, 0.75f, true) {
            override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, ByteArray>?): Boolean =
                size > 250
        }
    )

    @Volatile
    private var pendingExportResult: MethodChannel.Result? = null
    @Volatile
    private var pendingExportFile: File? = null
    @Volatile
    private var pendingImportResult: MethodChannel.Result? = null
    @Volatile
    private var pendingSaveImageResult: MethodChannel.Result? = null
    @Volatile
    private var pendingSaveImagePath: String? = null
    @Volatile
    private var exportCountCache: Int = 0
    @Volatile
    private var lastPermissionSnapshot: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState != null) {
            val savedPath = savedInstanceState.getString(STATE_PENDING_EXPORT_PATH)
            if (!savedPath.isNullOrBlank()) {
                val f = File(savedPath)
                if (f.exists()) {
                    pendingExportFile = f
                    exportCountCache = savedInstanceState.getInt(STATE_EXPORT_COUNT, 0)
                }
            }
        } else {
            val orphan = File(cacheDir, EXPORT_TEMP_FILE_NAME)
            if (orphan.exists()) {
                orphan.delete()
            }
        }
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        pendingExportFile?.let { f ->
            if (f.exists()) {
                outState.putString(STATE_PENDING_EXPORT_PATH, f.absolutePath)
                outState.putInt(STATE_EXPORT_COUNT, exportCountCache)
            }
        }
    }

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
        // Keep-alive foreground notification commented out for now; stop any lingering instance:
        // if (NotistarPrefs.isKeepAliveEnabled(this)) {
        //     NotistarKeepAliveService.startIfPermitted(this)
        // }
        NotistarKeepAliveService.stop(this)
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
        if (requestCode == REQUEST_CODE_WRITE_STORAGE) {
            val pendingRes = pendingSaveImageResult
            val pendingPath = pendingSaveImagePath
            pendingSaveImageResult = null
            pendingSaveImagePath = null
            if (pendingRes != null && !pendingPath.isNullOrBlank()) {
                val granted = grantResults.isNotEmpty() &&
                    grantResults[0] == PackageManager.PERMISSION_GRANTED
                if (!granted) {
                    pendingRes.error("PERMISSION_DENIED", "Storage permission required on Android 9", null)
                } else {
                    runAsync(pendingRes) {
                        NotificationImageHelper.saveImageToPublicPictures(this, pendingPath)
                    }
                }
            }
        }
        // Keep-alive foreground notification commented out for now; uncomment to re-enable:
        // if (NotistarPrefs.isKeepAliveEnabled(this)) {
        //     NotistarKeepAliveService.startIfPermitted(this)
        // }
        emitPermissionsIfChanged()
        mainHandler.postDelayed({ emitPermissionsIfChanged() }, 400L)
    }

    override fun onDestroy() {
        mainHandler.removeCallbacksAndMessages(null)
        pendingExportResult?.let { res ->
            pendingExportResult = null
            runCatching { res.error("ACTIVITY_DESTROYED", "Activity closed", null) }
        }
        pendingImportResult?.let { res ->
            pendingImportResult = null
            runCatching { res.error("ACTIVITY_DESTROYED", "Activity closed", null) }
        }
        pendingSaveImageResult?.let { res ->
            pendingSaveImageResult = null
            pendingSaveImagePath = null
            runCatching { res.error("ACTIVITY_DESTROYED", "Activity closed", null) }
        }
        ioExecutor.shutdownNow()
        super.onDestroy()
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQUEST_CODE_EXPORT_JSON) {
            val result = pendingExportResult
            val tempFile = pendingExportFile ?: File(cacheDir, EXPORT_TEMP_FILE_NAME).takeIf { it.exists() }
            pendingExportResult = null
            pendingExportFile = null

            if (resultCode != Activity.RESULT_OK || data?.data == null || tempFile == null) {
                tempFile?.delete()
                result?.success(mapOf("exported" to false, "cancelled" to true, "count" to 0))
                return
            }

            val destUri = data.data!!
            val count = exportCountCache
            safeExecute(
                onRejected = {
                    tempFile.delete()
                    result?.error("ACTIVITY_DESTROYED", "Activity is closing", null)
                }
            ) {
                try {
                    contentResolver.openOutputStream(destUri)?.use { out ->
                        tempFile.inputStream().use { input ->
                            input.copyTo(out)
                        }
                    } ?: throw IllegalStateException("Unable to open destination file")
                    tempFile.delete()
                    mainHandler.post {
                        if (result != null) {
                            result.success(mapOf("exported" to true, "cancelled" to false, "count" to count))
                        } else {
                            NotistarEventBus.emitBackupResult("export", count, 0)
                            Toast.makeText(
                                this@MainActivity,
                                "Exported $count notifications to JSON",
                                Toast.LENGTH_SHORT
                            ).show()
                        }
                    }
                } catch (e: Exception) {
                    tempFile.delete()
                    mainHandler.post {
                        if (result != null) {
                            result.error("EXPORT_FAILED", e.message, null)
                        } else {
                            Toast.makeText(
                                this@MainActivity,
                                "Export failed: ${e.message}",
                                Toast.LENGTH_SHORT
                            ).show()
                        }
                    }
                }
            }
        } else if (requestCode == REQUEST_CODE_IMPORT_JSON) {
            val result = pendingImportResult
            pendingImportResult = null

            if (resultCode != Activity.RESULT_OK || data?.data == null) {
                result?.success(mapOf("imported" to 0, "skipped" to 0, "cancelled" to true))
                return
            }
            val srcUri = data.data!!
            safeExecute(
                onRejected = {
                    result?.error("ACTIVITY_DESTROYED", "Activity is closing", null)
                }
            ) {
                try {
                    val counts = contentResolver.openInputStream(srcUri)?.use { input ->
                        NotificationDatabaseHelper.getInstance(this).importFromJsonStream(input)
                    } ?: throw IllegalStateException("Unable to read selected file")
                    NotistarEventBus.emitBulkRefresh()
                    mainHandler.post {
                        if (result != null) {
                            result.success(
                                mapOf(
                                    "imported" to counts.first,
                                    "skipped" to counts.second,
                                    "cancelled" to false,
                                )
                            )
                        } else {
                            NotistarEventBus.emitBackupResult("import", counts.first, counts.second)
                            Toast.makeText(
                                this@MainActivity,
                                "Restored ${counts.first} notifications (${counts.second} skipped)",
                                Toast.LENGTH_SHORT
                            ).show()
                        }
                    }
                } catch (e: Exception) {
                    mainHandler.post {
                        if (result != null) {
                            result.error("IMPORT_FAILED", e.message, null)
                        } else {
                            Toast.makeText(
                                this@MainActivity,
                                "Restore failed: ${e.message}",
                                Toast.LENGTH_SHORT
                            ).show()
                        }
                    }
                }
            }
        }
    }

    // Backing state kept cleanly at class top with @Volatile for cross-thread safety.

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
                // Keep-alive foreground notification commented out for now; uncomment to re-enable:
                // if (NotistarPrefs.isKeepAliveEnabled(this)) {
                //     NotistarKeepAliveService.startIfPermitted(this)
                // } else {
                //     NotistarKeepAliveService.stop(this)
                // }
                NotistarKeepAliveService.stop(this)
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
                val excluded = NotistarPrefs.getEffectiveIgnoredPackagesForFeed(this)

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
                val excluded = NotistarPrefs.getEffectiveIgnoredPackagesForFeed(this)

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
                val excluded = NotistarPrefs.getEffectiveIgnoredPackagesForFeed(this)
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
                val ignored = if (onlyMuted) {
                    NotistarPrefs.getIgnoredPackages(this)
                } else {
                    NotistarPrefs.getEffectiveIgnoredPackagesForFeed(this)
                }
                runAsync(result) {
                    NotificationDatabaseHelper.getInstance(this).getAppSummaries(
                        excludedPackages = if (onlyMuted) emptySet() else ignored,
                        onlyPackages = if (onlyMuted) ignored else null,
                    )
                }
            }
            "getStats" -> {
                val ignored = NotistarPrefs.getEffectiveIgnoredPackagesForFeed(this)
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
            "getStorageBreakdown" -> {
                runAsync(result) {
                    NotificationDatabaseHelper.getInstance(this).getStorageBreakdown()
                }
            }
            "previewDeleteByFilter" -> {
                val pkgList = call.argument<List<*>>("packageNames")?.mapNotNull { it?.toString() }
                val fromMs = call.argument<Number>("fromMs")?.toLong()
                val toMs = call.argument<Number>("toMs")?.toLong()
                val olderThanDays = call.argument<Number>("olderThanDays")?.toInt()
                val includeStarred = call.argument<Boolean>("includeStarred") ?: false
                runAsync(result) {
                    NotificationDatabaseHelper.getInstance(this).previewStorageDeletion(
                        packageNames = pkgList,
                        fromMs = fromMs,
                        toMs = toMs,
                        olderThanDays = olderThanDays,
                        includeStarred = includeStarred,
                    )
                }
            }
            "deleteByFilter" -> {
                val pkgList = call.argument<List<*>>("packageNames")?.mapNotNull { it?.toString() }
                val fromMs = call.argument<Number>("fromMs")?.toLong()
                val toMs = call.argument<Number>("toMs")?.toLong()
                val olderThanDays = call.argument<Number>("olderThanDays")?.toInt()
                val includeStarred = call.argument<Boolean>("includeStarred") ?: false
                runAsync(result) {
                    val count = NotificationDatabaseHelper.getInstance(this).deleteNotificationsByFilter(
                        packageNames = pkgList,
                        fromMs = fromMs,
                        toMs = toMs,
                        olderThanDays = olderThanDays,
                        includeStarred = includeStarred,
                    )
                    NotistarEventBus.emitBulkRefresh()
                    count
                }
            }
            "clearSavedImages" -> {
                runAsync(result) {
                    val res = NotificationDatabaseHelper.getInstance(this).clearSavedImages()
                    NotistarEventBus.emitBulkRefresh()
                    res
                }
            }
            "getSavedImageRecords" -> {
                val pkg = call.argument<String>("packageName")
                val limit = (call.argument<Number>("limit")?.toInt()) ?: 300
                runAsync(result) {
                    NotificationDatabaseHelper.getInstance(this)
                        .querySavedImageNotifications(packageName = pkg, limit = limit)
                }
            }
            "deleteSavedImagesByIds" -> {
                val rawIds = call.argument<List<*>>("ids")
                val ids = rawIds?.mapNotNull { (it as? Number)?.toLong() } ?: emptyList()
                runAsync(result) {
                    val count = NotificationDatabaseHelper.getInstance(this)
                        .deleteSavedImagesByIds(ids)
                    NotistarEventBus.emitBulkRefresh()
                    count
                }
            }
            "getScreenTimeStorageBreakdown" -> {
                runAsync(result) {
                    NotificationDatabaseHelper.getInstance(this).getScreenTimeStorageBreakdown()
                }
            }
            "previewDeleteScreenTime" -> {
                val pkgList = call.argument<List<*>>("packageNames")?.mapNotNull { it?.toString() }
                val fromMs = call.argument<Number>("fromMs")?.toLong()
                val toMs = call.argument<Number>("toMs")?.toLong()
                val olderThanDays = call.argument<Number>("olderThanDays")?.toInt()
                runAsync(result) {
                    NotificationDatabaseHelper.getInstance(this).previewScreenTimeDeletion(
                        packageNames = pkgList,
                        fromMs = fromMs,
                        toMs = toMs,
                        olderThanDays = olderThanDays,
                    )
                }
            }
            "deleteScreenTimeByFilter" -> {
                val pkgList = call.argument<List<*>>("packageNames")?.mapNotNull { it?.toString() }
                val fromMs = call.argument<Number>("fromMs")?.toLong()
                val toMs = call.argument<Number>("toMs")?.toLong()
                val olderThanDays = call.argument<Number>("olderThanDays")?.toInt()
                runAsync(result) {
                    val count = NotificationDatabaseHelper.getInstance(this).deleteScreenTimeByFilter(
                        packageNames = pkgList,
                        fromMs = fromMs,
                        toMs = toMs,
                        olderThanDays = olderThanDays,
                    )
                    NotistarEventBus.emitScreenTimeRefresh()
                    count
                }
            }
            "saveNotificationImage" -> {
                val path = call.argument<String>("imagePath")
                if (path.isNullOrBlank()) {
                    result.success(null)
                    return
                }
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q &&
                    checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) !=
                        PackageManager.PERMISSION_GRANTED
                ) {
                    pendingSaveImageResult = result
                    pendingSaveImagePath = path
                    requestPermissions(
                        arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE),
                        REQUEST_CODE_WRITE_STORAGE
                    )
                    return
                }
                runAsync(result) {
                    NotificationImageHelper.saveImageToPublicPictures(this, path)
                }
            }
            "openNotificationTarget" -> {
                val notificationKey = call.argument<String>("notificationKey")
                val packageName = call.argument<String>("packageName")
                val actionUri = call.argument<String>("actionUri")
                result.success(launchNotificationTarget(notificationKey, packageName, actionUri))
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
                    // Keep-alive foreground notification commented out for now; uncomment to re-enable:
                    // if (enabled) {
                    //     NotistarKeepAliveService.startIfPermitted(this)
                    // } else {
                    //     NotistarKeepAliveService.stop(this)
                    // }
                    NotistarKeepAliveService.stop(this)
                }
                call.argument<Number>("dedupWindowMs")?.let {
                    NotistarPrefs.setDedupWindowMs(this, it.toLong())
                }
                call.argument<String>("defaultFeedFilter")?.let {
                    NotistarPrefs.setDefaultFeedFilter(this, it)
                }
                call.argument<Boolean>("showNoOngoingFilter")?.let {
                    NotistarPrefs.setShowNoOngoingFilter(this, it)
                }
                call.argument<Boolean>("showTags")?.let {
                    NotistarPrefs.setShowTags(this, it)
                }
                call.argument<String>("systemUiMode")?.let {
                    NotistarPrefs.setSystemUiMode(this, it)
                }
                call.argument<String>("themeMode")?.let {
                    NotistarPrefs.setThemeMode(this, it)
                }
                val togglePkg = call.argument<String>("togglePackageName")
                val toggleIgnored = call.argument<Boolean>("toggleIgnored")
                if (!togglePkg.isNullOrBlank() && toggleIgnored != null) {
                    NotistarPrefs.setPackageIgnored(this, togglePkg, toggleIgnored)
                }
                val toggleBlockedPkg = call.argument<String>("toggleBlockedPackageName")
                val toggleBlocked = call.argument<Boolean>("toggleBlockedCapture")
                if (!toggleBlockedPkg.isNullOrBlank() && toggleBlocked != null) {
                    NotistarPrefs.setPackageCaptureBlocked(this, toggleBlockedPkg, toggleBlocked)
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
                NotistarAppBlockerService.triggerImmediateCheck()
                result.success(true)
            }
            "setStrictLimitMode" -> {
                val strict = call.argument<Boolean>("strict") ?: false
                val pkg = call.argument<String>("packageName")
                if (pkg.isNullOrBlank()) {
                    NotistarPrefs.setStrictLimitMode(this, strict)
                } else {
                    NotistarPrefs.setAppStrictLimitMode(this, pkg, strict)
                }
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
                        val tempFile = File(cacheDir, EXPORT_TEMP_FILE_NAME)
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
            val (bitmap, shouldRecycle) = drawableToScaledBitmap(drawable, 96)
            val stream = ByteArrayOutputStream()
            try {
                bitmap.compress(Bitmap.CompressFormat.PNG, 90, stream)
            } finally {
                if (shouldRecycle && !bitmap.isRecycled) {
                    bitmap.recycle()
                }
            }
            val bytes = stream.toByteArray()
            iconCache[pkg] = bytes
            bytes
        } catch (_: Exception) {
            null
        }
    }

    private fun drawableToScaledBitmap(drawable: Drawable, maxSize: Int): Pair<Bitmap, Boolean> {
        if (drawable is BitmapDrawable) {
            val src = drawable.bitmap
            if (src != null && !src.isRecycled && src.width > 0 && src.height > 0) {
                if (src.width > maxSize || src.height > maxSize) {
                    val ratio = minOf(maxSize.toFloat() / src.width, maxSize.toFloat() / src.height)
                    val targetW = (src.width * ratio).toInt().coerceAtLeast(1)
                    val targetH = (src.height * ratio).toInt().coerceAtLeast(1)
                    return Bitmap.createScaledBitmap(src, targetW, targetH, true) to true
                }
                return src to false
            }
        }
        val rawW = drawable.intrinsicWidth.takeIf { it > 0 } ?: maxSize
        val rawH = drawable.intrinsicHeight.takeIf { it > 0 } ?: maxSize
        val ratio = if (rawW > maxSize || rawH > maxSize) {
            minOf(maxSize.toFloat() / rawW, maxSize.toFloat() / rawH)
        } else {
            1f
        }
        val width = (rawW * ratio).toInt().coerceAtLeast(1)
        val height = (rawH * ratio).toInt().coerceAtLeast(1)
        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        drawable.setBounds(0, 0, canvas.width, canvas.height)
        drawable.draw(canvas)
        return bitmap to true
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
        private const val STATE_PENDING_EXPORT_PATH = "state_pending_export_path"
        private const val STATE_EXPORT_COUNT = "state_export_count"
        private const val EXPORT_TEMP_FILE_NAME = "notistar-export-temp.json"
        private const val REQUEST_CODE_POST_NOTIFICATIONS = 1001
        private const val REQUEST_CODE_EXPORT_JSON = 1002
        private const val REQUEST_CODE_IMPORT_JSON = 1003
        private const val REQUEST_CODE_CALL_LOG = 1004
        private const val REQUEST_CODE_WRITE_STORAGE = 1005
    }

    private fun launchNotificationTarget(
        notificationKey: String?,
        packageName: String?,
        actionUri: String?,
    ): String {
        if (!notificationKey.isNullOrBlank()) {
            val pi = NotistarListenerService.getContentIntent(notificationKey)
            if (pi != null) {
                try {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                        val opts = ActivityOptions.makeBasic()
                            .setPendingIntentBackgroundActivityStartMode(
                                ActivityOptions.MODE_BACKGROUND_ACTIVITY_START_ALLOWED
                            )
                            .toBundle()
                        pi.send(this, 0, null, null, null, null, opts)
                    } else {
                        pi.send()
                    }
                    return "launched_intent"
                } catch (_: PendingIntent.CanceledException) {
                    NotistarListenerService.evictContentIntent(notificationKey)
                } catch (_: Exception) {
                }
            }
        }

        if (!actionUri.isNullOrBlank()) {
            try {
                val viewIntent = Intent(Intent.ACTION_VIEW, Uri.parse(actionUri)).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                startActivity(viewIntent)
                return "launched_uri"
            } catch (_: Exception) {
            }
        }

        if (!packageName.isNullOrBlank()) {
            try {
                val launch = packageManager.getLaunchIntentForPackage(packageName)?.apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                if (launch != null) {
                    startActivity(launch)
                    return "launched_app"
                }
            } catch (_: Exception) {
            }
        }

        return "unavailable"
    }
}
