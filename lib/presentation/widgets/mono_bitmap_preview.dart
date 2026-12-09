import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/parser/mono_bitmap_encoder.dart';

/// Renders a 32x32 1-bit monochrome bitmap from a Base64-encoded `"ico"` payload
/// (Horizontal row-major, MSB-first) for side-by-side comparison with the source PNG.
class MonoBitmapPreview extends StatelessWidget {
  const MonoBitmapPreview({
    super.key,
    required this.icoBase64,
    this.size = 48,
    this.padding = 6,
  });

  final String icoBase64;
  final double size;
  final double padding;

  @override
  Widget build(BuildContext context) {
    final monoBytes = MonoBitmapEncoder.decodeBase64ToMonoBytes(icoBase64);
    return Container(
      width: size,
      height: size,
      padding: EdgeInsets.all(padding),
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white24),
      ),
      child: monoBytes != null
          ? CustomPaint(
              painter: _MonoBitmapPainter(monoBytes),
            )
          : const Icon(
              Icons.grid_off_outlined,
              color: Colors.white54,
              size: 18,
            ),
    );
  }
}

class _MonoBitmapPainter extends CustomPainter {
  const _MonoBitmapPainter(this.monoBytes);

  final Uint8List monoBytes;

  @override
  void paint(Canvas canvas, Size size) {
    final pixelW = size.width / MonoBitmapEncoder.width;
    final pixelH = size.height / MonoBitmapEncoder.height;
    final paint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill
      ..isAntiAlias = false;

    for (var y = 0; y < MonoBitmapEncoder.height; y++) {
      final rowByteOffset = y * 4;
      for (var x = 0; x < MonoBitmapEncoder.width; x++) {
        final byteVal = monoBytes[rowByteOffset + (x >> 3)];
        final bitSet = (byteVal & (0x80 >> (x & 7))) != 0;
        if (bitSet) {
          canvas.drawRect(
            Rect.fromLTWH(x * pixelW, y * pixelH, pixelW, pixelH),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _MonoBitmapPainter oldDelegate) {
    if (oldDelegate.monoBytes.length != monoBytes.length) return true;
    for (var i = 0; i < monoBytes.length; i++) {
      if (oldDelegate.monoBytes[i] != monoBytes[i]) return true;
    }
    return false;
  }
}
