import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class ControllerTestPage extends StatefulWidget {
  const ControllerTestPage({super.key});

  @override
  State<ControllerTestPage> createState() => _ControllerTestPageState();
}

class _ControllerTestPageState extends State<ControllerTestPage> {
  final FocusNode _focusNode = FocusNode();

  String? _bgPath;
  String? _spritePath;

  double _px = 0.0; // -1..1
  double _py = 0.0; // -1..1
  double _speed = 0.06;

  final Set<String> _pressed = {};
  String _lastEvent = 'اربط يد تحكم بلوتوث واضغط أي زر (أو استخدم الأزرار بالأسفل)';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _pickImage({required bool isBackground}) async {
    final res = await FilePicker.platform.pickFiles(
      type: FileType.image,
      dialogTitle: isBackground ? 'اختر صورة خلفية من اللعبة' : 'اختر صورة شخصية / عنصر (PNG)',
    );
    if (res == null || res.files.isEmpty || res.files.first.path == null) return;
    setState(() {
      if (isBackground) {
        _bgPath = res.files.first.path;
      } else {
        _spritePath = res.files.first.path;
      }
    });
    _focusNode.requestFocus();
  }

  String _mapKeyLabel(LogicalKeyboardKey key) {
    if (key == LogicalKeyboardKey.gameButtonA || key == LogicalKeyboardKey.enter) return 'X / A';
    if (key == LogicalKeyboardKey.gameButtonB || key == LogicalKeyboardKey.escape) return 'O / B';
    if (key == LogicalKeyboardKey.gameButtonX) return 'Square / X';
    if (key == LogicalKeyboardKey.gameButtonY) return 'Triangle / Y';
    if (key == LogicalKeyboardKey.gameButtonLeft1) return 'L1';
    if (key == LogicalKeyboardKey.gameButtonRight1) return 'R1';
    if (key == LogicalKeyboardKey.gameButtonLeft2) return 'L2';
    if (key == LogicalKeyboardKey.gameButtonRight2) return 'R2';
    if (key == LogicalKeyboardKey.gameButtonStart) return 'Options';
    if (key == LogicalKeyboardKey.gameButtonSelect) return 'Share';
    if (key == LogicalKeyboardKey.arrowUp) return 'Up';
    if (key == LogicalKeyboardKey.arrowDown) return 'Down';
    if (key == LogicalKeyboardKey.arrowLeft) return 'Left';
    if (key == LogicalKeyboardKey.arrowRight) return 'Right';
    return key.keyLabel.isEmpty ? key.debugName ?? 'Button' : key.keyLabel;
  }

