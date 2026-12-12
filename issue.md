# NotiStar Known Issues & Resolutions

This document replaces the previous resolved log and tracks the newly identified issues and their solutions.

---

## 1. App Guard Silently Stops Blocking When Usage Data Access Is Disabled
- **Locations:** `android/app/src/main/kotlin/com/abhiraj/notistar/NotistarAppBlockerService.kt`, `ScreenTimeHelper.kt`, `lib/screens/app_limits_screen.dart`
- **Problem:** App Guard relies on `ScreenTimeHelper.getTodayUsageByPackageMap`, which returns `emptyMap()` if `Usage Data Access` (`PACKAGE_USAGE_STATS`) is revoked or not yet granted. `AppLimitsScreen` (`APP GUARD ENFORCEMENT`) only checked Accessibility (`appBlockerEnabled`) and gave no indication or shortcut when `usageAccessGranted` was `false`.
- **Solution:** Surface Usage Access readiness right inside `AppLimitsScreen` (alongside Accessibility) with an inline `Grant Usage Access` banner/action when `!_report.usageAccessGranted`, and notify from `NotistarAppBlockerService` / keep status synced cleanly on resume.

## 2. Possible Dual Entries for a Single Phone Call (Dialer Notification + Call Log)
- **Locations:** `android/app/src/main/kotlin/com/abhiraj/notistar/CallLogSyncHelper.kt`, `NotistarListenerService.kt`, `NotificationDatabaseHelper.kt`
- **Problem:** Real-time Dialer notifications (`0|<dialer>|...`) and `CallLogSyncHelper` records (`call_log_<id>_<dateMs>`) have different `notificationKey` formats and different `contentHash` inputs. When `READ_CALL_LOG` is granted and the Dialer app also posts a notification for the same call (such as a missed call), both entries can appear in Feed / Calls.
- **Solution:** In `NotificationDatabaseHelper.upsertCallLogEntry`, check for a matching non-`call_log_%` Dialer/Call notification near `postedAt` (within ±120s for the same person/number or dialer package) and upgrade/merge that live notification row in-place into the authoritative `call_log_<id>_<dateMs>` record (emitting an update instead of creating a duplicate card), while keeping call duration & answered/unanswered status accurate.

## 3. SAF JSON Export/Import Pending Callback Lost If `MainActivity` Recreates
- **Locations:** `android/app/src/main/kotlin/com/abhiraj/notistar/MainActivity.kt` (`handleMethodCall`, `onActivityResult`), `lib/screens/settings_screen.dart`
- **Problem:** `pendingExportResult`, `pendingExportFile`, `exportCountCache`, and `pendingImportResult` are stored only in `MainActivity` instance fields. If Android destroys/recreates `MainActivity` under low-RAM conditions while the SAF system file picker is open, the pending `MethodChannel.Result` callback is lost.
- **Solution:** Replace `startActivityForResult` + Activity instance fields with AndroidX/Flutter `ActivityResult` (`ComponentActivity` / `ActivityResultLauncher` where available, or clean lifecycle-safe `onSaveInstanceState` / staged `pending_backup` temp file + `NotistarEventBus` fallback completion + orphan temp cleanup) AND guard duplicate/stuck requests cleanly so an Activity recreation while the picker is open recovers gracefully instead of hanging or losing temp files.

## 4. Live `notification_updated` Does Not Refresh App Summary Counts or Archive Stats
- **Location:** `lib/screens/home_screen.dart` (`_handleLiveNotificationUpdated`)
- **Problem:** `_handleLiveNotificationUpdated` re-evaluates `_matchesCurrentFilters` and updates `_notifications` and `_matchingCount`, but unlike `_handleLiveNotificationAdded`, it does not refresh `_appSummaries` or `_stats` when an updated notification changes visibility or metadata.
- **Solution:** Trigger `_loadApps()` and `_refreshStats()` cleanly inside `_handleLiveNotificationUpdated` when the updated record changes match visibility or `isOngoing` state.

## 5. Non-Blocking Gradle AGP 9 & Android Deprecation Warnings
- **Locations:** `android/gradle.properties`, `android/app/build.gradle.kts`, `AppLimitBlockedActivity.kt`, `ScreenTimeHelper.kt`
- **Problem:** `compileDebugKotlin` logs AGP 9 deprecation hints (`android.builtInKotlin=false`, `android.newDsl=false`, `org.jetbrains.kotlin.android` plugin) plus Java deprecation warnings on `AppLimitBlockedActivity` (`statusBarColor`, `navigationBarColor`, `SYSTEM_UI_FLAG_LIGHT_STATUS_BAR`) and `ScreenTimeHelper.isUsageAccessGranted` (`unsafeCheckOpNoThrow`).
- **Solution:** Replace deprecated status-bar/navigation-bar color APIs cleanly in `AppLimitBlockedActivity` (edge-to-edge / API 35-safe window handling on `R+` and clean pre-R fallback), scope `@Suppress("DEPRECATION")` cleanly on `unsafeCheckOpNoThrow` / pre-R APIs, and review Gradle Kotlin config so Kotlin compiles cleanly with zero source warnings.
