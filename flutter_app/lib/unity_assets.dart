import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

class UnityObjectEntry {
  final int pathId;
  final int offset;
  final int byteSize;
  final int classId;
  String name;

  UnityObjectEntry({
    required this.pathId,
    required this.offset,
    required this.byteSize,
    required this.classId,
    this.name = '',
  });

  String get typeName => UnityAssetsParser.classNames[classId] ?? 'Class_$classId';

  String get displayName => name.isNotEmpty ? name : '${typeName}_$pathId';

  String get arabicType => UnityAssetsParser.arabicLabels[classId] ?? typeName;

  String get suggestedExt {
    switch (classId) {
      case 49:
        return '.txt';
      case 48:
        return '.shader';
      case 43:
        return '.obj';
      case 28:
      case 213:
        return '.png';
      case 83:
        return '.mp3';
      case 128:
        return '.ttf';
      case 115:
        return '.cs';
      case 21:
        return '.mat.json';
      default:
        return '.bin';
    }
  }
}

class UnityAssetsInfo {
  final String filePath;
  final int formatVersion;
  final bool isBigEndian;
  final String unityVersion;
  final int targetPlatform;
  final int dataOffset;
  final List<UnityObjectEntry> objects;

  UnityAssetsInfo({
    required this.filePath,
    required this.formatVersion,
    required this.isBigEndian,
    required this.unityVersion,
    required this.targetPlatform,
    required this.dataOffset,
    required this.objects,
  });

  Map<String, int> get countsByType {
    final map = <String, int>{};
    for (final o in objects) {
      map[o.typeName] = (map[o.typeName] ?? 0) + 1;
    }
    return map;
  }
}

class UnityAssetsParser {
  static const Map<int, String> classNames = {
    1: 'GameObject',
    4: 'Transform',
    20: 'Camera',
    21: 'Material',
    23: 'MeshRenderer',
    28: 'Texture2D',
    33: 'MeshFilter',
    43: 'Mesh',
    48: 'Shader',
    49: 'TextAsset',
    64: 'MeshCollider',
    65: 'BoxCollider',
    74: 'AnimationClip',
    82: 'AudioSource',
    83: 'AudioClip',
    90: 'Avatar',
    91: 'AnimatorController',
    95: 'Animator',
    104: 'RenderSettings',
    108: 'Light',
    111: 'Animation',
    114: 'MonoBehaviour',
    115: 'MonoScript',
    120: 'LineRenderer',
    128: 'Font',
    129: 'PlayerSettings',
    137: 'SkinnedMeshRenderer',
    141: 'BuildSettings',
    142: 'AssetBundle',
    147: 'ResourceManager',
    150: 'PreloadData',
    157: 'LightmapSettings',
    198: 'ParticleSystem',
    199: 'ParticleSystemRenderer',
    212: 'SpriteRenderer',
    213: 'Sprite',
    222: 'CanvasRenderer',
    223: 'Canvas',
    224: 'RectTransform',
  };

  static const Map<int, String> arabicLabels = {
    1: 'كائن (GameObject)',
    21: 'خامة (Material)',
    28: 'صورة (Texture2D)',
    43: 'مجسم 3D (Mesh)',
    48: 'شيدر (Shader)',
    49: 'ملف نصي (TextAsset)',
    74: 'حركة (Animation)',
    83: 'صوت (AudioClip)',
    114: 'سكربت (MonoBehaviour)',
    115: 'كود (MonoScript)',
    128: 'خط (Font)',
    213: 'صورة واجهة (Sprite)',
  };

  static const Set<int> _namedClasses = {
    21, 28, 43, 48, 49, 74, 83, 90, 91, 115, 128, 142, 213,
  };

  static bool isAssetsFileName(String name) {
    final low = name.toLowerCase();
    return low.endsWith('.assets') ||
        low.startsWith('level') ||
        low.startsWith('sharedassets') ||
        low == 'globalgamemanagers';
  }

  static bool _isPrintableAscii(Uint8List bytes) {
    if (bytes.isEmpty) return false;
    for (final b in bytes) {
      if (b < 32 || b > 126) return false;
    }
    return true;
  }

