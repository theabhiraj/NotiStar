# NotiStar — UI & Design System Specification (`design.md`)

> **Design Direction:** Dual-theme editorial precision.  
> **Dark Edition:** *Obsidian Dark Glass* — deep slate-black canvas, luminous cyan/indigo accents, subtle frosted surfaces, and hairline glass borders.  
> **Light Edition:** *Tactile Light* — warm off-white editorial canvas, crisp elevated white cards, cobalt-blue primary accents, and soft ambient shadows.

---

## 1. Color System & Design Tokens

### Brand & Accent Tokens

| Token | Light Edition | Dark Edition | Usage |
| :--- | :--- | :--- | :--- |
| `accentPrimary` | `#3646D8` (Cobalt) | `#38BDF8` → `#6366F1` (Cyan-Indigo) | Active filter chips, primary CTAs, active dock indicator |
| `accentPrimarySoft` | `#EEF0FF` | `rgba(56, 189, 248, 0.14)` | Subtle active pill backgrounds, focus rings |
| `accentGlow` | `rgba(54, 70, 216, 0.16)` | `rgba(56, 189, 248, 0.35)` | Active pill/button elevation & luminous aura |

### Surface & Ink Tokens

| Token | Light Edition | Dark Edition | Usage |
| :--- | :--- | :--- | :--- |
| `canvasBg` | `#F6F7FA` | `#090D14` | Root Scaffold background |
| `surfaceCard` | `#FFFFFF` | `rgba(21, 27, 38, 0.82)` | Notification cards, bento tiles, settings groups |
| `surfaceElevated` | `#FFFFFF` | `#161E2B` | Modal bottom sheets, floating navigation dock |
| `surfaceInput` | `#EFF1F6` | `rgba(255, 255, 255, 0.06)` | Search bar, secondary pill buttons, nested stat tiles |
| `borderHairline` | `#E6E8F0` (`1px`) | `rgba(255, 255, 255, 0.10)` (`1px`) | Card outlines, chip strokes, dividers |
| `borderHighlight` | `#D8DCEB` | `rgba(56, 189, 248, 0.30)` | Hero card rim, focused inputs |
| `inkPrimary` | `#111827` | `#F3F6FC` | Titles, primary metrics, sender names |
| `inkSecondary` | `#64748B` | `#94A3B8` | Timestamps, metadata labels, subtitles |
| `inkTertiary` | `#94A3B8` | `#64748B` | Section kickers, placeholders |

### Semantic Status Tokens

| Status | Light (Bg / Ink / Border) | Dark (Bg / Ink / Border) | Usage |
| :--- | :--- | :--- | :--- |
| **Listening / Safe** | `#E7F6EC` / `#16794A` / `#BCE6CC` | `rgba(34, 197, 94, 0.14)` / `#4ADE80` / `rgba(74, 222, 128, 0.40)` | `• Listening` status pill, `Xm left` App Guard badge, `↓ vs 7d avg` |
| **Deleted / Alert** | `#FDECEC` / `#DC2626` / `#F8C4C4` | `rgba(239, 68, 68, 0.16)` / `#F87171` / `rgba(248, 113, 113, 0.45)` | `Deleted` / `Missed` badges, `Original deleted message:` box, `Over Xm` lock badge |
| **Starred / Highlight** | `#FFFBEB` / `#D97706` / `#F59E0B` | `rgba(245, 158, 11, 0.10)` / `#FBBF24` / `rgba(251, 191, 36, 0.55)` | Starred notification card border & warm outer glow |

---

## 2. Typography & Spacing

- **Font Family:** `Inter` / `Plus Jakarta Sans` (fallback: system Roboto).
- **Tabular Figures:** Always apply `FontFeature.tabularFigures()` to timestamps, Screen Time totals (`3h 42m`), unlock/open counts, and DB sizes (`12.4 MB`).

