import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:navistream/core/native/notification_bridge.dart';
import 'package:navistream/core/parser/maps_notification_parser.dart';
import 'package:navistream/core/parser/mono_bitmap_encoder.dart';
import 'package:navistream/core/parser/navigation_data.dart';
import 'package:navistream/core/storage/mcu_config_store.dart';
import 'package:navistream/core/transport/mcu_transport.dart';
import 'package:navistream/core/transport/tcp_mcu_transport.dart';
import 'package:navistream/presentation/controllers/raw_log_controller.dart';

class _FakeNotificationBridge implements NotificationBridge {
  final StreamController<RawNotificationEvent> controller =
      StreamController<RawNotificationEvent>.broadcast();

  @override
  Future<bool> isPermissionGranted() async => true;

  @override
  Future<bool> isListenerConnected() async => true;

  @override
  Future<void> openNotificationListenerSettings() async {}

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
  final List<McuEndpoint> connectRequests = [];
  bool failNextSend = false;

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
    connectRequests.add(endpoint);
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
    if (!_status.isConnected || failNextSend) {
      failNextSend = false;
      return false;
    }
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
  group('McuEndpoint & McuConfigStore', () {
    test('validates host and port ranges', () {
      expect(McuEndpoint.validate('192.168.1.50', '8080'), isNull);
      expect(McuEndpoint.validate('esp32.local', '1'), isNull);
      expect(McuEndpoint.validate('10.0.0.2', '65535'), isNull);

      expect(McuEndpoint.validate('   ', '8080'), isNotNull);
      expect(McuEndpoint.validate('192.168.1. 50', '8080'), isNotNull);
      expect(McuEndpoint.validate('192.168.1.50', '0'), isNotNull);
      expect(McuEndpoint.validate('192.168.1.50', '65536'), isNotNull);
      expect(McuEndpoint.validate('192.168.1.50', 'abc'), isNotNull);
    });

    test('serializes, deserializes, and compares McuEndpoint', () {
      const endpoint = McuEndpoint(host: '192.168.4.1', port: 9000);
      final restored = McuEndpoint.fromJson(endpoint.toJson());
      expect(restored, endpoint);
      expect(restored.hashCode, endpoint.hashCode);
      expect(restored.address, '192.168.4.1:9000');

      expect(
        McuEndpoint.fromJson({'host': '', 'port': 99999}),
        McuEndpoint.defaultEndpoint,
      );
    });

    test('persists and reloads endpoint in McuConfigStore', () async {
      final tempDir = await Directory.systemTemp.createTemp('navistream_cfg_');
      try {
        final store1 = McuConfigStore();
        final initial = await store1.init(tempDir.path);
        expect(initial, McuEndpoint.defaultEndpoint);

        const custom = McuEndpoint(host: '192.168.1.77', port: 9090);
        await store1.save(custom);

        final store2 = McuConfigStore();
        final reloaded = await store2.init(tempDir.path);
        expect(reloaded, custom);
      } finally {
        await tempDir.delete(recursive: true);
      }
    });
  });

  group('buildSampleTestNavigationData', () {
    test('produces valid ASCII JSON line with 128-byte Base64 bitmap', () {
      final sample = buildSampleTestNavigationData();
      expect(sample.status, NavigationData.statusNavigating);
      expect(sample.ico.length, 172);

      final decodedBytes = MonoBitmapEncoder.decodeBase64ToMonoBytes(sample.ico);
      expect(decodedBytes, isNotNull);
      expect(decodedBytes!.length, MonoBitmapEncoder.packedByteLength);
      expect(decodedBytes.any((b) => b != 0), isTrue);

      final line = sample.toJsonLine();
      expect(line.endsWith('\n'), isTrue);
      expect(line.codeUnits.every((c) => c >= 0x0A && c <= 0x7E), isTrue);
    });
  });

