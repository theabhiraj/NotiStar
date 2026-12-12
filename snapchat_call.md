# Snapchat & VoIP Call Time Tracking

## Short Answer
**Yes** — NotiStar can track and show exact **start time, end time, and call duration** for Snapchat calls (as well as other VoIP calls like WhatsApp, Instagram, Discord, and Telegram) by upgrading how NotiStar handles live ongoing call notifications.

---

## Why Snapchat Calls Don't Show Time Right Now

1. **VoIP calls are not in Android's Phone Call Log:**
   Regular cellular calls get exact start times and durations from Android's system `CallLog`. Snapchat calls are internet (VoIP) calls, so Android never writes them to `CallLog`. NotiStar has to calculate their duration strictly from Snapchat's notifications.

2. **Duration is only shown *after* `onNotificationRemoved` fires:**
   In `NotificationRecord.callDurationMs` (`lib/models/notification_models.dart`), NotiStar requires both `isOngoing == true` **and** `removedAt != null`. While you are still on the call, or whenever Android doesn't deliver a clean removal for that exact row, the card shows no time badge at all.

3. **Updated / re-posted call notifications leave the original card stuck open:**
   During a call, Snapchat often transitions or updates the notification (`"Calling..."` → `"Ongoing call"` → audio/speaker status or timer updates). Currently:
   - Each update can create a separate row in SQLite or leave an earlier row behind.
   - `markNotificationRemoved` (`NotificationDatabaseHelper.kt`) only closes **1** matching row (`LIMIT 1`), so any earlier `"Ongoing call"` card stays with `removedAt == null` and never gets a duration.

4. **Missed hang-up if the listener briefly reconnects:**
   If the call ends while Android reconnects `NotistarListenerService`, `onNotificationRemoved` is missed. `onListenerConnected` currently scans active notifications, but never closes open `isOngoing` calls in SQLite that are no longer active in the status bar.

5. **Built-in Android call timer (`chronometer`) isn't used:**
   Android ongoing call notifications usually carry the exact call-answered timestamp in `notification.when` (along with `EXTRA_SHOW_CHRONOMETER = true`), which NotiStar does not read yet.

---

## Solution (In Easy Terms)

### 1. Capture the Real Call Start Time
- In `NotistarListenerService.kt`, when a call notification has `EXTRA_SHOW_CHRONOMETER = true` (or `CATEGORY_CALL` + `isOngoing`), read `notification.when` as the call start timestamp (falling back to `capturedAt` if missing).
- When a notification transitions from `"Ringing / Calling"` → `"Ongoing call"` under the same `notificationKey`, update the existing record's start time to the moment the call was answered rather than keeping the ringing start time or creating a second card.

### 2. Keep One Clean Card Per Call While It Updates
- Instead of inserting duplicate rows every time Snapchat refreshes mute/speaker/timer text during the same ongoing call (`isCall && isOngoing`), update the active open row (`removedAt IS NULL`) for that `notificationKey` (and Snapchat caller) in place.
- Ignore noisy 1-second timer text ticks on ongoing calls, or merge them cleanly into the single active row.

### 3. Detect Call End Reliably (Even If Listener Reconnected)
- **Normal hang-up:** When `onNotificationRemoved` fires for a call's `notificationKey`, close **all** open rows for that `notificationKey` (`removedAt = now`) and emit `notification_removed` so the UI shows the duration immediately.
- **Missed removal safeguard:** Whenever `onListenerConnected` runs (or when NotiStar opens), check active status bar notifications (`activeNotifications`). Any ongoing call in SQLite (`category = 'call' AND isOngoing = 1 AND removedAt IS NULL`) whose key is no longer active is closed automatically (with a conservative fallback like `"Call ended"` if exact hang-up timestamp wasn't observed live, or `lastSeenAt` recorded while the call was still active).
- **Explicit ended text:** If Snapchat replaces `"Ongoing call"` with `"Call ended"` / `"Video call ended"`, treat that transition as the call ending (`removedAt = capturedAt`) instead of an unclosed call.

### 4. Show Live & Completed Call Times in the UI
- **While the call is still ongoing (`removedAt == null`):** Show a live status pill on the card such as **`Live • Started 9:30 PM`** (and optional live elapsed timer `In call • 4m 12s` on Feed/Detail).
- **After the call ends (`removedAt != null`):** Show **`Ended 9:42 PM • 12m 15s`** on the card pill and full `Started` / `Ended` / `Duration` details inside `NotificationDetailSheet`.

---

## What We Will Change Later (When Ready)
- `android/app/src/main/kotlin/com/abhiraj/notistar/NotistarListenerService.kt` (read `when` / `EXTRA_SHOW_CHRONOMETER`, detect `"Call ended"`, and reconcile open ongoing calls against `activeNotifications` on connect)
- `android/app/src/main/kotlin/com/abhiraj/notistar/NotificationDatabaseHelper.kt` (update active ongoing call rows in-place instead of splitting rows, close all open rows on removal, and record last-seen time)
- `lib/models/notification_models.dart`, `lib/widgets/notification_tile.dart`, and `lib/widgets/notification_detail_sheet.dart` (display live ongoing start/elapsed pill and final duration cleanly)
