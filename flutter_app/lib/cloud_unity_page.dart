import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

class CloudUnityPage extends StatefulWidget {
  const CloudUnityPage({super.key});

  @override
  State<CloudUnityPage> createState() => _CloudUnityPageState();
}

class _CloudUnityPageState extends State<CloudUnityPage> {
  static const _owner = '20091211mn';
  static const _repo = 'UnlockPS3andPS4files-';
  static const _workflow = 'assetripper_export.yml';
  static const _tag = 'unity-input-temp';

  final _tokenCtrl = TextEditingController();
  final _urlCtrl = TextEditingController();

  String? _zipPath;
  String? _zipName;
  int _zipSize = 0;

  bool _busy = false;
  String _status = 'أدخل GitHub Token ثم اختر ملف granny_dec.zip (أو الصق رابط مباشر).';
  int? _latestRunId;
  String? _downloadUrl;

  @override
  void initState() {
    super.initState();
    _loadToken();
  }

  @override
  void dispose() {
    _tokenCtrl.dispose();
    _urlCtrl.dispose();
    super.dispose();
  }

  Future<File> _tokenFile() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}${Platform.pathSeparator}gh_token.txt');
  }

  Future<void> _loadToken() async {
    try {
      final f = await _tokenFile();
      if (await f.exists()) {
        final t = (await f.readAsString()).trim();
        if (mounted && t.isNotEmpty) _tokenCtrl.text = t;
      }
    } catch (_) {}
  }

  Future<void> _saveToken(String token) async {
    try {
      final f = await _tokenFile();
      await f.writeAsString(token.trim());
    } catch (_) {}
  }

  Map<String, String> _headers(String token) => {
        'Authorization': 'Bearer $token',
        'Accept': 'application/vnd.github+json',
        'X-GitHub-Api-Version': '2022-11-28',
      };

  String _fmtSize(int bytes) {
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  Future<void> _pickZip() async {
    final res = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['zip'],
      dialogTitle: 'اختر ملف granny_dec.zip',
    );
    if (res == null || res.files.isEmpty) return;
    final f = res.files.first;
    if (f.path == null) return;
    setState(() {
      _zipPath = f.path;
      _zipName = f.name;
      _zipSize = f.size;
      _status = 'تم اختيار: ${f.name} (${_fmtSize(f.size)})';
    });
  }

  Future<String> _uploadZipToRelease(String token, String filePath, String fileName) async {
    final api = 'https://api.github.com/repos/$_owner/$_repo';

    setState(() => _status = 'جاري تجهيز Release مؤقتة ($_tag)...');
    var relRes = await http.get(
      Uri.parse('$api/releases/tags/$_tag'),
      headers: _headers(token),
    );

    Map<String, dynamic> release;
    if (relRes.statusCode == 200) {
      release = jsonDecode(relRes.body) as Map<String, dynamic>;
    } else {
      final createRes = await http.post(
        Uri.parse('$api/releases'),
        headers: {..._headers(token), 'Content-Type': 'application/json'},
        body: jsonEncode({
          'tag_name': _tag,
          'name': 'Temp Unity Input',
          'body': 'Uploaded from PS3/PS4 Porting Lab app for AssetRipper.',
          'prerelease': true,
          'draft': false,
        }),
      );
      if (createRes.statusCode != 201) {
        throw Exception('تعذر إنشاء Release (${createRes.statusCode}): ${createRes.body}');
      }
      release = jsonDecode(createRes.body) as Map<String, dynamic>;
    }

    // Delete older asset with the same filename so re-uploads always work
    final assets = (release['assets'] as List<dynamic>? ?? const []);
    for (final a in assets) {
      if (a is Map && a['name'] == fileName && a['id'] != null) {
        await http.delete(
          Uri.parse('$api/releases/assets/${a['id']}'),
          headers: _headers(token),
        );
      }
    }

    final uploadTemplate = (release['upload_url'] as String).split('{').first;
    final uploadUri = Uri.parse('$uploadTemplate?name=${Uri.encodeComponent(fileName)}');

    final file = File(filePath);
    final length = await file.length();
    setState(() => _status = 'جاري رفع $fileName (${_fmtSize(length)}) إلى GitHub...');

    final req = http.StreamedRequest('POST', uploadUri);
    req.headers.addAll({
      'Authorization': 'Bearer $token',
      'Accept': 'application/vnd.github+json',
      'Content-Type': 'application/zip',
      'Content-Length': length.toString(),
    });

    int sent = 0;
    int lastPct = -1;
    final fileStream = file.openRead();
    fileStream.listen(
      (chunk) {
        sent += chunk.length;
        req.sink.add(chunk);
        final pct = length > 0 ? (sent * 100 ~/ length) : 0;
        if (pct >= lastPct + 5 || pct == 100) {
          lastPct = pct;
          if (mounted) {
            setState(() => _status = 'جاري الرفع: $pct% (${_fmtSize(sent)} / ${_fmtSize(length)})');
          }
        }
      },
      onDone: () => req.sink.close(),
      onError: (e) => req.sink.addError(e),
      cancelOnError: true,
    );

    final streamedRes = await req.send();
    final body = await streamedRes.stream.bytesToString();
    if (streamedRes.statusCode != 201) {
      throw Exception('فشل الرفع (${streamedRes.statusCode}): $body');
    }

    final uploaded = jsonDecode(body) as Map<String, dynamic>;
    return uploaded['browser_download_url'] as String;
  }

  Future<void> _startExport() async {
    final token = _tokenCtrl.text.trim();
    if (token.isEmpty) {
      setState(() => _status = 'يرجى إدخال GitHub Token أولاً (بصلاحية repo + workflow).');
      return;
    }
    await _saveToken(token);

    setState(() {
      _busy = true;
      _downloadUrl = null;
      _latestRunId = null;
    });

    try {
      String inputUrl = _urlCtrl.text.trim();
      if (_zipPath != null && _zipName != null) {
        inputUrl = await _uploadZipToRelease(token, _zipPath!, _zipName!);
        if (mounted) _urlCtrl.text = inputUrl;
      }
      if (inputUrl.isEmpty) {
        throw Exception('اختر ملف ZIP أو الصق رابط تحميل مباشر.');
      }

      setState(() => _status = 'جاري تشغيل AssetRipper Unity Project Exporter...');
      final dispatchRes = await http.post(
        Uri.parse('https://api.github.com/repos/$_owner/$_repo/actions/workflows/$_workflow/dispatches'),
        headers: {..._headers(token), 'Content-Type': 'application/json'},
        body: jsonEncode({
          'ref': 'fix/unity-filename',
          'inputs': {'input_url': inputUrl},
        }),
      );

      if (dispatchRes.statusCode != 204) {
        throw Exception('تعذر تشغيل Workflow (${dispatchRes.statusCode}): ${dispatchRes.body}');
      }

      setState(() {
        _status = 'تم الرفع والتشغيل بنجاح! اضغط "تحديث الحالة والتحميل" بعد دقيقة لمتابعة التقدّم.';
      });
    } catch (e) {
      setState(() => _status = 'خطأ: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _checkStatus() async {
    final token = _tokenCtrl.text.trim();
    if (token.isEmpty) {
      setState(() => _status = 'أدخل GitHub Token أولاً.');
      return;
    }
    setState(() => _busy = true);
    try {
      final res = await http.get(
        Uri.parse('https://api.github.com/repos/$_owner/$_repo/actions/workflows/$_workflow/runs?per_page=1'),
        headers: _headers(token),
      );
      if (res.statusCode != 200) {
        throw Exception('تعذر قراءة الحالة (${res.statusCode})');
      }
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final runs = (data['workflow_runs'] as List<dynamic>? ?? const []);
      if (runs.isEmpty) {
        setState(() => _status = 'لا توجد عمليات تشغيل بعد.');
        return;
      }
      final run = runs.first as Map<String, dynamic>;
      _latestRunId = run['id'] as int?;
      final status = run['status'] as String? ?? '';
      final conclusion = run['conclusion'] as String? ?? '';

      if (status != 'completed') {
        setState(() => _status = 'الحالة الحالية: $status (لا يزال يعمل على السيرفر...)');
        return;
      }
      if (conclusion != 'success') {
        setState(() => _status = 'انتهى بحالة: $conclusion. راجع السجل في تبويب Actions على GitHub.');
        return;
      }

      final artRes = await http.get(
        Uri.parse('https://api.github.com/repos/$_owner/$_repo/actions/runs/$_latestRunId/artifacts'),
        headers: _headers(token),
      );
      final artData = jsonDecode(artRes.body) as Map<String, dynamic>;
      final arts = (artData['artifacts'] as List<dynamic>? ?? const []);
      if (arts.isEmpty) {
        setState(() => _status = 'اكتمل التشغيل بنجاح لكن لم يُعثر على ملف Artifact.');
        return;
      }
      final art = arts.first as Map<String, dynamic>;
      _downloadUrl = art['archive_download_url'] as String?;
      setState(() => _status = 'اكتمل البناء بنجاح! اضغط "تحميل المشروع إلى الهاتف" بالأسفل.');
    } catch (e) {
      setState(() => _status = 'خطأ: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _downloadArtifact() async {
    final token = _tokenCtrl.text.trim();
    final url = _downloadUrl;
    if (token.isEmpty || url == null) return;

    setState(() {
      _busy = true;
      _status = 'جاري تحميل unity_project_export.zip...';
    });
    try {
      final res = await http.get(Uri.parse(url), headers: _headers(token));
      if (res.statusCode != 200) {
        throw Exception('فشل التحميل (${res.statusCode})');
      }
      final saved = await FilePicker.platform.saveFile(
        dialogTitle: 'حفظ مشروع Unity المصدّر',
        fileName: 'unity_project_export.zip',
        bytes: res.bodyBytes,
      );
      setState(() => _status = saved != null ? 'تم حفظ الملف بنجاح!' : 'تم إلغاء الحفظ.');
    } catch (e) {
      setState(() => _status = 'خطأ أثناء التحميل: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(title: const Text('محوّل Unity السحابي (AssetRipper)')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFF151C2C),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'رفع ملفات اللعبة وتشغيل AssetRipper من داخل التطبيق',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'يرفع granny_dec.zip مباشرة إلى Release مؤقتة على GitHub (يدعم الملفات الكبيرة حتى 2 GB)، يشغّل AssetRipper، ويجهّز مشروع Unity للتحميل.',
                    style: TextStyle(fontSize: 12, color: Colors.white70, height: 1.4),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _tokenCtrl,
                    obscureText: true,
                    decoration: InputDecoration(
                      labelText: 'GitHub Token (يُحفظ على الهاتف فقط)',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _pickZip,
                    icon: const Icon(Icons.folder_zip_rounded),
                    label: Text(
                      _zipName == null
                          ? 'اختر ملف granny_dec.zip من الهاتف'
                          : '$_zipName (${_fmtSize(_zipSize)})',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _urlCtrl,
                    decoration: InputDecoration(
                      labelText: 'أو الصق رابط تحميل مباشر (اختياري)',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    onPressed: _busy ? null : _startExport,
                    icon: const Icon(Icons.cloud_upload_rounded),
                    label: const Text('رفع الملف وتشغيل AssetRipper'),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _checkStatus,
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('تحديث الحالة والتحقق من الجاهزية'),
                  ),
                  if (_downloadUrl != null) ...[
                    const SizedBox(height: 8),
                    FilledButton.tonalIcon(
                      onPressed: _busy ? null : _downloadArtifact,
                      icon: const Icon(Icons.download_rounded),
                      label: const Text('تحميل unity_project_export.zip'),
                    ),
                  ],
                  const SizedBox(height: 12),
                  if (_busy) ...[
                    const LinearProgressIndicator(),
                    const SizedBox(height: 8),
                  ],
                  Text(
                    _status,
                    style: const TextStyle(fontSize: 12, color: Colors.white70, height: 1.4),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
