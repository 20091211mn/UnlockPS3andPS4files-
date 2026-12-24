import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

class _ReportItem {
  final String label;
  final int count;
  final int totalBytes;
  final String status;
  final String note;

  _ReportItem(this.label, this.count, this.totalBytes, this.status, this.note);
}

class PortingReportPage extends StatefulWidget {
  const PortingReportPage({super.key});

  @override
  State<PortingReportPage> createState() => _PortingReportPageState();
}

class _PortingReportPageState extends State<PortingReportPage> {
  String? _folderPath;
  bool _scanning = false;
  int _totalFiles = 0;
  int _totalBytes = 0;
  List<_ReportItem> _items = const [];

  String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  Future<void> _pickAndScan() async {
    final dirPath = await FilePicker.platform.getDirectoryPath(
      dialogTitle: 'اختر مجلد اللعبة للفحص (PS3 → PS4)',
    );
    if (dirPath == null) return;

    setState(() {
      _folderPath = dirPath;
      _scanning = true;
      _items = const [];
    });

    final buckets = <String, List<int>>{};
    int fileCount = 0;
    int allBytes = 0;

    void add(String key, int size) {
      final entry = buckets.putIfAbsent(key, () => [0, 0]);
      entry[0]++;
      entry[1] += size;
    }

    try {
      final dir = Directory(dirPath);
      await for (final entity in dir.list(recursive: true, followLinks: false)) {
        if (entity is! File) continue;
        fileCount++;
        final stat = await entity.stat();
        final size = stat.size;
        allBytes += size;
        final name = entity.path.split(Platform.pathSeparator).last.toLowerCase();

        if (name.endsWith('.assets') || name.endsWith('.sharedassets') || name.endsWith('.ress')) {
          add('unity_assets', size);
        } else if (name.endsWith('.dll')) {
          add('dll', size);
        } else if (name.endsWith('.pkg')) {
          add('pkg', size);
        } else if (name.endsWith('.psarc')) {
          add('psarc', size);
        } else if (name == 'param.sfo' || name.endsWith('.sfo')) {
          add('sfo', size);
        } else if (name.endsWith('.elf') || name.endsWith('.self') || name.endsWith('.sprx') || name == 'eboot.bin') {
          add('binary', size);
        } else if (name.endsWith('.gtf')) {
          add('gtf', size);
        } else if (name.endsWith('.vag') || name.endsWith('.fsb') || name.endsWith('.ogg') || name.endsWith('.wav')) {
          add('audio', size);
        } else if (name.endsWith('.png') || name.endsWith('.jpg') || name.endsWith('.dds')) {
          add('textures', size);
        } else {
          add('other', size);
        }
      }
    } catch (_) {}

    final specs = <String, List<String>>{
      'unity_assets': ['ملفات Unity (.assets)', 'يحتاج إعادة بناء', 'حوّل البيانات من Big-Endian (PS3) إلى Little-Endian (PS4) أو استخرج الصور/المجسمات'],
      'dll': ['سكربتات .NET (.dll)', 'متوافق غالباً', 'يمكن فحص الكلاسات والدوال مباشرة وإعادة تجميعها مع مشروع Unity لـ PS4'],
      'pkg': ['حزم PS3 (.pkg)', 'يتطلب فك الحزمة', 'الحزم النهائية (0x8000) مشفّرة؛ استخدم ملفات مفكوكة أو حزم Debug'],
      'psarc': ['أرشيفات (.psarc)', 'جاهز للاستخراج', 'استخرج المحتويات داخل التطبيق ثم حوّل الأصول المطلوبة'],
      'sfo': ['ملفات PARAM.SFO', 'يحتاج تحديث', 'أنشئ param.sfo خاص بحزمة PS4 (Title ID / SDK / الصلاحيات)'],
      'binary': ['ملفات تنفيذية (ELF/SELF/SPRX)', 'إعادة بناء كاملة', 'معالج PS3 (PowerPC) مختلف عن PS4 (x86-64) — يلزم إعادة البناء من المصدر'],
      'gtf': ['صور PS3 (.gtf)', 'يحتاج تحويل', 'حوّلها إلى PNG ثم GNF المتوافق مع PS4'],
      'audio': ['ملفات صوتية', 'يحتاج مراجعة', 'صيغ VAG/FSB تحتاج تحويل إلى OGG أو WAV أو ATRAC9'],
      'textures': ['صور جاهزة (PNG/JPG/DDS)', 'جاهز للنقل', 'يمكن إعادة استخدامها مباشرة في مشروع PS4'],
      'other': ['ملفات أخرى', 'فحص يدوي', 'راجع الامتدادات غير المعروفة يدوياً'],
    };

    final items = <_ReportItem>[];
    for (final e in buckets.entries) {
      final s = specs[e.key]!;
      items.add(_ReportItem(s[0], e.value[0], e.value[1], s[1], s[2]));
    }
    items.sort((a, b) => b.totalBytes.compareTo(a.totalBytes));

    if (!mounted) return;
    setState(() {
      _scanning = false;
      _totalFiles = fileCount;
      _totalBytes = allBytes;
      _items = items;
    });
  }

