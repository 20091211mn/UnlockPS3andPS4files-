import 'dotnet_dll_page.dart';
import 'porting_report_page.dart';
import 'controller_test_page.dart';
import 'unity_inspector_page.dart';
import 'unity_assets.dart';
import 'settings_page.dart';
import 'app_settings.dart';
import 'cloud_unity_page.dart';
import 'app_updater.dart';
import 'psarc.dart';
import 'browser_page.dart';
import 'ps3_pkg.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

const String kRepo = '20091211mn/UnlockPS3andPS4files-';
const String kBranch = 'main';
const String kRawBase = 'https://raw.githubusercontent.com/$kRepo/$kBranch';

const String kDefaultRulesJson = '''
{
  "version": "1.0.0",
  "rules": [
    {"id":"param_sfo","name":"PARAM.SFO Metadata","platform":"PS3/PS4","magic_hex":"00505346","parser":"sfo","note":"Contains title ID, app version, category, and system parameters."},
    {"id":"elf","name":"ELF Executable","platform":"PS3/PS4","magic_hex":"7F454C46","parser":"elf","note":"Inspects bitness, endianness, and CPU architecture."},
    {"id":"ps3_self","name":"PS3 SELF / SPRX Container","platform":"PS3","magic_hex":"53434500","parser":"header","note":"Signed PS3 executable/library wrapper (Cell Big-Endian)."},
    {"id":"ps4_self","name":"PS4 SELF / SPRX Container","platform":"PS4","magic_hex":"4F153D1D","parser":"header","note":"Signed PS4 executable/library wrapper (x86-64 Little-Endian)."},
    {"id":"ps3_pkg","name":"PS3 PKG Package","platform":"PS3","magic_hex":"7F504B47","parser":"header","note":"PS3 installable package archive."},
    {"id":"ps4_pkg","name":"PS4 PKG Package","platform":"PS4","magic_hex":"7F434E54","parser":"header","note":"PS4 CNT installable package archive."},
    {"id":"psarc","name":"PSARC Archive","platform":"PS3/PS4","magic_hex":"50534152","parser":"psarc","note":"PlayStation Archive container for game assets."},
    {"id":"gnf","name":"GNF Texture","platform":"PS4","magic_hex":"474E4620","parser":"header","note":"PS4 native GPU texture format."},
    {"id":"dds","name":"DDS Texture","platform":"Shared","magic_hex":"44445320","parser":"header","note":"DirectDraw Surface texture, compatible with conversion pipelines."}
  ]
}
''';

void main() => runApp(const UnlockApp());

class UnlockApp extends StatelessWidget {
  const UnlockApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'PS3/PS4 Porting Lab',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorSchemeSeed: const Color(0xFF3B82F6),
        scaffoldBackgroundColor: const Color(0xFF0B1120),
        cardTheme: CardThemeData(
          color: const Color(0xFF131C31),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        ),
      ),
      home: const HomeScreen(),
    );
  }
}

class FormatRule {
  final String id;
  final String name;
  final String platform;
  final String magicHex;
  final String parser;
  final String note;
  final List<Map<String, dynamic>> fields;

  FormatRule({
    required this.id,
    required this.name,
    required this.platform,
    required this.magicHex,
    required this.parser,
    required this.note,
    this.fields = const [],
  });

  factory FormatRule.fromJson(Map<String, dynamic> j) => FormatRule(
        id: j['id'] ?? '',
        name: j['name'] ?? 'Unknown',
        platform: j['platform'] ?? 'Unknown',
        magicHex: (j['magic_hex'] ?? '').toString().toUpperCase(),
        parser: j['parser'] ?? 'header',
        note: j['note'] ?? '',
        fields: ((j['fields'] ?? []) as List).cast<Map<String, dynamic>>(),
      );
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tab = 0;
  AppSettings _settings = AppSettings();
  String _rulesVersion = '1.0.0';
  String _rulesHash = 'builtin';
  List<FormatRule> _rules = [];
  Map<String, String>? _lastResult;
  String? _pickedName;
  String? _pickedPath;
  bool _isDebugPkg = false;
  bool _isPsarc = false;
  bool _isUnityAssets = false;
  bool _extracting = false;
  String _extractStatus = '';
  bool _checking = false;
  bool _checkingApk = false;
  bool _downloadingApk = false;
  double _apkProgress = 0;
  String _apkStatus = 'Current build: #$kBuildNumber';
  AppUpdateInfo? _availableApk;
  String _updateStatus = 'Using built-in rules. Tap below to check for JSON rule updates.';

