package com.abhiraj.notistar

import android.app.Notification
import android.app.Person
import android.content.ContentValues
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.ImageDecoder
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.Drawable
import android.graphics.drawable.Icon
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.Parcelable
import android.provider.MediaStore
import android.service.notification.StatusBarNotification
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.security.MessageDigest
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.atomic.AtomicLong

object NotificationImageHelper {

    private const val DIR_NAME = "notif_images"
    private const val MAX_DIM_PX = 1080
    private val seq = AtomicLong(0L)

    data class ExtractedMedia(
        val bytes: ByteArray,
        val sha256: String,
    )

    fun extractNotificationImage(
        context: Context,
        sbn: StatusBarNotification,
        notification: Notification,
        extras: Bundle,
        title: String?,
        text: String?,
        isMediaPlayback: Boolean = false,
        mediaArtBitmap: Bitmap? = null,
    ): ExtractedMedia? {
        val hasMessagingStyle = hasMessagingStyleExtras(extras)
        val allowFallback = !hasMessagingStyle || isMediaOrStickerText("${title.orEmpty()} ${text.orEmpty()}")
        val avatarHashes = if (hasMessagingStyle) {
            extractPersonAvatarHashes(context, extras)
        } else {
            emptySet()
        }
        return extractMediaForMessage(
            context = context,
            sbn = sbn,
            notification = notification,
            extras = extras,
            title = title,
            text = text,
            messageUri = null,
            messageMimeType = null,
            allowMessagingFallback = allowFallback,
            hasMessagingStyle = hasMessagingStyle,
            avatarHashes = avatarHashes,
            isMediaPlayback = isMediaPlayback,
            mediaArtBitmap = mediaArtBitmap,
        )
    }

    fun extractMediaForMessage(
        context: Context,
        sbn: StatusBarNotification,
        notification: Notification,
        extras: Bundle,
        title: String?,
        text: String?,
        messageUri: Uri?,
        messageMimeType: String?,
        allowMessagingFallback: Boolean,
        hasMessagingStyle: Boolean,
        avatarHashes: Set<String> = emptySet(),
        isMediaPlayback: Boolean = false,
        mediaArtBitmap: Bitmap? = null,
    ): ExtractedMedia? {
        // 1. Explicit per-message Media URI (auto-downloaded WhatsApp/Telegram photos & WebP stickers)
        if (messageUri != null) {
            val mime = messageMimeType?.lowercase()?.takeIf { it.isNotBlank() }
                ?: runCatching { context.contentResolver.getType(messageUri)?.lowercase() }.getOrNull().orEmpty()
            if (mime.isEmpty() || mime.startsWith("image/")) {
                decodeUriToWebp(context, messageUri)?.let { return it }
            }
        }

        if (!allowMessagingFallback) {
            return null
        }

        // 2. Rich BigPicture notifications (Google Photos, shopping, news, expanded photos/stickers)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val picIcon = getParcelableCompat(extras, Notification.EXTRA_PICTURE_ICON, Icon::class.java)
            if (picIcon != null) {
                encodeIcon(context, picIcon)?.let { return it }
            }
        }

        @Suppress("DEPRECATION")
        val bigPicture = getParcelableCompat(extras, Notification.EXTRA_PICTURE, Bitmap::class.java)
        if (bigPicture != null && !bigPicture.isRecycled) {
            encodeBitmap(bigPicture)?.let { return it }
        }

        if (isMediaPlayback && mediaArtBitmap != null && !mediaArtBitmap.isRecycled) {
            encodeBitmap(mediaArtBitmap)?.let { return it }
        }

        // 3. Single non-MessagingStyle or standalone MessagingStyle URI fallback
        if (!hasMessagingStyle) {
            extractMessagingMediaBytes(context, extras)?.let { return it }
        }

        // 4. Expanded large icon (used by some rich notifications & stickers)
        val largeIconBig = getParcelableCompat(extras, Notification.EXTRA_LARGE_ICON_BIG, Icon::class.java)
            ?: getParcelableCompat(extras, Notification.EXTRA_LARGE_ICON_BIG, Bitmap::class.java)
        when (largeIconBig) {
            is Icon -> encodeIcon(context, largeIconBig)?.let {
                if (!avatarHashes.contains(it.sha256)) return it
            }
            is Bitmap -> if (!largeIconBig.isRecycled) {
                encodeBitmap(largeIconBig)?.let {
                    if (!avatarHashes.contains(it.sha256)) return it
                }
            }
        }

