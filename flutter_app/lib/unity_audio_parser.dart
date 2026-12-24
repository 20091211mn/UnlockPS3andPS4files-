import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

class UnityAudioClipInfo {
  final String name;
  final int channels;
  final int frequency;
  final int bitsPerSample;
  final double lengthSeconds;
  final String detectedExt;
  final String formatLabel;
  final Uint8List audioBytes;

  UnityAudioClipInfo({
    required this.name,
    required this.channels,
    required this.frequency,
    required this.bitsPerSample,
    required this.lengthSeconds,
    required this.detectedExt,
    required this.formatLabel,
    required this.audioBytes,
  });
}

class UnityAudioParser {
  static int _align4(int n) => (n + 3) & ~3;

  static String _detectExt(Uint8List data) {
    if (data.length >= 4) {
      final sig = String.fromCharCodes(data.sublist(0, 4));
      if (sig == 'FSB5' || sig == 'FSB4' || sig == 'FSB3') return '.fsb';
      if (sig == 'OggS') return '.ogg';
      if (sig == 'RIFF') return '.wav';
      if (sig == 'VAGp') return '.vag';
      if (sig.startsWith('ID3')) return '.mp3';
    }
    if (data.length >= 2 && data[0] == 0xFF && (data[1] & 0xE0) == 0xE0) {
      return '.mp3';
    }
    return '.mp3';
  }

  static String _formatLabel(String ext) {
    switch (ext) {
      case '.fsb':
        return 'FMOD Sound Bank (FSB)';
      case '.ogg':
        return 'Ogg Vorbis';
      case '.wav':
        return 'WAVE Audio';
      case '.vag':
        return 'PS3 VAG Audio';
      case '.mp3':
        return 'MP3 Audio';
      default:
        return 'MP3 (External .resource)';
    }
  }

  static int _findAudioSignature(Uint8List bytes, int start) {
    const sigs = ['FSB5', 'FSB4', 'FSB3', 'OggS', 'RIFF', 'VAGp'];
    final limit = bytes.length - 4;
    for (int i = start; i <= limit; i++) {
      final c0 = bytes[i];
      if (c0 != 0x46 && c0 != 0x4F && c0 != 0x52 && c0 != 0x56) continue;
      final s = String.fromCharCodes(bytes.sublist(i, i + 4));
      if (sigs.contains(s)) return i;
    }
    return -1;
  }

  static Future<UnityAudioClipInfo?> parseFromFile(
    RandomAccessFile raf,
    int objOffset,
    int objSize,
    bool isBigEndian,
  ) async {
    if (objSize < 24 || objSize > 64 * 1024 * 1024) return null;
    await raf.setPosition(objOffset);
    final bytes = await raf.read(objSize);
    if (bytes.length < 24) return null;
    return parseBytes(bytes, isBigEndian);
  }

  static UnityAudioClipInfo? parseBytes(Uint8List bytes, bool isBigEndian) {
    final bd = ByteData.sublistView(bytes);
    final e = isBigEndian ? Endian.big : Endian.little;
    final len = bytes.length;
    int pos = 0;

    final nameLen = bd.getInt32(pos, e);
    pos += 4;
    if (nameLen < 0 || nameLen > 512 || pos + nameLen > len) return null;
    final name = String.fromCharCodes(
      bytes.sublist(pos, pos + nameLen).where((c) => c >= 32 && c < 127),
    );
    pos = _align4(pos + nameLen);

    int channels = 0;
    int frequency = 0;
    int bitsPerSample = 0;
    double lengthSec = 0;

    // Unity 5.x AudioClip header fields
    if (pos + 20 <= len) {
      pos += 4; // m_LoadType
      channels = bd.getInt32(pos, e);
      pos += 4;
      frequency = bd.getInt32(pos, e);
      pos += 4;
      bitsPerSample = bd.getInt32(pos, e);
      pos += 4;
      lengthSec = bd.getFloat32(pos, e);
      pos += 4;
      if (channels < 0 || channels > 16) channels = 0;
      if (frequency < 0 || frequency > 192000) frequency = 0;
      if (bitsPerSample < 0 || bitsPerSample > 64) bitsPerSample = 0;
      if (!lengthSec.isFinite || lengthSec < 0 || lengthSec > 36000) lengthSec = 0;
    }

    // Locate embedded audio bank/stream signature
    final sigPos = _findAudioSignature(bytes, min(pos, len));
    final audioBytes = sigPos >= 0 ? bytes.sublist(sigPos) : bytes.sublist(min(pos, len));
    final ext = _detectExt(audioBytes);

    return UnityAudioClipInfo(
      name: name.isEmpty ? 'AudioClip' : name,
      channels: channels,
      frequency: frequency,
      bitsPerSample: bitsPerSample,
      lengthSeconds: lengthSec,
      detectedExt: ext,
      formatLabel: _formatLabel(ext),
      audioBytes: audioBytes,
    );
  }
}
