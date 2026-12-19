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
    0x00,
    0x04,
    0x01,
    0x00,
    0x00,
    0x00,
    0x01,
    0x04,
    0x10,
    0x27,
    0x00,
    0x00,
    0x03,
    0x04,
    ...encodeU32(462000000),
    0x05,
    0x04,
    0x00,
    0x00,
    0x00,
    0x00,
    0x06,
    0x04,
    0x00,
    0x00,
    0x00,
    0x00,
    0x10,
    0x04,
    0x01,
    0x00,
    0x00,
    0x00,
    0x11,
    0x04,
    0x00,
    0x00,
    0x00,
    0x00,
    0x12,
    0x04,
    0x01,
    0x00,
    0x00,
    0x00,
    0x13,
    0x04,
    0x07,
    0x00,
    0x00,
    0x00,
    0x14,
    0x04,
    0x08,
    0x00,
    0x00,
    0x00,
    0x15,
    0x04,
    ...encodeU32(600),
    0x16,
    0x04,
    ...encodeU32(600),
    0x17,
    0x04,
    ...encodeU32(41),
    0x18,
    0x04,
    ...encodeU32(7),
    0x19,
    0x04,
    ...encodeU32(46),
    0x1A,
    0x04,
    ...encodeU32(6),
    0x20,
    0x0F,
    0x30,
    0x36,
    0x30,
    0x43,
    0x33,
    0x46,
    0x34,
    0x34,
    0x5F,
    0x74,
    0x61,
    0x6C,
    0x6B,
    0x69,
    0x65,
    0x22,
    0x04,
    ...encodeU32(30000),
    0x23,
    0x04,
    ...encodeU32(1),
    0x24,
    0x04,
    ...encodeU32(12),
    0x25,
    0x17,
    ...'2026-12-17 07:04:05.000'.codeUnits,
    0x26,
    0x04,
    ...encodeU32(2),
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

  String textOf(WidgetTester tester, String key) =>
      tester.widget<TextField>(find.byKey(Key(key))).controller!.text;

  String statusOf(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(const Key('config-status'))).data!;

  Future<void> answerRead(
    WidgetTester tester,
    AppState state,
    FakeBle ble, {
    required int param,
    required int value,
    int inst = 0,
  }) async {
    await tester.pump();
    expect(
      ble.writes.last,
      encodeConfigRequest(cmd: configRead, param: param, inst: inst),
    );
    state.receive(
      encodeConfigResponse(
        cmd: configRead,
        param: param,
        inst: inst,
        data: encodeU32(value),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  Future<void> answerTextRead(
    WidgetTester tester,
    AppState state,
    FakeBle ble, {
    required int param,
    required String value,
  }) async {
    await tester.pump();
    expect(ble.writes.last, encodeConfigRequest(cmd: configRead, param: param));
    state.receive(
      encodeConfigResponse(
        cmd: configRead,
        param: param,
        data: encodeAscii(value),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  Future<AppState> openPage(
    WidgetTester tester, {
    bool connected = true,
  }) async {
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

    state.receive(
      encodeConfigResponse(cmd: 0x83, param: 0, data: readAllBody()),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('读取全部参数完成：已读取 22 项参数'), findsOneWidget);
    expect(textOf(tester, 'config-period'), '10000');
    expect(textOf(tester, 'config-freq'), '462000000');
    expect(textOf(tester, 'config-rx-volume'), '6');
    expect(find.text('普通信道频率（Hz）'), findsOneWidget);
    expect(find.text('专用救援信道频率（Hz）'), findsOneWidget);
    expect(find.textContaining('用于日常通信和普通频道 SOS'), findsOneWidget);
    expect(find.textContaining('仅用于 SOS「专用频道随机发」'), findsOneWidget);
    expect(find.text('462.000 MHz'), findsOneWidget);

    // 读全部只回当前通道，A/B 通道要单独读。
    await scrollTo(tester, find.byKey(const Key('config-ro-active-channel')));
    expect(find.text('信道 1 · 亚音 无亚音'), findsOneWidget);
    expect(textOf(tester, 'config-channel-a'), '');

    await scrollTo(tester, find.byKey(const Key('config-squelch')));
    expect(textOf(tester, 'config-squelch'), '8');
    expect(find.textContaining('AT1846S 0x49 高门限寄存器码'), findsOneWidget);
    expect(find.textContaining('更容易压掉弱信号'), findsOneWidget);
    expect(textOf(tester, 'config-tx-freq-offset'), '600');
    expect(textOf(tester, 'config-rx-freq-offset'), '600');
    expect(textOf(tester, 'config-tx-deviation'), '41');
    expect(textOf(tester, 'config-squelch-low'), '7');
    expect(textOf(tester, 'config-mic-gain'), '46');

    await scrollTo(tester, find.byKey(const Key('config-name')));
    expect(textOf(tester, 'config-name'), '060C3F44_talkie');

    await scrollTo(tester, find.byKey(const Key('config-report-period')));
    expect(textOf(tester, 'config-report-period'), '30000');
    expect(find.text('1–86400000，默认 30000 · 30 秒'), findsOneWidget);

    await scrollTo(
      tester,
      find.byKey(const Key('config-ro-gnss-communication')),
    );
    expect(find.text('通讯正常'), findsOneWidget);
    expect(find.text('12 颗'), findsOneWidget);
    expect(find.text('2026-12-17 07:04:05.000'), findsOneWidget);
    expect(find.text('已定位'), findsOneWidget);
  });

  testWidgets('reads A and B channels through separate requests', (
    tester,
  ) async {
    final state = await openPage(tester);
    final ble = state.ble as FakeBle;
    state.receive(
      encodeConfigResponse(cmd: 0x83, param: 0, data: readAllBody()),
    );
    await tester.pump();
    await tester.pump();

    final button = find.byKey(const Key('config-read-channels'));
    await scrollTo(tester, button);
    final before = ble.writes.length;
    await tester.tap(button);
    await tester.pump();

    // 顺序：A 信道、A 亚音、B 信道、B 亚音，逐条串行。
    final answers = [(0x10, 0, 3), (0x11, 0, 12), (0x10, 1, 7), (0x11, 1, 0)];
    for (final (param, inst, value) in answers) {
      expect(
        ble.writes.last,
        encodeConfigRequest(cmd: 0x01, param: param, inst: inst),
      );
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

  testWidgets('GNSS refresh reads only the four GNSS parameters', (
    tester,
  ) async {
    final state = await openPage(tester);
    final ble = state.ble as FakeBle;
    state.receive(
      encodeConfigResponse(cmd: 0x83, param: 0, data: readAllBody()),
    );
    await tester.pump();
    await tester.pump();

    final refresh = find.byKey(const Key('config-read-gnss'));
    await scrollTo(tester, refresh);
    final previousWrites = ble.writes.length;
    await tester.tap(refresh);
    await tester.pump();

    final answers = <int, List<int>>{
      0x23: encodeU32(1),
      0x24: encodeU32(9),
      0x25: '2026-12-18 01:49:10.567'.codeUnits,
      0x26: encodeU32(1),
    };
    for (final entry in answers.entries) {
      expect(ble.writes.last, encodeConfigRequest(cmd: 0x01, param: entry.key));
      state.receive(
        encodeConfigResponse(cmd: 0x81, param: entry.key, data: entry.value),
      );
      await tester.pump();
      await tester.pump();
    }

    expect(ble.writes.length, previousWrites + 4);
    expect(ble.writes.skip(previousWrites).map((frame) => frame[3]), [
      0x23,
      0x24,
      0x25,
      0x26,
    ]);
    expect(find.text('通讯正常'), findsOneWidget);
    expect(find.text('9 颗'), findsOneWidget);
    expect(find.text('2026-12-18 01:49:10.567'), findsOneWidget);
    expect(find.text('搜索中'), findsOneWidget);
    expect(find.textContaining('读取 GNSS 状态完成'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('writes edited LoRa values as one batch frame', (tester) async {
    final state = await openPage(tester);
    final ble = state.ble as FakeBle;
    state.receive(
      encodeConfigResponse(cmd: 0x83, param: 0, data: readAllBody()),
    );
    await tester.pump();
    await tester.pump();

    await tester.enterText(find.byKey(const Key('config-period')), '20000');
    await tester.enterText(find.byKey(const Key('config-offset')), '1500');
    await tester.pump();

    final button = find.byKey(const Key('config-write-lora'));
    await scrollTo(tester, button);
    await tester.tap(button);
    await tester.pump();
    await answerRead(tester, state, ble, param: 0x01, value: 10000);
    await answerRead(tester, state, ble, param: 0x02, value: 0);
    await answerRead(tester, state, ble, param: 0x03, value: 462000000);
    await answerRead(tester, state, ble, param: 0x05, value: 0);
    await answerRead(tester, state, ble, param: 0x06, value: 0);

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('普通发送周期'), findsOneWidget);
    expect(find.text('10000 ms'), findsOneWidget);
    expect(find.text('20000 ms'), findsOneWidget);
    expect(find.byIcon(Icons.arrow_forward_rounded), findsNWidgets(2));
    expect(find.text('普通信道频率'), findsNothing);
    await tester.tap(find.text('确认写入（2 项）'));
    await tester.pump();
    await tester.pump();

    final frame = ble.writes.last;
    expect(frame.sublist(0, 6), [0xAA, 0x55, 0x04, 0x00, 0x00, 12]);
    expect(frame.sublist(6, 12), [0x01, 0x04, 0x20, 0x4E, 0x00, 0x00]);
    expect(frame.sublist(12, 18), [0x02, 0x04, 0xDC, 0x05, 0x00, 0x00]);
    expect(crc8(frame, 2, frame.length - 1), frame.last);

    state.receive(encodeConfigResponse(cmd: 0x84, param: 0));
    await tester.pump();
    await tester.pump();
    expect(state.config.number(0x01), 20000);
    expect(state.config.number(0x02), 1500);
  });

  testWidgets(
    'previews channel changes before writing and groups confirmation',
    (tester) async {
      final state = await openPage(tester);
      final ble = state.ble as FakeBle;
      state.receive(
        encodeConfigResponse(cmd: 0x83, param: 0, data: readAllBody()),
      );
      await tester.pump();
      await tester.pump();

      final toneField = find.byKey(const Key('config-tone-a'));
      await scrollTo(tester, toneField);
      await tester.enterText(toneField, '6');
      await tester.pump();
      final button = find.byKey(const Key('config-write-voice'));
      await scrollTo(tester, button);
      await tester.tap(button);
      await tester.pump();

      await answerRead(tester, state, ble, param: 0x11, value: 5, inst: 0);
      await answerRead(tester, state, ble, param: 0x12, value: 1);
      await answerRead(tester, state, ble, param: 0x14, value: 8);
      await answerRead(tester, state, ble, param: 0x18, value: 7);
      await answerRead(tester, state, ble, param: 0x15, value: 600);
      await answerRead(tester, state, ble, param: 0x16, value: 600);
      await answerRead(tester, state, ble, param: 0x17, value: 41);
      await answerRead(tester, state, ble, param: 0x19, value: 46);
      await answerRead(tester, state, ble, param: 0x1A, value: 6);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('亚音索引（A 通道）'), findsOneWidget);
      expect(find.text('CTCSS 5'), findsOneWidget);
      expect(find.text('CTCSS 6'), findsOneWidget);
      expect(find.byIcon(Icons.arrow_forward_rounded), findsOneWidget);

      final count = ble.writes.length;
      await tester.tap(find.text('确认写入（1 项）'));
      await tester.pump();
      await tester.pump();
      expect(
        ble.writes.last,
        encodeConfigRequest(
          cmd: configWrite,
          param: 0x11,
          inst: 0,
          data: encodeU32(6),
        ),
      );
      state.receive(encodeConfigResponse(cmd: configWrite, param: 0x11));
      await tester.pump();
      await tester.pump();
      expect(ble.writes, hasLength(count + 1));
      expect(find.text('写入对讲参数完成'), findsOneWidget);
    },
  );

  testWidgets(
    'writes squelch thresholds, MIC gain, and receive volume over Bluetooth',
    (tester) async {
      final state = await openPage(tester);
      final ble = state.ble as FakeBle;
      state.receive(
        encodeConfigResponse(cmd: 0x83, param: 0, data: readAllBody()),
      );
      await tester.pump();
      await tester.pump();

      final highField = find.byKey(const Key('config-squelch'));
      final lowField = find.byKey(const Key('config-squelch-low'));
      final micGainField = find.byKey(const Key('config-mic-gain'));
      final rxVolumeField = find.byKey(const Key('config-rx-volume'));
      await scrollTo(tester, highField);
      await tester.enterText(highField, '10');
      await scrollTo(tester, lowField);
      await tester.enterText(lowField, '10');
      await scrollTo(tester, micGainField);
      await tester.enterText(micGainField, '48');
      await scrollTo(tester, rxVolumeField);
      await tester.enterText(rxVolumeField, '5');
      await tester.pump();
      final button = find.byKey(const Key('config-write-voice'));
      await scrollTo(tester, button);
      final writesBeforeInvalidThreshold = ble.writes.length;
      await tester.tap(button);
      await tester.pump();
      expect(statusOf(tester), '静噪关门低阈值必须小于开门高阈值');
      expect(ble.writes, hasLength(writesBeforeInvalidThreshold));

      await scrollTo(tester, lowField);
      await tester.enterText(lowField, '8');
      await tester.pump();
      await scrollTo(tester, button);
      await tester.tap(button);
      await tester.pump();

      await answerRead(tester, state, ble, param: 0x12, value: 1);
      await answerRead(tester, state, ble, param: 0x14, value: 8);
      await answerRead(tester, state, ble, param: 0x18, value: 7);
      await answerRead(tester, state, ble, param: 0x15, value: 600);
      await answerRead(tester, state, ble, param: 0x16, value: 600);
      await answerRead(tester, state, ble, param: 0x17, value: 41);
      await answerRead(tester, state, ble, param: 0x19, value: 46);
      await answerRead(tester, state, ble, param: 0x1A, value: 6);
      expect(find.text('确认写入（4 项）'), findsOneWidget);
      await tester.tap(find.text('确认写入（4 项）'));
      await tester.pump();

      expect(
        ble.writes.last,
        encodeConfigRequest(cmd: configWrite, param: 0x19, data: encodeU32(48)),
      );
      state.receive(encodeConfigResponse(cmd: configWrite, param: 0x19));
      await tester.pump();
      await tester.pump();
      expect(
        ble.writes.last,
        encodeConfigRequest(
          cmd: configWriteMany,
          param: 0,
          data: [
            0x14,
            0x04,
            ...encodeU32(10),
            0x18,
            0x04,
            ...encodeU32(8),
            0x1A,
            0x04,
            ...encodeU32(5),
          ],
        ),
      );
      state.receive(encodeConfigResponse(cmd: configWriteMany, param: 0));
      await tester.pump();
      await tester.pump();
      expect(find.text('写入对讲参数完成'), findsOneWidget);
    },
  );

  testWidgets(
    'writes TX deviation over Bluetooth without touching other RF settings',
    (tester) async {
      final state = await openPage(tester);
      final ble = state.ble as FakeBle;
      state.receive(
        encodeConfigResponse(cmd: 0x83, param: 0, data: readAllBody()),
      );
      await tester.pump();
      await tester.pump();

      final deviationField = find.byKey(const Key('config-tx-deviation'));
      await scrollTo(tester, deviationField);
      await tester.enterText(deviationField, '42');
      await tester.pump();
      final button = find.byKey(const Key('config-write-voice'));
      await scrollTo(tester, button);
      await tester.tap(button);
      await tester.pump();

      await answerRead(tester, state, ble, param: 0x12, value: 1);
      await answerRead(tester, state, ble, param: 0x14, value: 8);
      await answerRead(tester, state, ble, param: 0x18, value: 7);
      await answerRead(tester, state, ble, param: 0x15, value: 600);
      await answerRead(tester, state, ble, param: 0x16, value: 600);
      await answerRead(tester, state, ble, param: 0x17, value: 41);
      await answerRead(tester, state, ble, param: 0x19, value: 46);
      await answerRead(tester, state, ble, param: 0x1A, value: 6);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('发射语音 deviation 码'), findsNWidgets(2));
      expect(find.text('41 码'), findsOneWidget);
      expect(find.text('42 码'), findsOneWidget);
      await tester.tap(find.text('确认写入（1 项）'));
      await tester.pump();
      await tester.pump();

      expect(
        ble.writes.last,
        encodeConfigRequest(cmd: configWrite, param: 0x17, data: encodeU32(42)),
      );
      state.receive(encodeConfigResponse(cmd: configWrite, param: 0x17));
      await tester.pump();
      await tester.pump();
      expect(find.text('写入对讲参数完成'), findsOneWidget);
    },
  );

  testWidgets('shows the device error code in plain words', (tester) async {
    final state = await openPage(tester);
    state.receive(encodeConfigResponse(cmd: 0x83, param: 0, data: [0x06]));
    await tester.pump();
    await tester.pump();

    expect(find.textContaining('设备忙'), findsOneWidget);
    expect(find.textContaining('完成'), findsNothing);
  });

  testWidgets('rejects an oversized offset before sending anything', (
    tester,
  ) async {
    final state = await openPage(tester);
    final ble = state.ble as FakeBle;
    state.receive(
      encodeConfigResponse(cmd: 0x83, param: 0, data: readAllBody()),
    );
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
    expect(statusOf(tester), contains('偏移不能大于发送周期'));
  });

  testWidgets('shows a hint instead of reading when the link is not ready', (
    tester,
  ) async {
    final state = await openPage(tester, connected: false);
    expect(find.text('请先在蓝牙页连接设备并启用收发通道'), findsOneWidget);
    expect((state.ble as FakeBle).writes, isEmpty);
  });

  testWidgets('name and password go out together so the module resets once', (
    tester,
  ) async {
    final state = await openPage(tester);
    final ble = state.ble as FakeBle;
    state.receive(
      encodeConfigResponse(cmd: 0x83, param: 0, data: readAllBody()),
    );
    await tester.pump();
    await tester.pump();

    final nameField = find.byKey(const Key('config-name'));
    await scrollTo(tester, nameField);
    await tester.enterText(nameField, 'SHILE_talkie');
    await tester.enterText(find.byKey(const Key('config-password')), '123456');
    await tester.pump();

    final button = find.byKey(const Key('config-write-bt'));
    await scrollTo(tester, button);
    await tester.tap(button);
    await tester.pump();
    await answerTextRead(
      tester,
      state,
      ble,
      param: 0x20,
      value: '060C3F44_talkie',
    );
    await answerTextRead(tester, state, ble, param: 0x21, value: '');

    final preview = tester
        .widgetList<Text>(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(Text),
          ),
        )
        .map((widget) => widget.data)
        .join('\n');
    expect(preview, contains('060C3F44_talkie'));
    expect(preview, contains('SHILE_talkie'));
    expect(preview, contains('未设置（关闭认证）'));
    expect(preview, contains('••••••（新密码，6 字节）'));
    expect(preview, isNot(contains('123456')));
    await tester.tap(find.text('确认写入（2 项）'));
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

  testWidgets('writes the Bluetooth report period as one parameter', (
    tester,
  ) async {
    final state = await openPage(tester);
    final ble = state.ble as FakeBle;
    state.receive(
      encodeConfigResponse(cmd: 0x83, param: 0, data: readAllBody()),
    );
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
    await answerRead(tester, state, ble, param: 0x22, value: 30000);

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('30000 ms'), findsOneWidget);
    expect(find.text('15000 ms'), findsOneWidget);
    expect(find.byIcon(Icons.arrow_forward_rounded), findsOneWidget);
    await tester.tap(find.text('确认写入（1 项）'));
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

  testWidgets('cancelled confirmation sends no parameter write', (
    tester,
  ) async {
    final state = await openPage(tester);
    final ble = state.ble as FakeBle;
    state.receive(
      encodeConfigResponse(cmd: 0x83, param: 0, data: readAllBody()),
    );
    await tester.pump();
    await tester.pump();

    final field = find.byKey(const Key('config-report-period'));
    await scrollTo(tester, field);
    await tester.enterText(field, '15000');
    final button = find.byKey(const Key('config-write-report-period'));
    await scrollTo(tester, button);
    final before = ble.writes.length;
    await tester.tap(button);
    await tester.pump();
    await answerRead(tester, state, ble, param: 0x22, value: 30000);
    expect(find.byType(AlertDialog), findsOneWidget);

    await tester.tap(find.text('取消'));
    await tester.pump();
    await tester.pump();
    expect(ble.writes, hasLength(before + 1));
    expect(ble.writes.last[2], configRead);
    expect(statusOf(tester), '已取消，未写入');
    expect(find.byType(SnackBar), findsOneWidget);
  });

  testWidgets('identical live value is not sent again', (tester) async {
    final state = await openPage(tester);
    final ble = state.ble as FakeBle;
    state.receive(
      encodeConfigResponse(cmd: 0x83, param: 0, data: readAllBody()),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('config-report-period')),
      '15000',
    );
    await tester.tap(find.byKey(const Key('config-write-report-period')));
    await answerRead(tester, state, ble, param: 0x22, value: 15000);
    expect(find.byType(AlertDialog), findsNothing);
    expect(statusOf(tester), '参数没有变化，未发送写入');
    expect(ble.writes.map((frame) => frame[2]), [configReadAll, configRead]);
  });

  testWidgets('reconnecting invalidates an open confirmation', (tester) async {
    final state = await openPage(tester);
    final ble = state.ble as FakeBle;
    state.receive(
      encodeConfigResponse(cmd: 0x83, param: 0, data: readAllBody()),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('config-report-period')),
      '15000',
    );
    await tester.tap(find.byKey(const Key('config-write-report-period')));
    await answerRead(tester, state, ble, param: 0x22, value: 30000);
    await tester.pump(const Duration(milliseconds: 350));
    await ble.disconnect();
    await connect(state);
    await tester.tap(find.text('确认写入（1 项）'));
    await tester.pumpAndSettle();
    expect(ble.writes.map((frame) => frame[2]), [configReadAll, configRead]);
    expect(statusOf(tester), contains('蓝牙连接已变化'));
  });

  testWidgets('read error blocks confirmation even with a cached value', (
    tester,
  ) async {
    final state = await openPage(tester);
    final ble = state.ble as FakeBle;
    state.receive(
      encodeConfigResponse(cmd: 0x83, param: 0, data: readAllBody()),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('config-report-period')),
      '15000',
    );
    await tester.tap(find.byKey(const Key('config-write-report-period')));
    await tester.pump();
    state.receive(
      encodeConfigResponse(cmd: configRead, param: 0x22, data: [0x06]),
    );
    await tester.pumpAndSettle();
    expect(statusOf(tester), contains('设备忙'));
    expect(find.byType(AlertDialog), findsNothing);
    expect(ble.writes.map((frame) => frame[2]), [configReadAll, configRead]);
    expect(textOf(tester, 'config-report-period'), '15000');
  });

  testWidgets('narrow screen shows fresh frequency left and edit right', (
    tester,
  ) async {
    final state = await openPage(tester);
    final ble = state.ble as FakeBle;
    state.receive(
      encodeConfigResponse(cmd: 0x83, param: 0, data: readAllBody()),
    );
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(360, 720);
    await tester.pump();
    final field = find.byKey(const Key('config-freq'));
    await scrollTo(tester, field);
    await tester.enterText(field, '463000000');
    await tester.pump();
    expect(find.text('463.000 MHz'), findsOneWidget);
    final button = find.byKey(const Key('config-write-lora'));
    await scrollTo(tester, button);
    await tester.tap(button);
    await answerRead(tester, state, ble, param: 0x01, value: 10000);
    await answerRead(tester, state, ble, param: 0x03, value: 461000000);
    await answerRead(tester, state, ble, param: 0x05, value: 0);
    await answerRead(tester, state, ble, param: 0x06, value: 0);
    await tester.pump(const Duration(milliseconds: 350));
    final arrow = tester.getCenter(find.byIcon(Icons.arrow_forward_rounded));
    final original = tester.getCenter(find.text('461000000 Hz\n461.000 MHz'));
    final modified = tester.getCenter(find.text('463000000 Hz\n463.000 MHz'));
    expect(original.dx, lessThan(arrow.dx));
    expect(modified.dx, greaterThan(arrow.dx));
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(ble.writes.any((frame) => frame[2] == configWriteMany), isFalse);
  });

  testWidgets('rejects a report period outside 1–86400000 locally', (
    tester,
  ) async {
    final state = await openPage(tester);
    final ble = state.ble as FakeBle;
    state.receive(
      encodeConfigResponse(cmd: 0x83, param: 0, data: readAllBody()),
    );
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