        // 5. Fallback to notification largeIcon:
        //    - Google Photos always uses rich thumbnail in largeIcon.
        //    - Non-MessagingStyle notifications can use largeIcon for media hints.
        //    - In MessagingStyle chat apps (e.g. WhatsApp/Instagram), use largeIcon when it's not
        //      the sender's contact avatar for stickers, reels/videos/posts/stories, or whenever an
        //      explicit messageUri was attached on the notification (e.g. Instagram URI fallback).
        val pkg = sbn.packageName?.lowercase().orEmpty()
        val combined = "${title.orEmpty()} ${text.orEmpty()}".lowercase()
        val isStickerText = combined.contains("sticker")
        val isRichSocialMediaText = isStickerText ||
            combined.contains("reel") ||
            combined.contains("video") ||
            combined.contains("post") ||
            combined.contains("story") ||
            combined.contains("clip")
        val isGeneralMediaHint = pkg == "com.google.android.apps.photos" ||
            isRichSocialMediaText ||
            combined.contains("gif") ||
            combined.contains("📷") ||
            combined.contains("🖼") ||
            combined.contains("sent a photo") ||
            combined.contains("sent an image") ||
            combined.contains("shared a photo")

        val allowLargeIcon = pkg == "com.google.android.apps.photos" ||
            isMediaPlayback ||
            (!hasMessagingStyle && isGeneralMediaHint) ||
            (hasMessagingStyle && (isRichSocialMediaText || messageUri != null))

        if (allowLargeIcon && Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            val largeIcon = notification.getLargeIcon()
            if (largeIcon != null) {
                encodeIcon(context, largeIcon)?.let { encoded ->
                    if (!avatarHashes.contains(encoded.sha256)) {
                        return encoded
                    }
                }
            }
        }

