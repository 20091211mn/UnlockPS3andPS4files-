import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

class UnityTextureInfo {
  final String name;
  final int width;
  final int height;
  final int format;
  final int mipCount;
  final int dataOffset;
  final int dataSize;
  final bool isBigEndian;

  UnityTextureInfo({
    required this.name,
    required this.width,
    required this.height,
    required this.format,
    required this.mipCount,
    required this.dataOffset,
    required this.dataSize,
    required this.isBigEndian,
  });

  String get formatName {
    switch (format) {
      case 1:
        return 'Alpha8';
      case 2:
        return 'ARGB4444';
      case 3:
        return 'RGB24';
      case 4:
        return 'RGBA32';
      case 5:
        return 'ARGB32';
      case 7:
        return 'RGB565';
      case 9:
        return 'R16';
      case 10:
        return 'DXT1';
      case 12:
        return 'DXT5';
      case 13:
        return 'RGBA4444';
      case 14:
        return 'BGRA32';
      default:
        return 'FMT_$format';
    }
  }

  bool get isSupported =>
      format == 1 ||
      format == 2 ||
      format == 3 ||
      format == 4 ||
      format == 5 ||
      format == 7 ||
      format == 10 ||
      format == 12 ||
      format == 13 ||
      format == 14;
}

class UnityTextureDecoder {
  static List<int>? _crcTable;

  static int _align4(int n) => (n + 3) & ~3;

  static int _readU16(Uint8List b, int o, bool be) {
    return be ? ((b[o] << 8) | b[o + 1]) : (b[o] | (b[o + 1] << 8));
  }

