# Acikiwir Tasks — Local-First Academic & Group Task Manager

A task app for students (Kelompok Acikiwir, SI243632). Tasks live encrypted on the phone and work offline. Group boards sync between members' phones over P2P. Courses, assignments and quizzes are imported from the campus Moodle (moodle.unai.edu), and assignments can be submitted from the app.

The architecture follows [TGS-11_Acikiwir_Minggu12.docx](./TGS-11_Acikiwir_Minggu12.docx). UI screenshots are in [docs/ui-screens](./docs/ui-screens).

---

## Quick start: build the APK (Windows)

Everything needed to build is in `.toolchain/` at the repo root. It is git-ignored, so copy it over on a new machine or install the same versions yourself (see [Toolchain](#toolchain)). Nothing has to be installed system-wide, but `flutter` and `java` are **not** on PATH, so set these for the shell first:

```powershell
$env:JAVA_HOME = "E:\Software\Android\.toolchain\jdk17"
$env:ANDROID_HOME = "E:\Software\Android\.toolchain\android-sdk"
$env:Path = "$env:JAVA_HOME\bin;E:\Software\Android\.toolchain\flutter\bin;$env:Path"
```

Then from `app/`:

```powershell
cd E:\Software\Android\app
flutter pub get
flutter test
flutter build apk --release
```

The APK is written to `app\build\app\outputs\flutter-apk\app-release.apk` (about 115 MB, all ABIs). Copy it to the phone and install. Smaller per-ABI APKs: `flutter build apk --release --split-per-abi`.

If the build stops with *"JAVA_HOME is not set and no 'java' command could be found"*, the first block was not run in that shell.

Git Bash works too:

```bash
export JAVA_HOME="E:/Software/Android/.toolchain/jdk17"
export ANDROID_HOME="E:/Software/Android/.toolchain/android-sdk"
export PATH="/e/Software/Android/.toolchain/jdk17/bin:/e/Software/Android/.toolchain/flutter/bin:$PATH"
cd app && flutter build apk --release
```

### Optional build settings (`--dart-define`)

The everyday APK is built **without** any of these. Moodle works without them. Internet signaling for P2P groups stays off until the Supabase values are set; groups still sync over the same Wi-Fi (LAN). `LICENSE_PUBLIC_KEY_B64` is unused while the paywall is off (see [Licensing](#licensing-paused)).

| Define | Purpose | Default |
|---|---|---|
| `SUPABASE_URL` | Supabase project URL | empty (cloud features off) |
| `SUPABASE_ANON_KEY` | Supabase anon key | empty |
| `LICENSE_PUBLIC_KEY_B64` | Ed25519 SPKI public key for offline license checks | empty |
| `MOODLE_URL` | Moodle site | `https://moodle.unai.edu` |

```powershell
flutter build apk --release `
  --dart-define=SUPABASE_URL=https://<project-ref>.supabase.co `
  --dart-define=SUPABASE_ANON_KEY=<anon-key> `
  --dart-define=LICENSE_PUBLIC_KEY_B64=<spki-b64>
```

Never commit real keys. `.env*` files are git-ignored.

### Running on a phone during development

With USB debugging on and the phone plugged in:

```powershell
flutter devices
flutter run            # debug, hot reload
flutter run --release  # closer to the real APK
```

---

## Toolchain

| Tool | Version | Location |
|---|---|---|
| Flutter | 3.50.1 stable (Dart 3.14) | `.toolchain/flutter` |
| JDK | OpenJDK 17 | `.toolchain/jdk17` |
| Android SDK | platforms, build-tools, NDK, cmdline-tools | `.toolchain/android-sdk` |

### Build quirks to know about

These live in the Gradle files. Keep them when upgrading plugins or the Android Gradle Plugin (AGP).

- **file_picker 11 + `android.builtInKotlin=false`.** file_picker expects AGP 9's built-in Kotlin, so nothing compiles its Kotlin sources. `app/android/build.gradle.kts` applies the Kotlin plugin to that one module by hand. Without it the release build fails or the file picker crashes.
- **Release "lint vital" is off.** It crashes on `webview_flutter_android`'s generated Kotlin under JDK 17, because lint calls a Java 21 API. Run `gradlew lint` with JDK 21 when lint results are needed.
- **Minify is off, and release is signed with the debug key.** That is fine for sideloaded alpha builds. A Play Store build needs a real keystore: add a `signingConfigs` block in `app/android/app/build.gradle.kts`.
- **Storage permissions are stripped** in `AndroidManifest.xml`. `open_filex` asks for them, but the app only opens files from its own cache. Saving uses the system "save as" dialog, which needs no permission.
- **No Windows runner yet.** The code is cross-platform, but `app/windows/` hasn't been generated. Run `flutter create . --platforms=windows --project-name acikiwir_tasks --org id.acikiwir` inside `app/` to add it, which doesn't touch `lib/` or `pubspec.yaml`.
- **Adding packages offline:** `flutter pub get --offline` works when the package is already in the local pub cache (`%LOCALAPPDATA%\Pub\Cache`).

---

## Testing

```powershell
cd app
flutter analyze
flutter test
flutter test test/moodle_test.dart
```

`flutter analyze` lists about 20 `deprecated_member_use` infos, for `package:flutter/material.dart`, which Flutter 3.47+ is moving to `material_ui`. These are expected. Anything else is a real issue.

| Test file | Covers |
|---|---|
| `ui_test.dart` | Every main screen in light and dark at phone size (no overflow), date wording |
| `moodle_test.dart` | Moodle API parsing, mapping to tasks, sync rules |
| `moodle_submit_test.dart` | Uploads, save/submit, remove submission, file types, in-app sign-in |
| `submission_tracker_test.dart` | Background confirmation of submissions, "Tidak kumpul" rules, course stats |
| `moodle_html_test.dart` | Rendering Moodle HTML (tables, lists, links, multilang) |
| `priority_engine_test.dart` | Deadline sorting and manual order |
| `crdt_merger_test.dart`, `hlc_test.dart`, `sync_handshake_test.dart` | Group sync |
| `database_and_lock_test.dart`, `license_state_test.dart` | Storage, app lock, license rules |

---

## Architecture

1. **Front end (`app/lib/features/`).** Flutter screens:
   - **Tugas:** the priority dashboard.
   - **Matkul:** courses, including Moodle.
   - **Kelompok:** P2P group boards.
   - **Pengaturan:** Moodle account, app lock and privacy settings.
2. **Local back end (`app/lib/core/`, `app/lib/services/`).**
   - **Priority & reminders:** sorting by deadline urgency, with manual reorder. Local notifications at H-3 and H-1 (3 days and 1 day before the deadline). Done tasks are archived after one year.
   - **CRDT sync & P2P:** Hybrid Logical Clock plus Last-Write-Wins merge, AES-256-GCM group keys, WebRTC DataChannels, LAN discovery (`nsd`) and gossip forwarding.
   - **License client (dormant):** offline Ed25519 verification, revalidation every 7 days, a 14-day offline grace period, and at most 2 devices per serial key. Not used by the demo build; see [Licensing](#licensing-paused).
   - **Moodle (`services/moodle/`):** login, sync, file downloads and submission. See below.
3. **Local database (`app/lib/data/local/`).** SQLite encrypted with SQLCipher (`sqflite_sqlcipher`). The key is kept in `flutter_secure_storage` and gated by device PIN or biometrics (`local_auth`). Personal tasks never leave the device.
4. **Cloud (`supabase/`).** Supabase PostgreSQL in the Singapore region holds **only** license metadata, plus Edge Functions (`activate-license`, `validate-license`, `revoke-device`) and Realtime channels for WebRTC signaling. The signaling channels carry only hashed group IDs, SDP/ICE data and license tokens, never task data.

---

## Moodle integration (moodle.unai.edu)

- **Login:** username and password through `login/token.php` with the `moodle_mobile_app` service. UNAI has mobile web services on and no SSO. **The password is never stored.** Only the token and private token are kept, in secure storage.
- **Sync:** pulls in-progress courses, assignments and quizzes. It runs when the app opens (if the last sync is old) and on pull-to-refresh. Moodle owns the title, deadline, description and attachments. The user owns the checkbox, order and whether a task is hidden.
- **Descriptions:** stored as Moodle HTML and drawn by `core/widgets/moodle_html.dart`, which handles tables, emphasis, lists and links. Colours from Moodle are ignored so dark mode stays readable.
- **Completion rules:**
  - Assignments are ticked by the user. The exceptions are tasks already submitted on first import, and tasks graded without a submission.
  - Quizzes complete themselves once attempted or closed. A quiz that closed unattempted shows "Terlewat".
  - **"Tidak kumpul":** never submitted and past the cut-off. It counts toward a course's total but never toward its next-due pill, and its section folds.
- **Files:** downloaded with the token into the app cache and opened in another app, or saved through the system "save as" dialog.
- **In-app browser:** signs in on its own with `tool_mobile_get_autologin_key`. Moodle allows one key per 6 minutes. A button opens the phone's own browser instead.
- **Submitting:**
  - Files and online text go through `mod_assign_save_submission`, then `submit_for_grading` when the assignment requires it.
  - UNAI's Moodle often hangs on save even though it stored the work. So the screen closes once the request is sent, and `SubmissionTracker` checks the status in the background.
  - Submitted work opens read-only, with **Ubah kiriman** (edit) and a delete button. Delete uses `mod_assign_remove_submission` (Moodle 4.0+). Both appear only while Moodle allows changes.
- **Before wider use:** tell UNAI IT. The app identifies itself as MoodleMobile-compatible.

---

## Licensing (paused)

The current build is a free demo: every feature (personal tasks, groups, Moodle) works with no serial key, and there is no license section in Pengaturan. The license code is kept but not wired in, so it can come back later:

- App: `services/license/license_client.dart`, `domain/models/license_state.dart`, `licenseClientProvider` / `licenseStateProvider` in `providers.dart` (nothing watches them now). "Hapus semua data" still calls `revoke-device`, which does nothing when no token is cached.
- Server: the `licenses` tables and the `activate-license`, `validate-license`, `revoke-device` functions below.

To bring a paywall back, gate the feature on `licenseStateProvider` again and restore a license section in `features/settings/settings_screen.dart`. Before selling keys, add a key-issuing script and a rate limit on `activate-license`.

---

## Supabase setup (signaling & license)

Only needed for P2P groups over the internet (and the paused license functions). Personal tasks, Moodle, and groups on the same Wi-Fi work without it.

### 1. Generate the Ed25519 license signing keypair

```bash
openssl genpkey -algorithm Ed25519 -out ed25519_private.pem
openssl pkey -in ed25519_private.pem -outform DER | base64 -w0          # -> LICENSE_SIGNING_PRIVATE_KEY_B64
openssl pkey -in ed25519_private.pem -pubout -outform DER | base64 -w0  # -> LICENSE_SIGNING_PUBLIC_KEY_B64
```

Keep the private key out of the repo.

### 2. Deploy (Singapore region)

```bash
cd supabase
supabase link --project-ref <your-project-ref>
supabase db push
supabase secrets set \
  LICENSE_SIGNING_PRIVATE_KEY_B64="<pkcs8-b64>" \
  LICENSE_SIGNING_PUBLIC_KEY_B64="<spki-b64>"
supabase functions deploy activate-license
supabase functions deploy validate-license
supabase functions deploy revoke-device
```

Then build the app with the `--dart-define` values from [Optional build settings](#optional-build-settings---dart-define).

---

## Folder structure

```text
E:\Software\Android\
├── README.md
├── TGS-11_Acikiwir_Minggu12.docx     architecture document
├── docs/ui-screens/                  screenshots
├── .toolchain/                       Flutter, JDK 17, Android SDK (git-ignored)
├── supabase/
│   ├── migrations/0001_create_licenses.sql
│   └── functions/                    activate-license, validate-license, revoke-device, _shared
└── app/
    ├── pubspec.yaml
    ├── android/                      Gradle config (see "Build quirks")
    ├── test/
    └── lib/
        ├── main.dart, app.dart       entry point, lock screen, bottom navigation
        ├── providers.dart            Riverpod providers and notifiers
        ├── core/
        │   ├── config/               build-time settings (dart-defines)
        │   ├── crypto/, security/    group keys, app lock
        │   ├── format/               date wording (DueFormat), HTML to text
        │   ├── theme/                colours, type scale, urgency colours
        │   └── widgets/              shared widgets, deadline picker, MoodleHtml
        ├── data/local/               encrypted SQLite
        ├── domain/models/            PersonalTask (+ TaskStatus), Course, Group, HLC, license
        ├── services/
        │   ├── moodle/               client, sync, session/submission, file types, account store
        │   ├── priority/             deadline sorting
        │   ├── notifications/        H-3 / H-1 reminders
        │   ├── license/              license client
        │   └── sync/                 CRDT merge, HLC clock, handshake, P2P, signaling
        └── features/
            ├── dashboard/            Tugas tab, task editor
            ├── courses/              Matkul tab, course page, Moodle login
            ├── tasks/                task card, Moodle task sheet
            ├── moodle/               submission screen and tracker, in-app browser, files
            ├── groups/               Kelompok tab
            └── settings/             Pengaturan tab
```

---

## Roadmap alignment (Now)

- **N1:** Offline personal task tracker. Fast entry (under 30 s), automatic deadline priority with manual reorder, H-3 and H-1 local notifications, no ads, and a local counter of active days. Moodle import and submission.
- **N2:** P2P group boards. Invite by QR or code with a shared group key, assignee and completion tracking, WebRTC + LAN `nsd` + gossip CRDT merge.
- **N3:** Premium serial key activation. Manual QRIS distribution, 2-device cap, validation every 7 days, 14-day offline grace period. **Paused:** the demo build is fully free; the code is kept dormant.
- **Next:** an account center using Supabase Auth, tied to the serial key. It must never reuse Moodle credentials.
