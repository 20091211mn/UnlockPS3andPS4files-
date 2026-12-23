import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

class PsarcArchive {
  static bool isPsarc(Uint8List header) {
    return header.length >= 4 &&
        header[0] == 0x50 &&
        header[1] == 0x53 &&
        header[2] == 0x41 &&
        header[3] == 0x52;
  }

  static int _readU40BE(Uint8List b, int off) {
    return (b[off] << 32) |
        (b[off + 1] << 24) |
        (b[off + 2] << 16) |
        (b[off + 3] << 8) |
        b[off + 4];
  }

  static int _readUIntBE(Uint8List b, int off, int width) {
    int v = 0;
    for (int i = 0; i < width; i++) {
      v = (v << 8) | b[off + i];
    }
    return v;
  }

  static String _sanitizePath(String raw) {
    final parts = raw
        .replaceAll('\\', '/')
        .replaceAll('\x00', '')
        .trim()
        .split('/')
        .where((s) => s.isNotEmpty && s != '.' && s != '..')
        .toList();
    return parts.join('/');
  }

  static Future<int> extract({
    required String psarcPath,
    required Directory outputDir,
    required void Function(int done, int total, String label) onProgress,
  }) async {
    final raf = await File(psarcPath).open(mode: FileMode.read);
    try {
      final header = await raf.read(32);
      if (!isPsarc(header)) {
        throw Exception('Not a valid PSARC archive.');
      }

      final bd = ByteData.sublistView(header);
      final compression = ascii.decode(header.sublist(8, 12), allowInvalid: true);
      final tocLength = bd.getUint32(12, Endian.big);
      final tocEntrySize = bd.getUint32(16, Endian.big);
      final tocEntryCount = bd.getUint32(20, Endian.big);
      final blockSize = bd.getUint32(24, Endian.big);

      final tocData = await raf.read(tocLength - 32);
      final entries = <Map<String, int>>[];

      for (int i = 0; i < tocEntryCount; i++) {
        final off = i * tocEntrySize;
        entries.add({
          'zIndex': ByteData.sublistView(tocData).getUint32(off + 16, Endian.big),
          'length': _readU40BE(tocData, off + 20),
          'offset': _readU40BE(tocData, off + 25),
        });
      }

      final zTableOff = tocEntryCount * tocEntrySize;
      final zBytesPer = blockSize <= 65536 ? 2 : (blockSize <= 16777216 ? 3 : 4);
      final zCount = (tocData.length - zTableOff) ~/ zBytesPer;
      final zSizes = List<int>.generate(
        zCount,
        (i) => _readUIntBE(tocData, zTableOff + i * zBytesPer, zBytesPer),
      );

      Future<Uint8List> readEntryBytes(Map<String, int> e) async {
        final totalLen = e['length']!;
        int curOff = e['offset']!;
        int zIdx = e['zIndex']!;
        final out = BytesBuilder(copy: false);

        while (out.length < totalLen && zIdx < zSizes.length) {
          final remaining = totalLen - out.length;
          final expected = remaining < blockSize ? remaining : blockSize;
          int zSize = zSizes[zIdx++];
          if (zSize == 0) zSize = blockSize;

          await raf.setPosition(curOff);
          final chunk = await raf.read(zSize);
          curOff += zSize;

          if (compression == 'zlib' && zSize < expected && chunk.length >= 2) {
            try {
              final dec = zlib.decode(chunk);
              out.add(dec);
            } catch (_) {
              out.add(chunk);
            }
          } else {
            out.add(chunk);
          }
        }
        final all = out.takeBytes();
        return all.length > totalLen ? all.sublist(0, totalLen) : all;
      }

      final names = <String>[];
      if (entries.isNotEmpty) {
        final manifestBytes = await readEntryBytes(entries.first);
        final text = utf8.decode(manifestBytes, allowMalformed: true);
        for (final line in text.split(RegExp(r'[\r\n]+'))) {
          final clean = _sanitizePath(line);
          if (clean.isNotEmpty) names.add(clean);
        }
      }

      if (!await outputDir.exists()) {
        await outputDir.create(recursive: true);
      }

      int extracted = 0;
      for (int i = 1; i < entries.length; i++) {
        final rel = (i - 1 < names.length) ? names[i - 1] : 'entry_$i.bin';
        onProgress(i, entries.length - 1, rel);
        final data = await readEntryBytes(entries[i]);
        final target = File('${outputDir.path}/$rel');
        await target.parent.create(recursive: true);
        await target.writeAsBytes(data);
        extracted++;
      }

      return extracted;
    } finally {
      await raf.close();
    }
  }
}