  static int _readU32(Uint8List b, int o, bool be) {
    if (be) {
      return (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3];
    }
    return b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24);
  }

  static int _readI32(Uint8List b, int o, bool be) {
    final bd = ByteData.sublistView(b, o, o + 4);
    return bd.getInt32(0, be ? Endian.big : Endian.little);
  }

  static Future<UnityTextureInfo?> parseHeader(
    RandomAccessFile raf,
    int objOffset,
    int objSize,
    bool isBigEndian,
  ) async {
    if (objSize < 48) return null;
    final readLen = min(objSize, 1024);
    await raf.setPosition(objOffset);
    final b = await raf.read(readLen);
    if (b.length < 48) return null;

    int pos = 0;
    final nameLen = _readI32(b, pos, isBigEndian);
    pos += 4;
    if (nameLen < 0 || nameLen > 512 || pos + nameLen > b.length) return null;

    final nameBytes = b.sublist(pos, pos + nameLen);
    final name = String.fromCharCodes(nameBytes.where((c) => c >= 32 && c < 127));
    pos = _align4(pos + nameLen);

    // Try standard Unity 5.4 layout first (with m_ReadAllowed)
    for (final hasReadAllowed in const [true, false]) {
      int p = pos;
      final extraBool = hasReadAllowed ? 1 : 0;
      if (p + 20 + _align4(1 + extraBool) + 32 > b.length) continue;

      final width = _readI32(b, p, isBigEndian);
      p += 4;
      final height = _readI32(b, p, isBigEndian);
      p += 4;
      p += 4; // m_CompleteImageSize
      final format = _readI32(b, p, isBigEndian);
      p += 4;
      final mipCount = _readI32(b, p, isBigEndian);
      p += 4;
      p += 1 + extraBool; // m_IsReadable (+ m_ReadAllowed)
      p = _align4(p);
      p += 4; // m_ImageCount
      p += 4; // m_TextureDimension
      // GLTextureSettings (FilterMode, Aniso, MipBias, WrapMode)
      p += 16;
      p += 4; // m_LightmapFormat
      p += 4; // m_ColorSpace
      if (p + 4 > b.length) continue;
      final dataSize = _readI32(b, p, isBigEndian);
      p += 4;

      if (width > 0 &&
          width <= 8192 &&
          height > 0 &&
          height <= 8192 &&
          dataSize >= 0 &&
          p + dataSize <= objSize) {
        return UnityTextureInfo(
          name: name.isEmpty ? 'Texture2D' : name,
          width: width,
          height: height,
          format: format,
          mipCount: mipCount,
          dataOffset: objOffset + p,
          dataSize: dataSize,
          isBigEndian: isBigEndian,
        );
      }
    }
    return null;
  }

  static Future<Uint8List?> decodeToPng(
    RandomAccessFile raf,
    UnityTextureInfo info, {
    int maxSize = 0,
    bool flipY = true,
    bool swapDxtEndian = false,
  }) async {
    if (!info.isSupported || info.dataSize <= 0) return null;

    await raf.setPosition(info.dataOffset);
    final raw = await raf.read(info.dataSize);
    if (raw.isEmpty) return null;

    final w = info.width;
    final h = info.height;
    final rgba = _decodeToRgba(raw, w, h, info.format, swapDxtEndian);
    if (rgba == null) return null;

    int outW = w;
    int outH = h;
    Uint8List outRgba = rgba;

    if (maxSize > 0 && (w > maxSize || h > maxSize)) {
      if (w >= h) {
        outW = maxSize;
        outH = max(1, (h * maxSize / w).round());
      } else {
        outH = maxSize;
        outW = max(1, (w * maxSize / h).round());
      }
      outRgba = Uint8List(outW * outH * 4);
      for (int y = 0; y < outH; y++) {
        final sy = (y * h ~/ outH).clamp(0, h - 1);
        for (int x = 0; x < outW; x++) {
          final sx = (x * w ~/ outW).clamp(0, w - 1);
          final si = (sy * w + sx) * 4;
          final di = (y * outW + x) * 4;
          outRgba[di] = rgba[si];
          outRgba[di + 1] = rgba[si + 1];
          outRgba[di + 2] = rgba[si + 2];
          outRgba[di + 3] = rgba[si + 3];
        }
      }
    }

    if (flipY) {
      final flipped = Uint8List(outW * outH * 4);
      final rowBytes = outW * 4;
      for (int y = 0; y < outH; y++) {
        final srcRow = (outH - 1 - y) * rowBytes;
        final dstRow = y * rowBytes;
        flipped.setRange(dstRow, dstRow + rowBytes, outRgba, srcRow);
      }
      outRgba = flipped;
    }

    return _encodePng(outRgba, outW, outH);
  }

  static Uint8List? _decodeToRgba(
    Uint8List raw,
    int w,
    int h,
    int format,
    bool swapDxtEndian,
  ) {
    final out = Uint8List(w * h * 4);
    final pixels = w * h;

    switch (format) {
      case 1: // Alpha8
        if (raw.length < pixels) return null;
        for (int i = 0; i < pixels; i++) {
          final o = i * 4;
          out[o] = 255;
          out[o + 1] = 255;
          out[o + 2] = 255;
          out[o + 3] = raw[i];
        }
        return out;

      case 3: // RGB24
        if (raw.length < pixels * 3) return null;
        for (int i = 0; i < pixels; i++) {
          final s = i * 3;
          final o = i * 4;
          out[o] = raw[s];
          out[o + 1] = raw[s + 1];
          out[o + 2] = raw[s + 2];
          out[o + 3] = 255;
        }
        return out;

      case 4: // RGBA32
        if (raw.length < pixels * 4) return null;
        out.setRange(0, pixels * 4, raw, 0);
        return out;

      case 5: // ARGB32
        if (raw.length < pixels * 4) return null;
        for (int i = 0; i < pixels; i++) {
          final o = i * 4;
          out[o] = raw[o + 1];
          out[o + 1] = raw[o + 2];
          out[o + 2] = raw[o + 3];
          out[o + 3] = raw[o];
        }
        return out;

      case 14: // BGRA32
        if (raw.length < pixels * 4) return null;
        for (int i = 0; i < pixels; i++) {
          final o = i * 4;
          out[o] = raw[o + 2];
          out[o + 1] = raw[o + 1];
          out[o + 2] = raw[o];
          out[o + 3] = raw[o + 3];
        }
        return out;

      case 7: // RGB565
        if (raw.length < pixels * 2) return null;
        for (int i = 0; i < pixels; i++) {
          final v = _readU16(raw, i * 2, swapDxtEndian);
          final o = i * 4;
          out[o] = ((v >> 11) & 0x1F) * 255 ~/ 31;
          out[o + 1] = ((v >> 5) & 0x3F) * 255 ~/ 63;
          out[o + 2] = (v & 0x1F) * 255 ~/ 31;
          out[o + 3] = 255;
        }
        return out;

      case 2: // ARGB4444
        if (raw.length < pixels * 2) return null;
        for (int i = 0; i < pixels; i++) {
          final v = _readU16(raw, i * 2, swapDxtEndian);
          final o = i * 4;
          out[o] = ((v >> 8) & 0xF) * 17;
          out[o + 1] = ((v >> 4) & 0xF) * 17;
          out[o + 2] = (v & 0xF) * 17;
          out[o + 3] = ((v >> 12) & 0xF) * 17;
        }
        return out;

      case 13: // RGBA4444
        if (raw.length < pixels * 2) return null;
        for (int i = 0; i < pixels; i++) {
          final v = _readU16(raw, i * 2, swapDxtEndian);
          final o = i * 4;
          out[o] = ((v >> 12) & 0xF) * 17;
          out[o + 1] = ((v >> 8) & 0xF) * 17;
          out[o + 2] = ((v >> 4) & 0xF) * 17;
          out[o + 3] = (v & 0xF) * 17;
        }
        return out;

      case 10: // DXT1
        _decodeDxt1(raw, w, h, out, swapDxtEndian);
        return out;

      case 12: // DXT5
        _decodeDxt5(raw, w, h, out, swapDxtEndian);
        return out;

      default:
        return null;
    }
  }

  static void _unpack565(int c, List<int> rgb) {
    rgb[0] = ((c >> 11) & 0x1F) * 255 ~/ 31;
    rgb[1] = ((c >> 5) & 0x3F) * 255 ~/ 63;
    rgb[2] = (c & 0x1F) * 255 ~/ 31;
  }

  static void _decodeDxt1(
    Uint8List raw,
    int w,
    int h,
    Uint8List out,
    bool be,
  ) {
    final bw = (w + 3) >> 2;
    final bh = (h + 3) >> 2;
    final c0rgb = [0, 0, 0];
    final c1rgb = [0, 0, 0];
    final pal = List<int>.filled(16, 0);
    int off = 0;

    for (int by = 0; by < bh; by++) {
      for (int bx = 0; bx < bw; bx++) {
        if (off + 8 > raw.length) return;
        final c0 = _readU16(raw, off, be);
        final c1 = _readU16(raw, off + 2, be);
        final bits = _readU32(raw, off + 4, false);
        off += 8;

        _unpack565(c0, c0rgb);
        _unpack565(c1, c1rgb);
        pal[0] = c0rgb[0]; pal[1] = c0rgb[1]; pal[2] = c0rgb[2]; pal[3] = 255;
        pal[4] = c1rgb[0]; pal[5] = c1rgb[1]; pal[6] = c1rgb[2]; pal[7] = 255;

        if (c0 > c1) {
          pal[8] = (2 * c0rgb[0] + c1rgb[0]) ~/ 3;
          pal[9] = (2 * c0rgb[1] + c1rgb[1]) ~/ 3;
          pal[10] = (2 * c0rgb[2] + c1rgb[2]) ~/ 3;
          pal[11] = 255;
          pal[12] = (c0rgb[0] + 2 * c1rgb[0]) ~/ 3;
          pal[13] = (c0rgb[1] + 2 * c1rgb[1]) ~/ 3;
          pal[14] = (c0rgb[2] + 2 * c1rgb[2]) ~/ 3;
          pal[15] = 255;
        } else {
          pal[8] = (c0rgb[0] + c1rgb[0]) >> 1;
          pal[9] = (c0rgb[1] + c1rgb[1]) >> 1;
          pal[10] = (c0rgb[2] + c1rgb[2]) >> 1;
          pal[11] = 255;
          pal[12] = 0; pal[13] = 0; pal[14] = 0; pal[15] = 0;
        }

        for (int py = 0; py < 4; py++) {
          final y = by * 4 + py;
          if (y >= h) continue;
          for (int px = 0; px < 4; px++) {
            final x = bx * 4 + px;
            if (x >= w) continue;
            final idx = ((bits >> (2 * (py * 4 + px))) & 3) * 4;
            final di = (y * w + x) * 4;
            out[di] = pal[idx];
            out[di + 1] = pal[idx + 1];
            out[di + 2] = pal[idx + 2];
            out[di + 3] = pal[idx + 3];
          }
        }
      }
    }
  }

  static void _decodeDxt5(
    Uint8List raw,
    int w,
    int h,
    Uint8List out,
    bool be,
  ) {
    final bw = (w + 3) >> 2;
    final bh = (h + 3) >> 2;
    final c0rgb = [0, 0, 0];
    final c1rgb = [0, 0, 0];
    final pal = List<int>.filled(12, 0);
    final apal = List<int>.filled(8, 0);
    int off = 0;

    for (int by = 0; by < bh; by++) {
      for (int bx = 0; bx < bw; bx++) {
        if (off + 16 > raw.length) return;
        final a0 = raw[off];
        final a1 = raw[off + 1];
        apal[0] = a0;
        apal[1] = a1;
        if (a0 > a1) {
          for (int i = 1; i <= 6; i++) {
            apal[i + 1] = ((7 - i) * a0 + i * a1) ~/ 7;
          }
        } else {
          for (int i = 1; i <= 4; i++) {
            apal[i + 1] = ((5 - i) * a0 + i * a1) ~/ 5;
          }
          apal[6] = 0;
          apal[7] = 255;
        }
        int abitsLow = raw[off + 2] | (raw[off + 3] << 8) | (raw[off + 4] << 16);
        int abitsHigh = raw[off + 5] | (raw[off + 6] << 8) | (raw[off + 7] << 16);

        final c0 = _readU16(raw, off + 8, be);
        final c1 = _readU16(raw, off + 10, be);
        final bits = _readU32(raw, off + 12, false);
        off += 16;

        _unpack565(c0, c0rgb);
        _unpack565(c1, c1rgb);
        pal[0] = c0rgb[0]; pal[1] = c0rgb[1]; pal[2] = c0rgb[2];
        pal[3] = c1rgb[0]; pal[4] = c1rgb[1]; pal[5] = c1rgb[2];
        pal[6] = (2 * c0rgb[0] + c1rgb[0]) ~/ 3;
        pal[7] = (2 * c0rgb[1] + c1rgb[1]) ~/ 3;
        pal[8] = (2 * c0rgb[2] + c1rgb[2]) ~/ 3;
        pal[9] = (c0rgb[0] + 2 * c1rgb[0]) ~/ 3;
        pal[10] = (c0rgb[1] + 2 * c1rgb[1]) ~/ 3;
        pal[11] = (c0rgb[2] + 2 * c1rgb[2]) ~/ 3;

        for (int py = 0; py < 4; py++) {
          final y = by * 4 + py;
          if (y >= h) continue;
          for (int px = 0; px < 4; px++) {
            final x = bx * 4 + px;
            if (x >= w) continue;
            final pIdx = py * 4 + px;
            final aIdx = pIdx < 8
                ? ((abitsLow >> (pIdx * 3)) & 7)
                : ((abitsHigh >> ((pIdx - 8) * 3)) & 7);
            final cIdx = ((bits >> (2 * pIdx)) & 3) * 3;
            final di = (y * w + x) * 4;
            out[di] = pal[cIdx];
            out[di + 1] = pal[cIdx + 1];
            out[di + 2] = pal[cIdx + 2];
            out[di + 3] = apal[aIdx];
          }
        }
      }
    }
  }

  static List<int> _getCrcTable() {
    if (_crcTable != null) return _crcTable!;
    final t = List<int>.filled(256, 0);
    for (int n = 0; n < 256; n++) {
      int c = n;
      for (int k = 0; k < 8; k++) {
        c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1);
      }
      t[n] = c;
    }
    _crcTable = t;
    return t;
  }

  static int _crc32(List<int> data) {
    final t = _getCrcTable();
    int c = 0xFFFFFFFF;
    for (final byte in data) {
      c = t[(c ^ byte) & 0xFF] ^ (c >> 8);
    }
    return (c ^ 0xFFFFFFFF) & 0xFFFFFFFF;
  }

  static void _addChunk(BytesBuilder b, String type, List<int> data) {
    final len = ByteData(4)..setUint32(0, data.length, Endian.big);
    b.add(len.buffer.asUint8List());
    final typeBytes = type.codeUnits;
    final crcInput = Uint8List(typeBytes.length + data.length)
      ..setRange(0, typeBytes.length, typeBytes)
      ..setRange(typeBytes.length, typeBytes.length + data.length, data);
    b.add(crcInput);
    final crc = ByteData(4)..setUint32(0, _crc32(crcInput), Endian.big);
    b.add(crc.buffer.asUint8List());
  }

  static Uint8List _encodePng(Uint8List rgba, int w, int h) {
    final out = BytesBuilder(copy: false);
    out.add(const [137, 80, 78, 71, 13, 10, 26, 10]);

    final ihdr = ByteData(13)
      ..setUint32(0, w, Endian.big)
      ..setUint32(4, h, Endian.big)
      ..setUint8(8, 8) // bit depth
      ..setUint8(9, 6) // RGBA
      ..setUint8(10, 0)
      ..setUint8(11, 0)
      ..setUint8(12, 0);
    _addChunk(out, 'IHDR', ihdr.buffer.asUint8List());

    final rawLines = Uint8List(h * (1 + w * 4));
    final rowBytes = w * 4;
    for (int y = 0; y < h; y++) {
      final dst = y * (1 + rowBytes);
      rawLines[dst] = 0; // filter: None
      rawLines.setRange(dst + 1, dst + 1 + rowBytes, rgba, y * rowBytes);
    }
    _addChunk(out, 'IDAT', zlib.encode(rawLines));
    _addChunk(out, 'IEND', const []);

    return out.toBytes();
  }
}
