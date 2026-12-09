import 'dart:async';

import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:interphone_app/domain/ble_channels.dart';
import 'package:interphone_app/services/app_state.dart';
import 'package:interphone_app/services/ble_link.dart';
import 'package:interphone_app/ui/bluetooth_page.dart';

BleGattCharacteristic rx(String id) =>
    BleGattCharacteristic(uuid: id, notifiable: true);
BleGattCharacteristic tx(String id) =>
    BleGattCharacteristic(uuid: id, writeWithResponse: true);
BleGattService gatt(String id, List<BleGattCharacteristic> chars) =>
    BleGattService(uuid: id, characteristics: chars);
BleGattService primary() => gatt('FFF0', [rx('FFF1'), tx('FFF2')]);
BleGattService legacy() =>
    gatt(legacyServiceUuid, [rx(legacyNotifyUuid), tx('AB01')]);

void main() {
  for (final scale in [1.0, 1.5]) {
    testWidgets(
      'scanner offers explicit channel apply at 360px with text scale $scale',
      (tester) async {
        tester.view.physicalSize = const Size(360, 900);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final receiver = _Characteristic(legacyNotifyUuid, notify: true);
        final writer = _Characteristic('AB01', writable: true);
        final otherWriter = _Characteristic('AB02', writable: true);
        final platform = _BlePlatform()
          ..services = [
            _Service(legacyServiceUuid, [receiver, writer, otherWriter]),
          ];
        final link = ReactiveBleLink(ble: platform);
        final state = AppState(link, ticking: false);
        await link.connect(const NearbyDevice('A', '参考设备', -50));
        platform.connected('A');
        await tester.pump();
        addTearDown(state.dispose);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AnimatedBuilder(
                animation: state,
                builder: (context, _) => BluetoothPage(state: state),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(link.ready, false);
        final scroller = find
            .descendant(
              of: find.byType(ListView).first,
              matching: find.byType(Scrollable),
            )
            .first;
        final serviceDropdown = find.byType(DropdownButton<BleGattService>);
        await tester.scrollUntilVisible(
          serviceDropdown,
          200,
          scrollable: scroller,
        );
        await Scrollable.ensureVisible(
          tester.element(serviceDropdown),
          alignment: 0.5,
        );
        await tester.pumpAndSettle();
        await tester.tap(serviceDropdown);
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining(legacyServiceUuid).last);
        await tester.pumpAndSettle();
        final characterDropdowns = find.byType(
          DropdownButton<BleGattCharacteristic>,
        );
        await Scrollable.ensureVisible(
          tester.element(characterDropdowns.first),
          alignment: 0.5,
        );
        await tester.pumpAndSettle();
        await tester.tap(characterDropdowns.first);
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining(legacyNotifyUuid).last);
        await tester.pumpAndSettle();
        await Scrollable.ensureVisible(
          tester.element(characterDropdowns.last),
          alignment: 0.5,
        );
        await tester.pumpAndSettle();
        await tester.tap(characterDropdowns.last);
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining(normalizeBleUuid('AB02')).last);
        await tester.pumpAndSettle();
        expect(link.ready, false);
        expect(receiver.subscribeCount, 0);
        final apply = find.widgetWithText(FilledButton, '应用所选通道');
        await Scrollable.ensureVisible(tester.element(apply), alignment: 0.5);
        await tester.pumpAndSettle();
        await tester.tap(apply);
        await tester.pumpAndSettle();
        expect(link.ready, true);
        expect(link.activeChannels!.write.uuid, normalizeBleUuid('AB02'));
        expect(writer.writes, isEmpty);
        expect(otherWriter.writes, isEmpty);
        expect(tester.takeException(), null);
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
      },
    );
  }

  group('channel selection', () {
    test('normalizes short, long and uppercase UUIDs', () {
      expect(normalizeBleUuid(' FFF0 '), ch9141ServiceUuid);
      expect(normalizeBleUuid('0000FFF0'), ch9141ServiceUuid);
      expect(
        normalizeBleUuid(ch9141ServiceUuid.toUpperCase()),
        ch9141ServiceUuid,
      );
      expect(() => normalizeBleUuid('not-a-uuid'), throwsFormatException);
    });

    test(
      'configured CH9141 takes priority over legacy regardless of order',
      () {
        final configured = primary();
        final result = selectAutomaticBleChannels([legacy(), configured])!;
        expect(result.service, same(configured));
        expect(result.write.uuid, ch9141WriteUuid);
        expect(result.source, BleChannelSource.configured);
      },
    );

    test('explicit custom profile remains primary', () {
      final custom = gatt('AB00', [rx('AB01'), tx('AB02'), tx('AB03')]);
      final result = selectAutomaticBleChannels(
        [legacy(), custom],
        serviceUuid: 'ab00',
        notifyUuid: 'ab01',
        writeUuid: 'ab02',
      )!;
      expect(result.service, same(custom));
      expect(result.write.uuid, normalizeBleUuid('AB02'));
    });

    test(
      'known legacy with one writer falls back without guessing its UUID',
      () {
        final result = selectAutomaticBleChannels([legacy()])!;
        expect(result.source, BleChannelSource.legacy);
        expect(result.notify.uuid, legacyNotifyUuid);
        expect(result.write.uuid, normalizeBleUuid('AB01'));
      },
    );

    test(
      'Indicate and Write Without Response satisfy channel capabilities',
      () {
        final result = selectAutomaticBleChannels([
          gatt('FFF0', [
            BleGattCharacteristic(uuid: 'FFF1', indicatable: true),
            BleGattCharacteristic(uuid: 'FFF2', writeWithoutResponse: true),
          ]),
        ])!;
        expect(result.notify.indicatable, true);
        expect(result.write.writeWithResponse, false);
      },
    );

    test('invalid configured capability can use valid known legacy', () {
      final broken = gatt('FFF0', [tx('FFF1'), rx('FFF2')]);
      expect(selectAutomaticBleChannels([broken]), null);
      expect(
        selectAutomaticBleChannels([broken, legacy()])!.source,
        BleChannelSource.legacy,
      );
    });

    test(
      'missing configured writer does not select another characteristic',
      () {
        expect(
          selectAutomaticBleChannels([
            gatt('FFF0', [rx('FFF1'), tx('FFF3')]),
          ]),
          null,
        );
      },
    );

    test('legacy missing or ambiguous writers requires explicit selection', () {
      for (final writers in <List<BleGattCharacteristic>>[
        [],
        [tx('AB01'), tx('AB02')],
      ]) {
        expect(
          selectAutomaticBleChannels([
            gatt(legacyServiceUuid, [rx(legacyNotifyUuid), ...writers]),
          ]),
          null,
        );
      }
    });

    test('legacy requires the exact known notify UUID and its capability', () {
      for (final receiver in [
        rx('AB03'),
        BleGattCharacteristic(uuid: legacyNotifyUuid),
      ]) {
        expect(
          selectAutomaticBleChannels([
            gatt(legacyServiceUuid, [receiver, tx('AB01')]),
          ]),
          null,
        );
      }
    });

    test('unknown service is never selected even with known notify UUID', () {
      expect(
        selectAutomaticBleChannels([
          gatt('AB00', [rx(legacyNotifyUuid), tx('AB01')]),
        ]),
        null,
      );
      expect(
        selectAutomaticBleChannels([
          gatt('AB00', [rx('AB02'), tx('AB01')]),
        ]),
        null,
      );
    });

    test('duplicate services or characteristics cannot be auto resolved', () {
      expect(selectAutomaticBleChannels([primary(), primary()]), null);
      expect(selectAutomaticBleChannels([legacy(), legacy()]), null);
      expect(
        selectAutomaticBleChannels([
          gatt('FFF0', [rx('FFF1'), rx('FFF1'), tx('FFF2')]),
        ]),
        null,
      );
      expect(
        selectAutomaticBleChannels([
          gatt('FFF0', [rx('FFF1'), tx('FFF2'), tx('FFF2')]),
        ]),
        null,
      );
      expect(
        selectAutomaticBleChannels([
          gatt(legacyServiceUuid, [
            rx(legacyNotifyUuid),
            rx(legacyNotifyUuid),
            tx('AB01'),
          ]),
        ]),
        null,
      );
    });

    test('legacy counts a duplex notify as a writable characteristic', () {
      final duplex = BleGattCharacteristic(
        uuid: legacyNotifyUuid,
        notifiable: true,
        writeWithResponse: true,
      );
      final result = selectAutomaticBleChannels([
        gatt(legacyServiceUuid, [duplex]),
      ])!;
      expect(result.notify, same(result.write));
      expect(
        selectAutomaticBleChannels([
          gatt(legacyServiceUuid, [duplex, tx('AB01')]),
        ]),
        null,
      );
    });

    test('malformed persisted profile still permits discovery fallback', () {
      expect(
        selectAutomaticBleChannels([legacy()], serviceUuid: 'invalid')!.source,
        BleChannelSource.legacy,
      );
      expect(
        selectAutomaticBleChannels([primary()], serviceUuid: 'invalid'),
        null,
      );
    });

    test(
      'manual selection permits unknown service and explicit ambiguous writer',
      () {
        final service = gatt('AB00', [rx('AB01'), tx('AB02'), tx('AB03')]);
        final result = selectManualBleChannels(
          [service],
          service: service,
          notify: service.characteristics[0],
          write: service.characteristics[2],
        );
        expect(result.source, BleChannelSource.manual);
        expect(result.write, same(service.characteristics[2]));
      },
    );

    test(
      'manual selection rejects wrong capabilities and cross-service pair',
      () {
        final service = primary();
        final foreign = legacy();
        expect(
          () => selectManualBleChannels(
            [service, foreign],
            service: service,
            notify: service.characteristics[1],
            write: service.characteristics[1],
          ),
          throwsStateError,
        );
        expect(
          () => selectManualBleChannels(
            [service],
            service: service,
            notify: service.characteristics[0],
            write: service.characteristics[0],
          ),
          throwsStateError,
        );
        expect(
          () => selectManualBleChannels(
            [service, foreign],
            service: service,
            notify: service.characteristics[0],
            write: foreign.characteristics[1],
          ),
          throwsStateError,
        );
      },
    );

    test(
      'manual selection rejects stale discovery objects even with same UUIDs',
      () {
        final stale = primary();
        final current = primary();
        expect(
          () => selectManualBleChannels(
            [current],
            service: stale,
            notify: stale.characteristics[0],
            write: stale.characteristics[1],
          ),
          throwsStateError,
        );
        expect(
          () => selectManualBleChannels(
            [current],
            service: current,
            notify: current.characteristics[0],
            write: stale.characteristics[1],
          ),
          throwsStateError,
        );
      },
    );
  });

  group('connection lifecycle', () {
    late _BlePlatform platform;
    late ReactiveBleLink link;
    setUp(() {
      platform = _BlePlatform();
      link = ReactiveBleLink(ble: platform);
    });
    tearDown(() async {
      await link.disconnect();
      link.dispose();
      await flush();
    });

    test(
      'immediate disconnect cancels pending connect before platform access',
      () async {
        final pending = link.connect(const NearbyDevice('A', 'A', -50));
        await link.disconnect();
        await pending;
        expect(platform.connectCalls, isEmpty);
        expect(link.connected, false);
        expect(link.connecting, false);
      },
    );

    test(
      'disconnect during old teardown cannot be undone by pending connect',
      () async {
        await link.connect(const NearbyDevice('A', 'A', -50));
        final release = Completer<void>();
        platform.connections['A']!.onCancel = () => release.future;
        final pending = link.connect(const NearbyDevice('B', 'B', -50));
        await flush();
        final cancel = link.disconnect();
        release.complete();
        await Future.wait([pending, cancel]);
        expect(platform.connectCalls, ['A']);
        expect(link.connecting, false);
        expect(link.ready, false);
      },
    );

    test(
      'only the newest of rapid connect requests survives teardown',
      () async {
        await link.connect(const NearbyDevice('A', 'A', -50));
        final release = Completer<void>();
        platform.connections['A']!.onCancel = () => release.future;
        final second = link.connect(const NearbyDevice('B', 'B', -50));
        final third = link.connect(const NearbyDevice('C', 'C', -50));
        release.complete();
        await Future.wait([second, third]);
        expect(platform.connectCalls, ['A', 'C']);
        expect(link.deviceId, 'C');
      },
    );

    test(
      'late discovery from old session cannot enable or disconnect new one',
      () async {
        platform.discoveryGate = Completer<void>();
        await link.connect(const NearbyDevice('A', 'A', -50));
        platform.connected('A');
        await flush();
        await link.connect(const NearbyDevice('B', 'B', -50));
        platform.discoveryGate!.completeError(StateError('late old failure'));
        await flush();
        expect(link.deviceId, 'B');
        expect(link.connecting, true);
        expect(link.error, null);
        expect(link.discoveredServices, isEmpty);
      },
    );

    test('ambiguous service stays connected, applies explicit choice, sends only on write', () async {
      final receiver = _Characteristic(legacyNotifyUuid, notify: true);
      final first = _Characteristic('AB01', writable: true);
      final second = _Characteristic('AB02', writable: true);
      platform.services = [
        _Service(legacyServiceUuid, [receiver, first, second]),
      ];
      await link.connect(const NearbyDevice('A', 'A', -50));
      platform.connected('A');
      await flush();
      expect(link.connected, true);
      expect(link.ready, false);
      expect(receiver.subscribeCount, 0);
      final service = link.discoveredServices.single;
      await link.selectChannels(
        service: service,
        notify: service.characteristics[0],
        write: service.characteristics[2],
      );
      expect(link.ready, true);
      expect(receiver.subscribeCount, 1);
      expect(first.writes, isEmpty);
      expect(second.writes, isEmpty);
      final received = <List<int>>[];
      final subscription = link.incoming.stream.listen(received.add);
      receiver.notifications.add([1, 2]);
      expect(received, [
        [1, 2],
      ]);
      await link.write([3, 4]);
      expect(first.writes, isEmpty);
      expect(second.writes, [
        [3, 4],
      ]);
      await subscription.cancel();
    });

    test(
      'notification failure keeps connection and disables further sending',
      () async {
        final receiver = _Characteristic('FFF1', notify: true);
        final writer = _Characteristic('FFF2', writable: true);
        platform.services = [
          _Service('FFF0', [receiver, writer]),
        ];
        await link.connect(const NearbyDevice('A', 'A', -50));
        platform.connected('A');
        await flush();
        expect(link.ready, true);
        receiver.notifications.addError(StateError('notifications failed'));
        expect(link.connected, true);
        expect(link.ready, false);
        await expectLater(link.write([1]), throwsStateError);
        expect(writer.writes, isEmpty);
      },
    );

    test('disconnect during channel apply cannot re-enable it', () async {
      final receiver = _Characteristic('FFF1', notify: true);
      platform.services = [
        _Service('FFF0', [receiver, _Characteristic('FFF2', writable: true)]),
      ];
      await link.connect(const NearbyDevice('A', 'A', -50));
      platform.connected('A');
      await flush();
      final release = Completer<void>();
      receiver.notifications.onCancel = () => release.future;
      final service = link.discoveredServices.single;
      final pending = link.selectChannels(
        service: service,
        notify: service.characteristics[0],
        write: service.characteristics[1],
      );
      final cancel = link.disconnect();
      release.complete();
      await Future.wait([pending, cancel]);
      expect(link.ready, false);
      expect(link.connected, false);
      expect(receiver.subscribeCount, 1);
    });

    test(
      'old write completion cannot clear a newer connection send flag',
      () async {
        final firstWriter = _Characteristic('FFF2', writable: true)
          ..writeGate = Completer<void>();
        platform.services = [
          _Service('FFF0', [
            _Characteristic('FFF1', notify: true),
            firstWriter,
          ]),
        ];
        await link.connect(const NearbyDevice('A', 'A', -50));
        platform.connected('A');
        await flush();
        final firstWrite = expectLater(link.write([1]), throwsStateError);
        final secondWriter = _Characteristic('FFF2', writable: true)
          ..writeGate = Completer<void>();
        platform.services = [
          _Service('FFF0', [
            _Characteristic('FFF1', notify: true),
            secondWriter,
          ]),
        ];
        await link.connect(const NearbyDevice('B', 'B', -50));
        platform.connected('B');
        await flush();
        final secondWrite = link.write([2]);
        firstWriter.writeGate!.complete();
        await firstWrite;
        expect(link.sending, true);
        secondWriter.writeGate!.complete();
        await secondWrite;
        expect(link.sending, false);
      },
    );
  });
}