  group('TcpMcuTransport', () {
    test('connects and sends JSON line payload over loopback TCP', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final receivedLines = <String>[];
      final receivedCompleter = Completer<void>();

      final serverSub = server.listen((client) {
        utf8.decoder
            .bind(client)
            .transform(const LineSplitter())
            .listen((line) {
          receivedLines.add(line);
          if (!receivedCompleter.isCompleted) {
            receivedCompleter.complete();
          }
        });
      });

      final transport = TcpMcuTransport(autoReconnect: false);
      try {
        await transport.connect(
          McuEndpoint(host: InternetAddress.loopbackIPv4.address, port: server.port),
        );
        expect(transport.status.isConnected, isTrue);

        final sample = buildSampleTestNavigationData();
        final sent = await transport.send(sample);
        expect(sent, isTrue);
        expect(transport.status.sentCount, 1);

        await receivedCompleter.future.timeout(const Duration(seconds: 2));
        expect(receivedLines, [sample.toJsonLine().trimRight()]);

        final decoded = jsonDecode(receivedLines.single) as Map<String, dynamic>;
        expect(decoded['st'], 1);
        expect(decoded['dist'], '700 m');
        expect(decoded['str'], 'D. Le Van Viet');
        expect(decoded['ico'], sample.ico);
        expect(decoded['dur'], '25 phut');
        expect(decoded['rem'], '13 km');
        expect(decoded['eta'], '15:35');
      } finally {
        await transport.dispose();
        await serverSub.cancel();
        await server.close();
      }
    });

    test('serializes concurrent send() calls without StreamSink error', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final receivedLines = <String>[];
      final allReceived = Completer<void>();

      final serverSub = server.listen((client) {
        utf8.decoder
            .bind(client)
            .transform(const LineSplitter())
            .listen((line) {
          receivedLines.add(line);
          if (receivedLines.length == 5 && !allReceived.isCompleted) {
            allReceived.complete();
          }
        });
      });

      final transport = TcpMcuTransport(autoReconnect: false);
      try {
        await transport.connect(
          McuEndpoint(host: InternetAddress.loopbackIPv4.address, port: server.port),
        );

        final futures = List.generate(5, (i) {
          return transport.send(
            NavigationData(
              status: NavigationData.statusNavigating,
              distance: '${(i + 1) * 100} m',
              street: 'Duong $i',
              ico: '',
              duration: '5 phut',
              remainingDistance: '1 km',
              eta: '12:0$i',
            ),
          );
        });

        final results = await Future.wait(futures);
        expect(results, everyElement(isTrue));
        await allReceived.future.timeout(const Duration(seconds: 2));
        expect(receivedLines.length, 5);
        for (var i = 0; i < 5; i++) {
          final parsed = jsonDecode(receivedLines[i]) as Map<String, dynamic>;
          expect(parsed['dist'], '${(i + 1) * 100} m');
        }
      } finally {
        await transport.dispose();
        await serverSub.cancel();
        await server.close();
      }
    });

