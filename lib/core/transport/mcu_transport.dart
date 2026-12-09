import 'dart:typed_data';

import '../parser/mono_bitmap_encoder.dart';
import '../parser/navigation_data.dart';

/// Connection lifecycle states for an MCU transport link.
enum McuConnectionState {
  disconnected,
  connecting,
  connected,
  reconnecting,
  error,
}

/// Static network endpoint (host/IP and TCP port) for the target MCU.
class McuEndpoint {
  const McuEndpoint({required this.host, required this.port});

  static const String defaultHost = '192.168.1.50';
  static const int defaultPort = 8080;
  static const McuEndpoint defaultEndpoint = McuEndpoint(
    host: defaultHost,
    port: defaultPort,
  );

  final String host;
  final int port;

  String get address => '$host:$port';

  Map<String, dynamic> toJson() => {'host': host, 'port': port};

  factory McuEndpoint.fromJson(Map<String, dynamic> json) {
    final rawHost = json['host']?.toString().trim() ?? '';
    final rawPort = json['port'];
    final parsedPort = rawPort is int
        ? rawPort
        : int.tryParse(rawPort?.toString() ?? '');
    if (rawHost.isEmpty ||
        RegExp(r'\s').hasMatch(rawHost) ||
        parsedPort == null ||
        parsedPort < 1 ||
        parsedPort > 65535) {
      return defaultEndpoint;
    }
    return McuEndpoint(host: rawHost, port: parsedPort);
  }

  /// Validates raw IP/hostname and port inputs, returning a Vietnamese error
  /// message when invalid or `null` when valid.
  static String? validate(String host, String portText) {
    final trimmedHost = host.trim();
    if (trimmedHost.isEmpty) {
      return 'Vui lòng nhập địa chỉ IP hoặc hostname của MCU.';
    }
    if (RegExp(r'\s').hasMatch(trimmedHost)) {
      return 'Địa chỉ IP / hostname không được chứa khoảng trắng.';
    }

    final parsedPort = int.tryParse(portText.trim());
    if (parsedPort == null || parsedPort < 1 || parsedPort > 65535) {
      return 'Port không hợp lệ (phải nằm trong khoảng 1–65535).';
    }
    return null;
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is McuEndpoint && other.host == host && other.port == port;
  }

  @override
  int get hashCode => Object.hash(host, port);

  @override
  String toString() => 'McuEndpoint($address)';
}

/// Snapshot of MCU transport status, telemetry, and last error/info message.
class McuTransportStatus {
  const McuTransportStatus({
    required this.state,
    this.endpoint,
    this.message,
    this.sentCount = 0,
    this.lastSentAt,
    this.lastSentPayload,
  });

  static const McuTransportStatus initial = McuTransportStatus(
    state: McuConnectionState.disconnected,
  );

  final McuConnectionState state;
  final McuEndpoint? endpoint;
  final String? message;
  final int sentCount;
  final DateTime? lastSentAt;
  final String? lastSentPayload;

  bool get isConnected => state == McuConnectionState.connected;
  bool get isBusy =>
      state == McuConnectionState.connecting ||
      state == McuConnectionState.reconnecting;

  McuTransportStatus copyWith({
    McuConnectionState? state,
    McuEndpoint? endpoint,
    String? message,
    bool clearMessage = false,
    int? sentCount,
    DateTime? lastSentAt,
    String? lastSentPayload,
  }) {
    return McuTransportStatus(
      state: state ?? this.state,
      endpoint: endpoint ?? this.endpoint,
      message: clearMessage ? null : (message ?? this.message),
      sentCount: sentCount ?? this.sentCount,
      lastSentAt: lastSentAt ?? this.lastSentAt,
      lastSentPayload: lastSentPayload ?? this.lastSentPayload,
    );
  }
}

/// Abstract contract for streaming [NavigationData] payloads to an MCU.
abstract class McuTransport {
  McuTransportStatus get status;
  Stream<McuTransportStatus> get statusStream;

  Future<void> connect(McuEndpoint endpoint);
  Future<void> disconnect();
  Future<bool> send(NavigationData data);
  Future<void> dispose();
}

/// Builds a sample [NavigationData] payload with a valid 32x32 1-bit arrow
/// bitmap encoded as Base64 in `ico` for testing the MCU TCP link.
NavigationData buildSampleTestNavigationData() {
  final alpha32 = Uint8List(MonoBitmapEncoder.pixelCount);

  void setPixel(int x, int y) {
    if (x >= 0 &&
        x < MonoBitmapEncoder.width &&
        y >= 0 &&
        y < MonoBitmapEncoder.height) {
      alpha32[y * MonoBitmapEncoder.width + x] = 255;
    }
  }

  // Draw a crisp upward arrow shaft + arrowhead inside the 32x32 grid.
  for (var y = 10; y <= 27; y++) {
    for (var x = 14; x <= 17; x++) {
      setPixel(x, y);
    }
  }
  for (var row = 0; row <= 8; row++) {
    final y = 4 + row;
    for (var x = 15 - row; x <= 16 + row; x++) {
      setPixel(x, y);
    }
  }

  final ico = MonoBitmapEncoder.encodeAlpha32ToBase64(alpha32);
  return NavigationData(
    status: NavigationData.statusNavigating,
    distance: '700 m',
    street: 'D. Le Van Viet',
    ico: ico,
    duration: '25 phut',
    remainingDistance: '13 km',
    eta: '15:35',
  );
}