  static Future<UnityAssetsInfo> parse(String path) async {
    final raf = await File(path).open(mode: FileMode.read);
    try {
      final headerBytes = await raf.read(20);
      if (headerBytes.length < 20) {
        throw Exception('File is too small to be a Unity .assets file.');
      }
      final hbd = ByteData.sublistView(headerBytes);
      final metaSize = hbd.getUint32(0, Endian.big);
      final version = hbd.getUint32(8, Endian.big);
      final dataOffset = hbd.getUint32(12, Endian.big);
      final isBigEndian = headerBytes[16] == 1;
      final endian = isBigEndian ? Endian.big : Endian.little;

      if (metaSize == 0 || metaSize > 64 * 1024 * 1024) {
        throw Exception('Invalid Unity metadata size ($metaSize).');
      }

      await raf.setPosition(20);
      final meta = await raf.read(metaSize);
      final mbd = ByteData.sublistView(meta);
      int pos = 0;

      String readCString() {
        final start = pos;
        while (pos < meta.length && meta[pos] != 0) {
          pos++;
        }
        final str = String.fromCharCodes(meta.sublist(start, pos));
        if (pos < meta.length) pos++;
        return str;
      }

      void align4() {
        final rem = pos % 4;
        if (rem != 0) pos += (4 - rem);
      }

      final unityVersion = version >= 7 ? readCString() : 'Unknown';
      final targetPlatform = (version >= 8 && pos + 4 <= meta.length)
          ? mbd.getUint32(pos, endian)
          : 0;
      if (version >= 8) pos += 4;

      bool enableTypeTree = false;
      if (version >= 13 && pos < meta.length) {
        enableTypeTree = meta[pos++] != 0;
      }

      final typeCount = (pos + 4 <= meta.length) ? mbd.getInt32(pos, endian) : 0;
      pos += 4;

      final typeClassIds = <int>[];
      for (int i = 0; i < typeCount && pos + 4 <= meta.length; i++) {
        final cid = mbd.getInt32(pos, endian);
        pos += 4;
        typeClassIds.add(cid);

        if (version >= 16 && pos < meta.length) pos += 1;
        if (version >= 17 && pos + 2 <= meta.length) pos += 2;
        if (version >= 13) {
          if ((version < 16 && cid < 0) || (version >= 16 && cid == 114)) {
            pos += 16;
          }
          pos += 16;
        }
        if (enableTypeTree) {
          if (version >= 12 || version == 10) {
            final numNodes = mbd.getInt32(pos, endian);
            final strLen = mbd.getInt32(pos + 4, endian);
            pos += 8 + numNodes * (version >= 19 ? 32 : 24) + strLen;
          }
        }
      }

      final objectCount = (pos + 4 <= meta.length) ? mbd.getInt32(pos, endian) : 0;
      pos += 4;
      final objects = <UnityObjectEntry>[];

      for (int i = 0; i < objectCount && pos + 16 <= meta.length; i++) {
        align4();
        int pathId;
        if (version >= 14) {
          if (pos + 8 > meta.length) break;
          pathId = mbd.getInt64(pos, endian);
          pos += 8;
        } else {
          pathId = mbd.getInt32(pos, endian);
          pos += 4;
        }

        if (pos + 12 > meta.length) break;
        final byteStart = mbd.getUint32(pos, endian);
        pos += 4;
        final byteSize = mbd.getUint32(pos, endian);
        pos += 4;
        final typeId = mbd.getInt32(pos, endian);
        pos += 4;

        int classId = typeId;
        if (version >= 16 && typeId >= 0 && typeId < typeClassIds.length) {
          classId = typeClassIds[typeId];
        } else if (version < 16 && pos + 2 <= meta.length) {
          classId = mbd.getUint16(pos, endian);
          pos += 2;
          if (version >= 11 && version < 17 && pos + 2 <= meta.length) {
            pos += 2;
          }
          if (version >= 15 && version < 17 && pos + 1 <= meta.length) {
            pos += 1;
          }
        }

        objects.add(UnityObjectEntry(
          pathId: pathId,
          offset: dataOffset + byteStart,
          byteSize: byteSize,
          classId: classId,
        ));
      }

      // Read real m_Name for named Unity assets (fast prefix read)
      for (final o in objects) {
        if (!_namedClasses.contains(o.classId) || o.byteSize < 5) continue;
        try {
          await raf.setPosition(o.offset);
          final lenBytes = await raf.read(4);
          if (lenBytes.length < 4) continue;
          final nLen = ByteData.sublistView(lenBytes).getUint32(0, endian);
          if (nLen >= 1 && nLen <= 128 && nLen + 4 <= o.byteSize) {
            final nameBytes = await raf.read(nLen);
            if (_isPrintableAscii(nameBytes)) {
              o.name = utf8.decode(nameBytes, allowMalformed: true).trim();
            }
          }
        } catch (_) {}
      }

      return UnityAssetsInfo(
        filePath: path,
        formatVersion: version,
        isBigEndian: isBigEndian,
        unityVersion: unityVersion,
        targetPlatform: targetPlatform,
        dataOffset: dataOffset,
        objects: objects,
      );
    } finally {
      await raf.close();
    }
  }

  static Future<Uint8List> readObjectBytes(String path, UnityObjectEntry obj, {int maxBytes = 0}) async {
    final raf = await File(path).open(mode: FileMode.read);
    try {
      await raf.setPosition(obj.offset);
      final toRead = (maxBytes > 0 && obj.byteSize > maxBytes) ? maxBytes : obj.byteSize;
      return await raf.read(toRead);
    } finally {
      await raf.close();
    }
  }
}
