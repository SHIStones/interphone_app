# 同行对讲验证记录

日期：2026-12-10。工程：本仓库根目录。所有命令在已配置 Flutter、Android SDK 与 JDK 21 的终端里执行。

## 0.2.0 蓝牙参数配置协议

需求：按固件文档 `bluetooth_param_protocol.md`（1.0）把参数读写接进 App，让手机可以改对讲机的 LoRa、对讲与蓝牙参数。

改动：

- `lib/domain/config_protocol.dart`（新增）：CRC-8/SMBUS、请求/响应/通知组帧、`0x00`–`0x21` 参数表（名称、类型、范围、步长、选项、只读、A/B 实例）与本地校验；`BleFrameRouter` 逐字节分流 JSON 与 `55 AA` 帧，`0x55` 后不是 `0xAA` 时退回显示，LEN>200 与 CRC 错丢弃并重新同步。
- `lib/services/config_client.dart`（新增）：请求串行（`Future` 链），单条 300 ms 超时、设备名/密码 2000 ms、最多 3 次，写入遇 `0x06` 设备忙 250 ms 后重试（最多 3 次，不占超时预算）；错误码（`0x01`–`0x09`）翻成中文；`0x03` 解 TLV、`0x04` 组 TLV；读响应与 `0x05` 通知更新缓存，`0x10`/`0x11` 按实例分键；`reset()` 让挂起请求立刻以 `ConfigOfflineException` 失败。
- `lib/services/app_state.dart`：`receive()` 改为先 `router.add`，JSON 帧走原解析，配置帧 `flushRx()` 后单独记一条 `[配置] …` 的 RX 并交给 client；新增 `configFrames` / `configErrors` 计数；`_transportConfig` 负责写蓝牙并把请求记成 `[配置] …` 的 TX；断连与切换通道时 `router.reset()` + `config.reset()`。
- `lib/ui/config_page.dart`（新增）：「设备参数」页，分 LoRa / 对讲 / 蓝牙身份三段，打开自动读全部；LoRa 用 `0x04` 批量写（周期+偏移一起校验），对讲逐条 `0x02`（A/B 指定 INST），A/B 另设「读取 A/B 通道」四条单读，蓝牙身份改动合成一条批量写在二次确认后写入；顶部状态条显示连接状态、成功/失败原因，底部显示协议版本、已读项数、超时与错误次数。
- 入口：「我的 → 设备参数」（`config-entry`），本机设备详情页右上角「设备参数」按钮（`device-config-action`）。
- `lib/ui/bluetooth_page.dart`：标题增加「配置 N 帧」，`解析异常` 改用 `router.jsonDrops`。

自动验证：`flutter analyze --fatal-infos --fatal-warnings` 无问题；`flutter test` 112 项全部通过（原 81 项 + 新增 31 项）。

- `test/config_protocol_test.dart`（7 项）：文档第 9 节 8 个示例帧逐字节比对（含请求、响应、通知、错误帧）、小端往返、错误码只在不可打印单字节时成立、单条字节流里 JSON 与两帧配置混排仍各自成立、坏 CRC 后重同步、LEN>200 丢弃、参数表 ID 与范围校验。
- `test/config_client_test.dart`（17 项）：读版本发帧与缓存、超时重试 3 次、迟到响应被忽略且下一条请求正常、错误码转文案、`0x03` 解 TLV、`0x04` 按 ID 升序组帧并在本地生效、A/B 实例分键、通知更新、读全部的 A/B 落在当前通道且不覆盖 A 通道、读全部的错误帧按出错项报错而不是超时、设备忙自动重试且不占超时预算、批量写拒绝通道参数、名称+密码合成一条批量帧、`reset` 立即失败；AppState 集成三项：JSON 与配置帧粘连时都能解析且日志带 `[配置]`、请求经 `ble.write` 发出并记 TX、断连时不挂住。
- `test/config_page_test.dart`（7 项）：读全部填表并显示当前通道、A/B 四条单读按 inst 顺序发出并填表、改周期与偏移后批量写、错误码提示（设备忙）、本地校验拦住「偏移大于周期」且不发帧、未连接时只提示不发送、名称与密码合成一条批量帧并在成功后提示。

固件对照（`FreeRTOS_LORA_E77/USER/app_config_protocol.c`、`app_runtime_config.c`、`app_bluetooth.c`）发现并修掉的四处偏差：

1. 整表命令的响应原来按 `CMD+PARAM` 匹配，而固件在 `0x03`/`0x04` 出错时把 PARAM 填成出错项，会被当成无关帧丢掉、最终走成超时；改为这两条命令只按命令码匹配，并保留出错项用于提示。
2. 读全部的 `0x10`/`0x11` 是「当前通道」的值（固件固定 INST=2），原来写进 A 通道的缓存，会覆盖 A 的真实值；改为落在当前通道，A/B 由「读取 A/B 通道」的 4 条单读取得。
3. 写 LoRa 参数时射频正在发射会回 `0x06`，原本直接报错；改为写入遇忙 250 ms 后重试，最多 3 次且不消耗超时次数（读命令仍然直接报错）。
4. 名称和密码原先是两条 `0x02`，而固件在第一条响应发完就复位模块，第二条必然丢；改成一条 `0x04` 带两个 TLV，只复位一次。

真机验证（HONOR PTP-AN10 / Android 17，对讲机 `07622D31_talkie`，序列号与截图见下）：

- 打开「设备参数」自动读整表：**读取全部参数完成：已读取 20 项参数**，周期 10000 ms、偏移 0、普通/救援频率 462/470 MHz、SOS 普通频道带标志、角色普通终端（`docs/device-debug/config-read-all.png`）。
- 只读行显示固件编译期值：带宽 125 kHz、SF 10、编码率 4/5、前导码 8 符号、当前收发频率 462000000 Hz（`config-read-only.png`）。
- 「当前通道」显示 信道 1 · 亚音 CTCSS 3；「读取 A/B 通道」后 A = 1/3、B = 1/0，界面提示「读取 A/B 通道完成」（`config-channels.png`）。
- 改静噪 8 → 10 点「写入对讲参数」：提示 **写入对讲参数完成**，重新读整表仍为 10（`config-write-ok.png`），随后改回 8。
- 收发页日志把参数帧单独记成 `[配置] …`：`写参数 0x14 静噪 = 08 00 00 00` → `写 静噪 成功`，`写参数 0x10 信道号（B 通道）= 01 00 00 00`，中间夹着正常 JSON 遥测；标题统计 `解析异常 0  配置 24 帧`（`config-log-ab.png`、`config-log-mixed.png`）。

未验证：写设备名/连接密码（会复位模块并断开 BLE）未在真机上执行，只做了单元与界面测试；写完全部参数后未做整机掉电重启确认，Flash 保存由固件 `bsp_config_write_blob` 的返回值代表。

## 0.1.8 收发页按超时时间合并分包

