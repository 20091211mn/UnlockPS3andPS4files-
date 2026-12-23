import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

class Ps3Pkg {
  static bool isPs3Pkg(Uint8List header) {
    return header.length >= 4 &&
        header[0] == 0x7F &&
        header[1] == 0x50 &&
        header[2] == 0x4B &&
        header[3] == 0x47;
  }

  static bool isDebugPkg(Uint8List header) {
    if (!isPs3Pkg(header) || header.length < 0x06) return false;
    final rev = ByteData.sublistView(header).getUint16(0x04, Endian.big);
    return (rev & 0x8000) == 0;
  }

  static String extractTitleId(Uint8List header) {
    if (header.length < 0x54) return 'PS3_PKG';
    final contentIdBytes = header.sublist(0x30, 0x54);
    final zeroIdx = contentIdBytes.indexOf(0);
    final contentId = ascii
        .decode(
          zeroIdx >= 0 ? contentIdBytes.sublist(0, zeroIdx) : contentIdBytes,
          allowInvalid: true,
        )
        .trim();
    final parts = contentId.split('-');
    if (parts.length >= 2) {
      final tid = parts[1].split('_').first.trim();
      if (tid.isNotEmpty) return tid;
    }
    return 'PS3_PKG';
  }

  static void parseHeader(Uint8List header, Map<String, String> out) {
    if (header.length < 0x60) {
      out['PKG Error'] = 'Header too short (need at least 96 bytes).';
      return;
    }

    final bd = ByteData.sublistView(header);
    final revision = bd.getUint16(0x04, Endian.big);
    final pkgType = bd.getUint16(0x06, Endian.big);
    final itemCount = bd.getUint32(0x14, Endian.big);
    final totalSize = bd.getUint64(0x18, Endian.big);
    final dataOffset = bd.getUint64(0x20, Endian.big);
    final dataSize = bd.getUint64(0x28, Endian.big);

    final contentIdBytes = header.sublist(0x30, 0x54);
    final zeroIdx = contentIdBytes.indexOf(0);
    final contentId = ascii
        .decode(
          zeroIdx >= 0 ? contentIdBytes.sublist(0, zeroIdx) : contentIdBytes,
          allowInvalid: true,
        )
        .trim();

    final titleId = extractTitleId(header);
    final isRetail = (revision & 0x8000) != 0;
    final typeLabel = {
      0x0001: 'PS3',
      0x0002: 'PSP / PS Vita',
    }[pkgType] ?? 'Type 0x${pkgType.toRadixString(16).toUpperCase()}';

    out['PKG Status'] = isRetail
        ? 'Retail / Finalized (Encrypted)'
        : 'Debug / Non-Finalized (Extractable)';
    out['PKG Type'] = typeLabel;
    out['Content ID'] = contentId.isEmpty ? 'N/A' : contentId;
    out['Title ID'] = titleId;
    out['Item Count'] = itemCount.toString();
    out['Data Offset'] = '0x${dataOffset.toRadixString(16).toUpperCase()}';
    out['Data Size'] = _fmt(dataSize);
    out['Declared Size'] = _fmt(totalSize);
    out['Porting Note'] = isRetail
        ? 'Encrypted retail PS3 PKG. Header parsed safely; extraction requires the package key/RAP.'
        : 'Debug PS3 PKG detected. Tap "Extract PKG" to unpack all files & folders.';
  }

  static Uint8List _buildDebugKey(Uint8List header) {
    final key = Uint8List(0x40);
    for (int i = 0; i < 8; i++) {
      key[i] = header[0x60 + i];
      key[i + 8] = header[0x60 + i];
      key[i + 16] = header[0x68 + i];
      key[i + 24] = header[0x68 + i];
    }
    return key;
  }

