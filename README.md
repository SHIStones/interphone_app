# 同行对讲 · Interphone

一款 Flutter 写的 Android 对讲机配套 App：通过蓝牙读取 LoRa 对讲网关上报的 JSON，把每台对讲机的位置、信号、电量显示在地图上，并支持离线瓦片地图下载与导入，断网也能看位置。

![构建与测试](https://github.com/SHIStones/interphone_app/actions/workflows/ci.yml/badge.svg)
![最新版本](https://img.shields.io/github/v/release/SHIStones/interphone_app?display_name=tag)
![许可](https://img.shields.io/badge/license-MIT-blue)

| 设备列表 | 设备详情 |
| --- | --- |
| ![设备列表](docs/previews/devices.png) | ![设备详情](docs/previews/device-details.png) |

| 蓝牙扫描 | 数据收发 |
| --- | --- |
| ![蓝牙](docs/previews/bluetooth.png) | ![收发](docs/previews/terminal.png) |

> 截图由界面测试在无网络底图模式下生成，仅用于展示布局；`docs/device-debug` 另有真机调试图。

## 功能

- **设备总览**：本机网关与各对端设备的电量、RSSI/SNR、SOS、经纬度、发送槽号、设备时间与手机接收时间；收到帧数按设备累计。
- **在线状态**：检测周期与离线判定周期数可配（默认 60 秒 / 3 个周期），超过一个周期标“延迟”，超过设定周期数标“离线”——整行变灰、保留上次定位。
- **排序与整理**：按最近收到、信号强度或槽号排列，SOS 设备置顶；长按删除，删除记录在「我的」里可恢复。
- **相对位置**：设备详情给出我相对设备的东向/北向偏移、直线距离，以及设备相对我的八方位与 0–360° 方位角。
- **设备轨迹与接收统计**：设备详情右缘滑出轨迹面板，可按日期时间搜索并展开点位号、接收时间；点击点位跳转并高亮地图位置。轨迹地图放大后显示每个点的序号，全览时用小点避免标注互相遮挡，并以文字标出「开始」「结束」；删除前会再次确认。设备列表和详情展示累计、近一分钟、近一小时接收数与按 LoRa 周期计算的成功率。
- **地图**：全部设备地图与单设备地图，蓝色标记为手机位置；内置在线标准地图（高德，GCJ-02）与卫星影像（Esri），`(0,0)` 视为无定位。
- **指南针**：两处地图左下角都有十字方位与北/东/南/西标注。
- **离线地图**：预览页拖动浏览、轻点落点，右侧滑出下载配置（中心坐标、东西宽/南北高、级别、估算瓦片数与容量），支持暂停/续传/失败重试；也可导入 ZIP（`z/x/y.png`）或栅格 MBTiles。
- **仅离线**：打开后地图数据源切换为手机内离线包，左上角下拉框列出可用包；关掉回到之前的在线底图。
- **蓝牙**：BLE 扫描、名称过滤、连接、通知接收、按 MTU 分包发送；文本/HEX 收发、换行选择、复制/清空/暂停显示；支持跨通知分包与连续 JSON 对象。
- **收发显示合并**：可设「接收合并超时」（默认 50 ms，0 表示关闭），窗口内连续到达的字节显示为一条 RX，和串口助手的习惯一致；解析与设备列表不受影响。
- **调试**：「我的 → 模拟接收」可注入与固件同格式的 CRLF 分帧 JSON；另可生成石家庄塔谈附近四台设备的一小时轨迹，测试定位、统计与地图轨迹功能。
- **设备参数**：协议 1.0 的二进制参数表读写——LoRa、对讲、蓝牙上报周期、蓝牙身份，以及 GNSS 通讯状态、定位卫星数、UTC 时间和定位状态；支持 AT1846S TX/RX 载波校准、发射 deviation、静噪高/低阈值配对写入与 MIC 增益码调节。参数写入需先确认原值与修改值。

## 下载安装

到 [Releases](https://github.com/SHIStones/interphone_app/releases) 下载最新 APK。当前安装包使用调试证书签名，仅供安装试用；正式上架需要自己配置签名。

最低 Android 7.0（API 24），`compileSdk 37` / `targetSdk 36`，含 `arm64-v8a`、`armeabi-v7a`、`x86_64`。首次使用需要授予「附近设备」权限，旧版安卓扫描还需定位权限与系统定位开关。

`v0.4.1`–`v0.4.3` 的 AT1846S 参数 `0x15`–`0x1A` 需要配套固件 V1.2；当前固件读全部返回 31 项参数。载波校准、deviation 和 MIC 增益码均为设备级参数，不按 A/B 通道分别保存；静噪高/低阈值配对设置。接收音量只改变本机扬声器输出，MIC 增益只影响本机发射音频；这些设置均不会提高 RF 灵敏度或信噪比。模拟器验证不替代真实 BLE 对讲机验收。

## 从源码构建

需要 Flutter（本项目用 3.50.2 / Dart 3.14.2 验证）、JDK 21 与 Android SDK 平台 37.0、build-tools 36.0.0。

Android Release 签名与跨电脑保持同一证书的步骤见 [docs/ANDROID_SIGNING.md](docs/ANDROID_SIGNING.md)。签名密钥不会提交到公开仓库；另一台电脑需通过安全方式单独取得同一密钥。

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --release   # 产物 build/app/outputs/flutter-apk/app-release.apk
```

iOS 侧只保留了工程与权限说明，需在 macOS / Xcode 上自行构建和验证。macOS 与 Windows 的 Flutter 桌面端未适配。

可选测试环境变量：

- `REFERENCE_MBTILES`：指向一个栅格 MBTiles，用于跑真实文件导入的回归测试（不设置则该用例跳过）。
- `CAPTURE_UI=1`：让界面测试重写 `docs/previews/*.png` 截图。

## 蓝牙数据协议

固件（`FreeRTOS_LORA_E77/USER/app_bluetooth.c`）通过 BLE 通知输出 CRLF 分帧的 JSON，一次上报形如：

```json
{"list":[
  {"ID":"FEED0001","Time":"12:30:05","lat":38.042,"lon":114.514,"RSSI":-71,"SNR":9,"slot":3,"battery":92,"sos":0}
]}
```

`list[0]` 是本机网关，其余是本次转发的对端。字段含义：

| 字段 | 说明 |
| --- | --- |
| `ID` | 设备编号（八位） |
| `Time` / `timestamp` | 接收机侧时间，非手机时间 |
| `lat` / `lon` | WGS84，`(0,0)` 表示当前协议下无有效定位 |
| `RSSI` / `SNR` | 链路质量；本机项无测量意义，界面显示 `—` |
| `slot` | 500 ms 固定发送偏移编号 |
| `battery` | 电量百分比 |
| `sos` | 一键呼救标记 |

默认 CH9141 服务 `FFF0`、通知 `FFF1`、写入 `FFF2`，连接时会实际发现并校验，也可在设置里指定完整 UUID。发送成功只代表字节写入成功，不代表固件执行了命令。仅支持 BLE GATT，不支持经典蓝牙 SPP。

一帧 JSON 通常超过单条通知的载荷（`ATT_MTU - 3` 字节，默认 MTU 23 时只有 20 字节），所以会被拆成多次通知。接收侧按花括号配对逐字节拼帧，不依赖 CRLF；收发页则按「接收合并超时」把同一时间窗内的分片合成一条显示，避免日志被切碎。

### 参数配置协议（二进制）

同一条透传通道上还跑二进制参数帧，靠首字节区分：`{`（0x7B）是 JSON 遥测，`AA 55` 是上位机请求，`55 AA` 是设备响应或通知。多字节整数一律小端，数值参数固定 4 字节 `uint32`，字符串参数为 ASCII 原文。

| 段 | 字段 |
| --- | --- |
| 请求 | `AA 55` CMD PARAM INST LEN DATA CRC8 |
| 响应 | `55 AA` CMD\|0x80 PARAM INST LEN DATA CRC8 |
| 通知 | `55 AA 05` PARAM INST LEN VALUE CRC8 |

命令码 `0x01` 读单个、`0x02` 写单个、`0x03` 读全部（TLV 列表）、`0x04` 写多个（TLV，整批校验后统一生效）、`0x05` 参数变更通知。CRC-8/SMBUS（多项式 0x07，初值 0，覆盖 CMD 到 DATA），CRC 错或 `LEN > 216` 的帧静默丢弃后重新同步。

参数 ID：`0x00`–`0x26` 如 [蓝牙参数协议说明](docs/config-protocol.md)，`0x23` GNSS 串口通信、`0x24` 定位卫星数、`0x25` UTC 时间、`0x26` 定位状态均只读。

上位机行为：连接后先读 `0x00` 再 `0x03` 拿整表；单条请求 300 ms 超时（设备名/密码 2000 ms，写入后模块复位并断开），最多重试 3 次；请求串行发送，响应按 CMD+PARAM 匹配。写设备名/密码会先收到成功响应再断链，需要重新扫描连接。

完整字段、取值与约束见 [docs/config-protocol.md](docs/config-protocol.md)（与固件文档 `bluetooth_param_protocol.md` 1.0 对应）。

## 地图与坐标

- 原始坐标按 WGS84 保存，仅在 GCJ-02 底图展示或选区下载时转换，选点落回 WGS84 后再写入下载配置。
- 在线底图：内置高德标准地图（GCJ-02）与 Esri 卫星影像，两者都允许小范围下载（逐张请求、默认间隔 200 ms）。
- 公共 OSM 域名在国内网络不可用，因此未作为内置图源。
- 离线包：ZIP 结构为 `sourceId/z/x/y.png`（可带 `jobs/.../manifest.json`），或 TMS 行号的 PNG/JPEG/WebP 栅格 MBTiles；矢量 PBF 不支持。导入限制为 ZIP ≤ 1 GB / 30000 文件 / 单图 8 MB，MBTiles ≤ 2 GB。
- 下载范围 ≤ 200×200 公里、纬度绝对值 ≤ 80°、最多 25000 瓦片，容量只是估算。

## 目录结构

```text
lib/domain/    协议解析（JSON 遥测、二进制参数帧）、蓝牙通道、坐标与地图计算
lib/services/  蓝牙连接、设备状态、参数读写客户端、离线包与下载
lib/ui/        设备、蓝牙、设备参数、地图、离线管理与设置页面
test/          协议、地图、界面与模拟上报测试
android/ ios/  平台工程
docs/          验证记录与真机调试截图
```

## 测试与持续集成

Flutter 3.50.2 / Dart 3.14.2 下 `0.4.3+21` 的 `flutter analyze` 通过；`flutter test` 有 140 项通过、1 项因未设置 `REFERENCE_MBTILES` 跳过。正式 APK 已在 HONOR PTP-AN10 / Android 17 安装并启动，手机只保留正式包；签名、安装及测试边界见 [docs/VALIDATION.md](docs/VALIDATION.md)。F 盘 Android Emulator API 37 的安装与启动方式见 [docs/ANDROID_EMULATOR.md](docs/ANDROID_EMULATOR.md)。

CI 见 [`.github/workflows/ci.yml`](.github/workflows/ci.yml)：推送 `main`、`v*` 标签、PR 与手动触发时，在 Ubuntu 上执行静态分析、测试与覆盖率统计，并构建调试 APK 供下载。历次真机验证记录在 [docs/VALIDATION.md](docs/VALIDATION.md)，版本变更见 [CHANGELOG.md](CHANGELOG.md)。

## 已知限制

- 没有真机对讲硬件时，真实 GATT 收发、断线重连与长时间运行只能靠模拟上报间接验证。
- 手机位置为一次性获取，不做后台持续跟踪；设备页距离基于最后一次获取的手机坐标。
- 没有离线导航、地址检索、后台下载服务；切到后台会暂停下载。
- 目前仅 Android 可用，iOS 与桌面端未适配。

## 免责声明

本项目为个人自用工具，按 MIT 协议「按原样」提供，不对定位精度、通信可靠性或使用后果作任何担保。

内置在线图源（高德、Esri）与第三方瓦片服务受各自服务条款约束：请只下载自己需要的小范围瓦片用于个人离线查看，不要批量抓取或再分发。无线电发射设备的使用请遵守当地法规。

## 许可

[MIT](LICENSE) © 2026 SHIStones

## 相关

- 瓦片下载工具：[SHIStones/tile-map-downloader](https://github.com/SHIStones/tile-map-downloader)
- 主要依赖：[flutter_map](https://pub.dev/packages/flutter_map)、[flutter_reactive_ble](https://pub.dev/packages/flutter_reactive_ble)、[permission_handler](https://pub.dev/packages/permission_handler)、[flutter_map_mbtiles](https://pub.dev/packages/flutter_map_mbtiles)
