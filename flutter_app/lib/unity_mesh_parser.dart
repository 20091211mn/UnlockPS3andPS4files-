import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

class UnityMeshData {
  final String name;
  final List<double> vertices; // flat [x, y, z, ...]
  final List<int> indices; // flat triangles [i0, i1, i2, ...]
  final int rawVertexCount;
  final int rawIndexCount;

  UnityMeshData({
    required this.name,
    required this.vertices,
    required this.indices,
    required this.rawVertexCount,
    required this.rawIndexCount,
  });

  int get vertexCount => vertices.length ~/ 3;
  int get triangleCount => indices.length ~/ 3;

  String toObjString() {
    final sb = StringBuffer();
    sb.writeln('# Exported by PS3/PS4 Porting Lab');
    sb.writeln('o ${name.isEmpty ? "Mesh" : name.replaceAll(' ', '_')}');
    for (int i = 0; i + 2 < vertices.length; i += 3) {
      sb.writeln(
        'v ${vertices[i].toStringAsFixed(5)} '
        '${vertices[i + 1].toStringAsFixed(5)} '
        '${vertices[i + 2].toStringAsFixed(5)}',
      );
    }
    for (int i = 0; i + 2 < indices.length; i += 3) {
      sb.writeln('f ${indices[i] + 1} ${indices[i + 1] + 1} ${indices[i + 2] + 1}');
    }
    return sb.toString();
  }
}

class UnityMeshParser {
  static int _align4(int n) => (n + 3) & ~3;

  static int _readI32(ByteData bd, int o, Endian e) => bd.getInt32(o, e);
  static int _readU32(ByteData bd, int o, Endian e) => bd.getUint32(o, e);
  static int _readU16(ByteData bd, int o, Endian e) => bd.getUint16(o, e);
  static double _readF32(ByteData bd, int o, Endian e) => bd.getFloat32(o, e);

  static Future<UnityMeshData?> parseFromFile(
    RandomAccessFile raf,
    int objOffset,
    int objSize,
    bool isBigEndian,
  ) async {
    if (objSize < 64 || objSize > 64 * 1024 * 1024) return null;
    await raf.setPosition(objOffset);
    final bytes = await raf.read(objSize);
    if (bytes.length < 64) return null;
    return parseBytes(bytes, isBigEndian);
  }

