import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import 'app_settings.dart';
import 'preview_page.dart';
import 'unity_assets.dart';

class UnityInspectorPage extends StatefulWidget {
  final String filePath;
  final String fileName;
  final AppSettings settings;

  const UnityInspectorPage({
    super.key,
    required this.filePath,
    required this.fileName,
    required this.settings,
  });

  @override
  State<UnityInspectorPage> createState() => _UnityInspectorPageState();
}

class _UnityInspectorPageState extends State<UnityInspectorPage> {
  UnityAssetsInfo? _info;
  String? _error;
  bool _loading = true;
  String _selectedType = 'ALL';
  String _search = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final info = await UnityAssetsParser.parse(widget.filePath);
      if (!mounted) return;
      setState(() {
        _info = info;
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

  String _fmt(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  IconData _iconForClass(int classId) {
    switch (classId) {
      case 28:
      case 213:
        return Icons.image_rounded;
      case 83:
        return Icons.audiotrack_rounded;
      case 43:
        return Icons.view_in_ar_rounded;
      case 49:
        return Icons.description_rounded;
      case 48:
        return Icons.auto_awesome_rounded;
      case 128:
        return Icons.font_download_rounded;
      case 21:
        return Icons.palette_rounded;
      case 114:
      case 115:
        return Icons.code_rounded;
      default:
        return Icons.widgets_rounded;
    }
  }

  Color _colorForClass(int classId) {
    switch (classId) {
      case 28:
      case 213:
        return const Color(0xFF10B981);
      case 83:
        return const Color(0xFFF59E0B);
      case 43:
        return const Color(0xFFA855F7);
      case 49:
        return const Color(0xFF38BDF8);
      case 48:
        return const Color(0xFFF97316);
      case 128:
        return const Color(0xFFEC4899);
      case 21:
        return const Color(0xFF06B6D4);
      case 114:
      case 115:
        return const Color(0xFF6366F1);
      default:
        return const Color(0xFF94A3B8);
    }
  }

  String _safeFileName(UnityObjectEntry obj) {
    final base = obj.displayName.replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '_');
    return '$base${obj.suggestedExt}';
  }

  Future<void> _previewObject(UnityObjectEntry obj) async {
    final data = await UnityAssetsParser.readObjectBytes(widget.filePath, obj, maxBytes: 65536);
    final dir = await getTemporaryDirectory();
    final f = File('${dir.path}/${_safeFileName(obj)}');
    await f.writeAsBytes(data);
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => FilePreviewPage(file: f)),
    );
  }