需求：参考串口助手的「超时时间」机制（截图默认 50 ms），在用户设定的时间窗口内收到的字节算作一包，不要拆成多条 RX 显示。

改动：

- `lib/services/app_state.dart`：新增 `rxJoinMs`（默认 50，0～1000，0 表示不合并）、待显示缓冲 `_rxPending`/`_rxPendingText`/`_rxPendingAt` 与 `_rxTimer`。`receive()` 只做三件事——累计字节、喂给 `TelemetryDecoder`、把字节追加到待显示缓冲并重置超时定时器；定时器到期由 `flushRx()` 写成一条 RX，时间戳取窗口内第一个字节的到达时刻。
- `flushRx()` 为公开方法：发送前先刷出，保证 TX 排在已有 RX 之后；断连、重连、切换通道时也先刷出再清空解码状态；`clearTerminal()` 直接丢弃缓冲；`dispose()` 取消定时器。
- `lib/ui/settings_page.dart`：在「设备状态」和「蓝牙收发通道」之间新增「数据收发 → 接收合并超时（毫秒）」，说明只影响显示、不影响解析，校验范围 0～1000。
- `lib/ui/bluetooth_page.dart`：收发页标题追加 `合并 50 ms` / `合并 关闭`，联调时能直接看到当前窗口。
- 新增 `test/rx_join_test.dart`：窗口内三片合成一条、关闭合并时逐条显示、`flushRx` 手动刷出、`clearTerminal` 丢弃缓冲、设置页保存该项，共 5 项。`test/telemetry_test.dart` 的逐字节用例显式关闭合并，保持原断言含义。

自动验证：`flutter analyze --fatal-infos --fatal-warnings` 无问题；`flutter test` 81 项全部通过（原 76 项 + 新增 5 项）。

真机（HONOR PTP-AN10，Android 17，0.1.8+9）确认：

- 设置页新增的「数据收发 → 接收合并超时（毫秒）」默认 50，说明文字写明只影响显示、不影响解析；保存后收发页标题同步为「合并 50 ms」。截图：[设置项](device-debug/settings-rx-join.png)。
- 默认 50 ms 时，对讲机每包约 648 字节的 JSON 完整显示为一条 RX（时间戳取该窗口第一个字节的到达时刻），不再出现 `"battery":` 被切开的两行。截图：[合并 50 ms](device-debug/terminal-rx-join-50ms.png)。
- 把该值改为 0 保存并重连后，同一条 JSON 被拆成两条 RX：`16:41:09.284899` 停在 `"battery":`，`16:41:09.331929` 接着 `100,"sos":0,...`，与用户最初上传的现象一致。截图：[合并关闭](device-debug/terminal-rx-join-off.png)。
- 验证完成后已把设置改回 50 并重新连接，标题恢复为「合并 50 ms」。

操作提醒：设置页保存会主动断开当前蓝牙连接（`saveSettings` 内 disconnect），改完需要回「蓝牙 → 扫描连接」重新连一次才能看到新窗口的效果。

## 0.1.7 开源首发

目标：以 MIT 协议开源，仓库转为公开并发布首个 Release。

改动：

- 新增 `LICENSE`（MIT）与 `CHANGELOG.md`，版本变更从 README 迁出。
- README 改为公开仓库版本：功能、下载安装、从源码构建、蓝牙协议字段表、地图与坐标说明、目录结构、测试与 CI、已知限制与免责声明。
- `docs/VALIDATION.md`、`AGENTS.md` 去掉本机绝对路径，改用通用环境说明。
- `pubspec.yaml` 版本 0.1.7+8，「我的」页脚版本文字同步。

自动验证：`flutter analyze --fatal-infos --fatal-warnings` 无问题；`flutter test` 76 项全部通过（设置 `REFERENCE_MBTILES` 后无跳过项）。

构建：release APK 63,199,635 字节，SHA-256 `4317EE4C6FC1BF798255EDCDAE451D1E607576D24AAAC383DA699F72608409AF`；`aapt2 dump badging` 显示 versionName 0.1.7、versionCode 8、minSdk 24、targetSdk 36、compileSdk 37、三种 ABI；`apksigner verify` 通过（v2，调试证书）；`zipalign -c -P 16` 校验通过。

发布：仓库 `SHIStones/interphone_app` 转为公开（GitHub 识别许可为 MIT），Release `v0.1.7` 附带 `interphone-0.1.7-android.apk`；`main` 与标签推送后流水线两条记录（main、v0.1.7）均触发。

未验证：本轮 `adb devices` 为空（手机未连接），未做真机安装复验，安装体验需在下一次设备在线时补确认；功能代码与 0.1.6 相同，0.1.6 的真机结论仍然有效。

## 0.1.6 检测周期、离线变灰、长按删除与地图方位

用户要求四件事：设备页给一个以秒为单位的默认检测周期，收到数据后按信号强度或槽号排列；设备编号每收到就累计计数，超过周期数没收到就把设备名和颜色变灰、保留上次定位并显示离线；长按设备弹出删除，删掉的设备进“我的 → 删除记录”可恢复；全部设备地图和设备详情的地图预览都要有十字方位并标东西南北。

改动：

- `lib/domain/telemetry.dart`：新增 `Presence { fresh, delayed, offline }` 与中文标签（最近收到 / 延迟 / 离线）、`DeviceRecord.ageSeconds()`、`DeviceRecord.presenceAt(now, periodSeconds, cycles)`——`age <= period` 为 fresh，`age > period * cycles` 为 offline，中间为 delayed。
- `lib/services/app_state.dart`：`detectSeconds`（默认 60，5–3600）、`offlineCycles`（默认 3，2–20）、`deviceSort`（`DeviceSort { recent, rssi, slot }`）、`packets`（每设备累计帧数）、`deleted`（`DeletedDevice`，最多 50，带原名与帧数）。`devices` 排序改为 SOS 优先 → 所选排序（rssi 降序 / slot 升序）→ 最近收到；新增 `packetsOf`、`presenceOf`、`stateOf`、`remove`、`restore`、`purgeDeleted`；`saveSettings` 改为接收检测周期、周期数、排序与三个 UUID。持久化键 `detect_seconds`/`offline_cycles`/`device_sort`/`packets`/`deleted`，旧键 `freshness_seconds` 仍作回退读取。
- `lib/ui/home.dart`：设备行显示“收到 N 次”；离线行套 `Opacity(0.55)` + 灰度矩阵 `ColorFiltered` 变灰，状态文本 `Key('state-<id>')`；行 `Key('device-row-<id>')` 绑定长按删除；“我的”新增 `deleted-entry`（副标题显示可恢复台数）。
- `lib/ui/deleted_page.dart`（新增）：删除确认 sheet（`delete-device-confirm`，说明“随时可以在我的 → 删除记录里恢复”）与删除记录页（`deleted-<id>` 行、`restore-<id>` 恢复按钮、AppBar “清空”二次确认）。
- `lib/ui/settings_page.dart`：“设备状态”段改为检测周期、离线判定周期数、设备排列三个控件，并注明 SOS 始终置顶。
- `lib/ui/map_view.dart`：新增 `MapCompass`（`map-compass`，66 px 白底圆、十字 + 红色北向三角 + 北/东/南/西四字，Semantics 说明“地图上方为北”），放在 `DeviceMap` 的 `Positioned(left: 10, bottom: 26)`，全部设备地图与设备详情预览同时生效。

