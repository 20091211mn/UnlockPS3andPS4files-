import 'dart:io';
import 'dart:math' as math;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

class _Vec3 {
  final double x, y, z;
  const _Vec3(this.x, this.y, this.z);

  _Vec3 operator +(_Vec3 o) => _Vec3(x + o.x, y + o.y, z + o.z);
  _Vec3 operator -(_Vec3 o) => _Vec3(x - o.x, y - o.y, z - o.z);

  double dot(_Vec3 o) => x * o.x + y * o.y + z * o.z;

  _Vec3 cross(_Vec3 o) => _Vec3(
        y * o.z - z * o.y,
        z * o.x - x * o.z,
        x * o.y - y * o.x,
      );

  _Vec3 normalized() {
    final len = math.sqrt(x * x + y * y + z * z);
    if (len < 1e-8) return const _Vec3(0, 0, 1);
    return _Vec3(x / len, y / len, z / len);
  }
}

class _Tri {
  final _Vec3 a, b, c;
  final Color baseColor;
  const _Tri(this.a, this.b, this.c, this.baseColor);
}

class Fps3dViewerPage extends StatefulWidget {
  final String? initialObjPath;
  const Fps3dViewerPage({super.key, this.initialObjPath});

  @override
  State<Fps3dViewerPage> createState() => _Fps3dViewerPageState();
}