  Future<void> _exportObject(UnityObjectEntry obj) async {
    final s = widget.settings;
    try {
      final data = await UnityAssetsParser.readObjectBytes(widget.filePath, obj);
      final name = _safeFileName(obj);
      final saved = await FilePicker.platform.saveFile(
        dialogTitle: s.tr('Save $name anywhere', 'حفظ $name في أي مكان'),
        fileName: name,
        bytes: data,
      );
      if (!mounted) return;
      if (saved != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(s.tr('Saved $name', 'تم حفظ $name بنجاح'))),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${s.tr('Error', 'خطأ')}: $e')),
      );
    }
  }

  void _showObjectActions(UnityObjectEntry obj) {
    final s = widget.settings;
    final c = _colorForClass(obj.classId);
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF131C31),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => Directionality(
        textDirection: s.isArabic ? TextDirection.rtl : TextDirection.ltr,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(_iconForClass(obj.classId), color: c, size: 28),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          obj.displayName,
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          '${s.isArabic ? obj.arabicType : obj.typeName}  •  ID: ${obj.pathId}  •  ${_fmt(obj.byteSize)}',
                          style: TextStyle(color: Colors.blueGrey.shade200, fontSize: 12.5),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    _exportObject(obj);
                  },
                  icon: const Icon(Icons.drive_file_move_rounded),
                  label: Text(s.tr('Save / Move Anywhere on Phone', 'نقل / حفظ في أي مكان في الهاتف')),
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    _previewObject(obj);
                  },
                  icon: const Icon(Icons.visibility_rounded),
                  label: Text(s.tr('Preview Content (Text / Hex)', 'معاينة المحتوى (نص / Hex)')),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.settings;
    final info = _info;

    final filtered = (info?.objects ?? []).where((o) {
      final matchType = _selectedType == 'ALL' || o.typeName == _selectedType;
      final q = _search.trim().toLowerCase();
      final matchQ = q.isEmpty ||
          o.displayName.toLowerCase().contains(q) ||
          o.typeName.toLowerCase().contains(q) ||
          o.pathId.toString().contains(q);
      return matchType && matchQ;
    }).toList();

    return Directionality(
      textDirection: s.isArabic ? TextDirection.rtl : TextDirection.ltr,
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: const Color(0xFF0F172A),
          title: Text(widget.fileName, overflow: TextOverflow.ellipsis),
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: SelectableText(
                        '${s.tr('Parse failed', 'فشل قراءة الملف')}:\n$_error',
                        style: const TextStyle(color: Colors.redAccent),
                      ),
                    ),
                  )
                : Column(
                    children: [
                      Card(
                        margin: const EdgeInsets.all(12),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${s.tr('Unity Version', 'إصدار Unity')}: ${info!.unityVersion}',
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${s.tr('Format', 'الصيغة')}: v${info.formatVersion}  •  ${info.isBigEndian ? 'Big-Endian (PS3)' : 'Little-Endian'}',
                                style: TextStyle(color: Colors.blueGrey.shade200, fontSize: 12.5),
                              ),
                              Text(
                                '${s.tr('Total Objects', 'إجمالي العناصر')}: ${info.objects.length}',
                                style: TextStyle(color: Colors.blueGrey.shade200, fontSize: 12.5),
                              ),
                              const SizedBox(height: 10),
                              TextField(
                                decoration: InputDecoration(
                                  isDense: true,
                                  prefixIcon: const Icon(Icons.search_rounded),
                                  hintText: s.tr('Search name, type or PathID...', 'ابحث بالاسم الحقيقي أو النوع أو ID...'),
                                  border: const OutlineInputBorder(),
                                ),
                                onChanged: (v) => setState(() => _search = v),
                              ),
                              const SizedBox(height: 8),
                              SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: Row(
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 4),
                                      child: ChoiceChip(
                                        label: Text(s.tr('ALL', 'الكل')),
                                        selected: _selectedType == 'ALL',
                                        onSelected: (_) => setState(() => _selectedType = 'ALL'),
                                      ),
                                    ),
                                    ...info.countsByType.entries.map(
                                      (e) => Padding(
                                        padding: const EdgeInsets.symmetric(horizontal: 4),
                                        child: ChoiceChip(
                                          label: Text('${e.key} (${e.value})'),
                                          selected: _selectedType == e.key,
                                          onSelected: (_) => setState(() => _selectedType = e.key),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Expanded(
                        child: ListView.builder(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          itemCount: filtered.length,
                          itemBuilder: (ctx, i) {
                            final o = filtered[i];
                            final color = _colorForClass(o.classId);
                            return Card(
                              margin: const EdgeInsets.only(bottom: 8),
                              child: ListTile(
                                leading: Icon(_iconForClass(o.classId), color: color),
                                title: Text(
                                  o.displayName,
                                  style: const TextStyle(fontWeight: FontWeight.w600),
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: Text(
                                  '${s.isArabic ? o.arabicType : o.typeName}  •  ID: ${o.pathId}  •  ${_fmt(o.byteSize)}',
                                  style: const TextStyle(fontSize: 12),
                                ),
                                onTap: () => _showObjectActions(o),
                                trailing: IconButton(
                                  tooltip: s.tr('Save to phone', 'نقل / حفظ في الهاتف'),
                                  icon: const Icon(Icons.save_alt_rounded),
                                  onPressed: () => _exportObject(o),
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