同时修掉地图空白：`onMapReady` 里立刻 `fitCamera` 时首帧尚未布局，flutter_map 的视口是 0×0，只按一个错误相机请求了 1–4 张瓦片，表现为首屏空白、拖一下才出图（切换“仅离线”回在线同样复现）。改为 `addPostFrameCallback` 后再 fit。另把 `AllDevicesMapPage` 的 `DeviceMap` key 带上图源、包 id 与 `offlineOnly`，切换数据源时重建地图。

自动验证：`flutter analyze` 无问题；`flutter test` 76 项全部通过（新增 `test/presence_test.dart` 4 项：presence 分档与标签、SOS 优先的三种排序、删除→恢复→清空保留帧数与别名、收帧累计；`test/ui_test.dart` 新增 1 项：离线行变灰、长按删除、删除记录恢复、两处地图都有指南针与四向文字）。`test/maps_test.dart` 三处临时目录清理改为带重试的 `_deleteTemp`，消除 `errno 145`（目录不是空）偶发失败；连续两轮全量测试均 76 项通过。

真机（HONOR PTP_AN10，Android 17，0.1.6+7）确认：

- “设置”里把检测周期设 5 秒、离线判定设 2 个周期后，注入 4 台模拟设备，10 秒不再上报即全部变灰并显示“离线”，电量与最后一次定位仍保留。截图：[离线变灰](device-debug/device-offline-grey.png)、[设置项](device-debug/settings-detection-period.png)。
- 设备排列切到“按信号强度由强到弱”，列表为 FEED0001(—) → FEED0002(−71) → FEED0003(−88) → FEED0004(−103)，与注入的 RSSI 一致；行内“收到 3 次”随每次注入递增。截图：[计数与排序](device-debug/device-list-counts.png)。
- 长按 FEED0004 弹出删除确认，确认后列表剩 3 台；“我的”显示“删除记录 1 台可恢复”，进入可见 FEED0004 与删除时间，点“恢复”后回到列表。截图：[长按删除](device-debug/device-longpress-delete.png)、[删除记录](device-debug/device-deleted-records.png)、[我的入口](device-debug/device-profile-deleted-entry.png)。
- 全部设备地图与 FEED0002 详情页地图左下角均出现指南针（北红箭头朝上、东在右、南在下、西在左）。截图：[全部设备地图](device-debug/map-standard-first-open.png)、[详情页地图](device-debug/device-details-map-compass.png)。
- 地图首屏空白已修：打开“全部设备地图”直接显示高德标准地图瓦片（天安门一带），不再需要拖动；“仅离线”打开显示所选离线包瓦片、关掉立即回到在线底图并重绘。截图：[离线包瓦片](device-debug/map-offline-pack-tiles.png)。
- 验证结束后把检测周期恢复为 60 秒、离线判定 3、排列“最近收到优先”。

已知行为：删除后恢复的设备沿用删除前最后一次接收时间，若已超过离线周期，恢复出来就是灰色“离线”，直到它再次上报。

0.1.6 release APK 构建、v2 签名与 16 KB zipalign 检查通过，真机 versionName 0.1.6、versionCode 7。交付文件 `releases/interphone-0.1.6-android-trial.apk`，大小与 SHA-256 见 `interphone-0.1.6-build.json`。

## 0.1.5 设备详情页的相对位置

用户要求：设备信息页要显示“我的位置相对于这个设备”的东向距离、北向距离和直线距离，以及“这个设备相对于我的位置”的方位。

改动：

- `lib/domain/telemetry.dart`：新增 `GeoOffset`、`geoOffset()`（局部切平面，东向按平均纬度取 `R·cosφ`）、`compassLabel()`（八方位）、`signedMeters()`、`formatMeters()`。距离在 1 km 内给 `m`、超过给 `km`，与既有“距手机”口径一致；两点相距 0.5 m 内视为同一位置，方位显示 `—`。
- `lib/ui/home.dart`：设备详情页经纬度下方新增 `device-relative-block`，三行——`我相对设备 东 ±x · 北 ±y`、`直线距离`、`设备方位 八方位 + 角度（从我看向设备）`，并附一行口径说明（正值为我位于设备东/北侧，方位以正北 0° 顺时针）。手机未定位或设备无有效位置时只显示提示，不残留旧数值。
- 测试：新增 `test/relative_position_test.dart`（正东 1 km 得 +1000/0/90°、正北 0°、南北互换变号、西南 225°、重合点无方位、与 `distanceMeters` 一致、八方位边界与格式化）；`test/ui_test.dart` 新增用例校验详情页四行文本、`直线距离` 与 `距手机` 数值一致、以及无手机定位时的提示。

自动验证：`flutter analyze` 无问题；`flutter test` 71 项全部通过。

真机（HONOR PTP_AN10，Android 17）确认：注入 4 台模拟设备后打开 FEED0002，详情页显示 `我相对设备 东 -175 m · 北 -389 m`、`直线距离 427 m`、`设备方位 东北 024°（从我看向设备）`，与固件偏移（手机为中心 −0.0020° 经度、−0.0035° 纬度）手算一致；列表里“距手机 427 m”与详情页直线距离相同。截图：[详情页相对位置](device-debug/device-relative-position.png)。

同机（本机网关 FEED0001，与手机坐标相差约 0.1 m）显示 `东 +0 m · 北 +0 m`、`直线距离 0 m`、`设备方位 同一位置`，没有出现 0.0° 这类无意义方位。截图：[重合位置](device-debug/device-relative-same-spot.png)。

0.1.5 release APK 构建、v2 签名及 16 KB zipalign 检查通过，真机 versionName 显示“同行对讲 0.1.5”。交付文件 `releases/interphone-0.1.5-android-trial.apk`，大小与 SHA-256 见 `interphone-0.1.5-build.json`。真机在打包收尾时从 adb 掉线（`adb devices` 为空），安装与截图验证均发生在掉线前。

## 0.1.4 离线包选择、内置图源下载与模拟上报

用户在本轮提出三件事：地图页（全部设备地图）打开“仅离线”后，左侧下拉框应换成手机里可用的离线地图包；“软件我是自用的，就按照你的方式改吧”即接受把内置高德/Esri 图源开放小范围下载；并希望能模拟接收蓝牙数据看实际效果。

改动：

