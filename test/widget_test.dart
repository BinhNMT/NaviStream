import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:navistream/core/native/notification_bridge.dart';
import 'package:navistream/core/parser/mono_bitmap_encoder.dart';
import 'package:navistream/core/parser/navigation_data.dart';
import 'package:navistream/core/transport/mcu_transport.dart';
import 'package:navistream/presentation/controllers/raw_log_controller.dart';
import 'package:navistream/presentation/screens/home_screen.dart';
import 'package:navistream/presentation/widgets/mono_bitmap_preview.dart';

class _FakeNotificationBridge implements NotificationBridge {
  final StreamController<RawNotificationEvent> controller =
      StreamController<RawNotificationEvent>.broadcast();

  bool granted = false;
  bool connected = false;
  bool openedSettings = false;

  @override
  Future<bool> isPermissionGranted() async => granted;

  @override
  Future<bool> isListenerConnected() async => connected;

  @override
  Future<void> openNotificationListenerSettings() async {
    openedSettings = true;
  }

  @override
  Future<String?> getAppStorageDir() async => null;

  @override
  Stream<RawNotificationEvent> get rawNotifications => controller.stream;

  Future<void> dispose() => controller.close();
}

class _FakeMcuTransport implements McuTransport {
  final StreamController<McuTransportStatus> _controller =
      StreamController<McuTransportStatus>.broadcast();
  McuTransportStatus _status = McuTransportStatus.initial;
  final List<NavigationData> sentPayloads = [];
  McuEndpoint? lastEndpoint;

  @override
  McuTransportStatus get status => _status;

  @override
  Stream<McuTransportStatus> get statusStream => _controller.stream;

  void _emit(McuTransportStatus next) {
    _status = next;
    if (!_controller.isClosed) {
      _controller.add(next);
    }
  }

  @override
  Future<void> connect(McuEndpoint endpoint) async {
    lastEndpoint = endpoint;
    _emit(
      _status.copyWith(
        state: McuConnectionState.connected,
        endpoint: endpoint,
        sentCount: 0,
        clearMessage: true,
      ),
    );
  }

  @override
  Future<void> disconnect() async {
    _emit(
      _status.copyWith(
        state: McuConnectionState.disconnected,
        clearMessage: true,
      ),
    );
  }

  @override
  Future<bool> send(NavigationData data) async {
    if (!_status.isConnected) return false;
    sentPayloads.add(data);
    _emit(
      _status.copyWith(
        sentCount: _status.sentCount + 1,
        lastSentAt: DateTime.now(),
        lastSentPayload: data.toJsonLine().trimRight(),
      ),
    );
    return true;
  }

  @override
  Future<void> dispose() async {
    await _controller.close();
  }
}

