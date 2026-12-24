import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'dotnet_dll_inspector.dart';
import 'dotnet_dll_page.dart';
import 'unity_assets.dart';
import 'unity_inspector_page.dart';

class _SearchHit {
  final String filePath;
  final String fileName;
  final String title;
  final String subtitle;
  final bool isDll;

  _SearchHit({
    required this.filePath,
    required this.fileName,
    required this.title,
    required this.subtitle,
    required this.isDll,
  });
}

class CrossFileSearchPage extends StatefulWidget {
  const CrossFileSearchPage({super.key});

  @override
  State<CrossFileSearchPage> createState() => _CrossFileSearchPageState();
}

class _CrossFileSearchPageState extends State<CrossFileSearchPage> {
  String? _folderPath;
  bool _indexing = false;
  String _status = '';
  String _query = '';
  final List<_SearchHit> _all = [];

  Future<void> _pickAndIndex() async {
    final dirPath = await FilePicker.platform.getDirectoryPath(
      dialogTitle: 'اختر مجلد اللعبة الكامل للبحث الشامل',
    );
    if (dirPath == null) return;

    setState(() {
      _folderPath = dirPath;
      _indexing = true;
      _status = 'جاري فهرسة الملفات...';
      _all.clear();
    });

    try {
      final dir = Directory(dirPath);
      final files = <File>[];
      await for (final e in dir.list(recursive: true, followLinks: false)) {
        if (e is File) files.add(e);
      }

      for (int i = 0; i < files.length; i++) {
        final f = files[i];
        final name = f.path.split(Platform.pathSeparator).last;
        final low = name.toLowerCase();
        if (mounted) {
          setState(() => _status = 'فحص ${i + 1} / ${files.length}: $name');
        }

        if (low.endsWith('.assets') || low.endsWith('.sharedassets')) {
          try {
            final info = await UnityAssetsParser.parse(f.path);
            for (final o in info.objects) {
              _all.add(
                _SearchHit(
                  filePath: f.path,
                  fileName: name,
                  title: o.displayName,
                  subtitle: '${o.arabicType} • ID: ${o.pathId} • $name',
                  isDll: false,
                ),
              );
            }
          } catch (_) {}
        } else if (low.endsWith('.dll')) {
          try {
            final asm = await DotNetDllInspector.parse(f.path);
            for (final t in asm.types) {
              if (t.name == '<Module>') continue;
              _all.add(
                _SearchHit(
                  filePath: f.path,
                  fileName: name,
                  title: t.fullName,
                  subtitle: 'كلاس C# • ${t.methods.length} دالة • $name',
                  isDll: true,
                ),
              );
            }
          } catch (_) {}
        }
      }
    } catch (_) {}

    if (!mounted) return;
    setState(() {
      _indexing = false;
      _status = 'تم فهرسة ${_all.length} عنصر من كل ملفات المجلد.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final hits = q.isEmpty
        ? _all.take(200).toList()
        : _all
            .where((h) =>
                h.title.toLowerCase().contains(q) ||
                h.subtitle.toLowerCase().contains(q))
            .take(300)
            .toList();

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(title: const Text('البحث الشامل في اللعبة')),
        body: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FilledButton.icon(
                onPressed: _indexing ? null : _pickAndIndex,
                icon: const Icon(Icons.folder_copy_rounded),
                label: Text(_indexing ? 'جاري الفهرسة...' : 'اختر مجلد اللعبة (مثل granny_dec)'),
              ),
              if (_status.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(_status, style: const TextStyle(fontSize: 12, color: Colors.white70)),
              ],
              if (_all.isNotEmpty) ...[
                const SizedBox(height: 10),
                TextField(
                  onChanged: (v) => setState(() => _query = v),
                  decoration: InputDecoration(
                    hintText: 'ابحث مثل: Granny أو Door أو Blood...',
                    prefixIcon: const Icon(Icons.search_rounded),
                    isDense: true,
                    filled: true,
                    fillColor: const Color(0xFF151C2C),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ],
              const SizedBox(height: 10),
              Expanded(
                child: _indexing
                    ? const Center(child: CircularProgressIndicator())
                    : hits.isEmpty
                        ? Center(
                            child: Text(
                              _folderPath == null
                                  ? 'اختر مجلد اللعبة لبدء البحث عبر جميع الملفات.'
                                  : 'لا توجد نتائج مطابقة.',
                              style: const TextStyle(color: Colors.white60),
                            ),
                          )
                        : ListView.separated(
                            itemCount: hits.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 6),
                            itemBuilder: (_, i) {
                              final h = hits[i];
                              return Material(
                                color: const Color(0xFF151C2C),
                                borderRadius: BorderRadius.circular(12),
                                child: ListTile(
                                  leading: Icon(
                                    h.isDll ? Icons.code_rounded : Icons.inventory_2_rounded,
                                    color: h.isDll ? const Color(0xFF38BDF8) : const Color(0xFF10B981),
                                  ),
                                  title: Text(h.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                                  subtitle: Text(h.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
                                  onTap: () {
                                    Navigator.of(context).push(
                                      MaterialPageRoute<void>(
                                        builder: (_) => h.isDll
                                            ? DotNetDllPage(filePath: h.filePath)
                                            : UnityInspectorPage(filePath: h.filePath),
                                      ),
                                    );
                                  },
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
