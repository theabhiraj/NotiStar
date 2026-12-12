package com.abhiraj.notistar

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import java.util.concurrent.Executors

class NotistarKeepAliveService : Service() {

    private val screenSyncExecutor = Executors.newSingleThreadExecutor()
    private var screenReceiverRegistered = false

    private val screenStateReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            val action = intent?.action ?: return
            if (action == Intent.ACTION_USER_PRESENT || action == Intent.ACTION_SCREEN_OFF) {
                val appCtx = applicationContext
                try {
                    screenSyncExecutor.execute {
                        if (ScreenTimeHelper.isUsageAccessGranted(appCtx)) {
                            ScreenTimeHelper.syncRecentUsageEventsToDb(appCtx, force = false)
                            NotistarEventBus.emitScreenTimeRefresh()
                        }
                    }
                } catch (_: Exception) {
                }
            }
        }
    }

    override fun onCreate() {
        super.onCreate()
        createNotificationChannel()
        registerScreenReceiver()
    }

    private fun registerScreenReceiver() {
        if (screenReceiverRegistered) return
        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_USER_PRESENT)
            addAction(Intent.ACTION_SCREEN_OFF)
        }
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                registerReceiver(screenStateReceiver, filter, Context.RECEIVER_EXPORTED)
            } else {
                registerReceiver(screenStateReceiver, filter)
            }
            screenReceiverRegistered = true
        } catch (_: Exception) {
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val notification = buildForegroundNotification()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }

        if (!NotistarPrefs.isKeepAliveEnabled(applicationContext)) {
            isRunning = false
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                stopForeground(STOP_FOREGROUND_REMOVE)
            } else {
                @Suppress("DEPRECATION")
                stopForeground(true)
            }
            stopSelf()
            return START_NOT_STICKY
        }

        val wasRunning = isRunning
        isRunning = true
        NotistarListenerService.requestRebindIfNeeded(applicationContext)
        if (!wasRunning) {
            NotistarEventBus.emitPermissionsRefresh()
        }
        return START_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        super.onTaskRemoved(rootIntent)
        NotistarListenerService.requestRebindIfNeeded(applicationContext)
    }

    override fun onDestroy() {
        if (screenReceiverRegistered) {
            try {
                unregisterReceiver(screenStateReceiver)
            } catch (_: Exception) {
            }
            screenReceiverRegistered = false
        }
        screenSyncExecutor.shutdownNow()
        val wasRunning = isRunning
        isRunning = false
        if (wasRunning) {
            NotistarEventBus.emitPermissionsRefresh()
        }
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = getSystemService(NotificationManager::class.java) ?: return
            val existing = manager.getNotificationChannel(CHANNEL_ID)
            if (existing == null) {
                val channel = NotificationChannel(
                    CHANNEL_ID,
                    "Background Notification Archiver",
                    NotificationManager.IMPORTANCE_MIN
                ).apply {
                    description = "Keeps NotiStar active in the background to archive incoming notifications."
                    setShowBadge(false)
                    enableLights(false)
                    enableVibration(false)
                }
                manager.createNotificationChannel(channel)
            }
        }
    }

    private fun buildForegroundNotification(): Notification {
        val openIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pendingFlags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        val pendingIntent = PendingIntent.getActivity(this, 0, openIntent, pendingFlags)

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }

        builder
            .setContentTitle("NotiStar is archiving notifications")
            .setContentText("Running locally in the background")
            .setSmallIcon(R.drawable.ic_stat_notistar)
            .setColor(0xFF3949AB.toInt())
            .setContentIntent(pendingIntent)
            .setOngoing(true)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }

        return builder.build()
    }

    companion object {
        private const val CHANNEL_ID = "notistar_keep_alive"
        private const val NOTIFICATION_ID = 4201

        @Volatile
        var isRunning: Boolean = false

        fun startIfPermitted(context: Context) {
            // Temporarily disabled: persistent "NotiStar is archiving notifications" foreground
            // notification is not needed while NotificationListenerService stays OS-bound.
            // Uncomment the block below to re-enable keep-alive foreground service later.
            return
            /*
            if (isRunning) return
            if (!NotistarPrefs.isKeepAliveEnabled(context)) return
            if (!NotistarListenerService.isNotificationAccessGranted(context)) return

            val intent = Intent(context.applicationContext, NotistarKeepAliveService::class.java)
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.applicationContext.startForegroundService(intent)
                } else {
                    context.applicationContext.startService(intent)
                }
            } catch (_: Exception) {
                // Background start restrictions on certain OS states still leave NotificationListenerService bound
            }
            */
        }

        fun stop(context: Context) {
            context.applicationContext.stopService(
                Intent(context.applicationContext, NotistarKeepAliveService::class.java)
            )
            isRunning = false
        }
    }
}
