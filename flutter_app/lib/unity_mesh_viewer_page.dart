import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'unity_mesh_parser.dart';

class UnityMeshViewerPage extends StatefulWidget {
  final UnityMeshData mesh;

  const UnityMeshViewerPage({super.key, required this.mesh});

  @override
  State<UnityMeshViewerPage> createState() => _UnityMeshViewerPageState();
}

class _UnityMeshViewerPageState extends State<UnityMeshViewerPage> {
  double _yaw = 0.6;
  double _pitch = 0.35;
  double _zoom = 1.0;
  bool _wireframe = true;

  Future<void> _exportObj() async {
    try {
      final objText = widget.mesh.toObjString();
      final bytes = Uint8List.fromList(utf8.encode(objText));
      final safeName = widget.mesh.name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      final path = await FilePicker.platform.saveFile(
        dialogTitle: 'حفظ المجسم كـ OBJ',
        fileName: '$safeName.obj',
        bytes: bytes,
      );
      if (!mounted) return;
      if (path != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تم تصدير $safeName.obj بنجاح')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذر التصدير: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.mesh;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: Text(m.name, overflow: TextOverflow.ellipsis),
          actions: [
            IconButton(
              tooltip: _wireframe ? 'تفعيل التظليل' : 'تفعيل الشبكة السلكية',
              icon: Icon(_wireframe ? Icons.grid_on_rounded : Icons.view_in_ar_rounded),
              onPressed: () => setState(() => _wireframe = !_wireframe),
            ),
            IconButton(
              tooltip: 'إعادة ضبط الزاوية',
              icon: const Icon(Icons.refresh_rounded),
              onPressed: () => setState(() {
                _yaw = 0.6;
                _pitch = 0.35;
                _zoom = 1.0;
              }),
            ),
          ],
        ),
        body: Column(
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              color: const Color(0xFF151C2C),
              child: Text(
                'النقاط (Vertices): ${m.vertexCount} • المثلثات (Triangles): ${m.triangleCount} • اسحب للتدوير',
                style: const TextStyle(fontSize: 12, color: Colors.white70),
                textAlign: TextAlign.center,
              ),
            ),
            Expanded(
              child: GestureDetector(
                onPanUpdate: (d) {
                  setState(() {
                    _yaw += d.delta.dx * 0.012;
                    _pitch = (_pitch + d.delta.dy * 0.012).clamp(-1.45, 1.45);
                  });
                },
                child: Container(
                  color: const Color(0xFF0B0F17),
                  width: double.infinity,
                  child: CustomPaint(
                    painter: _MeshPainter(
                      mesh: m,
                      yaw: _yaw,
                      pitch: _pitch,
                      zoom: _zoom,
                      wireframe: _wireframe,
                    ),
                  ),
                ),
              ),
            ),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    IconButton(
                      onPressed: () => setState(() => _zoom = (_zoom * 0.8).clamp(0.25, 6.0)),
                      icon: const Icon(Icons.zoom_out_rounded),
                    ),
                    Expanded(
                      child: Slider(
                        value: _zoom,
                        min: 0.25,
                        max: 6.0,
                        onChanged: (v) => setState(() => _zoom = v),
                      ),
                    ),
                    IconButton(
                      onPressed: () => setState(() => _zoom = (_zoom * 1.25).clamp(0.25, 6.0)),
                      icon: const Icon(Icons.zoom_in_rounded),
                    ),
                    const SizedBox(width: 6),
                    FilledButton.icon(
                      onPressed: _exportObj,
                      icon: const Icon(Icons.download_rounded),
                      label: const Text('تصدير OBJ'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MeshPainter extends CustomPainter {
  final UnityMeshData mesh;
  final double yaw;
  final double pitch;
  final double zoom;
  final bool wireframe;

  _MeshPainter({
    required this.mesh,
    required this.yaw,
    required this.pitch,
    required this.zoom,
    required this.wireframe,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final verts = mesh.vertices;
    final indices = mesh.indices;
    if (verts.length < 9 || indices.length < 3) return;

    double minX = verts[0], maxX = verts[0];
    double minY = verts[1], maxY = verts[1];
    double minZ = verts[2], maxZ = verts[2];
    for (int i = 3; i + 2 < verts.length; i += 3) {
      if (verts[i] < minX) minX = verts[i];
      if (verts[i] > maxX) maxX = verts[i];
      if (verts[i + 1] < minY) minY = verts[i + 1];
      if (verts[i + 1] > maxY) maxY = verts[i + 1];
      if (verts[i + 2] < minZ) minZ = verts[i + 2];
      if (verts[i + 2] > maxZ) maxZ = verts[i + 2];
    }

    final cx = (minX + maxX) * 0.5;
    final cy = (minY + maxY) * 0.5;
    final cz = (minZ + maxZ) * 0.5;
    final extent = max(max(maxX - minX, maxY - minY), maxZ - minZ);
    final scale = (min(size.width, size.height) * 0.72 * zoom) / (extent == 0 ? 1 : extent);

    final cosY = cos(yaw), sinY = sin(yaw);
    final cosP = cos(pitch), sinP = sin(pitch);
    final ox = size.width * 0.5;
    final oy = size.height * 0.5;

    final count = verts.length ~/ 3;
    final px = Float64List(count);
    final py = Float64List(count);
    final pz = Float64List(count);

    for (int i = 0; i < count; i++) {
      final vx = verts[i * 3] - cx;
      final vy = verts[i * 3 + 1] - cy;
      final vz = verts[i * 3 + 2] - cz;

      final rx = vx * cosY - vz * sinY;
      final rz0 = vx * sinY + vz * cosY;
      final ry = vy * cosP - rz0 * sinP;
      final rz = vy * sinP + rz0 * cosP;

      px[i] = ox + rx * scale;
      py[i] = oy - ry * scale;
      pz[i] = rz;
    }

    final step = indices.length > 18000 ? 6 : 3;
    final wirePaint = Paint()
      ..color = const Color(0xFF38BDF8).withValues(alpha: 0.7)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8;

    final fillPaint = Paint()..style = PaintingStyle.fill;

    for (int i = 0; i + 2 < indices.length; i += step) {
      final a = indices[i];
      final b = indices[i + 1];
      final c = indices[i + 2];
      if (a >= count || b >= count || c >= count) continue;

      final path = Path()
        ..moveTo(px[a], py[a])
        ..lineTo(px[b], py[b])
        ..lineTo(px[c], py[c])
        ..close();

      if (!wireframe) {
        final avgZ = (pz[a] + pz[b] + pz[c]) / 3;
        final shade = (0.35 + (avgZ / (extent == 0 ? 1 : extent)).clamp(-0.3, 0.5)).clamp(0.15, 0.9);
        fillPaint.color = Color.fromARGB(
          220,
          (40 * shade).round(),
          (150 * shade).round(),
          (220 * shade).round(),
        );
        canvas.drawPath(path, fillPaint);
      }
      canvas.drawPath(path, wirePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _MeshPainter old) {
    return old.yaw != yaw || old.pitch != pitch || old.zoom != zoom || old.wireframe != wireframe;
  }
}