- `lib/ui/map_view.dart`（`AllDevicesMapPage`）：`maps.offlineOnly` 为真时把图源下拉框换成离线包下拉框（key `offline-pack-dropdown`），条目来自 `maps.packs`；打开开关且未选包时自动选第一个；包列表为空时下拉禁用并提示“还没有离线地图。在‘离线地图’里导入或下载一个，再回来选择。”。
- `lib/services/map_store.dart`：新增 `_online` 记住最近使用的在线底图。`setOffline(false)` 清空 `selectedPack`，当前图源 `url` 为空时回退到 `_online`；`initialize()` 读盘后归一化 `!offlineOnly → selectedPack = null`。修掉一个真 bug：原来关掉“仅离线”后仍会用 MBTiles 供瓦片，因为瓦片层只看 `selectedPack?.mbtilesFile`。
- `lib/domain/map_models.dart`：amap 与 esri 增加 `downloadable: true`；`download_preview_page.dart` 底部提示按是否可下载二选一。
- 新增 `lib/domain/sample_report.dart`：`simulatedIdPrefix = 'FEED'`，`simulatedReportFrame` 生成 CRLF 结尾的固件同格式 `{"list":[...]}`（4 台：本机网关 + 3 台成员，含 18% 低电量；`sos: true` 追加 6% 电量求救设备），`simulatedUpdateFrame` 只更新两台成员位置。
- 新增 `lib/ui/simulate_sheet.dart` 与 `lib/services/app_state.dart` 的 `forget(test)`：模拟 sheet 四个动作都走 `state.receive(utf8.encode(frame))` 真实解码路径，因此设备记录、地图标记与收发日志一并更新；清除只删 `FEED` 前缀记录。
- 入口放在“我的”页显式列表项 `simulate-entry`，不向实时 UI 自动注入演示数据（符合 AGENTS.md）。

自动验证：`flutter analyze` 无问题；`flutter test` 63 项全部通过（新增：仅离线切换离线包、模拟上报注入与清除、模拟帧解析）。

真机（HONOR PTP_AN10，Android 17）逐屏确认：

- “我的”页出现“模拟接收（调试）”入口与版本“同行对讲 0.1.4”。截图：[模拟入口](device-debug/simulate-entry.png)。
- 模拟 sheet 顶部文案显示“中心取手机位置”，说明手机定位已就绪；点“模拟 4 台设备上报”后切到设备页：FEED0001（本机、92%、蓝牙已断开）、FEED0002 76%/427 m、FEED0003 43%/461 m、FEED0004 18%（红色）/540 m，时间戳与信噪比字段齐全。截图：[模拟设备列表](device-debug/simulated-devices.png)、[模拟面板](device-debug/simulate-sheet.png)。
- 全部设备地图：卫星影像下 4 个标记落在实际建筑与道路上，“我的位置”蓝色点在中心；切标准地图（高德，GCJ-02）后街道与地名正常显示，标注按当前图源坐标转换。截图：[卫星标记](device-debug/map-satellite-markers.png)、[标准地图](device-debug/map-standard-amap.png)。
- 打开“仅离线”：下拉框从“标准地图/卫星影像”换成离线包列表，自动选中“My Map”，署名变为“本地地图包 · 仅显示已下载瓦片”，底图来自 MBTiles。截图：[离线包下拉](device-debug/map-offline-pack-list.png)、[离线包瓦片](device-debug/map-offline-pack-tiles.png)。
- 内置图源下载端到端跑通：下载预览页中心为手机坐标 `37.998940 / 114.483055 · 手机定位`，面板图源“标准地图”、提示改为“下载会逐张请求瓦片，请只取自用的小范围，遵守图源服务条款。”，估算 `186 张 · 约 7.3 MB`，“开始下载”可用。截图：[内置源面板](device-debug/download-panel-builtin-source.png)。
- 下载进度页实时显示“离线区域 · 标准地图 · GCJ-02 · 12～16 级 · 下载中 · 可用 16/186 张 · 失败 0”，约 45 秒后变为“已完成 · 可用 186 / 186 张 · 失败 0”。截图：[下载进度](device-debug/download-progress.png)。
- 新包出现在“仅离线”下拉里（My Map、离线区域），选“离线区域”后只显示该区域已下载瓦片，4 个标记仍在；关掉“仅离线”自动回到上一次的标准地图高德底图，未再沿用离线瓦片（验证 `map_store` 的 `_online` 回退）。
- “模拟位置更新”后再看：FEED0002、FEED0003 时间戳变为 17:25:41、电量与距离同步变化，设备列表按最近收到重排、旧记录标“历史数据”；地图上两个标记移动到新位置。截图：[更新后的设备列表](device-debug/simulated-devices-updated.png)、[更新后的地图标记](device-debug/map-position-update.png)。
- 面板按钮的点击区域曾误判：uiautomator 语义节点显示“估算容量/开始下载”在 y≈2343–2511，而不是按截图比例推算的 2584；按语义坐标点击后估算与下载均正常。后续用语义 dump 取坐标，不再按截图比例硬推。

0.1.4 release APK 构建、v2 签名及 16 KB zipalign 检查通过，`adb install -r` 升级保留原有地图包。交付文件 `releases/interphone-0.1.4-android-trial.apk`，大小与 SHA-256 见 `interphone-0.1.4-build.json`。

## 0.1.3 下载预览页与标准地图修复

用户要求：把“下载地图区域”原来的表单（图源、地图包名称、中心坐标、宽高、级别、估算、开始下载）改成在线地图预览页，可切换标准地图与卫星影像；下载配置改到右侧滑出面板；预览中心等于手机实际定位，无定位时用北京天安门；下载配置经纬度初始为手机坐标；在预览里轻点地图落点，下载中心改为该点坐标，即自定义下载区域；同时解决地图页标准地图空白。

标准地图空白的根因在真机网络上确认，不是代码渲染问题：`adb shell ping tile.openstreetmap.org` 解析到 `199.16.158.12` 后 3 个包全部丢失，`curl` 对 `tile.openstreetmap.org` 12 秒超时、0 字节；同一时刻 `webrd01.is.autonavi.com` 返回 200、8491 字节、70 ms，`server.arcgisonline.com` 的 Esri 影像 200 但 5.5 秒，`tile.openstreetmap.de` 200、2.8 秒。国内网络下 OSM 主域名被污染不可达，所以内置“标准地图”改用高德瓦片（GCJ-02，maxZoom 18，署名“© 高德地图”，图源 `id: amap`），并移除 `id: 'osm'`。旧安装保存的 `source: 'osm'` 在新版本里找不到时会自然回落到第一个图源，不需要迁移代码。电脑端访问 OSM 正常（可能走代理），不能作为判断依据。

改动：

