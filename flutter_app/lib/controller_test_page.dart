import 'asset_lab_page.dart';
import 'fps_3d_viewer_page.dart';
import 'dart:io';
import 'dart:math';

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
  final Random _rng = Random();

  String? _bgPath;
  String? _spritePath;

  double _px = 0.0; // -0.9..0.9
  double _py = 0.0; // -0.9..0.9
  double _speed = 0.07;

  bool _flashlight = false;
  bool _radarMode = true;
  int _filterMode = 0; // 0: normal, 1: night vision, 2: red horror, 3: CRT

  double _keyX = 0.55;
  double _keyY = -0.45;
  int _score = 0;

  final Set<String> _pressed = {};
  String _lastEvent = 'اربط ذراع بلوتوث أو استخدم الأسهم — ابحث عن المفتاح!';

  @override
  void initState() {
    super.initState();
    _spawnKey();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  void _spawnKey() {
    _keyX = (_rng.nextDouble() * 1.5 - 0.75);
    _keyY = (_rng.nextDouble() * 1.5 - 0.75);
  }

  double get _distanceToKey {
    final dx = _px - _keyX;
    final dy = _py - _keyY;
    return sqrt(dx * dx + dy * dy);
  }

  int get _proximityPct {
    final d = _distanceToKey;
    return ((1.0 - (d / 2.2)).clamp(0.0, 1.0) * 100).round();
  }

  String get _filterLabel {
    switch (_filterMode) {
      case 1:
        return 'رؤية ليلية';
      case 2:
        return 'رعب أحمر';
      case 3:
        return 'شاشة CRT';
      default:
        return 'عادي';
    }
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

  void _move(double dx, double dy) {
    final oldDist = _distanceToKey;
    setState(() {
      _px = (_px + dx).clamp(-0.9, 0.9);
      _py = (_py + dy).clamp(-0.9, 0.9);
      final newDist = _distanceToKey;
      if (_radarMode && newDist < 0.28) {
        HapticFeedback.heavyImpact();
        _lastEvent = 'قريب جداً! اضغط ✕ لجمع المفتاح!';
      } else if (_radarMode && newDist < 0.6 && newDist < oldDist) {
        HapticFeedback.lightImpact();
        _lastEvent = 'الرادار: $_proximityPct% — تقترب من المفتاح';
      } else {
        _lastEvent = _radarMode
            ? 'الرادار: $_proximityPct%  |  فلتر: $_filterLabel'
            : 'تحرك (X=${_px.toStringAsFixed(2)}, Y=${_py.toStringAsFixed(2)})';
      }
    });
  }

  void _interact() {
    if (_radarMode && _distanceToKey < 0.34) {
      HapticFeedback.vibrate();
      setState(() {
        _score++;
        _spawnKey();
        _lastEvent = 'ممتاز! جمعت المفتاح! النقاط: $_score';
      });
    } else {
      HapticFeedback.selectionClick();
      setState(() => _lastEvent = 'لا يوجد مفتاح قريب هنا (القرب: $_proximityPct%)');
    }
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    final label = _mapKeyLabel(event.logicalKey);
    if (event is KeyDownEvent || event is KeyRepeatEvent) {
      setState(() => _pressed.add(label));
      if (label == 'Up') _move(0, -_speed);
      if (label == 'Down') _move(0, _speed);
      if (label == 'Left') _move(-_speed, 0);
      if (label == 'Right') _move(_speed, 0);
      if (label == 'X / A') _interact();
      if (label == 'Triangle / Y') {
        setState(() {
          _flashlight = !_flashlight;
          _lastEvent = _flashlight ? 'تم تشغيل وضع الكشاف!' : 'تم إطفاء الكشاف';
        });
      }
      if (label == 'Square / X') {
        setState(() {
          _filterMode = (_filterMode + 1) % 4;
          _lastEvent = 'تم تغيير الفلتر إلى: $_filterLabel';
        });
      }
      if (label == 'O / B') {
        setState(() {
          _px = 0;
          _py = 0;
          _lastEvent = 'تمت إعادة تمركز الشخصية';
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
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: isDown ? activeColor : const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: isDown ? Colors.white : Colors.white24),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.bold,
          color: isDown ? Colors.black : Colors.white70,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final prox = _proximityPct;
    final radarColor = prox > 75
        ? const Color(0xFFFB7185)
        : (prox > 45 ? const Color(0xFFF59E0B) : const Color(0xFF10B981));

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: Text('مختبر التحكم • النقاط: $_score'),
          actions: [
          IconButton(
            tooltip: '3D Map Explorer',
            icon: const Icon(Icons.view_in_ar),
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => const AssetLabPage(),
                ),
              );
            },
          ),
            IconButton(
              tooltip: 'وضع الكشاف (△)',
              icon: Icon(
                _flashlight ? Icons.flashlight_on_rounded : Icons.flashlight_off_rounded,
                color: _flashlight ? const Color(0xFFFDE047) : Colors.white70,
              ),
              onPressed: () => setState(() => _flashlight = !_flashlight),
            ),
            IconButton(
              tooltip: 'فلتر رعب / CRT (□)',
              icon: const Icon(Icons.auto_fix_high_rounded),
              onPressed: () => setState(() => _filterMode = (_filterMode + 1) % 4),
            ),
            IconButton(
              tooltip: 'اختيار خلفية',
              icon: const Icon(Icons.wallpaper_rounded),
              onPressed: () => _pickImage(isBackground: true),
            ),
            IconButton(
              tooltip: 'اختيار شخصية PNG',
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
              Expanded(
                child: Container(
                  margin: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0B0F17),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: _radarMode ? radarColor.withValues(alpha: 0.7) : Colors.white12, width: 2),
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
                      // Hidden key marker (visible when flashlight hits or very close!)
                      if (_radarMode && (!_flashlight || _distanceToKey < 0.45))
                        Align(
                          alignment: Alignment(_keyX, _keyY),
                          child: Container(
                            padding: const EdgeInsets.all(6),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFDE047).withValues(alpha: 0.85),
                              shape: BoxShape.circle,
                              boxShadow: const [BoxShadow(color: Color(0xFFFDE047), blurRadius: 14)],
                            ),
                            child: const Icon(Icons.vpn_key_rounded, color: Colors.black, size: 22),
                          ),
                        ),
                      // Player sprite
                      Align(
                        alignment: Alignment(_px, _py),
                        child: _spritePath != null
                            ? Image.file(File(_spritePath!), width: 76, height: 76, fit: BoxFit.contain)
                            : Container(
                                width: 44,
                                height: 44,
                                decoration: const BoxDecoration(
                                  color: Color(0xFF10B981),
                                  shape: BoxShape.circle,
                                  boxShadow: [BoxShadow(color: Colors.black54, blurRadius: 12)],
                                ),
                                child: const Icon(Icons.sports_esports_rounded, color: Colors.black),
                              ),
                      ),
                      // Flashlight darkness overlay
                      if (_flashlight)
                        IgnorePointer(
                          child: CustomPaint(
                            painter: _FlashlightPainter(ax: _px, ay: _py),
                          ),
                        ),
                      // Horror / Night Vision / CRT filter overlays
                      if (_filterMode == 1)
                        IgnorePointer(
                          child: Container(color: const Color(0xFF00FF66).withValues(alpha: 0.22)),
                        ),
                      if (_filterMode == 2)
                        IgnorePointer(
                          child: Container(color: const Color(0xFFCC0000).withValues(alpha: 0.26)),
                        ),
                      if (_filterMode == 3)
                        IgnorePointer(
                          child: CustomPaint(painter: _CrtPainter()),
                        ),
                      // Proximity badge
                      if (_radarMode)
                        Positioned(
                          top: 8,
                          right: 8,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.72),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: radarColor),
                            ),
                            child: Text(
                              'القرب: $prox%',
                              style: TextStyle(color: radarColor, fontWeight: FontWeight.bold, fontSize: 12),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              Container(
                width: double.infinity,
                margin: const EdgeInsets.symmetric(horizontal: 10),
                padding: const EdgeInsets.all(8),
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
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 5,
                      runSpacing: 5,
                      alignment: WrapAlignment.center,
                      children: [
                        _btnChip('L1'),
                        _btnChip('R1'),
                        _btnChip('X / A', activeColor: const Color(0xFF38BDF8)),
                        _btnChip('O / B', activeColor: const Color(0xFFFB7185)),
                        _btnChip('Square / X', activeColor: const Color(0xFFA78BFA)),
                        _btnChip('Triangle / Y', activeColor: const Color(0xFFFDE047)),
                      ],
                    ),
                  ],
                ),
              ),
              SafeArea(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton.filledTonal(
                            onPressed: () => _move(0, -_speed),
                            icon: const Icon(Icons.arrow_upward_rounded),
                          ),
                          Row(
                            children: [
                              IconButton.filledTonal(
                                onPressed: () => _move(-_speed, 0),
                                icon: const Icon(Icons.arrow_back_rounded),
                              ),
                              const SizedBox(width: 24),
                              IconButton.filledTonal(
                                onPressed: () => _move(_speed, 0),
                                icon: const Icon(Icons.arrow_forward_rounded),
                              ),
                            ],
                          ),
                          IconButton.filledTonal(
                            onPressed: () => _move(0, _speed),
                            icon: const Icon(Icons.arrow_downward_rounded),
                          ),
                        ],
                      ),
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          FilledButton.icon(
                            onPressed: _interact,
                            icon: const Icon(Icons.vpn_key_rounded),
                            label: const Text('تفاعل (✕)'),
                          ),
                          const SizedBox(height: 6),
                          OutlinedButton.icon(
                            onPressed: () => setState(() => _radarMode = !_radarMode),
                            icon: const Icon(Icons.radar_rounded),
                            label: Text(_radarMode ? 'إيقاف الرادار' : 'تشغيل الرادار'),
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

class _FlashlightPainter extends CustomPainter {
  final double ax;
  final double ay;

  _FlashlightPainter({required this.ax, required this.ay});

  @override
  void paint(Canvas canvas, Size size) {
    final cx = (ax + 1.0) * 0.5 * size.width;
    final cy = (ay + 1.0) * 0.5 * size.height;
    final radius = min(size.width, size.height) * 0.36;

    final rect = Offset.zero & size;
    final gradient = RadialGradient(
      center: Alignment(ax, ay),
      radius: (radius / max(size.width, size.height)) * 2.2,
      colors: [
        Colors.transparent,
        Colors.black.withValues(alpha: 0.35),
        Colors.black.withValues(alpha: 0.94),
      ],
      stops: const [0.0, 0.55, 1.0],
    );
    canvas.drawRect(rect, Paint()..shader = gradient.createShader(rect));
    canvas.drawCircle(
      Offset(cx, cy),
      radius * 0.85,
      Paint()
        ..color = const Color(0xFFFDE047).withValues(alpha: 0.08)
        ..style = PaintingStyle.fill,
    );
  }

  @override
  bool shouldRepaint(covariant _FlashlightPainter old) => old.ax != ax || old.ay != ay;
}

class _CrtPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = Colors.black.withValues(alpha: 0.25);
    for (double y = 0; y < size.height; y += 4) {
      canvas.drawRect(Rect.fromLTWH(0, y, size.width, 1.5), p);
    }
  }

  @override
  bool shouldRepaint(covariant _CrtPainter old) => false;
}
