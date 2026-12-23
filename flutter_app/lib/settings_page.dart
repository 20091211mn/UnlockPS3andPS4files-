import 'package:flutter/material.dart';

import 'app_settings.dart';
import 'app_updater.dart';

class SettingsPage extends StatefulWidget {
  final AppSettings settings;
  final VoidCallback onChanged;

  const SettingsPage({
    super.key,
    required this.settings,
    required this.onChanged,
  });

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  @override
  Widget build(BuildContext context) {
    final s = widget.settings;
    return Directionality(
      textDirection: s.isArabic ? TextDirection.rtl : TextDirection.ltr,
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: const Color(0xFF0F172A),
          title: Text(
            s.tr('Settings', 'الإعدادات'),
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s.tr('Language', 'اللغة'),
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 12),
                    SegmentedButton<String>(
                      segments: const [
                        ButtonSegment(value: 'ar', label: Text('العربية')),
                        ButtonSegment(value: 'en', label: Text('English')),
                      ],
                      selected: {s.language},
                      onSelectionChanged: (val) async {
                        setState(() => s.language = val.first);
                        await s.save();
                        widget.onChanged();
                      },
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: SwitchListTile(
                title: Text(
                  s.tr('Auto-Check Updates on Launch', 'التحقق التلقائي من التحديثات'),
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: Text(
                  s.tr(
                    'Automatically check JSON rules and GitHub Release APK updates when opening the app.',
                    'يفحص تحديثات قواعد JSON وإصدارات الـ APK تلقائيًا عند فتح التطبيق.',
                  ),
                ),
                value: s.autoUpdate,
                onChanged: (v) async {
                  setState(() => s.autoUpdate = v);
                  await s.save();
                  widget.onChanged();
                },
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: ListTile(
                leading: const Icon(Icons.info_outline_rounded, color: Color(0xFF3B82F6)),
                title: Text(s.tr('Installed Build', 'رقم البناء المثبّت')),
                subtitle: Text('#$kBuildNumber'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
