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

  Future<void> _previewObject(UnityObjectEntry obj) async {
    final data = await UnityAssetsParser.readObjectBytes(widget.filePath, obj, maxBytes: 65536);
    final dir = await getTemporaryDirectory();
    final f = File('${dir.path}/${obj.typeName}_${obj.pathId}.bin');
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
      final name = '${obj.typeName}_${obj.pathId}.bin';
      final saved = await FilePicker.platform.saveFile(
        dialogTitle: s.tr('Save $name', 'حفظ $name'),
        fileName: name,
        bytes: data,
      );
      if (!mounted) return;
      if (saved != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(s.tr('Saved $name', 'تم حفظ $name'))),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${s.tr('Error', 'خطأ')}: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.settings;
    final info = _info;

    final filtered = (info?.objects ?? []).where((o) {
      final matchType = _selectedType == 'ALL' || o.typeName == _selectedType;
      final q = _search.trim().toLowerCase();
      final matchQ = q.isEmpty ||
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
                                  hintText: s.tr('Search type or PathID...', 'ابحث بالنوع أو PathID...'),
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
                                      padding: const EdgeInsets.only(right: 6, left: 6),
                                      child: ChoiceChip(
                                        label: Text(s.tr('ALL', 'الكل')),
                                        selected: _selectedType == 'ALL',
                                        onSelected: (_) => setState(() => _selectedType = 'ALL'),
                                      ),
                                    ),
                                    ...info.countsByType.entries.map(
                                      (e) => Padding(
                                        padding: const EdgeInsets.only(right: 6, left: 6),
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
                            return Card(
                              margin: const EdgeInsets.only(bottom: 8),
                              child: ListTile(
                                leading: const Icon(Icons.widgets_rounded, color: Color(0xFF38BDF8)),
                                title: Text(o.typeName, style: const TextStyle(fontWeight: FontWeight.w600)),
                                subtitle: Text(
                                  'ID: ${o.pathId}  •  ${_fmt(o.byteSize)}',
                                  style: const TextStyle(fontSize: 12),
                                ),
                                onTap: () => _previewObject(o),
                                trailing: IconButton(
                                  tooltip: s.tr('Save to phone', 'حفظ إلى الهاتف'),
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
