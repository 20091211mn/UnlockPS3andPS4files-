import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

class AppSettings {
  String language; // 'ar' or 'en'
  bool autoUpdate;

  AppSettings({
    this.language = 'ar',
    this.autoUpdate = true,
  });

  bool get isArabic => language == 'ar';

  static Future<File> _file() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/app_settings.json');
  }

  static Future<AppSettings> load() async {
    try {
      final f = await _file();
      if (await f.exists()) {
        final data = jsonDecode(await f.readAsString());
        return AppSettings(
          language: (data['language'] ?? 'ar').toString(),
          autoUpdate: (data['autoUpdate'] ?? true) == true,
        );
      }
    } catch (_) {}
    return AppSettings();
  }

  Future<void> save() async {
    final f = await _file();
    await f.writeAsString(jsonEncode({
      'language': language,
      'autoUpdate': autoUpdate,
    }));
  }

  String tr(String en, String ar) => isArabic ? ar : en;
}
