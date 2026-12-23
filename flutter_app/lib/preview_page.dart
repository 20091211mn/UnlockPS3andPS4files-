import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

class FilePreviewPage extends StatefulWidget {
  final File file;

  const FilePreviewPage({super.key, required this.file});

  @override
  State<FilePreviewPage> createState() => _FilePreviewPageState();
}

class _FilePreviewPageState extends State<FilePreviewPage> {
  static const _imageExts = {'.png', '.jpg', '.jpeg', '.webp', '.gif', '.bmp'};
  static const _textExts = {
    '.txt', '.xml', '.json', '.ini', '.cfg', '.log', '.md', '.csv',
    '.lua', '.py', '.c', '.cpp', '.h', '.cs', '.js', '.yaml', '.yml',
    '.shader', '.glsl', '.hlsl', '.fx', '.s', '.sh',
  };

  bool _loading = true;
  String _mode = 'hex';
  String _content = '';
  int _size = 0;

  String get _fileName {
    final parts = widget.file.path.split(Platform.pathSeparator);
    return parts.isEmpty ? widget.file.path : parts.last;
  }

  String get _ext {
    final name = _fileName.toLowerCase();
    final idx = name.lastIndexOf('.');
    return idx >= 0 ? name.substring(idx) : '';
  }

  @override
  void initState() {
    super.initState();
    _loadPreview();
  }

  Future<void> _loadPreview() async {
    _size = await widget.file.length();
    if (_imageExts.contains(_ext)) {
      setState(() {
        _mode = 'image';
        _loading = false;
      });
      return;
    }

    if (_textExts.contains(_ext) && _size <= 2 * 1024 * 1024) {
      final bytes = await widget.file.readAsBytes();
      setState(() {
        _mode = 'text';
        _content = utf8.decode(bytes, allowMalformed: true);
        _loading = false;
      });
      return;
    }

    final raf = await widget.file.open();
    final sample = await raf.read(4096);
    await raf.close();
    setState(() {
      _mode = 'hex';
      _content = _formatHex(sample);
      _loading = false;
    });
  }

  String _formatHex(Uint8List data) {
    final sb = StringBuffer();
    for (int i = 0; i < data.length; i += 16) {
      final end = (i + 16 < data.length) ? i + 16 : data.length;
      final slice = data.sublist(i, end);
      sb.write(i.toRadixString(16).padLeft(6, '0').toUpperCase());
      sb.write('  ');
      for (int j = 0; j < 16; j++) {
        if (j < slice.length) {
          sb.write(slice[j].toRadixString(16).padLeft(2, '0').toUpperCase());
        } else {
          sb.write('  ');
        }
        sb.write(' ');
      }
      sb.write(' ');
      for (final b in slice) {
        sb.write((b >= 32 && b <= 126) ? String.fromCharCode(b) : '.');
      }
      sb.writeln();
    }
    if (_size > data.length) {
      sb.writeln('\n... showing first ${data.length} of$_size bytes ...');
    }
    return sb.toString();
  }

  Future<void> _saveToPhone() async {
    try {
      final bytes = await widget.file.readAsBytes();
      final saved = await FilePicker.platform.saveFile(
        dialogTitle: 'Save $_fileName',
        fileName: _fileName,
        bytes: bytes,
      );
      if (!mounted) return;
      if (saved != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Saved $_fileName')),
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
        title: Text(_fileName, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'Save to phone',
            icon: const Icon(Icons.save_alt_rounded),
            onPressed: _saveToPhone,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _mode == 'image'
              ? Container(
                  color: Colors.black,
                  child: InteractiveViewer(
                    minScale: 0.5,
                    maxScale: 6.0,
                    child: Center(
                      child: Image.file(
                        widget.file,
                        errorBuilder: (_, e, __) => Text(
                          'Could not render image: $e',
                          style: const TextStyle(color: Colors.redAccent),
                        ),
                      ),
                    ),
                  ),
                )
              : SingleChildScrollView(
                  padding: const EdgeInsets.all(14),
                  child: SelectableText(
                    _content,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12.5,
                      height: 1.4,
                    ),
                  ),
                ),
    );
  }
}
