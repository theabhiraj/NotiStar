# NotiStar — Design & UX Specification

## What NotiStar Is (Overview)

**NotiStar** is a personal, offline-first Android notification, call history, and deleted-message archive (`com.abhiraj.notistar`). It runs a native Android `NotificationListenerService` and `CallLog` sync locally in SQLite (`notistar.db`)—with zero cloud servers, accounts, or ads—and presents captured history in a refined 2-tab Material 3 UI.

---

## 1. Visual Design System (`lib/main.dart`)

- **Design Language:** Subtle, minimal editorial Material 3 (`useMaterial3: true`), adaptive `ThemeMode.system`, smooth `CupertinoPageTransitionsBuilder` page transitions, explicit `WidgetStateColor` chip contrast, and high-contrast ink tokens for both **Light** and **Dark** modes.
- **Color Palette:**
  - **Brand Accent:** `#3646D8` (Light primary / selected pills & switches) and `#6E7DFF` / `#4858EB` (Dark primary & active pills).
  - **Light Mode:** Canvas `#F7F8FA`, Cards & Bottom Nav `#FFFFFF` (`0.85px` `#E8EAF2` hairline border + `#0F172A @ 4%`, `20px` blur, `-4px` spread ambient shadow), Search & stat surfaces `#F0F2F8`, crisp dark ink `#111827` (`onSurface`) & neutral slate `#6B7280` (`onSurfaceVariant`), dark system status bar icons.
  - **Dark Mode:** Canvas `#0C0F16`, Cards / Sheets `#151924` (`0.85px` `#232838` border), Bottom Nav `#121621`, Search & stat surfaces `#1D2232`, crisp off-white ink `#F1F3F9` (`onSurface`) & `#8E96B0` (`onSurfaceVariant`), light system status bar icons.
  - **Semantic Status Colors:**
    - Green (`#E7F6EC` / `#1E7E45` light, `#142A1E` / `green.shade300` dark): `• Listening` pill, `Call` tag, `Ended` call pill, detail sheet highlight box.
    - Red / Rose (`#FDECEC` / `#B3261E` light, `#2B161A` / `red.shade200` dark): `Setup needed`, `Missed` / `Rejected` tags, `Deleted` tag, `Original deleted message:` callout.
    - Orange / Amber: `Paused` / `Rebinding` pills, `No answer` tag, Starred card border & star icon (`Colors.amber.shade600`).
- **Shapes & Spacing:** `20px` rounded cards (`16px` horizontal screen gutters, `15/13/12/13` card padding, `1.42` body line height), `20px` pill filter chips (`showCheckmark: false`), `24px` pill search bars, `24px` modal sheet top corners.

---

## 2. Information Architecture & Navigation

1. **Feed (`_tabIndex == 0`):** Top message search bar, streamlined quick filter strip (`All`, `Apps (N)`, `Calls`, `Today`, `Date`), day-grouped notification cards, and inline Apps directory with its own isolated app search. Starred notifications filter inline via the header star icon.
2. **Screen Time (`_tabIndex == 1`):** Permanent SQLite minute-by-minute archive (`screen_sessions`, `screen_unlocks` in `notistar.db`) synced from Android `UsageStatsManager` + NotiStar notification archive (`getNotificationCountsByPackage`): custom donut ring with daily goal progress, calendar date browser for any historical day, clickable **Unlocks / App Opens / Alerts** cards opening chronological timestamp logs, **Focus & Hourly Rhythm** (24h timeline, peak hour, Morning/Afternoon/Evening/Night split, longest session), sortable App Usage (`Time` | `Opens` | `Alerts`) with exact `From → To` session logs, per-app budgets, and optional **NotiStar App Guard** (`AccessibilityService` + `AppLimitBlockedActivity`) enforcement with strict-lock toggle.
3. **Feed Header (`AppBar`):** Bold `NotiStar` title on the left; `• Listening` status pill (`ServiceHealthSheet`), Starred quick-filter icon (`Icons.star_outline_rounded` / `Icons.star_rounded`), and Settings gear icon (`SettingsScreen`) in order on the right.
4. **Sheets & Routes:** `DateFilterSheet` (`Filter by Date` supporting single day, custom range, and quick presets), `NotificationDetailSheet`, `PersonCallHistorySheet`, `ServiceHealthSheet`, and `SettingsScreen`.
5. **Android Back Navigation & State Retention:**
   - System Back walks gracefully through in-app states: dismiss keyboard focus → switch `Screen Time` tab back to `Feed` → close `Apps` view back to Feed timeline → clear active search/filters (including Starred) back to clean Feed → from clean root Feed, invoke native `moveTaskToBack(true)` (`MainActivity.kt`) so the app backgrounds without destroying state.
   - `PageStorageKey` on Feed, Apps, and Screen Time lists plus silent lifecycle resume (`_refreshAll(silent: true)`) preserve active tab, filters, search text, and scroll position when leaving and returning to the app.

