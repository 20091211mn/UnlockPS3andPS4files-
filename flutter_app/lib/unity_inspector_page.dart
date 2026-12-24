import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'unity_assets.dart';
import 'ps3_rsx_utils.dart';
import 'unity_audio_parser.dart';
import 'unity_mesh_parser.dart';
import 'unity_mesh_viewer_page.dart';
import 'unity_texture_decoder.dart';

enum _SortMode { pathId, name, sizeDesc }

class UnityInspectorPage extends StatefulWidget {
  final String filePath;

  const UnityInspectorPage({super.key, required this.filePath});

  @override
  State<UnityInspectorPage> createState() => _UnityInspectorPageState();
}

class _UnityInspectorPageState extends State<UnityInspectorPage> {
  UnityAssetsInfo? _info;
  RandomAccessFile? _raf;
  Future<void> _rafQueue = Future.value();

  String? _error;
  bool _loading = true;
  bool _gridMode = false;
  bool _exportingBatch = false;

  String _search = '';
  int? _selectedClassId;
  _SortMode _sortMode = _SortMode.pathId;

  final Map<int, UnityTextureInfo?> _texInfoCache = {};
  final Map<int, Uint8List?> _thumbCache = {};
  final Set<int> _thumbPending = {};

  String get _fileName => widget.filePath.split(Platform.pathSeparator).last.split('/').last;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    final raf = _raf;
    _raf = null;
    if (raf != null) {
      _rafQueue.whenComplete(() async {
        try {
          await raf.close();
        } catch (_) {}
      });
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final info = await UnityAssetsParser.parse(widget.filePath);
      final raf = await File(widget.filePath).open(mode: FileMode.read);
      if (!mounted) {
        await raf.close();
        return;
      }
      setState(() {
        _info = info;
        _raf = raf;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<T> _withRaf<T>(Future<T> Function(RandomAccessFile raf) action) {
    final completer = Completer<T>();
    _rafQueue = _rafQueue.then((_) async {
      try {
        final raf = _raf;
        if (raf == null) {
          completer.completeError(StateError('File closed'));
          return;
        }
        final result = await action(raf);
        completer.complete(result);
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  Future<UnityTextureInfo?> _parseTexture(
    RandomAccessFile raf,
    UnityAssetsInfo info,
    UnityObjectEntry obj,
  ) async {
    var tex = await UnityTextureDecoder.parseHeader(
      raf,
      obj.offset,
      obj.byteSize,
      info.isBigEndian,
    );
    if (tex != null) return tex;

    final altOffset = info.dataOffset + obj.offset;
    if (altOffset != obj.offset) {
      tex = await UnityTextureDecoder.parseHeader(
        raf,
        altOffset,
        obj.byteSize,
        info.isBigEndian,
      );
    }
    return tex;
  }

  Future<Uint8List> _readRawObject(
    RandomAccessFile raf,
    UnityAssetsInfo info,
    UnityObjectEntry obj, {
    int? maxBytes,
  }) async {
    final fileLen = await raf.length();
    int off = obj.offset;
    if (off < 0 || off >= fileLen) {
      off = info.dataOffset + obj.offset;
    }
    final readLen = maxBytes == null ? obj.byteSize : min(obj.byteSize, maxBytes);
    final safeLen = min(readLen, max(0, fileLen - off));
    await raf.setPosition(off);
    return raf.read(safeLen);
  }

  void _ensureThumb(UnityObjectEntry obj) {
    if (obj.classId != 28) return;
    if (_thumbCache.containsKey(obj.pathId) || _thumbPending.contains(obj.pathId)) {
      return;
    }
    final info = _info;
    if (info == null || _raf == null) return;

    _thumbPending.add(obj.pathId);
    _withRaf((raf) async {
      UnityTextureInfo? tex;
      if (_texInfoCache.containsKey(obj.pathId)) {
        tex = _texInfoCache[obj.pathId];
      } else {
        tex = await _parseTexture(raf, info, obj);
        _texInfoCache[obj.pathId] = tex;
      }
      if (tex == null || !tex.isSupported || tex.dataSize <= 0) {
        return null;
      }
      return UnityTextureDecoder.decodeToPng(raf, tex, maxSize: 112, flipY: true);
    }).then((png) {
      _thumbPending.remove(obj.pathId);
      _thumbCache[obj.pathId] = png;
      if (mounted) setState(() {});
    }).catchError((_) {
      _thumbPending.remove(obj.pathId);
      _thumbCache[obj.pathId] = null;
      if (mounted) setState(() {});
    });
  }

  String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  String _sanitizeName(String raw) {
    final cleaned = raw.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
    return cleaned.isEmpty ? 'asset' : cleaned;
  }


  String _explainType(int classId) {
    switch (classId) {
      case 28:
        return 'صورة حقيقية مخزنة داخل اللعبة (خامات الجدران، الشخصيات، الشعارات، والأزرار). يمكنك عرضها وحفظها كـ PNG.';
      case 213:
        return 'إطار واجهة (Sprite) لا يخزّن بكسلات جديدة، بل يقتطع جزءاً من صورة Texture2D لعرضه في القوائم والواجهات.';
      case 43:
        return 'مجسم ثلاثي الأبعاد (Mesh) يحتوي على النقاط والمثلثات لشخصيات وأبواب وأغراض اللعبة. يمكنك تدويره وتصديره كـ OBJ.';
      case 48:
        return 'كود شيدر (Shader) يعمل على كرت الشاشة للتحكم في الإضاءة والظلال والألوان والشفافية.';
      case 21:
        return 'خامة (Material) تربط بين الشيدر والصور والألوان لتحديد الشكل النهائي للمجسم.';
      case 115:
        return 'مرجع كود (MonoScript) يربط عناصر اللعبة بكلاس برمجي داخل ملف Assembly-CSharp.dll. الكود نفسه موجود في ملف الـ DLL.';
      case 128:
        return 'ملف خط (Font) يُستخدم لكتابة النصوص والقوائم داخل اللعبة. قد يحتوي بداخله على خط TTF/OTF قابل للاستخراج.';
      case 83:
        return 'ملف صوتي (AudioClip) يحتوي على مؤثر صوتي أو موسيقى داخل اللعبة (غالباً FSB أو OGG أو WAV).';
      case 49:
        return 'ملف نصي (TextAsset) يحتوي على إعدادات أو حوارات أو بيانات نصية.';
      default:
        return 'بيانات داخلية لمحرك Unity تُستخدم لتنظيم وتشغيل المشهد.';
    }
  }

  UnityObjectEntry? _findMatchingTextureForSprite(UnityObjectEntry sprite) {
    final info = _info;
    if (info == null || sprite.classId != 213) return null;
    final sn = sprite.name.toLowerCase();
    if (sn.isEmpty) return null;
    for (final o in info.objects) {
      if (o.classId == 28 && o.name.toLowerCase() == sn) return o;
    }
    return null;
  }

  String _parseMonoScriptSummary(Uint8List bytes, bool isBigEndian) {
    final bd = ByteData.sublistView(bytes);
    final e = isBigEndian ? Endian.big : Endian.little;
    int p = 0;
    String readStr() {
      if (p + 4 > bytes.length) return '';
      final l = bd.getInt32(p, e);
      p += 4;
      if (l < 0 || l > 512 || p + l > bytes.length) return '';
      final s = String.fromCharCodes(bytes.sublist(p, p + l).where((c) => c >= 32 && c < 127));
      p = (p + l + 3) & ~3;
      return s;
    }
    final scriptName = readStr();
    if (p + 4 <= bytes.length) p += 4; // m_ExecutionOrder
    if (p + 16 <= bytes.length) p += 16; // m_PropertiesHash
    final className = readStr();
    final ns = readStr();
    final asm = readStr();
    return 'اسم السكربت: $scriptName\n'
        'اسم الكلاس: ${className.isEmpty ? scriptName : className}\n'
        'المساحة (Namespace): ${ns.isEmpty ? "بدون (Global)" : ns}\n'
        'ملف الكود (Assembly): ${asm.isEmpty ? "غير محدد" : asm}\n\n'
        'ملاحظة: لرؤية الدوال البرمجية داخل هذا السكربت افتح ملف Assembly-CSharp.dll من الصفحة الرئيسية.';
  }

  Uint8List? _extractEmbeddedFontBytes(Uint8List bytes) {
    // Look for TTF (00 01 00 00) or OTF (OTTO) header inside Unity Font object
    for (int i = 0; i + 16 < bytes.length; i++) {
      if ((bytes[i] == 0x00 && bytes[i + 1] == 0x01 && bytes[i + 2] == 0x00 && bytes[i + 3] == 0x00) ||
          (bytes[i] == 0x4F && bytes[i + 1] == 0x54 && bytes[i + 2] == 0x54 && bytes[i + 3] == 0x4F)) {
        return bytes.sublist(i);
      }
    }
    return null;
  }

  Color _classColor(int classId) {
    switch (classId) {
      case 28:
      case 213:
        return const Color(0xFF10B981);
      case 43:
        return const Color(0xFF38BDF8);
      case 48:
        return const Color(0xFFF59E0B);
      case 49:
        return const Color(0xFFE2E8F0);
      case 83:
        return const Color(0xFFA78BFA);
      case 21:
        return const Color(0xFFFB7185);
      case 128:
        return const Color(0xFF2DD4BF);
      default:
        return const Color(0xFF94A3B8);
    }
  }

  IconData _classIcon(int classId) {
    switch (classId) {
      case 28:
      case 213:
        return Icons.image_rounded;
      case 43:
        return Icons.view_in_ar_rounded;
      case 48:
        return Icons.auto_awesome_rounded;
      case 49:
        return Icons.description_rounded;
      case 83:
        return Icons.audiotrack_rounded;
      case 21:
        return Icons.blur_circular_rounded;
      case 128:
        return Icons.font_download_rounded;
      default:
        return Icons.data_object_rounded;
    }
  }

  List<UnityObjectEntry> _filteredObjects() {
    final info = _info;
    if (info == null) return const [];
    final q = _search.trim().toLowerCase();

    final list = info.objects.where((obj) {
      if (_selectedClassId != null && obj.classId != _selectedClassId) {
        return false;
      }
      if (q.isEmpty) return true;
      return obj.displayName.toLowerCase().contains(q) ||
          obj.typeName.toLowerCase().contains(q) ||
          obj.arabicType.toLowerCase().contains(q) ||
          obj.pathId.toString().contains(q);
    }).toList();

    switch (_sortMode) {
      case _SortMode.pathId:
        list.sort((a, b) => a.pathId.compareTo(b.pathId));
        break;
      case _SortMode.name:
        list.sort((a, b) => a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()));
        break;
      case _SortMode.sizeDesc:
        list.sort((a, b) => b.byteSize.compareTo(a.byteSize));
        break;
    }
    return list;
  }

  Map<int, int> _classCounts() {
    final info = _info;
    final counts = <int, int>{};
    if (info == null) return counts;
    for (final obj in info.objects) {
      counts[obj.classId] = (counts[obj.classId] ?? 0) + 1;
    }
    return counts;
  }

  Future<void> _saveObjectBytes(String filename, Uint8List bytes) async {
    try {
      final path = await FilePicker.platform.saveFile(
        dialogTitle: 'حفظ الملف في أي مكان',
        fileName: filename,
        bytes: bytes,
      );
      if (!mounted) return;
      if (path != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تم الحفظ: $filename')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذر الحفظ: $e')),
      );
    }
  }

  Future<void> _exportTexturePng(UnityObjectEntry obj) async {
    final info = _info;
    if (info == null) return;
    try {
      final png = await _withRaf((raf) async {
        var tex = _texInfoCache[obj.pathId];
        if (!_texInfoCache.containsKey(obj.pathId)) {
          tex = await _parseTexture(raf, info, obj);
          _texInfoCache[obj.pathId] = tex;
        }
        if (tex == null || !tex.isSupported) return null;
        return UnityTextureDecoder.decodeToPng(raf, tex, maxSize: 0, flipY: true);
      });
      if (png == null) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('صيغة هذه الصورة غير مدعومة للتحويل إلى PNG')),
        );
        return;
      }
      await _saveObjectBytes('${_sanitizeName(obj.displayName)}.png', png);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('خطأ أثناء التصدير: $e')),
      );
    }
  }

  Future<void> _exportAllTexturesBatch() async {
    final info = _info;
    if (info == null || _exportingBatch) return;
    final textures = _filteredObjects().where((o) => o.classId == 28).toList();
    if (textures.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('لا توجد صور Texture2D في القائمة الحالية')),
      );
      return;
    }

    final dirPath = await FilePicker.platform.getDirectoryPath(
      dialogTitle: 'اختر مجلد لحفظ صور PNG',
    );
    if (dirPath == null || !mounted) return;

    setState(() => _exportingBatch = true);
    int done = 0;
    int saved = 0;
    final progressNotifier = ValueNotifier<String>('جاري التجهيز...');

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('تصدير الصور كـ PNG'),
          content: ValueListenableBuilder<String>(
            valueListenable: progressNotifier,
            builder: (_, value, __) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const LinearProgressIndicator(),
                const SizedBox(height: 12),
                Text(value),
              ],
            ),
          ),
        ),
      ),
    );

    try {
      for (final obj in textures) {
        done++;
        progressNotifier.value = 'تم فحص $done / ${textures.length} • محفوظ: $saved';
        final png = await _withRaf((raf) async {
          var tex = _texInfoCache[obj.pathId];
          if (!_texInfoCache.containsKey(obj.pathId)) {
            tex = await _parseTexture(raf, info, obj);
            _texInfoCache[obj.pathId] = tex;
          }
          if (tex == null || !tex.isSupported) return null;
          return UnityTextureDecoder.decodeToPng(raf, tex, maxSize: 0, flipY: true);
        });
        if (png != null) {
          final fileName = '${_sanitizeName(obj.displayName)}_${obj.pathId}.png';
          await File('$dirPath${Platform.pathSeparator}$fileName').writeAsBytes(png);
          saved++;
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('توقف التصدير بسبب خطأ: $e')),
        );
      }
    } finally {
      if (mounted) {
        Navigator.of(context).pop();
        setState(() => _exportingBatch = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('اكتمل التصدير: تم حفظ $saved صورة PNG في المجلد')),
        );
      }
    }
  }

  void _openObject(UnityObjectEntry obj) {
    final info = _info;
    if (info == null) return;

    final texObj = obj.classId == 213 ? _findMatchingTextureForSprite(obj) : (obj.classId == 28 ? obj : null);
    if (texObj != null) {
      _ensureThumb(texObj);
      final png = _thumbCache[texObj.pathId];
      if (png != null) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Container(
            width: size,
            height: size,
            color: const Color(0xFF1F2937),
            child: Image.memory(
              png,
              fit: BoxFit.contain,
              gaplessPlayback: true,
              errorBuilder: (_, __, ___) => Icon(
                Icons.broken_image_rounded,
                color: Colors.white54,
                size: size * 0.5,
              ),
            ),
          ),
        );
      }
      if (_thumbPending.contains(texObj.pathId)) {
        return Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: const Color(0xFF1F2937),
            borderRadius: BorderRadius.circular(8),
          ),
          child: const Center(
            child: SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        );
      }
    }
    if (false) {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => _TextureViewerPage(
            title: obj.displayName,
            pathId: obj.pathId,
            byteSize: obj.byteSize,
            loadTexInfo: () => _withRaf((raf) async {
              var tex = _texInfoCache[obj.pathId];
              if (!_texInfoCache.containsKey(obj.pathId)) {
                tex = await _parseTexture(raf, info, obj);
                _texInfoCache[obj.pathId] = tex;
              }
              return tex;
            }),
            decodePng: (tex, flipY, swapEndian) => _withRaf(
              (raf) => UnityTextureDecoder.decodeToPng(
                raf,
                tex,
                maxSize: 1024,
                flipY: flipY,
                swapDxtEndian: swapEndian,
              ),
            ),
            exportFullPng: (tex, flipY, swapEndian) async {
              final png = await _withRaf(
                (raf) => UnityTextureDecoder.decodeToPng(
                  raf,
                  tex,
                  maxSize: 0,
                  flipY: flipY,
                  swapDxtEndian: swapEndian,
                ),
              );
              if (png != null) {
                await _saveObjectBytes('${_sanitizeName(obj.displayName)}.png', png);
              }
            },
            exportRaw: () async {
              final raw = await _withRaf((raf) => _readRawObject(raf, info, obj));
              await _saveObjectBytes('${_sanitizeName(obj.displayName)}${obj.suggestedExt}', raw);
            },
          ),
        ),
      );
      return;
    }

    if (obj.classId == 43) {
      _withRaf((raf) async {
        final fileLen = await raf.length();
        var mesh = await UnityMeshParser.parseFromFile(raf, obj.offset, obj.byteSize, info.isBigEndian);
        if (mesh == null && info.dataOffset + obj.offset < fileLen) {
          mesh = await UnityMeshParser.parseFromFile(raf, info.dataOffset + obj.offset, obj.byteSize, info.isBigEndian);
        }
        return mesh;
      }).then((mesh) {
        if (!mounted) return;
        if (mesh != null) {
          Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => UnityMeshViewerPage(mesh: mesh)),
          );
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('تعذر فك هندسة هذا الـ Mesh؛ يمكنك حفظه كملف خام')),
          );
        }
      });
      return;
    }

    if (obj.classId == 83) {
      _withRaf((raf) async {
        final fileLen = await raf.length();
        var clip = await UnityAudioParser.parseFromFile(raf, obj.offset, obj.byteSize, info.isBigEndian);
        if (clip == null && info.dataOffset + obj.offset < fileLen) {
          clip = await UnityAudioParser.parseFromFile(raf, info.dataOffset + obj.offset, obj.byteSize, info.isBigEndian);
        }
        return clip;
      }).then((clip) {
        if (!mounted || clip == null) return;
        showModalBottomSheet<void>(
          context: context,
          builder: (ctx) => Directionality(
            textDirection: TextDirection.rtl,
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(clip.name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 6),
                    Text(
                      'الصيغة: ${clip.formatLabel} (${clip.detectedExt}) • القنوات: ${clip.channels} • التردد: ${clip.frequency} Hz • المدة: ${clip.lengthSeconds.toStringAsFixed(1)} ث',
                      style: const TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                    const SizedBox(height: 14),
                    FilledButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _saveObjectBytes('${_sanitizeName(clip.name)}${clip.detectedExt}', clip.audioBytes);
                      },
                      icon: const Icon(Icons.audiotrack_rounded),
                      label: Text('حفظ الصوت (${clip.detectedExt})'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      });
      return;
    }

    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(_classIcon(obj.classId), color: _classColor(obj.classId)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        obj.displayName,
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '${obj.arabicType} • ID: ${obj.pathId} • ${_formatSize(obj.byteSize)}',
                  style: const TextStyle(color: Colors.white70, fontSize: 13),
                ),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0E1420),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    _explainType(obj.classId),
                    style: const TextStyle(color: Colors.white70, fontSize: 12, height: 1.4),
                  ),
                ),
                const SizedBox(height: 12),
                if (obj.classId == 128) ...[
                  FilledButton.icon(
                    onPressed: () async {
                      Navigator.pop(ctx);
                      final raw = await _withRaf((raf) => _readRawObject(raf, info, obj));
                      final fontBytes = _extractEmbeddedFontBytes(raw);
                      if (fontBytes != null) {
                        final isOtf = fontBytes[0] == 0x4F;
                        await _saveObjectBytes(
                          '${_sanitizeName(obj.displayName)}.${isOtf ? "otf" : "ttf"}',
                          fontBytes,
                        );
                      } else {
                        await _saveObjectBytes('${_sanitizeName(obj.displayName)}.font.bin', raw);
                      }
                    },
                    icon: const Icon(Icons.font_download_rounded),
                    label: const Text('استخراج الخط الحقيقي (TTF / OTF)'),
                  ),
                  const SizedBox(height: 8),
                ],
                FilledButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    _openRawPreview(obj);
                  },
                  icon: const Icon(Icons.visibility_rounded),
                  label: const Text('معاينة المحتوى (نص / Hex)'),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () async {
                    Navigator.pop(ctx);
                    final raw = await _withRaf((raf) => _readRawObject(raf, info, obj));
                    await _saveObjectBytes(
                      '${_sanitizeName(obj.displayName)}${obj.suggestedExt}',
                      raw,
                    );
                  },
                  icon: const Icon(Icons.save_alt_rounded),
                  label: const Text('نقل / حفظ في أي مكان في الهاتف'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openRawPreview(UnityObjectEntry obj) async {
    final info = _info;
    if (info == null) return;
    final bytes = await _withRaf((raf) => _readRawObject(raf, info, obj, maxBytes: 4096));
    if (!mounted) return;

    if (obj.classId == 115) {
      final summary = _parseMonoScriptSummary(bytes, info.isBigEndian);
      showDialog<void>(
        context: context,
        builder: (ctx) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: Text(obj.displayName),
            content: SelectableText(summary, style: const TextStyle(fontSize: 13, height: 1.5)),
            actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق'))],
          ),
        ),
      );
      return;
    }
    final isTextLike = obj.classId == 49 || obj.classId == 48;
    String content;
    if (isTextLike) {
      content = String.fromCharCodes(
        bytes.where((b) => b == 9 || b == 10 || b == 13 || (b >= 32 && b < 127)),
      );
    } else {
      final sb = StringBuffer();
      for (int i = 0; i < min(bytes.length, 1024); i += 16) {
        sb.write('${i.toRadixString(16).padLeft(4, '0').toUpperCase()}: ');
        for (int j = 0; j < 16; j++) {
          if (i + j < bytes.length) {
            sb.write('${bytes[i + j].toRadixString(16).padLeft(2, '0').toUpperCase()} ');
          } else {
            sb.write('   ');
          }
        }
        sb.writeln();
      }
      content = sb.toString();
    }

    showDialog<void>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text(obj.displayName, overflow: TextOverflow.ellipsis),
          content: SizedBox(
            width: double.maxFinite,
            height: 360,
            child: SingleChildScrollView(
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: SelectableText(
                  content.isEmpty ? '(Empty)' : content,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('إغلاق'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildThumb(UnityObjectEntry obj, {double size = 48}) {
    final linkedTex = obj.classId == 213 ? _findMatchingTextureForSprite(obj) : null;
    if (obj.classId == 28 || linkedTex != null) {
      final target = linkedTex ?? obj;
      if (target != obj) {
        _openObject(target);
        return;
      }
      _ensureThumb(obj);
      final png = _thumbCache[obj.pathId];
      if (png != null) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Container(
            width: size,
            height: size,
            color: const Color(0xFF1F2937),
            child: Image.memory(
              png,
              fit: BoxFit.contain,
              gaplessPlayback: true,
              errorBuilder: (_, __, ___) => Icon(
                Icons.broken_image_rounded,
                color: Colors.white54,
                size: size * 0.5,
              ),
            ),
          ),
        );
      }
      if (_thumbPending.contains(obj.pathId)) {
        return Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: const Color(0xFF1F2937),
            borderRadius: BorderRadius.circular(8),
          ),
          child: const Center(
            child: SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        );
      }
    }

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: _classColor(obj.classId).withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Icon(
        _classIcon(obj.classId),
        color: _classColor(obj.classId),
        size: size * 0.54,
      ),
    );
  }

  String _subtitleFor(UnityObjectEntry obj) {
    final base = 'ID: ${obj.pathId} • ${_formatSize(obj.byteSize)}';
    if (obj.classId == 28) {
      final tex = _texInfoCache[obj.pathId];
      if (tex != null) {
        return '${tex.width}×${tex.height} • ${tex.formatName} • ${_formatSize(obj.byteSize)}';
      }
    }
    return '$base • ${obj.arabicType}';
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filteredObjects();
    final counts = _classCounts();
    final sortedClasses = counts.entries.toList()..sort((a, b) => b.value.compareTo(a.value));

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: Text(_fileName, overflow: TextOverflow.ellipsis),
          actions: [
            IconButton(
              tooltip: _gridMode ? 'عرض قائمة' : 'عرض معرض صور',
              icon: Icon(_gridMode ? Icons.view_list_rounded : Icons.grid_view_rounded),
              onPressed: () => setState(() => _gridMode = !_gridMode),
            ),
            PopupMenuButton<_SortMode>(
              tooltip: 'ترتيب',
              icon: const Icon(Icons.sort_rounded),
              onSelected: (m) => setState(() => _sortMode = m),
              itemBuilder: (_) => const [
                PopupMenuItem(value: _SortMode.pathId, child: Text('الترتيب حسب المعرّف ID')),
                PopupMenuItem(value: _SortMode.name, child: Text('الترتيب حسب الاسم')),
                PopupMenuItem(value: _SortMode.sizeDesc, child: Text('الحجم (الأكبر أولاً)')),
              ],
            ),
            IconButton(
              tooltip: 'تصدير كل الصور PNG',
              icon: const Icon(Icons.download_for_offline_rounded),
              onPressed: _exportAllTexturesBatch,
            ),
          ],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text('تعذر فتح الملف:\n$_error', textAlign: TextAlign.center),
                    ),
                  )
                : Column(
                    children: [
                      if (_info != null)
                        Container(
                          margin: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFF151C2C),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    'إصدار Unity: ${_info!.unityVersion}',
                                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                                  ),
                                  Text(
                                    '${filtered.length} / ${_info!.objects.length} عنصر',
                                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'الصيغة: v${_info!.formatVersion} • ${_info!.isBigEndian ? "Big-Endian (PS3)" : "Little-Endian"}',
                                style: const TextStyle(color: Colors.white60, fontSize: 12),
                              ),
                              const SizedBox(height: 10),
                              TextField(
                                onChanged: (v) => setState(() => _search = v),
                                decoration: InputDecoration(
                                  hintText: 'ابحث بالاسم الحقيقي أو النوع أو ID...',
                                  prefixIcon: const Icon(Icons.search_rounded),
                                  isDense: true,
                                  filled: true,
                                  fillColor: const Color(0xFF0E1420),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 10),
                              SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: Row(
                                  children: [
                                    ChoiceChip(
                                      label: const Text('الكل'),
                                      selected: _selectedClassId == null,
                                      onSelected: (_) => setState(() => _selectedClassId = null),
                                    ),
                                    const SizedBox(width: 6),
                                    for (final entry in sortedClasses) ...[
                                      ChoiceChip(
                                        label: Text(
                                          '${UnityAssetsParser.arabicLabels[entry.key] ?? UnityAssetsParser.classNames[entry.key] ?? "Class_${entry.key}"} (${entry.value})',
                                        ),
                                        selected: _selectedClassId == entry.key,
                                        onSelected: (_) => setState(() => _selectedClassId = entry.key),
                                      ),
                                      const SizedBox(width: 6),
                                    ],
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      Expanded(
                        child: filtered.isEmpty
                            ? const Center(child: Text('لا توجد عناصر مطابقة للبحث'))
                            : _gridMode
                                ? GridView.builder(
                                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 20),
                                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: 3,
                                      crossAxisSpacing: 8,
                                      mainAxisSpacing: 8,
                                      childAspectRatio: 0.78,
                                    ),
                                    itemCount: filtered.length,
                                    itemBuilder: (_, i) {
                                      final obj = filtered[i];
                                      return InkWell(
                                        onTap: () => _openObject(obj),
                                        borderRadius: BorderRadius.circular(12),
                                        child: Container(
                                          padding: const EdgeInsets.all(6),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFF151C2C),
                                            borderRadius: BorderRadius.circular(12),
                                          ),
                                          child: Column(
                                            children: [
                                              Expanded(child: Center(child: _buildThumb(obj, size: 76))),
                                              const SizedBox(height: 6),
                                              Text(
                                                obj.displayName,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                                              ),
                                              Text(
                                                _formatSize(obj.byteSize),
                                                style: const TextStyle(fontSize: 10, color: Colors.white54),
                                              ),
                                            ],
                                          ),
                                        ),
                                      );
                                    },
                                  )
                                : ListView.separated(
                                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 20),
                                    itemCount: filtered.length,
                                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                                    itemBuilder: (_, i) {
                                      final obj = filtered[i];
                                      return Material(
                                        color: const Color(0xFF151C2C),
                                        borderRadius: BorderRadius.circular(12),
                                        child: ListTile(
                                          onTap: () => _openObject(obj),
                                          leading: _buildThumb(obj, size: 48),
                                          title: Text(
                                            obj.displayName,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(fontWeight: FontWeight.w600),
                                          ),
                                          subtitle: Text(
                                            _subtitleFor(obj),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(fontSize: 12, color: Colors.white60),
                                          ),
                                          trailing: IconButton(
                                            tooltip: obj.classId == 28 ? 'حفظ كـ PNG' : 'حفظ الملف',
                                            icon: const Icon(Icons.download_rounded),
                                            onPressed: () {
                                              if (obj.classId == 28) {
                                                _exportTexturePng(obj);
                                              } else {
                                                _withRaf((raf) => _readRawObject(raf, _info!, obj)).then(
                                                  (bytes) => _saveObjectBytes(
                                                    '${_sanitizeName(obj.displayName)}${obj.suggestedExt}',
                                                    bytes,
                                                  ),
                                                );
                                              }
                                            },
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                      ),
                    ],
                  ),
      ),
    );
  }
}

