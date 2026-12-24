import 'dart:io';
import 'dart:typed_data';

class DotNetTypeInfo {
  final String namespace;
  final String name;
  final List<String> methods;

  DotNetTypeInfo({
    required this.namespace,
    required this.name,
    required this.methods,
  });

  String get fullName => namespace.isEmpty ? name : '$namespace.$name';
}

class DotNetAssemblyInfo {
  final String filePath;
  final int fileSize;
  final String runtimeVersion;
  final List<DotNetTypeInfo> types;

  DotNetAssemblyInfo({
    required this.filePath,
    required this.fileSize,
    required this.runtimeVersion,
    required this.types,
  });
}

class _PeSection {
  final int virtualAddress;
  final int virtualSize;
  final int rawAddress;
  final int rawSize;

  _PeSection(this.virtualAddress, this.virtualSize, this.rawAddress, this.rawSize);
}

class DotNetDllInspector {
  static int _rvaToOffset(int rva, List<_PeSection> sections) {
    for (final s in sections) {
      final size = s.virtualSize > s.rawSize ? s.virtualSize : s.rawSize;
      if (rva >= s.virtualAddress && rva < s.virtualAddress + size) {
        return s.rawAddress + (rva - s.virtualAddress);
      }
    }
    return -1;
  }

  static String _readCString(Uint8List bytes, int offset) {
    if (offset < 0 || offset >= bytes.length) return '';
    int end = offset;
    while (end < bytes.length && bytes[end] != 0) {
      end++;
    }
    return String.fromCharCodes(bytes.sublist(offset, end));
  }

  static int _readIdx(ByteData bd, int offset, int size) {
    if (size == 2) return bd.getUint16(offset, Endian.little);
    return bd.getUint32(offset, Endian.little);
  }

