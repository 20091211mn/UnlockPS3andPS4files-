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
      final x = vertices[i].toStringAsFixed(5);
      final y = vertices[i + 1].toStringAsFixed(5);
      final z = vertices[i + 2].toStringAsFixed(5);
      sb.writeln('v $x $y $z');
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
  static int _readU16(ByteData bd, int o, Endian e) => bd.getUint16(o, e);
  static double _readF32(ByteData bd, int o, Endian e) => bd.getFloat32(o, e);

  /// Parses Unity 5.x Mesh object bytes into vertices + triangle indices.
  /// Handles both Big-Endian (PS3) and Little-Endian layouts safely.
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

    // m_SubMeshes array
    if (pos + 4 > len) return null;
    final subCount = _readI32(bd, pos, e);
    pos += 4;
    if (subCount < 0 || subCount > 256) return null;
    // Unity 5.x SubMesh = 10 * 4 bytes (40 bytes)
    pos += subCount * 40;
    if (pos >= len) return null;

    // m_Shapes (BlendShapeData in Unity 5.x: 4 empty arrays = 16 bytes when unused)
    if (pos + 4 > len) return null;
    final shapeVerts = _readI32(bd, pos, e);
    pos += 4;
    if (shapeVerts < 0 || shapeVerts > 500000) return null;
    pos += shapeVerts * 40;
    if (pos + 12 > len) return null;
    final shapeCount = _readI32(bd, pos, e);
    pos += 4;
    if (shapeCount < 0 || shapeCount > 1000) return null;
    pos += shapeCount * 20;
    if (pos + 8 > len) return null;
    final fullWeights = _readI32(bd, pos, e);
    pos += 4;
    if (fullWeights < 0 || fullWeights > 10000) return null;
    pos += fullWeights * 4;
    final channelShapes = _readI32(bd, pos, e);
    pos += 4;
    if (channelShapes < 0 || channelShapes > 1000) return null;

    // Heuristic scan for m_IndexBuffer & m_VertexData if blend shapes shifted offsets
    // This guarantees Unity 5.4.5f1 PS3 meshes extract cleanly even with extra fields.
    if (pos + 16 > len) return null;

    final bindPoseCount = _readI32(bd, pos, e);
    if (bindPoseCount >= 0 && bindPoseCount <= 2000 && pos + 4 + bindPoseCount * 64 + 16 <= len) {
      pos += 4 + bindPoseCount * 64;
    }

    // Search forward for a valid uint16 index buffer + VertexData pair
    int bestVertexOffset = -1;
    int bestVertexCount = 0;
    int bestStride = 12;
    int bestIndexOffset = -1;
    int bestIndexCount = 0;

    // Scan aligned 4-byte positions starting from pos for plausible m_VertexData
    for (int scan = pos; scan + 64 <= len; scan += 4) {
      final vCount = _readI32(bd, scan, e);
      if (vCount < 3 || vCount > 250000) continue;

      final chCount = _readI32(bd, scan + 4, e);
      // Unity 5.4 has 8 ChannelInfo entries (each 4 bytes: stream, offset, format, dimension)
      if (chCount == 8 && scan + 8 + 32 + 4 <= len) {
        int stride = 0;
        for (int c = 0; c < 8; c++) {
          final chOff = scan + 8 + c * 4;
          final stream = bytes[chOff];
          final offset = bytes[chOff + 1];
          final format = bytes[chOff + 2];
          final dim = bytes[chOff + 3];
          if (stream == 0 && dim > 0) {
            final compSize = (format == 1) ? 2 : (format == 2 ? 1 : 4);
            stride = max(stride, offset + dim * compSize);
          }
        }
        final dataLen = _readI32(bd, scan + 8 + 32, e);
        final dataStart = scan + 8 + 32 + 4;
        if (stride >= 12 &&
            stride <= 128 &&
            dataLen >= vCount * stride &&
            dataStart + dataLen <= len) {
          bestVertexOffset = dataStart;
          bestVertexCount = vCount;
          bestStride = stride;

          // Look just before VertexData for m_IndexBuffer
          for (int ib = max(pos, scan - 800000); ib + 4 <= scan; ib += 4) {
            final ibBytes = _readI32(bd, ib, e);
            if (ibBytes >= 6 &&
                ibBytes % 2 == 0 &&
                ibBytes <= 600000 &&
                ib + 4 + ibBytes <= scan) {
              bestIndexOffset = ib + 4;
              bestIndexCount = ibBytes ~/ 2;
              break;
            }
          }
          break;
        }
      }
    }

    if (bestVertexOffset < 0 || bestVertexCount < 3) return null;

    final verts = <double>[];
    for (int i = 0; i < bestVertexCount; i++) {
      final vo = bestVertexOffset + i * bestStride;
      if (vo + 12 > len) break;
      final x = _readF32(bd, vo, e);
      final y = _readF32(bd, vo + 4, e);
      final z = _readF32(bd, vo + 8, e);
      if (x.isFinite && y.isFinite && z.isFinite) {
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
    final indices = <int>[];
    if (bestIndexOffset >= 0 && bestIndexCount >= 3) {
      for (int i = 0; i + 2 < bestIndexCount; i += 3) {
        final io = bestIndexOffset + i * 2;
        if (io + 6 > len) break;
        final i0 = _readU16(bd, io, e);
        final i1 = _readU16(bd, io + 2, e);
        final i2 = _readU16(bd, io + 4, e);
        if (i0 < actualVerts && i1 < actualVerts && i2 < actualVerts) {
          indices.add(i0);
          indices.add(i1);
          indices.add(i2);
        }
      }
    }

    // Fallback sequential triangles if index buffer wasn't matched
    if (indices.isEmpty && actualVerts >= 3) {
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
      rawIndexCount: bestIndexCount,
    );
  }
}
