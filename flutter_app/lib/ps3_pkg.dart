import 'dart:convert';
import 'dart:typed_data';

class Ps3Pkg {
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

    String titleId = 'Unknown';
    final parts = contentId.split('-');
    if (parts.length >= 2) {
      titleId = parts[1].split('_').first;
    }

    final isRetail = (revision & 0x8000) != 0;
    final typeLabel = {
      0x0001: 'PS3',
      0x0002: 'PSP / PS Vita',
    }[pkgType] ?? 'Type 0x${pkgType.toRadixString(16).toUpperCase()}';

    out['PKG Status'] = isRetail
        ? 'Retail / Finalized (Encrypted)'
        : 'Debug / Non-Finalized';
    out['PKG Type'] = typeLabel;
    out['Content ID'] = contentId.isEmpty ? 'N/A' : contentId;
    out['Title ID'] = titleId;
    out['Item Count'] = itemCount.toString();
    out['Data Offset'] = '0x${dataOffset.toRadixString(16).toUpperCase()}';
    out['Data Size'] = _fmt(dataSize);
    out['Declared Size'] = _fmt(totalSize);
    out['Porting Note'] = isRetail
        ? 'Encrypted retail PS3 package. Header parsed safely; extraction requires the package key/RAP.'
        : 'Debug PS3 package detected. Ready for asset extraction pipeline.';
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
