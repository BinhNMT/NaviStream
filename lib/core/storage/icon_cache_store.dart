import 'dart:io';
import 'dart:typed_data';

/// Caches Google Maps turn-arrow PNG bitmaps by their 16-char SHA-256 hash
/// both in memory and on disk (`<storageDir>/icon_cache/<hash>.png`).
class IconCacheStore {
  final Map<String, Uint8List> _memoryCache = {};
  Directory? _cacheDir;

  Future<void> init(String? storageDirPath) async {
    if (storageDirPath == null || storageDirPath.isEmpty) return;
    final dir = Directory('$storageDirPath${Platform.pathSeparator}icon_cache');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    _cacheDir = dir;
  }

  Future<void> saveIfPresent(String? hash, Uint8List? pngBytes) async {
    if (hash == null || hash.isEmpty || pngBytes == null || pngBytes.isEmpty) {
      return;
    }
    _memoryCache[hash] = pngBytes;

    final dir = _cacheDir;
    if (dir == null) return;
    final file = File('${dir.path}${Platform.pathSeparator}$hash.png');
    if (!await file.exists()) {
      await file.writeAsBytes(pngBytes, flush: false);
    }
  }

  /// Synchronously returns cached PNG bytes from memory or disk if available.
  Uint8List? getCachedSync(String? hash) {
    if (hash == null || hash.isEmpty) return null;
    final inMemory = _memoryCache[hash];
    if (inMemory != null) return inMemory;

    final dir = _cacheDir;
    if (dir == null) return null;
    final file = File('${dir.path}${Platform.pathSeparator}$hash.png');
    if (!file.existsSync()) return null;

    try {
      final bytes = file.readAsBytesSync();
      if (bytes.isNotEmpty) {
        _memoryCache[hash] = bytes;
        return bytes;
      }
    } catch (_) {
      // Ignore transient read errors.
    }
    return null;
  }
}