| Role | Size | Weight | Tracking / Line Height |
| :--- | :--- | :--- | :--- |
| App Bar Brand (`NotiStar`) | `22px` | `800` (ExtraBold) | `-0.4px` / `1.2` |
| Hero Metric (`3h 42m`) | `28px` | `700` (Bold) | `-0.6px` / `1.1` |
| Bento Stat Value (`48`, `14,820`) | `22px` | `700` (Bold) | `-0.3px` / `1.2` |
| Card Title / Sender Name | `15px` | `700` (Bold) | `-0.1px` / `1.3` |
| Message Body | `14px` | `400` (Regular) | `0px` / `1.42` |
| Section Kicker (`NEW NOTIFICATIONS • 3`) | `11px` | `700` (Bold) | `+0.8px` (Uppercase) |
| Badge / Chip Label | `12px` | `600` (SemiBold) | `0px` / `1.0` |

### Spacing & Radius Scale
- **Screen Horizontal Gutter:** `16px`
- **Card Padding:** `16px` horizontal, `14px` vertical
- **Card Gap:** `12px` vertical stack spacing
- **Border Radii:**
  - Cards & Bento Tiles: `20px`
  - Hero Screen Time Card: `24px`
  - Modal Bottom Sheet (Top Corners): `28px`
  - Floating Bottom Dock: `32px` (full pill)
  - Search Bar & Filter Chips: `999px` (pill)
  - Recovered Deleted Message Box: `14px`

---

## 3. Core Components

### 3.1 Top App Bar
- **Left:** Bold `NotiStar` wordmark (`22px`, `w800`).
- **Right Actions (8px gap):**
  1. **Status Pill:** `• Listening` (green dot + text, `1px` semantic border, subtle inner glow in Dark Mode).
  2. **Starred Filter Button:** `36px` circular glass/outlined icon button (`Icons.star_outline_rounded` / amber filled when active).
  3. **Settings Button:** `36px` circular glass/outlined icon button (`Icons.settings_outlined`).

### 3.2 Floating Two-Tab Dock (Bottom Navigation)
Replaces the standard full-width `NavigationBar` with a centered, floating frosted-glass capsule (`height: 62px`, `horizontal margin: 48px`, `bottom margin: 16px`).
- **Tabs:** `Feed` (`Icons.inbox_rounded`) and `Screen Time` (`Icons.donut_large_rounded`).
- **Active State:** Top `2px` luminous accent bar + colored icon/label + `4px` glowing dot beneath the label.
- **Backdrop:** `BackdropFilter(sigmaX: 18, sigmaY: 18)` with `surfaceElevated @ 85%` opacity and a `1px` `borderHairline` stroke.

### 3.3 Pill Search Bar & Quick Filter Strip
- **Search Bar:** `46px` height pill (`surfaceInput`), leading search icon, placeholder `"Search notifications, apps, deleted..."`, trailing filter/syntax icon.
- **Filter Strip:** Horizontal scrollable row (`8px` gap) with `34px` height pills:
  - Order: `• No ongoing` (active default) · `All` · `Apps (24)` · `Calls` · `Today` · `Date`.
  - Active chip uses `accentPrimary` fill with white text and soft `accentGlow` drop shadow.

---

## 4. Screen-by-Screen Blueprint

### Screen 01 — Notification Feed
- **Section Header:** Small icon + uppercase kicker (`NEW NOTIFICATIONS • 3`).
- **Card Variants:**
  1. **Deleted Message Card:** App icon + Sender + timestamp on top row; solid/high-contrast `Deleted` red pill on top-right; circular avatar with status dot; full-width tinted rose container (`Original deleted message:` label + recovered text); compact pill actions (`Reply`, `View thread`).
  2. **Missed Call Card:** Phone icon + Contact + timestamp; `Missed` red pill; `Incoming Call` subtitle; metadata pill (`Ended 21:18 • 0m 42s`); quick action pills (`Call back`, `Send message`).
  3. **Starred Card:** Warm amber `1.2px` border + subtle amber outer glow; floating gold star badge on top-right corner; channel pill (`#product-design`).

