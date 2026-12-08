# acikiwir_tasks (Aplikasi Flutter)

Panduan lengkap build, pengujian, dan setup backend tersedia di [README utama](../README.md).

Ringkasan cepat (Windows PowerShell, dari folder ini):

```powershell
$env:JAVA_HOME = "E:\Software\Android\.toolchain\jdk17"
$env:ANDROID_HOME = "E:\Software\Android\.toolchain\android-sdk"
$env:Path = "$env:JAVA_HOME\bin;E:\Software\Android\.toolchain\flutter\bin;$env:Path"
flutter test
flutter build apk --release --dart-define-from-file=../app.env   # -> build\app\outputs\flutter-apk\app-release.apk
```
