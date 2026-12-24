import 'dart:io';
import 'dart:typed_data';

import 'unity_texture_decoder.dart';

class UnityTextureReplacer {
  /// Writes a safe modified COPY of the .assets file with replaced raw texture bytes.
  /// Never modifies the original file on disk.
  static Future<String> replaceRawPayload({
    required String sourceAssetsPath,
    required String outputAssetsPath,
    required UnityTextureInfo info,
    required Uint8List newRawBytes,
  }) async {
    if (newRawBytes.length > info.dataSize) {
      throw Exception(
        'حجم البيانات الجديدة (${newRawBytes.length} بايت) أكبر من المساحة الأصلية (${info.dataSize} بايت).',
      );
    }
    final src = File(sourceAssetsPath);
    final dst = await src.copy(outputAssetsPath);
    final raf = await dst.open(mode: FileMode.append);
    try {
      await raf.setPosition(info.dataOffset);
      await raf.writeFrom(newRawBytes);
      if (newRawBytes.length < info.dataSize) {
        final pad = Uint8List(info.dataSize - newRawBytes.length);
        await raf.writeFrom(pad);
      }
      await raf.flush();
    } finally {
      await raf.close();
    }
    return dst.path;
  }
}
