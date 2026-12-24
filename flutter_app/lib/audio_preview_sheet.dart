import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import 'unity_audio_parser.dart';

class AudioPreviewSheet extends StatefulWidget {
  final UnityAudioClipInfo clip;
  final VoidCallback onSave;

  const AudioPreviewSheet({
    super.key,
    required this.clip,
    required this.onSave,
  });

  @override
  State<AudioPreviewSheet> createState() => _AudioPreviewSheetState();
}

class _AudioPreviewSheetState extends State<AudioPreviewSheet> {
  final AudioPlayer _player = AudioPlayer();
  bool _playing = false;
  bool _loading = false;
  String? _status;
  Duration _pos = Duration.zero;
  Duration _dur = Duration.zero;
  File? _tempFile;

  bool get _isPlayableExt {
    final ext = widget.clip.detectedExt.toLowerCase();
    return ext == '.wav' || ext == '.mp3' || ext == '.ogg';
  }

  @override
  void initState() {
    super.initState();
    _player.onPositionChanged.listen((d) {
      if (mounted) setState(() => _pos = d);
    });
    _player.onDurationChanged.listen((d) {
      if (mounted) setState(() => _dur = d);
    });
    _player.onPlayerStateChanged.listen((s) {
      if (mounted) setState(() => _playing = s == PlayerState.playing);
    });
  }

  @override
  void dispose() {
    _player.dispose();
    _tempFile?.delete().catchError((_) => _tempFile!);
    super.dispose();
  }

  String _fmt(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Future<void> _togglePlay() async {
    if (_playing) {
      await _player.pause();
      return;
    }
    if (!_isPlayableExt) {
      setState(() {
        _status = 'صيغة ${widget.clip.detectedExt} (مثل FSB/VAG) تحتاج تحويل خارجي قبل التشغيل المباشر. احفظ الملف بالأسفل.';
      });
      return;
    }
    setState(() {
      _loading = true;
      _status = null;
    });
    try {
      if (_tempFile == null) {
        final dir = await getTemporaryDirectory();
        final safe = widget.clip.name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
        final f = File('${dir.path}${Platform.pathSeparator}${safe}${widget.clip.detectedExt}');
        await f.writeAsBytes(widget.clip.audioBytes, flush: true);
        _tempFile = f;
      }
      await _player.play(DeviceFileSource(_tempFile!.path));
    } catch (e) {
      if (mounted) {
        setState(() => _status = 'تعذر تشغيل هذا الصوت مباشرة: $e');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final clip = widget.clip;
    final maxMs = _dur.inMilliseconds > 0 ? _dur.inMilliseconds.toDouble() : 1.0;
    final curMs = _pos.inMilliseconds.clamp(0, maxMs.toInt()).toDouble();

    return Directionality(
      textDirection: TextDirection.rtl,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(Icons.audiotrack_rounded, color: Color(0xFFA78BFA)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      clip.name,
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'الصيغة: ${clip.formatLabel} (${clip.detectedExt}) • القنوات: ${clip.channels} • التردد: ${clip.frequency} Hz • المدة: ${clip.lengthSeconds.toStringAsFixed(1)} ث',
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFF0E1420),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  children: [
                    Row(
                      children: [
                        IconButton.filled(
                          onPressed: _loading ? null : _togglePlay,
                          icon: _loading
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : Icon(_playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                        ),
                        Expanded(
                          child: Slider(
                            value: curMs,
                            min: 0,
                            max: maxMs,
                            onChanged: _isPlayableExt
                                ? (v) => _player.seek(Duration(milliseconds: v.toInt()))
                                : null,
                          ),
                        ),
                        Text(
                          '${_fmt(_pos)} / ${_fmt(_dur)}',
                          style: const TextStyle(fontSize: 11, color: Colors.white70),
                        ),
                      ],
                    ),
                    if (_status != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          _status!,
                          style: const TextStyle(color: Color(0xFFF59E0B), fontSize: 12),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: () {
                  Navigator.pop(context);
                  widget.onSave();
                },
                icon: const Icon(Icons.save_alt_rounded),
                label: Text('حفظ الصوت (${clip.detectedExt})'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
