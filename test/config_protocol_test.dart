import 'package:flutter_test/flutter_test.dart';
import 'package:interphone_app/domain/config_protocol.dart';

/// 用文档第 9 节的示例帧做回归：CRC、组帧、分流、错误码识别。
void main() {
  test('CRC8 matches every documented example', () {
    expect(encodeConfigRequest(cmd: 0x01, param: 0x01), [
      0xAA, 0x55, 0x01, 0x01, 0x00, 0x00, 0x7D, //
    ]);
    expect(
      encodeConfigRequest(
        cmd: 0x02,
        param: 0x14,
        data: [0x0A, 0x00, 0x00, 0x00],
      ),
      [0xAA, 0x55, 0x02, 0x14, 0x00, 0x04, 0x0A, 0x00, 0x00, 0x00, 0x93],
    );
    expect(encodeConfigRequest(cmd: 0x01, param: 0x10), [
      0xAA, 0x55, 0x01, 0x10, 0x00, 0x00, 0xB4, //
    ]);
    expect(encodeConfigRequest(cmd: 0x03, param: 0x00), [
      0xAA, 0x55, 0x03, 0x00, 0x00, 0x00, 0x3A, //
    ]);
    expect(
      encodeConfigRequest(
        cmd: 0x02,
        param: 0x20,
        data: '060C3F44_talkie'.codeUnits,
      ),
      [
        0xAA, 0x55, 0x02, 0x20, 0x00, 0x0F, //
        0x30, 0x36, 0x30, 0x43, 0x33, 0x46, 0x34, 0x34, //
        0x5F, 0x74, 0x61, 0x6C, 0x6B, 0x69, 0x65, 0x96,
      ],
    );
    expect(
      encodeConfigResponse(
        cmd: 0x01,
        param: 0x01,
        data: [0x10, 0x27, 0x00, 0x00],
      ),
      [0x55, 0xAA, 0x81, 0x01, 0x00, 0x04, 0x10, 0x27, 0x00, 0x00, 0xCE],
    );
    expect(encodeConfigResponse(cmd: 0x02, param: 0x14), [
      0x55,
      0xAA,
      0x82,
      0x14,
      0x00,
      0x00,
      0x14,
    ]);
    expect(
      encodeConfigNotification(param: 0x10, inst: 0x02, data: encodeU32(2)),
      [0x55, 0xAA, 0x05, 0x10, 0x02, 0x04, 0x02, 0x00, 0x00, 0x00, 0x7D],
    );
    expect(encodeConfigResponse(cmd: 0x01, param: 0x7F, data: [0x02]), [
      0x55,
      0xAA,
      0x81,
      0x7F,
      0x00,
      0x01,
      0x02,
      0x0E,
    ]);
  });

  test('little-endian numbers round-trip', () {
    expect(decodeU32([0x10, 0x27, 0x00, 0x00]), 10000);
    expect(decodeU32(encodeU32(462000000)), 462000000);
    expect(encodeU32(0x01020304), [0x04, 0x03, 0x02, 0x01]);
  });

  test('error code is only read from non-printable single bytes', () {
    const failure = ConfigFrame(cmd: 0x82, param: 0x09, inst: 0, data: [0x03]);
    expect(failure.errorCode, 0x03);

    // 密码/设备名允许 1 个可打印字符，不能当成错误。
    const oneChar = ConfigFrame(cmd: 0x81, param: 0x21, inst: 0, data: [0x41]);
    expect(oneChar.errorCode, isNull);
    expect(oneChar.text, 'A');

    const empty = ConfigFrame(cmd: 0x82, param: 0x20, inst: 0);
    expect(empty.errorCode, isNull);
  });

  test('router splits JSON and config frames out of one byte stream', () {
    final router = BleFrameRouter();
    final json = <String>[];
    final configs = <ConfigFrame>[];
    final text = <int>[];
    final stream = <int>[
      ...'{"list":[]}\r\n'.codeUnits,
      ...encodeConfigResponse(
        cmd: 0x01,
        param: 0x01,
        data: [0x10, 0x27, 0x00, 0x00],
      ),
      ...'{"list":[]}'.codeUnits,
      ...encodeConfigResponse(
        cmd: 0x03,
        param: 0,
        data: [0x00, 0x04, 0x01, 0x00, 0x00, 0x00],
      ),
    ];
    router.add(
      stream,
      onText: text.addAll,
      onJson: json.add,
      onConfig: (frame, raw) => configs.add(frame),
    );

    expect(json, ['{"list":[]}', '{"list":[]}']);
    expect(configs, hasLength(2));
    expect(configs.first.cmd, 0x81);
    expect(configs.first.numberValue, 10000);
    expect(configs.last.cmd, 0x83);
    // 帧外字节（CRLF）仍然进显示缓冲。
    expect(text, contains(0x0D));
    expect(router.frames, 2);
    expect(router.crcErrors, 0);
  });

  test('router resyncs after a broken frame and a byte-by-byte feed', () {
    final router = BleFrameRouter();
    final configs = <ConfigFrame>[];
    final broken = encodeConfigResponse(
      cmd: 0x01,
      param: 0x01,
      data: [1, 0, 0, 0],
    );
    broken[broken.length - 1] ^= 0xFF;
    final good = encodeConfigResponse(
      cmd: 0x02,
      param: 0x14,
      data: [0x0A, 0, 0, 0],
    );
    for (final byte in [...broken, ...good]) {
      router.add(
        [byte],
        onText: (_) {},
        onJson: (_) {},
        onConfig: (frame, raw) => configs.add(frame),
      );
    }
    expect(router.crcErrors, 1);
    expect(configs, hasLength(1));
    expect(configs.single.param, 0x14);
  });

  test('router drops an oversized length field', () {
    final router = BleFrameRouter();
    final configs = <ConfigFrame>[];
    router.add(
      [0x55, 0xAA, 0x81, 0x01, 0x00, 0xE1],
      onText: (_) {},
      onJson: (_) {},
      onConfig: (frame, raw) => configs.add(frame),
    );
    expect(router.lengthErrors, 1);
    expect(configs, isEmpty);
  });

  test('parameter table covers the documented ids and ranges', () {
    expect(configParams.map((param) => param.id).toSet(), {
      0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, //
      0x08, 0x09, 0x0A, 0x0B, 0x0C, 0x10, 0x11, 0x12, //
      0x13, 0x14, 0x15, 0x16, 0x17, 0x18, 0x19, 0x1A, 0x20, 0x21, 0x22,
      0x23, 0x24, 0x25, 0x26,
    });
    expect(configParam(0x01)!.validate(10000), isNull);
    expect(configParam(0x01)!.validate(10300), contains('500'));
    expect(configParam(0x09)!.validate(10), contains('只读'));
    expect(configParam(0x02)!.validate(12000, period: 10000), contains('周期'));
    expect(configParam(0x10)!.validate(23), contains('22'));
    expect(configParam(0x11)!.describe(encodeU32(0)), '无亚音');
    expect(configParam(0x11)!.describe(encodeU32(12)), 'CTCSS 12');
    expect(configParam(0x15)!.validate(32767), isNull);
    expect(configParam(0x15)!.validate(32768), contains('32767'));
    expect(configParam(0x17)!.validate(24), contains('25'));
    expect(configParam(0x17)!.validate(41), isNull);
    expect(configParam(0x17)!.validate(64), contains('63'));
    expect(configParam(0x17)!.describe(encodeU32(41)), '41 码');
    expect(configParam(0x18)!.validate(0), isNull);
    expect(configParam(0x18)!.validate(62), contains('61'));
    expect(configParam(0x19)!.validate(127), isNull);
    expect(configParam(0x19)!.validate(128), contains('127'));
    expect(configParam(0x19)!.describe(encodeU32(46)), '46 码');
    expect(configParam(0x1A)!.validate(7), isNull);
    expect(configParam(0x1A)!.validate(8), contains('7'));
    expect(configParam(0x1A)!.describe(encodeU32(6)), '6 级');
    expect(configParam(0x13)!.describe(encodeU32(1)), '中国');
    expect(
      configParam(0x20)!.describe('060C3F44_talkie'.codeUnits),
      '060C3F44_talkie',
    );
    // 0x22 蓝牙上报周期：1–86400000 ms，超出范围在本地拦下。
    expect(configParam(0x22)!.validate(1), isNull);
    expect(configParam(0x22)!.validate(86400000), isNull);
    expect(configParam(0x22)!.validate(0), contains('1'));
    expect(configParam(0x22)!.validate(86400001), contains('86400000'));
    expect(configParam(0x22)!.describe(encodeU32(30000)), '30000 ms');
    expect(describeConfigValue(0x22, encodeU32(15000)), '15000 ms');
    expect(configParam(0x23)!.describe(encodeU32(1)), '通讯正常');
    expect(configParam(0x24)!.describe(encodeU32(12)), '12 颗');
    expect(configParam(0x24)!.describe(encodeU32(0xFFFFFFFF)), '未知');
    expect(configParam(0x25)!.describe(const []), '未知');
    expect(configParam(0x26)!.describe(encodeU32(2)), '已定位');
    expect(configParam(0x23)!.validate(1), contains('只读'));
  });
}
