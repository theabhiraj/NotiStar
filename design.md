# NotiStar — Design & UX Specification

## What NotiStar Is (Overview)

**NotiStar** (`com.abhiraj.notistar`) is a 100% offline, private Android archive for notifications, recovered deleted messages, phone/app calls, and minute-by-minute screen usage. Everything runs locally in SQLite (`notistar.db`) via native Android services—with zero cloud servers, accounts, or ads—and presents captured data in a 2-tab Material 3 interface supporting both **Tactile Light** and **Obsidian Dark Glass** editions.

---

## 1. Visual Design System (`lib/theme/notistar_theme.dart`, `lib/main.dart`)

- **Dual Theme Architecture:** Driven by `NotiStarColors` (`ThemeExtension`) and persisted `themeMode` (`system`, `light`, `dark`).
  - **Tactile Light:** Warm off-white canvas (`#F6F7FA`), elevated white cards (`#FFFFFF`), `1px` `#E6E8F0` hairlines, soft ambient shadow (`#0F172A @ 4%`, `20px` blur, `0,6` offset), cobalt accent (`#3646D8` → `#4F5FF0`), subtle input fill (`#EFF1F6`), and crisp dark inks (`#111827` / `#64748B`).
  - **Obsidian Dark Glass:** Deep slate canvas (`#090D14`), translucent dark cards (`rgba(21,27,38,0.82)`), elevated sheet/dock surface (`#161E2B`), `1px` translucent borders (`rgba(255,255,255,0.10)`), luminous cyan/indigo accents (`#38BDF8` / `#6366F1` / `#3B5BDB`), subtle glow aura (`rgba(56,189,248,0.35)`), and high-contrast light inks (`#F3F6FC` / `#94A3B8`).
  - **Semantic Status Tokens:**
    - **Listening / Safe:** `#E7F6EC` / `#16794A` / `#BCE6CC` (Light) · `rgba(34,197,94,0.14)` / `#4ADE80` / `rgba(74,222,128,0.40)` (Dark).
    - **Deleted / Alert:** `#FDECEC` / `#DC2626` / `#F8C4C4` (Light) · `rgba(239,68,68,0.16)` / `#F87171` / `rgba(248,113,113,0.45)` (Dark).
    - **Starred / Highlight:** `#FFFBEB` / `#D97706` / `#F59E0B` (Light) · `rgba(245,158,11,0.10)` / `#FBBF24` / `rgba(251,191,36,0.55)` (Dark).
- **Typography & Geometry:** `FontFeature.tabularFigures()` on metrics/timestamps; `20px` cards, `24px` Screen Time hero card, `28px` top-rounded sheets, `32px` floating dock pill, `999px` search bar & filter pills; `96px` bottom scroll clearance above the floating dock.

---

## 2. Entry Gate, App Bar & Floating Navigation Dock

1. **Mandatory Onboarding Gate (`lib/widgets/onboarding_gate.dart`):** Requires `Notification Access` (with Android 13–17 Restricted Settings 3-step guide + `Open App Info`) alongside 1-tap `Unrestricted Battery`, `Call History`, and Android 13+ `Keep-Alive Indicator` rows before entering Feed.
2. **Top App Bar (`lib/screens/home_screen.dart`):** Left `NotiStar` wordmark (`22px`, `w800`); right actions (`8px` gap) with read-only `• Listening` status pill, `36px` circular **Starred** button, and `36px` circular **Settings** button.
3. **Floating Frosted-Glass Two-Tab Dock (`_FloatingBottomDock`):** Centered `62px`-tall `BackdropFilter(sigmaX: 18, sigmaY: 18)` capsule (`32px` radius) switching between **Feed** (`Icons.inbox_*`) and **Screen Time** (`Icons.donut_large_*`) with an active top accent bar, colored icon/label, and `4px` bottom indicator dot.
4. **Back Navigation:** Keyboard focus → switch `Screen Time` to `Feed` → close `Apps` view (when not default) → reset non-default query/filters back to configured **Default feed filter** → `moveTaskToBack(true)` to background while retaining state.

---

## 3. Core Screens & Modals