  static Future<DotNetAssemblyInfo> parse(String path) async {
    final bytes = await File(path).readAsBytes();
    final bd = ByteData.sublistView(bytes);
    if (bytes.length < 256 || bytes[0] != 0x4D || bytes[1] != 0x5A) {
      throw const FormatException('Not a valid PE/DLL file (missing MZ header).');
    }

    final peOffset = bd.getUint32(0x3C, Endian.little);
    if (peOffset + 24 > bytes.length ||
        bytes[peOffset] != 0x50 ||
        bytes[peOffset + 1] != 0x45) {
      throw const FormatException('Invalid PE header.');
    }

    final numSections = bd.getUint16(peOffset + 6, Endian.little);
    final optSize = bd.getUint16(peOffset + 20, Endian.little);
    final optStart = peOffset + 24;
    final magic = bd.getUint16(optStart, Endian.little);
    final isPe32Plus = magic == 0x20B;

    // CLI header is DataDirectory[14]
    final dataDirStart = optStart + (isPe32Plus ? 112 : 96);
    final cliRva = bd.getUint32(dataDirStart + 14 * 8, Endian.little);
    if (cliRva == 0) {
      throw const FormatException('This DLL is not a .NET managed assembly.');
    }

    final sections = <_PeSection>[];
    int secOff = optStart + optSize;
    for (int i = 0; i < numSections; i++) {
      if (secOff + 40 > bytes.length) break;
      final vSize = bd.getUint32(secOff + 8, Endian.little);
      final vAddr = bd.getUint32(secOff + 12, Endian.little);
      final rSize = bd.getUint32(secOff + 16, Endian.little);
      final rAddr = bd.getUint32(secOff + 20, Endian.little);
      sections.add(_PeSection(vAddr, vSize, rAddr, rSize));
      secOff += 40;
    }

    final cliOff = _rvaToOffset(cliRva, sections);
    if (cliOff < 0 || cliOff + 16 > bytes.length) {
      throw const FormatException('Unable to locate CLR header.');
    }
    final metaRva = bd.getUint32(cliOff + 8, Endian.little);
    final metaOff = _rvaToOffset(metaRva, sections);
    if (metaOff < 0 || metaOff + 16 > bytes.length) {
      throw const FormatException('Unable to locate .NET metadata.');
    }

    // Check 'BSJB' signature
    if (bd.getUint32(metaOff, Endian.little) != 0x424A5342) {
      throw const FormatException('Invalid .NET metadata signature.');
    }

    final verLen = bd.getUint32(metaOff + 12, Endian.little);
    final runtimeVersion = _readCString(bytes, metaOff + 16);
    int p = metaOff + 16 + verLen;
    p = (p + 3) & ~3;
    p += 2; // Flags
    final streamCount = bd.getUint16(p, Endian.little);
    p += 2;

    int tablesOff = -1;
    int stringsOff = -1;
    for (int i = 0; i < streamCount; i++) {
      final sOff = bd.getUint32(p, Endian.little);
      p += 4;
      p += 4; // sSize
      final name = _readCString(bytes, p);
      p += name.length + 1;
      p = (p + 3) & ~3;
      if (name == '#~' || name == '#-') tablesOff = metaOff + sOff;
      if (name == '#Strings') stringsOff = metaOff + sOff;
    }

    if (tablesOff < 0 || stringsOff < 0) {
      return DotNetAssemblyInfo(
        filePath: path,
        fileSize: bytes.length,
        runtimeVersion: runtimeVersion,
        types: const [],
      );
    }

    final heapSizes = bytes[tablesOff + 6];
    final strIdxSize = (heapSizes & 0x01) != 0 ? 4 : 2;
    final guidIdxSize = (heapSizes & 0x02) != 0 ? 4 : 2;
    final blobIdxSize = (heapSizes & 0x04) != 0 ? 4 : 2;

    final validMask = bd.getUint64(tablesOff + 8, Endian.little);
    int tp = tablesOff + 24;
    final rowCounts = List<int>.filled(64, 0);
    for (int t = 0; t < 64; t++) {
      if ((validMask & (1 << t)) != 0) {
        rowCounts[t] = bd.getUint32(tp, Endian.little);
        tp += 4;
      }
    }

    int codedSize(int tagBits, List<int> tableIds) {
      int maxRows = 0;
      for (final id in tableIds) {
        if (rowCounts[id] > maxRows) maxRows = rowCounts[id];
      }
      return maxRows < (1 << (16 - tagBits)) ? 2 : 4;
    }

    int tblSize(int id) => rowCounts[id] > 0xFFFF ? 4 : 2;

    // Row sizes for tables before TypeDef (2) and MethodDef (6)
    final moduleRow = 2 + strIdxSize + guidIdxSize * 3;
    final typeRefRow = codedSize(2, const [0, 26, 35, 1]) + strIdxSize * 2;
    final typeDefRow = 4 +
        strIdxSize * 2 +
        codedSize(2, const [2, 1, 27]) +
        tblSize(4) +
        tblSize(6);
    final fieldRow = 2 + strIdxSize + blobIdxSize;
    final methodRow = 4 + 2 + 2 + strIdxSize + blobIdxSize + tblSize(8);

    final typeDefStart = tp + rowCounts[0] * moduleRow + rowCounts[1] * typeRefRow;
    final fieldStart = typeDefStart + rowCounts[2] * typeDefRow;
    final methodStart = fieldStart + rowCounts[4] * fieldRow;

    final allMethods = <String>[];
    for (int i = 0; i < rowCounts[6]; i++) {
      final mo = methodStart + i * methodRow;
      if (mo + methodRow > bytes.length) break;
      final nameIdx = _readIdx(bd, mo + 8, strIdxSize);
      allMethods.add(_readCString(bytes, stringsOff + nameIdx));
    }

    final typeNames = <String>[];
    final typeNs = <String>[];
    final typeMethodStarts = <int>[];
    for (int i = 0; i < rowCounts[2]; i++) {
      final to = typeDefStart + i * typeDefRow;
      if (to + typeDefRow > bytes.length) break;
      final nIdx = _readIdx(bd, to + 4, strIdxSize);
      final nsIdx = _readIdx(bd, to + 4 + strIdxSize, strIdxSize);
      final mListOff = to +
          4 +
          strIdxSize * 2 +
          codedSize(2, const [2, 1, 27]) +
          tblSize(4);
      final mIdx = _readIdx(bd, mListOff, tblSize(6)) - 1;
      typeNames.add(_readCString(bytes, stringsOff + nIdx));
      typeNs.add(_readCString(bytes, stringsOff + nsIdx));
      typeMethodStarts.add(mIdx.clamp(0, allMethods.length));
    }

    final types = <DotNetTypeInfo>[];
    for (int i = 0; i < typeNames.length; i++) {
      final start = typeMethodStarts[i];
      final end = (i + 1 < typeMethodStarts.length)
          ? typeMethodStarts[i + 1]
          : allMethods.length;
      final methods = start < end
          ? allMethods.sublist(start, end.clamp(start, allMethods.length))
          : const <String>[];
      types.add(
        DotNetTypeInfo(
          namespace: typeNs[i],
          name: typeNames[i],
          methods: methods,
        ),
      );
    }

    return DotNetAssemblyInfo(
      filePath: path,
      fileSize: bytes.length,
      runtimeVersion: runtimeVersion,
      types: types,
    );
  }
}