        return null
    }

    fun extractPersonAvatarHashes(context: Context, extras: Bundle): Set<String> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) return emptySet()
        val hashes = LinkedHashSet<String>()
        val parcelables: Array<Parcelable>? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            extras.getParcelableArray(Notification.EXTRA_MESSAGES, Parcelable::class.java)
        } else {
            @Suppress("DEPRECATION")
            extras.getParcelableArray(Notification.EXTRA_MESSAGES)
        }
        if (!parcelables.isNullOrEmpty()) {
            for (item in parcelables) {
                val bundle = item as? Bundle ?: continue
                val person = getParcelableCompat(bundle, "sender_person", Person::class.java) ?: continue
                val icon = person.icon ?: continue
                encodeIcon(context, icon)?.let { hashes.add(it.sha256) }
            }
        }
        val people: ArrayList<Person>? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            extras.getParcelableArrayList(Notification.EXTRA_PEOPLE_LIST, Person::class.java)
        } else {
            @Suppress("DEPRECATION")
            extras.getParcelableArrayList(Notification.EXTRA_PEOPLE_LIST)
        }
        if (!people.isNullOrEmpty()) {
            for (person in people) {
                val icon = person.icon ?: continue
                encodeIcon(context, icon)?.let { hashes.add(it.sha256) }
            }
        }
        return hashes
    }

    private fun hasMessagingStyleExtras(extras: Bundle): Boolean {
        val template = extras.getString("android.template").orEmpty()
        if (template.contains("MessagingStyle", ignoreCase = true)) return true
        return extras.containsKey(Notification.EXTRA_MESSAGES)
    }

    private fun isMediaOrStickerText(combinedText: String): Boolean {
        val lower = combinedText.lowercase()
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

    fun persistImageBytes(context: Context, media: ExtractedMedia): String? {
        return try {
            val dir = File(context.applicationContext.filesDir, DIR_NAME)
            if (!dir.exists() && !dir.mkdirs()) return null
            val prefix = media.sha256.take(12)
            val file = File(dir, "img_${System.currentTimeMillis()}_${seq.incrementAndGet()}_$prefix.webp")
            FileOutputStream(file).use { out ->
                out.write(media.bytes)
            }
            file.absolutePath
        } catch (_: Exception) {
            null
        }
    }

    fun saveImageToPublicPictures(context: Context, imagePath: String): String? {
        val srcFile = File(imagePath.trim())
        if (!srcFile.exists() || !srcFile.isFile) return null

        val bitmap = BitmapFactory.decodeFile(srcFile.absolutePath) ?: return null
        val pngBytes = try {
            val baos = ByteArrayOutputStream()
            if (!bitmap.compress(Bitmap.CompressFormat.PNG, 100, baos)) return null
            baos.toByteArray()
        } finally {
            if (!bitmap.isRecycled) {
                bitmap.recycle()
            }
        }
        if (pngBytes.isEmpty()) return null

        val stamp = SimpleDateFormat("yyyyMMdd_HHmmss", Locale.US).format(Date())
        val displayName = "NotiStar_${stamp}_${seq.incrementAndGet()}.png"

        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = context.contentResolver
            val values = ContentValues().apply {
                put(MediaStore.Images.Media.DISPLAY_NAME, displayName)
                put(MediaStore.Images.Media.MIME_TYPE, "image/png")
                put(
                    MediaStore.Images.Media.RELATIVE_PATH,
                    "${Environment.DIRECTORY_PICTURES}/NotiStar"
                )
                put(MediaStore.Images.Media.IS_PENDING, 1)
            }
            val collection = MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
            val uri = resolver.insert(collection, values) ?: return null
            try {
                resolver.openOutputStream(uri)?.use { out ->
                    out.write(pngBytes)
                    out.flush()
                } ?: run {
                    resolver.delete(uri, null, null)
                    return null
                }
                val done = ContentValues().apply {
                    put(MediaStore.Images.Media.IS_PENDING, 0)
                }
                resolver.update(uri, done, null, null)
                "Pictures/NotiStar/$displayName"
            } catch (e: Exception) {
                try {
                    resolver.delete(uri, null, null)
                } catch (_: Exception) {
                }
                null
            }
        } else {
            @Suppress("DEPRECATION")
            val picturesRoot =
                Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES)
            val destDir = File(picturesRoot, "NotiStar")
            if (!destDir.exists() && !destDir.mkdirs()) return null
            val destFile = File(destDir, displayName)
            FileOutputStream(destFile).use { out ->
                out.write(pngBytes)
                out.flush()
            }
            MediaScannerConnection.scanFile(
                context.applicationContext,
                arrayOf(destFile.absolutePath),
                arrayOf("image/png"),
                null
            )
            "Pictures/NotiStar/$displayName"
        }
    }

    fun getImagesDir(context: Context): File =
        File(context.applicationContext.filesDir, DIR_NAME)

    fun getImagesStorageStats(context: Context): Pair<Long, Int> {
        val dir = getImagesDir(context)
        if (!dir.exists() || !dir.isDirectory) return 0L to 0
        val files = dir.listFiles() ?: return 0L to 0
        var totalBytes = 0L
        var count = 0
        for (f in files) {
            if (f.isFile) {
                totalBytes += f.length()
                count++
            }
        }
        return totalBytes to count
    }

    fun clearAllImages(context: Context): Pair<Long, Int> {
        val dir = getImagesDir(context)
        if (!dir.exists() || !dir.isDirectory) return 0L to 0
        val files = dir.listFiles() ?: return 0L to 0
        var freedBytes = 0L
        var removedCount = 0
        for (f in files) {
            if (f.isFile) {
                val len = f.length()
                if (f.delete()) {
                    freedBytes += len
                    removedCount++
                }
            }
        }
        return freedBytes to removedCount
    }

    fun deleteFileQuietly(path: String?) {
        if (path.isNullOrBlank()) return
        try {
            val f = File(path)
            if (f.exists() && f.isFile) {
                f.delete()
            }
        } catch (_: Exception) {
        }
    }

    private fun extractMessagingMediaBytes(context: Context, extras: Bundle): ExtractedMedia? {
        val parcelables: Array<Parcelable>? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            extras.getParcelableArray(Notification.EXTRA_MESSAGES, Parcelable::class.java)
        } else {
            @Suppress("DEPRECATION")
            extras.getParcelableArray(Notification.EXTRA_MESSAGES)
        }
        if (parcelables.isNullOrEmpty()) return null

        for (i in parcelables.indices.reversed()) {
            val bundle = parcelables[i] as? Bundle ?: continue
            val mimeType = bundle.getString("type")?.lowercase().orEmpty()
            val uri = getParcelableCompat(bundle, "uri", Uri::class.java) ?: continue
            if (mimeType.isNotEmpty() && !mimeType.startsWith("image/")) continue
            decodeUriToWebp(context, uri)?.let { return it }
        }
        return null
    }

    private fun decodeUriToWebp(context: Context, uri: Uri): ExtractedMedia? {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            try {
                val source = ImageDecoder.createSource(context.contentResolver, uri)
                val bitmap = ImageDecoder.decodeBitmap(source) { decoder, info, _ ->
                    decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                    val w = info.size.width
                    val h = info.size.height
                    if (w > MAX_DIM_PX || h > MAX_DIM_PX) {
                        val ratio = minOf(MAX_DIM_PX.toFloat() / w, MAX_DIM_PX.toFloat() / h)
                        decoder.setTargetSize(
                            (w * ratio).toInt().coerceAtLeast(1),
                            (h * ratio).toInt().coerceAtLeast(1),
                        )
                    }
                }
                return try {
                    encodeBitmap(bitmap)
                } finally {
                    if (!bitmap.isRecycled) bitmap.recycle()
                }
            } catch (_: Exception) {
                // Fall back to BitmapFactory below
            }
        }
        return try {
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            context.contentResolver.openInputStream(uri)?.use { input ->
                BitmapFactory.decodeStream(input, null, bounds)
            }
            if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null

            var sampleSize = 1
            while ((bounds.outWidth / sampleSize) > MAX_DIM_PX * 2 ||
                (bounds.outHeight / sampleSize) > MAX_DIM_PX * 2
            ) {
                sampleSize *= 2
            }
            val opts = BitmapFactory.Options().apply { inSampleSize = sampleSize }
            val decoded = context.contentResolver.openInputStream(uri)?.use { input ->
                BitmapFactory.decodeStream(input, null, opts)
            } ?: return null
            try {
                encodeBitmap(decoded)
            } finally {
                if (!decoded.isRecycled) decoded.recycle()
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun encodeIcon(context: Context, icon: Icon): ExtractedMedia? {
        return try {
            val drawable = icon.loadDrawable(context) ?: return null
            val bitmap = drawableToBitmap(drawable) ?: return null
            try {
                encodeBitmap(bitmap)
            } finally {
                if (drawable !is BitmapDrawable && !bitmap.isRecycled) {
                    bitmap.recycle()
                }
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun drawableToBitmap(drawable: Drawable): Bitmap? {
        if (drawable is BitmapDrawable) {
            val src = drawable.bitmap
            if (src != null && !src.isRecycled && src.width > 0 && src.height > 0) {
                return src
            }
        }
        val w = drawable.intrinsicWidth.takeIf { it > 0 }?.coerceAtMost(MAX_DIM_PX) ?: 256
        val h = drawable.intrinsicHeight.takeIf { it > 0 }?.coerceAtMost(MAX_DIM_PX) ?: 256
        val bitmap = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        drawable.setBounds(0, 0, canvas.width, canvas.height)
        drawable.draw(canvas)
        return bitmap
    }

    private fun encodeBitmap(source: Bitmap): ExtractedMedia? {
        if (source.isRecycled || source.width <= 0 || source.height <= 0) return null
        val w = source.width
        val h = source.height
        val scaled: Bitmap
        val createdScaled: Boolean
        if (w > MAX_DIM_PX || h > MAX_DIM_PX) {
            val ratio = minOf(MAX_DIM_PX.toFloat() / w, MAX_DIM_PX.toFloat() / h)
            val nw = (w * ratio).toInt().coerceAtLeast(1)
            val nh = (h * ratio).toInt().coerceAtLeast(1)
            scaled = Bitmap.createScaledBitmap(source, nw, nh, true)
            createdScaled = true
        } else {
            scaled = source
            createdScaled = false
        }

        return try {
            val baos = ByteArrayOutputStream()
            val format = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                Bitmap.CompressFormat.WEBP_LOSSY
            } else {
                @Suppress("DEPRECATION")
                Bitmap.CompressFormat.WEBP
            }
            if (!scaled.compress(format, 82, baos)) return null
            val bytes = baos.toByteArray()
            if (bytes.isEmpty()) return null
            val hash = MessageDigest.getInstance("SHA-256")
                .digest(bytes)
                .joinToString("") { "%02x".format(it) }
            ExtractedMedia(bytes = bytes, sha256 = hash)
        } finally {
            if (createdScaled && scaled !== source && !scaled.isRecycled) {
                scaled.recycle()
            }
        }
    }

    private fun <T : Parcelable> getParcelableCompat(
        bundle: Bundle,
        key: String,
        clazz: Class<T>,
    ): T? {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                bundle.getParcelable(key, clazz)
            } else {
                @Suppress("DEPRECATION")
                bundle.getParcelable(key) as? T
            }
        } catch (_: Exception) {
            null
        }
    }
}
