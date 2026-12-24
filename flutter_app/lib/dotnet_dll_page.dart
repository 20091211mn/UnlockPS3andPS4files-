import 'dart:io';

import 'package:flutter/material.dart';

import 'dotnet_dll_inspector.dart';

class DotNetDllPage extends StatefulWidget {
  final String filePath;

  const DotNetDllPage({super.key, required this.filePath});

  @override
  State<DotNetDllPage> createState() => _DotNetDllPageState();
}

class _DotNetDllPageState extends State<DotNetDllPage> {
  DotNetAssemblyInfo? _info;
  bool _loading = true;
  String? _error;
  String _search = '';

  String get _fileName => widget.filePath.split(Platform.pathSeparator).last.split('/').last;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final info = await DotNetDllInspector.parse(widget.filePath);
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

  @override
  Widget build(BuildContext context) {
    final info = _info;
    final q = _search.trim().toLowerCase();
    final types = (info?.types ?? const <DotNetTypeInfo>[]).where((t) {
      if (t.name == '<Module>') return false;
      if (q.isEmpty) return true;
      if (t.fullName.toLowerCase().contains(q)) return true;
      return t.methods.any((m) => m.toLowerCase().contains(q));
    }).toList();

    final totalMethods = (info?.types ?? const <DotNetTypeInfo>[])
        .fold<int>(0, (sum, t) => sum + t.methods.length);

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: Text(_fileName, overflow: TextOverflow.ellipsis),
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text('تعذر قراءة ملف DLL:\n$_error', textAlign: TextAlign.center),
                    ),
                  )
                : Column(
                    children: [
                      Container(
                        margin: const EdgeInsets.all(12),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFF151C2C),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              'إصدار .NET: ${info!.runtimeVersion}',
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'الكلاسات: ${info.types.length} • الدوال: $totalMethods',
                              style: const TextStyle(color: Colors.white70, fontSize: 12),
                            ),
                            const SizedBox(height: 10),
                            TextField(
                              onChanged: (v) => setState(() => _search = v),
                              decoration: InputDecoration(
                                hintText: 'ابحث باسم الكلاس أو الدالة...',
                                prefixIcon: const Icon(Icons.search_rounded),
                                isDense: true,
                                filled: true,
                                fillColor: const Color(0xFF0E1420),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: types.isEmpty
                            ? const Center(child: Text('لا توجد نتائج مطابقة'))
                            : ListView.separated(
                                padding: const EdgeInsets.fromLTRB(12, 0, 12, 20),
                                itemCount: types.length,
                                separatorBuilder: (_, __) => const SizedBox(height: 6),
                                itemBuilder: (_, i) {
                                  final t = types[i];
                                  return Material(
                                    color: const Color(0xFF151C2C),
                                    borderRadius: BorderRadius.circular(12),
                                    child: ExpansionTile(
                                      leading: const Icon(Icons.code_rounded, color: Color(0xFF38BDF8)),
                                      title: Directionality(
                                        textDirection: TextDirection.ltr,
                                        child: Text(
                                          t.fullName,
                                          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      subtitle: Text(
                                        'عدد الدوال: ${t.methods.length}',
                                        style: const TextStyle(fontSize: 11, color: Colors.white60),
                                      ),
                                      children: [
                                        for (final m in t.methods)
                                          Padding(
                                            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
                                            child: Directionality(
                                              textDirection: TextDirection.ltr,
                                              child: Row(
                                                children: [
                                                  const Icon(Icons.subdirectory_arrow_right_rounded,
                                                      size: 16, color: Color(0xFF10B981)),
                                                  const SizedBox(width: 6),
                                                  Expanded(
                                                    child: Text(
                                                      '$m()',
                                                      style: const TextStyle(
                                                        fontFamily: 'monospace',
                                                        fontSize: 12,
                                                        color: Colors.white70,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        const SizedBox(height: 8),
                                      ],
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
