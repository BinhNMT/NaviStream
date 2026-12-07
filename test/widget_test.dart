import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:navistream/core/native/notification_bridge.dart';
import 'package:navistream/presentation/controllers/raw_log_controller.dart';
import 'package:navistream/presentation/screens/home_screen.dart';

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
        expect(find.text('Trip: 1 bước'), findsOneWidget);

        await tester.tap(find.byIcon(Icons.history));
        await tester.pumpAndSettle();

        expect(find.text('Lịch sử chuyến đi'), findsOneWidget);
        expect(find.text('D. Le Van Viet'), findsOneWidget);
        expect(find.text('1 bước'), findsOneWidget);

        controller.dispose();
        await bridge.dispose();
      },
    );
  });
}