  static UnityMeshData? parseBytes(Uint8List bytes, bool isBigEndian) {
    final bd = ByteData.sublistView(bytes);
    final e = isBigEndian ? Endian.big : Endian.little;
    final len = bytes.length;
    int pos = 0;

    if (pos + 4 > len) return null;
    final nameLen = _readI32(bd, pos, e);
    pos += 4;
    if (nameLen < 0 || nameLen > 512 || pos + nameLen > len) return null;
    final name = String.fromCharCodes(
      bytes.sublist(pos, pos + nameLen).where((c) => c >= 32 && c < 127),
    );
    pos = _align4(pos + nameLen);

    // Search for Unity 5.x VertexData signature:
    //   int32 m_CurrentChannels (bitmask, e.g. 1..255)
    //   int32 m_VertexCount     (3..300000)
    //   int32 m_ChannelsCount   (6, 8, 12, or 14)
    //   ChannelInfo[m_ChannelsCount] (each 4 bytes: stream, offset, format, dimension)
    //   int32 m_DataSize
    //   byte[m_DataSize]
    int bestVertexOffset = -1;
    int bestVertexCount = 0;
    int bestStride = 12;
    int bestPosOffset = 0;
    int bestScan = -1;

    for (int scan = pos; scan + 48 <= len; scan += 4) {
      final vCount = _readI32(bd, scan, e);
      if (vCount < 3 || vCount > 300000) continue;

      final chCount = _readI32(bd, scan + 4, e);
      if (chCount != 6 && chCount != 8 && chCount != 12 && chCount != 14) continue;

      final chTableEnd = scan + 8 + chCount * 4;
      if (chTableEnd + 4 > len) continue;

      // Channel 0 (Position) must be stream 0, float32 (format 0), dim 3
      final c0Stream = bytes[scan + 8];
      final c0Off = bytes[scan + 9];
      final c0Fmt = bytes[scan + 10];
      final c0Dim = bytes[scan + 11];
      if (c0Stream != 0 || c0Fmt != 0 || c0Dim != 3) continue;

      int stride = 0;
      bool validChannels = true;
      for (int c = 0; c < chCount; c++) {
        final co = scan + 8 + c * 4;
        final stream = bytes[co];
        final offset = bytes[co + 1];
        final fmt = bytes[co + 2];
        final dim = bytes[co + 3];
        if (dim == 0) continue;
        if (stream > 3 || fmt > 12 || dim > 4) {
          validChannels = false;
          break;
        }
        if (stream == 0) {
          final compSize = (fmt == 1) ? 2 : (fmt == 2 ? 1 : 4);
          stride = max(stride, offset + dim * compSize);
        }
      }
      if (!validChannels || stride < 12 || stride > 128) continue;

      final dataLen = _readI32(bd, chTableEnd, e);
      final dataStart = chTableEnd + 4;
      if (dataLen < vCount * stride || dataStart + dataLen > len) continue;

      bestVertexOffset = dataStart;
      bestVertexCount = vCount;
      bestStride = stride;
      bestPosOffset = c0Off;
      bestScan = scan;
      break;
    }

    if (bestVertexOffset < 0 || bestVertexCount < 3) return null;

    final verts = <double>[];
    for (int i = 0; i < bestVertexCount; i++) {
      final vo = bestVertexOffset + i * bestStride + bestPosOffset;
      if (vo + 12 > len) break;
      final x = _readF32(bd, vo, e);
      final y = _readF32(bd, vo + 4, e);
      final z = _readF32(bd, vo + 8, e);
      if (x.isFinite && y.isFinite && z.isFinite && x.abs() < 1e6 && y.abs() < 1e6 && z.abs() < 1e6) {
        verts.add(x);
        verts.add(y);
        verts.add(z);
      } else {
        verts.add(0);
        verts.add(0);
        verts.add(0);
      }
    }

    final actualVerts = verts.length ~/ 3;
    if (actualVerts < 3) return null;

    // Search backward before VertexData for m_IndexBuffer (uint16 indices)
    final indices = <int>[];
    int rawIndexCount = 0;
    final searchStart = max(pos, bestScan - 400000);
    for (int ib = bestScan - 8; ib >= searchStart; ib -= 4) {
      final ibBytes = _readU32(bd, ib, e);
      if (ibBytes < 6 || ibBytes > 1200000 || (ibBytes % 2) != 0) continue;
      final endIb = ib + 4 + ibBytes;
      if (endIb > bestScan) continue;

      final triCount = ibBytes ~/ 6;
      final checkCount = min(triCount * 3, 60);
      bool ok = true;
      int maxIdx = 0;
      for (int k = 0; k < checkCount; k++) {
        final idx = _readU16(bd, ib + 4 + k * 2, e);
        if (idx >= actualVerts) {
          ok = false;
          break;
        }
        if (idx > maxIdx) maxIdx = idx;
      }
      if (ok && maxIdx > 0) {
        rawIndexCount = ibBytes ~/ 2;
        for (int k = 0; k + 2 < rawIndexCount; k += 3) {
          final i0 = _readU16(bd, ib + 4 + k * 2, e);
          final i1 = _readU16(bd, ib + 4 + (k + 1) * 2, e);
          final i2 = _readU16(bd, ib + 4 + (k + 2) * 2, e);
          if (i0 < actualVerts && i1 < actualVerts && i2 < actualVerts) {
            indices.add(i0);
            indices.add(i1);
            indices.add(i2);
          }
        }
        break;
      }
    }

    if (indices.isEmpty) {
      final triCount = actualVerts ~/ 3;
      for (int i = 0; i < triCount * 3; i++) {
        indices.add(i);
      }
    }

    return UnityMeshData(
      name: name.isEmpty ? 'Mesh' : name,
      vertices: verts,
      indices: indices,
      rawVertexCount: bestVertexCount,
      rawIndexCount: rawIndexCount,
    );
  }
}
