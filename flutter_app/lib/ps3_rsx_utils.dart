import 'dart:typed_data';

import 'package:flutter/material.dart';

class CheckerboardPainter extends CustomPainter {
  final double cellSize;
  final Color lightColor;
  final Color darkColor;

  const CheckerboardPainter({
    this.cellSize = 14,
    this.lightColor = const Color(0xFF2D3748),
    this.darkColor = const Color(0xFF1A202C),
  });

  @override
  void paint(Canvas canvas, Size size) {
    final pLight = Paint()..color = lightColor;
    final pDark = Paint()..color = darkColor;
    final cols = (size.width / cellSize).ceil();
    final rows = (size.height / cellSize).ceil();

    for (int y = 0; y < rows; y++) {
      for (int x = 0; x < cols; x++) {
        final paint = ((x + y) % 2 == 0) ? pLight : pDark;
        canvas.drawRect(
          Rect.fromLTWH(x * cellSize, y * cellSize, cellSize, cellSize),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant CheckerboardPainter old) {
    return old.cellSize != cellSize ||
        old.lightColor != lightColor ||
        old.darkColor != darkColor;
  }
}

class Ps3RsxUtils {
  /// Unswizzles a power-of-two Morton (Z-order) PS3 RSX linear buffer.
  static Uint8List unswizzleMorton2D(Uint8List src, int width, int height, int bpp) {
    final dst = Uint8List(width * height * bpp);
    int log2w = 0;
    int log2h = 0;
    while ((1 << log2w) < width) {
      log2w++;
    }
    while ((1 << log2h) < height) {
      log2h++;
    }
    final maxLog = log2w > log2h ? log2w : log2h;

    for (int y = 0; y < height; y++) {
      for (int x = 0; x < width; x++) {
        int offset = 0;
        int shift = 0;
        for (int b = 0; b < maxLog; b++) {
          if (b < log2w) {
            offset |= ((x >> b) & 1) << shift;
            shift++;
          }
          if (b < log2h) {
            offset |= ((y >> b) & 1) << shift;
            shift++;
          }
        }
        final si = offset * bpp;
        final di = (y * width + x) * bpp;
        if (si + bpp <= src.length && di + bpp <= dst.length) {
          for (int k = 0; k < bpp; k++) {
            dst[di + k] = src[si + k];
          }
        }
      }
    }
    return dst;
  }
}