- `lib/domain/map_models.dart`：默认图源改为 amap + Esri 影像；新增 `beijingCenter`、`inGcj02Bounds`、`wgs84FromSourcePosition`（GCJ-02 反算，6 次不动点迭代）、`defaultDownloadCenter`、`regionRect`。
- 新增 `lib/ui/download_preview_page.dart`：整页 FlutterMap + 在线瓦片，顶部切换标准地图/卫星影像，顶部中心胶囊显示当前中心与来源（手机定位/北京天安门（未定位）/地图选点）；轻点地图落红色圆点，按所选图源 datum 反算回 WGS84 写入下载配置；右侧竖排“下载设置”tab 滑出面板；手机位置用蓝色圆点；按宽高画选区多边形。
- 新增 `lib/ui/source_editor_page.dart`：把 `SourceEditor` 从 `offline_page.dart` 迁出，两个页面共用，避免循环依赖。
- `lib/ui/offline_page.dart`：删除旧的 `DownloadEditor`、`SourceEditor`，跳转改为 `DownloadPreviewPage`。
- 测试：新增 `test/download_preview_test.dart`（GCJ-02 往返、天安门默认中心、选区矩形、手机定位起点 + 选点反算、面板估算、无定位回落与切图源保持中心）；`ui_test.dart`、`offline_flow_test.dart`、`maps_test.dart` 按 GCJ-02 默认源与 amap 修正。

自动验证：`flutter analyze` 无问题；`flutter test` 60 项全部通过（含设置 `REFERENCE_MBTILES` 后的真实参考 MBTiles 用例；未设置该变量时该项跳过）。

真机（HONOR PTP_AN10，Android 17）逐屏确认：

- 地图页切“标准地图”正常显示高德街道瓦片和地名（石家庄站、塔坛等），蓝色“我的位置”正确，右下署名为“© 高德地图”。截图：[标准地图预览](device-debug/preview-standard-map.png)。
- 下载预览页初始中心等于手机坐标（`37.99894, 114.48306 · 手机定位`）；切卫星影像后瓦片正常，拖动有效，轻点后中心变为 `37.98516, 114.47340 · 地图选点`，红点跟随、蓝色手机点保留。截图：[卫星影像选点](device-debug/preview-satellite-tap.png)。
- 右侧面板显示图源“标准地图”、坐标 `37.985159 / 114.473397`、宽高 5/5、级别 12–16；点“估算容量”得到 `189 张 · 约 7.4 MB（按每张 40 KB）`。截图：[下载配置面板](device-debug/preview-settings.png)。
- 内置图源不开放批量下载，“开始下载”保持禁用并显示“内置图源只用于在线预览，批量下载需先添加允许下载的图源”。
- 缩放切换后偶发一整屏只有空白方格（瓦片仍在请求中），等待或重新进入即恢复；这是瓦片加载中的占位，不影响已加载级别。

0.1.3 release APK 构建、v2 签名及 16 KB zipalign 检查通过。交付文件 `releases/interphone-0.1.3-android-trial.apk`，大小与 SHA-256 见 `interphone-0.1.3-build.json`。

## 0.1.2 手机位置修复

用户反馈：手机定位成功后，地图仍提示暂无设备位置，没有“我的位置”标记。原因是旧版标记只遍历对讲机记录，空状态也只统计对讲机；此外离线包中心优先于手机位置，异步首次取得手机坐标时没有自动调整视角。

修复：

- 手机使用独立蓝色“我的位置”标记，不混入对讲机列表及数量。按当前图源坐标体系显示，原始坐标保持不变。
- 没有对讲机位置时优先在手机坐标打开地图，包括离线图源。没有手机坐标时，进入全部设备地图发起一次定位；异步取得坐标后显示标记并居中。
- “回到我的位置”按钮立即回到已有坐标并重新定位，定位成功后更新视角；定位失败显示提示。定位状态由地图直接监听。
- “显示全部位置”包含手机及对讲机，单设备详情保持对讲机视角。常规数据刷新不会不断把用户拖动的地图拉回。
- 手机位置图标的中心与实际坐标对齐；离线包外仍可显示坐标标记，但没有对应底图的区域不能显示当地街道。

验证：完整自动测试 55 项通过，静态分析无问题。新增在线/离线手机标记、GCJ-02 显示坐标转换、手机位置优先于离线包中心、延迟定位、定位刷新按钮、全部位置范围和详情视角测试。标记锚点细化后，7 项界面测试再次通过。

真机：已成功更新 HONOR PTP_AN10，安装清单确认 0.1.2 / versionCode 3。进入地图后成功自动获取手机位置，显示“手机已定位”和蓝色“我的位置”；切换卫星图后实际显示该位置周边底图，点击“回到我的位置”完成定位刷新。手机 UI 与截图确认旧空状态消失；本次应用 Flutter/AndroidRuntime 错误日志没有新的相关错误。截图：[0.1.2 手机定位地图](device-debug/phone-location-012.png)。

0.1.2 release APK 构建、v2 签名及 16 KB zipalign 检查通过。交付文件为 `releases/interphone-0.1.2-android-trial.apk`，SHA-256 和文件大小见同目录 `interphone-0.1.2-build.json`。OSM 在本次手机网络下未显示的问题，已在 0.1.3 换成高德瓦片后解决；没有真实对讲机的连接收发验收仍待硬件。

以下为 0.1.1 的地图、蓝牙扫描及断网验收记录。

## 自动验证

- `flutter analyze`：无问题。
- `flutter test`：105 项通过（0.2.0 基线），包含 `REFERENCE_MBTILES` 指定的真实参考文件导入。
- Android release 最终构建成功，`apksigner verify --verbose --print-certs` 通过（v2），`zipalign -c -P 16 4` 通过。最终交付包为 `releases/interphone-0.1.1-android-trial.apk`，大小与 SHA-256 记录在同目录 `interphone-0.1.1-build.json`。
- 界面预览：`previews/devices.png`、`device-details.png`、`bluetooth.png`、`terminal.png`。已检查 360 px 小屏、1.5 倍文字，以及键盘显示时发送区域的布局。

协议测试覆盖所有字节边界的 JSON 分包、UTF-8、连续 JSON、缩进 JSON、嵌套/转义、过大帧、非法字段、无定位、接收时间、设备合并、发送失败、HEX 和距离计算。

BLE 测试使用可控平台替身，覆盖 CH9141/自定义配置优先、旧版唯一写通道识别、歧义拒绝、手动通道校验、连接切换、取消、旧回调、分包写入和 UI 手动选择。不能替代真实蓝牙硬件验证。

地图测试覆盖 WGS84→GCJ-02 控制点、有限范围与瓦片数量限制、跨日期线 ZIP 中心、ZIP 路径保护、有效图片导入、MBTiles TMS 与重启恢复、无效元数据拒绝、删除选中包后恢复在线。下载使用模拟 HTTP 响应测试 429 重试、暂停/续传、不重复请求已有瓦片、坏图片失败及修复。

0.1.1 新增回归测试：通过真实 `NetworkTileProvider` 和模拟 HTTP 客户端验证图片解码、瓦片 URL 与 User-Agent 传递；验证本地瓦片和仅离线缺失瓦片分支；验证空设备列表时离线地图初始级别及放大/缩小操作。