void main() {
  group('RawNotificationEvent', () {
    test('parses raw map and formats JSON log safely', () {
      final event = RawNotificationEvent.fromMap({
        'eventType': 'posted',
        'packageName': 'com.google.android.apps.maps',
        'id': 101,
        'tag': 'navigation',
        'key': '0|com.google.android.apps.maps|101|navigation|1000',
        'postTime': 1700000000000,
        'isOngoing': true,
        'category': 'navigation',
        'tickerText': '200 m - Rẽ trái',
        'extras': {
          'android.title': '200 m',
          'android.text': 'Rẽ trái vào Đường Láng',
        },
      });

      expect(event.eventType, 'posted');
      expect(event.packageName, 'com.google.android.apps.maps');
      expect(event.id, 101);
      expect(event.isOngoing, isTrue);
      expect(event.extras['android.title'], '200 m');
      expect(event.toFormattedLog(), contains('Rẽ trái vào Đường Láng'));
    });
  });

  group('RawLogController & HomeScreen', () {
    testWidgets('displays permission status, live raw logs, and clears logs', (
      WidgetTester tester,
    ) async {
      final bridge = _FakeNotificationBridge()
        ..granted = true
        ..connected = true;
      final controller = RawLogController(bridge: bridge);

      await tester.pumpWidget(
        MaterialApp(home: HomeScreen(controller: controller)),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Quyền Notification Listener: Đã cấp'),
        findsOneWidget,
      );
      expect(find.text('Google Maps Raw Logs (0)'), findsOneWidget);

      bridge.controller.add(
        RawNotificationEvent.fromMap({
          'eventType': 'posted',
          'packageName': 'com.google.android.apps.maps',
          'id': 1,
          'postTime': 1700000000000,
          'isOngoing': true,
          'extras': {'android.title': '150 m', 'android.text': 'Đi thẳng'},
        }),
      );
      await tester.pumpAndSettle();

      expect(find.text('Google Maps Raw Logs (1)'), findsOneWidget);
      expect(find.textContaining('Đi thẳng'), findsOneWidget);

      await tester.tap(find.text('Clear'));
      await tester.pumpAndSettle();

      expect(find.text('Google Maps Raw Logs (0)'), findsOneWidget);

      controller.dispose();
      await bridge.dispose();
    });

    testWidgets(
      'displays bitmap preview with hash id and records trip history',
      (WidgetTester tester) async {
        final bridge = _FakeNotificationBridge()
          ..granted = true
          ..connected = true;
        final controller = RawLogController(bridge: bridge);

        await tester.pumpWidget(
          MaterialApp(home: HomeScreen(controller: controller)),
        );
        await tester.pumpAndSettle();

        final samplePng = Uint8List.fromList([
          0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
          0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
          0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
          0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
          0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
          0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
          0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
          0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
          0x42, 0x60, 0x82,
        ]);

        final sampleAlpha32 = Uint8List(MonoBitmapEncoder.pixelCount);
        for (var i = 0; i < 32; i++) {
          sampleAlpha32[i * 32 + 16] = 255;
        }

        bridge.controller.add(
          RawNotificationEvent.fromMap({
            'eventType': 'posted',
            'packageName': 'com.google.android.apps.maps',
            'id': 2,
            'postTime': 1700000001000,
            'isOngoing': true,
            'category': 'navigation',
            'largeIconHash': '13ed96aa7be74e96',
            'largeIconPng': samplePng,
            'largeIconAlpha32': sampleAlpha32,
            'extras': {
              'android.title': '700 m',
              'android.text': 'Đ. Lê Văn Việt',
              'android.subText': '25 phút · 13 km · Dự kiến 15:35',
            },
          }),
        );
        await tester.pumpAndSettle();

        expect(find.text('13ed96aa7be74e96'), findsOneWidget);
        expect(find.byType(Image), findsOneWidget);
        expect(find.byType(MonoBitmapPreview), findsOneWidget);
        expect(find.text('Trip: 1 bước'), findsOneWidget);

        await tester.tap(find.byIcon(Icons.history));
        await tester.pumpAndSettle();

        expect(find.text('Lịch sử chuyến đi'), findsOneWidget);
        expect(find.text('D. Le Van Viet'), findsOneWidget);
        expect(find.text('1 bước'), findsOneWidget);

        await tester.tap(find.text('D. Le Van Viet'));
        await tester.pumpAndSettle();

        expect(find.byType(MonoBitmapPreview), findsOneWidget);
        expect(find.text('32x32 1-bit'), findsOneWidget);

        controller.dispose();
        await bridge.dispose();
      },
    );

    testWidgets(
      'configures MCU endpoint, validates port, sends test payload, and forwards live navigation',
      (WidgetTester tester) async {
        final bridge = _FakeNotificationBridge()
          ..granted = true
          ..connected = true;
        final transport = _FakeMcuTransport();
        final controller = RawLogController(
          bridge: bridge,
          mcuTransport: transport,
        );

        await tester.pumpWidget(
          MaterialApp(home: HomeScreen(controller: controller)),
        );
        await tester.pumpAndSettle();

        expect(find.text('MCU Wi-Fi TCP'), findsOneWidget);
        expect(find.text('Chưa kết nối'), findsOneWidget);
        expect(find.text('192.168.1.50'), findsOneWidget);
        expect(find.text('8080'), findsOneWidget);

        // Invalid port triggers validation error without connecting.
        await tester.enterText(find.widgetWithText(TextField, 'Port'), '99999');
        await tester.tap(find.text('Kết nối'));
        await tester.pumpAndSettle();

        expect(find.textContaining('Port không hợp lệ'), findsOneWidget);
        expect(transport.lastEndpoint, isNull);

        // Valid IP and port connect and enable Send Test.
        await tester.enterText(
          find.widgetWithText(TextField, 'IP MCU'),
          '192.168.1.88',
        );
        await tester.enterText(find.widgetWithText(TextField, 'Port'), '8081');
        await tester.tap(find.text('Kết nối'));
        await tester.pumpAndSettle();

        expect(transport.lastEndpoint, const McuEndpoint(host: '192.168.1.88', port: 8081));
        expect(find.text('Đã kết nối'), findsOneWidget);
        expect(find.text('Đã gửi: 0 gói'), findsOneWidget);

        // Send Test sends sample JSON + 32x32 1-bit bitmap.
        await tester.tap(find.text('Send Test'));
        await tester.pumpAndSettle();

        expect(transport.sentPayloads.length, 1);
        expect(transport.sentPayloads.first.ico.length, 172);
        expect(find.textContaining('Đã gửi: 1 gói'), findsOneWidget);

        // Live Google Maps notification auto-forwards to MCU.
        final alpha32 = Uint8List(MonoBitmapEncoder.pixelCount)..[0] = 255;
        bridge.controller.add(
          RawNotificationEvent.fromMap({
            'eventType': 'posted',
            'packageName': 'com.google.android.apps.maps',
            'id': 9,
            'postTime': 1700000009000,
            'isOngoing': true,
            'category': 'navigation',
            'largeIconHash': 'abcdef0123456789',
            'largeIconAlpha32': alpha32,
            'extras': {
              'android.title': '350 m',
              'android.text': 'Cầu Sài Gòn',
              'android.subText': '12 phút · 5 km · Dự kiến 16:00',
            },
          }),
        );
        await tester.pumpAndSettle();

        expect(transport.sentPayloads.length, 2);
        expect(transport.sentPayloads.last.street, 'Cau Sai Gon');
        expect(find.textContaining('Đã gửi: 2 gói'), findsOneWidget);

        // Disconnect returns to disconnected state.
        await tester.tap(find.text('Ngắt kết nối'));
        await tester.pumpAndSettle();
        expect(find.text('Chưa kết nối'), findsOneWidget);

        controller.dispose();
        await bridge.dispose();
      },
    );
  });
}