class _TextureViewerPage extends StatefulWidget {
  final String title;
  final int pathId;
  final int byteSize;
  final Future<UnityTextureInfo?> Function() loadTexInfo;
  final Future<Uint8List?> Function(UnityTextureInfo tex, bool flipY, bool swapEndian) decodePng;
  final Future<void> Function(UnityTextureInfo tex, bool flipY, bool swapEndian) exportFullPng;
  final Future<void> Function() exportRaw;

  const _TextureViewerPage({
    required this.title,
    required this.pathId,
    required this.byteSize,
    required this.loadTexInfo,
    required this.decodePng,
    required this.exportFullPng,
    required this.exportRaw,
  });

  @override
  State<_TextureViewerPage> createState() => _TextureViewerPageState();
}

class _TextureViewerPageState extends State<_TextureViewerPage> {
  UnityTextureInfo? _tex;
  Uint8List? _png;
  bool _loading = true;
  bool _flipY = true;
  bool _swapEndian = false;
  int _bgMode = 0; // 0: dark, 1: light, 2: blue-gray

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final tex = _tex ?? await widget.loadTexInfo();
      Uint8List? png;
      if (tex != null && tex.isSupported) {
        png = await widget.decodePng(tex, _flipY, _swapEndian);
      }
      if (!mounted) return;
      setState(() {
        _tex = tex;
        _png = png;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  Color get _bgColor {
    switch (_bgMode) {
      case 1:
        return const Color(0xFFE5E7EB);
      case 2:
        return const Color(0xFF334155);
      default:
        return const Color(0xFF0B0F17);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tex = _tex;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.title, overflow: TextOverflow.ellipsis),
          actions: [
            IconButton(
              tooltip: 'تغيير الخلفية',
              icon: const Icon(Icons.contrast_rounded),
              onPressed: () => setState(() => _bgMode = (_bgMode + 1) % 3),
            ),
            IconButton(
              tooltip: 'قلب رأسي (Flip Y)',
              icon: Icon(
                Icons.flip_rounded,
                color: _flipY ? const Color(0xFF38BDF8) : Colors.white54,
              ),
              onPressed: () {
                _flipY = !_flipY;
                _load();
              },
            ),
            IconButton(
              tooltip: 'تبديل Endian (PS3)',
              icon: Icon(
                Icons.swap_horiz_rounded,
                color: _swapEndian ? const Color(0xFFF59E0B) : Colors.white54,
              ),
              onPressed: () {
                _swapEndian = !_swapEndian;
                _load();
              },
            ),
          ],
        ),
        body: Column(
          children: [
            if (tex != null)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                color: const Color(0xFF151C2C),
                child: Text(
                  'الأبعاد: ${tex.width}×${tex.height} • الصيغة: ${tex.formatName} • Mipmaps: ${tex.mipCount} • ID: ${widget.pathId}',
                  style: const TextStyle(fontSize: 12, color: Colors.white70),
                  textAlign: TextAlign.center,
                ),
              ),
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (_bgMode == 0)
                    const CustomPaint(painter: CheckerboardPainter())
                  else
                    Container(color: _bgColor),
                  _loading
                    ? const Center(child: CircularProgressIndicator())
                    : _png != null
                        ? InteractiveViewer(
                            minScale: 0.5,
                            maxScale: 6.0,
                            child: Center(
                              child: Image.memory(
                                _png!,
                                fit: BoxFit.contain,
                                gaplessPlayback: true,
                              ),
                            ),
                          )
                        : Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(
                                tex == null
                                    ? 'هذه صورة خط ديناميكية (0×0) تُولَّد وقت التشغيل من ملف الخط، وليست صورة ثابتة مخزّنة داخل الملف.'
                                    : 'صيغة الصورة (${tex.formatName}) غير مدعومة حالياً للعرض المباشر.\nيمكنك حفظ الملف الخام بالأسفل.',
                                textAlign: TextAlign.center,
                              ),
                            ),
                          ),
                ],
              ),
            ),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    if (tex != null && tex.isSupported)
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: () => widget.exportFullPng(tex, _flipY, _swapEndian),
                          icon: const Icon(Icons.image_rounded),
                          label: const Text('حفظ كـ PNG'),
                        ),
                      ),
                    if (tex != null && tex.isSupported) const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: widget.exportRaw,
                        icon: const Icon(Icons.save_alt_rounded),
                        label: const Text('حفظ الخام'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
