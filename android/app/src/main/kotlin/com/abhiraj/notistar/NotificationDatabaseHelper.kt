package com.abhiraj.notistar

import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import android.util.JsonReader
import android.util.JsonToken
import android.util.JsonWriter
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.io.InputStream
import java.io.InputStreamReader
import java.io.OutputStreamWriter
import java.security.MessageDigest
import java.util.Calendar

class NotificationDatabaseHelper private constructor(context: Context) :
    SQLiteOpenHelper(context.applicationContext, DATABASE_NAME, null, DATABASE_VERSION) {

    private val appContext: Context = context.applicationContext

    init {
        setWriteAheadLoggingEnabled(true)
    }

    override fun onConfigure(db: SQLiteDatabase) {
        super.onConfigure(db)
        db.enableWriteAheadLogging()
        try {
            db.rawQuery("PRAGMA busy_timeout = 3000", null).use { it.moveToFirst() }
        } catch (_: Exception) {
        }
    }

    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL(
            """
            CREATE TABLE $TABLE_NOTIFICATIONS (
                $COL_ID INTEGER PRIMARY KEY AUTOINCREMENT,
                $COL_NOTIFICATION_KEY TEXT,
                $COL_PACKAGE_NAME TEXT NOT NULL,
                $COL_APP_NAME TEXT NOT NULL,
                $COL_TITLE TEXT,
                $COL_TEXT TEXT,
                $COL_BIG_TEXT TEXT,
                $COL_SUB_TEXT TEXT,
                $COL_SUMMARY_TEXT TEXT,
                $COL_CONVERSATION_TITLE TEXT,
                $COL_CATEGORY TEXT,
                $COL_CHANNEL_ID TEXT,
                $COL_POSTED_AT INTEGER NOT NULL,
                $COL_CAPTURED_AT INTEGER NOT NULL,
                $COL_REMOVED_AT INTEGER,
                $COL_IS_ONGOING INTEGER NOT NULL DEFAULT 0,
                $COL_IS_GROUP_SUMMARY INTEGER NOT NULL DEFAULT 0,
                $COL_IS_STARRED INTEGER NOT NULL DEFAULT 0,
                $COL_CONTENT_HASH TEXT NOT NULL,
                $COL_IS_DELETED_NOTICE INTEGER NOT NULL DEFAULT 0,
                $COL_DELETED_ORIGINAL_TEXT TEXT,
                $COL_IMAGE_PATH TEXT,
                $COL_ACTION_URI TEXT
            )
            """.trimIndent()
        )
        db.execSQL("CREATE INDEX idx_notif_captured_at ON $TABLE_NOTIFICATIONS($COL_CAPTURED_AT DESC)")
        db.execSQL("CREATE INDEX idx_notif_package ON $TABLE_NOTIFICATIONS($COL_PACKAGE_NAME)")
        db.execSQL("CREATE INDEX idx_notif_starred ON $TABLE_NOTIFICATIONS($COL_IS_STARRED)")
        db.execSQL("CREATE INDEX idx_notif_hash_time ON $TABLE_NOTIFICATIONS($COL_CONTENT_HASH, $COL_CAPTURED_AT DESC)")
        db.execSQL("CREATE INDEX idx_notif_key ON $TABLE_NOTIFICATIONS($COL_NOTIFICATION_KEY)")
        db.execSQL("CREATE INDEX idx_notif_deleted ON $TABLE_NOTIFICATIONS($COL_IS_DELETED_NOTICE)")
        db.execSQL(
            """
            CREATE TABLE IF NOT EXISTS $TABLE_DELETED_CALL_KEYS (
                $COL_NOTIFICATION_KEY TEXT PRIMARY KEY
            )
            """.trimIndent()
        )
        createScreenTimeTables(db)
        createThreadSnapshotsTable(db)
    }

    private fun createThreadSnapshotsTable(db: SQLiteDatabase) {
        db.execSQL(
            """
            CREATE TABLE IF NOT EXISTS $TABLE_THREAD_SNAPSHOTS (
                $COL_NOTIFICATION_KEY TEXT PRIMARY KEY,
                $COL_SNAPSHOT_JSON TEXT NOT NULL,
                $COL_UPDATED_AT INTEGER NOT NULL
            )
            """.trimIndent()
        )
    }

    private fun createScreenTimeTables(db: SQLiteDatabase) {
        db.execSQL(
            """
            CREATE TABLE IF NOT EXISTS $TABLE_SCREEN_SESSIONS (
                $COL_ID INTEGER PRIMARY KEY AUTOINCREMENT,
                $COL_PACKAGE_NAME TEXT NOT NULL,
                $COL_APP_NAME TEXT NOT NULL,
                $COL_START_AT INTEGER NOT NULL,
                $COL_END_AT INTEGER NOT NULL,
                $COL_DURATION_MS INTEGER NOT NULL,
                UNIQUE($COL_PACKAGE_NAME, $COL_START_AT)
            )
            """.trimIndent()
        )
        db.execSQL("CREATE INDEX IF NOT EXISTS idx_session_range ON $TABLE_SCREEN_SESSIONS($COL_START_AT, $COL_END_AT)")
        db.execSQL("CREATE INDEX IF NOT EXISTS idx_session_pkg ON $TABLE_SCREEN_SESSIONS($COL_PACKAGE_NAME, $COL_START_AT DESC)")
        db.execSQL(
            """
            CREATE TABLE IF NOT EXISTS $TABLE_SCREEN_UNLOCKS (
                $COL_UNLOCKED_AT INTEGER PRIMARY KEY
            )
            """.trimIndent()
        )
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        if (oldVersion < 2) {
            db.execSQL(
                """
                CREATE TABLE IF NOT EXISTS $TABLE_DELETED_CALL_KEYS (
                    $COL_NOTIFICATION_KEY TEXT PRIMARY KEY
                )
                """.trimIndent()
            )
        }
        if (oldVersion < 3) {
            val dialerPkg = CallLogSyncHelper.resolveDefaultDialerPackage(appContext)
            val dialerLabel = CallLogSyncHelper.resolveAppLabel(appContext, dialerPkg)
            db.execSQL(
                """
                UPDATE $TABLE_NOTIFICATIONS
                SET $COL_PACKAGE_NAME = ?, $COL_APP_NAME = ?
                WHERE $COL_PACKAGE_NAME IN ('com.samsung.android.incallui', 'com.android.incallui', 'com.android.server.telecom')
                """.trimIndent(),
                arrayOf(dialerPkg, dialerLabel)
            )
        }
        if (oldVersion < 4) {
            db.execSQL("ALTER TABLE $TABLE_NOTIFICATIONS ADD COLUMN $COL_IS_DELETED_NOTICE INTEGER NOT NULL DEFAULT 0")
            db.execSQL("ALTER TABLE $TABLE_NOTIFICATIONS ADD COLUMN $COL_DELETED_ORIGINAL_TEXT TEXT")
            db.execSQL("CREATE INDEX IF NOT EXISTS idx_notif_deleted ON $TABLE_NOTIFICATIONS($COL_IS_DELETED_NOTICE)")
        }
        if (oldVersion < 5) {
            db.delete(TABLE_NOTIFICATIONS, "$COL_IS_GROUP_SUMMARY = 1", null)
        }
        if (oldVersion < 6) {
            createScreenTimeTables(db)
        }
        if (oldVersion < 7) {
            db.execSQL("ALTER TABLE $TABLE_NOTIFICATIONS ADD COLUMN $COL_IMAGE_PATH TEXT")
        }
        if (oldVersion < 8) {
            db.execSQL("ALTER TABLE $TABLE_NOTIFICATIONS ADD COLUMN $COL_ACTION_URI TEXT")
        }
        if (oldVersion < 9) {
            createThreadSnapshotsTable(db)
        }
    }

    data class ThreadMessageInput(
        val signature: String,
        val sender: String?,
        val text: String,
        val formattedBody: String,
        val timeMs: Long,
        val isSelf: Boolean,
        val hasMediaHint: Boolean,
        val localIndex: Int,
        val isMediaPlaceholder: Boolean = false,
    )

    data class StoredSnapshotEntry(
        val sig: String,
        val txt: String,
        val fmt: String,
        val ts: Long,
        val rowId: Long,
        val hasImg: Boolean,
        val placeholder: Boolean = false,
    )

    data class ThreadDeltaPlan(
        val newEntries: List<ThreadNewEntry>,
        val mediaPatchCandidates: List<ThreadMediaPatchCandidate>,
        val textPatchCandidates: List<ThreadTextPatchCandidate> = emptyList(),
    )

    data class ThreadNewEntry(
        val input: ThreadMessageInput,
        val replacedOriginalText: String?,
        val replacedOriginalImagePath: String?,
    )

    data class ThreadMediaPatchCandidate(
        val input: ThreadMessageInput,
        val targetRowId: Long,
    )

    data class ThreadTextPatchCandidate(
        val input: ThreadMessageInput,
        val targetRowId: Long,
    )

    @Synchronized
    fun planMessagingThreadDelta(
        notificationKey: String,
        packageName: String,
        currInputs: List<ThreadMessageInput>,
    ): ThreadDeltaPlan {
        if (currInputs.isEmpty()) {
            return ThreadDeltaPlan(emptyList(), emptyList())
        }
        val db = writableDatabase
        val prevEntries = loadThreadSnapshot(db, notificationKey).toMutableList()
        if (prevEntries.isEmpty()) {
            val newEntries = currInputs.map { ThreadNewEntry(it, null, null) }
            return ThreadDeltaPlan(newEntries, emptyList())
        }

        val prevUsed = BooleanArray(prevEntries.size)
        val matchedPrevIdx = IntArray(currInputs.size) { -1 }

        // Sequential greedy alignment: each prior entry can be consumed once.
        var searchStart = 0
        for (cIdx in currInputs.indices) {
            val curr = currInputs[cIdx]
            var foundIdx = -1
            for (pIdx in searchStart until prevEntries.size) {
                if (prevUsed[pIdx]) continue
                if (entriesMatch(prevEntries[pIdx], curr)) {
                    foundIdx = pIdx
                    break
                }
            }
            if (foundIdx < 0) {
                for (pIdx in 0 until searchStart) {
                    if (prevUsed[pIdx]) continue
                    if (entriesMatch(prevEntries[pIdx], curr)) {
                        foundIdx = pIdx
                        break
                    }
                }
            }
            if (foundIdx >= 0) {
                prevUsed[foundIdx] = true
                matchedPrevIdx[cIdx] = foundIdx
                searchStart = foundIdx + 1
            }
        }

        val mediaPatches = mutableListOf<ThreadMediaPatchCandidate>()
        for (cIdx in currInputs.indices) {
            val pIdx = matchedPrevIdx[cIdx]
            if (pIdx >= 0) {
                val prev = prevEntries[pIdx]
                val curr = currInputs[cIdx]
                if (!prev.hasImg && curr.hasMediaHint && prev.rowId > 0L) {
                    mediaPatches.add(ThreadMediaPatchCandidate(curr, prev.rowId))
                }
            }
        }

        // Only treat items strictly AFTER the last matched existing item OR explicit delete replacements
        // as new notifications, so rolling head trims/duplicates never re-trigger old cards.
        val lastMatchedCurrIdx = matchedPrevIdx.indexOfLast { it >= 0 }
        val newEntries = mutableListOf<ThreadNewEntry>()
        val textPatches = mutableListOf<ThreadTextPatchCandidate>()

        for (cIdx in currInputs.indices) {
            if (matchedPrevIdx[cIdx] >= 0) continue
            val curr = currInputs[cIdx]
            val explicitDelete = isExplicitDeletedPhrase(curr.text) || isExplicitDeletedPhrase(curr.formattedBody)
            if (cIdx <= lastMatchedCurrIdx && !explicitDelete) {
                // Head item shifted/edited without being a new tail message or explicit delete
                continue
            }

            if (!curr.isSelf && !curr.isMediaPlaceholder && !explicitDelete) {
                val promoPrevIdx = prevEntries.indices.firstOrNull { pIdx ->
                    if (prevUsed[pIdx]) return@firstOrNull false
                    val p = prevEntries[pIdx]
                    p.placeholder &&
                        p.rowId > 0L &&
                        (curr.timeMs == 0L || p.ts == 0L || kotlin.math.abs(curr.timeMs - p.ts) <= 10_000L)
                }
                if (promoPrevIdx != null) {
                    prevUsed[promoPrevIdx] = true
                    textPatches.add(ThreadTextPatchCandidate(curr, prevEntries[promoPrevIdx].rowId))
                    continue
                }
            }

            var replacedText: String? = null
            var replacedImagePath: String? = null
            if (explicitDelete) {
                val replacedPrev = findReplacedSnapshotEntry(
                    prevEntries = prevEntries,
                    prevUsed = prevUsed,
                    matchedPrevIdx = matchedPrevIdx,
                    currIdx = cIdx,
                    currTimeMs = curr.timeMs,
                    currSender = curr.sender,
                )
                if (replacedPrev != null) {
                    replacedText = replacedPrev.fmt.ifBlank { replacedPrev.txt }
                    if (replacedPrev.rowId > 0L) {
                        replacedImagePath = getImagePathByRowId(db, replacedPrev.rowId)
                    }
                    // Consume the replaced entry so a second delete won't reuse it
                    val idx = prevEntries.indexOf(replacedPrev)
                    if (idx >= 0) prevUsed[idx] = true
                }
            }

            newEntries.add(
                ThreadNewEntry(
                    input = curr,
                    replacedOriginalText = replacedText,
                    replacedOriginalImagePath = replacedImagePath,
                )
            )
        }

        return ThreadDeltaPlan(newEntries, mediaPatches, textPatches)
    }

    @Synchronized
    fun commitMessagingThreadSnapshot(
        notificationKey: String,
        currInputs: List<ThreadMessageInput>,
        insertedRowInfo: Map<Int, Pair<Long, Boolean>>,
        patchedRowIds: Set<Long>,
        textPatchedRowInfo: Map<Int, Pair<Long, Boolean>>,
        nowMs: Long,
    ) {
        val db = writableDatabase
        val prevEntries = loadThreadSnapshot(db, notificationKey)
        val prevBySig = HashMap<String, MutableList<StoredSnapshotEntry>>()
        for (p in prevEntries) {
            prevBySig.getOrPut(p.sig) { mutableListOf() }.add(p)
        }

        val arr = JSONArray()
        for (curr in currInputs) {
            val inserted = insertedRowInfo[curr.localIndex]
            val textPatched = textPatchedRowInfo[curr.localIndex]
            val existingQueue = prevBySig[curr.signature]
            val prevMatch = if (!existingQueue.isNullOrEmpty()) existingQueue.removeAt(0) else null
            val rowId = inserted?.first ?: textPatched?.first ?: prevMatch?.rowId ?: 0L
            val hasImg = inserted?.second
                ?: textPatched?.second
                ?: ((prevMatch?.hasImg == true) || (rowId > 0L && patchedRowIds.contains(rowId)))

            val obj = JSONObject().apply {
                put("sig", curr.signature)
                put("txt", curr.text)
                put("fmt", curr.formattedBody)
                put("ts", curr.timeMs)
                put("rowId", rowId)
                put("hasImg", hasImg)
                put("placeholder", curr.isMediaPlaceholder)
            }
            arr.put(obj)
        }

        val cv = ContentValues().apply {
            put(COL_NOTIFICATION_KEY, notificationKey)
            put(COL_SNAPSHOT_JSON, arr.toString())
            put(COL_UPDATED_AT, nowMs)
        }
        db.insertWithOnConflict(TABLE_THREAD_SNAPSHOTS, null, cv, SQLiteDatabase.CONFLICT_REPLACE)
    }

    @Synchronized
    fun patchNotificationTextAndMedia(
        rowId: Long,
        title: String?,
        formattedBody: String,
        imagePath: String?,
        contentHash: String,
    ): Map<String, Any?>? {
        if (rowId <= 0L) return null
        val db = writableDatabase
        val patch = ContentValues().apply {
            if (!title.isNullOrBlank()) {
                put(COL_TITLE, title)
            }
            put(COL_TEXT, formattedBody)
            put(COL_BIG_TEXT, formattedBody)
            put(COL_CONTENT_HASH, contentHash)
            if (!imagePath.isNullOrBlank()) {
                put(COL_IMAGE_PATH, imagePath)
            }
        }
        val updated = db.update(TABLE_NOTIFICATIONS, patch, "$COL_ID = ?", arrayOf(rowId.toString()))
        if (updated <= 0) return null
        return queryNotificationById(db, rowId)
    }

    @Synchronized
    fun patchNotificationImage(
        rowId: Long,
        imagePath: String,
        contentHash: String? = null,
    ): Map<String, Any?>? {
        if (rowId <= 0L || imagePath.isBlank()) return null
        val db = writableDatabase
        val patch = ContentValues().apply {
            put(COL_IMAGE_PATH, imagePath)
            if (!contentHash.isNullOrBlank()) {
                put(COL_CONTENT_HASH, contentHash)
            }
        }
        val updated = db.update(TABLE_NOTIFICATIONS, patch, "$COL_ID = ? AND ($COL_IMAGE_PATH IS NULL OR $COL_IMAGE_PATH = '')", arrayOf(rowId.toString()))
        if (updated <= 0) return null
        return queryNotificationById(db, rowId)
    }

    private fun queryNotificationById(db: SQLiteDatabase, rowId: Long): Map<String, Any?>? {
        db.rawQuery(
            """
            SELECT $COL_ID, $COL_NOTIFICATION_KEY, $COL_PACKAGE_NAME, $COL_APP_NAME,
                   $COL_TITLE, $COL_TEXT, $COL_BIG_TEXT, $COL_SUB_TEXT, $COL_SUMMARY_TEXT,
                   $COL_CONVERSATION_TITLE, $COL_CATEGORY, $COL_CHANNEL_ID, $COL_POSTED_AT,
                   $COL_CAPTURED_AT, $COL_REMOVED_AT, $COL_IS_ONGOING, $COL_IS_GROUP_SUMMARY,
                   $COL_IS_STARRED, $COL_IS_DELETED_NOTICE, $COL_DELETED_ORIGINAL_TEXT,
                   $COL_IMAGE_PATH, $COL_ACTION_URI
            FROM $TABLE_NOTIFICATIONS
            WHERE $COL_ID = ?
            LIMIT 1
            """.trimIndent(),
            arrayOf(rowId.toString())
        ).use { cursor ->
            if (cursor.moveToFirst()) return cursorToMap(cursor)
        }
        return null
    }

    private fun getImagePathByRowId(db: SQLiteDatabase, rowId: Long): String? {
        db.rawQuery(
            "SELECT $COL_IMAGE_PATH FROM $TABLE_NOTIFICATIONS WHERE $COL_ID = ? LIMIT 1",
            arrayOf(rowId.toString())
        ).use { cursor ->
            if (cursor.moveToFirst()) {
                return cursor.getStringOrNull(0)?.takeIf { it.isNotBlank() }
            }
        }
        return null
    }

    private fun loadThreadSnapshot(db: SQLiteDatabase, notificationKey: String): List<StoredSnapshotEntry> {
        val raw = db.rawQuery(
            "SELECT $COL_SNAPSHOT_JSON FROM $TABLE_THREAD_SNAPSHOTS WHERE $COL_NOTIFICATION_KEY = ? LIMIT 1",
            arrayOf(notificationKey)
        ).use { cursor ->
            if (cursor.moveToFirst()) cursor.getStringOrNull(0) else null
        } ?: return emptyList()

        return try {
            val arr = JSONArray(raw)
            val list = ArrayList<StoredSnapshotEntry>(arr.length())
            for (i in 0 until arr.length()) {
                val obj = arr.optJSONObject(i) ?: continue
                list.add(
                    StoredSnapshotEntry(
                        sig = obj.optString("sig"),
                        txt = obj.optString("txt"),
                        fmt = obj.optString("fmt"),
                        ts = obj.optLong("ts", 0L),
                        rowId = obj.optLong("rowId", 0L),
                        hasImg = obj.optBoolean("hasImg", false),
                        placeholder = obj.optBoolean("placeholder", false),
                    )
                )
            }
            list
        } catch (_: Exception) {
            emptyList()
        }
    }

    private fun entriesMatch(prev: StoredSnapshotEntry, curr: ThreadMessageInput): Boolean {
        if (prev.sig == curr.signature) return true
        if (curr.tsMatchSafe(prev.ts) && prev.txt == curr.text) return true
        return false
    }

    private fun ThreadMessageInput.tsMatchSafe(prevTs: Long): Boolean {
        return timeMs > 0L && prevTs > 0L && timeMs == prevTs
    }

    private fun findReplacedSnapshotEntry(
        prevEntries: List<StoredSnapshotEntry>,
        prevUsed: BooleanArray,
        matchedPrevIdx: IntArray,
        currIdx: Int,
        currTimeMs: Long,
        currSender: String?,
    ): StoredSnapshotEntry? {
        // 1. Exact original timestamp match among unconsumed non-deleted previous items
        if (currTimeMs > 0L) {
            for (pIdx in prevEntries.indices) {
                if (prevUsed[pIdx]) continue
                val p = prevEntries[pIdx]
                if (p.ts == currTimeMs && !isExplicitDeletedPhrase(p.txt)) {
                    return p
                }
            }
        }
        // 2. Positional bounding between neighboring matched items
        var leftBound = -1
        for (i in currIdx - 1 downTo 0) {
            if (matchedPrevIdx[i] >= 0) {
                leftBound = matchedPrevIdx[i]
                break
            }
        }
        var rightBound = prevEntries.size
        for (i in currIdx + 1 until matchedPrevIdx.size) {
            if (matchedPrevIdx[i] >= 0) {
                rightBound = matchedPrevIdx[i]
                break
            }
        }
        val senderPrefix = currSender?.trim()?.takeIf { it.isNotEmpty() }?.let { "$it:" }
        for (pIdx in (leftBound + 1) until rightBound) {
            if (prevUsed[pIdx]) continue
            val p = prevEntries[pIdx]
            if (isExplicitDeletedPhrase(p.txt)) continue
            if (senderPrefix == null || p.fmt.startsWith(senderPrefix, ignoreCase = true) || !p.fmt.contains(":")) {
                return p
            }
        }
        // 3. Fallback to most recent unconsumed non-deleted item in this notification snapshot
        for (pIdx in prevEntries.indices.reversed()) {
            if (prevUsed[pIdx]) continue
            val p = prevEntries[pIdx]
            if (!isExplicitDeletedPhrase(p.txt)) {
                return p
            }
        }
        return null
    }

    @Synchronized
    fun insertNotificationIfNotDuplicate(
        notificationKey: String?,
        packageName: String,
        appName: String,
        title: String?,
        text: String?,
        bigText: String?,
        subText: String?,
        summaryText: String?,
        conversationTitle: String?,
        category: String?,
        channelId: String?,
        postedAt: Long,
        capturedAt: Long,
        isOngoing: Boolean,
        isGroupSummary: Boolean,
        contentHash: String,
        dedupWindowMs: Long,
        imagePathProvider: (() -> String?)? = null,
        isInitialSync: Boolean = false,
        actionUri: String? = null,
        preRecoveredDeletedText: String? = null,
        preRecoveredImagePath: String? = null,
        onExistingUpdated: ((Map<String, Any?>) -> Unit)? = null,
    ): Map<String, Any?>? {
        val db = writableDatabase

        if (dedupWindowMs > 0) {
            val cutoff = capturedAt - dedupWindowMs
            db.rawQuery(
                """
                SELECT $COL_ID FROM $TABLE_NOTIFICATIONS
                WHERE $COL_CONTENT_HASH = ? AND $COL_CAPTURED_AT >= ? AND $COL_REMOVED_AT IS NULL
                LIMIT 1
                """.trimIndent(),
                arrayOf(contentHash, cutoff.toString())
            ).use { cursor ->
                if (cursor.moveToFirst()) {
                    return null
                }
            }
        }

        if (!notificationKey.isNullOrEmpty()) {
            db.rawQuery(
                """
                SELECT $COL_ID, $COL_CONTENT_HASH, $COL_REMOVED_AT, $COL_POSTED_AT,
                       $COL_TITLE, $COL_TEXT, $COL_BIG_TEXT, $COL_IMAGE_PATH, $COL_ACTION_URI
                FROM $TABLE_NOTIFICATIONS
                WHERE $COL_NOTIFICATION_KEY = ?
                ORDER BY $COL_CAPTURED_AT DESC
                LIMIT 1
                """.trimIndent(),
                arrayOf(notificationKey)
            ).use { cursor ->
                if (cursor.moveToFirst()) {
                    val existingId = cursor.getLong(0)
                    val lastHash = cursor.getStringOrNull(1)
                    val removedAtNull = cursor.isNull(2)
                    val lastPostedAt = cursor.getLong(3)
                    val lastTitle = cursor.getStringOrNull(4)
                    val lastText = cursor.getStringOrNull(5)
                    val lastBigText = cursor.getStringOrNull(6)
                    val lastImagePath = cursor.getStringOrNull(7)
                    val lastActionUri = cursor.getStringOrNull(8)
                    val samePayload = lastTitle == title && lastText == text && lastBigText == bigText
                    val isSameActiveMediaPlayback =
                        removedAtNull && category == "transport" && lastTitle == title && lastText == text
                    val withinWindow =
                        isInitialSync || isSameActiveMediaPlayback || postedAt <= lastPostedAt + 1000L
                    if (removedAtNull && withinWindow && (lastHash == contentHash || samePayload || isSameActiveMediaPlayback)) {
                        val patch = ContentValues()
                        if (lastImagePath.isNullOrBlank() && imagePathProvider != null) {
                            val newImagePath = imagePathProvider.invoke()?.takeIf { it.isNotBlank() }
                            if (newImagePath != null) {
                                patch.put(COL_IMAGE_PATH, newImagePath)
                                patch.put(COL_CONTENT_HASH, contentHash)
                            }
                        }
                        if (lastActionUri.isNullOrBlank() && !actionUri.isNullOrBlank()) {
                            patch.put(COL_ACTION_URI, actionUri)
                        }
                        if (patch.size() > 0) {
                            db.update(TABLE_NOTIFICATIONS, patch, "$COL_ID = ?", arrayOf(existingId.toString()))
                            if (onExistingUpdated != null) {
                                queryNotificationById(db, existingId)?.let(onExistingUpdated)
                            }
                        }
                        return null
                    }
                }
            }
        }

        if (category == "call" && (notificationKey == null || !notificationKey.startsWith("call_log_"))) {
            val minPosted = postedAt - 120_000L
            val maxPosted = postedAt + 120_000L
            db.rawQuery(
                """
                SELECT $COL_TITLE, $COL_SUB_TEXT, $COL_POSTED_AT FROM $TABLE_NOTIFICATIONS
                WHERE $COL_PACKAGE_NAME = ?
                  AND $COL_NOTIFICATION_KEY LIKE 'call_log_%'
                  AND $COL_POSTED_AT BETWEEN ? AND ?
                ORDER BY ABS($COL_POSTED_AT - ?) ASC
                LIMIT 5
                """.trimIndent(),
                arrayOf(packageName, minPosted.toString(), maxPosted.toString(), postedAt.toString())
            ).use { cursor ->
                while (cursor.moveToNext()) {
                    val logTitle = cursor.getStringOrNull(0)
                    val logSub = cursor.getStringOrNull(1)
                    val logPostedAt = cursor.getLong(2)
                    if (callersMatch(logTitle, logSub, title, subText, kotlin.math.abs(logPostedAt - postedAt))) {
                        return null
                    }
                }
            }
        }

        val (isDeletedNotice, detectedOriginalText, detectedImagePath) = detectDeletedMessage(
            db = db,
            notificationKey = notificationKey,
            packageName = packageName,
            title = title,
            text = text,
            bigText = bigText,
            capturedAt = capturedAt,
        )
        val deletedOriginalText = preRecoveredDeletedText?.takeIf { it.isNotBlank() } ?: detectedOriginalText
        val recoveredImagePath = preRecoveredImagePath?.takeIf { it.isNotBlank() } ?: detectedImagePath

        val resolvedImagePath = imagePathProvider?.invoke()?.takeIf { it.isNotBlank() }
            ?: recoveredImagePath?.takeIf { it.isNotBlank() }

        val values = ContentValues().apply {
            put(COL_NOTIFICATION_KEY, notificationKey)
            put(COL_PACKAGE_NAME, packageName)
            put(COL_APP_NAME, appName)
            put(COL_TITLE, title)
            put(COL_TEXT, text)
            put(COL_BIG_TEXT, bigText)
            put(COL_SUB_TEXT, subText)
            put(COL_SUMMARY_TEXT, summaryText)
            put(COL_CONVERSATION_TITLE, conversationTitle)
            put(COL_CATEGORY, category)
            put(COL_CHANNEL_ID, channelId)
            put(COL_POSTED_AT, postedAt)
            put(COL_CAPTURED_AT, capturedAt)
            putNull(COL_REMOVED_AT)
            put(COL_IS_ONGOING, if (isOngoing) 1 else 0)
            put(COL_IS_GROUP_SUMMARY, if (isGroupSummary) 1 else 0)
            put(COL_IS_STARRED, 0)
            put(COL_CONTENT_HASH, contentHash)
            put(COL_IS_DELETED_NOTICE, if (isDeletedNotice) 1 else 0)
            if (deletedOriginalText != null) {
                put(COL_DELETED_ORIGINAL_TEXT, deletedOriginalText)
            } else {
                putNull(COL_DELETED_ORIGINAL_TEXT)
            }
            if (resolvedImagePath != null) {
                put(COL_IMAGE_PATH, resolvedImagePath)
            } else {
                putNull(COL_IMAGE_PATH)
            }
            if (!actionUri.isNullOrBlank()) {
                put(COL_ACTION_URI, actionUri)
            } else {
                putNull(COL_ACTION_URI)
            }
        }

        val rowId = db.insert(TABLE_NOTIFICATIONS, null, values)
        if (rowId <= 0L) return null

        return mapOf(
            "id" to rowId,
            "notificationKey" to notificationKey,
            "packageName" to packageName,
            "appName" to appName,
            "title" to title,
            "text" to text,
            "bigText" to bigText,
            "subText" to subText,
            "summaryText" to summaryText,
            "conversationTitle" to conversationTitle,
            "category" to category,
            "channelId" to channelId,
            "postedAt" to postedAt,
            "capturedAt" to capturedAt,
            "removedAt" to null,
            "isOngoing" to isOngoing,
            "isGroupSummary" to isGroupSummary,
            "isStarred" to false,
            "isDeletedNotice" to isDeletedNotice,
            "deletedOriginalText" to deletedOriginalText,
            "imagePath" to resolvedImagePath,
            "actionUri" to actionUri?.takeIf { it.isNotBlank() },
        )
    }

    private fun detectDeletedMessage(
        db: SQLiteDatabase,
        notificationKey: String?,
        packageName: String,
        title: String?,
        text: String?,
        bigText: String?,
        capturedAt: Long,
    ): Triple<Boolean, String?, String?> {
        val newBody = bigText?.trim()?.takeIf { it.isNotEmpty() }
            ?: text?.trim()?.takeIf { it.isNotEmpty() }
            ?: return Triple(false, null, null)

        val explicitDelete = isExplicitDeletedPhrase(newBody) ||
            (title != null && isExplicitDeletedPhrase(title))
        val newLines = newBody.lines().map { it.trim() }.filter { it.isNotEmpty() }

        if (explicitDelete) {
            val cutoff = capturedAt - (24L * 60L * 60L * 1000L)
            val queries = mutableListOf<Pair<String, Array<String>>>()
            if (!notificationKey.isNullOrEmpty()) {
                queries.add(
                    """
                        SELECT $COL_TEXT, $COL_BIG_TEXT, $COL_IMAGE_PATH FROM $TABLE_NOTIFICATIONS
                        WHERE $COL_PACKAGE_NAME = ?
                          AND $COL_NOTIFICATION_KEY = ?
                          AND $COL_IS_DELETED_NOTICE = 0
                          AND $COL_CAPTURED_AT >= ?
                        ORDER BY $COL_CAPTURED_AT DESC, $COL_ID DESC
                        LIMIT 10
                    """.trimIndent() to arrayOf(packageName, notificationKey, cutoff.toString())
                )
            }
            val cleanTitle = title?.trim()?.takeIf { it.isNotEmpty() && !it.equals("WhatsApp", ignoreCase = true) }
            if (cleanTitle != null) {
                queries.add(
                    """
                        SELECT $COL_TEXT, $COL_BIG_TEXT, $COL_IMAGE_PATH FROM $TABLE_NOTIFICATIONS
                        WHERE $COL_PACKAGE_NAME = ?
                          AND $COL_TITLE = ?
                          AND $COL_IS_DELETED_NOTICE = 0
                          AND $COL_CAPTURED_AT >= ?
                        ORDER BY $COL_CAPTURED_AT DESC, $COL_ID DESC
                        LIMIT 5
                    """.trimIndent() to arrayOf(packageName, cleanTitle, cutoff.toString())
                )
            }
            if (queries.isEmpty()) {
                return Triple(true, null, null)
            }

            for ((querySql, queryArgs) in queries) {
                db.rawQuery(querySql, queryArgs).use { cursor ->
                    while (cursor.moveToNext()) {
                        val prevText = cursor.getStringOrNull(0)
                        val prevBig = cursor.getStringOrNull(1)
                        val prevImg = cursor.getStringOrNull(2)
                        val prevBody = prevBig?.trim()?.takeIf { it.isNotEmpty() }
                            ?: prevText?.trim()?.takeIf { it.isNotEmpty() }
                            ?: continue
                        if (isExplicitDeletedPhrase(prevBody)) continue

                        val prevLines = prevBody.lines().map { it.trim() }.filter { it.isNotEmpty() }
                        val diffLines = prevLines.filter { line ->
                            !newLines.contains(line) && !isExplicitDeletedPhrase(line)
                        }
                        val recovered = if (diffLines.isNotEmpty()) {
                            diffLines.joinToString("\n")
                        } else {
                            prevBody
                        }
                        return Triple(true, recovered, prevImg)
                    }
                }
            }
            return Triple(true, null, null)
        }

        // Silent unsent detection (for apps like Telegram that quietly drop an unread line;
        // skipped for WhatsApp because WhatsApp trims rolling notification buffers cleanly and
        // posts explicit "This message was deleted" alerts for deletions).
        if (packageName != "com.whatsapp" &&
            packageName != "com.whatsapp.w4b" &&
            !notificationKey.isNullOrEmpty() &&
            newLines.isNotEmpty()
        ) {
            val cutoff = capturedAt - (12L * 60L * 60L * 1000L)
            db.rawQuery(
                """
                SELECT $COL_TEXT, $COL_BIG_TEXT, $COL_IMAGE_PATH FROM $TABLE_NOTIFICATIONS
                WHERE $COL_NOTIFICATION_KEY = ?
                  AND $COL_REMOVED_AT IS NULL
                  AND $COL_IS_DELETED_NOTICE = 0
                  AND $COL_CAPTURED_AT >= ?
                ORDER BY $COL_CAPTURED_AT DESC, $COL_ID DESC
                LIMIT 1
                """.trimIndent(),
                arrayOf(notificationKey, cutoff.toString())
            ).use { cursor ->
                if (cursor.moveToFirst()) {
                    val prevImg = cursor.getStringOrNull(2)
                    val prevBody = cursor.getStringOrNull(1)?.trim()?.takeIf { it.isNotEmpty() }
                        ?: cursor.getStringOrNull(0)?.trim()?.takeIf { it.isNotEmpty() }
                    if (prevBody != null) {
                        val prevLines = prevBody.lines().map { it.trim() }.filter { it.isNotEmpty() }
                        if (prevLines.size > newLines.size && newLines.all { prevLines.contains(it) }) {
                            val removed = prevLines.filterNot { newLines.contains(it) }
                            if (removed.isNotEmpty()) {
                                return Triple(true, removed.joinToString("\n"), prevImg)
                            }
                        }
                    }
                }
            }
        }

        return Triple(false, null, null)
    }

    private fun isExplicitDeletedPhrase(value: String): Boolean {
        val lower = value.lowercase()
        return lower.contains("this message was deleted") ||
            lower.contains("you deleted this message") ||
            lower.contains("this message has been deleted") ||
            lower.contains("message was deleted") ||
            lower.contains("message has been deleted") ||
            lower.contains("deleted this message") ||
            lower.contains("unsent a message") ||
            lower.contains("deleted a message")
    }

    @Synchronized
    fun upsertCallLogEntry(
        callLogKey: String,
        legacyKey: String,
        packageName: String,
        appName: String,
        title: String,
        text: String,
        subText: String?,
        channelId: String,
        postedAt: Long,
        removedAt: Long?,
        contentHash: String,
    ): Pair<Map<String, Any?>?, Boolean> {
        val db = writableDatabase

        val isDeleted = db.rawQuery(
            "SELECT 1 FROM $TABLE_DELETED_CALL_KEYS WHERE $COL_NOTIFICATION_KEY IN (?, ?) LIMIT 1",
            arrayOf(callLogKey, legacyKey)
        ).use { it.moveToFirst() }
        if (isDeleted) return null to false

        var existingId: Long? = null
        var existingHash: String? = null
        var existingStarred = false
        var matchedKey = callLogKey
        db.rawQuery(
            """
            SELECT $COL_ID, $COL_CONTENT_HASH, $COL_IS_STARRED, $COL_NOTIFICATION_KEY
            FROM $TABLE_NOTIFICATIONS
            WHERE $COL_NOTIFICATION_KEY = ? OR ($COL_NOTIFICATION_KEY = ? AND $COL_POSTED_AT = ?)
            LIMIT 1
            """.trimIndent(),
            arrayOf(callLogKey, legacyKey, postedAt.toString())
        ).use { cursor ->
            if (cursor.moveToFirst()) {
                existingId = cursor.getLong(0)
                existingHash = cursor.getString(1)
                existingStarred = cursor.getInt(2) == 1
                matchedKey = cursor.getString(3)
            }
        }

        if (existingId == null) {
            val minPosted = postedAt - 120_000L
            val maxPosted = postedAt + 120_000L
            db.rawQuery(
                """
                SELECT $COL_ID, $COL_CONTENT_HASH, $COL_IS_STARRED, $COL_NOTIFICATION_KEY, $COL_TITLE, $COL_SUB_TEXT, $COL_POSTED_AT
                FROM $TABLE_NOTIFICATIONS
                WHERE $COL_PACKAGE_NAME = ?
                  AND ($COL_NOTIFICATION_KEY IS NULL OR $COL_NOTIFICATION_KEY NOT LIKE 'call_log_%')
                  AND ($COL_CATEGORY = 'call' OR $COL_CHANNEL_ID LIKE '%call%')
                  AND $COL_POSTED_AT BETWEEN ? AND ?
                ORDER BY ABS($COL_POSTED_AT - ?) ASC, $COL_ID DESC
                LIMIT 10
                """.trimIndent(),
                arrayOf(packageName, minPosted.toString(), maxPosted.toString(), postedAt.toString())
            ).use { cursor ->
                while (cursor.moveToNext()) {
                    val candTitle = cursor.getStringOrNull(4)
                    val candSub = cursor.getStringOrNull(5)
                    val candPosted = cursor.getLong(6)
                    if (callersMatch(title, subText, candTitle, candSub, kotlin.math.abs(candPosted - postedAt))) {
                        existingId = cursor.getLong(0)
                        existingHash = cursor.getString(1)
                        existingStarred = cursor.getInt(2) == 1
                        matchedKey = cursor.getStringOrNull(3) ?: callLogKey
                        break
                    }
                }
            }
        }

        if (existingId != null) {
            if (existingHash == contentHash && matchedKey == callLogKey) {
                return null to false
            }
            val updateValues = ContentValues().apply {
                put(COL_NOTIFICATION_KEY, callLogKey)
                put(COL_PACKAGE_NAME, packageName)
                put(COL_APP_NAME, appName)
                put(COL_TITLE, title)
                put(COL_TEXT, text)
                putNull(COL_BIG_TEXT)
                if (subText != null) put(COL_SUB_TEXT, subText) else putNull(COL_SUB_TEXT)
                put(COL_CATEGORY, "call")
                put(COL_CHANNEL_ID, channelId)
                put(COL_POSTED_AT, postedAt)
                put(COL_CAPTURED_AT, postedAt)
                put(COL_IS_ONGOING, 0)
                if (removedAt != null) put(COL_REMOVED_AT, removedAt) else putNull(COL_REMOVED_AT)
                put(COL_CONTENT_HASH, contentHash)
            }
            db.update(
                TABLE_NOTIFICATIONS,
                updateValues,
                "$COL_ID = ?",
                arrayOf(existingId.toString())
            )
            if (existingHash == contentHash) {
                return null to false
            }
            return mapOf(
                "id" to existingId,
                "notificationKey" to callLogKey,
                "packageName" to packageName,
                "appName" to appName,
                "title" to title,
                "text" to text,
                "bigText" to null,
                "subText" to subText,
                "summaryText" to null,
                "conversationTitle" to null,
                "category" to "call",
                "channelId" to channelId,
                "postedAt" to postedAt,
                "capturedAt" to postedAt,
                "removedAt" to removedAt,
                "isOngoing" to false,
                "isGroupSummary" to false,
                "isStarred" to existingStarred,
                "isDeletedNotice" to false,
                "deletedOriginalText" to null,
            ) to true
        }

        val values = ContentValues().apply {
            put(COL_NOTIFICATION_KEY, callLogKey)
            put(COL_PACKAGE_NAME, packageName)
            put(COL_APP_NAME, appName)
            put(COL_TITLE, title)
            put(COL_TEXT, text)
            putNull(COL_BIG_TEXT)
            if (subText != null) put(COL_SUB_TEXT, subText) else putNull(COL_SUB_TEXT)
            putNull(COL_SUMMARY_TEXT)
            putNull(COL_CONVERSATION_TITLE)
            put(COL_CATEGORY, "call")
            put(COL_CHANNEL_ID, channelId)
            put(COL_POSTED_AT, postedAt)
            put(COL_CAPTURED_AT, postedAt)
            if (removedAt != null) put(COL_REMOVED_AT, removedAt) else putNull(COL_REMOVED_AT)
            put(COL_IS_ONGOING, 0)
            put(COL_IS_GROUP_SUMMARY, 0)
            put(COL_IS_STARRED, 0)
            put(COL_CONTENT_HASH, contentHash)
            put(COL_IS_DELETED_NOTICE, 0)
            putNull(COL_DELETED_ORIGINAL_TEXT)
        }

        val rowId = db.insert(TABLE_NOTIFICATIONS, null, values)
        if (rowId <= 0L) return null to false

        return mapOf(
            "id" to rowId,
            "notificationKey" to callLogKey,
            "packageName" to packageName,
            "appName" to appName,
            "title" to title,
            "text" to text,
            "bigText" to null,
            "subText" to subText,
            "summaryText" to null,
            "conversationTitle" to null,
            "category" to "call",
            "channelId" to channelId,
            "postedAt" to postedAt,
            "capturedAt" to postedAt,
            "removedAt" to removedAt,
            "isOngoing" to false,
            "isGroupSummary" to false,
            "isStarred" to false,
            "isDeletedNotice" to false,
            "deletedOriginalText" to null,
        ) to false
    }

    @Synchronized
    fun markNotificationRemoved(notificationKey: String, removedAt: Long) {
        val db = writableDatabase
        db.execSQL(
            """
            UPDATE $TABLE_NOTIFICATIONS
            SET $COL_REMOVED_AT = ?
            WHERE $COL_NOTIFICATION_KEY = ? AND $COL_REMOVED_AT IS NULL
            """.trimIndent(),
            arrayOf<Any>(removedAt, notificationKey)
        )
        db.delete(TABLE_THREAD_SNAPSHOTS, "$COL_NOTIFICATION_KEY = ?", arrayOf(notificationKey))
    }

    @Synchronized
    fun upsertOngoingCallNotification(
        notificationKey: String,
        packageName: String,
        appName: String,
        title: String?,
        text: String?,
        bigText: String?,
        subText: String?,
        summaryText: String?,
        conversationTitle: String?,
        channelId: String?,
        postedAt: Long,
        capturedAt: Long,
        contentHash: String,
        isChronometerActive: Boolean = false,
    ): Pair<Map<String, Any?>?, Boolean> {
        val db = writableDatabase
        db.rawQuery(
            """
            SELECT $COL_ID, $COL_TITLE, $COL_TEXT, $COL_BIG_TEXT, $COL_SUB_TEXT,
                   $COL_SUMMARY_TEXT, $COL_CONVERSATION_TITLE, $COL_CHANNEL_ID,
                   $COL_POSTED_AT, $COL_CAPTURED_AT, $COL_IS_STARRED, $COL_CONTENT_HASH
            FROM $TABLE_NOTIFICATIONS
            WHERE $COL_NOTIFICATION_KEY = ?
              AND $COL_IS_ONGOING = 1
              AND $COL_REMOVED_AT IS NULL
            ORDER BY $COL_CAPTURED_AT DESC, $COL_ID DESC
            LIMIT 1
            """.trimIndent(),
            arrayOf(notificationKey)
        ).use { cursor ->
            if (cursor.moveToFirst()) {
                val id = cursor.getLong(0)
                val oldTitle = cursor.getStringOrNull(1)
                val oldText = cursor.getStringOrNull(2)
                val oldBig = cursor.getStringOrNull(3)
                val oldSub = cursor.getStringOrNull(4)
                val oldSummary = cursor.getStringOrNull(5)
                val oldConv = cursor.getStringOrNull(6)
                val oldChannel = cursor.getStringOrNull(7)
                val oldPosted = cursor.getLong(8)
                val oldCaptured = cursor.getLong(9)
                val oldStarred = cursor.getInt(10) == 1
                val oldHash = cursor.getStringOrNull(11)

                val wasRinging = isRingingCallText(oldTitle, oldText, oldBig, oldSub)
                val nowRinging = isRingingCallText(title, text, bigText, subText)
                val upgradedFromRinging = wasRinging && (!nowRinging || isChronometerActive)

                if (!upgradedFromRinging) {
                    val oldSig = normalizeCallSignature(oldTitle, oldText, oldBig)
                    val newSig = normalizeCallSignature(title, text, bigText)
                    if (oldHash == contentHash || (oldSig.isNotEmpty() && oldSig == newSig)) {
                        return null to true
                    }
                }

                val nextPostedAt = if (upgradedFromRinging) postedAt else oldPosted
                val nextCapturedAt = if (upgradedFromRinging) capturedAt else oldCaptured
                val nextTitle = title ?: oldTitle
                val nextText = text ?: oldText
                val nextBig = bigText ?: oldBig
                val nextSub = subText ?: oldSub
                val nextSummary = summaryText ?: oldSummary
                val nextConv = conversationTitle ?: oldConv
                val nextChannel = channelId ?: oldChannel

                val values = ContentValues().apply {
                    put(COL_APP_NAME, appName)
                    put(COL_TITLE, nextTitle)
                    put(COL_TEXT, nextText)
                    put(COL_BIG_TEXT, nextBig)
                    put(COL_SUB_TEXT, nextSub)
                    put(COL_SUMMARY_TEXT, nextSummary)
                    put(COL_CONVERSATION_TITLE, nextConv)
                    put(COL_CATEGORY, "call")
                    put(COL_CHANNEL_ID, nextChannel)
                    put(COL_POSTED_AT, nextPostedAt)
                    put(COL_CAPTURED_AT, nextCapturedAt)
                    put(COL_CONTENT_HASH, contentHash)
                }
                db.update(TABLE_NOTIFICATIONS, values, "$COL_ID = ?", arrayOf(id.toString()))
                return mapOf(
                    "id" to id,
                    "notificationKey" to notificationKey,
                    "packageName" to packageName,
                    "appName" to appName,
                    "title" to nextTitle,
                    "text" to nextText,
                    "bigText" to nextBig,
                    "subText" to nextSub,
                    "summaryText" to nextSummary,
                    "conversationTitle" to nextConv,
                    "category" to "call",
                    "channelId" to nextChannel,
                    "postedAt" to nextPostedAt,
                    "capturedAt" to nextCapturedAt,
                    "removedAt" to null,
                    "isOngoing" to true,
                    "isGroupSummary" to false,
                    "isStarred" to oldStarred,
                    "isDeletedNotice" to false,
                    "deletedOriginalText" to null,
                ) to true
            }
        }
        return null to false
    }

    @Synchronized
    fun closeActiveCallNotification(
        notificationKey: String?,
        packageName: String,
        title: String?,
        endedAtMs: Long,
    ): Map<String, Any?>? {
        val db = writableDatabase
        val cutoff = endedAtMs - (6L * 60L * 60L * 1000L)
        var targetId: Long? = null
        var rowMap: Map<String, Any?>? = null

        val sql = if (!notificationKey.isNullOrEmpty()) {
            """
            SELECT $COL_ID, $COL_NOTIFICATION_KEY, $COL_PACKAGE_NAME, $COL_APP_NAME,
                   $COL_TITLE, $COL_TEXT, $COL_BIG_TEXT, $COL_SUB_TEXT, $COL_SUMMARY_TEXT,
                   $COL_CONVERSATION_TITLE, $COL_CATEGORY, $COL_CHANNEL_ID,
                   $COL_POSTED_AT, $COL_CAPTURED_AT, $COL_REMOVED_AT,
                   $COL_IS_ONGOING, $COL_IS_GROUP_SUMMARY, $COL_IS_STARRED,
                   $COL_IS_DELETED_NOTICE, $COL_DELETED_ORIGINAL_TEXT, $COL_IMAGE_PATH, $COL_ACTION_URI
            FROM $TABLE_NOTIFICATIONS
            WHERE ($COL_NOTIFICATION_KEY = ? OR ($COL_PACKAGE_NAME = ? AND $COL_CATEGORY = 'call'))
              AND $COL_IS_ONGOING = 1
              AND $COL_REMOVED_AT IS NULL
              AND $COL_CAPTURED_AT >= ?
            ORDER BY CASE WHEN $COL_NOTIFICATION_KEY = ? THEN 0 ELSE 1 END,
                     $COL_CAPTURED_AT DESC, $COL_ID DESC
            LIMIT 5
            """.trimIndent()
        } else {
            """
            SELECT $COL_ID, $COL_NOTIFICATION_KEY, $COL_PACKAGE_NAME, $COL_APP_NAME,
                   $COL_TITLE, $COL_TEXT, $COL_BIG_TEXT, $COL_SUB_TEXT, $COL_SUMMARY_TEXT,
                   $COL_CONVERSATION_TITLE, $COL_CATEGORY, $COL_CHANNEL_ID,
                   $COL_POSTED_AT, $COL_CAPTURED_AT, $COL_REMOVED_AT,
                   $COL_IS_ONGOING, $COL_IS_GROUP_SUMMARY, $COL_IS_STARRED,
                   $COL_IS_DELETED_NOTICE, $COL_DELETED_ORIGINAL_TEXT, $COL_IMAGE_PATH, $COL_ACTION_URI
            FROM $TABLE_NOTIFICATIONS
            WHERE $COL_PACKAGE_NAME = ?
              AND $COL_CATEGORY = 'call'
              AND $COL_IS_ONGOING = 1
              AND $COL_REMOVED_AT IS NULL
              AND $COL_CAPTURED_AT >= ?
            ORDER BY $COL_CAPTURED_AT DESC, $COL_ID DESC
            LIMIT 5
            """.trimIndent()
        }

        val args = if (!notificationKey.isNullOrEmpty()) {
            arrayOf(notificationKey, packageName, cutoff.toString(), notificationKey)
        } else {
            arrayOf(packageName, cutoff.toString())
        }

        db.rawQuery(sql, args).use { cursor ->
            while (cursor.moveToNext()) {
                val candKey = cursor.getStringOrNull(1)
                val candTitle = cursor.getStringOrNull(4)
                val sameKey = !notificationKey.isNullOrEmpty() && candKey == notificationKey
                val titleTrim = title?.trim().orEmpty()
                val candTrim = candTitle?.trim().orEmpty()
                val sameCaller = (titleTrim.isNotEmpty() && candTrim.equals(titleTrim, ignoreCase = true)) ||
                    ((titleTrim.isEmpty() || isGenericCallLabel(titleTrim.lowercase())) &&
                        (candTrim.isEmpty() || isGenericCallLabel(candTrim.lowercase())))
                if (sameKey || sameCaller) {
                    targetId = cursor.getLong(0)
                    rowMap = cursorToMap(cursor).toMutableMap().apply {
                        put("removedAt", endedAtMs)
                    }
                    break
                }
            }
        }

        val id = targetId ?: return null
        db.execSQL(
            "UPDATE $TABLE_NOTIFICATIONS SET $COL_REMOVED_AT = ? WHERE $COL_ID = ?",
            arrayOf<Any>(endedAtMs, id)
        )
        return rowMap
    }

    @Synchronized
    fun reconcileStaleOngoingCalls(
        activeKeys: Set<String>,
        nowMs: Long,
    ): List<Map<String, Any?>> {
        val db = writableDatabase
        val closedRows = mutableListOf<Map<String, Any?>>()
        val toClose = mutableListOf<Pair<Long, Long>>()
        db.rawQuery(
            """
            SELECT $COL_ID, $COL_NOTIFICATION_KEY, $COL_PACKAGE_NAME, $COL_APP_NAME,
                   $COL_TITLE, $COL_TEXT, $COL_BIG_TEXT, $COL_SUB_TEXT, $COL_SUMMARY_TEXT,
                   $COL_CONVERSATION_TITLE, $COL_CATEGORY, $COL_CHANNEL_ID,
                   $COL_POSTED_AT, $COL_CAPTURED_AT, $COL_REMOVED_AT,
                   $COL_IS_ONGOING, $COL_IS_GROUP_SUMMARY, $COL_IS_STARRED,
                   $COL_IS_DELETED_NOTICE, $COL_DELETED_ORIGINAL_TEXT, $COL_IMAGE_PATH, $COL_ACTION_URI
            FROM $TABLE_NOTIFICATIONS
            WHERE $COL_IS_ONGOING = 1
              AND $COL_REMOVED_AT IS NULL
              AND ($COL_NOTIFICATION_KEY IS NULL OR $COL_NOTIFICATION_KEY NOT LIKE 'call_log_%')
            ORDER BY $COL_CAPTURED_AT DESC
            LIMIT 100
            """.trimIndent(),
            null
        ).use { cursor ->
            while (cursor.moveToNext()) {
                val id = cursor.getLong(0)
                val key = cursor.getStringOrNull(1)
                if (key != null && activeKeys.contains(key)) continue
                val capturedAt = cursor.getLong(13)
                val endAt = if (nowMs >= capturedAt && (nowMs - capturedAt) <= 15L * 60_000L) {
                    nowMs
                } else {
                    capturedAt
                }
                toClose.add(id to endAt)
                closedRows.add(
                    cursorToMap(cursor).toMutableMap().apply {
                        put("removedAt", endAt)
                    }
                )
            }
        }
        if (toClose.isEmpty()) return emptyList()
        db.beginTransaction()
        try {
            for ((id, endAt) in toClose) {
                db.execSQL(
                    "UPDATE $TABLE_NOTIFICATIONS SET $COL_REMOVED_AT = ? WHERE $COL_ID = ?",
                    arrayOf<Any>(endAt, id)
                )
            }
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
        return closedRows
    }

    private fun isRingingCallText(
        title: String?,
        text: String?,
        bigText: String?,
        subText: String?,
    ): Boolean {
        val combined = listOfNotNull(title, text, bigText, subText)
            .joinToString(" ")
            .lowercase()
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

    private fun normalizeCallSignature(
        title: String?,
        text: String?,
        bigText: String?,
    ): String {
        val raw = listOfNotNull(title, text, bigText).joinToString("|").trim().lowercase()
        if (raw.isEmpty()) return ""
        return raw.replace(Regex("\\b\\d{1,2}:\\d{2}(:\\d{2})?\\b"), "").replace(Regex("\\s+"), " ").trim()
    }

    private data class SearchToken(
        val value: String,
        val negated: Boolean,
        val scope: String?,
    )

    private fun escapeLike(value: String): String {
        return value
            .replace("\\", "\\\\")
            .replace("%", "\\%")
            .replace("_", "\\_")
    }

    private fun parseSearchTokens(rawQuery: String): List<SearchToken> {
        val tokens = mutableListOf<SearchToken>()
        val input = rawQuery.trim()
        var i = 0
        while (i < input.length) {
            while (i < input.length && input[i].isWhitespace()) i++
            if (i >= input.length) break

            var negated = false
            if (input[i] == '-' && i + 1 < input.length && !input[i + 1].isWhitespace()) {
                negated = true
                i++
            }

            var scope: String? = null
            // Check for field prefix like app:, from:, title:, body:, msg:, pkg:, deleted:
            val rest = input.substring(i)
            val prefixMatch = Regex("^(app|pkg|from|title|body|msg|deleted):").find(rest.lowercase())
            if (prefixMatch != null) {
                val rawScope = prefixMatch.groupValues[1]
                scope = when (rawScope) {
                    "app", "pkg" -> "app"
                    "from", "title" -> "title"
                    "body", "msg" -> "body"
                    "deleted" -> "deleted"
                    else -> null
                }
                i += prefixMatch.value.length
            }

            if (i >= input.length) break
            val termBuilder = StringBuilder()
            if (input[i] == '"') {
                i++
                while (i < input.length && input[i] != '"') {
                    termBuilder.append(input[i])
                    i++
                }
                if (i < input.length && input[i] == '"') i++
            } else {
                while (i < input.length && !input[i].isWhitespace()) {
                    termBuilder.append(input[i])
                    i++
                }
            }
            val term = termBuilder.toString().trim()
            if (term.isNotEmpty()) {
                tokens.add(SearchToken(value = term, negated = negated, scope = scope))
            }
        }
        return tokens
    }

    private fun columnsForScope(scope: String?): List<String> {
        return when (scope) {
            "title" -> listOf(COL_TITLE, COL_CONVERSATION_TITLE, COL_SUB_TEXT)
            "body" -> listOf(COL_TEXT, COL_BIG_TEXT, COL_SUMMARY_TEXT, COL_DELETED_ORIGINAL_TEXT)
            "app" -> listOf(COL_APP_NAME, COL_PACKAGE_NAME)
            "deleted" -> listOf(COL_DELETED_ORIGINAL_TEXT, COL_TEXT, COL_BIG_TEXT)
            else -> listOf(
                COL_TITLE,
                COL_TEXT,
                COL_BIG_TEXT,
                COL_CONVERSATION_TITLE,
                COL_SUB_TEXT,
                COL_SUMMARY_TEXT,
                COL_APP_NAME,
                COL_PACKAGE_NAME,
                COL_DELETED_ORIGINAL_TEXT,
            )
        }
    }

    private fun buildNotificationsWhere(
        search: String?,
        searchField: String?,
        packageName: String?,
        packageNames: List<String>?,
        filterMode: String?,
        starredOnly: Boolean,
        excludedPackages: Set<String>,
        includeMuted: Boolean,
        fromMs: Long?,
        toMs: Long?,
    ): Pair<String, MutableList<String>> {
        val whereClauses = mutableListOf<String>()
        val args = mutableListOf<String>()

        if (!includeMuted && excludedPackages.isNotEmpty()) {
            val placeholders = excludedPackages.joinToString(",") { "?" }
            whereClauses.add("$COL_PACKAGE_NAME NOT IN ($placeholders)")
            args.addAll(excludedPackages)
        }
        if (!search.isNullOrBlank()) {
            val defaultScope = searchField?.takeIf { it != "all" }
            val tokens = parseSearchTokens(search)
            for (token in tokens) {
                val cols = columnsForScope(token.scope ?: defaultScope)
                val like = "%${escapeLike(token.value)}%"
                val orExpr = cols.joinToString(" OR ") {
                    "COALESCE($it, '') LIKE ? ESCAPE '\\'"
                }
                if (token.negated) {
                    whereClauses.add("NOT ($orExpr)")
                } else {
                    whereClauses.add("($orExpr)")
                }
                repeat(cols.size) { args.add(like) }
            }
        }
        val targetPackages = linkedSetOf<String>()
        if (!packageName.isNullOrBlank()) {
            targetPackages.add(packageName)
        }
        if (packageNames != null) {
            packageNames.filter { it.isNotBlank() }.forEach { targetPackages.add(it) }
        }
        if (targetPackages.size == 1) {
            whereClauses.add("$COL_PACKAGE_NAME = ?")
            args.add(targetPackages.first())
        } else if (targetPackages.size > 1) {
            val placeholders = targetPackages.joinToString(",") { "?" }
            whereClauses.add("$COL_PACKAGE_NAME IN ($placeholders)")
            args.addAll(targetPackages)
        }
        when (filterMode) {
            "no_ongoing" -> {
                whereClauses.add("($COL_IS_ONGOING = 0 OR ${callMatchSql()})")
            }
            "system_ui" -> {
                whereClauses.add("$COL_PACKAGE_NAME IN ('com.android.systemui', 'android')")
            }
            "calls" -> {
                whereClauses.add(callMatchSql())
            }
            "deleted" -> {
                whereClauses.add("$COL_IS_DELETED_NOTICE = 1")
            }
        }
        if (starredOnly) {
            whereClauses.add("$COL_IS_STARRED = 1")
        }
        if (fromMs != null) {
            whereClauses.add("$COL_CAPTURED_AT >= ?")
            args.add(fromMs.toString())
        }
        if (toMs != null) {
            whereClauses.add("$COL_CAPTURED_AT <= ?")
            args.add(toMs.toString())
        }

        val whereSql = if (whereClauses.isEmpty()) "" else "WHERE ${whereClauses.joinToString(" AND ")}"
        return whereSql to args
    }

    fun countNotifications(
        search: String? = null,
        searchField: String? = null,
        packageName: String? = null,
        packageNames: List<String>? = null,
        filterMode: String? = null,
        starredOnly: Boolean = false,
        excludedPackages: Set<String> = emptySet(),
        includeMuted: Boolean = false,
        fromMs: Long? = null,
        toMs: Long? = null,
    ): Long {
        val (whereSql, args) = buildNotificationsWhere(
            search = search,
            searchField = searchField,
            packageName = packageName,
            packageNames = packageNames,
            filterMode = filterMode,
            starredOnly = starredOnly,
            excludedPackages = excludedPackages,
            includeMuted = includeMuted,
            fromMs = fromMs,
            toMs = toMs,
        )
        val sql = "SELECT COUNT(*) FROM $TABLE_NOTIFICATIONS $whereSql"
        readableDatabase.rawQuery(sql, args.toTypedArray()).use { cursor ->
            return if (cursor.moveToFirst()) cursor.getLong(0) else 0L
        }
    }

    fun queryNotifications(
        limit: Int,
        offset: Int,
        search: String?,
        searchField: String? = null,
        packageName: String?,
        packageNames: List<String>? = null,
        filterMode: String?,
        starredOnly: Boolean,
        excludedPackages: Set<String>,
        includeMuted: Boolean,
        fromMs: Long?,
        toMs: Long?,
        sortOrder: String? = null,
    ): List<Map<String, Any?>> {
        val (whereSql, args) = buildNotificationsWhere(
            search = search,
            searchField = searchField,
            packageName = packageName,
            packageNames = packageNames,
            filterMode = filterMode,
            starredOnly = starredOnly,
            excludedPackages = excludedPackages,
            includeMuted = includeMuted,
            fromMs = fromMs,
            toMs = toMs,
        )
        val orderSql = if (sortOrder == "oldest") {
            "ORDER BY $COL_CAPTURED_AT ASC, $COL_ID ASC"
        } else {
            "ORDER BY $COL_CAPTURED_AT DESC, $COL_ID DESC"
        }
        val sql = """
            SELECT $COL_ID, $COL_NOTIFICATION_KEY, $COL_PACKAGE_NAME, $COL_APP_NAME,
                   $COL_TITLE, $COL_TEXT, $COL_BIG_TEXT, $COL_SUB_TEXT, $COL_SUMMARY_TEXT,
                   $COL_CONVERSATION_TITLE, $COL_CATEGORY, $COL_CHANNEL_ID,
                   $COL_POSTED_AT, $COL_CAPTURED_AT, $COL_REMOVED_AT,
                   $COL_IS_ONGOING, $COL_IS_GROUP_SUMMARY, $COL_IS_STARRED,
                   $COL_IS_DELETED_NOTICE, $COL_DELETED_ORIGINAL_TEXT, $COL_IMAGE_PATH, $COL_ACTION_URI
            FROM $TABLE_NOTIFICATIONS
            $whereSql
            $orderSql
            LIMIT ? OFFSET ?
        """.trimIndent()
        args.add(limit.coerceIn(1, 500).toString())
        args.add(offset.coerceAtLeast(0).toString())

        val results = mutableListOf<Map<String, Any?>>()
        readableDatabase.rawQuery(sql, args.toTypedArray()).use { cursor ->
            while (cursor.moveToNext()) {
                results.add(cursorToMap(cursor))
            }
        }
        return results
    }

    fun queryPersonCallHistory(
        personName: String?,
        phoneNumber: String?,
        excludedPackages: Set<String>,
        limit: Int = 200,
    ): List<Map<String, Any?>> {
        val whereClauses = mutableListOf<String>()
        val args = mutableListOf<String>()

        whereClauses.add(callMatchSql())
        if (excludedPackages.isNotEmpty()) {
            val placeholders = excludedPackages.joinToString(",") { "?" }
            whereClauses.add("$COL_PACKAGE_NAME NOT IN ($placeholders)")
            args.addAll(excludedPackages)
        }

        val personFilters = mutableListOf<String>()
        val cleanName = personName?.trim()?.takeIf { it.isNotEmpty() }
        if (cleanName != null) {
            personFilters.add("LOWER(COALESCE($COL_TITLE, '')) = LOWER(?)")
            args.add(cleanName)
            personFilters.add("LOWER(COALESCE($COL_SUB_TEXT, '')) = LOWER(?)")
            args.add(cleanName)
        }
        val rawDigits = phoneNumber?.filter { it.isDigit() }
            ?: cleanName?.filter { it.isDigit() }
        if (!rawDigits.isNullOrEmpty() && rawDigits.length >= 7) {
            val suffix = if (rawDigits.length > 10) rawDigits.takeLast(10) else rawDigits
            val cleanTitleDigits = "REPLACE(REPLACE(REPLACE(REPLACE(COALESCE($COL_TITLE, ''), ' ', ''), '-', ''), '+', ''), '(', '')"
            val cleanSubDigits = "REPLACE(REPLACE(REPLACE(REPLACE(COALESCE($COL_SUB_TEXT, ''), ' ', ''), '-', ''), '+', ''), '(', '')"
            personFilters.add("$cleanTitleDigits LIKE ?")
            args.add("%$suffix")
            personFilters.add("$cleanSubDigits LIKE ?")
            args.add("%$suffix")
        }

        if (personFilters.isEmpty()) return emptyList()
        whereClauses.add("(${personFilters.joinToString(" OR ")})")

        val sql = """
            SELECT $COL_ID, $COL_NOTIFICATION_KEY, $COL_PACKAGE_NAME, $COL_APP_NAME,
                   $COL_TITLE, $COL_TEXT, $COL_BIG_TEXT, $COL_SUB_TEXT, $COL_SUMMARY_TEXT,
                   $COL_CONVERSATION_TITLE, $COL_CATEGORY, $COL_CHANNEL_ID,
                   $COL_POSTED_AT, $COL_CAPTURED_AT, $COL_REMOVED_AT,
                   $COL_IS_ONGOING, $COL_IS_GROUP_SUMMARY, $COL_IS_STARRED,
                   $COL_IS_DELETED_NOTICE, $COL_DELETED_ORIGINAL_TEXT, $COL_IMAGE_PATH, $COL_ACTION_URI
            FROM $TABLE_NOTIFICATIONS
            WHERE ${whereClauses.joinToString(" AND ")}
            ORDER BY $COL_CAPTURED_AT DESC, $COL_ID DESC
            LIMIT ?
        """.trimIndent()
        args.add(limit.coerceIn(1, 500).toString())

        val results = mutableListOf<Map<String, Any?>>()
        readableDatabase.rawQuery(sql, args.toTypedArray()).use { cursor ->
            while (cursor.moveToNext()) {
                results.add(cursorToMap(cursor))
            }
        }
        return results
    }

    private fun callMatchSql(): String {
        val combined = "LOWER(COALESCE($COL_TITLE, '') || ' ' || COALESCE($COL_TEXT, ''))"
        return "($COL_CATEGORY = 'call' OR LOWER($COL_PACKAGE_NAME) LIKE '%dialer%' OR LOWER($COL_PACKAGE_NAME) LIKE '%incallui%' OR LOWER($COL_PACKAGE_NAME) LIKE '%telecom%' OR LOWER($COL_PACKAGE_NAME) LIKE '%phone%' OR $combined LIKE '%missed call%' OR $combined LIKE '%missed voice call%' OR $combined LIKE '%missed video call%' OR $combined LIKE '%missed audio call%' OR $combined LIKE '%missed group call%' OR $combined LIKE '%missed a call%' OR $combined LIKE '%incoming call%' OR $combined LIKE '%incoming voice call%' OR $combined LIKE '%incoming video call%' OR $combined LIKE '%voice call%' OR $combined LIKE '%video call%' OR $combined LIKE '%call declined%' OR $combined LIKE '%declined call%')"
    }

    fun getAppSummaries(
        excludedPackages: Set<String> = emptySet(),
        onlyPackages: Set<String>? = null,
    ): List<Map<String, Any?>> {
        val clauses = mutableListOf<String>()
        val args = mutableListOf<String>()
        if (onlyPackages != null) {
            if (onlyPackages.isEmpty()) return emptyList()
            val placeholders = onlyPackages.joinToString(",") { "?" }
            clauses.add("$COL_PACKAGE_NAME IN ($placeholders)")
            args.addAll(onlyPackages)
        } else if (excludedPackages.isNotEmpty()) {
            val placeholders = excludedPackages.joinToString(",") { "?" }
            clauses.add("$COL_PACKAGE_NAME NOT IN ($placeholders)")
            args.addAll(excludedPackages)
        }
        val whereSql = if (clauses.isEmpty()) "" else "WHERE ${clauses.joinToString(" AND ")}"
        val sql = """
            SELECT $COL_PACKAGE_NAME,
                   MAX($COL_APP_NAME) AS app_name,
                   COUNT(*) AS total_count,
                   MAX($COL_CAPTURED_AT) AS latest_at,
                   SUM($COL_IS_STARRED) AS starred_count
            FROM $TABLE_NOTIFICATIONS
            $whereSql
            GROUP BY $COL_PACKAGE_NAME
            ORDER BY latest_at DESC
        """.trimIndent()
        val results = mutableListOf<Map<String, Any?>>()
        readableDatabase.rawQuery(sql, args.toTypedArray()).use { cursor ->
            while (cursor.moveToNext()) {
                results.add(
                    mapOf(
                        "packageName" to cursor.getString(0),
                        "appName" to cursor.getString(1),
                        "totalCount" to cursor.getLong(2),
                        "latestAt" to cursor.getLong(3),
                        "starredCount" to cursor.getLong(4),
                    )
                )
            }
        }
        return results
    }

    fun getNotificationCountsByPackage(
        fromMs: Long,
        toMs: Long,
        excludedPackages: Set<String> = emptySet(),
    ): Map<String, Int> {
        val clauses = mutableListOf(
            "$COL_CAPTURED_AT >= ?",
            "$COL_CAPTURED_AT <= ?"
        )
        val args = mutableListOf(fromMs.toString(), toMs.toString())
        if (excludedPackages.isNotEmpty()) {
            val placeholders = excludedPackages.joinToString(",") { "?" }
            clauses.add("$COL_PACKAGE_NAME NOT IN ($placeholders)")
            args.addAll(excludedPackages)
        }
        val sql = """
            SELECT $COL_PACKAGE_NAME, COUNT(*)
            FROM $TABLE_NOTIFICATIONS
            WHERE ${clauses.joinToString(" AND ")}
            GROUP BY $COL_PACKAGE_NAME
        """.trimIndent()
        val counts = HashMap<String, Int>()
        readableDatabase.rawQuery(sql, args.toTypedArray()).use { cursor ->
            while (cursor.moveToNext()) {
                val pkg = cursor.getString(0) ?: continue
                counts[pkg] = cursor.getInt(1)
            }
        }
        return counts
    }

    data class ScreenSessionRecord(
        val packageName: String,
        val appName: String,
        val startAt: Long,
        val endAt: Long,
        val durationMs: Long,
    )

    @Synchronized
    fun saveScreenTimeSnapshot(
        sessions: List<ScreenSessionRecord>,
        unlocks: List<Long>,
        minEndAtMs: Long = 0L,
        replaceFromStartAtMs: Long = 0L,
    ) {
        val sessionsToWrite = when {
            replaceFromStartAtMs > 0L -> sessions.filter {
                it.durationMs >= 1000L &&
                    it.endAt > it.startAt &&
                    (it.startAt >= replaceFromStartAtMs || it.endAt >= replaceFromStartAtMs)
            }
            minEndAtMs > 0L -> sessions.filter {
                it.durationMs >= 1000L && it.endAt > it.startAt && it.endAt >= minEndAtMs
            }
            else -> sessions.filter { it.durationMs >= 1000L && it.endAt > it.startAt }
        }
        val unlocksToWrite = if (minEndAtMs > 0L) {
            unlocks.filter { it >= minEndAtMs }
        } else {
            unlocks
        }
        if (replaceFromStartAtMs <= 0L && sessionsToWrite.isEmpty() && unlocksToWrite.isEmpty()) return
        val db = writableDatabase
        db.beginTransaction()
        try {
            if (replaceFromStartAtMs > 0L) {
                db.delete(
                    TABLE_SCREEN_SESSIONS,
                    "$COL_START_AT >= ?",
                    arrayOf(replaceFromStartAtMs.toString())
                )
            }
            for (s in sessionsToWrite) {
                val values = ContentValues().apply {
                    put(COL_PACKAGE_NAME, s.packageName)
                    put(COL_APP_NAME, s.appName)
                    put(COL_START_AT, s.startAt)
                    put(COL_END_AT, s.endAt)
                    put(COL_DURATION_MS, s.durationMs)
                }
                db.insertWithOnConflict(
                    TABLE_SCREEN_SESSIONS,
                    null,
                    values,
                    SQLiteDatabase.CONFLICT_REPLACE
                )
            }
            for (ts in unlocksToWrite) {
                val values = ContentValues().apply {
                    put(COL_UNLOCKED_AT, ts)
                }
                db.insertWithOnConflict(
                    TABLE_SCREEN_UNLOCKS,
                    null,
                    values,
                    SQLiteDatabase.CONFLICT_IGNORE
                )
            }
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
    }

    fun queryScreenSessions(
        fromMs: Long,
        toMs: Long,
        packageName: String? = null,
    ): List<ScreenSessionRecord> {
        val clauses = mutableListOf(
            "$COL_END_AT > ?",
            "$COL_START_AT < ?"
        )
        val args = mutableListOf(fromMs.toString(), toMs.toString())
        if (!packageName.isNullOrBlank()) {
            clauses.add("$COL_PACKAGE_NAME = ?")
            args.add(packageName)
        }
        val sql = """
            SELECT $COL_PACKAGE_NAME, $COL_APP_NAME, $COL_START_AT, $COL_END_AT
            FROM $TABLE_SCREEN_SESSIONS
            WHERE ${clauses.joinToString(" AND ")}
            ORDER BY $COL_START_AT DESC
        """.trimIndent()
        val list = ArrayList<ScreenSessionRecord>()
        readableDatabase.rawQuery(sql, args.toTypedArray()).use { cursor ->
            while (cursor.moveToNext()) {
                val rawStart = cursor.getLong(2)
                val rawEnd = cursor.getLong(3)
                val startAt = maxOf(rawStart, fromMs)
                val endAt = minOf(rawEnd, toMs)
                val dur = endAt - startAt
                if (dur >= 1000L) {
                    list.add(
                        ScreenSessionRecord(
                            packageName = cursor.getString(0),
                            appName = cursor.getString(1),
                            startAt = startAt,
                            endAt = endAt,
                            durationMs = dur,
                        )
                    )
                }
            }
        }
        return list
    }

    fun queryScreenUnlocks(fromMs: Long, toMs: Long): List<Long> {
        val list = ArrayList<Long>()
        readableDatabase.rawQuery(
            """
            SELECT $COL_UNLOCKED_AT FROM $TABLE_SCREEN_UNLOCKS
            WHERE $COL_UNLOCKED_AT >= ? AND $COL_UNLOCKED_AT <= ?
            ORDER BY $COL_UNLOCKED_AT DESC
            """.trimIndent(),
            arrayOf(fromMs.toString(), toMs.toString())
        ).use { cursor ->
            while (cursor.moveToNext()) {
                list.add(cursor.getLong(0))
            }
        }
        return list
    }

    fun getEarliestScreenActivityAt(): Long? {
        readableDatabase.rawQuery(
            "SELECT MIN($COL_START_AT) FROM $TABLE_SCREEN_SESSIONS",
            null
        ).use { cursor ->
            if (cursor.moveToFirst() && !cursor.isNull(0)) {
                return cursor.getLong(0)
            }
        }
        return null
    }

    fun getScreenTimeStorageBreakdown(): Map<String, Any?> {
        val db = readableDatabase
        var sessionCount = 0
        var totalDurationMs = 0L
        var earliestAt: Long? = null
        var latestAt: Long? = null
        db.rawQuery(
            """
            SELECT COUNT(*),
                   COALESCE(SUM($COL_DURATION_MS), 0),
                   MIN($COL_START_AT),
                   MAX($COL_END_AT)
            FROM $TABLE_SCREEN_SESSIONS
            """.trimIndent(),
            null
        ).use { cursor ->
            if (cursor.moveToFirst()) {
                sessionCount = cursor.getInt(0)
                totalDurationMs = cursor.getLong(1)
                if (!cursor.isNull(2)) earliestAt = cursor.getLong(2)
                if (!cursor.isNull(3)) latestAt = cursor.getLong(3)
            }
        }

        var unlockCount = 0
        db.rawQuery(
            "SELECT COUNT(*), MIN($COL_UNLOCKED_AT), MAX($COL_UNLOCKED_AT) FROM $TABLE_SCREEN_UNLOCKS",
            null
        ).use { cursor ->
            if (cursor.moveToFirst()) {
                unlockCount = cursor.getInt(0)
                if (!cursor.isNull(1)) {
                    val uMin = cursor.getLong(1)
                    earliestAt = earliestAt?.let { minOf(it, uMin) } ?: uMin
                }
                if (!cursor.isNull(2)) {
                    val uMax = cursor.getLong(2)
                    latestAt = latestAt?.let { maxOf(it, uMax) } ?: uMax
                }
            }
        }

        val apps = ArrayList<Map<String, Any?>>()
        db.rawQuery(
            """
            SELECT $COL_PACKAGE_NAME,
                   MAX($COL_APP_NAME) AS app_name,
                   COUNT(*) AS session_count,
                   COALESCE(SUM($COL_DURATION_MS), 0) AS total_ms,
                   MAX($COL_END_AT) AS latest_at
            FROM $TABLE_SCREEN_SESSIONS
            GROUP BY $COL_PACKAGE_NAME
            ORDER BY total_ms DESC, session_count DESC
            """.trimIndent(),
            null
        ).use { cursor ->
            while (cursor.moveToNext()) {
                apps.add(
                    mapOf(
                        "packageName" to cursor.getString(0),
                        "appName" to cursor.getString(1),
                        "sessionCount" to cursor.getInt(2),
                        "durationMs" to cursor.getLong(3),
                        "latestAt" to cursor.getLong(4),
                    )
                )
            }
        }

        return mapOf(
            "sessionCount" to sessionCount,
            "unlockCount" to unlockCount,
            "totalDurationMs" to totalDurationMs,
            "earliestAt" to earliestAt,
            "latestAt" to latestAt,
            "apps" to apps,
        )
    }

    private fun resolveScreenTimeRange(
        fromMs: Long?,
        toMs: Long?,
        olderThanDays: Int?,
        nowMs: Long,
    ): Pair<Long?, Long?> {
        if (olderThanDays != null && olderThanDays > 0) {
            val cutoff = nowMs - (olderThanDays.toLong() * 24L * 60L * 60L * 1000L)
            return null to cutoff
        }
        return fromMs to toMs
    }

    fun previewScreenTimeDeletion(
        packageNames: List<String>?,
        fromMs: Long?,
        toMs: Long?,
        olderThanDays: Int?,
    ): Map<String, Any?> {
        val db = readableDatabase
        val nowMs = System.currentTimeMillis()
        val (rangeStart, rangeEnd) = resolveScreenTimeRange(fromMs, toMs, olderThanDays, nowMs)
        val effFrom = rangeStart ?: Long.MIN_VALUE
        val effTo = rangeEnd ?: Long.MAX_VALUE

        val cleanPkgs = packageNames?.map { it.trim() }?.filter { it.isNotEmpty() }.orEmpty()
        val clauses = mutableListOf<String>()
        val args = mutableListOf<String>()
        if (cleanPkgs.isNotEmpty()) {
            val placeholders = cleanPkgs.joinToString(",") { "?" }
            clauses.add("$COL_PACKAGE_NAME IN ($placeholders)")
            args.addAll(cleanPkgs)
        }
        if (rangeStart != null) {
            clauses.add("$COL_END_AT >= ?")
            args.add(effFrom.toString())
        }
        if (rangeEnd != null) {
            clauses.add("$COL_START_AT <= ?")
            args.add(effTo.toString())
        }
        val whereSql = if (clauses.isEmpty()) "" else "WHERE ${clauses.joinToString(" AND ")}"

        var sessionCount = 0
        var totalDurationMs = 0L
        db.rawQuery(
            "SELECT $COL_START_AT, $COL_END_AT FROM $TABLE_SCREEN_SESSIONS $whereSql",
            args.toTypedArray()
        ).use { cursor ->
            while (cursor.moveToNext()) {
                val s = cursor.getLong(0)
                val e = cursor.getLong(1)
                val clipStart = maxOf(s, effFrom)
                val clipEnd = minOf(e, effTo)
                if (clipEnd > clipStart) {
                    sessionCount++
                    totalDurationMs += (clipEnd - clipStart)
                }
            }
        }

        var unlockCount = 0
        if (cleanPkgs.isEmpty()) {
            val uClauses = mutableListOf<String>()
            val uArgs = mutableListOf<String>()
            if (rangeStart != null) {
                uClauses.add("$COL_UNLOCKED_AT >= ?")
                uArgs.add(effFrom.toString())
            }
            if (rangeEnd != null) {
                uClauses.add("$COL_UNLOCKED_AT <= ?")
                uArgs.add(effTo.toString())
            }
            val uWhere = if (uClauses.isEmpty()) "" else "WHERE ${uClauses.joinToString(" AND ")}"
            db.rawQuery("SELECT COUNT(*) FROM $TABLE_SCREEN_UNLOCKS $uWhere", uArgs.toTypedArray())
                .use { cursor ->
                    if (cursor.moveToFirst()) unlockCount = cursor.getInt(0)
                }
        }

        return mapOf(
            "sessionCount" to sessionCount,
            "unlockCount" to unlockCount,
            "totalDurationMs" to totalDurationMs,
        )
    }

    @Synchronized
    fun deleteScreenTimeByFilter(
        packageNames: List<String>?,
        fromMs: Long?,
        toMs: Long?,
        olderThanDays: Int?,
    ): Int {
        val db = writableDatabase
        val nowMs = System.currentTimeMillis()
        val cleanPkgs = packageNames?.map { it.trim() }?.filter { it.isNotEmpty() }.orEmpty()
        val (rangeStart, rangeEnd) = resolveScreenTimeRange(fromMs, toMs, olderThanDays, nowMs)

        // Full Screen Time wipe: clear all sessions & unlocks and advance watermark so
        // recent UsageEvents won't resurrect wiped history.
        if (cleanPkgs.isEmpty() && rangeStart == null && rangeEnd == null) {
            var removed = 0
            db.beginTransaction()
            try {
                removed += db.delete(TABLE_SCREEN_SESSIONS, null, null)
                removed += db.delete(TABLE_SCREEN_UNLOCKS, null, null)
                db.setTransactionSuccessful()
            } finally {
                db.endTransaction()
            }
            NotistarPrefs.markAllScreenTimeDeleted(appContext, nowMs)
            return removed
        }

        val effFrom = rangeStart ?: 0L
        val effTo = rangeEnd ?: nowMs
        val clauses = mutableListOf<String>()
        val args = mutableListOf<String>()
        if (cleanPkgs.isNotEmpty()) {
            val placeholders = cleanPkgs.joinToString(",") { "?" }
            clauses.add("$COL_PACKAGE_NAME IN ($placeholders)")
            args.addAll(cleanPkgs)
        }
        if (rangeStart != null) {
            clauses.add("$COL_END_AT >= ?")
            args.add(effFrom.toString())
        }
        if (rangeEnd != null) {
            clauses.add("$COL_START_AT <= ?")
            args.add(effTo.toString())
        }
        val whereSql = if (clauses.isEmpty()) "" else "WHERE ${clauses.joinToString(" AND ")}"

        var modified = 0
        val toTrim = mutableListOf<Pair<Long, ScreenSessionRecord>>()
        val toDeleteIds = mutableListOf<Long>()

        db.rawQuery(
            "SELECT $COL_ID, $COL_PACKAGE_NAME, $COL_APP_NAME, $COL_START_AT, $COL_END_AT FROM $TABLE_SCREEN_SESSIONS $whereSql",
            args.toTypedArray()
        ).use { cursor ->
            while (cursor.moveToNext()) {
                val id = cursor.getLong(0)
                val pkg = cursor.getString(1)
                val appName = cursor.getString(2)
                val s = cursor.getLong(3)
                val e = cursor.getLong(4)
                toDeleteIds.add(id)
                if (s < effFrom && (effFrom - s) >= 1000L) {
                    toTrim.add(id to ScreenSessionRecord(pkg, appName, s, effFrom, effFrom - s))
                }
                if (e > effTo && (e - effTo) >= 1000L) {
                    toTrim.add(id to ScreenSessionRecord(pkg, appName, effTo + 1L, e, e - (effTo + 1L)))
                }
            }
        }

        db.beginTransaction()
        try {
            if (toDeleteIds.isNotEmpty()) {
                val batchSize = 400
                var i = 0
                while (i < toDeleteIds.size) {
                    val end = minOf(i + batchSize, toDeleteIds.size)
                    val slice = toDeleteIds.subList(i, end)
                    val ph = slice.joinToString(",") { "?" }
                    modified += db.delete(
                        TABLE_SCREEN_SESSIONS,
                        "$COL_ID IN ($ph)",
                        slice.map { it.toString() }.toTypedArray()
                    )
                    i = end
                }
                for ((_, seg) in toTrim) {
                    val values = ContentValues().apply {
                        put(COL_PACKAGE_NAME, seg.packageName)
                        put(COL_APP_NAME, seg.appName)
                        put(COL_START_AT, seg.startAt)
                        put(COL_END_AT, seg.endAt)
                        put(COL_DURATION_MS, seg.durationMs)
                    }
                    db.insertWithOnConflict(
                        TABLE_SCREEN_SESSIONS,
                        null,
                        values,
                        SQLiteDatabase.CONFLICT_REPLACE
                    )
                }
            }

            if (cleanPkgs.isEmpty()) {
                val uClauses = mutableListOf<String>()
                val uArgs = mutableListOf<String>()
                if (rangeStart != null) {
                    uClauses.add("$COL_UNLOCKED_AT >= ?")
                    uArgs.add(effFrom.toString())
                }
                if (rangeEnd != null) {
                    uClauses.add("$COL_UNLOCKED_AT <= ?")
                    uArgs.add(effTo.toString())
                }
                val uWhere = if (uClauses.isEmpty()) null else uClauses.joinToString(" AND ")
                modified += db.delete(
                    TABLE_SCREEN_UNLOCKS,
                    uWhere,
                    if (uArgs.isEmpty()) null else uArgs.toTypedArray()
                )
            }

            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }

        NotistarPrefs.addScreenDeletedRange(appContext, cleanPkgs.ifEmpty { null }, effFrom, effTo)
        return modified
    }

    fun getStats(excludedPackages: Set<String> = emptySet()): Map<String, Any?> {
        val db = readableDatabase
        val startOfToday = Calendar.getInstance().apply {
            set(Calendar.HOUR_OF_DAY, 0)
            set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }.timeInMillis

        val exclSql = if (excludedPackages.isEmpty()) "" else {
            "WHERE $COL_PACKAGE_NAME NOT IN (${excludedPackages.joinToString(",") { "?" }})"
        }
        val exclArgs = excludedPackages.toTypedArray()

        var totalCount = 0L
        var starredCount = 0L
        var todayCount = 0L
        var appCount = 0L
        var oldestAt: Long? = null
        var newestAt: Long? = null

        db.rawQuery(
            """
            SELECT COUNT(*),
                   COALESCE(SUM($COL_IS_STARRED), 0),
                   COUNT(DISTINCT $COL_PACKAGE_NAME),
                   MIN($COL_CAPTURED_AT),
                   MAX($COL_CAPTURED_AT)
            FROM $TABLE_NOTIFICATIONS
            $exclSql
            """.trimIndent(),
            exclArgs
        ).use { cursor ->
            if (cursor.moveToFirst()) {
                totalCount = cursor.getLong(0)
                starredCount = cursor.getLong(1)
                appCount = cursor.getLong(2)
                if (!cursor.isNull(3)) oldestAt = cursor.getLong(3)
                if (!cursor.isNull(4)) newestAt = cursor.getLong(4)
            }
        }

        val todaySql = if (excludedPackages.isEmpty()) {
            "SELECT COUNT(*) FROM $TABLE_NOTIFICATIONS WHERE $COL_CAPTURED_AT >= ?"
        } else {
            "SELECT COUNT(*) FROM $TABLE_NOTIFICATIONS WHERE $COL_CAPTURED_AT >= ? AND $COL_PACKAGE_NAME NOT IN (${excludedPackages.joinToString(",") { "?" }})"
        }
        val todayArgs = arrayOf(startOfToday.toString(), *exclArgs)
        db.rawQuery(todaySql, todayArgs).use { cursor ->
            if (cursor.moveToFirst()) {
                todayCount = cursor.getLong(0)
            }
        }

        val dbFile = appContext.getDatabasePath(DATABASE_NAME)
        val walFile = File(dbFile.path + "-wal")
        val shmFile = File(dbFile.path + "-shm")
        val dbFileBytes = (if (dbFile.exists()) dbFile.length() else 0L) +
            (if (walFile.exists()) walFile.length() else 0L) +
            (if (shmFile.exists()) shmFile.length() else 0L)
        val (imageBytes, imageCount) = NotificationImageHelper.getImagesStorageStats(appContext)

        return mapOf(
            "totalCount" to totalCount,
            "starredCount" to starredCount,
            "todayCount" to todayCount,
            "appCount" to appCount,
            "oldestAt" to oldestAt,
            "newestAt" to newestAt,
            "dbFileBytes" to dbFileBytes,
            "imageBytes" to imageBytes,
            "imageCount" to imageCount,
            "dbSizeBytes" to (dbFileBytes + imageBytes),
        )
    }

    fun getStorageBreakdown(): Map<String, Any?> {
        val db = readableDatabase
        val startOfToday = Calendar.getInstance().apply {
            set(Calendar.HOUR_OF_DAY, 0)
            set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }.timeInMillis

        var totalCount = 0L
        var starredCount = 0L
        var todayCount = 0L
        db.rawQuery(
            """
            SELECT COUNT(*),
                   COALESCE(SUM($COL_IS_STARRED), 0),
                   COALESCE(SUM(CASE WHEN $COL_CAPTURED_AT >= ? THEN 1 ELSE 0 END), 0)
            FROM $TABLE_NOTIFICATIONS
            """.trimIndent(),
            arrayOf(startOfToday.toString())
        ).use { cursor ->
            if (cursor.moveToFirst()) {
                totalCount = cursor.getLong(0)
                starredCount = cursor.getLong(1)
                todayCount = cursor.getLong(2)
            }
        }

        val apps = mutableListOf<Map<String, Any?>>()
        db.rawQuery(
            """
            SELECT $COL_PACKAGE_NAME,
                   MAX($COL_APP_NAME) AS app_name,
                   COUNT(*) AS total_count,
                   COALESCE(SUM($COL_IS_STARRED), 0) AS starred_count,
                   COALESCE(SUM(CASE WHEN $COL_IMAGE_PATH IS NOT NULL AND $COL_IMAGE_PATH != '' THEN 1 ELSE 0 END), 0) AS image_count,
                   MAX($COL_CAPTURED_AT) AS latest_at,
                   MIN($COL_CAPTURED_AT) AS oldest_at
            FROM $TABLE_NOTIFICATIONS
            GROUP BY $COL_PACKAGE_NAME
            ORDER BY total_count DESC, latest_at DESC
            """.trimIndent(),
            null
        ).use { cursor ->
            while (cursor.moveToNext()) {
                apps.add(
                    mapOf(
                        "packageName" to cursor.getString(0),
                        "appName" to cursor.getString(1),
                        "totalCount" to cursor.getLong(2),
                        "starredCount" to cursor.getLong(3),
                        "imageCount" to cursor.getLong(4),
                        "latestAt" to cursor.getLong(5),
                        "oldestAt" to cursor.getLong(6),
                    )
                )
            }
        }

        val dbFile = appContext.getDatabasePath(DATABASE_NAME)
        val walFile = File(dbFile.path + "-wal")
        val shmFile = File(dbFile.path + "-shm")
        val dbFileBytes = (if (dbFile.exists()) dbFile.length() else 0L) +
            (if (walFile.exists()) walFile.length() else 0L) +
            (if (shmFile.exists()) shmFile.length() else 0L)
        val (imageBytes, imageCount) = NotificationImageHelper.getImagesStorageStats(appContext)

        return mapOf(
            "dbFileBytes" to dbFileBytes,
            "imageBytes" to imageBytes,
            "imageCount" to imageCount,
            "totalSizeBytes" to (dbFileBytes + imageBytes),
            "totalCount" to totalCount,
            "starredCount" to starredCount,
            "todayCount" to todayCount,
            "apps" to apps,
        )
    }

    private fun buildStorageDeleteWhere(
        packageNames: List<String>?,
        fromMs: Long?,
        toMs: Long?,
        olderThanDays: Int?,
        includeStarred: Boolean,
    ): Pair<String, Array<String>> {
        val clauses = mutableListOf<String>()
        val args = mutableListOf<String>()

        val cleanPkgs = packageNames?.filter { it.isNotBlank() }?.distinct().orEmpty()
        if (cleanPkgs.size == 1) {
            clauses.add("$COL_PACKAGE_NAME = ?")
            args.add(cleanPkgs.first())
        } else if (cleanPkgs.size > 1) {
            val placeholders = cleanPkgs.joinToString(",") { "?" }
            clauses.add("$COL_PACKAGE_NAME IN ($placeholders)")
            args.addAll(cleanPkgs)
        }

        if (olderThanDays != null && olderThanDays > 0) {
            val cutoff = System.currentTimeMillis() - (olderThanDays.toLong() * 24L * 60L * 60L * 1000L)
            clauses.add("$COL_CAPTURED_AT < ?")
            args.add(cutoff.toString())
        }
        if (fromMs != null) {
            clauses.add("$COL_CAPTURED_AT >= ?")
            args.add(fromMs.toString())
        }
        if (toMs != null) {
            clauses.add("$COL_CAPTURED_AT <= ?")
            args.add(toMs.toString())
        }
        if (!includeStarred) {
            clauses.add("$COL_IS_STARRED = 0")
        }

        val whereSql = if (clauses.isEmpty()) "" else clauses.joinToString(" AND ")
        return whereSql to args.toTypedArray()
    }

    fun previewStorageDeletion(
        packageNames: List<String>? = null,
        fromMs: Long? = null,
        toMs: Long? = null,
        olderThanDays: Int? = null,
        includeStarred: Boolean = false,
    ): Map<String, Any> {
        val (whereSql, args) = buildStorageDeleteWhere(
            packageNames = packageNames,
            fromMs = fromMs,
            toMs = toMs,
            olderThanDays = olderThanDays,
            includeStarred = includeStarred,
        )
        val fullWhere = if (whereSql.isEmpty()) "" else "WHERE $whereSql"
        readableDatabase.rawQuery(
            """
            SELECT COUNT(*),
                   COALESCE(SUM(CASE WHEN $COL_IMAGE_PATH IS NOT NULL AND $COL_IMAGE_PATH != '' THEN 1 ELSE 0 END), 0)
            FROM $TABLE_NOTIFICATIONS
            $fullWhere
            """.trimIndent(),
            args
        ).use { cursor ->
            if (cursor.moveToFirst()) {
                return mapOf(
                    "count" to cursor.getLong(0),
                    "imageCount" to cursor.getLong(1),
                )
            }
        }
        return mapOf("count" to 0L, "imageCount" to 0L)
    }

    @Synchronized
    fun deleteNotificationsByFilter(
        packageNames: List<String>? = null,
        fromMs: Long? = null,
        toMs: Long? = null,
        olderThanDays: Int? = null,
        includeStarred: Boolean = false,
    ): Int {
        val (whereSql, args) = buildStorageDeleteWhere(
            packageNames = packageNames,
            fromMs = fromMs,
            toMs = toMs,
            olderThanDays = olderThanDays,
            includeStarred = includeStarred,
        )
        val fullWhere = if (whereSql.isEmpty()) "" else "WHERE $whereSql"
        val db = writableDatabase
        val imagePaths = mutableListOf<String>()
        var deleted = 0

        db.beginTransaction()
        try {
            val callKeySql = if (whereSql.isEmpty()) {
                "SELECT $COL_NOTIFICATION_KEY FROM $TABLE_NOTIFICATIONS WHERE $COL_NOTIFICATION_KEY LIKE 'call_log_%'"
            } else {
                "SELECT $COL_NOTIFICATION_KEY FROM $TABLE_NOTIFICATIONS WHERE ($whereSql) AND $COL_NOTIFICATION_KEY LIKE 'call_log_%'"
            }
            db.rawQuery(callKeySql, args).use { cursor ->
                while (cursor.moveToNext()) {
                    if (!cursor.isNull(0)) {
                        db.execSQL(
                            "INSERT OR IGNORE INTO $TABLE_DELETED_CALL_KEYS($COL_NOTIFICATION_KEY) VALUES (?)",
                            arrayOf(cursor.getString(0))
                        )
                    }
                }
            }

            val affectedKeys = LinkedHashSet<String>()
            val keySql = if (whereSql.isEmpty()) {
                "SELECT DISTINCT $COL_NOTIFICATION_KEY FROM $TABLE_NOTIFICATIONS WHERE $COL_NOTIFICATION_KEY IS NOT NULL"
            } else {
                "SELECT DISTINCT $COL_NOTIFICATION_KEY FROM $TABLE_NOTIFICATIONS WHERE ($whereSql) AND $COL_NOTIFICATION_KEY IS NOT NULL"
            }
            db.rawQuery(keySql, args).use { cursor ->
                while (cursor.moveToNext()) {
                    cursor.getStringOrNull(0)?.takeIf { it.isNotBlank() }?.let { affectedKeys.add(it) }
                }
            }

            db.rawQuery(
                "SELECT DISTINCT $COL_IMAGE_PATH FROM $TABLE_NOTIFICATIONS $fullWhere",
                args
            ).use { cursor ->
                while (cursor.moveToNext()) {
                    val p = cursor.getStringOrNull(0)
                    if (!p.isNullOrBlank()) imagePaths.add(p)
                }
            }

            deleted = db.delete(
                TABLE_NOTIFICATIONS,
                if (whereSql.isEmpty()) null else whereSql,
                if (whereSql.isEmpty()) null else args,
            )
            if (whereSql.isEmpty()) {
                db.delete(TABLE_THREAD_SNAPSHOTS, null, null)
            } else {
                reconcileThreadSnapshotsAfterDelete(db, affectedKeys)
            }
            deleteUnusedImageFiles(db, imagePaths)
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }

        if (deleted > 0) {
            compactDatabase(db)
        }
        return deleted
    }

    @Synchronized
    fun clearSavedImages(): Map<String, Any> {
        val db = writableDatabase
        db.execSQL("UPDATE $TABLE_NOTIFICATIONS SET $COL_IMAGE_PATH = NULL WHERE $COL_IMAGE_PATH IS NOT NULL")
        resetThreadSnapshotImageFlags(db, targetRowIds = null, targetKeys = null)
        val (freedBytes, removedFiles) = NotificationImageHelper.clearAllImages(appContext)
        return mapOf(
            "freedBytes" to freedBytes,
            "removedFiles" to removedFiles,
        )
    }

    fun querySavedImageNotifications(
        packageName: String? = null,
        limit: Int = 300,
    ): List<Map<String, Any?>> {
        val clauses = mutableListOf("$COL_IMAGE_PATH IS NOT NULL", "$COL_IMAGE_PATH != ''")
        val args = mutableListOf<String>()
        if (!packageName.isNullOrBlank()) {
            clauses.add("$COL_PACKAGE_NAME = ?")
            args.add(packageName.trim())
        }
        args.add(limit.coerceIn(1, 500).toString())
        val sql = """
            SELECT $COL_ID, $COL_NOTIFICATION_KEY, $COL_PACKAGE_NAME, $COL_APP_NAME,
                   $COL_TITLE, $COL_TEXT, $COL_BIG_TEXT, $COL_SUB_TEXT, $COL_SUMMARY_TEXT,
                   $COL_CONVERSATION_TITLE, $COL_CATEGORY, $COL_CHANNEL_ID,
                   $COL_POSTED_AT, $COL_CAPTURED_AT, $COL_REMOVED_AT,
                   $COL_IS_ONGOING, $COL_IS_GROUP_SUMMARY, $COL_IS_STARRED,
                   $COL_IS_DELETED_NOTICE, $COL_DELETED_ORIGINAL_TEXT, $COL_IMAGE_PATH, $COL_ACTION_URI
            FROM $TABLE_NOTIFICATIONS
            WHERE ${clauses.joinToString(" AND ")}
            ORDER BY $COL_CAPTURED_AT DESC, $COL_ID DESC
            LIMIT ?
        """.trimIndent()
        val list = ArrayList<Map<String, Any?>>()
        readableDatabase.rawQuery(sql, args.toTypedArray()).use { cursor ->
            while (cursor.moveToNext()) {
                list.add(cursorToMap(cursor))
            }
        }
        return list
    }

    @Synchronized
    fun deleteSavedImagesByIds(ids: List<Long>): Int {
        val cleanIds = ids.distinct()
        if (cleanIds.isEmpty()) return 0
        val db = writableDatabase
        val paths = ArrayList<String>()
        val affectedKeys = LinkedHashSet<String>()
        var updated = 0
        val batchSize = 400
        db.beginTransaction()
        try {
            var i = 0
            while (i < cleanIds.size) {
                val end = minOf(i + batchSize, cleanIds.size)
                val slice = cleanIds.subList(i, end)
                val placeholders = slice.joinToString(",") { "?" }
                val args = slice.map { it.toString() }.toTypedArray()
                db.rawQuery(
                    "SELECT $COL_IMAGE_PATH, $COL_NOTIFICATION_KEY FROM $TABLE_NOTIFICATIONS WHERE $COL_ID IN ($placeholders) AND $COL_IMAGE_PATH IS NOT NULL",
                    args
                ).use { cursor ->
                    while (cursor.moveToNext()) {
                        cursor.getStringOrNull(0)?.takeIf { it.isNotBlank() }?.let { paths.add(it) }
                        cursor.getStringOrNull(1)?.takeIf { it.isNotBlank() }?.let { affectedKeys.add(it) }
                    }
                }
                val values = ContentValues().apply { putNull(COL_IMAGE_PATH) }
                updated += db.update(TABLE_NOTIFICATIONS, values, "$COL_ID IN ($placeholders)", args)
                i = end
            }
            resetThreadSnapshotImageFlags(
                db = db,
                targetRowIds = cleanIds.toHashSet(),
                targetKeys = affectedKeys,
            )
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
        deleteUnusedImageFiles(db, paths)
        return updated
    }

    private fun resetThreadSnapshotImageFlags(
        db: SQLiteDatabase,
        targetRowIds: Set<Long>?,
        targetKeys: Set<String>?,
    ) {
        if (targetKeys != null && targetKeys.isEmpty()) return
        val keys = targetKeys?.toList() ?: run {
            val all = ArrayList<String>()
            db.rawQuery("SELECT $COL_NOTIFICATION_KEY FROM $TABLE_THREAD_SNAPSHOTS", null).use { cursor ->
                while (cursor.moveToNext()) {
                    cursor.getStringOrNull(0)?.takeIf { it.isNotBlank() }?.let { all.add(it) }
                }
            }
            all
        }
        val nowMs = System.currentTimeMillis()
        for (key in keys) {
            val entries = loadThreadSnapshot(db, key)
            if (entries.isEmpty()) continue
            var changed = false
            val arr = JSONArray()
            for (e in entries) {
                val shouldClear = e.hasImg && (targetRowIds == null || targetRowIds.contains(e.rowId))
                if (shouldClear) changed = true
                arr.put(
                    JSONObject().apply {
                        put("sig", e.sig)
                        put("txt", e.txt)
                        put("fmt", e.fmt)
                        put("ts", e.ts)
                        put("rowId", e.rowId)
                        put("hasImg", if (shouldClear) false else e.hasImg)
                        put("placeholder", e.placeholder)
                    }
                )
            }
            if (changed) {
                val cv = ContentValues().apply {
                    put(COL_NOTIFICATION_KEY, key)
                    put(COL_SNAPSHOT_JSON, arr.toString())
                    put(COL_UPDATED_AT, nowMs)
                }
                db.insertWithOnConflict(TABLE_THREAD_SNAPSHOTS, null, cv, SQLiteDatabase.CONFLICT_REPLACE)
            }
        }
    }

    private fun compactDatabase(db: SQLiteDatabase) {
        try {
            db.rawQuery("PRAGMA wal_checkpoint(TRUNCATE)", null).use { it.moveToFirst() }
            db.execSQL("VACUUM")
        } catch (_: Exception) {
        }
    }

    private fun deleteUnusedImageFiles(db: SQLiteDatabase, candidatePaths: List<String>) {
        if (candidatePaths.isEmpty()) return
        for (path in candidatePaths.distinct()) {
            val stillUsed = db.rawQuery(
                "SELECT 1 FROM $TABLE_NOTIFICATIONS WHERE $COL_IMAGE_PATH = ? LIMIT 1",
                arrayOf(path)
            ).use { it.moveToFirst() }
            if (!stillUsed) {
                NotificationImageHelper.deleteFileQuietly(path)
            }
        }
    }

    @Synchronized
    fun setStarred(id: Long, starred: Boolean): Boolean {
        val values = ContentValues().apply {
            put(COL_IS_STARRED, if (starred) 1 else 0)
        }
        return writableDatabase.update(
            TABLE_NOTIFICATIONS,
            values,
            "$COL_ID = ?",
            arrayOf(id.toString())
        ) > 0
    }

    @Synchronized
    fun deleteById(id: Long): Boolean {
        val db = writableDatabase
        val imagePaths = mutableListOf<String>()
        var affectedKey: String? = null
        db.rawQuery(
            "SELECT $COL_NOTIFICATION_KEY, $COL_IMAGE_PATH FROM $TABLE_NOTIFICATIONS WHERE $COL_ID = ? LIMIT 1",
            arrayOf(id.toString())
        ).use { cursor ->
            if (cursor.moveToFirst()) {
                val key = cursor.getStringOrNull(0)
                affectedKey = key?.takeIf { it.isNotBlank() }
                if (key != null && key.startsWith("call_log_")) {
                    db.execSQL(
                        "INSERT OR IGNORE INTO $TABLE_DELETED_CALL_KEYS($COL_NOTIFICATION_KEY) VALUES (?)",
                        arrayOf(key)
                    )
                }
                cursor.getStringOrNull(1)?.takeIf { it.isNotBlank() }?.let { imagePaths.add(it) }
            }
        }
        val ok = db.delete(
            TABLE_NOTIFICATIONS,
            "$COL_ID = ?",
            arrayOf(id.toString())
        ) > 0
        if (ok) {
            affectedKey?.let { reconcileThreadSnapshotsAfterDelete(db, setOf(it)) }
            deleteUnusedImageFiles(db, imagePaths)
        }
        return ok
    }

    @Synchronized
    fun deleteByIds(ids: List<Long>): Int {
        if (ids.isEmpty()) return 0
        val db = writableDatabase
        var deleted = 0
        val imagePaths = mutableListOf<String>()
        val affectedKeys = LinkedHashSet<String>()
        db.beginTransaction()
        try {
            for (chunk in ids.chunked(200)) {
                val placeholders = chunk.joinToString(",") { "?" }
                val args = chunk.map { it.toString() }.toTypedArray()
                db.rawQuery(
                    "SELECT $COL_NOTIFICATION_KEY, $COL_IMAGE_PATH FROM $TABLE_NOTIFICATIONS WHERE $COL_ID IN ($placeholders)",
                    args
                ).use { cursor ->
                    while (cursor.moveToNext()) {
                        val key = cursor.getStringOrNull(0)
                        key?.takeIf { it.isNotBlank() }?.let { affectedKeys.add(it) }
                        if (key != null && key.startsWith("call_log_")) {
                            db.execSQL(
                                "INSERT OR IGNORE INTO $TABLE_DELETED_CALL_KEYS($COL_NOTIFICATION_KEY) VALUES (?)",
                                arrayOf(key)
                            )
                        }
                        cursor.getStringOrNull(1)?.takeIf { it.isNotBlank() }?.let { imagePaths.add(it) }
                    }
                }
                deleted += db.delete(
                    TABLE_NOTIFICATIONS,
                    "$COL_ID IN ($placeholders)",
                    args
                )
            }
            reconcileThreadSnapshotsAfterDelete(db, affectedKeys)
            deleteUnusedImageFiles(db, imagePaths)
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
        return deleted
    }

    private fun reconcileThreadSnapshotsAfterDelete(db: SQLiteDatabase, affectedKeys: Set<String>) {
        if (affectedKeys.isEmpty()) return
        for (key in affectedKeys) {
            val remainingIds = HashSet<Long>()
            db.rawQuery(
                "SELECT $COL_ID FROM $TABLE_NOTIFICATIONS WHERE $COL_NOTIFICATION_KEY = ?",
                arrayOf(key)
            ).use { cursor ->
                while (cursor.moveToNext()) {
                    remainingIds.add(cursor.getLong(0))
                }
            }
            if (remainingIds.isEmpty()) {
                db.delete(TABLE_THREAD_SNAPSHOTS, "$COL_NOTIFICATION_KEY = ?", arrayOf(key))
                continue
            }
            val existing = loadThreadSnapshot(db, key)
            if (existing.isEmpty()) continue
            val kept = JSONArray()
            for (entry in existing) {
                if (entry.rowId > 0L && !remainingIds.contains(entry.rowId)) continue
                kept.put(
                    JSONObject().apply {
                        put("sig", entry.sig)
                        put("txt", entry.txt)
                        put("fmt", entry.fmt)
                        put("ts", entry.ts)
                        put("rowId", entry.rowId)
                        put("hasImg", entry.hasImg)
                        put("placeholder", entry.placeholder)
                    }
                )
            }
            if (kept.length() == 0) {
                db.delete(TABLE_THREAD_SNAPSHOTS, "$COL_NOTIFICATION_KEY = ?", arrayOf(key))
            } else if (kept.length() != existing.size) {
                val cv = ContentValues().apply {
                    put(COL_NOTIFICATION_KEY, key)
                    put(COL_SNAPSHOT_JSON, kept.toString())
                    put(COL_UPDATED_AT, System.currentTimeMillis())
                }
                db.insertWithOnConflict(TABLE_THREAD_SNAPSHOTS, null, cv, SQLiteDatabase.CONFLICT_REPLACE)
            }
        }
    }

    @Synchronized
    fun deleteOlderThan(cutoffMs: Long): Int {
        return deleteNotificationsByFilter(toMs = cutoffMs - 1L, includeStarred = false)
    }

    @Synchronized
    fun clearAll(keepStarred: Boolean): Int {
        return deleteNotificationsByFilter(includeStarred = !keepStarred)
    }

    fun exportToJsonFile(targetFile: File): Int {
        var count = 0
        FileOutputStream(targetFile).use { fos ->
            OutputStreamWriter(fos, Charsets.UTF_8).use { osw ->
                JsonWriter(osw).use { writer ->
                    writer.setIndent("  ")
                    writer.beginArray()
                    val sql = """
                        SELECT $COL_ID, $COL_NOTIFICATION_KEY, $COL_PACKAGE_NAME, $COL_APP_NAME,
                               $COL_TITLE, $COL_TEXT, $COL_BIG_TEXT, $COL_SUB_TEXT, $COL_SUMMARY_TEXT,
                               $COL_CONVERSATION_TITLE, $COL_CATEGORY, $COL_CHANNEL_ID,
                               $COL_POSTED_AT, $COL_CAPTURED_AT, $COL_REMOVED_AT,
                               $COL_IS_ONGOING, $COL_IS_GROUP_SUMMARY, $COL_IS_STARRED,
                               $COL_IS_DELETED_NOTICE, $COL_DELETED_ORIGINAL_TEXT, $COL_ACTION_URI
                        FROM $TABLE_NOTIFICATIONS
                        ORDER BY $COL_CAPTURED_AT DESC, $COL_ID DESC
                    """.trimIndent()
                    readableDatabase.rawQuery(sql, null).use { cursor ->
                        while (cursor.moveToNext()) {
                            writer.beginObject()
                            writer.name("id").value(cursor.getLong(0))
                            writeNullableString(writer, "notificationKey", cursor, 1)
                            writer.name("packageName").value(cursor.getString(2))
                            writer.name("appName").value(cursor.getString(3))
                            writeNullableString(writer, "title", cursor, 4)
                            writeNullableString(writer, "text", cursor, 5)
                            writeNullableString(writer, "bigText", cursor, 6)
                            writeNullableString(writer, "subText", cursor, 7)
                            writeNullableString(writer, "summaryText", cursor, 8)
                            writeNullableString(writer, "conversationTitle", cursor, 9)
                            writeNullableString(writer, "category", cursor, 10)
                            writeNullableString(writer, "channelId", cursor, 11)
                            writer.name("postedAt").value(cursor.getLong(12))
                            writer.name("capturedAt").value(cursor.getLong(13))
                            if (cursor.isNull(14)) {
                                writer.name("removedAt").nullValue()
                            } else {
                                writer.name("removedAt").value(cursor.getLong(14))
                            }
                            writer.name("isOngoing").value(cursor.getInt(15) == 1)
                            writer.name("isGroupSummary").value(cursor.getInt(16) == 1)
                            writer.name("isStarred").value(cursor.getInt(17) == 1)
                            writer.name("isDeletedNotice").value(cursor.getInt(18) == 1)
                            writeNullableString(writer, "deletedOriginalText", cursor, 19)
                            writeNullableString(writer, "actionUri", cursor, 20)
                            writer.endObject()
                            count++
                        }
                    }
                    writer.endArray()
                }
            }
        }
        return count
    }

    @Synchronized
    fun importFromJsonStream(inputStream: InputStream): Pair<Int, Int> {
        var imported = 0
        var skipped = 0
        val db = writableDatabase
        db.beginTransaction()
        try {
            InputStreamReader(inputStream, Charsets.UTF_8).use { isr ->
                JsonReader(isr).use { reader ->
                    reader.beginArray()
                    while (reader.hasNext()) {
                        var notificationKey: String? = null
                        var packageName = ""
                        var appName = ""
                        var title: String? = null
                        var text: String? = null
                        var bigText: String? = null
                        var subText: String? = null
                        var summaryText: String? = null
                        var conversationTitle: String? = null
                        var category: String? = null
                        var channelId: String? = null
                        var postedAt = 0L
                        var capturedAt = 0L
                        var removedAt: Long? = null
                        var isOngoing = false
                        var isGroupSummary = false
                        var isStarred = false
                        var isDeletedNotice = false
                        var deletedOriginalText: String? = null
                        var actionUri: String? = null

                        reader.beginObject()
                        while (reader.hasNext()) {
                            val name = reader.nextName()
                            if (reader.peek() == JsonToken.NULL) {
                                reader.nextNull()
                                continue
                            }
                            when (name) {
                                "notificationKey" -> notificationKey = reader.nextString()
                                "packageName" -> packageName = reader.nextString()
                                "appName" -> appName = reader.nextString()
                                "title" -> title = reader.nextString()
                                "text" -> text = reader.nextString()
                                "bigText" -> bigText = reader.nextString()
                                "subText" -> subText = reader.nextString()
                                "summaryText" -> summaryText = reader.nextString()
                                "conversationTitle" -> conversationTitle = reader.nextString()
                                "category" -> category = reader.nextString()
                                "channelId" -> channelId = reader.nextString()
                                "postedAt" -> postedAt = reader.nextLong()
                                "capturedAt" -> capturedAt = reader.nextLong()
                                "removedAt" -> removedAt = reader.nextLong()
                                "isOngoing" -> isOngoing = reader.nextBoolean()
                                "isGroupSummary" -> isGroupSummary = reader.nextBoolean()
                                "isStarred" -> isStarred = reader.nextBoolean()
                                "isDeletedNotice" -> isDeletedNotice = reader.nextBoolean()
                                "deletedOriginalText" -> deletedOriginalText = reader.nextString()
                                "actionUri" -> actionUri = reader.nextString()
                                else -> reader.skipValue()
                            }
                        }
                        reader.endObject()

                        if (packageName.isBlank() || capturedAt <= 0L) {
                            skipped++
                            continue
                        }
                        if (appName.isBlank()) appName = packageName
                        if (postedAt <= 0L) postedAt = capturedAt

                        val hashInput = "$packageName|${title.orEmpty()}|${text.orEmpty()}|${bigText.orEmpty()}|"
                        val contentHash = MessageDigest.getInstance("SHA-256")
                            .digest(hashInput.toByteArray(Charsets.UTF_8))
                            .joinToString("") { "%02x".format(it) }

                        val exists = db.rawQuery(
                            """
                            SELECT $COL_ID FROM $TABLE_NOTIFICATIONS
                            WHERE ($COL_PACKAGE_NAME = ? AND $COL_CAPTURED_AT = ? AND $COL_CONTENT_HASH = ?)
                               OR ($COL_PACKAGE_NAME = ?
                                   AND COALESCE($COL_TITLE, '') = ?
                                   AND COALESCE($COL_TEXT, '') = ?
                                   AND COALESCE($COL_BIG_TEXT, '') = ?
                                   AND ($COL_CAPTURED_AT = ? OR $COL_POSTED_AT = ?))
                            LIMIT 1
                            """.trimIndent(),
                            arrayOf(
                                packageName,
                                capturedAt.toString(),
                                contentHash,
                                packageName,
                                title.orEmpty(),
                                text.orEmpty(),
                                bigText.orEmpty(),
                                capturedAt.toString(),
                                postedAt.toString(),
                            )
                        ).use { cursor -> cursor.moveToFirst() }

                        if (exists) {
                            skipped++
                            continue
                        }

                        val values = ContentValues().apply {
                            put(COL_NOTIFICATION_KEY, notificationKey)
                            put(COL_PACKAGE_NAME, packageName)
                            put(COL_APP_NAME, appName)
                            put(COL_TITLE, title)
                            put(COL_TEXT, text)
                            put(COL_BIG_TEXT, bigText)
                            put(COL_SUB_TEXT, subText)
                            put(COL_SUMMARY_TEXT, summaryText)
                            put(COL_CONVERSATION_TITLE, conversationTitle)
                            put(COL_CATEGORY, category)
                            put(COL_CHANNEL_ID, channelId)
                            put(COL_POSTED_AT, postedAt)
                            put(COL_CAPTURED_AT, capturedAt)
                            if (removedAt != null) put(COL_REMOVED_AT, removedAt) else putNull(COL_REMOVED_AT)
                            put(COL_IS_ONGOING, if (isOngoing) 1 else 0)
                            put(COL_IS_GROUP_SUMMARY, if (isGroupSummary) 1 else 0)
                            put(COL_IS_STARRED, if (isStarred) 1 else 0)
                            put(COL_CONTENT_HASH, contentHash)
                            put(COL_IS_DELETED_NOTICE, if (isDeletedNotice) 1 else 0)
                            if (deletedOriginalText != null) {
                                put(COL_DELETED_ORIGINAL_TEXT, deletedOriginalText)
                            } else {
                                putNull(COL_DELETED_ORIGINAL_TEXT)
                            }
                            if (!actionUri.isNullOrBlank()) {
                                put(COL_ACTION_URI, actionUri)
                            } else {
                                putNull(COL_ACTION_URI)
                            }
                        }
                        val rowId = db.insert(TABLE_NOTIFICATIONS, null, values)
                        if (rowId > 0L) imported++ else skipped++
                    }
                    reader.endArray()
                }
            }
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
        return imported to skipped
    }

    private fun callersMatch(
        titleA: String?,
        subA: String?,
        titleB: String?,
        subB: String?,
        diffMs: Long,
    ): Boolean {
        val digitsA = listOfNotNull(titleA, subA).map(::extractComparablePhone).firstOrNull { it.isNotEmpty() }
        val digitsB = listOfNotNull(titleB, subB).map(::extractComparablePhone).firstOrNull { it.isNotEmpty() }
        if (digitsA != null && digitsB != null) {
            return digitsA == digitsB || digitsA.endsWith(digitsB) || digitsB.endsWith(digitsA)
        }
        val normA = titleA?.trim()?.lowercase().orEmpty()
        val normB = titleB?.trim()?.lowercase().orEmpty()
        if (normA.isNotEmpty() && normB.isNotEmpty() && normA == normB) {
            return true
        }
        if (diffMs <= 15_000L && (isGenericCallLabel(normB) || isGenericCallLabel(normA))) {
            return true
        }
        return false
    }

    private fun extractComparablePhone(raw: String): String {
        val digits = raw.filter { it.isDigit() }
        if (digits.length < 7) return ""
        return if (digits.length > 10) digits.takeLast(10) else digits
    }

    private fun isGenericCallLabel(lowerTitle: String): Boolean =
        lowerTitle == "incoming call" ||
            lowerTitle == "outgoing call" ||
            lowerTitle == "missed call" ||
            lowerTitle == "ongoing call" ||
            lowerTitle == "call" ||
            lowerTitle == "phone" ||
            lowerTitle == "unknown caller"

    private fun writeNullableString(writer: JsonWriter, name: String, cursor: Cursor, index: Int) {
        if (cursor.isNull(index)) {
            writer.name(name).nullValue()
        } else {
            writer.name(name).value(cursor.getString(index))
        }
    }

    private fun cursorToMap(cursor: Cursor): Map<String, Any?> {
        return mapOf(
            "id" to cursor.getLong(0),
            "notificationKey" to cursor.getStringOrNull(1),
            "packageName" to cursor.getString(2),
            "appName" to cursor.getString(3),
            "title" to cursor.getStringOrNull(4),
            "text" to cursor.getStringOrNull(5),
            "bigText" to cursor.getStringOrNull(6),
            "subText" to cursor.getStringOrNull(7),
            "summaryText" to cursor.getStringOrNull(8),
            "conversationTitle" to cursor.getStringOrNull(9),
            "category" to cursor.getStringOrNull(10),
            "channelId" to cursor.getStringOrNull(11),
            "postedAt" to cursor.getLong(12),
            "capturedAt" to cursor.getLong(13),
            "removedAt" to if (cursor.isNull(14)) null else cursor.getLong(14),
            "isOngoing" to (cursor.getInt(15) == 1),
            "isGroupSummary" to (cursor.getInt(16) == 1),
            "isStarred" to (cursor.getInt(17) == 1),
            "isDeletedNotice" to (cursor.getInt(18) == 1),
            "deletedOriginalText" to cursor.getStringOrNull(19),
            "imagePath" to cursor.getStringOrNull(20),
            "actionUri" to cursor.getStringOrNull(21),
        )
    }

    private fun Cursor.getStringOrNull(index: Int): String? =
        if (isNull(index)) null else getString(index)

    companion object {
        private const val DATABASE_NAME = "notistar.db"
        private const val DATABASE_VERSION = 9
        private const val TABLE_NOTIFICATIONS = "notifications"
        private const val TABLE_DELETED_CALL_KEYS = "deleted_call_keys"
        private const val TABLE_SCREEN_SESSIONS = "screen_sessions"
        private const val TABLE_SCREEN_UNLOCKS = "screen_unlocks"
        private const val TABLE_THREAD_SNAPSHOTS = "thread_snapshots"
        private const val COL_SNAPSHOT_JSON = "snapshot_json"
        private const val COL_UPDATED_AT = "updated_at"
        private const val COL_START_AT = "start_at"
        private const val COL_END_AT = "end_at"
        private const val COL_DURATION_MS = "duration_ms"
        private const val COL_UNLOCKED_AT = "unlocked_at"

        private const val COL_ID = "id"
        private const val COL_NOTIFICATION_KEY = "notification_key"
        private const val COL_PACKAGE_NAME = "package_name"
        private const val COL_APP_NAME = "app_name"
        private const val COL_TITLE = "title"
        private const val COL_TEXT = "text"
        private const val COL_BIG_TEXT = "big_text"
        private const val COL_SUB_TEXT = "sub_text"
        private const val COL_SUMMARY_TEXT = "summary_text"
        private const val COL_CONVERSATION_TITLE = "conversation_title"
        private const val COL_CATEGORY = "category"
        private const val COL_CHANNEL_ID = "channel_id"
        private const val COL_POSTED_AT = "posted_at"
        private const val COL_CAPTURED_AT = "captured_at"
        private const val COL_REMOVED_AT = "removed_at"
        private const val COL_IS_ONGOING = "is_ongoing"
        private const val COL_IS_GROUP_SUMMARY = "is_group_summary"
        private const val COL_IS_STARRED = "is_starred"
        private const val COL_CONTENT_HASH = "content_hash"
        private const val COL_IS_DELETED_NOTICE = "is_deleted_notice"
        private const val COL_DELETED_ORIGINAL_TEXT = "deleted_original_text"
        private const val COL_IMAGE_PATH = "image_path"
        private const val COL_ACTION_URI = "action_uri"

        @Volatile
        private var instance: NotificationDatabaseHelper? = null

        fun getInstance(context: Context): NotificationDatabaseHelper {
            return instance ?: synchronized(this) {
                instance ?: NotificationDatabaseHelper(context).also { instance = it }
            }
        }
    }
}