  Future<void> _saveReportTxt() async {
    final sb = StringBuffer();
    sb.writeln('PS3 -> PS4 Porting Readiness Report');
    sb.writeln('Folder: $_folderPath');
    sb.writeln('Total files: $_totalFiles');
    sb.writeln('Total size: ${_formatSize(_totalBytes)}');
    sb.writeln('');
    for (final item in _items) {
      sb.writeln('- ${item.label}: ${item.count} files (${_formatSize(item.totalBytes)}) | ${item.status}');
      sb.writeln('  Note: ${item.note}');
    }
    final bytes = Uint8List.fromList(utf8.encode(sb.toString()));
    final path = await FilePicker.platform.saveFile(
      dialogTitle: 'حفظ تقرير النقل',
      fileName: 'ps3_to_ps4_report.txt',
      bytes: bytes,
    );
    if (!mounted) return;
    if (path != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تم حفظ التقرير: ps3_to_ps4_report.txt')),
      );
    }
  }

  Color _statusColor(String status) {
    if (status.contains('جاهز') || status.contains('متوافق')) return const Color(0xFF10B981);
    if (status.contains('تحويل') || status.contains('بناء')) return const Color(0xFFF59E0B);
    return const Color(0xFFFB7185);
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('تقرير النقل PS3 → PS4'),
          actions: [
            if (_items.isNotEmpty)
              IconButton(
                tooltip: 'حفظ التقرير TXT',
                icon: const Icon(Icons.save_alt_rounded),
                onPressed: _saveReportTxt,
              ),
          ],
        ),
        body: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FilledButton.icon(
                onPressed: _scanning ? null : _pickAndScan,
                icon: const Icon(Icons.folder_open_rounded),
                label: Text(_scanning ? 'جاري الفحص...' : 'اختر مجلد اللعبة للفحص'),
              ),
              const SizedBox(height: 12),
              if (_folderPath != null)
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF151C2C),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'الملفات المفحوصة: $_totalFiles • الحجم الكلي: ${_formatSize(_totalBytes)}',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _folderPath!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, color: Colors.white60),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 10),
              Expanded(
                child: _scanning
                    ? const Center(child: CircularProgressIndicator())
                    : _items.isEmpty
                        ? const Center(
                            child: Text(
                              'اختر مجلد ملفات PS3 لعرض تقرير الجاهزية للنقل إلى PS4.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: Colors.white60),
                            ),
                          )
                        : ListView.separated(
                            itemCount: _items.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 8),
                            itemBuilder: (_, i) {
                              final item = _items[i];
                              final color = _statusColor(item.status);
                              return Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF151C2C),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            '${item.label} (${item.count})',
                                            style: const TextStyle(fontWeight: FontWeight.bold),
                                          ),
                                        ),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                          decoration: BoxDecoration(
                                            color: color.withValues(alpha: 0.16),
                                            borderRadius: BorderRadius.circular(20),
                                          ),
                                          child: Text(
                                            item.status,
                                            style: TextStyle(color: color, fontSize: 11),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      'الحجم: ${_formatSize(item.totalBytes)}',
                                      style: const TextStyle(fontSize: 12, color: Colors.white70),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      item.note,
                                      style: const TextStyle(fontSize: 12, color: Colors.white60),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
