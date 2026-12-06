# NotiStar Release Notes & Signing Setup

## 1. Release Changes Implemented

### Android Release Signing (`android/app/build.gradle.kts`)
- Replaced the placeholder `debug` signing config on `buildTypes.release` with a dedicated `release` signing configuration loaded from `android/key.properties`.
- Generated a private 2048-bit RSA release keystore (`android/app/notistar-release.jks`, alias `notistar`, validity `10,000` days):
  - **Certificate DN:** `CN=Abhiraj Rathod, OU=NotiStar, O=NotiStar, L=India, ST=India, C=IN`
  - **SHA-256 Digest:** `674801673b80af55e9975990e2f77691e32933320e7ce00e0c5c2443cc8b9d23`
- When `android/key.properties` is present, `flutter build apk --release` signs `app-release.apk` with this release key; if `android/key.properties` is absent on a fresh checkout before restoring secrets, Gradle safely falls back to debug signing.
- Both `key.properties` and `**/*.jks` are ignored by Git in `android/.gitignore`, so signing secrets are never pushed to GitHub.

### Final App & Reliability Fixes Before Release
- **Settings cleanup (`lib/screens/home_screen.dart`, Kotlin & Dart layers):** Removed **Ignore group summaries**, **Ignore ongoing notifications** (along with `ignoreOngoing` / `ignoreGroupSummary` / `includeOngoing` preferences and query filters), and **Background Reliability Checklist** from Settings while keeping **Capture incoming notifications** and **Keep-alive foreground service**.
- **Duplicate WhatsApp group-summary fix (`NotistarListenerService.kt`, `NotificationDatabaseHelper.kt`):**
  - Always skips `Notification.FLAG_GROUP_SUMMARY` container notifications at capture time (`if (isGroupSummary) return`) so messages are not saved twice alongside their sender-prefixed group summary duplicates.
  - Bumped SQLite `DATABASE_VERSION` from `4` to `5` and cleaned up existing `is_group_summary = 1` rows during `onUpgrade`.

---

## 2. Secret Keystore Backup Location

Because `android/app/notistar-release.jks` and `android/key.properties` are gitignored, copies of **both** files are backed up outside the project at:

- `C:\Users\user\abhiraj\JKS\notistar-release.jks`
- `C:\Users\user\abhiraj\JKS\key.properties`

> Keep the `C:\Users\user\abhiraj\JKS` folder backed up in a safe private location (e.g., encrypted cloud/USB backup). Never commit `.jks` or `key.properties` to a public repository.

---

## 3. Restoring Signing After Cloning From GitHub

If you delete this workspace and clone the repository fresh later, restore the two backed-up files before building a release APK:

```powershell
Copy-Item "C:\Users\user\abhiraj\JKS\notistar-release.jks" ".\android\app\notistar-release.jks"
Copy-Item "C:\Users\user\abhiraj\JKS\key.properties" ".\android\key.properties"
```

Then run verification and build the release APK:

```powershell
flutter pub get
flutter analyze
flutter test
flutter build apk --release
```

Output APK path:
- `build\app\outputs\flutter-apk\app-release.apk`

To verify the APK signature:

```powershell
$apksigner = (Get-ChildItem "$env:LOCALAPPDATA\Android\Sdk\build-tools\*\apksigner.bat" | Sort-Object FullName -Descending | Select-Object -First 1).FullName
& $apksigner verify --print-certs build\app\outputs\flutter-apk\app-release.apk
```

---

## 4. Upgrading Existing Installs

- If a device still has an older **debug-signed** NotiStar APK installed, uninstall it once (export a JSON backup in Settings first if you want to preserve history), then install the release-signed `app-release.apk`.
- Every future release build signed with `notistar-release.jks` will upgrade smoothly in place without uninstalling.