Future<void> flush() => Future<void>.delayed(Duration.zero);

class _BlePlatform extends Fake implements FlutterReactiveBle {
  final connectCalls = <String>[];
  final connections = <String, StreamController<ConnectionStateUpdate>>{};
  List<Service> services = [];
  Completer<void>? discoveryGate;
  @override
  BleStatus get status => BleStatus.ready;
  @override
  Stream<BleStatus> get statusStream => const Stream.empty();
  @override
  Stream<ConnectionStateUpdate> connectToDevice({
    required String id,
    Map<Uuid, List<Uuid>>? servicesWithCharacteristicsToDiscover,
    Duration? connectionTimeout,
  }) {
    connectCalls.add(id);
    final controller = StreamController<ConnectionStateUpdate>(sync: true);
    connections[id] = controller;
    return controller.stream;
  }

  void connected(String id) => connections[id]!.add(
    ConnectionStateUpdate(
      deviceId: id,
      connectionState: DeviceConnectionState.connected,
      failure: null,
    ),
  );
  @override
  Future<void> discoverAllServices(String deviceId) async =>
      discoveryGate?.future;
  @override
  Future<List<Service>> getDiscoveredServices(String deviceId) async =>
      services;
  @override
  Future<int> requestMtu({required String deviceId, required int mtu}) async =>
      23;
}

class _Service extends Fake implements Service {
  _Service(String uuid, this.characteristics)
    : id = Uuid.parse(normalizeBleUuid(uuid));
  @override
  final Uuid id;
  @override
  final List<Characteristic> characteristics;
}

class _Characteristic extends Fake implements Characteristic {
  _Characteristic(String uuid, {bool notify = false, bool writable = false})
    : id = Uuid.parse(normalizeBleUuid(uuid)),
      isNotifiable = notify,
      isWritableWithResponse = writable;
  final notifications = StreamController<List<int>>(sync: true);
  final writes = <List<int>>[];
  Completer<void>? writeGate;
  int subscribeCount = 0;
  @override
  final Uuid id;
  @override
  final bool isNotifiable;
  @override
  final bool isWritableWithResponse;
  @override
  bool get isIndicatable => false;
  @override
  bool get isWritableWithoutResponse => false;
  @override
  Stream<List<int>> subscribe() {
    subscribeCount++;
    return notifications.stream;
  }

  @override
  Future<void> write(List<int> value, {bool withResponse = true}) async {
    writes.add(List.of(value));
    await writeGate?.future;
  }
}
