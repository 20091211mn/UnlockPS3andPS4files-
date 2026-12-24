import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:audioplayers/audioplayers.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class AssetLabPage extends StatefulWidget {
  const AssetLabPage({super.key});

  @override
  State<AssetLabPage> createState() => _AssetLabPageState();
}

class _AssetLabPageState extends State<AssetLabPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  final AudioPlayer _player = AudioPlayer();

  final List<String> _images = [];
  final List<String> _meshes = [];
  final List<String> _audio = [];
  final List<String> _scripts = [];

  String _folderLabel = '';
  bool _scanning = false;
  String? _status;

  String? _currentAudioPath;
  bool _isPlaying = false;
  Duration _pos = Duration.zero;
  Duration _dur = Duration.zero;

  static const _imgExts = {'.png', '.jpg', '.jpeg', '.webp', '.bmp'};
  static const _meshExts = {'.obj'};
  static const _audioExts = {'.mp3', '.wav', '.ogg', '.m4a', '.aac'};
  static const _codeExts = {'.cs', '.shader', '.txt', '.json', '.xml', '.md'};

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 4, vsync: this);
    _player.onPlayerStateChanged.listen((s) {
      if (!mounted) return;
      setState(() => _isPlaying = s == PlayerState.playing);
    });
    _player.onPositionChanged.listen((d) {
      if (!mounted) return;
      setState(() => _pos = d);
    });
    _player.onDurationChanged.listen((d) {
      if (!mounted) return;
      setState(() => _dur = d);
    });
    _player.onPlayerComplete.listen((_) {
      if (!mounted) return;
      setState(() {
        _isPlaying = false;
        _pos = Duration.zero;
      });
    });
  }

  @override
  void dispose() {
    _player.dispose();
    _tabs.dispose();
    super.dispose();
  }

  String _ext(String path) {
    final i = path.lastIndexOf('.');
    return i < 0 ? '' : path.substring(i).toLowerCase();
  }

  String _name(String path) => path.split(Platform.pathSeparator).last;

  static const List<int> _brMpeg1L3 = [
    0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 0
  ];
  static const List<int> _srMpeg1 = [44100, 48000, 32000, 0];

  Uint8List _cleanFsb5Mp3(Uint8List data) {
    final counts = <int, int>{};
    final n = data.length;
    for (int i = 0; i + 4 <= n; i++) {
      if (data[i] == 0xFF && (data[i + 1] & 0xFE) == 0xFA) {
        final brIdx = (data[i + 2] >> 4) & 0xF;
        final srIdx = (data[i + 2] >> 2) & 3;
        if (brIdx >= 1 && brIdx <= 14 && srIdx < 3) {
          final key = (data[i + 1] << 4) | srIdx;
          counts[key] = (counts[key] ?? 0) + 1;
        }
      }
    }
    if (counts.isEmpty) return Uint8List(0);

    int bestKey = 0;
    int bestCount = -1;
    counts.forEach((k, v) {
      if (v > bestCount) {
        bestCount = v;
        bestKey = k;
      }
    });
    final b1Target = (bestKey >> 4) & 0xFF;
    final srTarget = bestKey & 0xF;
    final sr = _srMpeg1[srTarget];

    final out = BytesBuilder(copy: false);
    int i = 0;
    while (i + 4 <= n) {
      if (data[i] == 0xFF && data[i + 1] == b1Target) {
        final brIdx = (data[i + 2] >> 4) & 0xF;
        final srIdx = (data[i + 2] >> 2) & 3;
        final pad = (data[i + 2] >> 1) & 1;
        if (srIdx == srTarget && brIdx >= 1 && brIdx <= 14) {
          final br = _brMpeg1L3[brIdx] * 1000;
          final fsz = (144 * br) ~/ sr + pad;
          if (i + fsz <= n) {
            out.add(Uint8List.sublistView(data, i, i + fsz));
            i += fsz;
            continue;
          }
        }
      }
      i++;
    }
    return out.toBytes();
  }

  Future<List<String>> _extractFsb5Mp3(String resourcePath) async {
    final out = <String>[];
    final bytes = await File(resourcePath).readAsBytes();
    final bd = ByteData.sublistView(bytes);
    final base = _name(resourcePath).replaceAll(RegExp(r'\.[^.]+$'), '');
    final tempDir = Directory(
      '${Directory.systemTemp.path}/fsb5_$base',
    );
    await tempDir.create(recursive: true);

    int off = 0;
    int idx = 0;
    while (off + 60 <= bytes.length) {
      final isFsb5 = bytes[off] == 0x46 &&
          bytes[off + 1] == 0x53 &&
          bytes[off + 2] == 0x42 &&
          bytes[off + 3] == 0x35;
      if (!isFsb5) break;

      final shSz = bd.getUint32(off + 12, Endian.little);
      final ntSz = bd.getUint32(off + 16, Endian.little);
      final dSz = bd.getUint32(off + 20, Endian.little);
      final mode = bd.getUint32(off + 24, Endian.little);
      final payloadStart = off + 60 + shSz + ntSz;
      final payloadEnd = payloadStart + dSz;

      if (mode == 11 && payloadEnd <= bytes.length && dSz > 4) {
        final mp3Path =
            '${tempDir.path}/${base}_${idx.toString().padLeft(3, '0')}.mp3';
        final cleaned = _cleanFsb5Mp3(
          Uint8List.sublistView(bytes, payloadStart, payloadEnd),
        );
        if (cleaned.isNotEmpty) {
          await File(mp3Path).writeAsBytes(cleaned, flush: true);
          out.add(mp3Path);
        }
        idx++;
      }

      int next = -1;
      for (int i = payloadEnd; i + 4 <= bytes.length; i++) {
        if (bytes[i] == 0x46 &&
            bytes[i + 1] == 0x53 &&
            bytes[i + 2] == 0x42 &&
            bytes[i + 3] == 0x35) {
          next = i;
          break;
        }
      }
      if (next == -1) break;
      off = next;
    }
    return out;
  }

  Future<void> _playAudio(String path) async {
    try {
      if (_currentAudioPath == path && _isPlaying) {
        await _player.pause();
        return;
      }
      if (_currentAudioPath == path && !_isPlaying && _pos > Duration.zero) {
        await _player.resume();
        return;
      }
      setState(() {
        _currentAudioPath = path;
        _pos = Duration.zero;
        _dur = Duration.zero;
        _status = null;
      });
      final f = File(path);
      final bytes = await f.readAsBytes();
      final isTinyStub = bytes.length < 512 &&
          !(bytes.length >= 2 && bytes[0] == 0xFF && (bytes[1] & 0xE0) == 0xE0) &&
          !(bytes.length >= 3 && bytes[0] == 0x49 && bytes[1] == 0x44 && bytes[2] == 0x33);
      if (isTinyStub) {
        setState(() {
          _status = 'هذا الملف مجرد رابط (${bytes.length} بايت) وليس صوتاً حقيقياً! افتح مجلد Audio_MP3_FIXED أو ملف .resource بدلاً منه.';
        });
        return;
      }
      final ext = _ext(path).isEmpty ? '.mp3' : _ext(path);
      final cleanTmp = '${Directory.systemTemp.path}/asset_lab_play$ext';
      await File(cleanTmp).writeAsBytes(bytes, flush: true);
      await _player.stop();
      await _player.play(DeviceFileSource(cleanTmp));
    } catch (e) {
      setState(() => _status = 'Audio play error: $e');
    }
  }

  Future<void> _stopAudio() async {
    await _player.stop();
    if (!mounted) return;
    setState(() {
      _isPlaying = false;
      _pos = Duration.zero;
    });
  }

  String _fmtDur(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Future<void> _pickFolder() async {
    try {
      final dirPath = await FilePicker.platform.getDirectoryPath();
      if (dirPath == null || dirPath.isEmpty) return;
      setState(() {
        _scanning = true;
        _status = null;
        _images.clear();
        _meshes.clear();
        _audio.clear();
        _scripts.clear();
        _folderLabel = _name(dirPath);
      });

      final imgs = <String>[];
      final meshes = <String>[];
      final audios = <String>[];
      final scripts = <String>[];
      int fsbExtracted = 0;

      try {
        await for (final ent
            in Directory(dirPath).list(recursive: true, followLinks: false)) {
          if (ent is! File) continue;
          final e = _ext(ent.path);
          if (_imgExts.contains(e)) {
            imgs.add(ent.path);
          } else if (_meshExts.contains(e)) {
            meshes.add(ent.path);
          } else if (_audioExts.contains(e)) {
            audios.add(ent.path);
          } else if (e == '.resource') {
            final extracted = await _extractFsb5Mp3(ent.path);
            audios.addAll(extracted);
            fsbExtracted += extracted.length;
          } else if (_codeExts.contains(e)) {
            scripts.add(ent.path);
          }
        }
      } catch (e) {
        _status = 'Scan warning: $e';
      }

      imgs.sort();
      meshes.sort();
      audios.sort();
      scripts.sort();

      setState(() {
        _images.addAll(imgs);
        _meshes.addAll(meshes);
        _audio.addAll(audios);
        _scripts.addAll(scripts);
        _scanning = false;
        if (fsbExtracted > 0) {
          _status = 'Extracted $fsbExtracted MP3 file(s) from .resource (FSB5).';
        }
      });
    } catch (e) {
      setState(() {
        _scanning = false;
        _status = 'Folder pick error: $e';
      });
    }
  }

  Future<void> _pickFiles() async {
    try {
      final res = await FilePicker.platform.pickFiles(
        allowMultiple: true,
        type: FileType.any,
      );
      if (res == null) return;

      setState(() => _scanning = true);
      int added = 0;
      for (final f in res.files) {
        final p = f.path;
        if (p == null || p.isEmpty) continue;
        final e = _ext(p);
        if (_imgExts.contains(e) && !_images.contains(p)) {
          _images.add(p);
          added++;
        } else if (_meshExts.contains(e) && !_meshes.contains(p)) {
          _meshes.add(p);
          added++;
        } else if (_audioExts.contains(e) && !_audio.contains(p)) {
          _audio.add(p);
          added++;
        } else if (e == '.resource') {
          final extracted = await _extractFsb5Mp3(p);
          for (final mp3 in extracted) {
            if (!_audio.contains(mp3)) {
              _audio.add(mp3);
              added++;
            }
          }
        } else if (_codeExts.contains(e) && !_scripts.contains(p)) {
          _scripts.add(p);
          added++;
        }
      }

      setState(() {
        _scanning = false;
        _status = added > 0
            ? 'Added $added item(s).'
            : 'No supported files (.png/.jpg/.obj/.mp3/.wav/.ogg/.resource/.cs/.shader).';
      });
    } catch (e) {
      setState(() {
        _scanning = false;
        _status = 'File pick error: $e';
      });
    }
  }

  Widget _emptyState(String label, IconData icon) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 52, color: Colors.white30),
            const SizedBox(height: 12),
            Text(
              label,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70, fontSize: 15),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: [
                ElevatedButton.icon(
                  onPressed: _pickFolder,
                  icon: const Icon(Icons.folder_open),
                  label: const Text('فتح مجلد اللعبة'),
                ),
                OutlinedButton.icon(
                  onPressed: _pickFiles,
                  icon: const Icon(Icons.upload_file),
                  label: const Text('اختيار ملفات'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildImagesTab() {
    if (_images.isEmpty) {
      return _emptyState(
        'اختر مجلد الصور (Textures) أو ملفات PNG/JPG من اللعبة لرؤيتها هنا.',
        Icons.image_outlined,
      );
    }
    return GridView.builder(
      padding: const EdgeInsets.all(8),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        crossAxisSpacing: 6,
        mainAxisSpacing: 6,
      ),
      itemCount: _images.length,
      itemBuilder: (ctx, i) {
        final path = _images[i];
        return InkWell(
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => _RealImageViewerPage(path: path)),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Stack(
              fit: StackFit.expand,
              children: [
                Image.file(
                  File(path),
                  fit: BoxFit.cover,
                  cacheWidth: 256,
                  errorBuilder: (_, __, ___) => const ColoredBox(
                    color: Color(0xFF1F2937),
                    child: Icon(Icons.broken_image, color: Colors.white38),
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Container(
                    color: const Color(0xB3000000),
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                    child: Text(
                      _name(path),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 10, color: Colors.white),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildAudioTab() {
    if (_audio.isEmpty) {
      return _emptyState(
        'اختر مجلد Audio_MP3 أو ملفات MP3 / WAV / OGG أو حتى ملفات .resource مباشرةً لتشغيلها هنا.',
        Icons.audiotrack,
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.all(8),
      itemCount: _audio.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (ctx, i) {
        final path = _audio[i];
        final active = _currentAudioPath == path;
        return ListTile(
          leading: CircleAvatar(
            backgroundColor:
                active ? const Color(0xFF2563EB) : const Color(0xFF1F2937),
            child: Icon(
              active && _isPlaying ? Icons.pause : Icons.play_arrow,
              color: Colors.white,
            ),
          ),
          title: Text(
            _name(path),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontWeight: active ? FontWeight.bold : FontWeight.normal,
              color: active ? const Color(0xFF93C5FD) : null,
            ),
          ),
          subtitle: Text(
            path,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11),
          ),
          onTap: () => _playAudio(path),
        );
      },
    );
  }

  Widget _buildMeshesTab() {
    if (_meshes.isEmpty) {
      return _emptyState(
        'اختر ملف مجسم حقيقي (.obj) أو مجلد Meshes لاستكشافه ثلاثي الأبعاد.',
        Icons.view_in_ar,
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.all(8),
      itemCount: _meshes.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (ctx, i) {
        final path = _meshes[i];
        return ListTile(
          leading: const Icon(Icons.view_in_ar, color: Color(0xFF4ADE80)),
          title: Text(_name(path), maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(
            path,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11),
          ),
          trailing: const Icon(Icons.chevron_left),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => _RealObjViewerPage(path: path)),
          ),
        );
      },
    );
  }

  Widget _buildScriptsTab() {
    if (_scripts.isEmpty) {
      return _emptyState(
        'اختر ملفات الأكواد (.cs / .shader / .txt) أو مجلد Scripts_CSharp لعرضها.',
        Icons.code,
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.all(8),
      itemCount: _scripts.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (ctx, i) {
        final path = _scripts[i];
        return ListTile(
          leading: const Icon(Icons.code, color: Color(0xFF60A5FA)),
          title: Text(_name(path), maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(
            path,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11),
          ),
          trailing: const Icon(Icons.chevron_left),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => _RealCodeViewerPage(path: path)),
          ),
        );
      },
    );
  }

  Widget _buildMiniPlayer() {
    if (_currentAudioPath == null) return const SizedBox.shrink();
    final maxMs = _dur.inMilliseconds > 0 ? _dur.inMilliseconds.toDouble() : 1.0;
    final valMs = _pos.inMilliseconds.clamp(0, maxMs.toInt()).toDouble();
    return Container(
      color: const Color(0xFF161B22),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Icon(Icons.music_note, color: Color(0xFF60A5FA), size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _name(_currentAudioPath!),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                ),
              ),
              Text(
                '${_fmtDur(_pos)} / ${_fmtDur(_dur)}',
                style: const TextStyle(color: Colors.white70, fontSize: 11),
              ),
              IconButton(
                icon: Icon(_isPlaying ? Icons.pause : Icons.play_arrow),
                color: Colors.white,
                onPressed: () => _playAudio(_currentAudioPath!),
              ),
              IconButton(
                icon: const Icon(Icons.stop),
                color: Colors.white70,
                onPressed: _stopAudio,
              ),
            ],
          ),
          Slider(
            value: valMs,
            min: 0,
            max: maxMs,
            onChanged: (v) async {
              await _player.seek(Duration(milliseconds: v.round()));
            },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_folderLabel.isEmpty ? 'مختبر ملفات اللعبة' : _folderLabel),
        actions: [
          IconButton(
            tooltip: 'Open Folder',
            icon: const Icon(Icons.folder_open),
            onPressed: _pickFolder,
          ),
          IconButton(
            tooltip: 'Pick Files',
            icon: const Icon(Icons.upload_file),
            onPressed: _pickFiles,
          ),
        ],
        bottom: TabBar(
          controller: _tabs,
          isScrollable: true,
          tabs: [
            Tab(icon: const Icon(Icons.image), text: 'صور (${_images.length})'),
            Tab(icon: const Icon(Icons.audiotrack), text: 'صوت (${_audio.length})'),
            Tab(icon: const Icon(Icons.view_in_ar), text: '3D (${_meshes.length})'),
            Tab(icon: const Icon(Icons.code), text: 'أكواد (${_scripts.length})'),
          ],
        ),
      ),
      body: Column(
        children: [
          if (_scanning) const LinearProgressIndicator(),
          if (_status != null)
            Container(
              width: double.infinity,
              color: const Color(0xFF1F2937),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Text(
                _status!,
                style: const TextStyle(fontSize: 12, color: Colors.white70),
              ),
            ),
          Expanded(
            child: TabBarView(
              controller: _tabs,
              children: [
                _buildImagesTab(),
                _buildAudioTab(),
                _buildMeshesTab(),
                _buildScriptsTab(),
              ],
            ),
          ),
          _buildMiniPlayer(),
        ],
      ),
    );
  }
}

class _RealImageViewerPage extends StatefulWidget {
  final String path;
  const _RealImageViewerPage({required this.path});

  @override
  State<_RealImageViewerPage> createState() => _RealImageViewerPageState();
}

class _RealImageViewerPageState extends State<_RealImageViewerPage> {
  bool _darkBg = true;

  @override
  Widget build(BuildContext context) {
    final name = widget.path.split(Platform.pathSeparator).last;
    return Scaffold(
      backgroundColor: _darkBg ? const Color(0xFF0A0E14) : const Color(0xFFCCCCCC),
      appBar: AppBar(
        title: Text(name, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'Toggle background',
            icon: Icon(_darkBg ? Icons.light_mode : Icons.dark_mode),
            onPressed: () => setState(() => _darkBg = !_darkBg),
          ),
        ],
      ),
      body: InteractiveViewer(
        minScale: 0.25,
        maxScale: 12.0,
        child: Center(
          child: Image.file(File(widget.path)),
        ),
      ),
    );
  }
}

class _RealCodeViewerPage extends StatelessWidget {
  final String path;
  const _RealCodeViewerPage({required this.path});

  @override
  Widget build(BuildContext context) {
    final name = path.split(Platform.pathSeparator).last;
    return FutureBuilder<String>(
      future: File(path).readAsString(),
      builder: (ctx, snap) {
        final content = snap.data ?? '';
        return Scaffold(
          appBar: AppBar(
            title: Text(name, overflow: TextOverflow.ellipsis),
            actions: [
              IconButton(
                tooltip: 'Copy',
                icon: const Icon(Icons.copy),
                onPressed: content.isEmpty
                    ? null
                    : () {
                        Clipboard.setData(ClipboardData(text: content));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Copied to clipboard')),
                        );
                      },
              ),
            ],
          ),
          body: snap.connectionState == ConnectionState.waiting
              ? const Center(child: CircularProgressIndicator())
              : snap.hasError
                  ? Center(child: Text('Error: ${snap.error}'))
                  : SingleChildScrollView(
                      padding: const EdgeInsets.all(12),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: SelectableText(
                          content,
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 12,
                            color: Color(0xFFE5E7EB),
                          ),
                        ),
                      ),
                    ),
        );
      },
    );
  }
}

