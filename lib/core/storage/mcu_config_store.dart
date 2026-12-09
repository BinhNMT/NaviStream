import 'dart:convert';
import 'dart:io';

import '../transport/mcu_transport.dart';

/// Persists the static MCU IP/Port configuration in `<storageDir>/mcu_config.json`.
class McuConfigStore {
  McuEndpoint _endpoint = McuEndpoint.defaultEndpoint;
  File? _configFile;

  McuEndpoint get endpoint => _endpoint;

  Future<McuEndpoint> init(String? storageDirPath) async {
    if (storageDirPath == null || storageDirPath.isEmpty) {
      return _endpoint;
    }

    final dir = Directory(storageDirPath);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }

    final file = File('${dir.path}${Platform.pathSeparator}mcu_config.json');
    _configFile = file;

    if (!await file.exists()) {
      return _endpoint;
    }

    try {
      final raw = await file.readAsString();
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        _endpoint = McuEndpoint.fromJson(decoded);
      }
    } catch (_) {
      _endpoint = McuEndpoint.defaultEndpoint;
    }
    return _endpoint;
  }

  Future<void> save(McuEndpoint endpoint) async {
    _endpoint = endpoint;
    final file = _configFile;
    if (file == null) return;

    final tempFile = File('${file.path}.tmp');
    await tempFile.writeAsString(jsonEncode(endpoint.toJson()), flush: true);
    if (await file.exists()) {
      await file.delete();
    }
    await tempFile.rename(file.path);
  }
}