### Screen 02 — Screen Time & App Guard
- **Hero Overview Card (`24px` radius):**
  - Header row: `Today, Dec 9` (tappable DatePicker) · `↓ 14% vs 7d avg` green pill · `Goal: 4h` pill button.
  - Body (2-column split):
    - **Left:** Custom segmented `DonutRingPainter` with rounded caps and category gradient segments (Cyan, Indigo, Purple, Emerald) surrounding centered `3h 42m` / `Screen Time`.
    - **Right:** 7-day vertical capsule bar chart (`M T W T F S S`) with track backgrounds and a glowing active-day bar.
- **5-Card Activity Bento Grid:**
  - **Row 1 (3 equal columns):** `Unlocks` (`48`), `App Opens` (`112`), `Alerts` (`184`).
  - **Row 2 (2 equal columns):** `Home Screen` (`18m • 24 visits`), `Without Unlocking` (`14 glances`).
  - Every bento card is tappable to open its `From → To` session log sheet.
- **App Usage & App Guard List:**
  - Sort pills: `Time` (active) · `Opens` · `Alerts`.
  - App rows (`20px` radius cards): App icon + App name + duration on left; App Guard status pill on right (`🔒 Over 12m` in red, `36m left` in green, or plain duration when no limit is set).

### Screen 03 — Notification Detail Modal Sheet
- **Presentation:** `28px` top-rounded modal sheet dimming the Feed behind it, with a subtle `36px × 4px` drag handle and top rim highlight.
- **Header:** `48px` circular avatar with overlapping app badge, bold sender name, `App • Date, Time` subtitle, and status pill (`Deleted`).
- **Quick Action Row (3 equal pills):** `All from app` · `Mute app` · `Starred`.
- **Recovered Message Box:** Tinted rose container with `1px` red/rose border, `Original deleted message:` header, full selectable text, and inline `Copy` pill button at bottom-right.
- **Metadata Card:** Grouped key-value list with hairline dividers:
  - `Status`: `• Recovered locally` (green dot)
  - `Channel`: `Messages`
  - `Storage`: `On-device SQLite`
- **Footer Actions (2-button row):** Secondary pill (`Call history • Aarav`) + Primary gradient/cobalt CTA (`All from WhatsApp`).

### Screen 04 — Settings
- **Header:** Back arrow + bold `Settings` title.
- **Card 1 — Local Archive Stats:** 2×2 grid of inset stat tiles (`Total: 14,820`, `Today: 184`, `Starred: 36 ★`, `DB Size: 12.4 MB`).
- **Card 2 — Background & Capture:** Two rows with custom pill toggles (`Capture incoming notifications`, `Keep-alive foreground service`).
- **Card 3 — Apps & Local Backup:** Navigation rows with trailing chevrons:
  - `Default feed filter` (shows active value pill: `• No ongoing`)
  - `Muted apps (4)`
  - `Export local JSON backup`
  - `Restore from JSON backup`
- **Card 4 — About:** Shield lock icon + `NotiStar v1.0.0 — 100% offline, private on-device archive.`

---

## 5. Flutter Implementation Notes

- **Theme Switching:** Drive both editions from `ThemeMode.system` via a custom `ThemeExtension<NotiStarColors>` in `lib/main.dart` so all cards, glows, and semantic pills adapt automatically.
- **Glass & Elevation:**
  - In **Dark Edition**, avoid heavy black drop shadows; rely on `1px` translucent white borders (`Colors.white.withOpacity(0.10)`) and subtle colored radial glows behind active pills.
  - In **Light Edition**, use crisp `#E6E8F0` hairlines paired with a soft ambient shadow (`BoxShadow(color: Color(0x0A0F172A), blurRadius: 20, offset: Offset(0, 6))`).
- **Floating Dock Clearance:** Add `padding: EdgeInsets.only(bottom: 96)` to the Feed and Screen Time `ListView`s so the last card scrolls cleanly above the floating dock.