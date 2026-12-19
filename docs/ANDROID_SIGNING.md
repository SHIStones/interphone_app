# Android Release 签名

本项目的 Android Release 使用固定签名证书，确保不同电脑构建的 APK 可以作为同一应用的更新包。应用 ID 为 `com.shistones.interphone_app`。

## 密钥位置与安全

当前签名文件位于 `android/app/signing/interphone-release.keystore`。该文件由本机 Android 调试密钥复制而来，签名证书 SHA-256 为：

```text
55:72:A6:C3:74:7B:BC:66:90:BE:E5:32:8A:E6:F4:24:E2:34:CC:53:A3:CF:49:82:80:4B:F2:17:AC:DC:11:03
```

仓库是公开仓库，密钥文件被 Git 忽略，不能提交、上传到公开位置或通过聊天发送。请保留一份离线安全备份。此密钥是 Android 默认调试密钥，不适用于面向公众分发或 Play 商店发布；若密钥泄露，任何拿到密钥的人都可以签出可冒充本应用更新的 APK。

## 在另一台电脑使用

1. 克隆仓库并安装项目要求的 Flutter、JDK 和 Android SDK。
2. 通过加密 U 盘、受控私有文件传输或其他安全方式，把同一份 `interphone-release.keystore` 复制到 `android/app/signing/interphone-release.keystore`。不要从公开 Git 仓库取得密钥。
3. 使用 JDK 的 `keytool` 核对证书 SHA-256 与上面的值一致。密钥别名为 `androiddebugkey`，该调试密钥使用 Android 默认口令 `android`。
4. 在项目目录执行 `flutter build apk --release`。

Gradle 检测到上述密钥文件时会用它签名 Release APK。密钥文件不存在时，为了仍允许本地编译，会回退到该电脑自己的 Android 调试密钥；此时构建产物的签名不同，不能覆盖由固定证书签名的已安装版本。请先放好并核对密钥，再打算安装更新。

## 验证证书

Windows PowerShell 示例：

```powershell
keytool -list -v -keystore android/app/signing/interphone-release.keystore -storepass android -alias androiddebugkey
```

查看输出中的 `SHA256`，与本页顶部指纹比较。APK 的版本号仍由 `pubspec.yaml` 管理，与签名证书无关。
