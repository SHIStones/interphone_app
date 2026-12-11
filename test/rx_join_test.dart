import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interphone_app/services/app_state.dart';
import 'package:interphone_app/ui/settings_page.dart';

import 'support/fake_ble.dart';

/// SSCOM-style packet joining: bytes that arrive inside the configured window
/// are shown as a single RX entry, and the parse result is unaffected.
void main() {
  const frame =
      '{"list":[{"ID":"FEED0001","Time":"2026-12-11 09:00:00","lat":38.0,'
      '"lon":114.0,"RSSI":-71,"SNR":9,"slot":3,"battery":90,"sos":0}]}\r\n';

  List<String> rxTexts(AppState state) => state.terminal
      .where((entry) => entry.direction == 'RX')
      .map((entry) => entry.text)
      .toList();

  test('joins notifications inside the window into one entry', () async {
    final state = AppState(FakeBle(), ticking: false);
    await state.setRxJoinMs(50);
    final bytes = frame.codeUnits;
    state.receive(bytes.sublist(0, 40));
    state.receive(bytes.sublist(40, 100));
    state.receive(bytes.sublist(100));

    expect(rxTexts(state), isEmpty, reason: '窗口内还不应该输出');

    await Future<void>.delayed(const Duration(milliseconds: 120));
    final entries = rxTexts(state);
    expect(entries, hasLength(1));
    expect(entries.single, frame);
    // 合并只影响显示，解析与计数照旧。
    expect(state.records.containsKey('FEED0001'), isTrue);
    expect(state.packetsOf('FEED0001'), 1);
    state.dispose();
  });

  test('keeps writing one entry per notification when the join is off', () {
    final state = AppState(FakeBle(), ticking: false);
    state.setRxJoinMs(0);
    final bytes = frame.codeUnits;
    state.receive(bytes.sublist(0, 40));
    state.receive(bytes.sublist(40));

    expect(rxTexts(state), hasLength(2));
    expect(state.records.containsKey('FEED0001'), isTrue);
    state.dispose();
  });

  test('flushRx writes the buffered bytes immediately', () async {
    final state = AppState(FakeBle(), ticking: false);
    await state.setRxJoinMs(500);
    state.receive('{"list":[]}'.codeUnits);
    expect(rxTexts(state), isEmpty);

    state.flushRx();
    expect(rxTexts(state), hasLength(1));
    expect(rxTexts(state).single, '{"list":[]}');
    state.dispose();
  });

  test('clearTerminal drops the buffered bytes', () async {
    final state = AppState(FakeBle(), ticking: false);
    await state.setRxJoinMs(500);
    state.receive('{"list":['.codeUnits);
    state.clearTerminal();

    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(rxTexts(state), isEmpty);
    state.dispose();
  });

  testWidgets('settings page saves the join timeout', (tester) async {
    final state = AppState(FakeBle(), ticking: false);
    await tester.pumpWidget(MaterialApp(home: SettingsPage(state: state)));
    await tester.pump();

    expect(find.byKey(const Key('rx-join-ms')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('rx-join-ms')), '0');
    final save = find.text('保存设置');
    await tester.scrollUntilVisible(
      save,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pumpAndSettle();

    expect(state.rxJoinMs, 0);
    state.dispose();
  });
}