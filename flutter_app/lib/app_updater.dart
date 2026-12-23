import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

const int kBuildNumber = int.fromEnvironment('BUILD_NUMBER', defaultValue: 0);
const String kRepoId = String.fromEnvironment(
  'REPO',
  defaultValue: '20091211mn/UnlockPS3andPS4files-',
);

class AppUpdateInfo {
  final int buildNumber;
  final String version;
  final String apkUrl;
  final String notes;

  AppUpdateInfo({
    required this.buildNumber,
    required this.version,
    required this.apkUrl,
    required this.notes,
  });

  bool get isNewer => buildNumber > kBuildNumber;
}

class AppUpdater {
  static const _channel = MethodChannel('org.psporting/updater');

  static String get updateJsonUrl =>
      'https://github.com/$kRepoId/releases/latest/download/update.json';

  static Future<AppUpdateInfo?> checkLatest() async {
    final resp = await http
        .get(Uri.parse(updateJsonUrl))
        .timeout(const Duration(seconds: 15));
    if (resp.statusCode != 200) {
      throw Exception('HTTP ${resp.statusCode} reading update.json');
    }
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    return AppUpdateInfo(
      buildNumber: (data['build_number'] ?? 0) as int,
      version: (data['version'] ?? '0.0.0').toString(),
      apkUrl: (data['apk_url'] ?? '').toString(),
      notes: (data['notes'] ?? '').toString(),
    );
  }

  static Future<String> downloadAndInstall({
    required String apkUrl,
    required void Function(double progress, String label) onProgress,
  }) async {
    final client = http.Client();
    try {
      final req = http.Request('GET', Uri.parse(apkUrl));
      final resp = await client.send(req);
      if (resp.statusCode != 200) {
        throw Exception('Download failed: HTTP ${resp.statusCode}');
      }
      final total = resp.contentLength ?? 0;
      final dir = await getTemporaryDirectory();
      final outFile = File('${dir.path}/app_update.apk');
      final sink = outFile.openWrite();

      int received = 0;
      await for (final chunk in resp.stream) {
        sink.add(chunk);
        received += chunk.length;
        if (total > 0) {
          final pct = received / total;
          final mb = (received / (1024 * 1024)).toStringAsFixed(1);
          final totMb = (total / (1024 * 1024)).toStringAsFixed(1);
          onProgress(pct, 'Downloading $mb / $totMb MB...');
        }
      }
      await sink.flush();
      await sink.close();

      onProgress(1.0, 'Opening Android installer...');
      final res = await _channel.invokeMethod('installApk', {'path': outFile.path});
      return res?.toString() ?? 'STARTED';
    } finally {
      client.close();
    }
  }
}