class _V3 {
  final double x, y, z;
  const _V3(this.x, this.y, this.z);
  _V3 operator -(_V3 o) => _V3(x - o.x, y - o.y, z - o.z);
  double dot(_V3 o) => x * o.x + y * o.y + z * o.z;
  _V3 cross(_V3 o) => _V3(
        y * o.z - z * o.y,
        z * o.x - x * o.z,
        x * o.y - y * o.x,
      );
  _V3 norm() {
    final l = math.sqrt(x * x + y * y + z * z);
    return l < 1e-8 ? const _V3(0, 0, 1) : _V3(x / l, y / l, z / l);
  }
}

class _RealObjViewerPage extends StatefulWidget {
  final String path;
  const _RealObjViewerPage({required this.path});

  @override
  State<_RealObjViewerPage> createState() => _RealObjViewerPageState();
}

class _RealObjViewerPageState extends State<_RealObjViewerPage> {
  List<List<_V3>> _tris = [];
  int _vertCount = 0;
  bool _loading = true;
  bool _wireframe = false;
  bool _walkMode = false;
  String? _error;

  double _yaw = 0.5;
  double _pitch = 0.25;
  double _dist = 6.0;
  double _camX = 0.0;
  double _camY = 0.5;
  double _camZ = 6.0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final text = await File(widget.path).readAsString();
      final verts = <_V3>[];
      final tris = <List<_V3>>[];
      double minX = double.infinity, maxX = -double.infinity;
      double minY = double.infinity, maxY = -double.infinity;
      double minZ = double.infinity, maxZ = -double.infinity;

