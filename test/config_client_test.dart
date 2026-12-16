import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:interphone_app/domain/config_protocol.dart';
import 'package:interphone_app/services/app_state.dart';
import 'package:interphone_app/services/ble_link.dart';
import 'package:interphone_app/services/config_client.dart';

import 'support/fake_ble.dart';

/// 请求串行、300 ms 超时重发、错误码透传、批量 TLV、通知与断连清理。
void main() {
  Future<void> microtasks([int rounds = 4]) async {
    for (var index = 0; index < rounds; index++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  ConfigClient buildClient(
    List<List<int>> writes, {
    Duration timeout = const Duration(milliseconds: 40),
  }) => ConfigClient(
    transport: (bytes) async => writes.add(List<int>.of(bytes)),
    readTimeout: timeout,
    identityTimeout: timeout * 2,
    maxAttempts: 3,
    resyncDelay: const Duration(milliseconds: 1),
    probeBeforeWrite: false,
    writeSettleDelay: Duration.zero,
  );

  test('read sends the documented frame and caches the answer', () async {
    final writes = <List<int>>[];
    final client = buildClient(writes);

    final pending = client.readVersion();
    await microtasks();
    expect(writes.single, encodeConfigRequest(cmd: 0x01, param: 0x00));

    client.handleFrame(
      const ConfigFrame(cmd: 0x81, param: 0x00, inst: 0, data: [1, 0, 0, 0]),
    );
    expect(await pending, 1);
    expect(client.protocolVersion, 1);
    expect(client.number(0x00), 1);
    client.dispose();
  });

  test(
    'request retries, waits for parser recovery, then gets one final try',
    () async {
      final writes = <List<int>>[];
      final client = buildClient(
        writes,
        timeout: const Duration(milliseconds: 15),
      );

      await expectLater(
        client.readVersion(),
        throwsA(isA<ConfigTimeoutException>()),
      );
      expect(writes, hasLength(4));
      expect(writes.every((frame) => frame[2] == 0x01), isTrue);
      expect(client.resyncs, 1);
      expect(client.timeouts, 4);
      client.dispose();
    },
  );

  test(
    'late response after a timeout is ignored, next request still works',
    () async {
      final writes = <List<int>>[];
      final client = buildClient(
        writes,
        timeout: const Duration(milliseconds: 15),
      );
      await expectLater(
        client.readVersion(),
        throwsA(isA<ConfigTimeoutException>()),
      );

      final second = client.read(0x01);
      await microtasks();
      client.handleFrame(
        const ConfigFrame(
          cmd: 0x81,
          param: 0x01,
          inst: 0,
          data: [0x10, 0x27, 0, 0],
        ),
      );
      expect((await second)?.number, 10000);
      client.dispose();
    },
  );

  test('error response becomes a message with the error code', () async {
    final writes = <List<int>>[];
    final client = buildClient(writes);

    final pending = client.writeNumber(0x09, 10);
    await microtasks();
    client.handleFrame(
      const ConfigFrame(cmd: 0x82, param: 0x09, inst: 0, data: [0x03]),
    );
    await expectLater(
      pending,
      throwsA(
        isA<ConfigException>()
            .having((error) => error.code, 'code', 0x03)
            .having((error) => error.message, 'message', '只读参数'),
      ),
    );
    expect(client.errorResponses, 1);
    client.dispose();
  });

  test('read all decodes the TLV list', () async {
    final writes = <List<int>>[];
    final client = buildClient(writes);

    final pending = client.readAll();
    await microtasks();
    expect(writes.single, encodeConfigRequest(cmd: 0x03, param: 0x00));

    client.handleFrame(
      const ConfigFrame(
        cmd: 0x83,
        param: 0,
        inst: 0,
        data: [
          0x00, 0x04, 0x01, 0x00, 0x00, 0x00, //
          0x01, 0x04, 0x10, 0x27, 0x00, 0x00,
          0x20, 0x0F, 0x30, 0x36, 0x30, 0x43, 0x33, 0x46, 0x34, 0x34,
          0x5F, 0x74, 0x61, 0x6C, 0x6B, 0x69, 0x65,
        ],
      ),
    );
    await pending;
    expect(client.protocolVersion, 1);
    expect(client.number(0x01), 10000);
    expect(client.text(0x20), '060C3F44_talkie');
    expect(client.status, contains('3 项'));
    client.dispose();
  });

  test('batch write sorts entries and applies them locally', () async {
    final writes = <List<int>>[];
    final client = buildClient(writes);

    final pending = client.writeMany({
      0x02: encodeU32(1500),
      0x01: encodeU32(10000),
    });
    await microtasks();

    final frame = writes.single;
    expect(frame.sublist(0, 6), [0xAA, 0x55, 0x04, 0x00, 0x00, 0x0C]);
    expect(frame.sublist(6, 12), [0x01, 0x04, 0x10, 0x27, 0x00, 0x00]);
    expect(frame.sublist(12, 18), [0x02, 0x04, 0xDC, 0x05, 0x00, 0x00]);
    expect(crc8(frame, 2, frame.length - 1), frame.last);

    client.handleFrame(const ConfigFrame(cmd: 0x84, param: 0, inst: 0));
    await pending;
    expect(client.number(0x01), 10000);
    expect(client.number(0x02), 1500);
    client.dispose();
  });

  test('channel A and B keep separate cached values', () async {
    final writes = <List<int>>[];
    final client = buildClient(writes);

    final a = client.read(0x10, inst: 0);
    await microtasks();
    client.handleFrame(
      const ConfigFrame(cmd: 0x81, param: 0x10, inst: 0, data: [3, 0, 0, 0]),
    );
    await a;

    final b = client.read(0x10, inst: 1);
    await microtasks();
    client.handleFrame(
      const ConfigFrame(cmd: 0x81, param: 0x10, inst: 1, data: [9, 0, 0, 0]),
    );
    await b;

    expect(client.number(0x10, inst: 0), 3);
    expect(client.number(0x10, inst: 1), 9);
    expect(writes[1], encodeConfigRequest(cmd: 0x01, param: 0x10, inst: 1));
    client.dispose();
  });

  test('notification updates the cache without a pending request', () async {
    final client = buildClient([]);
    client.handleFrame(
      const ConfigFrame(cmd: 0x05, param: 0x10, inst: 2, data: [2, 0, 0, 0]),
    );
    expect(client.number(0x10, inst: 2), 2);
    expect(client.unsolicitedFrames, 1);
    client.dispose();
  });

  test('late A reply cannot substitute for the requested B tone', () async {
    final client = buildClient([]);
    final pending = client.read(0x11, inst: 1);
    await microtasks();
    client.handleFrame(
      ConfigFrame(cmd: 0x81, param: 0x11, inst: 0, data: encodeU32(5)),
    );
    await microtasks();
    expect(client.unsolicitedFrames, 1);
    client.handleFrame(
      ConfigFrame(cmd: 0x81, param: 0x11, inst: 1, data: encodeU32(8)),
    );
    expect((await pending)?.number, 8);
    client.dispose();
  });

  test('empty number reply cannot fall back to a stale value', () async {
    final client = buildClient([]);
    client.handleFrame(
      ConfigFrame(cmd: 0x05, param: 0x22, inst: 0, data: encodeU32(30000)),
    );
    final pending = client.read(0x22);
    await microtasks();
    client.handleFrame(const ConfigFrame(cmd: 0x81, param: 0x22, inst: 0));
    await microtasks();
    client.handleFrame(
      ConfigFrame(cmd: 0x81, param: 0x22, inst: 0, data: encodeU32(15000)),
    );
    expect((await pending)?.number, 15000);
    client.dispose();
  });

  test('reset during the flash delay aborts a prepared write', () async {
    final writes = <List<int>>[];
    final client = ConfigClient(
      transport: (frame) async => writes.add(frame),
      writeSettleDelay: const Duration(milliseconds: 5),
    );
    final pending = client.writeNumber(0x22, 15000);
    client.reset();
    await expectLater(pending, throwsA(isA<ConfigOfflineException>()));
    expect(writes, isEmpty);
    client.dispose();
  });

  test('empty text read clears a previously configured password', () async {
    final writes = <List<int>>[];
    final client = buildClient(writes);
    client.handleFrame(
      const ConfigFrame(
        cmd: 0x81,
        param: 0x21,
        inst: 0,
        data: [0x31, 0x32, 0x33],
      ),
    );
    expect(client.text(0x21), '123');

    final pending = client.read(0x21);
    await microtasks();
    expect(writes.last, encodeConfigRequest(cmd: configRead, param: 0x21));
    client.handleFrame(
      const ConfigFrame(cmd: 0x81, param: 0x21, inst: 0, data: []),
    );

    expect((await pending)?.text, '');
    expect(client.text(0x21), '');
    client.dispose();
  });

  test('read all keeps channel pairs under the current instance', () async {
    final writes = <List<int>>[];
    final client = buildClient(writes);

    final pending = client.readAll();
    await microtasks();
    client.handleFrame(
      const ConfigFrame(
        cmd: 0x83,
        param: 0,
        inst: 0,
        data: [
          0x10, 0x04, 0x03, 0x00, 0x00, 0x00, //
          0x11, 0x04, 0x05, 0x00, 0x00, 0x00,
        ],
      ),
    );
    await pending;
    // 读全部不带实例字段，固件按当前通道回复，不能覆盖 A 通道的缓存。
    expect(client.number(0x10, inst: configCurrentChannel), 3);
    expect(client.number(0x11, inst: configCurrentChannel), 5);
    expect(client.number(0x10, inst: 0), isNull);
    client.dispose();
  });

  test('read all reports the failing item instead of timing out', () async {
    final writes = <List<int>>[];
    final client = buildClient(writes);

    final pending = client.readAll();
    await microtasks();
    // 固件在整表出错时把 PARAM 填成出错项，命令码仍是 0x83。
    client.handleFrame(
      const ConfigFrame(cmd: 0x83, param: 0x13, inst: 0, data: [0x02]),
    );
    await expectLater(
      pending,
      throwsA(
        isA<ConfigException>()
            .having((error) => error.code, 'code', 0x02)
            .having((error) => error.param, 'param', 0x13),
      ),
    );
    expect(client.timeouts, 0);
    client.dispose();
  });

  test(
    'a busy device is retried without spending the timeout budget',
    () async {
      final writes = <List<int>>[];
      late ConfigClient client;
      client = ConfigClient(
        transport: (bytes) async {
          writes.add(List<int>.of(bytes));
          final attempt = writes.length;
          // 前两次设备正在发射，回 0x06；第三次正常应答。
          scheduleMicrotask(() {
            client.handleFrame(
              attempt <= 2
                  ? const ConfigFrame(
                      cmd: 0x82,
                      param: 0x01,
                      inst: 0,
                      data: [0x06],
                    )
                  : const ConfigFrame(cmd: 0x82, param: 0x01, inst: 0),
            );
          });
        },
        readTimeout: const Duration(milliseconds: 60),
        maxAttempts: 1,
        busyRetryDelay: const Duration(milliseconds: 5),
        probeBeforeWrite: false,
        writeSettleDelay: Duration.zero,
      );

      await client.writeNumber(0x01, 12000);
      expect(writes, hasLength(3));
      expect(client.busyResponses, 2);
      expect(client.timeouts, 0);
      expect(client.number(0x01), 12000);
      client.dispose();
    },
  );

  test('batch write refuses channel parameters', () async {
    final writes = <List<int>>[];
    final client = buildClient(writes);
    await expectLater(
      client.writeMany({0x10: encodeU32(3)}),
      throwsA(isA<ArgumentError>()),
    );
    expect(writes, isEmpty);
    client.dispose();
  });

  test(
    'name and password go out as one batch so the module resets once',
    () async {
      final writes = <List<int>>[];
      final client = buildClient(writes);

      final pending = client.writeMany({
        0x21: encodeAscii('123456'),
        0x20: encodeAscii('07622D31_talkie'),
      });
      await microtasks();
      final frame = writes.single;
      // 15 + 2 + 6 + 2 = 25 字节 TLV：0x20 在前、0x21 在后。
      expect(frame.sublist(2, 6), [0x04, 0x00, 0x00, 25]);
      expect(frame.sublist(6, 31), [
        0x20, 15, ...'07622D31_talkie'.codeUnits, //
        0x21, 6, ...'123456'.codeUnits,
      ]);
      client.handleFrame(const ConfigFrame(cmd: 0x84, param: 0, inst: 0));
      await pending;
      expect(client.text(0x20), '07622D31_talkie');
      expect(client.text(0x21), '123456');
      client.dispose();
    },
  );

  test('write that only lands silently is confirmed by reading back', () async {
    final writes = <List<int>>[];
    late ConfigClient client;
    client = ConfigClient(
      transport: (bytes) async {
        writes.add(List<int>.of(bytes));
        // 写命令一直不回；读回请求立刻用新值应答，模拟「已经落盘但没回执」。
        if (bytes[2] == 0x01) {
          scheduleMicrotask(
            () => client.handleFrame(
              const ConfigFrame(
                cmd: 0x81,
                param: 0x14,
                inst: 0,
                data: [10, 0, 0, 0],
              ),
            ),
          );
        }
      },
      writeTimeout: const Duration(milliseconds: 20),
      maxWriteAttempts: 1,
      probeBeforeWrite: false,
      writeSettleDelay: Duration.zero,
    );

    await client.write(0x14, encodeU32(10));
    expect(client.status, contains('未回执'));
    expect(
      writes.first,
      encodeConfigRequest(cmd: 0x02, param: 0x14, data: encodeU32(10)),
    );
    expect(writes.last, encodeConfigRequest(cmd: 0x01, param: 0x14));
    expect(client.number(0x14), 10);
    client.dispose();
  });

  test('a write is preceded by a liveness probe', () async {
    final writes = <List<int>>[];
    late ConfigClient client;
    client = ConfigClient(
      transport: (bytes) async {
        writes.add(List<int>.of(bytes));
        scheduleMicrotask(() {
          if (bytes[2] == 0x01 && bytes[3] == 0x00) {
            client.handleFrame(
              const ConfigFrame(
                cmd: 0x81,
                param: 0x00,
                inst: 0,
                data: [1, 0, 0, 0],
              ),
            );
          } else if (bytes[2] == 0x02) {
            client.handleFrame(
              const ConfigFrame(cmd: 0x82, param: 0x12, inst: 0),
            );
          }
        });
      },
      writeTimeout: const Duration(milliseconds: 20),
      probeBeforeWrite: true,
      writeSettleDelay: Duration.zero,
    );

    await client.write(0x12, encodeU32(1));
    expect(writes.map((frame) => frame[2]), [0x01, 0x02]);
    client.dispose();
  });

  test(
    'a write skips liveness probes after the version has been read',
    () async {
      final writes = <List<int>>[];
      late ConfigClient client;
      client = ConfigClient(
        transport: (bytes) async {
          writes.add(List<int>.of(bytes));
          scheduleMicrotask(() {
            client.handleFrame(
              bytes[2] == 0x01
                  ? const ConfigFrame(
                      cmd: 0x81,
                      param: 0x00,
                      inst: 0,
                      data: [1, 0, 0, 0],
                    )
                  : const ConfigFrame(cmd: 0x82, param: 0x12, inst: 0),
            );
          });
        },
        probeBeforeWrite: true,
        writeSettleDelay: Duration.zero,
      );

      await client.readVersion();
      await client.writeNumber(0x12, 1);

      expect(writes.map((frame) => frame[2]), [0x01, 0x02]);
      client.dispose();
    },
  );

  test(
    'probe recovery waits quietly instead of flooding read-all commands',
    () async {
      final writes = <List<int>>[];
      late ConfigClient client;
      var probes = 0;
      client = ConfigClient(
        transport: (bytes) async {
          writes.add(List<int>.of(bytes));
          if (bytes[2] == 0x01 && ++probes == 2) {
            scheduleMicrotask(
              () => client.handleFrame(
                const ConfigFrame(
                  cmd: 0x81,
                  param: 0x00,
                  inst: 0,
                  data: [1, 0, 0, 0],
                ),
              ),
            );
          } else if (bytes[2] == 0x02) {
            scheduleMicrotask(
              () => client.handleFrame(
                const ConfigFrame(cmd: 0x82, param: 0x12, inst: 0),
              ),
            );
          }
        },
        readTimeout: const Duration(milliseconds: 5),
        resyncDelay: const Duration(milliseconds: 1),
        probeBeforeWrite: true,
        writeSettleDelay: Duration.zero,
      );

      await client.writeNumber(0x12, 1);

      expect(writes.map((frame) => frame[2]), [0x01, 0x01, 0x02]);
      client.dispose();
    },
  );

  test('write that neither answers nor reads back still times out', () async {
    final writes = <List<int>>[];
    late ConfigClient client;
    client = ConfigClient(
      transport: (bytes) async {
        writes.add(List<int>.of(bytes));
        // 读回拿到的是旧值，说明写入没有生效。
        if (bytes[2] == 0x01) {
          scheduleMicrotask(
            () => client.handleFrame(
              const ConfigFrame(
                cmd: 0x81,
                param: 0x14,
                inst: 0,
                data: [8, 0, 0, 0],
              ),
            ),
          );
        }
      },
      writeTimeout: const Duration(milliseconds: 20),
      maxWriteAttempts: 1,
      resyncDelay: const Duration(milliseconds: 1),
      probeBeforeWrite: false,
      writeSettleDelay: Duration.zero,
    );

    await expectLater(
      client.write(0x14, encodeU32(10)),
      throwsA(isA<ConfigTimeoutException>()),
    );
    expect(writes.map((frame) => frame[2]), [0x02, 0x02, 0x01]);
    expect(client.number(0x14), 8);
    client.dispose();
  });

  test('reset fails the waiting request immediately', () async {
    final client = buildClient([], timeout: const Duration(seconds: 5));
    final pending = client.readVersion();
    await microtasks();
    client.reset();
    await expectLater(pending, throwsA(isA<ConfigOfflineException>()));
    expect(client.values, isEmpty);
    client.dispose();
  });

  group('AppState integration', () {
    test(
      'routes 55 AA frames to the client and keeps JSON telemetry working',
      () async {
        final ble = FakeBle();
        final state = AppState(ble, ticking: false);
        await ble.connect(const NearbyDevice('AA:BB', '07622D31_talkie', -50));
        await state.setRxJoinMs(0);

        const json =
            '{"list":[{"ID":"FEED0001","Time":"","lat":0.0,"lon":0.0,'
            '"RSSI":0,"SNR":0,"slot":0,"battery":100,"sos":0}]}';
        final response = encodeConfigResponse(
          cmd: 0x01,
          param: 0x01,
          data: encodeU32(10000),
        );
        // 一条通知把两种报文粘在一起，按首字节分流后仍然各自成立。
        state.receive([...json.codeUnits, ...response]);

        expect(state.records.containsKey('FEED0001'), isTrue);
        expect(state.configFrames, 1);
        expect(state.config.number(0x01), 10000);
        expect(
          state.terminal.any(
            (entry) => entry.text.contains('[配置] 读 普通发送周期 = 10000 ms'),
          ),
          isTrue,
        );
        state.dispose();
      },
    );

    test('a request writes through the link and is logged as TX', () async {
      final ble = FakeBle();
      final state = AppState(ble, ticking: false);
      await ble.connect(const NearbyDevice('AA:BB', '07622D31_talkie', -50));

      final pending = state.config.readVersion();
      await microtasks();
      expect(ble.writes.single, encodeConfigRequest(cmd: 0x01, param: 0x00));
      state.receive(
        encodeConfigResponse(cmd: 0x01, param: 0x00, data: [1, 0, 0, 0]),
      );
      expect(await pending, 1);
      expect(
        state.terminal.any(
          (entry) => entry.direction == 'TX' && entry.text.contains('[配置] 读参数'),
        ),
        isTrue,
      );
      state.dispose();
    });

    test('disconnecting fails a pending request instead of hanging', () async {
      final ble = FakeBle();
      final state = AppState(ble, ticking: false);
      await ble.connect(const NearbyDevice('AA:BB', '07622D31_talkie', -50));

      final pending = state.config.readVersion();
      await microtasks();
      final failure = expectLater(
        pending,
        throwsA(isA<ConfigOfflineException>()),
      );
      await ble.disconnect();
      await failure;
      state.dispose();
    });
  });
}