  @override
  void initState() {
    super.initState();
    _loadRules().then((_) => _checkUpdates());
  }

  Future<File> _rulesFile() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/format_rules.json');
  }


  Future<void> _initSettings() async {
    final loaded = await AppSettings.load();
    if (!mounted) return;
    setState(() => _settings = loaded);
    if (loaded.autoUpdate) {
      _checkUpdates();
      _checkApkUpdate();
    }
  }

  Future<void> _openSettings() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SettingsPage(
          settings: _settings,
          onChanged: () {
            if (mounted) setState(() {});
          },
        ),
      ),
    );
  }

  Future<void> _loadRules() async {
    String raw = kDefaultRulesJson;
    try {
      final f = await _rulesFile();
      if (await f.exists()) {
        _applyRulesJson(await f.readAsString());
        return;
      }
    } catch (_) {
      // damaged download: fall back to the built-in rules
    }
    _applyRulesJson(raw);
  }

  void _applyRulesJson(String raw) {
    final data = jsonDecode(raw) as Map<String, dynamic>;
    final list = (data['rules'] as List)
        .map((e) => FormatRule.fromJson(e as Map<String, dynamic>))
        .toList();
    final digest = sha256.convert(utf8.encode(raw)).toString();
    setState(() {
      _rulesVersion = (data['version'] ?? '1.0.0').toString();
      _rulesHash = digest.substring(0, 10);
      _rules = list;
    });
  }

  Future<void> _pickAndInspect() async {
    final res = await FilePicker.platform.pickFiles(
      type: FileType.any,
      withReadStream: true,
    );
    if (res == null || res.files.isEmpty) return;

    final file = res.files.first;
    final name = file.name;
    final size = file.size;

    Uint8List header = Uint8List(0);
    if (file.readStream != null) {
      final builder = BytesBuilder(copy: false);
      await for (final chunk in file.readStream!) {
        builder.add(chunk);
        if (builder.length >= 65536) break;
      }
      final all = builder.takeBytes();
      header = all.length > 65536 ? all.sublist(0, 65536) : all;
    } else if (file.path != null) {
      final raf = await File(file.path!).open();
      header = await raf.read(65536);
      await raf.close();
    }

    final magicHex = header.length >= 4
        ? header.sublist(0, 4).map((b) => b.toRadixString(16).padLeft(2, '0')).join().toUpperCase()
        : '';

    FormatRule? matched;
    for (final r in _rules) {
      if (magicHex.startsWith(r.magicHex)) {
        matched = r;
        break;
      }
    }

    final out = <String, String>{
      'File': name,
      'Size': _formatBytes(size),
      'Magic': magicHex.isEmpty ? 'N/A' : magicHex,
    };

    if (matched == null) {
      out['Format'] = 'Unknown / Unrecognized';
      out['Note'] = 'Check for JSON rule updates or add a custom rule.';
    } else {
      out['Format'] = matched.name;
      out['Platform'] = matched.platform;
      if (matched.parser == 'elf' && header.length >= 20) {
        _parseElf(header, out);
      } else if (matched.parser == 'psarc' && header.length >= 16) {
        final bd = ByteData.sublistView(header);
        final maj = bd.getUint16(4, Endian.big);
        final min = bd.getUint16(6, Endian.big);
        final comp = ascii.decode(header.sublist(8, 12), allowInvalid: true);
        out['PSARC Version'] = '$maj.$min';
        out['Compression'] = comp;
      } else if (matched.id == 'ps3_pkg') {
        Ps3Pkg.parseHeader(header, out);
      } else if (matched.parser == 'sfo' && header.length >= 20) {
        _parseSfo(header, out);
      }
      _parseFields(header, matched.fields, out);
      out.putIfAbsent('Porting Note', () => matched!.note);
    }

    setState(() {
      _pickedName = name;
      _pickedPath = file.path;
      _isDebugPkg = Ps3Pkg.isDebugPkg(header);
      _isPsarc = PsarcArchive.isPsarc(header);
      _isUnityAssets = UnityAssetsParser.isAssetsFileName(name);
      _extractStatus = '';
      _lastResult = out;
      _tab = 0;
    });
  }

  // Fields come from the JSON add-on: {"label","offset","length","type"}.
  void _parseFields(Uint8List h, List<Map<String, dynamic>> fields, Map<String, String> out) {
    for (final f in fields) {
      try {
        final off = f['offset'] as int;
        final len = f['length'] as int;
        if (off < 0 || len <= 0 || len > 256 || off + len > h.length) continue;
        final bytes = h.sublist(off, off + len);
        String hex(Iterable<int> b) =>
            b.map((x) => x.toRadixString(16).padLeft(2, '0')).join().toUpperCase();
        final String value;
        switch (f['type']) {
          case 'ascii':
            value = ascii.decode(bytes, allowInvalid: true).split('\u0000').first;
          case 'uint_be':
            value = BigInt.parse(hex(bytes), radix: 16).toString();
          case 'uint_le':
            value = BigInt.parse(hex(bytes.reversed), radix: 16).toString();
          default:
            value = hex(bytes);
        }
        out[f['label'] as String] = value;
      } catch (_) {}
    }
  }

  void _parseElf(Uint8List h, Map<String, String> out) {
    final bitness = h[4] == 2 ? '64-bit' : '32-bit';
    final isLittle = h[5] == 1;
    final bd = ByteData.sublistView(h);
    final machine = bd.getUint16(18, isLittle ? Endian.little : Endian.big);
    final mName = {
      0x14: 'PowerPC (32-bit)',
      0x15: 'PowerPC64 (PS3 Cell PPU)',
      0x3E: 'x86-64 (PS4 AMD Jaguar)',
    }[machine] ?? 'Unknown (0x${machine.toRadixString(16).toUpperCase()})';
    out['Bitness'] = bitness;
    out['Endianness'] = isLittle ? 'Little-Endian' : 'Big-Endian';
    out['CPU'] = mName;
  }

  void _parseSfo(Uint8List data, Map<String, String> out) {
    try {
      final bd = ByteData.sublistView(data);
      final keyTable = bd.getUint32(8, Endian.little);
      final dataTable = bd.getUint32(12, Endian.little);
      final count = bd.getUint32(16, Endian.little);
      for (int i = 0; i < count && i < 20; i++) {
        final off = 20 + i * 16;
        if (off + 16 > data.length) break;
        final kOff = bd.getUint16(off, Endian.little);
        final fmt = bd.getUint16(off + 2, Endian.little);
        final dLen = bd.getUint32(off + 4, Endian.little);
        final dOff = bd.getUint32(off + 12, Endian.little);
        final kStart = keyTable + kOff;
        final kEnd = data.indexOf(0, kStart);
        if (kEnd <= kStart) continue;
        final key = utf8.decode(data.sublist(kStart, kEnd), allowMalformed: true);
        final vStart = dataTable + dOff;
        if (vStart + dLen > data.length) continue;
        if (fmt == 0x0404 && dLen == 4) {
          out[key] = bd.getUint32(vStart, Endian.little).toString();
        } else if (fmt == 0x0204) {
          final slice = data.sublist(vStart, vStart + dLen);
          final zero = slice.indexOf(0);
          out[key] = utf8.decode(zero >= 0 ? slice.sublist(0, zero) : slice, allowMalformed: true);
        }
      }
    } catch (_) {}
  }


  Future<void> _checkApkUpdate() async {
    setState(() {
      _checkingApk = true;
      _apkStatus = 'Checking latest GitHub Release...';
    });
    try {
      final info = await AppUpdater.checkLatest();
      if (info == null) {
        setState(() => _apkStatus = 'No release info found.');
        return;
      }
      if (info.isNewer) {
        setState(() {
          _availableApk = info;
          _apkStatus = 'New version available: v${info.version} (build #${info.buildNumber})';
        });
      } else {
        setState(() {
          _availableApk = null;
          _apkStatus = 'App is up to date (build #$kBuildNumber, latest #${info.buildNumber}).';
        });
      }
    } catch (e) {
      setState(() => _apkStatus = 'APK update check failed: $e');
    } finally {
      if (mounted) setState(() => _checkingApk = false);
    }
  }

  Future<void> _installApkUpdate() async {
    final info = _availableApk;
    if (info == null) return;
    setState(() {
      _downloadingApk = true;
      _apkProgress = 0;
    });
    try {
      final res = await AppUpdater.downloadAndInstall(
        apkUrl: info.apkUrl,
        onProgress: (pct, label) {
          if (mounted) {
            setState(() {
              _apkProgress = pct;
              _apkStatus = label;
            });
          }
        },
      );
      if (res == 'PERMISSION_REQUESTED') {
        setState(() => _apkStatus = 'Allow install permission in Settings, then tap Install again.');
      }
    } catch (e) {
      setState(() => _apkStatus = 'Install failed: $e');
    } finally {
      if (mounted) setState(() => _downloadingApk = false);
    }
  }

  Future<void> _checkUpdates() async {
    setState(() {
      _checking = true;
      _updateStatus = 'Checking rules_manifest.json...';
    });
    try {
      final mResp = await http
          .get(Uri.parse('$kRawBase/rules/rules_manifest.json'))
          .timeout(const Duration(seconds: 15));
      if (mResp.statusCode != 200) {
        setState(() {
          _updateStatus =
              'Update check failed (HTTP ${mResp.statusCode}).';
        });
        return;
      }
      final manifest = jsonDecode(mResp.body) as Map<String, dynamic>;
      final expectedHash = (manifest['sha256'] ?? '').toString();
      final f = await _rulesFile();
      final currentHash = await f.exists()
          ? sha256.convert(utf8.encode(await f.readAsString())).toString()
          : '';

      if (currentHash == expectedHash) {
        setState(() {
          _updateStatus = 'Format rules are already up to date (v${manifest['version']}).';
        });
        return;
      }

      final rPath = manifest['path'] ?? 'rules/format_rules.json';
      final rResp = await http
          .get(Uri.parse('$kRawBase/$rPath'))
          .timeout(const Duration(seconds: 15));
      if (rResp.statusCode != 200) {
        setState(() => _updateStatus = 'Failed to download rules (HTTP ${rResp.statusCode}).');
        return;
      }
      final actualHash = sha256.convert(rResp.bodyBytes).toString();
      if (actualHash != expectedHash) {
        setState(() => _updateStatus = 'Integrity check failed (SHA-256 mismatch).');
        return;
      }

      _applyRulesJson(utf8.decode(rResp.bodyBytes)); // validate before saving
      await f.writeAsBytes(rResp.bodyBytes);
      final kb = ((manifest['size'] ?? rResp.bodyBytes.length) / 1024).toStringAsFixed(2);
      setState(() {
        _updateStatus = 'Updated to v${manifest['version']} ($kb KB). No APK reinstall needed.';
      });
    } catch (e) {
      setState(() => _updateStatus = 'Update failed: $e');
    } finally {
      setState(() => _checking = false);
    }
  }


  Future<Directory> _extractedRoot() async {
    final dir = await getApplicationDocumentsDirectory();
    return Directory('${dir.path}/extracted');
  }

  Future<void> _openBrowser({Directory? dir, String title = 'Extracted Files'}) async {
    final target = dir ?? await _extractedRoot();
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PackageBrowserPage(rootDir: target, title: title),
      ),
    );
  }


  Future<void> _extractCurrentPsarc() async {
    final path = _pickedPath;
    if (path == null) {
      setState(() => _extractStatus = 'Cannot access file path directly from this picker.');
      return;
    }
    setState(() {
      _extracting = true;
      _extractStatus = 'Extracting PSARC archive...';
    });
    try {
      final root = await _extractedRoot();
      final base = (_pickedName ?? 'archive').replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
      final outDir = Directory('${root.path}/$base');
      final count = await PsarcArchive.extract(
        psarcPath: path,
        outputDir: outDir,
        onProgress: (done, total, label) {
          if (mounted) {
            setState(() => _extractStatus = 'Extracting ($done/$total): $label');
          }
        },
      );
      setState(() => _extractStatus = 'Done! Extracted $count file(s).');
      await _openBrowser(dir: outDir, title: base);
    } catch (e) {
      setState(() => _extractStatus = 'PSARC extract failed: $e');
    } finally {
      if (mounted) setState(() => _extracting = false);
    }
  }

  Future<void> _extractCurrentPkg() async {
    final path = _pickedPath;
    if (path == null) {
      setState(() => _extractStatus = 'Cannot access file path directly from this picker.');
      return;
    }
    setState(() {
      _extracting = true;
      _extractStatus = 'Starting extraction...';
    });
    try {
      final root = await _extractedRoot();
      final titleId = (_lastResult?['Title ID'] ?? 'PS3_PKG').replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
      final outDir = Directory('${root.path}/$titleId');
      final count = await Ps3Pkg.extractDebugPkg(
        pkgPath: path,
        outputDir: outDir,
        onProgress: (done, total, label) {
          if (mounted) {
            setState(() => _extractStatus = 'Extracting ($done/$total): $label');
          }
        },
      );
      setState(() => _extractStatus = 'Done! Extracted $count item(s).');
      await _openBrowser(dir: outDir, title: titleId);
    } catch (e) {
      setState(() => _extractStatus = 'Extract failed: $e');
    } finally {
      if (mounted) setState(() => _extracting = false);
    }
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  Widget _badge(String text) {
    Color c = const Color(0xFF3B82F6);
    if (text.contains('PS3') && !text.contains('PS4')) c = const Color(0xFF8B5CF6);
    if (text.contains('PS4') && !text.contains('PS3')) c = const Color(0xFF06B6D4);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: c.withOpacity(0.18),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: c.withOpacity(0.5)),
      ),
      child: Text(text, style: TextStyle(color: c, fontSize: 12, fontWeight: FontWeight.w600)),
    );
  }

  Widget _buildInspectTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_settings.tr('Inspect PS3 / PS4 File', 'فحص ملف PS3 / PS4'),
                    style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
                const SizedBox(height: 6),
                Text(
                  _settings.tr('Uses Android native file picker (SAF) — sees .pkg, .sfo, .elf, .self, .psarc and .assets instantly.', 'يستخدم مدير ملفات أندرويد الأصلي — يرى ملفات .pkg و.sfo و.elf و.psarc و.assets الكبيرة فورًا.'),
                  style: TextStyle(color: Colors.blueGrey.shade200, fontSize: 13),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _pickAndInspect,
                    icon: const Icon(Icons.folder_open_rounded),
                    label: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(_settings.tr('Pick Any File (.pkg / .sfo / .elf)', 'اختر أي ملف (.pkg / .sfo / .elf)')),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => _openBrowser(),
                        icon: const Icon(Icons.folder_copy_rounded, size: 18),
                        label: Text(_settings.tr('Browse Files', 'تصفح الملفات')),
                      ),
                    ),
                    if (_isPsarc) ...[
                      const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton.tonalIcon(
                          onPressed: _extracting ? null : _extractCurrentPsarc,
                          icon: _extracting
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.folder_zip_rounded, size: 18),
                          label: Text(_extracting ? 'Working...' : 'Extract PSARC'),
                        ),
                      ),
                    ],
                    if (_isDebugPkg) ...[
                      const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton.tonalIcon(
                          onPressed: _extracting ? null : _extractCurrentPkg,
                          icon: _extracting
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.unarchive_rounded, size: 18),
                          label: Text(_extracting ? 'Working...' : 'Extract PKG'),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const CloudUnityPage()),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const ControllerTestPage()),
                ),
                icon: const Icon(Icons.sports_esports_rounded),
                label: Text(_settings.tr('Bluetooth Controller Test Lab', 'مختبر التحكم (ذراع بلوتوث)')),
              ),
                    ),
                    icon: const Icon(Icons.cloud_sync_rounded, size: 18),
                    label: Text(_settings.tr('Unity Cloud Extractor (UnityPy + DLL)', 'مستخرج Unity السحابي (UnityPy + DLL)')),
                  ),
                ),
                if (_isUnityAssets && _pickedPath != null) ...[
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => UnityInspectorPage(
                            filePath: _pickedPath!,
                          ),
                        ),
                      ),
                      icon: const Icon(Icons.view_list_rounded, size: 18),
                      label: Text(_settings.tr('Explore Unity .assets Contents', 'استعراض محتويات ملف Unity (.assets)')),
                    ),
                  ),
                ],
                if (_extractStatus.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(_extractStatus, style: TextStyle(color: Colors.blueGrey.shade200, fontSize: 12.5)),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        if (_lastResult != null)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.description_rounded, color: Color(0xFF3B82F6)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _pickedName ?? 'Result',
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (_lastResult!['Platform'] != null) _badge(_lastResult!['Platform']!),
                    ],
                  ),
                  const Divider(height: 24, color: Colors.white12),
                  ..._lastResult!.entries.map(
                    (e) => Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: 118,
                            child: Text(
                              e.key,
                              style: TextStyle(color: Colors.blueGrey.shade300, fontSize: 13),
                            ),
                          ),
                          Expanded(
                            child: SelectableText(
                              e.value,
                              style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildRulesTab() {
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: _rules.length,
      itemBuilder: (ctx, i) {
        final r = _rules[i];
        return Card(
          margin: const EdgeInsets.only(bottom: 10),
          child: ListTile(
            title: Text(r.name, style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('Magic: 0x${r.magicHex}\n${r.note}',
                  style: TextStyle(color: Colors.blueGrey.shade200, fontSize: 12.5)),
            ),
            trailing: _badge(r.platform),
            isThreeLine: true,
          ),
        );
      },
    );
  }

  Widget _buildUpdatesTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_settings.tr('JSON Rule Pack Updates', 'تحديث قواعد JSON'),
                    style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
                const SizedBox(height: 12),
                Text('${_settings.tr('Loaded version', 'الإصدار المحمّل')}: v$_rulesVersion', style: const TextStyle(fontSize: 14)),
                Text('${_settings.tr('Formats active', 'الصيغ المفعّلة')}: ${_rules.length}', style: const TextStyle(fontSize: 14)),
                Text('SHA-256: $_rulesHash...',
                    style: TextStyle(color: Colors.blueGrey.shade300, fontSize: 12.5)),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _checking ? null : _checkUpdates,
                    icon: _checking
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.system_update_alt_rounded),
                    label: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(_checking ? _settings.tr('Checking...', 'جاري التحقق...') : _settings.tr('Check for Updates', 'التحقق من تحديثات القواعد')),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Text(_updateStatus,
                    style: TextStyle(color: Colors.blueGrey.shade200, fontSize: 13)),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_settings.tr('App Update (GitHub Releases)', 'تحديث التطبيق (APK)'),
                    style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                Text('${_settings.tr('Installed build', 'رقم البناء المثبّت')}: #$kBuildNumber', style: const TextStyle(fontSize: 14)),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: (_checkingApk || _downloadingApk) ? null : _checkApkUpdate,
                    icon: const Icon(Icons.system_update_rounded),
                    label: Text(_checkingApk ? _settings.tr('Checking...', 'جاري التحقق...') : _settings.tr('Check App Update (APK)', 'التحقق من تحديث التطبيق (APK)')),
                  ),
                ),
                if (_availableApk != null) ...[
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _downloadingApk ? null : _installApkUpdate,
                      icon: const Icon(Icons.download_for_offline_rounded),
                      label: Text(_downloadingApk
                          ? 'Downloading...'
                          : 'Download & Install v${_availableApk!.version}'),
                    ),
                  ),
                ],
                if (_downloadingApk) ...[
                  const SizedBox(height: 10),
                  LinearProgressIndicator(value: _apkProgress > 0 ? _apkProgress : null),
                ],
                const SizedBox(height: 12),
                Text(_apkStatus, style: TextStyle(color: Colors.blueGrey.shade200, fontSize: 13)),
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: _settings.isArabic ? TextDirection.rtl : TextDirection.ltr,
      child: Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F172A),
        title: Text(_settings.tr('PS3/PS4 Porting Lab', 'مختبر نقل PS3/PS4'), style: const TextStyle(fontWeight: FontWeight.bold)),
        actions: [
          IconButton(
            tooltip: _settings.tr('Settings', 'الإعدادات'),
            icon: const Icon(Icons.settings_rounded),
            onPressed: _openSettings,
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Center(child: _badge('Rules v$_rulesVersion')),
          ),
        ],
      ),
      body: [_buildInspectTab(), _buildRulesTab(), _buildUpdatesTab()][_tab],
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        backgroundColor: const Color(0xFF0F172A),
        destinations: [
          NavigationDestination(icon: Icon(Icons.search_rounded), label: _settings.tr('Inspect', 'فحص')),
          NavigationDestination(icon: Icon(Icons.layers_rounded), label: _settings.tr('Rules', 'القواعد')),
          NavigationDestination(icon: Icon(Icons.download_rounded), label: _settings.tr('Updates', 'التحديثات')),
        ],
      ),
    ),
    );
  }
}