## 真实参考文件

读取并通过生产导入入口验证：

`目标位置/target_location\data\map.mbtiles`

- 大小 106,012,672 字节。
- 栅格 PNG，6,428 个瓦片，缩放级别 3～18。
- 数据库元数据原始名称 `My Map`。
- 测试临时副本位于 F 盘并在测试后移除；原文件未改动，也未打包到 APK。
- 已通过手机系统文件选择器从 `Download/000-Interphone/reference.mbtiles` 导入，并完成关闭 Wi-Fi 和移动数据后强制停止、重启、显示与缩放验证。原始文件和手机导入的地图包均保留。
- 导入与读取通过，不代表每个地图位置/级别覆盖完整；超出包内覆盖范围不会产生新的细节。

## 手机调试结果

设备为用户 USB 连接的 HONOR PTP_AN10，Android 17 / API 37，物理屏幕 1280×2800、density 560。最终通过安装清单确认版本为 0.1.1、versionCode 2。

| 检查项 | 实际结果 |
| --- | --- |
| USB 更新与冷启动 | 成功安装，已有地图包在更新和重启后保留 |
| 在线卫星影像 | Esri 影像实际显示；截图见下方 |
| 标准地图 OSM | 当前手机网络下未显示；根因尚未确定，不能标记通过 |
| MBTiles 导入 | 系统文件选择器导入真实参考地图，6,428 个瓦片 |
| 断网离线地图 | 同时关闭 Wi-Fi 和移动数据，强制停止后重新启动；地图街道显示、放大按钮通过 |
| 网络恢复 | 验证后恢复 Wi-Fi 和移动数据，两项系统状态均为 1 |
| 页面与地图控件 | 检查页面导航、无设备状态、图源切换、放大/缩小及地图显示 |
| 蓝牙扫描 | 允许附近设备权限后发现周边设备；停止扫描可用，未连接无关设备 |
| 收发页面 | 向右滑动进入收发页；未连接时发送按钮禁用 |
| 手机定位 | 已授予精确定位权限，成功获取手机位置 |
| 运行错误 | 修复后检查本次地图流程的应用 Flutter/AndroidRuntime 错误日志，未出现新的相关错误 |

真机发现并修复了 `LocalFirstProvider` 调用当前 `NetworkTileProvider.getImage` 引发 `UnimplementedError` 的问题。现改用支持取消加载的接口，并传递 User-Agent。增加地图缩放按钮；参考离线包默认以 14 级打开，避免原先以 3 级打开时难以浏览街道。

真机证据：[在线卫星图](device-debug/satellite-final.png)、[断网后重启的离线地图](device-debug/offline-no-network.png)。这些截图来自实际手机，不含演示设备。

## 技术与发行状态

Flutter 3.50.2 / Dart 3.14.2，JDK 21，Android compileSdk 37，依赖由 `pubspec.lock` 锁定。Android SDK 35/36/37 与 CMake、NDK、Gradle、Dart 缓存均在 F 盘。

APK 是 0.1.4+5 联调试用版，release 编译，使用调试证书签名。商店签名、上架资料和应用商店发布未配置。默认项目标识 `com.shistones.interphone_app`，显示名“同行对讲”。

通过 APK 实际清单确认：最低 Android API 24（Android 7.0），targetSdk 36，compileSdk 37，包含 arm64-v8a、armeabi-v7a、x86_64 三种架构。

iOS 工程保留蓝牙和定位使用说明，当前 Windows 环境未构建 iOS。日后需在 macOS / Xcode 验证插件、权限、沙盒文件路径和真机连接。

## 尚需真机验收

2026-12-18 已连接一台对讲机完成 BLE 参数读写与 GNSS 诊断验收，详见本文末尾。仍未验证：

1. App 权限拒绝后再授权，以及系统蓝牙开关关闭/恢复期间 App 自动恢复的完整流程。
2. 超过 MTU 的通知拆包、长时间连续运行、切后台后的 BLE 行为；本轮已验证实际 GATT 参数读写、FFF1 通知及重连后读取。
3. 当前只有一台实机，GNSS 有串口数据但尚无定位；多台设备间的 LoRa 成功率、有效坐标轨迹与地图同步仍待有定位和第二台设备时验收。
4. 手机侧 ZIP 导入流程；MBTiles 导入、断网冷启动及缩放已经通过。
5. 手机内区域下载已在 0.1.4 用高德图源跑通一次 186 张（估算 7.3 MB，实际约 45 秒、失败 0）；断网续传、切后台暂停恢复、存储空间不足提示与大范围限流仍未验证；在线图源在用户网络的可访问性已确认（高德可达、OSM 不可达）。
6. 数据收发页的任意文本由固件实际执行/回显仍未验证；这与本轮已通过的参数配置协议读写是两条不同路径。

## 可复现命令

```powershell
# 先准备 Flutter、Android SDK 与 JDK 21 的环境变量
Set-Location interphone_app
flutter analyze
$env:CAPTURE_UI = '1'
$env:REFERENCE_MBTILES = '目标位置/target_location\data\map.mbtiles'
flutter test
flutter build apk --release
```

预览截图仅使用测试记录，关闭网络底图绘制以保证测试稳定；实际 App 默认显示在线图层或用户选中的离线瓦片。

## 持续集成（GitHub Actions）

远端 `https://github.com/SHIStones/interphone_app`（私有）已接入流水线 `.github/workflows/ci.yml`：push 到 `main`、`v*` 标签、Pull Request 和手动触发都会执行。