  static Uint8List _decryptDebugRange(
    Uint8List enc,
    Uint8List baseKey,
    int relOffset,
  ) {
    final out = Uint8List(enc.length);
    final key = Uint8List.fromList(baseKey);
    final keyView = ByteData.sublistView(key);

    int blockIdx = relOffset ~/ 16;
    int blockOff = relOffset % 16;
    int pos = 0;

    while (pos < enc.length) {
      keyView.setUint64(0x38, blockIdx, Endian.big);
      final digest = sha1.convert(key).bytes;
      while (blockOff < 16 && pos < enc.length) {
        out[pos] = enc[pos] ^ digest[blockOff];
        pos++;
        blockOff++;
      }
      blockOff = 0;
      blockIdx++;
    }
    return out;
  }

  static String _sanitizeRelPath(String raw) {
    final cleaned = raw.replaceAll('\\', '/').replaceAll('\x00', '').trim();
    final parts = cleaned
        .split('/')
        .where((s) => s.isNotEmpty && s != '.' && s != '..')
        .toList();
    return parts.join('/');
  }

  static Future<int> extractDebugPkg({
    required String pkgPath,
    required Directory outputDir,
    required void Function(int done, int total, String label) onProgress,
  }) async {
    final raf = await File(pkgPath).open(mode: FileMode.read);
    try {
      final header = await raf.read(0x80);
      if (!isPs3Pkg(header)) {
        throw Exception('Not a valid PS3 PKG file.');
      }
      if (!isDebugPkg(header)) {
        throw Exception(
          'This is a Retail (encrypted) PS3 PKG. Direct extraction only works on Debug/Non-Finalized PKGs without secret keys.',
        );
      }

      final bd = ByteData.sublistView(header);
      final itemCount = bd.getUint32(0x14, Endian.big);
      final dataOffset = bd.getUint64(0x20, Endian.big);
      final baseKey = _buildDebugKey(header);

      final tableLen = itemCount * 32;
      await raf.setPosition(dataOffset);
      final encTable = await raf.read(tableLen);
      final decTable = _decryptDebugRange(encTable, baseKey, 0);
      final tbd = ByteData.sublistView(decTable);

      if (!await outputDir.exists()) {
        await outputDir.create(recursive: true);
      }

      int extractedCount = 0;
      for (int i = 0; i < itemCount; i++) {
        final off = i * 32;
        final nameOff = tbd.getUint32(off + 0x00, Endian.big);
        final nameSize = tbd.getUint32(off + 0x04, Endian.big);
        final itemOff = tbd.getUint64(off + 0x08, Endian.big);
        final itemSize = tbd.getUint64(off + 0x10, Endian.big);
        final flags = tbd.getUint32(off + 0x18, Endian.big);

        await raf.setPosition(dataOffset + nameOff);
        final encName = await raf.read(nameSize);
        final decName = _decryptDebugRange(encName, baseKey, nameOff);
        final relPath = _sanitizeRelPath(utf8.decode(decName, allowMalformed: true));
        if (relPath.isEmpty) continue;

        final isDir = (flags & 0xFF) == 0x04;
        onProgress(i + 1, itemCount, relPath);

        if (isDir) {
          await Directory('${outputDir.path}/$relPath').create(recursive: true);
          extractedCount++;
          continue;
        }

        final target = File('${outputDir.path}/$relPath');
        await target.parent.create(recursive: true);
        final sink = target.openWrite();

        const int chunkSize = 1024 * 256;
        int remaining = itemSize;
        int curRel = itemOff;
        while (remaining > 0) {
          final toRead = remaining > chunkSize ? chunkSize : remaining;
          await raf.setPosition(dataOffset + curRel);
          final encChunk = await raf.read(toRead);
          if (encChunk.isEmpty) break;
          final decChunk = _decryptDebugRange(encChunk, baseKey, curRel);
          sink.add(decChunk);
          curRel += encChunk.length;
          remaining -= encChunk.length;
        }
        await sink.flush();
        await sink.close();
        extractedCount++;
      }

      return extractedCount;
    } finally {
      await raf.close();
    }
  }

  static String _fmt(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }
}
