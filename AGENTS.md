# Interphone mobile app

- Flutter 3.50.2 / Dart 3.14.2, JDK 21, Android SDK platform 37.0 + build-tools 36.0.0. Android first; keep iOS source compatible, iOS builds require macOS.
- Before build commands, make sure `flutter`, `ANDROID_HOME` and `JAVA_HOME` are on the shell environment.
- Follow the user's reference: pale blue header; bottom navigation 设备 / 蓝牙 / 我的; responsive device rows; device details above a map; lower-right all-device map action.
- On the Bluetooth screen, a rightward swipe from the scan page opens the serial terminal. Also provide a visible navigation action.
- Incoming BLE bytes use CRLF-framed JSON. `list[0]` is the local gateway; remaining entries are received peers. Preserve device coordinates and reception timestamps. `(0,0)` means no usable position under the current protocol.
- CH9141 default GATT UUIDs are FFF0 (service), FFF1 (notify), FFF2 (write), but must be discovered and checked. Sending bytes is not proof of device command execution.
- Keep online maps, offline tiles, device telemetry, and BLE transport independent. Do not bulk download from the public OpenStreetMap tile server.
- Configuration descriptions must be Chinese and include units, valid ranges, and meanings; document in docs.
- Do not inject demo data into the live UI. Test fixtures must be explicitly constructed in tests.
- Validate with `flutter analyze`, `flutter test`, and an Android APK build.
- 版本管理用 git：提交说明写中文，首行一句话概括改动，空一行后用「- 」分行列出具体变化；一个功能或一次修复一个提交，发版时打 `vX.Y.Z` 标签。代码、文档改动与版本号一起提交，构建产物（`build/`、`.dart_tool/`、`*.apk`）不入库。