class _Fps3dViewerPageState extends State<Fps3dViewerPage>
    with SingleTickerProviderStateMixin {
  final FocusNode _focusNode = FocusNode();
  late final Ticker _ticker;
  Duration _lastTick = Duration.zero;

  List<_Tri> _tris = [];
  String _mapTitle = 'Demo Room (3D)';
  bool _wireframe = false;
  bool _loading = false;
  String? _error;

  double _camX = 0.0;
  double _camY = 1.6;
  double _camZ = 5.5;
  double _yaw = 0.0;
  double _pitch = -0.05;
  double _moveSpeed = 4.0;

  double _moveForward = 0.0;
  double _moveRight = 0.0;
  double _moveUp = 0.0;

  final Set<LogicalKeyboardKey> _pressedKeys = {};

  @override
  void initState() {
    super.initState();
    _tris = _buildDemoRoom();
    _ticker = createTicker(_onTick)..start();
    if (widget.initialObjPath != null && widget.initialObjPath!.isNotEmpty) {
      _loadObjFile(widget.initialObjPath!);
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _onTick(Duration elapsed) {
    final dt = (_lastTick == Duration.zero)
        ? 0.016
        : ((elapsed - _lastTick).inMicroseconds / 1e6).clamp(0.0, 0.05);
    _lastTick = elapsed;

    double fwd = _moveForward;
    double right = _moveRight;
    double up = _moveUp;

    if (_pressedKeys.contains(LogicalKeyboardKey.keyW) ||
        _pressedKeys.contains(LogicalKeyboardKey.arrowUp)) {
      fwd += 1;
    }
    if (_pressedKeys.contains(LogicalKeyboardKey.keyS) ||
        _pressedKeys.contains(LogicalKeyboardKey.arrowDown)) {
      fwd -= 1;
    }
    if (_pressedKeys.contains(LogicalKeyboardKey.keyD) ||
        _pressedKeys.contains(LogicalKeyboardKey.arrowRight)) {
      right += 1;
    }
    if (_pressedKeys.contains(LogicalKeyboardKey.keyA) ||
        _pressedKeys.contains(LogicalKeyboardKey.arrowLeft)) {
      right -= 1;
    }
    if (_pressedKeys.contains(LogicalKeyboardKey.keyE) ||
        _pressedKeys.contains(LogicalKeyboardKey.space)) {
      up += 1;
    }
    if (_pressedKeys.contains(LogicalKeyboardKey.keyQ) ||
        _pressedKeys.contains(LogicalKeyboardKey.shiftLeft)) {
      up -= 1;
    }

    if (fwd != 0 || right != 0 || up != 0) {
      final sinY = math.sin(_yaw);
      final cosY = math.cos(_yaw);
      final dx = (sinY * fwd + cosY * right) * _moveSpeed * dt;
      final dz = (-cosY * fwd + sinY * right) * _moveSpeed * dt;
      final dy = up * _moveSpeed * dt;
      setState(() {
        _camX += dx;
        _camY += dy;
        _camZ += dz;
      });
    }
  }

  void _resetCamera() {
    setState(() {
      _camX = 0.0;
      _camY = 1.6;
      _camZ = 5.5;
      _yaw = 0.0;
      _pitch = -0.05;
    });
  }

  Future<void> _pickAndLoadObj() async {
    try {
      final res = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['obj'],
      );
      final path = res?.files.single.path;
      if (path != null) {
        await _loadObjFile(path);
      }
    } catch (e) {
      setState(() => _error = 'Pick error: $e');
    }
  }

  Future<void> _loadObjFile(String path) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final text = await File(path).readAsString();
      final verts = <_Vec3>[];
      final tris = <_Tri>[];

      double minX = double.infinity, maxX = -double.infinity;
      double minY = double.infinity, maxY = -double.infinity;
      double minZ = double.infinity, maxZ = -double.infinity;

      const palette = [
        Color(0xFF7B6C58),
        Color(0xFF695D4E),
        Color(0xFF8C7A62),
        Color(0xFF5D5346),
      ];

      for (final rawLine in text.split('\n')) {
        final line = rawLine.trim();
        if (line.startsWith('v ')) {
          final parts = line.split(RegExp(r'\s+'));
          if (parts.length >= 4) {
            final x = double.tryParse(parts[1]) ?? 0;
            final y = double.tryParse(parts[2]) ?? 0;
            final z = double.tryParse(parts[3]) ?? 0;
            verts.add(_Vec3(x, y, z));
            if (x < minX) minX = x;
            if (x > maxX) maxX = x;
            if (y < minY) minY = y;
            if (y > maxY) maxY = y;
            if (z < minZ) minZ = z;
            if (z > maxZ) maxZ = z;
          }
        } else if (line.startsWith('f ')) {
          final parts = line.split(RegExp(r'\s+')).sublist(1);
          final idx = <int>[];
          for (final p in parts) {
            final vStr = p.split('/').first;
            final vIdx = int.tryParse(vStr);
            if (vIdx == null) continue;
            final resolved = vIdx < 0 ? verts.length + vIdx : vIdx - 1;
            if (resolved >= 0 && resolved < verts.length) {
              idx.add(resolved);
            }
          }
          if (idx.length >= 3) {
            final color = palette[tris.length % palette.length];
            for (int i = 1; i + 1 < idx.length; i++) {
              tris.add(_Tri(verts[idx[0]], verts[idx[i]], verts[idx[i + 1]], color));
              if (tris.length >= 6000) break;
            }
          }
        }
        if (tris.length >= 6000) break;
      }

      if (tris.isEmpty) {
        setState(() {
          _loading = false;
          _error = 'No triangles found in OBJ file.';
        });
        return;
      }

      final cx = (minX + maxX) * 0.5;
      final cy = (minY + maxY) * 0.5;
      final cz = (minZ + maxZ) * 0.5;
      final size = math.max(maxX - minX, math.max(maxY - minY, maxZ - minZ));
      final scale = size > 1e-4 ? (12.0 / size) : 1.0;

      final normalized = tris
          .map((t) => _Tri(
                _Vec3((t.a.x - cx) * scale, (t.a.y - cy) * scale, (t.a.z - cz) * scale),
                _Vec3((t.b.x - cx) * scale, (t.b.y - cy) * scale, (t.b.z - cz) * scale),
                _Vec3((t.c.x - cx) * scale, (t.c.y - cy) * scale, (t.c.z - cz) * scale),
                t.baseColor,
              ))
          .toList();

      setState(() {
        _tris = normalized;
        _mapTitle = path.split('/').last;
        _camX = 0.0;
        _camY = 1.5;
        _camZ = 9.0;
        _yaw = 0.0;
        _pitch = -0.1;
        _loading = false;
      });
    } catch (e) {
      setState(() {
        _loading = false;
        _error = 'Load error: $e';
      });
    }
  }

  List<_Tri> _buildDemoRoom() {
    final tris = <_Tri>[];

    void addQuad(_Vec3 a, _Vec3 b, _Vec3 c, _Vec3 d, Color col) {
      tris.add(_Tri(a, b, c, col));
      tris.add(_Tri(a, c, d, col));
    }

    void addBox(double cx, double cy, double cz, double w, double h, double d, Color col) {
      final hx = w / 2, hy = h / 2, hz = d / 2;
      final p000 = _Vec3(cx - hx, cy - hy, cz - hz);
      final p100 = _Vec3(cx + hx, cy - hy, cz - hz);
      final p110 = _Vec3(cx + hx, cy + hy, cz - hz);
      final p010 = _Vec3(cx - hx, cy + hy, cz - hz);
      final p001 = _Vec3(cx - hx, cy - hy, cz + hz);
      final p101 = _Vec3(cx + hx, cy - hy, cz + hz);
      final p111 = _Vec3(cx + hx, cy + hy, cz + hz);
      final p011 = _Vec3(cx - hx, cy + hy, cz + hz);
      addQuad(p001, p101, p111, p011, col);
      addQuad(p100, p000, p010, p110, col);
      addQuad(p000, p001, p011, p010, col);
      addQuad(p101, p100, p110, p111, col);
      addQuad(p011, p111, p110, p010, col);
      addQuad(p000, p100, p101, p001, col);
    }

    // Floor tiles
    for (int ix = -3; ix < 3; ix++) {
      for (int iz = -3; iz < 3; iz++) {
        final col = ((ix + iz) % 2 == 0)
            ? const Color(0xFF4F3E2E)
            : const Color(0xFF3E3024);
        final x0 = ix * 2.0, z0 = iz * 2.0;
        addQuad(
          _Vec3(x0, 0, z0),
          _Vec3(x0 + 2, 0, z0),
          _Vec3(x0 + 2, 0, z0 + 2),
          _Vec3(x0, 0, z0 + 2),
          col,
        );
      }
    }

    // Walls
    const wall = Color(0xFF6B6254);
    const wallDark = Color(0xFF564E43);
    addQuad(const _Vec3(-6, 0, -6), const _Vec3(6, 0, -6), const _Vec3(6, 4.5, -6), const _Vec3(-6, 4.5, -6), wall);
    addQuad(const _Vec3(-6, 0, 6), const _Vec3(-6, 0, -6), const _Vec3(-6, 4.5, -6), const _Vec3(-6, 4.5, 6), wallDark);
    addQuad(const _Vec3(6, 0, -6), const _Vec3(6, 0, 6), const _Vec3(6, 4.5, 6), const _Vec3(6, 4.5, -6), wallDark);

    // Ceiling
    addQuad(const _Vec3(-6, 4.5, -6), const _Vec3(6, 4.5, -6), const _Vec3(6, 4.5, 6), const _Vec3(-6, 4.5, 6), const Color(0xFF2B241E));

    // Crates / Table / Pillars
    addBox(-3.5, 0.7, -3.5, 1.4, 1.4, 1.4, const Color(0xFF8B633A));
    addBox(-3.5, 2.0, -3.5, 1.1, 1.2, 1.1, const Color(0xFF76522F));
    addBox(3.4, 0.6, -2.5, 1.8, 1.2, 1.2, const Color(0xFF7A5633));
    addBox(0.0, 0.45, -1.5, 2.4, 0.9, 1.2, const Color(0xFF5E4126));
    addBox(-0.9, 0.25, -4.5, 0.7, 0.5, 0.7, const Color(0xFFB54A3A));
    addBox(2.2, 0.85, -4.2, 0.5, 1.7, 0.5, const Color(0xFF475C52));
    return tris;
  }

  Widget _holdButton({
    required IconData icon,
    required VoidCallback onDown,
    required VoidCallback onUp,
  }) {
    return GestureDetector(
      onTapDown: (_) => onDown(),
      onTapUp: (_) => onUp(),
      onTapCancel: onUp,
      child: Container(
        width: 50,
        height: 50,
        decoration: BoxDecoration(
          color: const Color(0xFF263042),
          shape: BoxShape.circle,
          border: Border.all(color: const Color(0xFF4B5D7A)),
        ),
        child: Icon(icon, color: Colors.white),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0D1117),
      appBar: AppBar(
        title: Text(_mapTitle, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'Load .obj file',
            icon: const Icon(Icons.folder_open),
            onPressed: _pickAndLoadObj,
          ),
          IconButton(
            tooltip: 'Wireframe',
            icon: Icon(_wireframe ? Icons.grid_on : Icons.layers),
            onPressed: () => setState(() => _wireframe = !_wireframe),
          ),
          IconButton(
            tooltip: 'Reset camera',
            icon: const Icon(Icons.restart_alt),
            onPressed: _resetCamera,
          ),
        ],
      ),
      body: Focus(
        focusNode: _focusNode,
        autofocus: true,
        onKeyEvent: (node, event) {
          if (event is KeyDownEvent) {
            _pressedKeys.add(event.logicalKey);
          } else if (event is KeyUpEvent) {
            _pressedKeys.remove(event.logicalKey);
          }
          return KeyEventResult.handled;
        },
        child: Column(
          children: [
            Expanded(
              child: GestureDetector(
                onPanUpdate: (d) {
                  setState(() {
                    _yaw += d.delta.dx * 0.008;
                    _pitch = (_pitch - d.delta.dy * 0.006).clamp(-1.2, 1.2);
                  });
                },
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    CustomPaint(
                      painter: _Fps3dPainter(
                        tris: _tris,
                        camX: _camX,
                        camY: _camY,
                        camZ: _camZ,
                        yaw: _yaw,
                        pitch: _pitch,
                        wireframe: _wireframe,
                      ),
                    ),
                    if (_loading)
                      const Center(child: CircularProgressIndicator()),
                    if (_error != null)
                      Positioned(
                        top: 12,
                        left: 12,
                        right: 12,
                        child: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: const Color(0xCC7F1D1D),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            _error!,
                            style: const TextStyle(color: Colors.white),
                          ),
                        ),
                      ),
                    Positioned(
                      top: 10,
                      left: 10,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: const Color(0xAA000000),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          'Tris: ${_tris.length}  |  Pos: (${_camX.toStringAsFixed(1)}, ${_camY.toStringAsFixed(1)}, ${_camZ.toStringAsFixed(1)})',
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              color: const Color(0xFF161B22),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'السرعة: ${_moveSpeed.toStringAsFixed(1)}',
                          style: const TextStyle(color: Colors.white70),
                        ),
                        Slider(
                          value: _moveSpeed,
                          min: 1.0,
                          max: 12.0,
                          onChanged: (v) => setState(() => _moveSpeed = v),
                        ),
                        Row(
                          children: [
                            ElevatedButton.icon(
                              onPressed: () {
                                setState(() {
                                  _moveUp = 0;
                                  _camY += 0.6;
                                });
                              },
                              icon: const Icon(Icons.arrow_upward, size: 16),
                              label: const Text('فوق'),
                            ),
                            const SizedBox(width: 8),
                            ElevatedButton.icon(
                              onPressed: () {
                                setState(() {
                                  _moveUp = 0;
                                  _camY -= 0.6;
                                });
                              },
                              icon: const Icon(Icons.arrow_downward, size: 16),
                              label: const Text('تحت'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _holdButton(
                        icon: Icons.keyboard_arrow_up,
                        onDown: () => _moveForward = 1,
                        onUp: () => _moveForward = 0,
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          _holdButton(
                            icon: Icons.keyboard_arrow_left,
                            onDown: () => _moveRight = -1,
                            onUp: () => _moveRight = 0,
                          ),
                          const SizedBox(width: 38),
                          _holdButton(
                            icon: Icons.keyboard_arrow_right,
                            onDown: () => _moveRight = 1,
                            onUp: () => _moveRight = 0,
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      _holdButton(
                        icon: Icons.keyboard_arrow_down,
                        onDown: () => _moveForward = -1,
                        onUp: () => _moveForward = 0,
                      ),
                    ],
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

class _ProjectedTri {
  final Offset p1, p2, p3;
  final double depth;
  final Color color;
  const _ProjectedTri(this.p1, this.p2, this.p3, this.depth, this.color);
}

class _Fps3dPainter extends CustomPainter {
  final List<_Tri> tris;
  final double camX, camY, camZ, yaw, pitch;
  final bool wireframe;

  const _Fps3dPainter({
    required this.tris,
    required this.camX,
    required this.camY,
    required this.camZ,
    required this.yaw,
    required this.pitch,
    required this.wireframe,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final bg = Paint()..color = const Color(0xFF0A0E14);
    canvas.drawRect(Offset.zero & size, bg);

    final cosY = math.cos(-yaw);
    final sinY = math.sin(-yaw);
    final cosP = math.cos(-pitch);
    final sinP = math.sin(-pitch);

    final f = size.shortestSide * 0.85;
    final cx = size.width * 0.5;
    final cy = size.height * 0.5;
    final lightDir = const _Vec3(0.4, 0.85, 0.5).normalized();

    _Vec3 toCam(_Vec3 v) {
      final dx = v.x - camX;
      final dy = v.y - camY;
      final dz = v.z - camZ;
      final rx = dx * cosY - dz * sinY;
      final rz1 = dx * sinY + dz * cosY;
      final ry = dy * cosP - rz1 * sinP;
      final rz = dy * sinP + rz1 * cosP;
      return _Vec3(rx, ry, -rz);
    }

    Offset project(_Vec3 v) {
      return Offset(cx + (v.x * f) / v.z, cy - (v.y * f) / v.z);
    }

    final projected = <_ProjectedTri>[];
    for (final t in tris) {
      final a = toCam(t.a);
      final b = toCam(t.b);
      final c = toCam(t.c);

      if (a.z <= 0.15 || b.z <= 0.15 || c.z <= 0.15) continue;

      final e1 = t.b - t.a;
      final e2 = t.c - t.a;
      final normal = e1.cross(e2).normalized();
      final lum = 0.35 + 0.65 * normal.dot(lightDir).abs().clamp(0.0, 1.0);

      final r = (t.baseColor.r * 255 * lum).round().clamp(0, 255);
      final g = (t.baseColor.g * 255 * lum).round().clamp(0, 255);
      final bl = (t.baseColor.b * 255 * lum).round().clamp(0, 255);

      projected.add(_ProjectedTri(
        project(a),
        project(b),
        project(c),
        (a.z + b.z + c.z) / 3.0,
        Color.fromARGB(255, r, g, bl),
      ));
    }

    projected.sort((x, y) => y.depth.compareTo(x.depth));

    final fillPaint = Paint()..style = PaintingStyle.fill;
    final wirePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..color = const Color(0xFF4ADE80);

    for (final pt in projected) {
      final path = Path()
        ..moveTo(pt.p1.dx, pt.p1.dy)
        ..lineTo(pt.p2.dx, pt.p2.dy)
        ..lineTo(pt.p3.dx, pt.p3.dy)
        ..close();
      if (!wireframe) {
        fillPaint.color = pt.color;
        canvas.drawPath(path, fillPaint);
      }
      if (wireframe) {
        canvas.drawPath(path, wirePaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _Fps3dPainter old) =>
      old.camX != camX ||
      old.camY != camY ||
      old.camZ != camZ ||
      old.yaw != yaw ||
      old.pitch != pitch ||
      old.wireframe != wireframe ||
      old.tris != tris;
}