- 环境：ubuntu-latest + JDK 21（temurin）+ Flutter 3.50.2（stable，启用缓存）+ Android SDK 平台 `platforms;android-37.0` 与 `build-tools;36.0.0`。
- 步骤：`flutter pub get` → `flutter analyze --fatal-infos --fatal-warnings` → `flutter test --coverage` → awk 汇总行覆盖率 → `flutter build apk --debug` → 上传覆盖率报告与调试包（保留 7 天）。
- 首次运行（提交 `cc0d8a0`）因平台包名写成 `platforms;android-37` 失败，改为 `platforms;android-37.0` 后通过。
- 最近一次通过：提交 `20f9a59`，运行 [48443623742](https://github.com/SHIStones/interphone_app/actions/runs/48443623742)，全部 11 个步骤成功；静态检查 0 问题，测试 75 通过 1 跳过（CI 未提供参考 MBTiles，故跳过），行覆盖率 75.0%（2248/2997），调试包成功构建，产物 `interphone-debug`（约 94 MB）可下载。

## 0.2.1 蓝牙上报周期（0x22）真机验证

对讲机 `07622D31_talkie`（固件含 `0x22`，读全部返回 21 项），HONOR PTP-AN10，release 包：

- 打开「设备参数」自动读回：`蓝牙上报周期` 30000 ms，输入框下方换算「30 秒」。
- 点「写入上报周期」写入 15000：设备回执成功，页面提示「写入蓝牙上报周期完成」；收发页可见 JSON 上报间隔由 30 秒变为 15 秒（10:04:18.538 → 10:04:33.536）。
- 再写 20000：第一次点击遇到设备偶发不应答（探活/写超时，页面红字提示「设备没有应答『协议版本』」），再点一次写入成功，JSON 间隔变为 20 秒（10:11:22.532 → 10:11:42.542）；重开页面读回 20000 一致。
- 写帧 `AA 55 02 22 00 04 98 3A 00 00 31` 对应 15000 ms；写前探活为读 `0x00`；超时后 30 条重同步帧能把设备解析器推回帧头恢复应答。写 0 / 86400001 由 App 本地拦截，不发帧。

## 0.3.0+17 手机与 STM32 真机联调（2026-12-18）

手机 HONOR PTP-AN10（Android 17 / API 37），固件设备 `07622D31_talkie`，目标芯片 `STM32WLE5CC`。手机初始系统蓝牙关闭；打开后 App 扫描到设备并连接，RSSI 约 -50 至 -56 dBm。Android GATT 返回连接成功、服务发现成功、MTU 200，并启用 FFF1 通知；App 显示「配置通道已启用」。

| 验证项 | 实测结果 |
| --- | --- |
| App 安装 | `adb install -r` 保留应用数据更新至 `0.3.0+17`（versionCode 17） |
| 参数整表 | 旧固件读回 21 项；刷入本工作树固件后读回 25 项，读取完成 |
| 静噪读写 | 初值 8；确认后写 9 并重新读取为 9；再写回 8，重新读取仍为 8 |
| GNSS 诊断 | 串口通讯正常、卫星数 0、UTC 有效、定位状态「搜索中」；无有效位置属当前无定位结果，不是 BLE 读取失败 |
| 实时遥测 | 连接后收到本机网关 BLE JSON，设备收取时间刷新；旧设备 `07621BE2` 未在线 |
| 本机统计 | 本机网关每 5 秒 BLE 自报曾被误算成 LoRa 接收；现在依据已持久化的 `lora_tx` 标记识别，冷启动/断连后仍显示「自身 BLE 上报不计入 LoRa 收到数」 |
| 实时轨迹 | 当前 GNSS 0 颗卫星且无有效位置，未产生真实轨迹；多设备 LoRa 统计需要第二台设备，未标记通过 |

旧固件仅返回 21 项，缺少源码和协议定义中的 `0x23`–`0x26` GNSS 四项；这是设备固件版本落后，不是 App TLV 解析失败。Keil ARMCLANG 6.13.1 重建当前固件为 0 错误、0 警告；J-Link 对 `STM32WLE5CC` 下载 86,016 字节并完成 Program & Verify。写入前备份整片 256 KB，FlashDB 参数区 `0x0803E000`–`0x0803FFFF`（8 KB）烧录前后 SHA-256 一致，LoRa 周期、蓝牙上报周期、设备名和静噪等设置保留。

最终版本重新打开「设备参数」读取 25 项成功；GNSS 实读为通讯正常、0 颗卫星、UTC `2026-12-18 01:12:45.188`、搜索中。COM7 是 J-Link CDC，不输出应用日志；固件 USART1 专用于 CH9141K 蓝牙透传。

## 0.3.0+17 GNSS、轨迹日历与位置模拟

- GNSS 区域新增「刷新 GNSS 状态」，仅顺序读取参数 `0x23`–`0x26`，不触发整表读取；单元测试核对仅发送四条单项读请求。
- App 固定中文 `zh` 界面本地化；设备轨迹日期和时间对话框显示中文标题、按钮和星期。
- 模拟接收默认中心设于石家庄塔谈；「模拟位置更新」沿塔谈南大街周边约 3 km 路线往返，每帧更新网关和 3 台成员，位置点按手机接收时刻持续保存。
- 更新间隔可设 1–3600 秒，默认 5 秒；可选同步模拟手机定位。停止模拟或关闭面板后恢复打开模拟前的手机定位，不影响设备真实 BLE/GNSS 数据。
- 自动验证包括 GNSS 单项刷新、日期弹窗中文、路线端点间距约 3 km、周期轨迹累积及手机定位恢复。
- HONOR PTP-AN10 实测：参数页单独刷新 GNSS 后仍显示整表 25 项、超时 0、错误 0；GNSS 值更新为通讯正常、0 颗卫星、UTC 有效、搜索中。
- 轨迹日期弹窗实测显示「选择日期」「12月18日周五」「取消」「确定」。
- 位置模拟间隔设为 1 秒并勾选「同时模拟手机位置」；状态显示持续更新，退出面板后手机位置恢复原先未定位状态。设备详情 `FEED0002` 一键搜索到 42 个位置点，累计轨迹约 1.14 km；该时长尚未走完整个 3 km 路线。
- 后续实机复测：重新扫描并连接 `07622D31_talkie` 后，设备参数整表读取 25 项成功；单独刷新 GNSS 后 UTC 更新至 `2026-12-18 04:24:27.040`，通讯正常、0 颗卫星、定位状态「搜索中」。
- 手机定位服务已开启且精确定位权限已授权；首次请求曾在 20 秒后超时，稍后于 12:28:04 成功取得石家庄附近的手机定位。该延迟是手机定位首次获 fix 的环境表现，与 BLE 参数读取无关；实机随后已断开，未继续依赖手机完成本地验证。

同轮验证：`flutter analyze` 无问题；138 项 Flutter 测试通过，1 项参考 MBTiles 用例因未设置 `REFERENCE_MBTILES` 跳过；Release APK 构建并安装成功。固件 `run_config_protocol_test.py`、`run_config_storage_test.py`、`run_gnss_test.py`、`run_squelch_test.py`、`run_bluetooth_business_test.py` 均通过；蓝牙业务测试覆盖 73 个场景与 8 个无效配置。

## 0.4.0 轨迹点位导航与 Android 模拟器

- 地图轨迹定位点按接收时间从 1 开始排序编号；全览用小点避免密集文字遮挡，放大后显示点号；起点和终点标记加入「开始」「结束」文字与 Material 图标。
- 轨迹记录默认展开首段点位明细，显示点位号、接收日期时间；点击点位会关闭侧栏、滚动至地图、放大并高亮选中点。
- 模拟器包 `emulator 37.3.10`、Android API 37.2 Google APIs x86_64 16 KB 镜像以及 AVD `Interphone_API_37` 均位于 F 盘，详情见 [ANDROID_EMULATOR.md](ANDROID_EMULATOR.md)。
- Pixel 7 AVD 的 1080×2400 屏幕手动测试：注入 4 台塔谈模拟设备，在 `FEED0003` 搜索出 1 段、361 个点；点位列表展示序号和接收时间（例如点位 2 为 `13:03:49`）。点击点位 2 后地图放大至 20 级并显示黄色「点位 2」标记；重新显示整段会恢复全程视野，地图显示「开始」「结束」，概览使用小点并提示「放大查看点位号」。
- `flutter analyze` 无问题；138 项 Flutter 测试通过，1 项参考 MBTiles 用例因未设置 `REFERENCE_MBTILES` 跳过；Release APK `0.4.0+18` 构建成功并安装运行。
- HONOR PTP-AN10 上由 `0.3.0+17` 覆盖安装到 `0.4.0+18`，核对版本号和主界面冷启动成功。本轮没有用 `0.4.0` 重测实体 BLE/GATT 或双机 LoRa。

### 2026-12-18 发布复核

- 配置 `REFERENCE_MBTILES` 后复跑，139 项测试全部通过，`flutter analyze` 无问题。Release 构建通过 APK v2 签名和 16 KB 对齐检查，使用原调试证书。
- `interphone-0.4.0-android.apk` 共 67,198,139 字节，与此前安装到手机的试装包 SHA-256 一致：`B0C8D879554BD4E836F9C4696DBDF3BE32FC4378995765D76C6F4E1C16595D2C`。
- 配套 MCU `V1.1` 为 STM32WLE5CC + CH9141K，包含 GNSS 只读参数 `0x23`–`0x26`。与前述 `0.3.0` 联调时的工程 HEX 一致，固件未在发布时再次烧录。

## 0.4.2+20 AT1846S 参数与模拟器验证

- 对讲参数页新增/开放 AT1846S 参数 `0x15`–`0x19`：TX/RX 载波校准码、TX 语音 deviation 码、静噪关门低阈值和 TX MIC 增益码；静噪高/低阈值成对写入。App 字段范围、单位语义、保存与生效时机见 [config-protocol.md](config-protocol.md)；固件协议及验证记录见固件仓库 `interphone/docs/bluetooth_param_protocol.md`。
- `flutter analyze` 通过；`flutter test` 有 140 项通过，1 项因未设置 `REFERENCE_MBTILES` 跳过。
- Release APK 在本机 Android API 35 模拟器安装并启动成功。模拟器没有 CH9141K/AT1846S 硬件，因此该结果仅验证 App 可安装、启动，不代表 BLE 参数读写或射频效果通过。
- 本轮未连接对讲机做 `0x15`–`0x19` 真机读写、断电保存、频率计/综测仪校准或通话音质验收；后续需按固件仓库 `interphone/docs/bluetooth_param_protocol.md` 第 13 节验证。固件 MDK 编译与宿主测试结果也记录于该节。

## 0.4.2+20 手机与 STM32 真机联调（2026-12-19）

- 设备：HONOR PTP-AN10 / Android 17、`STM32WLE5CC`、`07622D31_talkie`；调试包 `com.shistones.interphone_app.codexdebug`。通过 App 扫描、连接并启用配置通道；完整读取 30/30 项。原用户包 `com.shistones.interphone_app` 保持安装。
- 参数读回：当前通道与 A/B 均为信道 1、无亚音；静噪高/低阈值 `0x14/0x18 = 2/1`，TX/RX 载波校准码 `0x15/0x16 = 600/600`，deviation `0x17 = 41`，MIC 增益 `0x19 = 46`。`2/1` 是该设备已有 FlashDB 保存值；固件空配置默认仍为 `8/7`。
- 可逆写入：经 App 将静噪阈值 `2/1 → 3/2`，设备读回 `3/2`；随后恢复 `2/1` 并读回。MIC 增益 `46 → 47 → 46` 均经设备读回确认。未按 PTT，因此不据此声称 TX 音量或通话音质改善。
- J-Link V9 对 MCU 执行 `SYSRESETREQ` 软件复位，没有擦写或重新烧录；手机重新连接后再读 30 项，`2/1`、`600/600`、`41`、`46` 均保持。未做断电冷启动测试。
- 本机 `flutter analyze --fatal-infos --fatal-warnings` 通过；`flutter test` 140 项通过、1 项因未设置 `REFERENCE_MBTILES` 跳过；Android debug APK 构建并安装成功。修正了「我的」页将 `0.4.2` 错显示为 `0.4.0` 的版本文字。
- 未做 RF 发射、频率计/综测仪校准、双机通话或接收音量/噪声对比；当前只有一台对讲机且没有校准信号源。扫描页约 `−44 dBm` 是手机到 CH9141K 的 BLE RSSI，不是 AT1846S 空口信号强度。

## 0.4.3+21 接收音量与固件复位回归（2026-12-19）

- 设备：HONOR PTP-AN10 / Android 17，调试包 `com.shistones.interphone_app.codexdebug`，连接 `07622D31_talkie`（STM32WLE5CC + CH9141K）。
- 通过设备参数页对 `0x1A` 做可逆写入：设备原值 `6`，确认预览仅显示接收扬声器音量 `6→5`；整表刷新读回 `5` 后，再确认仅写回 `5→6` 并刷新读回 `6`。其他对讲参数没有被改写。
- 使用 J-Link V9 仅向 `SCB AIRCR` 写入 `VECTKEY | SYSRESETREQ` 触发 MCU 软件复位，没有擦写 Flash；复位后 App 再次读表为 31 项、超时 0、错误 0，音量 `6`、静噪 `2/1`、TX/RX 校准 `600/600`、deviation `41`、MIC `46` 均保持。此项是软件复位验证，不代表断电冷启动测试。
- 此次验证证明 App 配置入口、蓝牙协议写读、运行时更新和 Flash 保存后的软件复位恢复；没有第二台对讲机或 RF 仪器，未测扬声器声压、远距离可懂度、噪声变化、载波误差或 deviation。音量档只改变本机输出电平，不会改善 RF 信噪比。

## 0.4.3+21 正式版发布安装（2026-12-19）

- Release APK 位于本机 `release/interphone-0.4.3+21.apk`，包名 `com.shistones.interphone_app`，versionCode `21`、versionName `0.4.3`；SHA-256：`A7B432F27F90010FC9380A660B9C0C1EEB83F5BE56B8F5D5D856ECCAA3D63EBA`。
- APK 签名 SHA-256 为 `5572a6c3747bbc6690bee5328ae6f424e234cc53a3cf4982804bf217acdc1103`，与 [Android 签名说明](ANDROID_SIGNING.md)所记录的本机密钥一致。`release/*.apk` 是本地构建产物，按仓库规则不提交到 Git；GitHub 推送只包含源码和文档。
- 在 HONOR PTP-AN10 / Android 17 上卸载旧正式版 `0.4.0` 与 `0.4.3` 调试包，安装正式版 `0.4.3+21`；手机主用户仅剩正式包，安装后启动成功。旧 `0.4.0` 使用另一张证书，无法覆盖升级，因此卸载会清除旧版本地数据；平行空间用户原先未安装该应用。
- 本节只记录安装、版本与签名验证，不代表新增远距离噪声改善或 RF 台架校准完成。
