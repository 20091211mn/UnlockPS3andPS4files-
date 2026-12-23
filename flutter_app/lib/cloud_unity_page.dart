import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'browser_page.dart';

const String kUnityRepo = '20091211mn/UnlockPS3andPS4files-';
const String kUnityWorkflow = 'unity_extract.yml';

class CloudUnityPage extends StatefulWidget {
  const CloudUnityPage({super.key});

  @override
  State<CloudUnityPage> createState() => _CloudUnityPageState();
}

class _CloudUnityPageState extends State<CloudUnityPage> {
  final _tokenCtrl = TextEditingController();
  final _folderCtrl = TextEditingController(text: 'input_unity');

  bool _busy = false;
  String _status = 'Enter a GitHub token (workflow + actions:read) and folder name.';
  int? _lastRunId;

  @override
  void initState() {
    super.initState();
    _loadSavedToken();
  }

  Future<File> _tokenFile() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/.gh_token_local');
  }

  Future<void> _loadSavedToken() async {
    final f = await _tokenFile();
    if (await f.exists()) {
      final t = (await f.readAsString()).trim();
      if (t.isNotEmpty) {
        _tokenCtrl.text = t;
      }
    }
  }

  Future<void> _saveToken(String token) async {
    final f = await _tokenFile();
    await f.writeAsString(token.trim());
  }

  Map<String, String> _headers(String token) => {
        'Authorization': 'Bearer $token',
        'Accept': 'application/vnd.github+json',
        'X-GitHub-Api-Version': '2022-11-28',
      };

  Future<void> _triggerWorkflow() async {
    final token = _tokenCtrl.text.trim();
    final folder = _folderCtrl.text.trim();
    if (token.isEmpty || folder.isEmpty) {
      setState(() => _status = 'Token and folder name are required.');
      return;
    }

    setState(() {
      _busy = true;
      _status = 'Triggering Unity extraction on GitHub Actions...';
    });

    try {
      await _saveToken(token);
      final url = Uri.parse(
        'https://api.github.com/repos/$kUnityRepo/actions/workflows/$kUnityWorkflow/dispatches',
      );
      final resp = await http.post(
        url,
        headers: {..._headers(token), 'Content-Type': 'application/json'},
        body: jsonEncode({
          'ref': 'main',
          'inputs': {'folder': folder},
        }),
      );
      if (resp.statusCode == 204) {
        setState(() {
          _status = 'Workflow started! Wait a moment, then tap "Check Status & Download".';
        });
      } else {
        setState(() {
          _status = 'Trigger failed: HTTP ${resp.statusCode}\n${resp.body}';
        });
      }
    } catch (e) {
      setState(() => _status = 'Error: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _checkAndDownload() async {
    final token = _tokenCtrl.text.trim();
    if (token.isEmpty) {
      setState(() => _status = 'Please enter your GitHub token first.');
      return;
    }

    setState(() {
      _busy = true;
      _status = 'Checking latest workflow run...';
    });

    try {
      await _saveToken(token);
      final runsUrl = Uri.parse(
        'https://api.github.com/repos/$kUnityRepo/actions/workflows/$kUnityWorkflow/runs?per_page=1',
      );
      final runsResp = await http.get(runsUrl, headers: _headers(token));
      if (runsResp.statusCode != 200) {
        setState(() => _status = 'Failed reading runs: HTTP ${runsResp.statusCode}');
        return;
      }
      final runsJson = jsonDecode(runsResp.body);
      final runs = runsJson['workflow_runs'] as List;
      if (runs.isEmpty) {
        setState(() => _status = 'No workflow runs found yet.');
        return;
      }

      final latest = runs.first;
      _lastRunId = latest['id'] as int;
      final status = latest['status'];
      final conclusion = latest['conclusion'];

      if (status != 'completed') {
        setState(() => _status = 'Run #$_lastRunId is currently: $status. Check again shortly.');
        return;
      }
      if (conclusion != 'success') {
        setState(() => _status = 'Run #$_lastRunId finished with: $conclusion.');
        return;
      }

      setState(() => _status = 'Run #$_lastRunId succeeded! Looking for artifact...');
      final artUrl = Uri.parse(
        'https://api.github.com/repos/$kUnityRepo/actions/runs/$_lastRunId/artifacts',
      );
      final artResp = await http.get(artUrl, headers: _headers(token));
      if (artResp.statusCode != 200) {
        setState(() => _status = 'Failed listing artifacts: HTTP ${artResp.statusCode}');
        return;
      }

      final artifacts = jsonDecode(artResp.body)['artifacts'] as List;
      final match = artifacts.firstWhere(
        (a) => a['name'] == 'unity-extracted-assets',
        orElse: () => null,
      );
      if (match == null) {
        setState(() => _status = 'Artifact unity-extracted-assets not found.');
        return;
      }

      final dlUrl = Uri.parse(
        'https://api.github.com/repos/$kUnityRepo/actions/artifacts/${match['id']}/zip',
      );
      setState(() => _status = 'Downloading unity_extracted.zip...');
      final dlResp = await http.get(dlUrl, headers: _headers(token));
      if (dlResp.statusCode != 200) {
        setState(() => _status = 'Download failed: HTTP ${dlResp.statusCode}');
        return;
      }

      final dir = await getApplicationDocumentsDirectory();
      final outDir = Directory('${dir.path}/extracted/unity_cloud');
      await outDir.create(recursive: true);
      final zipFile = File('${outDir.path}/unity_extracted_run_$_lastRunId.zip');
      await zipFile.writeAsBytes(dlResp.bodyBytes);

      final mb = (dlResp.bodyBytes.length / (1024 * 1024)).toStringAsFixed(2);
      setState(() {
        _status = 'Saved unity_extracted_run_$_lastRunId.zip ($mb MB) to Extracted Files!';
      });
    } catch (e) {
      setState(() => _status = 'Error: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openExtracted() async {
    final dir = await getApplicationDocumentsDirectory();
    final target = Directory('${dir.path}/extracted');
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PackageBrowserPage(rootDir: target, title: 'Extracted Files'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F172A),
        title: const Text('Unity Cloud Extractor', style: TextStyle(fontWeight: FontWeight.bold)),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('GitHub Actions UnityPy + ilspycmd',
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  Text(
                    'Runs UnityPy (textures, audio, meshes) & ilspycmd (C# DLL) in the cloud and saves the result right into your app.',
                    style: TextStyle(color: Colors.blueGrey.shade200, fontSize: 13),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _tokenCtrl,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'GitHub Token (stored locally on phone only)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _folderCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Repo folder path (e.g. input_unity)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _busy ? null : _triggerWorkflow,
                      icon: const Icon(Icons.cloud_upload_rounded),
                      label: const Text('Start Unity Extraction'),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: _busy ? null : _checkAndDownload,
                      icon: const Icon(Icons.cloud_download_rounded),
                      label: const Text('Check Status & Download'),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: TextButton.icon(
                      onPressed: _openExtracted,
                      icon: const Icon(Icons.folder_copy_rounded),
                      label: const Text('Open Extracted Files'),
                    ),
                  ),
                  if (_busy) ...[
                    const SizedBox(height: 10),
                    const LinearProgressIndicator(),
                  ],
                  const SizedBox(height: 12),
                  SelectableText(
                    _status,
                    style: TextStyle(color: Colors.blueGrey.shade100, fontSize: 13),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
