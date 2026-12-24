import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

class FavoritesStore {
  static Future<File> _file() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}${Platform.pathSeparator}favorites.json');
  }

  static Future<Set<String>> load() async {
    try {
      final f = await _file();
      if (!await f.exists()) return <String>{};
      final list = jsonDecode(await f.readAsString()) as List<dynamic>;
      return list.map((e) => e.toString()).toSet();
    } catch (_) {
      return <String>{};
    }
  }

  static Future<void> toggle(String key) async {
    final set = await load();
    if (set.contains(key)) {
      set.remove(key);
    } else {
      set.add(key);
    }
    final f = await _file();
    await f.writeAsString(jsonEncode(set.toList()));
  }
}