      for (final raw in text.split('\n')) {
        final line = raw.trim();
        if (line.startsWith('v ')) {
          final p = line.split(RegExp(r'\s+'));
          if (p.length >= 4) {
            final x = double.tryParse(p[1]) ?? 0;
            final y = double.tryParse(p[2]) ?? 0;
            final z = double.tryParse(p[3]) ?? 0;
            verts.add(_V3(x, y, z));
            if (x < minX) minX = x;
            if (x > maxX) maxX = x;
            if (y < minY) minY = y;
            if (y > maxY) maxY = y;
            if (z < minZ) minZ = z;
            if (z > maxZ) maxZ = z;
          }
        } else if (line.startsWith('f ')) {
          final parts = line.split(RegExp(r'\s+')).sublist(1);
          final idx = <int>[];
          for (final tok in parts) {
            final v = int.tryParse(tok.split('/').first);
            if (v == null) continue;
            final ri = v < 0 ? verts.length + v : v - 1;
            if (ri >= 0 && ri < verts.length) idx.add(ri);
          }
          for (int i = 1; i + 1 < idx.length; i++) {
            tris.add([verts[idx[0]], verts[idx[i]], verts[idx[i + 1]]]);
            if (tris.length >= 12000) break;
          }
        }
        if (tris.length >= 12000) break;
      }

