import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'preview_page.dart';

class PackageBrowserPage extends StatefulWidget {
  final Directory rootDir;
  final String title;

  const PackageBrowserPage({
    super.key,
    required this.rootDir,
    this.title = 'Extracted Files',
  });

  @override
  State<PackageBrowserPage> createState() => _PackageBrowserPageState();
}

class _PackageBrowserPageState extends State<PackageBrowserPage> {
  late Directory _currentDir;
  List<FileSystemEntity> _entries = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _currentDir = widget.rootDir;
    _loadDir();
  }

  Future<void> _loadDir() async {
    setState(() => _loading = true);
    if (!await _currentDir.exists()) {
      await _currentDir.create(recursive: true);
    }
    final list = await _currentDir.list().toList();
    list.sort((a, b) {
      final aDir = a is Directory;
      final bDir = b is Directory;
      if (aDir != bDir) return aDir ? -1 : 1;
      return a.path.toLowerCase().compareTo(b.path.toLowerCase());
    });
    setState(() {
      _entries = list;
      _loading = false;
    });
  }

  String _nameOf(FileSystemEntity e) {
    final parts = e.path.split(Platform.pathSeparator);
    return parts.isEmpty ? e.path : parts.last;
  }

  String _relativePath() {
    final root = widget.rootDir.path;
    final cur = _currentDir.path;
    if (cur == root) return '/';
    return cur.startsWith(root) ? cur.substring(root.length) : cur;
  }

  bool get _canGoUp => _currentDir.path != widget.rootDir.path;

  String _fmt(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  IconData _iconForFile(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.gif') ||
        lower.endsWith('.bmp')) {
      return Icons.image_rounded;
    }
    if (lower.endsWith('.txt') ||
        lower.endsWith('.xml') ||
        lower.endsWith('.json') ||
        lower.endsWith('.ini') ||
        lower.endsWith('.cfg')) {
      return Icons.description_rounded;
    }
    return Icons.insert_drive_file_rounded;
  }

  Future<void> _createFolder() async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New Folder'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Folder name'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Create'),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    final clean = name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    await Directory('${_currentDir.path}/$clean').create(recursive: true);
    await _loadDir();
  }

  Future<void> _deleteEntity(FileSystemEntity entity) async {
    final name = _nameOf(entity);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete $name?'),
        content: const Text('This removes it from the in-app folder.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await entity.delete(recursive: true);
    await _loadDir();
  }

  Future<void> _exportFile(File file) async {
    final fileName = _nameOf(file);
    try {
      final bytes = await file.readAsBytes();
      final savedPath = await FilePicker.platform.saveFile(
        dialogTitle: 'Save $fileName to phone',
        fileName: fileName,
        bytes: bytes,
      );
      if (!mounted) return;
      if (savedPath != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Saved $fileName')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Save failed: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F172A),
        title: Text(widget.title, style: const TextStyle(fontWeight: FontWeight.bold)),
        actions: [
          IconButton(
            tooltip: 'New Folder',
            icon: const Icon(Icons.create_new_folder_rounded),
            onPressed: _createFolder,
          ),
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _loadDir,
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            color: const Color(0xFF131C31),
            child: Row(
              children: [
                if (_canGoUp)
                  IconButton(
                    icon: const Icon(Icons.arrow_upward_rounded, size: 20),
                    onPressed: () {
                      _currentDir = _currentDir.parent;
                      _loadDir();
                    },
                  ),
                Expanded(
                  child: Text(
                    _relativePath(),
                    style: const TextStyle(fontSize: 13, fontFamily: 'monospace'),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _entries.isEmpty
                    ? Center(
                        child: Text(
                          'Empty folder. Extract a Debug PKG or PSARC archive.',
                          style: TextStyle(color: Colors.blueGrey.shade200),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.all(12),
                        itemCount: _entries.length,
                        itemBuilder: (ctx, i) {
                          final entity = _entries[i];
                          final name = _nameOf(entity);
                          if (entity is Directory) {
                            return Card(
                              margin: const EdgeInsets.only(bottom: 8),
                              child: ListTile(
                                leading: const Icon(Icons.folder_rounded,
                                    color: Color(0xFFF59E0B)),
                                title: Text(name),
                                subtitle: const Text('Folder', style: TextStyle(fontSize: 12)),
                                trailing: IconButton(
                                  icon: const Icon(Icons.delete_outline_rounded, size: 20),
                                  onPressed: () => _deleteEntity(entity),
                                ),
                                onTap: () {
                                  _currentDir = entity;
                                  _loadDir();
                                },
                              ),
                            );
                          }
                          final file = entity as File;
                          final size = file.existsSync() ? file.lengthSync() : 0;
                          return Card(
                            margin: const EdgeInsets.only(bottom: 8),
                            child: ListTile(
                              leading: Icon(_iconForFile(name), color: const Color(0xFF38BDF8)),
                              title: Text(name, overflow: TextOverflow.ellipsis),
                              subtitle: Text(
                                '${_fmt(size)}  •  Tap to preview',
                                style: const TextStyle(fontSize: 12),
                              ),
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => FilePreviewPage(file: file),
                                ),
                              ),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    tooltip: 'Save to phone',
                                    icon: const Icon(Icons.save_alt_rounded, size: 20),
                                    onPressed: () => _exportFile(file),
                                  ),
                                  IconButton(
                                    tooltip: 'Delete',
                                    icon: const Icon(Icons.delete_outline_rounded, size: 20),
                                    onPressed: () => _deleteEntity(entity),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}