---

## 3. Core Screens & UX Flows

### A. Feed, Search & Merged Apps (`lib/screens/home_screen.dart`)
- **Top Pill Search Bar:** Soft tinted input (`#F0F2F8` light / `#1D2232` dark) with clear (`✕`) button. In Feed mode it searches messages; in Apps mode it filters the app list independently (`_appsSearchController`) so typing a contact/message query first and then picking an app via `Apps (N)` searches that query within the selected app seamlessly.
- **Native Query Engine (`NotificationDatabaseHelper.kt` & `lib/utils/search_matcher.dart`):** Multi-word `AND` matching across app, title, body, conversation title, and recovered deleted text (`deleted_original_text`), plus `"exact phrases"`, `-exclude` terms, and prefixes (`app:`, `from:`, `body:`, `deleted:`), guarded against stale async responses (`_feedRequestSeq`).
- **Streamlined Quick Filter Strip:**
  - `All` (highlighted only when no filters are active; tapping clears all filters & resets view) · `Apps (N)` (toggles inline Apps directory without touching the message query) · active app chip (`InputChip`, when filtered) · `Calls` · `Today` · `Date`.
  - Tapping an app from Apps view keeps message queries intact unless the query matched the app's name/package itself.
- **Day Section Headers:** Clean `Today` / `Yesterday` / date labels (`formatDayHeader`) without visual clutter.

### B. Date Filter Sheet (`lib/widgets/date_filter_sheet.dart`)
- Polished modal bottom sheet (`Filter by Date`) with quick presets (`Yesterday`, `Last 7 days`, `Last 30 days`), segmented **Single day** / **Custom range** toggle, interactive `From` / `To` endpoint cards in range mode, and a themed inline `CalendarDatePicker`.

### C. Notification Cards (`lib/widgets/notification_tile.dart`)
- Left `40px` `AppIconAvatar` (with small red dot on deleted notices), top metadata row (`AppName`, status tag, right-aligned time), bold `Title` + Star toggle, body preview (`maxLines: 2`), optional rose `Original deleted message:` box, and `Ended HH:mm • duration` badge.
- **Tap** opens `NotificationDetailSheet`; **Long-press** copies `Title\nBody` to clipboard (`'Copied to clipboard'`). Select-to-delete UI is intentionally omitted.

### D. Detail Sheet & Settings (`lib/widgets/notification_detail_sheet.dart`, `lib/screens/settings_screen.dart`)
- **Detail Sheet:** Header circular actions (`All from app`, `Mute/Unmute app`, `Star/Unstar`), tinted message highlight box with inline copy icon, optional `Recovered Deleted Message` box, icon-aligned metadata table, `Call history • Name` button (`PersonCallHistorySheet`), and `All from this app` button.
- **Settings:** Four grouped cards (**Local Archive Stats**, **Background & Capture**, **Apps & Local Backup**, and **About** `NotiStar v1.0.0`).
