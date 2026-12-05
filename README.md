# NotiStar

**NotiStar** is a personal, 100% offline-first Android notification and call history archiver built with Flutter and native Android Kotlin.

All notifications and call records are stored locally in an on-device SQLite database (`notistar.db`)—with zero cloud servers, zero accounts, and zero telemetry.

## Features

- **Persistent Background Capture (Even When App Is Closed)**
  - Uses an OS-bound `NotificationListenerService` (`NotistarListenerService`) that writes directly to local SQLite in native Kotlin without requiring the Flutter UI engine to stay alive.
  - Includes an optional silent `START_STICKY` foreground keep-alive service (`NotistarKeepAliveService`) and boot/unlock receiver (`BootAndRestartReceiver`) to resist aggressive OEM background killers.
  - Captures full expanded messages (`EXTRA_BIG_TEXT`, `MessagingStyle` `EXTRA_MESSAGES` with sender names, `InboxStyle` `EXTRA_TEXT_LINES`), `CallStyle` caller names, channels, categories, and dismissal timestamps.

- **Deleted Message Detection (WhatsApp / Telegram / Messaging Apps)**
  - Detects `"This message was deleted"`, `"Message was deleted"`, `"You deleted this message"`, `"Unsent a message"`, and silent line removals from active unread notifications.
  - Recovers and highlights the previously saved message text directly on the Feed card, inside the detail sheet, and under the **Deleted** quick filter chip.

- **Phone & App Call History**
  - Integrates with Android's `CallLog.Calls` (`CallLogSyncHelper`, `ContentObserver`, and `PhoneCallReceiver`) when Call Log permission is granted to record incoming answered, outgoing answered (with exact talk duration), outgoing unanswered (`No answer`), missed (including call-waiting), and rejected calls.
  - Keeps archived call records in NotiStar even if deleted from the phone's system Recents list.
  - **Person Call History**: Open any call notification and tap **Call history • \<Name\>** to see every call with that contact/number plus total, answered, missed, and talk-time stats.
  - Accurately distinguishes missed/ringing notifications (such as Snapchat or WhatsApp missed calls) so unanswered calls never show fake answered durations.

- **Clean Personal Organization & Search**
  - **Feed**: Search messages, titles, or apps; quick-filter by **All**, **Pick app**, **Calls**, **Deleted**, **System UI**, **Today**, or any calendar **Date**.
  - **Starred**: Pin important notifications and search within starred entries.
  - **Apps**: Per-app notification counts, last activity time, and live app search.
  - **Selection-Based Deletion**: Long-press any card (or tap the checklist button) to select individual or all visible items for deletion.

- **Muted Apps (Quiet Background Archiving)**
  - Muting an app hides both its existing and future notifications from **Feed**, **Starred**, **Apps**, **Pick app**, and main stats while continuing to archive them quietly in the background.
  - View, search, star, delete, or unmute hidden notifications exclusively inside **Settings > Muted apps**.

- **Local JSON Backup & Restore**
  - Export your entire local archive to a JSON file via Android's Storage Access Framework (`ACTION_CREATE_DOCUMENT`) and restore backups (`ACTION_OPEN_DOCUMENT`) without creating duplicates.

## Architecture

- **Android Native (`android/app/src/main/kotlin/com/abhiraj/notistar/`)**
  - `NotistarListenerService.kt` — `NotificationListenerService` + `CallLog` `ContentObserver` + package canonicalization
  - `NotificationDatabaseHelper.kt` — Thread-safe SQLite (`WAL`) storage, deleted-message detection, call-log upsert, and streaming JSON export/restore
  - `CallLogSyncHelper.kt` & `PhoneCallReceiver.kt` — Cellular call history sync on call end & observer events
  - `NotistarKeepAliveService.kt` & `BootAndRestartReceiver.kt` — Persistent foreground service and boot/unlock rebind
  - `NotistarPrefs.kt`, `NotistarEventBus.kt`, `MainActivity.kt` — Preferences, live `EventChannel` bus, and `MethodChannel` bridge
- **Flutter UI (`lib/`)**
  - `main.dart` — Light & dark Material 3 themes
  - `screens/home_screen.dart` — Feed, Starred, Apps, Settings, selection mode, and muted-app management
  - `widgets/` — `NotificationTile`, `NotificationDetailSheet`, `PersonCallHistorySheet`, `ServiceHealthSheet`, `AppIconAvatar`
  - `models/notification_models.dart`, `services/notistar_bridge.dart`, `utils/formatters.dart`

## Getting Started

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --release
```

### Recommended Android Permissions on First Launch
1. **Notification Access** — Required so Android delivers notifications to NotiStar (on Android 12+, verify **Ongoing** notifications are enabled under *Allowed Notification Types* in the Health Checklist).
2. **Battery Optimization -> Unrestricted** — Prevents Android/OEMs from sleeping NotiStar in the background.
3. **Call Log Access** — Recommended for recording unanswered outgoing calls, call-waiting missed calls, and exact call durations.
