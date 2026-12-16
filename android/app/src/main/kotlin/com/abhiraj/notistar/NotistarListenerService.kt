package com.abhiraj.notistar

import android.app.Notification
import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.database.ContentObserver
import android.graphics.Bitmap
import android.media.MediaMetadata
import android.media.session.MediaController
import android.media.session.MediaSession
import android.net.Uri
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
import java.util.Collections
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
        // Keep-alive foreground notification commented out for now; uncomment to re-enable:
        // if (NotistarPrefs.isKeepAliveEnabled(applicationContext)) {
        //     NotistarKeepAliveService.startIfPermitted(applicationContext)
        // }
        NotistarKeepAliveService.stop(applicationContext)
        registerCallLogObserverIfPermitted()
        submitDbTask {
            CallLogSyncHelper.syncRecentCalls(applicationContext, limit = 50)
        }
        val currentActive = try {
            activeNotifications
        } catch (_: Exception) {
            null
        }
        if (currentActive != null) {
            val activeKeys = currentActive.mapNotNull { it.key }.toSet()
            submitDbTask {
                try {
                    val closed = NotificationDatabaseHelper.getInstance(applicationContext)
                        .reconcileStaleOngoingCalls(activeKeys, System.currentTimeMillis())
                    for (row in closed) {
                        NotistarEventBus.emitNotificationUpdated(row)
                    }
                } catch (_: Exception) {
                }
            }
            for (sbn in currentActive) {
                processPostedNotification(sbn, fromInitialSync = true)
            }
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
        // Keep-alive foreground notification commented out for now; uncomment to re-enable:
        // if (NotistarPrefs.isKeepAliveEnabled(applicationContext)) {
        //     NotistarKeepAliveService.startIfPermitted(applicationContext)
        // }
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

    private fun processPostedNotification(
        sbn: StatusBarNotification?,
        fromInitialSync: Boolean = false,
    ) {
        if (sbn == null) return
        val rawPkg = sbn.packageName ?: return
        if (rawPkg == applicationContext.packageName) return

        val ctx = applicationContext
        val pkg = canonicalizePackage(ctx, rawPkg)
        if (!NotistarPrefs.isCaptureEnabled(ctx)) return
        if (NotistarPrefs.isCaptureBlockedForPackage(ctx, pkg) ||
            NotistarPrefs.isCaptureBlockedForPackage(ctx, rawPkg)
        ) {
            return
        }
        if ((NotistarPrefs.isSystemUiPackage(pkg) || NotistarPrefs.isSystemUiPackage(rawPkg)) &&
            NotistarPrefs.getSystemUiMode(ctx) == "off"
        ) {
            return
        }

        val notification = sbn.notification ?: return
        val contentIntent = notification.contentIntent
        val keyForIntent = sbn.key
        if (!keyForIntent.isNullOrEmpty() && contentIntent != null) {
            cacheContentIntent(keyForIntent, contentIntent)
        }
        val isOngoing = (notification.flags and Notification.FLAG_ONGOING_EVENT) != 0 || !sbn.isClearable
        val isGroupSummary = (notification.flags and Notification.FLAG_GROUP_SUMMARY) != 0
        if (isGroupSummary) return

        val extras = notification.extras ?: Bundle.EMPTY
        val callPersonName = extractCallPersonName(extras)
        val rawTitle = firstNonBlank(
            extras.getCharSequence(Notification.EXTRA_TITLE_BIG)?.toString(),
            extras.getCharSequence(Notification.EXTRA_TITLE)?.toString(),
            callPersonName,
        )
        val ticker = notification.tickerText?.toString()?.trim()?.takeIf { it.isNotEmpty() }
        val rawText = firstNonBlank(
            extras.getCharSequence(Notification.EXTRA_TEXT)?.toString(),
            ticker,
        )
        val subText = extras.getCharSequence(Notification.EXTRA_SUB_TEXT)?.toString()?.trim()?.takeIf { it.isNotEmpty() }
        val summaryText = extras.getCharSequence(Notification.EXTRA_SUMMARY_TEXT)?.toString()?.trim()?.takeIf { it.isNotEmpty() }
        val conversationTitle = extras.getCharSequence(Notification.EXTRA_CONVERSATION_TITLE)?.toString()?.trim()?.takeIf { it.isNotEmpty() }
        val isGroupConversation = extras.getBoolean(Notification.EXTRA_IS_GROUP_CONVERSATION, false)
        val template = extras.getString("android.template").orEmpty()
        val hasMediaSession = extras.containsKey(Notification.EXTRA_MEDIA_SESSION)
        val isMediaPlayback = notification.category == Notification.CATEGORY_TRANSPORT ||
            hasMediaSession ||
            template.contains("MediaStyle", ignoreCase = true)
        val mediaSessionInfo = if (isMediaPlayback) {
            extractMediaSessionInfo(ctx, extras)
        } else {
            null
        }
        val messagingEntries = extractMessagingEntries(
            extras = extras,
            rawTitle = rawTitle,
            conversationTitle = conversationTitle,
            isGroupConversation = isGroupConversation,
        )
        val hasMessagingStyle = messagingEntries.isNotEmpty() ||
            template.contains("MessagingStyle", ignoreCase = true)
        val bigText = if (messagingEntries.isNotEmpty()) {
            messagingEntries.joinToString("\n") { it.formattedBody }
        } else {
            extractExpandedText(extras)
        }
        val normalizedBaseTitle = normalizeTitle(
            rawTitle = rawTitle,
            appNameHint = pkg,
            conversationTitle = conversationTitle,
            isGroupConversation = isGroupConversation,
            messagingEntries = messagingEntries,
        )
        val title = if (isMediaPlayback &&
            (normalizedBaseTitle.isNullOrBlank() ||
                normalizedBaseTitle.equals(resolveAppName(pkg), ignoreCase = true)) &&
            !mediaSessionInfo?.title.isNullOrBlank()
        ) {
            mediaSessionInfo.title
        } else {
            normalizedBaseTitle
        }

        val category = notification.category
        val showChronometer = extras.getBoolean(Notification.EXTRA_SHOW_CHRONOMETER, false)
        val isCallLike = isCallLikeNotification(pkg, notification, extras, title, rawText, bigText, showChronometer, hasMessagingStyle)
        val effectiveCategory = when {
            isCallLike -> Notification.CATEGORY_CALL
            isMediaPlayback -> Notification.CATEGORY_TRANSPORT
            else -> category
        }
        val isCall = effectiveCategory == Notification.CATEGORY_CALL

        if (isOngoing && !isCallLike && !isMediaPlayback) {
            val maxProgress = extras.getInt(Notification.EXTRA_PROGRESS_MAX, 0)
            val progress = extras.getInt(Notification.EXTRA_PROGRESS, 0)
            val indeterminate = extras.getBoolean(Notification.EXTRA_PROGRESS_INDETERMINATE, false)
            if (maxProgress > 0 && !indeterminate && progress in 1 until maxProgress) {
                return
            }
            if (category == Notification.CATEGORY_PROGRESS ||
                isTransientOngoingSyncNoise(pkg, title, rawText, bigText)
            ) {
                return
            }
        }

        val text = rawText ?: when {
            isCall -> subText ?: "Call"
            isMediaPlayback -> firstNonBlank(mediaSessionInfo?.artist, subText)
            else -> null
        }
        val notificationKey = sbn.key
        val channelId = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) notification.channelId else null
        val rawPostedAt = sbn.postTime.takeIf { it > 0 } ?: System.currentTimeMillis()
        val nowCapturedAt = System.currentTimeMillis()
        val dedupWindowMs = NotistarPrefs.getDedupWindowMs(ctx)

        // Dedicated MessagingStyle multi-message / sticker / auto-downloaded media path
        if (hasMessagingStyle && messagingEntries.isNotEmpty() && !isCall && !notificationKey.isNullOrEmpty()) {
            val avatarHashes = NotificationImageHelper.extractPersonAvatarHashes(ctx, extras)
            val mediaByLocalIndex = HashMap<Int, NotificationImageHelper.ExtractedMedia>()
            for (idx in messagingEntries.indices) {
                val entry = messagingEntries[idx]
                if (entry.isSelf) continue
                val allowFallback = (idx == messagingEntries.lastIndex) &&
                    (isMediaOrStickerPhrase(entry.text) || entry.uri != null || messagingEntries.size == 1)
                val uriKey = entry.uri?.toString().orEmpty()
                val cacheKey = "$notificationKey|${entry.signature}|$uriKey"
                if (entry.uri != null && !uriKey.isEmpty() && processedMediaKeys.contains(cacheKey)) {
                    continue
                }
                val extracted = NotificationImageHelper.extractMediaForMessage(
                    context = ctx,
                    sbn = sbn,
                    notification = notification,
                    extras = extras,
                    title = title,
                    text = entry.formattedBody,
                    messageUri = entry.uri,
                    messageMimeType = entry.mimeType,
                    allowMessagingFallback = allowFallback,
                    hasMessagingStyle = true,
                    avatarHashes = avatarHashes,
                )
                if (extracted != null) {
                    mediaByLocalIndex[entry.localIndex] = extracted
                    if (uriKey.isNotEmpty()) {
                        processedMediaKeys.add(cacheKey)
                    }
                }
            }

            submitDbTask {
                try {
                    val dbHelper = NotificationDatabaseHelper.getInstance(ctx)
                    val appName = resolveAppName(pkg)
                    val inputs = messagingEntries.map { entry ->
                        NotificationDatabaseHelper.ThreadMessageInput(
                            signature = entry.signature,
                            sender = entry.sender,
                            text = entry.text,
                            formattedBody = entry.formattedBody,
                            timeMs = entry.timeMs,
                            isSelf = entry.isSelf,
                            hasMediaHint = mediaByLocalIndex.containsKey(entry.localIndex),
                            localIndex = entry.localIndex,
                            isMediaPlaceholder = entry.isMediaPlaceholder,
                        )
                    }
                    val plan = dbHelper.planMessagingThreadDelta(
                        notificationKey = notificationKey,
                        packageName = pkg,
                        currInputs = inputs,
                    )
                    val patchedRowIds = HashSet<Long>()
                    for (patchCandidate in plan.mediaPatchCandidates) {
                        val media = mediaByLocalIndex[patchCandidate.input.localIndex] ?: continue
                        val savedPath = NotificationImageHelper.persistImageBytes(ctx, media) ?: continue
                        val updatedRow = dbHelper.patchNotificationImage(
                            rowId = patchCandidate.targetRowId,
                            imagePath = savedPath,
                            contentHash = sha256("$pkg|${title.orEmpty()}|${patchCandidate.input.formattedBody}|${patchCandidate.input.timeMs}|${media.sha256}"),
                        )
                        if (updatedRow != null) {
                            patchedRowIds.add(patchCandidate.targetRowId)
                            NotistarEventBus.emitNotificationUpdated(updatedRow)
                        }
                    }

                    val textPatchedRowInfo = HashMap<Int, Pair<Long, Boolean>>()
                    for (textPatch in plan.textPatchCandidates) {
                        val input = textPatch.input
                        val media = mediaByLocalIndex[input.localIndex]
                        val savedPath = if (media != null) {
                            NotificationImageHelper.persistImageBytes(ctx, media)
                        } else {
                            null
                        }
                        val updatedRow = dbHelper.patchNotificationTextAndMedia(
                            rowId = textPatch.targetRowId,
                            title = title,
                            formattedBody = input.formattedBody,
                            imagePath = savedPath,
                            contentHash = sha256("$pkg|${title.orEmpty()}|${input.formattedBody}|${input.timeMs}|${media?.sha256.orEmpty()}"),
                        )
                        if (updatedRow != null) {
                            val hasImg = (updatedRow["imagePath"] as? String)?.isNotBlank() == true
                            textPatchedRowInfo[input.localIndex] = textPatch.targetRowId to hasImg
                            NotistarEventBus.emitNotificationUpdated(updatedRow)
                        }
                    }

                    val insertedRowInfo = HashMap<Int, Pair<Long, Boolean>>()
                    for (newItem in plan.newEntries) {
                        val input = newItem.input
                        if (input.isSelf) continue
                        val msgBody = input.formattedBody
                        val msgPostedAt = input.timeMs.takeIf { it > 1_500_000_000_000L } ?: rawPostedAt
                        val msgCapturedAt = if (fromInitialSync && msgPostedAt in 1L until nowCapturedAt) {
                            msgPostedAt
                        } else {
                            nowCapturedAt
                        }
                        val entryMedia = mediaByLocalIndex[input.localIndex]
                        val hashInput = "$pkg|${title.orEmpty()}|$msgBody|${input.timeMs}|${entryMedia?.sha256.orEmpty()}"
                        val contentHash = sha256(hashInput)
                        val entryActionUri = extractActionUri(title, msgBody, subText)

                        val inserted = dbHelper.insertNotificationIfNotDuplicate(
                            notificationKey = notificationKey,
                            packageName = pkg,
                            appName = appName,
                            title = title,
                            text = msgBody,
                            bigText = msgBody,
                            subText = subText,
                            summaryText = summaryText,
                            conversationTitle = conversationTitle,
                            category = effectiveCategory,
                            channelId = channelId,
                            postedAt = msgPostedAt,
                            capturedAt = msgCapturedAt,
                            isOngoing = isOngoing,
                            isGroupSummary = isGroupSummary,
                            contentHash = contentHash,
                            dedupWindowMs = dedupWindowMs,
                            imagePathProvider = if (entryMedia != null) {
                                { NotificationImageHelper.persistImageBytes(ctx, entryMedia) }
                            } else {
                                null
                            },
                            isInitialSync = fromInitialSync,
                            actionUri = entryActionUri,
                            preRecoveredDeletedText = newItem.replacedOriginalText,
                            preRecoveredImagePath = newItem.replacedOriginalImagePath,
                            onExistingUpdated = { updatedRow ->
                                NotistarEventBus.emitNotificationUpdated(updatedRow)
                            },
                        )
                        if (inserted != null) {
                            val rowId = (inserted["id"] as? Number)?.toLong() ?: 0L
                            val hasImg = (inserted["imagePath"] as? String)?.isNotBlank() == true
                            if (rowId > 0L) {
                                insertedRowInfo[input.localIndex] = rowId to hasImg
                            }
                            NotistarEventBus.emitNotificationAdded(inserted)
                        }
                    }

                    dbHelper.commitMessagingThreadSnapshot(
                        notificationKey = notificationKey,
                        currInputs = inputs,
                        insertedRowInfo = insertedRowInfo,
                        patchedRowIds = patchedRowIds,
                        textPatchedRowInfo = textPatchedRowInfo,
                        nowMs = nowCapturedAt,
                    )
                } catch (_: Exception) {
                    // Keep listener resilient against malformed MessagingStyle payloads
                }
            }
            return
        }

        val extractedMedia = if (!isOngoing || isCallLike || isMediaPlayback) {
            NotificationImageHelper.extractNotificationImage(
                context = ctx,
                sbn = sbn,
                notification = notification,
                extras = extras,
                title = title,
                text = text,
                isMediaPlayback = isMediaPlayback,
                mediaArtBitmap = mediaSessionInfo?.artBitmap,
            )
        } else {
            null
        }

        if (title == null && text == null && bigText == null && extractedMedia == null) {
            return
        }

        val notifWhen = notification.`when`
        val useChronometerWhen = isCall &&
            isOngoing &&
            !isRingingOrWaitingPhrase(title, text, bigText) &&
            (showChronometer || category == Notification.CATEGORY_CALL) &&
            notifWhen > 0L &&
            notifWhen in (nowCapturedAt - 12L * 3600_000L)..nowCapturedAt
        val postedAt = if (useChronometerWhen) notifWhen else rawPostedAt
        val capturedAt = when {
            useChronometerWhen -> notifWhen
            fromInitialSync && rawPostedAt in 1L until nowCapturedAt -> rawPostedAt
            else -> nowCapturedAt
        }
        val actionUri = extractActionUri(title, text, bigText, subText)
        val endedPhrase = isCall && !isOngoing && isCallEndedPhrase(title, text, bigText)

        submitDbTask {
            try {
                val dbHelper = NotificationDatabaseHelper.getInstance(ctx)
                if (endedPhrase) {
                    val closedCall = dbHelper.closeActiveCallNotification(
                        notificationKey = notificationKey,
                        packageName = pkg,
                        title = title,
                        endedAtMs = nowCapturedAt,
                    )
                    if (closedCall != null) {
                        NotistarEventBus.emitNotificationUpdated(closedCall)
                        return@submitDbTask
                    }
                }

                val appName = resolveAppName(pkg)
                val hashInput = "$pkg|${title.orEmpty()}|${text.orEmpty()}|${bigText.orEmpty()}|${extractedMedia?.sha256.orEmpty()}"
                val contentHash = sha256(hashInput)

                if (isCall && isOngoing && !notificationKey.isNullOrEmpty()) {
                    val (updatedCall, handled) = dbHelper.upsertOngoingCallNotification(
                        notificationKey = notificationKey,
                        packageName = pkg,
                        appName = appName,
                        title = title,
                        text = text,
                        bigText = bigText,
                        subText = subText,
                        summaryText = summaryText,
                        conversationTitle = conversationTitle,
                        channelId = channelId,
                        postedAt = postedAt,
                        capturedAt = capturedAt,
                        contentHash = contentHash,
                        isChronometerActive = showChronometer,
                    )
                    if (handled) {
                        if (updatedCall != null) {
                            NotistarEventBus.emitNotificationUpdated(updatedCall)
                        }
                        return@submitDbTask
                    }
                }

                val inserted = dbHelper.insertNotificationIfNotDuplicate(
                    notificationKey = notificationKey,
                    packageName = pkg,
                    appName = appName,
                    title = title,
                    text = text,
                    bigText = bigText,
                    subText = subText,
                    summaryText = summaryText,
                    conversationTitle = conversationTitle,
                    category = effectiveCategory,
                    channelId = channelId,
                    postedAt = postedAt,
                    capturedAt = capturedAt,
                    isOngoing = isOngoing,
                    isGroupSummary = isGroupSummary,
                    contentHash = contentHash,
                    dedupWindowMs = dedupWindowMs,
                    imagePathProvider = if (extractedMedia != null) {
                        { NotificationImageHelper.persistImageBytes(ctx, extractedMedia) }
                    } else {
                        null
                    },
                    isInitialSync = fromInitialSync,
                    actionUri = actionUri,
                    onExistingUpdated = { updatedRow ->
                        NotistarEventBus.emitNotificationUpdated(updatedRow)
                    },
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

        synchronized(processedMediaKeys) {
            val prefix = "$key|"
            val iter = processedMediaKeys.iterator()
            while (iter.hasNext()) {
                if (iter.next().startsWith(prefix)) {
                    iter.remove()
                }
            }
        }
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

    private data class MessagingEntry(
        val localIndex: Int,
        val sender: String?,
        val text: String,
        val formattedBody: String,
        val timeMs: Long,
        val mimeType: String?,
        val uri: Uri?,
        val isSelf: Boolean,
        val signature: String,
        val isMediaPlaceholder: Boolean = false,
    )

    private data class RawMessagingItem(
        val originalIndex: Int,
        val sender: String?,
        val rawText: String?,
        val timeMs: Long,
        var mimeType: String?,
        var uri: Uri?,
        val isSelf: Boolean,
    )

    @Suppress("DEPRECATION")
    private fun extractMessagingEntries(
        extras: Bundle,
        rawTitle: String?,
        conversationTitle: String?,
        isGroupConversation: Boolean,
    ): List<MessagingEntry> {
        val parcelables: Array<Parcelable>? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            extras.getParcelableArray(Notification.EXTRA_MESSAGES, Parcelable::class.java)
        } else {
            extras.getParcelableArray(Notification.EXTRA_MESSAGES)
        }
        if (parcelables.isNullOrEmpty()) return emptyList()

        val selfDisplayName = extras.getCharSequence(Notification.EXTRA_SELF_DISPLAY_NAME)?.toString()?.trim()
        val selfPerson = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                extras.getParcelable(Notification.EXTRA_MESSAGING_PERSON, android.app.Person::class.java)
            } else {
                extras.getParcelable(Notification.EXTRA_MESSAGING_PERSON)
            }
        } else {
            null
        }
        val selfPersonName = selfPerson?.name?.toString()?.trim()
        val selfPersonKey = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) selfPerson?.key?.trim() else null

        val rawItems = ArrayList<RawMessagingItem>(parcelables.size)
        for (i in parcelables.indices) {
            val bundle = parcelables[i] as? Bundle ?: continue
            val mimeType = bundle.getString("type")?.trim()?.takeIf { it.isNotEmpty() }
            val uri: Uri? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                bundle.getParcelable("uri", Uri::class.java)
            } else {
                bundle.getParcelable("uri")
            }
            val rawMsgText = bundle.getCharSequence("text")?.toString()?.trim()?.takeIf { it.isNotEmpty() }
            if (rawMsgText == null && uri == null) continue

            var sender = bundle.getCharSequence("sender")?.toString()?.trim()?.takeIf { it.isNotEmpty() }
            var senderPersonKey: String? = null
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                val person = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    bundle.getParcelable("sender_person", android.app.Person::class.java)
                } else {
                    bundle.getParcelable("sender_person")
                }
                if (person != null) {
                    if (sender.isNullOrEmpty()) {
                        sender = person.name?.toString()?.trim()?.takeIf { it.isNotEmpty() }
                    }
                    senderPersonKey = person.key?.trim()?.takeIf { it.isNotEmpty() }
                }
            }

            val isSelf = (selfPersonKey != null && senderPersonKey != null && selfPersonKey == senderPersonKey) ||
                (!selfPersonName.isNullOrEmpty() && sender != null && sender.equals(selfPersonName, ignoreCase = true)) ||
                (!selfDisplayName.isNullOrEmpty() && sender != null && sender.equals(selfDisplayName, ignoreCase = true)) ||
                (sender != null && sender.equals("You", ignoreCase = true))

            val timeMs = bundle.getLong("time", 0L).let { if (it > 1_500_000_000_000L) it else 0L }
            rawItems.add(
                RawMessagingItem(
                    originalIndex = i,
                    sender = sender,
                    rawText = rawMsgText,
                    timeMs = timeMs,
                    mimeType = mimeType,
                    uri = uri,
                    isSelf = isSelf,
                )
            )
        }

        if (rawItems.isEmpty()) return emptyList()

        // Merge Instagram/WhatsApp split media attachments (empty-text URI message adjacent to text label)
        // so 1 shared reel/photo stays 1 card carrying its thumbnail instead of spawning a spare '📷 Photo'.
        val consumed = BooleanArray(rawItems.size)
        fun canPairMediaAndText(mediaItem: RawMessagingItem, textItem: RawMessagingItem): Boolean {
            if (textItem.rawText.isNullOrEmpty() || textItem.uri != null) return false
            if (mediaItem.isSelf != textItem.isSelf) return false
            val sameSender = mediaItem.sender.isNullOrEmpty() ||
                textItem.sender.isNullOrEmpty() ||
                mediaItem.sender.equals(textItem.sender, ignoreCase = true)
            if (!sameSender) return false
            return mediaItem.timeMs == 0L ||
                textItem.timeMs == 0L ||
                kotlin.math.abs(mediaItem.timeMs - textItem.timeMs) <= 5000L
        }

        for (i in rawItems.indices) {
            if (consumed[i]) continue
            val item = rawItems[i]
            if (!item.rawText.isNullOrEmpty() || item.uri == null) continue
            if (i + 1 < rawItems.size && !consumed[i + 1] && canPairMediaAndText(item, rawItems[i + 1])) {
                rawItems[i + 1].uri = item.uri
                rawItems[i + 1].mimeType = item.mimeType ?: rawItems[i + 1].mimeType
                consumed[i] = true
            } else if (i - 1 >= 0 && !consumed[i - 1] && canPairMediaAndText(item, rawItems[i - 1])) {
                rawItems[i - 1].uri = item.uri
                rawItems[i - 1].mimeType = item.mimeType ?: rawItems[i - 1].mimeType
                consumed[i] = true
            }
        }

        val cleanTitle = stripMessageCountSuffix(conversationTitle ?: rawTitle).orEmpty()
        val entries = ArrayList<MessagingEntry>(rawItems.size)
        for (i in rawItems.indices) {
            if (consumed[i]) continue
            val item = rawItems[i]
            val isPlaceholder = item.rawText.isNullOrEmpty()
            val msgText = item.rawText
                ?: if (item.mimeType?.contains("webp", ignoreCase = true) == true) "Sticker" else "📷 Photo"
            val sender = item.sender
            val showSenderPrefix = sender != null && (
                isGroupConversation ||
                    !conversationTitle.isNullOrEmpty() ||
                    (cleanTitle.isNotEmpty() && !sender.equals(cleanTitle, ignoreCase = true))
                )
            val formattedBody = if (showSenderPrefix) "$sender: $msgText" else msgText
            val signature = "${item.timeMs}|${sender.orEmpty()}|$msgText"

            entries.add(
                MessagingEntry(
                    localIndex = item.originalIndex,
                    sender = sender,
                    text = msgText,
                    formattedBody = formattedBody,
                    timeMs = item.timeMs,
                    mimeType = item.mimeType,
                    uri = item.uri,
                    isSelf = item.isSelf,
                    signature = signature,
                    isMediaPlaceholder = isPlaceholder,
                )
            )
        }
        return entries
    }

    private fun stripMessageCountSuffix(raw: String?): String? {
        val trimmed = raw?.trim()?.takeIf { it.isNotEmpty() } ?: return null
        val cleaned = trimmed.replace(Regex("""\s*\(\d+\s+(?:new\s+)?messages?\)$""", RegexOption.IGNORE_CASE), "").trim()
        return cleaned.ifEmpty { trimmed }
    }

    private fun normalizeTitle(
        rawTitle: String?,
        appNameHint: String,
        conversationTitle: String?,
        isGroupConversation: Boolean,
        messagingEntries: List<MessagingEntry>,
    ): String? {
        if (isGroupConversation && !conversationTitle.isNullOrBlank()) {
            return stripMessageCountSuffix(conversationTitle)
        }
        val cleaned = stripMessageCountSuffix(rawTitle)
        if (messagingEntries.isNotEmpty()) {
            val nonSelfSender = messagingEntries.lastOrNull { !it.isSelf && !it.sender.isNullOrBlank() }?.sender
            if (cleaned.isNullOrBlank() ||
                cleaned.equals("WhatsApp", ignoreCase = true) ||
                cleaned.equals(appNameHint, ignoreCase = true)
            ) {
                if (!nonSelfSender.isNullOrBlank()) {
                    return nonSelfSender
                }
            }
        }
        return cleaned
    }

    private fun isMediaOrStickerPhrase(text: String): Boolean {
        val lower = text.lowercase()
        return lower.contains("sticker") ||
            lower.contains("gif") ||
            lower.contains("📷") ||
            lower.contains("🖼") ||
            lower.contains("photo") ||
            lower.contains("image") ||
            lower.contains("reel") ||
            lower.contains("video") ||
            lower.contains("post") ||
            lower.contains("story") ||
            lower.contains("clip")
    }

    private fun isTransientOngoingSyncNoise(
        pkg: String,
        title: String?,
        text: String?,
        bigText: String?,
    ): Boolean {
        val lowerPkg = pkg.lowercase()
        val combined = listOfNotNull(title, text, bigText).joinToString(" ").lowercase()
        if (lowerPkg == "com.whatsapp" || lowerPkg == "com.whatsapp.w4b") {
            return combined.contains("checking for new messages") ||
                combined.contains("you may have new messages") ||
                combined.contains("backing up messages") ||
                combined.contains("backup in progress") ||
                combined.contains("preparing backup") ||
                combined.contains("restoring media") ||
                combined.contains("finishing backup") ||
                combined.contains("syncing messages") ||
                combined.contains("downloading...") ||
                combined.contains("uploading...")
        }
        return false
    }

    private data class MediaSessionInfo(
        val title: String?,
        val artist: String?,
        val artBitmap: Bitmap?,
    )

    @Suppress("DEPRECATION")
    private fun extractMediaSessionInfo(context: Context, extras: Bundle): MediaSessionInfo? {
        return try {
            val token: MediaSession.Token? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                extras.getParcelable(Notification.EXTRA_MEDIA_SESSION, MediaSession.Token::class.java)
            } else {
                extras.getParcelable(Notification.EXTRA_MEDIA_SESSION)
            }
            if (token == null) return null
            val controller = MediaController(context, token)
            val meta = controller.metadata ?: return null
            val mediaTitle = firstNonBlank(
                meta.getString(MediaMetadata.METADATA_KEY_DISPLAY_TITLE),
                meta.getString(MediaMetadata.METADATA_KEY_TITLE),
            )
            val mediaArtist = firstNonBlank(
                meta.getString(MediaMetadata.METADATA_KEY_ARTIST),
                meta.getString(MediaMetadata.METADATA_KEY_DISPLAY_SUBTITLE),
                meta.getString(MediaMetadata.METADATA_KEY_ALBUM_ARTIST),
                meta.getString(MediaMetadata.METADATA_KEY_ALBUM),
            )
            val art = meta.getBitmap(MediaMetadata.METADATA_KEY_DISPLAY_ICON)
                ?: meta.getBitmap(MediaMetadata.METADATA_KEY_ALBUM_ART)
                ?: meta.getBitmap(MediaMetadata.METADATA_KEY_ART)
            MediaSessionInfo(
                title = mediaTitle,
                artist = mediaArtist,
                artBitmap = art?.takeIf { !it.isRecycled },
            )
        } catch (_: Exception) {
            null
        }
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

    private fun isCallLikeNotification(
        pkg: String,
        notification: Notification,
        extras: Bundle,
        title: String?,
        text: String?,
        bigText: String?,
        showChronometer: Boolean,
        hasMessagingStyle: Boolean = false,
    ): Boolean {
        if (notification.category == Notification.CATEGORY_CALL) return true
        val template = extras.getString("android.template").orEmpty()
        if (template.contains("CallStyle", ignoreCase = true)) return true
        if (extras.containsKey("android.callPerson")) return true
        val isOngoing = (notification.flags and Notification.FLAG_ONGOING_EVENT) != 0
        if (isOngoing && showChronometer && VOIP_CALL_PACKAGES.contains(pkg) &&
            !template.contains("MediaStyle", ignoreCase = true)
        ) {
            return true
        }
        if (notification.category == Notification.CATEGORY_MESSAGE ||
            notification.category == Notification.CATEGORY_TRANSPORT ||
            hasMessagingStyle ||
            template.contains("MessagingStyle", ignoreCase = true) ||
            template.contains("MediaStyle", ignoreCase = true) ||
            extras.containsKey(Notification.EXTRA_MEDIA_SESSION)
        ) {
            return false
        }
        val combined = listOfNotNull(title, text, bigText).joinToString(" ").lowercase()
        return combined.contains("ongoing call") ||
            combined.contains("whatsapp call") ||
            combined.contains("telegram call") ||
            combined.contains("instagram call") ||
            combined.contains("messenger call") ||
            combined.contains("voice call") ||
            combined.contains("video call") ||
            combined.contains("audio call") ||
            combined.contains("group call") ||
            combined.contains("in a call") ||
            combined.contains("in call") ||
            combined.contains("voice connected") ||
            combined.contains("ongoing meeting") ||
            combined.contains("tap to return to call") ||
            combined.contains("tap to return") && combined.contains("call") ||
            combined.contains("incoming call") ||
            combined.contains("missed call") ||
            combined.contains("missed group") ||
            combined.contains("outgoing call") ||
            combined.contains("call ended") ||
            combined.contains("voice chat") ||
            combined.contains("video chat")
    }

    private fun isRingingOrWaitingPhrase(title: String?, text: String?, bigText: String?): Boolean {
        val combined = listOfNotNull(title, text, bigText).joinToString(" ").lowercase()
        val isActive = combined.contains("ongoing") ||
            combined.contains("in call") ||
            combined.contains("active call") ||
            combined.contains("connected") ||
            combined.contains("on call") ||
            combined.contains("tap to return") ||
            combined.contains("in progress")
        if (isActive) return false
        return combined.contains("incoming") ||
            combined.contains("ringing") ||
            combined.contains("dialing") ||
            combined.contains("calling") ||
            combined.contains("connecting") ||
            combined.contains("reconnecting") ||
            combined.contains("waiting")
    }

    private fun isCallEndedPhrase(title: String?, text: String?, bigText: String?): Boolean {
        val combined = listOfNotNull(title, text, bigText).joinToString(" ").lowercase()
        return combined.contains("call ended") ||
            combined.contains("ended call") ||
            combined.contains("voice call ended") ||
            combined.contains("video call ended") ||
            combined.contains("audio call ended") ||
            combined.contains("voice chat ended") ||
            combined.contains("video chat ended") ||
            combined.contains("call disconnected")
    }

    private val VOIP_CALL_PACKAGES = setOf(
        "com.whatsapp",
        "com.whatsapp.w4b",
        "org.telegram.messenger",
        "org.telegram.messenger.web",
        "org.thunderdog.challegram",
        "com.snapchat.android",
        "com.instagram.android",
        "com.facebook.orca",
        "com.discord",
        "org.thoughtcrime.securesms",
        "com.viber.voip",
        "com.google.android.apps.tachyon",
        "com.google.android.apps.meetings",
        "us.zoom.videomeetings",
        "com.microsoft.teams",
        "com.skype.raider",
        "com.Slack",
        "jp.naver.line.android",
    )

    private fun extractActionUri(vararg fields: String?): String? {
        val urlRegex = Regex("""https?://[^\s<>"')\]]+""", RegexOption.IGNORE_CASE)
        for (raw in fields) {
            val s = raw?.trim() ?: continue
            val match = urlRegex.find(s) ?: continue
            val candidate = match.value.trimEnd('.', ',', ';', ':')
            if (candidate.startsWith("http://", ignoreCase = true) ||
                candidate.startsWith("https://", ignoreCase = true)
            ) {
                return candidate
            }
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

        private val contentIntentCache: MutableMap<String, PendingIntent> =
            Collections.synchronizedMap(
                object : LinkedHashMap<String, PendingIntent>(256, 0.75f, true) {
                    override fun removeEldestEntry(
                        eldest: MutableMap.MutableEntry<String, PendingIntent>?
                    ): Boolean = size > 500
                }
            )

        private val processedMediaKeys: MutableSet<String> =
            Collections.synchronizedSet(
                Collections.newSetFromMap(
                    object : LinkedHashMap<String, Boolean>(512, 0.75f, true) {
                        override fun removeEldestEntry(
                            eldest: MutableMap.MutableEntry<String, Boolean>?
                        ): Boolean = size > 500
                    }
                )
            )

        fun cacheContentIntent(key: String, intent: PendingIntent) {
            contentIntentCache[key] = intent
        }

        fun evictContentIntent(key: String) {
            contentIntentCache.remove(key)
        }

        fun getContentIntent(key: String): PendingIntent? {
            if (key.isBlank()) return null
            val live = try {
                activeInstance?.activeNotifications
                    ?.firstOrNull { it.key == key }
                    ?.notification
                    ?.contentIntent
            } catch (_: Exception) {
                null
            }
            if (live != null) {
                contentIntentCache[key] = live
                return live
            }
            return contentIntentCache[key]
        }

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
            if (isServiceConnected) return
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