  void _move(double dx, double dy, String label) {
    setState(() {
      _px = (_px + dx).clamp(-0.9, 0.9);
      _py = (_py + dy).clamp(-0.9, 0.9);
      _lastEvent = 'تحرك: $label  (X=${_px.toStringAsFixed(2)}, Y=${_py.toStringAsFixed(2)})';
    });
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    final label = _mapKeyLabel(event.logicalKey);
    if (event is KeyDownEvent || event is KeyRepeatEvent) {
      setState(() {
        _pressed.add(label);
        _lastEvent = 'تم الضغط على: $label';
      });
      if (label == 'Up') _move(0, -_speed, 'أعلى');
      if (label == 'Down') _move(0, _speed, 'أسفل');
      if (label == 'Left') _move(-_speed, 0, 'يسار');
      if (label == 'Right') _move(_speed, 0, 'يمين');
      if (label == 'X / A') {
        setState(() => _lastEvent = 'تفاعل / قفز (✕)');
      }
      if (label == 'O / B') {
        setState(() {
          _px = 0;
          _py = 0;
          _lastEvent = 'رجوع / إعادة تمركز (◯)';
        });
      }
      return KeyEventResult.handled;
    } else if (event is KeyUpEvent) {
      setState(() => _pressed.remove(label));
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Widget _btnChip(String label, {Color activeColor = const Color(0xFF38BDF8)}) {
    final isDown = _pressed.contains(label);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 80),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: isDown ? activeColor : const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isDown ? Colors.white : Colors.white24,
        ),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.bold,
          color: isDown ? Colors.black : Colors.white70,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('مختبر التحكم (ذراع بلوتوث)'),
          actions: [
            IconButton(
              tooltip: 'اختيار خلفية',
              icon: const Icon(Icons.wallpaper_rounded),
              onPressed: () => _pickImage(isBackground: true),
            ),
            IconButton(
              tooltip: 'اختيار صورة شخصية/عنصر',
              icon: const Icon(Icons.person_rounded),
              onPressed: () => _pickImage(isBackground: false),
            ),
          ],
        ),
        body: Focus(
          focusNode: _focusNode,
          autofocus: true,
          onKeyEvent: _handleKey,
          child: Column(
            children: [
              // Scene preview stage
              Expanded(
                child: Container(
                  margin: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0B0F17),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: Colors.white12),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (_bgPath != null)
                        Image.file(File(_bgPath!), fit: BoxFit.cover)
                      else
                        const Center(
                          child: Text(
                            'اضغط أيقونة الخلفية بالأعلى لاختيار صورة من Textures/',
                            style: TextStyle(color: Colors.white38, fontSize: 12),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      // Movable player/object sprite
                      Align(
                        alignment: Alignment(_px, _py),
                        child: _spritePath != null
                            ? Image.file(
                                File(_spritePath!),
                                width: 84,
                                height: 84,
                                fit: BoxFit.contain,
                              )
                            : Container(
                                width: 48,
                                height: 48,
                                decoration: BoxDecoration(
                                  color: const Color(0xFF10B981).withValues(alpha: 0.9),
                                  shape: BoxShape.circle,
                                  boxShadow: const [
                                    BoxShadow(color: Colors.black54, blurRadius: 12),
                                  ],
                                ),
                                child: const Icon(Icons.sports_esports_rounded, color: Colors.black),
                              ),
                      ),
                    ],
                  ),
                ),
              ),
              // Live status bar
              Container(
                width: double.infinity,
                margin: const EdgeInsets.symmetric(horizontal: 12),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFF151C2C),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  children: [
                    Text(
                      _lastEvent,
                      style: const TextStyle(fontSize: 12, color: Colors.white),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      alignment: WrapAlignment.center,
                      children: [
                        _btnChip('L1'),
                        _btnChip('L2'),
                        _btnChip('R1'),
                        _btnChip('R2'),
                        _btnChip('X / A', activeColor: const Color(0xFF38BDF8)),
                        _btnChip('O / B', activeColor: const Color(0xFFFB7185)),
                        _btnChip('Square / X', activeColor: const Color(0xFFA78BFA)),
                        _btnChip('Triangle / Y', activeColor: const Color(0xFF10B981)),
                        _btnChip('Options'),
                        _btnChip('Share'),
                      ],
                    ),
                  ],
                ),
              ),
              // On-screen touch D-pad for quick testing
              SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton.filledTonal(
                            onPressed: () => _move(0, -_speed, 'أعلى'),
                            icon: const Icon(Icons.arrow_upward_rounded),
                          ),
                          Row(
                            children: [
                              IconButton.filledTonal(
                                onPressed: () => _move(-_speed, 0, 'يسار'),
                                icon: const Icon(Icons.arrow_back_rounded),
                              ),
                              const SizedBox(width: 28),
                              IconButton.filledTonal(
                                onPressed: () => _move(_speed, 0, 'يمين'),
                                icon: const Icon(Icons.arrow_forward_rounded),
                              ),
                            ],
                          ),
                          IconButton.filledTonal(
                            onPressed: () => _move(0, _speed, 'أسفل'),
                            icon: const Icon(Icons.arrow_downward_rounded),
                          ),
                        ],
                      ),
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('السرعة: ${(_speed * 100).round()}%'),
                          SizedBox(
                            width: 140,
                            child: Slider(
                              value: _speed,
                              min: 0.02,
                              max: 0.16,
                              onChanged: (v) => setState(() => _speed = v),
                            ),
                          ),
                          OutlinedButton.icon(
                            onPressed: () {
                              setState(() {
                                _px = 0;
                                _py = 0;
                                _lastEvent = 'إعادة تمركز الشخصية';
                              });
                              _focusNode.requestFocus();
                            },
                            icon: const Icon(Icons.center_focus_strong_rounded),
                            label: const Text('توسيط'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
