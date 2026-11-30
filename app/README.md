# acikiwir_tasks (Flutter app)

Build, test and setup instructions are in the [main README](../README.md).

Short version (Windows PowerShell, from this folder):

```powershell
$env:JAVA_HOME = "E:\Software\Android\.toolchain\jdk17"
$env:ANDROID_HOME = "E:\Software\Android\.toolchain\android-sdk"
$env:Path = "$env:JAVA_HOME\bin;E:\Software\Android\.toolchain\flutter\bin;$env:Path"
flutter test
flutter build apk --release   # -> build\app\outputs\flutter-apk\app-release.apk
```
