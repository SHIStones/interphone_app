import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interphone_app/domain/config_protocol.dart';
import 'package:interphone_app/services/app_state.dart';
import 'package:interphone_app/services/ble_link.dart';
import 'package:interphone_app/ui/config_page.dart';

import 'support/fake_ble.dart';

/// 设备参数页：读全部填表、批量写入、错误码提示、本地校验与未连接提示。
void main() {
  Future<void> connect(AppState state) => state.ble.connect(
    const NearbyDevice('AA:BB:CC:DD:EE:01', '07622D31_talkie', -48),
  );

  List<int> readAllBody() => [
    0x00, 0x04, 0x01, 0x00, 0x00, 0x00,
    0x01, 0x04, 0x10, 0x27, 0x00, 0x00,
    0x03, 0x04, ...encodeU32(462000000),
    0x05, 0x04, 0x00, 0x00, 0x00, 0x00,
    0x06, 0x04, 0x00, 0x00, 0x00, 0x00,
    0x10, 0x04, 0x01, 0x00, 0x00, 0x00,
    0x11, 0x04, 0x00, 0x00, 0x00, 0x00,
    0x12, 0x04, 0x01, 0x00, 0x00, 0x00,
    0x13, 0x04, 0x07, 0x00, 0x00, 0x00,
    0x14, 0x04, 0x08, 0x00, 0x00, 0x00,
    0x20, 0x0F, 0x30, 0x36, 0x30, 0x43, 0x33, 0x46, 0x34, 0x34,
    0x5F, 0x74, 0x61, 0x6C, 0x6B, 0x69, 0x65,
    0x22, 0x04, ...encodeU32(30000),
  ];

  /// ListView 懒加载：目标不在树上时先滚到它。
  Future<void> scrollTo(WidgetTester tester, Finder finder) async {
    if (finder.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        finder,
        200,
        scrollable: find.byType(Scrollable).first,
      );
    }
    await tester.ensureVisible(finder);
    await tester.pump();
  }

  String textOf(WidgetTester tester, String key) => tester
      .widget<TextField>(find.byKey(Key(key)))
      .controller!
      .text;

  Future<AppState> openPage(WidgetTester tester, {bool connected = true}) async {
    // 页面很长：用高一点的测试窗口，让各段能同时入框。
    tester.view.physicalSize = const Size(1200, 3400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final ble = FakeBle();
    final state = AppState(ble, ticking: false, configPacing: false);
    if (connected) await connect(state);
    addTearDown(state.dispose);
    await tester.pumpWidget(MaterialApp(home: DeviceConfigPage(state: state)));
    await tester.pump();
    await tester.pump();
    return state;
  }

  testWidgets('reads all parameters into the form', (tester) async {
    final state = await openPage(tester);
    final ble = state.ble as FakeBle;
    expect(ble.writes, hasLength(1), reason: '打开页面应先发一次读全部');
    expect(ble.writes.single, encodeConfigRequest(cmd: 0x03, param: 0x00));

    state.receive(encodeConfigResponse(cmd: 0x83, param: 0, data: readAllBody()));
    await tester.pump();
    await tester.pump();

    expect(find.text('读取全部参数完成：已读取 12 项参数'), findsOneWidget);
    expect(textOf(tester, 'config-period'), '10000');
    expect(textOf(tester, 'config-freq'), '462000000');

    // 读全部只回当前通道，A/B 通道要单独读。
    await scrollTo(tester, find.byKey(const Key('config-ro-active-channel')));
    expect(find.text('信道 1 · 亚音 无亚音'), findsOneWidget);
    expect(textOf(tester, 'config-channel-a'), '');

    await scrollTo(tester, find.byKey(const Key('config-squelch')));
    expect(textOf(tester, 'config-squelch'), '8');

    await scrollTo(tester, find.byKey(const Key('config-name')));
    expect(textOf(tester, 'config-name'), '060C3F44_talkie');

    await scrollTo(tester, find.byKey(const Key('config-report-period')));
    expect(textOf(tester, 'config-report-period'), '30000');
    expect(find.text('1–86400000，默认 30000 · 30 秒'), findsOneWidget);
  });

  testWidgets('reads A and B channels through separate requests', (tester) async {
    final state = await openPage(tester);
    final ble = state.ble as FakeBle;
    state.receive(encodeConfigResponse(cmd: 0x83, param: 0, data: readAllBody()));
    await tester.pump();
    await tester.pump();

    final button = find.byKey(const Key('config-read-channels'));
    await scrollTo(tester, button);
    final before = ble.writes.length;
    await tester.tap(button);
    await tester.pump();

    // 顺序：A 信道、A 亚音、B 信道、B 亚音，逐条串行。
    final answers = [
      (0x10, 0, 3),
      (0x11, 0, 12),
      (0x10, 1, 7),
      (0x11, 1, 0),
    ];
    for (final (param, inst, value) in answers) {
      expect(ble.writes.last, encodeConfigRequest(cmd: 0x01, param: param, inst: inst));
      state.receive(
        encodeConfigResponse(
          cmd: 0x01,
          param: param,
          inst: inst,
          data: encodeU32(value),
        ),
      );
      await tester.pump();
      await tester.pump();
    }
    expect(ble.writes.length, before + 4);

    expect(textOf(tester, 'config-channel-a'), '3');
    expect(textOf(tester, 'config-tone-a'), '12');
    expect(textOf(tester, 'config-channel-b'), '7');
    expect(textOf(tester, 'config-tone-b'), '0');
  });

  testWidgets('writes edited LoRa values as one batch frame', (tester) async {
    final state = await openPage(tester);
    final ble = state.ble as FakeBle;
    state.receive(encodeConfigResponse(cmd: 0x83, param: 0, data: readAllBody()));
    await tester.pump();
    await tester.pump();

    await tester.enterText(find.byKey(const Key('config-period')), '20000');
    await tester.enterText(find.byKey(const Key('config-offset')), '1500');
    await tester.pump();

    final button = find.byKey(const Key('config-write-lora'));
    await scrollTo(tester, button);
    await tester.tap(button);
    await tester.pump();
    await tester.pump();

    final frame = ble.writes.last;
    expect(frame.sublist(0, 6), [0xAA, 0x55, 0x04, 0x00, 0x00, 30]);
    // 按参数 ID 升序：0x01、0x02、0x03、0x05、0x06
    expect(frame.sublist(6, 12), [0x01, 0x04, 0x20, 0x4E, 0x00, 0x00]);
    expect(frame.sublist(12, 18), [0x02, 0x04, 0xDC, 0x05, 0x00, 0x00]);
    expect(frame.sublist(18, 24), [0x03, 0x04, ...encodeU32(462000000)]);
    expect(crc8(frame, 2, frame.length - 1), frame.last);

    state.receive(encodeConfigResponse(cmd: 0x84, param: 0));
    await tester.pump();
    await tester.pump();
    expect(state.config.number(0x01), 20000);
    expect(state.config.number(0x02), 1500);
  });

  testWidgets('shows the device error code in plain words', (tester) async {
    final state = await openPage(tester);
    state.receive(encodeConfigResponse(cmd: 0x83, param: 0, data: [0x06]));
    await tester.pump();
    await tester.pump();

    expect(find.textContaining('设备忙'), findsOneWidget);
    expect(find.textContaining('完成'), findsNothing);
  });

  testWidgets('rejects an oversized offset before sending anything', (tester) async {
    final state = await openPage(tester);
    final ble = state.ble as FakeBle;
    state.receive(encodeConfigResponse(cmd: 0x83, param: 0, data: readAllBody()));
    await tester.pump();
    await tester.pump();
    final before = ble.writes.length;

    await tester.enterText(find.byKey(const Key('config-period')), '1000');
    await tester.enterText(find.byKey(const Key('config-offset')), '1500');
    final button = find.byKey(const Key('config-write-lora'));
    await scrollTo(tester, button);
    await tester.tap(button);
    await tester.pump();
    await tester.pump();

    expect(ble.writes, hasLength(before), reason: '本地校验失败不应发帧');
    await tester.scrollUntilVisible(
      find.byKey(const Key('config-status')),
      -200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    expect(find.textContaining('偏移不能大于发送周期'), findsOneWidget);
  });

  testWidgets('shows a hint instead of reading when the link is not ready', (tester) async {
    final state = await openPage(tester, connected: false);
    expect(find.text('请先在蓝牙页连接设备并启用收发通道'), findsOneWidget);
    expect((state.ble as FakeBle).writes, isEmpty);
  });

  testWidgets('name and password go out together so the module resets once', (tester) async {
    final state = await openPage(tester);
    final ble = state.ble as FakeBle;
    state.receive(encodeConfigResponse(cmd: 0x83, param: 0, data: readAllBody()));
    await tester.pump();
    await tester.pump();

    final nameField = find.byKey(const Key('config-name'));
    await scrollTo(tester, nameField);
    await tester.enterText(nameField, 'SHILE_talkie');
    await tester.enterText(
      find.byKey(const Key('config-password')),
      '123456',
    );
    await tester.pump();

    final button = find.byKey(const Key('config-write-bt'));
    await scrollTo(tester, button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(find.text('写入'));
    await tester.pump();
    await tester.pump();

    final frame = ble.writes.last;
    // 0x20（12 字节）+ 0x21（6 字节），共 22 字节 TLV，一条批量写。
    expect(frame.sublist(0, 6), [0xAA, 0x55, 0x04, 0x00, 0x00, 22]);
    expect(frame.sublist(6, 20), [0x20, 12, ...'SHILE_talkie'.codeUnits]);
    expect(frame.sublist(20, 28), [0x21, 6, ...'123456'.codeUnits]);
    expect(crc8(frame, 2, frame.length - 1), frame.last);

    state.receive(encodeConfigResponse(cmd: 0x84, param: 0));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('写入蓝牙身份完成'), findsOneWidget);
  });

  testWidgets('writes the Bluetooth report period as one parameter', (tester) async {
    final state = await openPage(tester);
    final ble = state.ble as FakeBle;
    state.receive(encodeConfigResponse(cmd: 0x83, param: 0, data: readAllBody()));
    await tester.pump();
    await tester.pump();

    final field = find.byKey(const Key('config-report-period'));
    await scrollTo(tester, field);
    await tester.enterText(field, '15000');
    await tester.pump();

    final button = find.byKey(const Key('config-write-report-period'));
    await scrollTo(tester, button);
    await tester.tap(button);
    await tester.pump();
    await tester.pump();

    // 0x22 是普通数值参数：单条写（0x02）、INST=0、4 字节小端。
    expect(
      ble.writes.last,
      encodeConfigRequest(cmd: 0x02, param: 0x22, data: encodeU32(15000)),
    );

    state.receive(encodeConfigResponse(cmd: 0x82, param: 0x22));
    await tester.pump();
    await tester.pump();

    await tester.scrollUntilVisible(
      find.byKey(const Key('config-status')),
      -200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    expect(find.text('写入蓝牙上报周期完成'), findsOneWidget);
    expect(state.config.number(0x22), 15000);
  });

  testWidgets('rejects a report period outside 1–86400000 locally', (tester) async {
    final state = await openPage(tester);
    final ble = state.ble as FakeBle;
    state.receive(encodeConfigResponse(cmd: 0x83, param: 0, data: readAllBody()));
    await tester.pump();
    await tester.pump();
    final before = ble.writes.length;

    final field = find.byKey(const Key('config-report-period'));
    await scrollTo(tester, field);
    await tester.enterText(field, '0');
    final button = find.byKey(const Key('config-write-report-period'));
    await scrollTo(tester, button);
    await tester.tap(button);
    await tester.pump();
    await tester.pump();

    expect(ble.writes, hasLength(before), reason: '本地校验失败不应发帧');
    await tester.scrollUntilVisible(
      find.byKey(const Key('config-status')),
      -200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    expect(find.text('「蓝牙上报周期」不能小于 1'), findsOneWidget);
  });
}
