import 'dart:convert';
import 'dart:typed_data';

/// Converts 32x32 alpha-channel bytes into a 128-byte 1-bit monochrome bitmap
/// (Horizontal row-major, MSB-first — compatible with Adafruit_GFX / TFT_eSPI / LVGL)
/// and encodes/decodes it as Base64 for compact MCU JSON transmission.
class MonoBitmapEncoder {
  const MonoBitmapEncoder._();

  static const int width = 32;
  static const int height = 32;
  static const int pixelCount = width * height;
  static const int packedByteLength = (width * height) ~/ 8;
  static const int defaultAlphaThreshold = 128;

  /// Packs a 1024-byte 32x32 alpha buffer into 128 monochrome bytes.
  ///
  /// Pixels with `alpha > alphaThreshold` become bit `1`; others become bit `0`.
  static Uint8List packAlpha32(
    Uint8List alpha32, {
    int alphaThreshold = defaultAlphaThreshold,
  }) {
    if (alpha32.length != pixelCount) {
      throw ArgumentError.value(
        alpha32.length,
        'alpha32.length',
        'Expected $pixelCount bytes for ${width}x$height alpha buffer',
      );
    }

    final mono = Uint8List(packedByteLength);
    for (var y = 0; y < height; y++) {
      final rowByteOffset = y * 4;
      final rowPixelOffset = y * width;
      for (var x = 0; x < width; x++) {
        if (alpha32[rowPixelOffset + x] > alphaThreshold) {
          mono[rowByteOffset + (x >> 3)] |= (0x80 >> (x & 7));
        }
      }
    }
    return mono;
  }

  /// Packs a 32x32 alpha buffer into 128 monochrome bytes and encodes as Base64.
  static String encodeAlpha32ToBase64(
    Uint8List alpha32, {
    int alphaThreshold = defaultAlphaThreshold,
  }) {
    final packed = packAlpha32(alpha32, alphaThreshold: alphaThreshold);
    return base64Encode(packed);
  }

  /// Decodes a Base64 string back into 128 packed 1-bit monochrome bytes,
  /// returning `null` if empty, invalid Base64, or unexpected byte length.
  static Uint8List? decodeBase64ToMonoBytes(String icoBase64) {
    if (icoBase64.isEmpty) return null;
    try {
      final decoded = base64Decode(icoBase64);
      if (decoded.length != packedByteLength) return null;
      return decoded;
    } catch (_) {
      return null;
    }
  }
}