    test('auto-reconnects after unexpected server drop and stops on manual disconnect', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final clients = <Socket>[];
      final firstConnected = Completer<Socket>();
      final secondConnected = Completer<Socket>();

      final serverSub = server.listen((client) {
        clients.add(client);
        if (!firstConnected.isCompleted) {
          firstConnected.complete(client);
        } else if (!secondConnected.isCompleted) {
          secondConnected.complete(client);
        }
      });

      final transport = TcpMcuTransport(
        reconnectDelay: const Duration(milliseconds: 80),
        maxReconnectAttempts: 3,
        autoReconnect: true,
      );
      final observedStates = <McuConnectionState>[];
      final stateSub = transport.statusStream.listen(
        (s) => observedStates.add(s.state),
      );

      try {
        await transport.connect(
          McuEndpoint(host: InternetAddress.loopbackIPv4.address, port: server.port),
        );
        final firstClient = await firstConnected.future.timeout(
          const Duration(seconds: 2),
        );

        // Simulate MCU abruptly closing TCP connection.
        firstClient.destroy();

        await secondConnected.future.timeout(const Duration(seconds: 3));
        await Future<void>.delayed(const Duration(milliseconds: 50));

        expect(observedStates, contains(McuConnectionState.reconnecting));
        expect(transport.status.isConnected, isTrue);

        // Manual disconnect must not trigger reconnect.
        await transport.disconnect();
        await Future<void>.delayed(const Duration(milliseconds: 150));
        expect(transport.status.state, McuConnectionState.disconnected);
        expect(clients.length, 2);
      } finally {
        await stateSub.cancel();
        await transport.dispose();
        for (final c in clients) {
          c.destroy();
        }
        await serverSub.cancel();
        await server.close();
      }
    });

    test('exhausts reconnect attempts and emits error when server stays closed', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = server.port;
      final firstConnected = Completer<Socket>();
      final serverSub = server.listen((client) {
        if (!firstConnected.isCompleted) {
          firstConnected.complete(client);
        }
      });

      final transport = TcpMcuTransport(
        connectTimeout: const Duration(milliseconds: 300),
        reconnectDelay: const Duration(milliseconds: 50),
        maxReconnectAttempts: 1,
        autoReconnect: true,
      );

      final errorReached = Completer<McuTransportStatus>();
      final sub = transport.statusStream.listen((s) {
        if (s.state == McuConnectionState.error && !errorReached.isCompleted) {
          errorReached.complete(s);
        }
      });

      try {
        await transport.connect(
          McuEndpoint(host: InternetAddress.loopbackIPv4.address, port: port),
        );
        final firstClient = await firstConnected.future;

        await serverSub.cancel();
        await server.close();
        firstClient.destroy();

        final status = await errorReached.future.timeout(
          const Duration(seconds: 3),
        );
        expect(status.state, McuConnectionState.error);
        expect(status.message, isNotNull);
      } finally {
        await sub.cancel();
        await transport.dispose();
      }
    });

    test('emits error state when connection is refused', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final unusedPort = server.port;
      await server.close();

      final transport = TcpMcuTransport(
        connectTimeout: const Duration(milliseconds: 500),
        autoReconnect: false,
      );
      try {
        await transport.connect(
          McuEndpoint(host: InternetAddress.loopbackIPv4.address, port: unusedPort),
        );
        expect(transport.status.state, McuConnectionState.error);
        expect(transport.status.message, contains('$unusedPort'));
      } finally {
        await transport.dispose();
      }
    });
  });

  group('RawLogController MCU streaming integration', () {
    test('streams navigation updates, deduplicates repeats, sends stopped after debounce, and keeps Send Test out of trips', () async {
      final bridge = _FakeNotificationBridge();
      final transport = _FakeMcuTransport();
      final tracker = NavigationSessionTracker(
        removedDebounce: const Duration(milliseconds: 60),
      );
      final controller = RawLogController(
        bridge: bridge,
        tracker: tracker,
        mcuTransport: transport,
      );

      await controller.initialize();
      await controller.connectMcu(host: '192.168.1.50', portText: '8080');
      expect(controller.isMcuConnected, isTrue);

      final alpha32 = Uint8List(MonoBitmapEncoder.pixelCount);
      alpha32[16] = 255;

      final navEvent = RawNotificationEvent.fromMap({
        'eventType': 'posted',
        'packageName': 'com.google.android.apps.maps',
        'id': 1,
        'postTime': 1700000001000,
        'isOngoing': true,
        'category': 'navigation',
        'largeIconHash': '13ed96aa7be74e96',
        'largeIconAlpha32': alpha32,
        'extras': {
          'android.title': '700 m',
          'android.text': 'Đ. Lê Văn Việt',
          'android.subText': '25 phút · 13 km · Dự kiến 15:35',
        },
      });

      bridge.controller.add(navEvent);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(transport.sentPayloads.length, 1);
      expect(transport.sentPayloads.first.street, 'D. Le Van Viet');
      expect(transport.sentPayloads.first.ico.length, 172);
      expect(controller.trips.length, 1);

      // Identical consecutive navigation payload should be deduplicated.
      bridge.controller.add(navEvent);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(transport.sentPayloads.length, 1);

      // Removed event should emit st: 0 after debounce.
      bridge.controller.add(
        RawNotificationEvent.fromMap({
          'eventType': 'removed',
          'packageName': 'com.google.android.apps.maps',
          'id': 1,
          'postTime': 1700000002000,
          'isOngoing': false,
          'category': 'navigation',
        }),
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(transport.sentPayloads.length, 2);
      expect(transport.sentPayloads.last.status, NavigationData.statusStopped);
      expect(transport.sentPayloads.last.ico, '');

      // Send Test must transmit sample payload without creating a new trip.
      final testSent = await controller.sendTestToMcu();
      expect(testSent, isTrue);
      expect(transport.sentPayloads.length, 3);
      expect(transport.sentPayloads.last.ico.length, 172);
      expect(controller.trips.length, 1);

      controller.dispose();
      await bridge.dispose();
    });
  });
}