      if (tris.isEmpty) {
        setState(() {
          _loading = false;
          _error = 'No triangles found in this .obj file.';
        });
        return;
      }

      final cx = (minX + maxX) * 0.5;
      final cy = (minY + maxY) * 0.5;
      final cz = (minZ + maxZ) * 0.5;
      final span = math.max(maxX - minX, math.max(maxY - minY, maxZ - minZ));
      final s = span > 1e-4 ? 4.0 / span : 1.0;

      final normTris = tris
          .map((t) => t
              .map((v) => _V3((v.x - cx) * s, (v.y - cy) * s, (v.z - cz) * s))
              .toList())
          .toList();

      setState(() {
        _tris = normTris;
        _vertCount = verts.length;
        _loading = false;
      });
    } catch (e) {
      setState(() {
        _loading = false;
        _error = 'Error loading .obj: $e';
      });
    }
  }

  void _stepWalk(double fwd, double right) {
    final sinY = math.sin(_yaw);
    final cosY = math.cos(_yaw);
    setState(() {
      _camX += (sinY * fwd + cosY * right) * 0.45;
      _camZ += (-cosY * fwd + sinY * right) * 0.45;
    });
  }

  @override
  Widget build(BuildContext context) {
    final name = widget.path.split(Platform.pathSeparator).last;
    return Scaffold(
      backgroundColor: const Color(0xFF0A0E14),
      appBar: AppBar(
        title: Text(name, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: _walkMode ? 'Orbit mode' : 'Walk mode',
            icon: Icon(_walkMode ? Icons.directions_walk : Icons.threesixty),
            onPressed: () => setState(() => _walkMode = !_walkMode),
          ),
          IconButton(
            tooltip: 'Wireframe',
            icon: Icon(_wireframe ? Icons.grid_on : Icons.layers),
            onPressed: () => setState(() => _wireframe = !_wireframe),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Text(
                    _error!,
                    style: const TextStyle(color: Colors.white70),
                  ),
                )
              : Column(
                  children: [
                    Expanded(
                      child: GestureDetector(
                        onPanUpdate: (d) {
                          setState(() {
                            _yaw += d.delta.dx * 0.01;
                            _pitch = (_pitch + d.delta.dy * 0.01).clamp(-1.4, 1.4);
                          });
                        },
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            CustomPaint(
                              painter: _RealObjPainter(
                                tris: _tris,
                                yaw: _yaw,
                                pitch: _pitch,
                                dist: _dist,
                                walkMode: _walkMode,
                                camX: _camX,
                                camY: _camY,
                                camZ: _camZ,
                                wireframe: _wireframe,
                              ),
                            ),
                            Positioned(
                              top: 10,
                              left: 10,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 6),
                                decoration: BoxDecoration(
                                  color: const Color(0xAA000000),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  'Verts: $_vertCount | Tris: ${_tris.length} | ${_walkMode ? "Walk" : "Orbit"}',
                                  style: const TextStyle(
                                      color: Colors.white70, fontSize: 12),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Container(
                      color: const Color(0xFF161B22),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      child: _walkMode
                          ? Row(
                              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                              children: [
                                IconButton(
                                  onPressed: () => _stepWalk(0, -1),
                                  icon: const Icon(Icons.arrow_back),
                                ),
                                IconButton(
                                  onPressed: () => _stepWalk(1, 0),
                                  icon: const Icon(Icons.arrow_upward),
                                ),
                                IconButton(
                                  onPressed: () => _stepWalk(-1, 0),
                                  icon: const Icon(Icons.arrow_downward),
                                ),
                                IconButton(
                                  onPressed: () => _stepWalk(0, 1),
                                  icon: const Icon(Icons.arrow_forward),
                                ),
                                IconButton(
                                  onPressed: () =>
                                      setState(() => _camY += 0.4),
                                  icon: const Icon(
                                      Icons.keyboard_double_arrow_up),
                                ),
                                IconButton(
                                  onPressed: () =>
                                      setState(() => _camY -= 0.4),
                                  icon: const Icon(
                                      Icons.keyboard_double_arrow_down),
                                ),
                              ],
                            )
                          : Row(
                              children: [
                                const Text('تقريب',
                                    style: TextStyle(color: Colors.white70)),
                                Expanded(
                                  child: Slider(
                                    value: _dist,
                                    min: 1.5,
                                    max: 14.0,
                                    onChanged: (v) =>
                                        setState(() => _dist = v),
                                  ),
                                ),
                              ],
                            ),
                    ),
                  ],
                ),
    );
  }
}

class _ObjProj {
  final Offset p1, p2, p3;
  final double z;
  final Color color;
  const _ObjProj(this.p1, this.p2, this.p3, this.z, this.color);
}

class _RealObjPainter extends CustomPainter {
  final List<List<_V3>> tris;
  final double yaw, pitch, dist, camX, camY, camZ;
  final bool walkMode, wireframe;

  const _RealObjPainter({
    required this.tris,
    required this.yaw,
    required this.pitch,
    required this.dist,
    required this.walkMode,
    required this.camX,
    required this.camY,
    required this.camZ,
    required this.wireframe,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final cy = math.cos(yaw), sy = math.sin(yaw);
    final cp = math.cos(pitch), sp = math.sin(pitch);
    final f = size.shortestSide * 0.9;
    final hx = size.width * 0.5, hy = size.height * 0.5;
    final light = const _V3(0.4, 0.85, 0.55).norm();

    _V3 tx(_V3 v) {
      if (walkMode) {
        final dx = v.x - camX, dy = v.y - camY, dz = v.z - camZ;
        final rx = dx * cy - dz * sy;
        final rz1 = dx * sy + dz * cy;
        final ry = dy * cp - rz1 * sp;
        final rz = dy * sp + rz1 * cp;
        return _V3(rx, ry, -rz);
      } else {
        final rx = v.x * cy - v.z * sy;
        final rz1 = v.x * sy + v.z * cy;
        final ry = v.y * cp - rz1 * sp;
        final rz = v.y * sp + rz1 * cp;
        return _V3(rx, ry, rz + dist);
      }
    }

    Offset pr(_V3 v) => Offset(hx + (v.x * f) / v.z, hy - (v.y * f) / v.z);

    final list = <_ObjProj>[];
    for (final t in tris) {
      final a = tx(t[0]), b = tx(t[1]), c = tx(t[2]);
      if (a.z <= 0.1 || b.z <= 0.1 || c.z <= 0.1) continue;
      final n = (t[1] - t[0]).cross(t[2] - t[0]).norm();
      final lum = 0.30 + 0.70 * n.dot(light).abs().clamp(0.0, 1.0);
      final v = (lum * 220).round().clamp(30, 240);
      list.add(_ObjProj(pr(a), pr(b), pr(c), (a.z + b.z + c.z) / 3.0,
          Color.fromARGB(255, v, v, v)));
    }
    list.sort((x, y) => y.z.compareTo(x.z));

    final fill = Paint()..style = PaintingStyle.fill;
    final wire = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.7
      ..color = const Color(0xFF4ADE80);

    for (final p in list) {
      final path = Path()
        ..moveTo(p.p1.dx, p.p1.dy)
        ..lineTo(p.p2.dx, p.p2.dy)
        ..lineTo(p.p3.dx, p.p3.dy)
        ..close();
      if (wireframe) {
        canvas.drawPath(path, wire);
      } else {
        fill.color = p.color;
        canvas.drawPath(path, fill);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _RealObjPainter old) => true;
}
