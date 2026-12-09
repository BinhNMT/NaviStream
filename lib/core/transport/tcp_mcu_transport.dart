import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../parser/navigation_data.dart';
import 'mcu_transport.dart';

/// Raw TCP Socket implementation of [McuTransport] using `\n`-delimited JSON lines.
class TcpMcuTransport implements McuTransport {
  TcpMcuTransport({
    this.connectTimeout = const Duration(seconds: 5),
    this.reconnectDelay = const Duration(seconds: 3),
    this.maxReconnectAttempts = 5,
    this.autoReconnect = true,
  });

  final Duration connectTimeout;
  final Duration reconnectDelay;
  final int maxReconnectAttempts;
  final bool autoReconnect;

  final StreamController<McuTransportStatus> _statusController =
      StreamController<McuTransportStatus>.broadcast();

  McuTransportStatus _status = McuTransportStatus.initial;
  Socket? _socket;
  StreamSubscription<Uint8List>? _socketSub;
  Timer? _reconnectTimer;
  McuEndpoint? _targetEndpoint;
  Future<void> _writeQueue = Future.value();

  bool _manualDisconnect = false;
  bool _disposed = false;
  int _reconnectAttempts = 0;
  int _connectionEpoch = 0;

  @override
  McuTransportStatus get status => _status;

  @override
  Stream<McuTransportStatus> get statusStream => _statusController.stream;

  void _emit(McuTransportStatus next) {
    _status = next;
    if (!_disposed && !_statusController.isClosed) {
      _statusController.add(next);
    }
  }

  @override
  Future<void> connect(McuEndpoint endpoint) async {
    if (_disposed) return;

    final epoch = ++_connectionEpoch;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    await _closeActiveSocket();
    if (_disposed || epoch != _connectionEpoch) return;

    _manualDisconnect = false;
    _reconnectAttempts = 0;
    _targetEndpoint = endpoint;

    _emit(
      _status.copyWith(
        state: McuConnectionState.connecting,
        endpoint: endpoint,
        sentCount: 0,
        clearMessage: true,
      ),
    );

    try {
      final socket = await Socket.connect(
        endpoint.host,
        endpoint.port,
        timeout: connectTimeout,
      );

      if (_disposed || _manualDisconnect || epoch != _connectionEpoch) {
        socket.destroy();
        return;
      }

      _configureAndAttachSocket(socket);
      _emit(
        _status.copyWith(
          state: McuConnectionState.connected,
          endpoint: endpoint,
          clearMessage: true,
        ),
      );
    } catch (error) {
      if (_disposed || _manualDisconnect || epoch != _connectionEpoch) return;
      _emit(
        _status.copyWith(
          state: McuConnectionState.error,
          endpoint: endpoint,
          message: 'Không thể kết nối tới ${endpoint.address}: $error',
        ),
      );
    }
  }

  void _configureAndAttachSocket(Socket socket) {
    try {
      socket.setOption(SocketOption.tcpNoDelay, true);
    } catch (_) {
      // Best-effort option; ignore if unsupported by platform.
    }

    _socket = socket;
    _socketSub = socket.listen(
      (_) {
        // MCU replies are currently ignored; keep draining socket buffer.
      },
      onError: (Object error) {
        _handleUnexpectedDrop('Lỗi kết nối TCP: $error', socket);
      },
      onDone: () {
        _handleUnexpectedDrop('MCU đã đóng kết nối', socket);
      },
      cancelOnError: true,
    );
  }

  @override
  Future<bool> send(NavigationData data) {
    final socket = _socket;
    if (socket == null || !_status.isConnected || _disposed) {
      return Future.value(false);
    }

    final line = data.toJsonLine();
    final bytes = utf8.encode(line);
    final completer = Completer<bool>();

    _writeQueue = _writeQueue.then((_) async {
      if (_disposed || !identical(_socket, socket) || !_status.isConnected) {
        completer.complete(false);
        return;
      }

      try {
        socket.add(bytes);
        await socket.flush();
        if (_disposed || !identical(_socket, socket) || !_status.isConnected) {
          completer.complete(false);
          return;
        }
        _emit(
          _status.copyWith(
            sentCount: _status.sentCount + 1,
            lastSentAt: DateTime.now(),
            lastSentPayload: line.trimRight(),
            clearMessage: true,
          ),
        );
        completer.complete(true);
      } catch (error) {
        _handleUnexpectedDrop('Gửi dữ liệu thất bại: $error', socket);
        completer.complete(false);
      }
    });

    return completer.future;
  }

  void _handleUnexpectedDrop(String reason, Socket droppedSocket) {
    if (_manualDisconnect || _disposed || !identical(_socket, droppedSocket)) {
      return;
    }

    _socket = null;
    final sub = _socketSub;
    _socketSub = null;
    if (sub != null) {
      unawaited(sub.cancel());
    }
    try {
      droppedSocket.destroy();
    } catch (_) {
      // Ignore socket teardown errors.
    }

    _scheduleNextReconnectOrFail(reason);
  }

  void _scheduleNextReconnectOrFail(String reason) {
    final endpoint = _targetEndpoint;
    if (autoReconnect &&
        endpoint != null &&
        _reconnectAttempts < maxReconnectAttempts) {
      _reconnectAttempts++;
      _emit(
        _status.copyWith(
          state: McuConnectionState.reconnecting,
          endpoint: endpoint,
          message:
              '$reason. Đang kết nối lại ($_reconnectAttempts/$maxReconnectAttempts)...',
        ),
      );
      _reconnectTimer?.cancel();
      final epoch = _connectionEpoch;
      _reconnectTimer = Timer(reconnectDelay, () => _attemptReconnect(epoch));
    } else {
      _emit(
        _status.copyWith(
          state: McuConnectionState.error,
          endpoint: endpoint,
          message: reason,
        ),
      );
    }
  }

  Future<void> _attemptReconnect(int epoch) async {
    final endpoint = _targetEndpoint;
    if (_manualDisconnect ||
        _disposed ||
        endpoint == null ||
        epoch != _connectionEpoch) {
      return;
    }

    try {
      final socket = await Socket.connect(
        endpoint.host,
        endpoint.port,
        timeout: connectTimeout,
      );
      if (_manualDisconnect || _disposed || epoch != _connectionEpoch) {
        socket.destroy();
        return;
      }

      _reconnectAttempts = 0;
      _configureAndAttachSocket(socket);
      _emit(
        _status.copyWith(
          state: McuConnectionState.connected,
          endpoint: endpoint,
          clearMessage: true,
        ),
      );
    } catch (error) {
      if (_manualDisconnect || _disposed || epoch != _connectionEpoch) return;
      _scheduleNextReconnectOrFail('Kết nối lại thất bại: $error');
    }
  }

  Future<void> _closeActiveSocket() async {
    final sub = _socketSub;
    _socketSub = null;
    final socket = _socket;
    _socket = null;

    if (sub != null) {
      try {
        await sub.cancel();
      } catch (_) {
        // Ignore cancellation errors.
      }
    }
    if (socket != null) {
      try {
        socket.destroy();
      } catch (_) {
        // Ignore socket destroy errors.
      }
    }
  }

  @override
  Future<void> disconnect() async {
    _manualDisconnect = true;
    _connectionEpoch++;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    await _closeActiveSocket();
    if (_disposed) return;

    _emit(
      _status.copyWith(
        state: McuConnectionState.disconnected,
        endpoint: _targetEndpoint,
        clearMessage: true,
      ),
    );
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _manualDisconnect = true;
    _connectionEpoch++;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    await _closeActiveSocket();
    await _statusController.close();
  }
}
