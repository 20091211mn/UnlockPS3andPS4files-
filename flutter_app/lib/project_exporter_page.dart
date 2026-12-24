import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'unity_assets.dart';
import 'unity_audio_parser.dart';
import 'unity_mesh_parser.dart';
import 'unity_texture_decoder.dart';

class ProjectExporterPage extends StatefulWidget {
  const ProjectExporterPage({super.key});

  @override
  State<ProjectExporterPage> createState() => _ProjectExporterPageState();
}

class _ProjectExporterPageState extends State<ProjectExporterPage> {
  bool _running = false;
  String _log = 'اختر مجلد اللعبة ومجلد الحفظ لتصدير مشروع Unity مرتّب بالكامل.';

  String _safe(String s) => s.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();

  Future<void> _runExport() async {
    final srcDir = await FilePicker.platform.getDirectoryPath(
      dialogTitle: '1) اختر مجلد ملفات اللعبة (PS3 Unity)',
    );
    if (srcDir == null) return;

    final outDir = await FilePicker.platform.getDirectoryPath(
      dialogTitle: '2) اختر مجلد حفظ المشروع المصدّر',
    );
    if (outDir == null) return;

    setState(() {
      _running = true;
      _log = 'جاري تجهيز المجلدات...';
    });

    final texDir = Directory('$outDir${Platform.pathSeparator}Textures');
    final meshDir = Directory('$outDir${Platform.pathSeparator}Meshes');
    final audioDir = Directory('$outDir${Platform.pathSeparator}Audio');
    final fontDir = Directory('$outDir${Platform.pathSeparator}Fonts');
    final shaderDir = Directory('$outDir${Platform.pathSeparator}Shaders');
    for (final d in [texDir, meshDir, audioDir, fontDir, shaderDir]) {
      await d.create(recursive: true);
    }

    int texCount = 0;
    int meshCount = 0;
    int audioCount = 0;
    int fontCount = 0;
    int shaderCount = 0;

    try {
      final dir = Directory(srcDir);
      await for (final entity in dir.list(recursive: true, followLinks: false)) {
        if (entity is! File) continue;
        final name = entity.path.split(Platform.pathSeparator).last;
        if (!name.toLowerCase().endsWith('.assets')) continue;

        if (mounted) setState(() => _log = 'جاري تصدير محتويات: $name ...');
        final info = await UnityAssetsParser.parse(entity.path);
        final raf = await entity.open(mode: FileMode.read);
        final fileLen = await raf.length();

        try {
          for (final obj in info.objects) {
            final off = obj.offset >= 0 && obj.offset < fileLen
                ? obj.offset
                : info.dataOffset + obj.offset;
            final safeName = '${_safe(obj.displayName)}_${obj.pathId}';

            if (obj.classId == 28) {
              var tex = await UnityTextureDecoder.parseHeader(raf, obj.offset, obj.byteSize, info.isBigEndian);
              tex ??= await UnityTextureDecoder.parseHeader(raf, off, obj.byteSize, info.isBigEndian);
              if (tex != null && tex.isSupported) {
                final png = await UnityTextureDecoder.decodeToPng(raf, tex, maxSize: 0, flipY: true);
                if (png != null) {
                  await File('${texDir.path}${Platform.pathSeparator}$safeName.png').writeAsBytes(png);
                  texCount++;
                }
              }
            } else if (obj.classId == 43) {
              var mesh = await UnityMeshParser.parseFromFile(raf, obj.offset, obj.byteSize, info.isBigEndian);
              mesh ??= await UnityMeshParser.parseFromFile(raf, off, obj.byteSize, info.isBigEndian);
              if (mesh != null) {
                await File('${meshDir.path}${Platform.pathSeparator}$safeName.obj').writeAsString(mesh.toObjString());
                meshCount++;
              }
            } else if (obj.classId == 83) {
              var clip = await UnityAudioParser.parseFromFile(raf, obj.offset, obj.byteSize, info.isBigEndian);
              clip ??= await UnityAudioParser.parseFromFile(raf, off, obj.byteSize, info.isBigEndian);
              if (clip != null) {
                await File('${audioDir.path}${Platform.pathSeparator}$safeName${clip.detectedExt}').writeAsBytes(clip.audioBytes);
                audioCount++;
              }
            } else if (obj.classId == 128 && obj.byteSize > 0 && off + obj.byteSize <= fileLen) {
              await raf.setPosition(off);
              final b = await raf.read(obj.byteSize);
              await File('${fontDir.path}${Platform.pathSeparator}$safeName.ttf').writeAsBytes(b);
              fontCount++;
            } else if (obj.classId == 48 && obj.byteSize > 0 && off + obj.byteSize <= fileLen) {
              await raf.setPosition(off);
              final b = await raf.read(obj.byteSize);
              await File('${shaderDir.path}${Platform.pathSeparator}$safeName.shader').writeAsBytes(b);
              shaderCount++;
            }
          }
        } finally {
          await raf.close();
        }
      }

      await File('$outDir${Platform.pathSeparator}README_AR.txt').writeAsString(
        'تم التصدير بواسطة PS3/PS4 Porting Lab\n'
        'Textures (PNG): $texCount\n'
        'Meshes (OBJ): $meshCount\n'
        'Audio: $audioCount\n'
        'Fonts: $fontCount\n'
        'Shaders: $shaderCount\n',
      );
    } catch (e) {
      if (mounted) setState(() => _log = 'توقف التصدير بسبب خطأ:\n$e');
    } finally {
      if (mounted) {
        setState(() {
          _running = false;
          _log = 'اكتمل التصدير بنجاح!\n'
              'الصور (PNG): $texCount\n'
              'المجسمات (OBJ): $meshCount\n'
              'الأصوات: $audioCount\n'
              'الخطوط: $fontCount\n'
              'الشيدرات: $shaderCount';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(title: const Text('تصدير مشروع Unity مرتّب')),
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FilledButton.icon(
                onPressed: _running ? null : _runExport,
                icon: const Icon(Icons.drive_folder_upload_rounded),
                label: Text(_running ? 'جاري التصدير...' : 'ابدأ التصدير التلقائي'),
              ),
              const SizedBox(height: 16),
              if (_running) const LinearProgressIndicator(),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFF151C2C),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  _log,
                  style: const TextStyle(fontSize: 13, height: 1.6, color: Colors.white70),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
