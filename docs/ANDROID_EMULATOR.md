# Android 模拟器（F 盘）

本机模拟器用于先行测试 Flutter 界面、轨迹显示和模拟数据，不替代 CH9141/STM32 的真实 BLE/GATT 验证。

## 安装位置

| 组件 | 路径 |
| --- | --- |
| Android SDK 与 Emulator | `F:\MobileDev\android-sdk` |
| API 37.2 Google APIs x86_64 镜像 | `F:\MobileDev\android-sdk\system-images\android-37.2\google_apis_ps16k\x86_64` |
| AVD 名称 | `Interphone_API_37`（Pixel 7 配置） |
| AVD 用户数据 | `F:\MobileDev\android-avd\Interphone_API_37.avd` |
| Android 用户配置 | `F:\MobileDev\android-user` |

`F:\MobileDev\scripts\Enter-MobileDev.ps1` 将 `ANDROID_HOME`、`ANDROID_USER_HOME`、`ANDROID_EMULATOR_HOME`、`ANDROID_AVD_HOME`、`GRADLE_USER_HOME`、`PUB_CACHE` 与临时目录指向 F 盘。SDK、系统镜像、AVD 磁盘和模拟器缓存均不写入 C 盘。

## 启动与运行

在 PowerShell 中：

```powershell
. 'F:\MobileDev\scripts\Enter-MobileDev.ps1'
$env:ANDROID_SDK_ROOT = $env:ANDROID_HOME
Start-Process -FilePath "$env:ANDROID_HOME\emulator\emulator.exe" `
  -ArgumentList @('-avd', 'Interphone_API_37') -WindowStyle Normal
adb wait-for-device
adb shell getprop sys.boot_completed
```

`sys.boot_completed` 返回 `1` 后，构建并安装 App：

```powershell
flutter build apk --debug
adb install -r build\app\outputs\flutter-apk\app-debug.apk
```

AVD 的名称、镜像和路径可分别用 `emulator -list-avds`、`adb shell getprop ro.build.version.sdk` 与 `F:\MobileDev\android-avd\Interphone_API_37.ini` 核对；如需查看完整 AVD 信息，可运行 `avdmanager list avd`。当前实例运行 Android API 37；模拟器可以用 App 内「模拟接收」创建明确的测试轨迹，不向正常实时界面注入演示数据。
