const ch9141ServiceUuid = '0000fff0-0000-1000-8000-00805f9b34fb';
const ch9141NotifyUuid = '0000fff1-0000-1000-8000-00805f9b34fb';
const ch9141WriteUuid = '0000fff2-0000-1000-8000-00805f9b34fb';
const legacyServiceUuid = 'a2345678-b234-c234-d234-e23456789abc';
const legacyNotifyUuid = '12345678-1234-5678-abcd-ba9876543210';

String normalizeBleUuid(String value) {
  final id = value.trim().toLowerCase();
  if (RegExp(r'^[0-9a-f]{4}$').hasMatch(id)) {
    return '0000$id-0000-1000-8000-00805f9b34fb';
  }
  if (RegExp(r'^[0-9a-f]{8}$').hasMatch(id)) {
    return '$id-0000-1000-8000-00805f9b34fb';
  }
  if (!RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')
      .hasMatch(id)) {
    throw const FormatException('UUID 应为 4、8 位十六进制或标准 128 位格式');
  }
  return id;
}

/// Discovery instance identity is retained, including repeated UUIDs.
class BleGattCharacteristic {
  BleGattCharacteristic({
    required String uuid,
    this.notifiable = false,
    this.indicatable = false,
    this.writeWithResponse = false,
    this.writeWithoutResponse = false,
  }) : uuid = normalizeBleUuid(uuid);

  final String uuid;
  final bool notifiable;
  final bool indicatable;
  final bool writeWithResponse;
  final bool writeWithoutResponse;
  bool get canNotify => notifiable || indicatable;
  bool get canWrite => writeWithResponse || writeWithoutResponse;
}

class BleGattService {
  BleGattService({
    required String uuid,
    required Iterable<BleGattCharacteristic> characteristics,
  }) : uuid = normalizeBleUuid(uuid),
       characteristics = List.unmodifiable(characteristics);
  final String uuid;
  final List<BleGattCharacteristic> characteristics;
}

enum BleChannelSource { configured, legacy, manual }

class BleChannelSelection {
  const BleChannelSelection._(
    this.service,
    this.notify,
    this.write,
    this.source,
  );
  final BleGattService service;
  final BleGattCharacteristic notify;
  final BleGattCharacteristic write;
  final BleChannelSource source;
}

T? _unique<T>(Iterable<T> values) {
  final iterator = values.iterator;
  if (!iterator.moveNext()) return null;
  final result = iterator.current;
  return iterator.moveNext() ? null : result;
}

/// Configured channels win. Only the known legacy service/notify pair with
/// exactly one writable characteristic is eligible for automatic fallback.
BleChannelSelection? selectAutomaticBleChannels(
  List<BleGattService> services, {
  String serviceUuid = ch9141ServiceUuid,
  String notifyUuid = ch9141NotifyUuid,
  String writeUuid = ch9141WriteUuid,
}) {
  try {
    final serviceId = normalizeBleUuid(serviceUuid);
    final notifyId = normalizeBleUuid(notifyUuid);
    final writeId = normalizeBleUuid(writeUuid);
    final service = _unique(services.where((item) => item.uuid == serviceId));
    if (service != null) {
      final notify = _unique(
        service.characteristics.where((item) => item.uuid == notifyId),
      );
      final write = _unique(
        service.characteristics.where((item) => item.uuid == writeId),
      );
      if (notify != null &&
          write != null &&
          notify.canNotify &&
          write.canWrite) {
        return BleChannelSelection._(
          service,
          notify,
          write,
          BleChannelSource.configured,
        );
      }
    }
  } on FormatException {
    // A malformed saved profile must not prevent discovery/manual selection.
  }
  final legacy = _unique(
    services.where((item) => item.uuid == legacyServiceUuid),
  );
  if (legacy == null) return null;
  final notify = _unique(
    legacy.characteristics.where((item) => item.uuid == legacyNotifyUuid),
  );
  final write = _unique(legacy.characteristics.where((item) => item.canWrite));
  if (notify == null || !notify.canNotify || write == null) return null;
  return BleChannelSelection._(legacy, notify, write, BleChannelSource.legacy);
}

/// Validate current discovery membership, same-service choices and capabilities
/// before using a manually selected pair. One duplex characteristic is valid.
BleChannelSelection selectManualBleChannels(
  List<BleGattService> services, {
  required BleGattService service,
  required BleGattCharacteristic notify,
  required BleGattCharacteristic write,
}) {
  if (!services.contains(service) ||
      !service.characteristics.contains(notify) ||
      !service.characteristics.contains(write)) {
    throw StateError('通道已失效或不属于同一服务，请重新选择');
  }
  if (!notify.canNotify) throw StateError('接收通道必须支持 Notify 或 Indicate');
  if (!write.canWrite) {
    throw StateError('发送通道必须支持 Write 或 Write Without Response');
  }
  return BleChannelSelection._(service, notify, write, BleChannelSource.manual);
}
