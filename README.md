# Acikiwir Tasks — Pengelola Tugas Akademik Local-First

Aplikasi pengelola tugas untuk mahasiswa (Kelompok Acikiwir, SI243632). Seluruh tugas dan mata kuliah tersimpan terenkripsi di perangkat dan dapat digunakan secara offline. Mata kuliah, tugas, dan kuis dapat diimpor dari Moodle kampus (`moodle.unai.edu`), serta tugas dapat langsung dikumpulkan dari dalam aplikasi.

Arsitektur awal mengacu pada [TGS-11_Acikiwir_Minggu12.docx](./TGS-11_Acikiwir_Minggu12.docx). Tangkapan layar UI tersedia di [docs/ui-screens](./docs/ui-screens) *(beberapa tangkapan layar lama masih menyertakan tab Kelompok yang kini telah dihapus)*.

---

## Mulai Cepat: Build APK (Windows)

Seluruh alat yang dibutuhkan untuk build berada di folder `.toolchain/` (di-ignore oleh Git, sehingga perlu disalin atau dipasang dengan versi yang sama di mesin baru — lihat [Toolchain](#toolchain)). Tidak perlu instalasi global; cukup atur variabel lingkungan di PowerShell sebelum menjalankan Flutter:

```powershell
$env:JAVA_HOME = "E:\Software\Android\.toolchain\jdk17"
$env:ANDROID_HOME = "E:\Software\Android\.toolchain\android-sdk"
$env:Path = "$env:JAVA_HOME\bin;E:\Software\Android\.toolchain\flutter\bin;$env:Path"
```

Lalu dari folder `app/`:

```powershell
cd app
flutter pub get
flutter test
flutter build apk --release --dart-define-from-file=../app.env
```

APK akan dihasilkan di `app\build\app\outputs\flutter-apk\app-release.apk` (sekitar 80 MB untuk semua ABI). Salin ke HP untuk dipasang. Untuk APK per-ABI yang lebih kecil, gunakan:

```powershell
flutter build apk --release --split-per-abi --dart-define-from-file=../app.env
```

Jika build berhenti dengan pesan *"JAVA_HOME is not set and no 'java' command could be found"*, artinya blok variabel lingkungan di atas belum dijalankan pada sesi shell tersebut.

Perintah yang sama di Git Bash:

```bash
export JAVA_HOME="E:/Software/Android/.toolchain/jdk17"
export ANDROID_HOME="E:/Software/Android/.toolchain/android-sdk"
export PATH="/e/Software/Android/.toolchain/jdk17/bin:/e/Software/Android/.toolchain/flutter/bin:$PATH"
cd app && flutter build apk --release --dart-define-from-file=../app.env
```

### Konfigurasi Build (`--dart-define` / `app.env`)

Konfigurasi lingkungan disuntikkan saat waktu kompilasi menggunakan `--dart-define` atau file `--dart-define-from-file=../app.env`.

| Variabel | Fungsi | Default |
|---|---|---|
| `SUPABASE_URL` | URL proyek Supabase untuk akun, uji coba, pembayaran & lisensi | kosong |
| `SUPABASE_ANON_KEY` | Publishable / anon key Supabase | kosong |
| `LICENSE_PUBLIC_KEY_B64` | Kunci publik Ed25519 (SPKI base64) untuk verifikasi token lisensi offline | kosong |
| `MOODLE_URL` | Alamat situs Moodle kampus | `https://moodle.unai.edu` |

Contoh isi `app.env` di root repositori (jangan pernah commit kunci asli; `.env*` dan `app.env` sudah masuk `.gitignore`):

```env
SUPABASE_URL=https://<project-ref>.supabase.co
SUPABASE_ANON_KEY=<anon-key>
LICENSE_PUBLIC_KEY_B64=<spki-b64>
```

Atau disuntikkan langsung lewat argumen CLI:

```powershell
flutter build apk --release `
  --dart-define=SUPABASE_URL=https://<project-ref>.supabase.co `
  --dart-define=SUPABASE_ANON_KEY=<anon-key> `
  --dart-define=LICENSE_PUBLIC_KEY_B64=<spki-b64>
```

### Menjalankan di HP Saat Pengembangan

Aktifkan USB debugging dan hubungkan HP ke komputer:

```powershell
flutter devices
flutter run --dart-define-from-file=../app.env            # debug, hot reload
flutter run --release --dart-define-from-file=../app.env  # mendekati APK rilis
```

---

## Toolchain

| Alat | Versi | Lokasi |
|---|---|---|
| Flutter | 3.50.1 stable (Dart 3.14) | `.toolchain/flutter` |
| JDK | OpenJDK 17 | `.toolchain/jdk17` |
| Android SDK | platforms, build-tools, NDK, cmdline-tools | `.toolchain/android-sdk` |

### Catatan Khusus Build (Gradle & Android)

Pengaturan berikut berada di file Gradle/Manifest dan perlu dipertahankan saat memperbarui plugin atau Android Gradle Plugin (AGP):

- **`file_picker` 11 + `android.builtInKotlin=false`.** `file_picker` mengharapkan built-in Kotlin dari AGP 9 sehingga sumber Kotlin-nya tidak ikut dikompilasi. File `app/android/build.gradle.kts` menerapkan plugin Kotlin secara manual pada modul tersebut. Tanpa ini, build rilis akan gagal atau pemilih file akan crash.
- **"Lint vital" rilis dimatikan.** Lint vital crash pada kode Kotlin yang dihasilkan `webview_flutter_android` di bawah JDK 17 karena memanggil API Java 21. Jalankan `gradlew lint` dengan JDK 21 jika hasil lint diperlukan.
- **Minify dimatikan, dan rilis ditandatangani dengan debug key.** Cukup untuk distribusi APK langsung (*sideload*). Untuk rilis Play Store, tambahkan blok `signingConfigs` dengan keystore asli di `app/android/app/build.gradle.kts`.
- **Izin penyimpanan dihapus** di `AndroidManifest.xml`. `open_filex` memintanya secara default, tetapi aplikasi hanya membuka file dari cache internalnya sendiri. Menyimpan file memakai dialog "Simpan sebagai" milik sistem yang tidak memerlukan izin penyimpanan.
- **Belum ada runner Windows.** Kode bersifat lintas platform, tetapi folder `app/windows/` belum dibuat. Jalankan `flutter create . --platforms=windows --project-name acikiwir_tasks --org id.acikiwir` di dalam `app/` jika diperlukan (tidak mengubah `lib/` atau `pubspec.yaml`).
- **Menambah paket secara offline:** `flutter pub get --offline` dapat digunakan jika paket sudah ada di cache lokal (`%LOCALAPPDATA%\Pub\Cache`).

---

## Pengujian

```powershell
cd app
flutter analyze
flutter test
flutter test test/moodle_test.dart
```

`flutter analyze` akan menampilkan sekitar 20 info `deprecated_member_use` untuk `package:flutter/material.dart` (transisi Flutter 3.47+ ke `material_ui`). Info tersebut wajar; pesan selain itu adalah masalah nyata yang perlu diperbaiki.

| File tes | Cakupan |
|---|---|
| `ui_test.dart` | Seluruh layar utama dalam mode terang dan gelap pada ukuran layar HP (bebas overflow) serta format tanggal |
| `improvements_test.dart` | Kalender akademik (minggu/bulan), pencarian & filter tugas/matkul, catatan pribadi, tema, navigasi adaptif |
| `paywall_test.dart` | Alur akun, gerbang aktivasi awal, mode baca-saja (*read-only*), checkout QRIS, dan penukaran serial key |
| `license_state_test.dart` | Evaluasi token uji coba & berbayar, verifikasi Ed25519, masa tenggang 14 hari, deteksi mundur jam perangkat |
| `moodle_test.dart` | Parsing API Moodle, pemetaan tugas/kuis, aturan sinkronisasi |
| `moodle_submit_test.dart` | Unggah file, simpan/kirim tugas, hapus kiriman, validasi tipe file, login web in-app |
| `submission_tracker_test.dart` | Konfirmasi kiriman di latar belakang, aturan "Tidak kumpul", statistik mata kuliah |
| `moodle_html_test.dart` | Rendering HTML Moodle (tabel, daftar, tautan, tag multilang) |
| `priority_engine_test.dart` | Pengurutan prioritas berdasarkan tenggat dan urutan manual |
| `database_and_lock_test.dart` | Konkurensi basis data SQLCipher, kunci biometrik/PIN, dan pemulihan hapus data |
| `widget_test.dart` | Hashing SHA-256 pada `CryptoService` |

---

## Arsitektur

1. **Antarmuka (`app/lib/features/`).** Layar Flutter dengan navigasi adaptif (`NavigationBar` di HP, `NavigationRail` di layar lebar):
   - **Tugas (`dashboard/`):** dasbor prioritas tenggat, tampilan kalender akademik (minggu/bulan), pencarian, filter, urutan manual (*drag & drop*), dan catatan pribadi.
   - **Matkul (`courses/`):** daftar mata kuliah manual maupun dari Moodle, halaman detail matkul, dan lembar login Moodle.
   - **Moodle (`tasks/`, `moodle/`):** kartu tugas, lembar detail tugas & kuis Moodle, layar pengumpulan tugas dengan pelacak latar belakang (`SubmissionTracker`), browser in-app, dan pengunduh lampiran.
   - **Akun & Akses (`account/`):** lembar akun, pendaftaran/masuk email, status uji coba/langganan, pembayaran QRIS Midtrans, dan penukaran serial key.
   - **Pengaturan (`settings/`):** ringkasan lokal, akun & akses, akun Moodle, tema (Sistem/Terang/Gelap), pengingat otomatis, kunci aplikasi, dan "Hapus semua data".
2. **Layanan Lokal (`app/lib/core/`, `app/lib/services/`).**
   - **Prioritas & pengingat:** pengurutan otomatis berdasarkan urgensi tenggat dengan dukungan urutan manual. Notifikasi lokal otomatis pada **H-3** dan **H-1**. Tugas yang selesai lebih dari 1 tahun otomatis diarsipkan/dibersihkan.
   - **Lisensi, akun & pembayaran (`services/license/`):** autentikasi Supabase Auth, uji coba 7 hari terikat perangkat (`ANDROID_ID`), verifikasi tanda tangan **Ed25519** secara offline, proteksi mundur jam perangkat, revalidasi 7 hari, masa tenggang offline 14 hari, checkout QRIS Midtrans, serta penukaran serial key.
   - **Moodle (`services/moodle/`):** login, sinkronisasi, pengunduhan lampiran, dan pengumpulan tugas.
3. **Basis Data Lokal (`app/lib/data/local/`).** SQLite terenkripsi menggunakan SQLCipher (`sqflite_sqlcipher`). Kunci enkripsi disimpan di `flutter_secure_storage` dan dapat dilindungi PIN atau biometrik perangkat (`local_auth`). **Tugas pribadi dan mata kuliah tidak pernah dikirim ke server Acikiwir.**
4. **Cloud (`supabase/`).** Supabase Auth + PostgreSQL + Edge Functions. Hanya menyimpan data akun, catatan uji coba perangkat, transaksi pembayaran Midtrans, dan metadata lisensi — **tidak pernah** menyimpan tugas pribadi ataupun kredensial Moodle.

---

## Integrasi Moodle (`moodle.unai.edu`)

- **Login:** username dan password dikirim ke `login/token.php` dengan layanan `moodle_mobile_app` (UNAI mengaktifkan web service mobile tanpa SSO). **Kata sandi tidak pernah disimpan**; hanya token dan private token yang disimpan di `flutter_secure_storage`.
- **Sinkronisasi:** mengambil mata kuliah aktif, tugas (*assignment*), dan kuis (*quiz*). Berjalan otomatis saat aplikasi dibuka (jika sinkron terakhir sudah cukup lama) dan saat *pull-to-refresh*. Moodle memegang judul, tenggat, deskripsi, dan lampiran; pengguna memegang status centang, urutan manual, catatan pribadi, dan status sembunyikan tugas.
- **Deskripsi:** disimpan dalam format HTML Moodle dan dirender oleh `core/widgets/moodle_html.dart` (mendukung tabel, penekanan teks, daftar, dan tautan). Warna bawaan dari Moodle diabaikan agar mode gelap tetap mudah dibaca.
- **Aturan penyelesaian:**
  - Tugas dicentang manual oleh pengguna, kecuali tugas yang sudah terkumpul saat impor pertama atau sudah dinilai tanpa kiriman.
  - Kuis otomatis dianggap selesai setelah dikerjakan atau ditutup. Kuis yang ditutup tanpa percobaan ditandai **"Terlewat"**.
  - **"Tidak kumpul":** tugas yang belum dikumpulkan dan sudah melewati batas akhir (*cut-off*). Tetap dihitung pada total matkul, tidak dihitung pada tenggat berikutnya, dan dikelompokkan di bagian terlipat.
- **Lampiran:** diunduh memakai token ke cache aplikasi untuk dibuka di aplikasi lain atau disimpan melalui dialog sistem.
- **Browser in-app:** login otomatis dengan `tool_mobile_get_autologin_key` (Moodle membatasi 1 kunci per 6 menit), lengkap dengan tombol untuk membuka di browser bawaan HP.
- **Pengumpulan tugas:**
  - File dan teks daring dikirim lewat `mod_assign_save_submission`, lalu `submit_for_grading` jika tugas mewajibkannya.
  - Karena Moodle UNAI kadang lambat merespons meski kiriman sudah tersimpan, layar dapat ditutup setelah pengiriman dimulai dan `SubmissionTracker` memantau statusnya di latar belakang.
  - Kiriman yang sudah masuk dibuka dalam mode baca-saja dengan tombol **Ubah kiriman** dan hapus kiriman (`mod_assign_remove_submission`, Moodle 4.0+) selama Moodle masih mengizinkan perubahan.
- **Catatan sebelum penggunaan luas:** beri tahu pihak IT UNAI; aplikasi mengidentifikasi diri sebagai klien kompatibel MoodleMobile.

---

## Akun, Uji Coba, Pembayaran QRIS & Lisensi

Aplikasi menerapkan model akses berbasis uji coba dan langganan tanpa mengunci data lokal pengguna:

- **Uji coba 7 hari berbasis perangkat:** perangkat baru mendapatkan masa uji coba penuh selama 7 hari yang terikat pada hash `ANDROID_ID` (diambil melalui `MainActivity.kt`), sehingga tidak dapat direset dengan instal ulang. Koneksi internet diperlukan sekali saat peluncuran pertama untuk aktivasi awal.
- **Paket langganan (QRIS via Midtrans):**
  - **1 Bulan:** Rp 5.000 (aktif 30 hari, maks. 2 perangkat per akun)
  - **1 Semester (4 Bulan):** Rp 20.000 (aktif 120 hari, maks. 2 perangkat per akun)
  - Pembayaran diproses melalui Midtrans Snap QRIS (`create-checkout`) dan dikonfirmasi otomatis lewat webhook bertanda tangan SHA-512 (`midtrans-webhook`). Saat kembali ke aplikasi, status langganan langsung diperbarui otomatis.
- **Penukaran Serial Key:** selain QRIS langsung, pengguna juga dapat menukarkan kode serial sekali pakai (misalnya `ACIK-2026-SEM1-7842`) pada akunnya melalui `redeem-key`.
- **Verifikasi Offline & Mode Baca-Saja (*Read-Only*):**
  - Server menandatangani token akses dengan **Ed25519** yang diverifikasi secara offline di HP.
  - Aplikasi melakukan revalidasi berkala setiap **7 hari**, dengan masa tenggang offline hingga **14 hari** (dilengkapi deteksi mundur jam perangkat).
  - Jika masa uji coba atau langganan berakhir, seluruh tugas dan mata kuliah lokal tetap dapat dibaca, sementara penambahan/pengubahan tugas dan sinkronisasi Moodle dikunci hingga paket diaktifkan kembali.

---

## Setup Backend Supabase & Midtrans

Panduan lengkap langkah demi langkah tersedia di [supabase/SETUP_PAYWALL.md](./supabase/SETUP_PAYWALL.md). Ringkasannya:

1. **Jalankan migrasi database** (di SQL Editor Supabase atau lewat `npx supabase db push --remote`):
   - `supabase/migrations/0001_create_licenses.sql`
   - `supabase/migrations/0002_accounts_and_trials.sql`
   - `supabase/migrations/0003_payment_orders.sql`
2. **Aktifkan provider Email** di **Supabase Dashboard → Authentication → Providers → Email**.
3. **Buat pasangan kunci Ed25519:**
   ```bash
   openssl genpkey -algorithm ED25519 -out ed25519_private.pem
   openssl pkey -in ed25519_private.pem -pubout -out ed25519_public.pem
   openssl pkey -in ed25519_private.pem -outform DER | base64 -w 0        # -> LICENSE_SIGNING_PRIVATE_KEY_B64
   openssl pkey -in ed25519_public.pem -pubin -outform DER | base64 -w 0  # -> LICENSE_SIGNING_PUBLIC_KEY_B64 & LICENSE_PUBLIC_KEY_B64
   ```
   Simpan `ed25519_private.pem` secara rahasia dan jangan pernah di-commit.
4. **Atur secret & deploy Edge Functions:**
   ```bash
   npx supabase secrets set --remote \
     LICENSE_SIGNING_PRIVATE_KEY_B64="<pkcs8-b64>" \
     LICENSE_SIGNING_PUBLIC_KEY_B64="<spki-b64>" \
     MIDTRANS_SERVER_KEY="<SB-Mid-server-...>" \
     MIDTRANS_IS_PRODUCTION="false"

   npx supabase functions deploy start-trial --remote --no-verify-jwt --use-api
   npx supabase functions deploy sync-entitlement --remote --no-verify-jwt --use-api
   npx supabase functions deploy redeem-key --remote --no-verify-jwt --use-api
   npx supabase functions deploy revoke-device --remote --no-verify-jwt --use-api
   npx supabase functions deploy create-checkout --remote --no-verify-jwt --use-api
   npx supabase functions deploy midtrans-webhook --remote --no-verify-jwt --use-api
   ```
5. **Atur Notification URL Midtrans** ke `https://<project-ref>.supabase.co/functions/v1/midtrans-webhook` (untuk pengujian tanpa uang asli, gunakan Midtrans Sandbox & simulator QRIS).
6. **Cetak serial key (opsional, lewat SQL Editor):**
   ```sql
   select public.mint_serial_key('ACIK-2026-SEM1-7842', 'semester', 120, 2, 'Catatan pembeli');
   ```

---

## Struktur Folder

```text
Acikiwir-Task/
├── README.md
├── TGS-11_Acikiwir_Minggu12.docx     dokumen arsitektur
├── app.env                           konfigurasi --dart-define lokal (git-ignored)
├── docs/ui-screens/                  tangkapan layar UI
├── supabase/
│   ├── config.toml
│   ├── SETUP_PAYWALL.md              panduan lengkap setup Supabase & Midtrans
│   ├── migrations/
│   │   ├── 0001_create_licenses.sql
│   │   ├── 0002_accounts_and_trials.sql
│   │   └── 0003_payment_orders.sql
│   └── functions/                    start-trial, sync-entitlement, redeem-key,
│                                     create-checkout, midtrans-webhook, revoke-device,
│                                     activate-license, validate-license, _shared
└── app/
    ├── pubspec.yaml
    ├── android/                      konfigurasi Gradle & MainActivity (ANDROID_ID)
    ├── test/                         unit test & widget test
    └── lib/
        ├── main.dart, app.dart       entry point, layar kunci, gerbang aktivasi, navigasi
        ├── providers.dart            provider & notifier Riverpod
        ├── core/
        │   ├── config/               pengaturan waktu build (dart-define)
        │   ├── crypto/, security/    hashing SHA-256, verifikasi Ed25519, kunci aplikasi
        │   ├── format/               format tanggal (DueFormat), konversi HTML ke teks
        │   ├── theme/                skema warna, tipografi Poppins, warna urgensi
        │   └── widgets/              komponen bersama, pemilih tenggat, MoodleHtml
        ├── data/local/               basis data SQLite terenkripsi (SQLCipher)
        ├── domain/models/            PersonalTask (+ TaskStatus), Course, LicenseState
        ├── services/
        │   ├── moodle/               klien API, sinkronisasi, sesi/pengumpulan, tipe file, akun
        │   ├── priority/             mesin pengurutan prioritas tenggat
        │   ├── notifications/        pengingat lokal H-3 / H-1
        │   └── license/              klien akun, uji coba, pembayaran QRIS & lisensi offline
        └── features/
            ├── dashboard/            tab Tugas, kalender akademik, editor tugas
            ├── courses/              tab Matkul, halaman matkul, login Moodle
            ├── tasks/                kartu tugas, lembar detail tugas/kuis Moodle
            ├── moodle/               layar pengumpulan & pelacak, browser in-app, lampiran
            ├── account/              lembar akun, paywall, checkout QRIS & tukar serial key
            └── settings/             tab Pengaturan
```

---

## Penyelarasan Roadmap

- **N1 (Selesai):** Pengelola tugas pribadi offline-first. Input cepat, prioritas tenggat otomatis dengan urutan manual, kalender akademik, notifikasi lokal H-3 dan H-1, bebas iklan, penghitung hari aktif lokal, serta impor & pengumpulan tugas Moodle.
- **N3 (Aktif):** Pusat akun berbasis Supabase Auth (terpisah dari kredensial Moodle), uji coba 7 hari terikat perangkat, pembayaran QRIS otomatis via Midtrans (1 Bulan / 1 Semester), penukaran serial key, batas 2 perangkat, verifikasi Ed25519 offline, revalidasi 7 hari, dan masa tenggang offline 14 hari.