- **Screen 01 — Notification Feed (`lib/screens/home_screen.dart`, `lib/widgets/notification_tile.dart`):**
  - `46px` pill search bar (`Search notifications, apps, deleted...`) with syntax tips sheet (`app:`, `from:`, `deleted:`, `"phrase"`, `-exclude`) and isolated search inside `Apps (N)`.
  - Quick filter strip (`34px` pills): Base order `All` · `No ongoing` · `Apps (N)` · `Calls` · `Today`, dynamically placing the configured default filter **first** with the active accent dot (`•`), followed by the remaining chips, `[Active App]`, and `Date` (`DateFilterSheet`).
  - Uppercase section kickers (`TODAY • 3`), `20px` notification cards with deleted dot, high-contrast `Deleted`/`Missed`/`Call` pills, rose `Original deleted message:` callouts, `Ended HH:mm • duration` pills, warm amber `1.2px` Starred borders/glows, and long-press copy.
- **Screen 02 — Screen Time & App Guard (`lib/widgets/screen_time_tab.dart`, `lib/screens/app_limits_screen.dart`):**
  - **Hero Overview Card (`24px`):** Interactive `< >` day steppers + themed **Select Day** calendar sheet (`_pickAnyDate`), `Goal` button (presets + `-15m/+15m` custom stepper), side-by-side **Donut Ring** (`totalScreenTimeMs`) + **7-Day Vertical Capsule Bar Chart**, and a **7-day average** summary strip (`7-day average: Xh Ym` + `↓/↑ Z% vs avg`).
  - **5-Card Bento Grid:** Row 1 (**Unlocks**, **App Opens**, **Alerts**); Row 2 (**Home Screen**, **Without Unlocking** lock-screen glances) — every tile opens a chronological `From → To` sheet.
  - **Goals & App Limits Screen (`AppLimitsScreen`):** Dedicated screen reachable from Screen Time's **Goals & App Limits (`Manage`)** card with Daily Goal custom controls, live **App Guard Protection** setup + Strict Lock switch, Active App Limits overview, and searchable **All Apps** list (`getInstalledApps()`) for setting/removing per-app budgets (`5m`–`3h` presets or `-5m/+5m` custom).
  - **Focus & Hourly Rhythm:** 24h bar strip, time-of-day proportion bar, and per-app Longest Single Sessions sheet.
  - **App Usage & App Guard:** Sortable (`Time` | `Opens` | `Alerts`) `20px` app cards with progress bars, App Guard status pills (`🔒 Over Xm` / `Xm left`), periodic 15s foreground limit checks (`NotistarAppBlockerService`), and dual-theme `AppLimitBlockedActivity` (`Tactile Light` / `Obsidian Dark Glass` matching `themeMode`, showing app icon container, `DAILY LIMIT REACHED` semantic pill, usage progress card, gradient pill `"Back to Home"`, and `"Allow 5 more minutes"` snooze pill unless Strict Lock is enabled).
- **Screen 03 — Notification Detail Modal (`lib/widgets/notification_detail_sheet.dart`):**
  - `28px` modal sheet with `48px` app avatar, sender & timestamp, status pill, 3-pill quick actions (`All from app`, `Mute app`, `Star`/`Starred`), message/recovered-deleted box with inline `Copy` chip, grouped key-value metadata card (`Status`, `Posted`, `Channel`, `Storage`), and dual CTA footer (`Call history • Name` + gradient `All from <App>`).
- **Screen 04 — Settings (`lib/screens/settings_screen.dart`):**
  - **LOCAL ARCHIVE STATS** 2×2 bento tile grid (`Total`, `Today`, `Starred ★`, `DB Size`).
  - **APPEARANCE** segmented `System` / `Light` / `Dark` live switcher (`themeMode`).
  - **BACKGROUND & CAPTURE** switches (`Capture incoming notifications`, `Keep-alive foreground service`).
  - **APPS & LOCAL BACKUP** (`Default feed filter` pill row with the active default placed first & dotted inside the picker sheet, `Muted apps` displaying muted-only stats exclusively inside its sheets, JSON export/restore) and **ABOUT**.
