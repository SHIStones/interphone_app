# Interphone mobile app

- Flutter / Dart, Android first. Keep iOS source compatible; iOS builds require macOS.
- Load `F:\MobileDev\scripts\Enter-MobileDev.ps1` before build commands.
- Follow the user's reference: pale blue header; bottom navigation 设备 / 蓝牙 / 我的; responsive device rows; device details above a map; lower-right all-device map action.
- On the Bluetooth screen, a rightward swipe from the scan page opens the serial terminal. Also provide a visible navigation action.
- Incoming BLE bytes use CRLF-framed JSON. `list[0]` is the local gateway; remaining entries are received peers. Preserve device coordinates and reception timestamps. `(0,0)` means no usable position under the current protocol.
- CH9141 default GATT UUIDs are FFF0 (service), FFF1 (notify), FFF2 (write), but must be discovered and checked. Sending bytes is not proof of device command execution.
- Keep online maps, offline tiles, device telemetry, and BLE transport independent. Do not bulk download from the public OpenStreetMap tile server.
- Configuration descriptions must be Chinese and include units, valid ranges, and meanings; document in docs.
- Do not inject demo data into the live UI. Test fixtures must be explicitly constructed in tests.
- Validate with `flutter analyze`, `flutter test`, and an Android APK build.
