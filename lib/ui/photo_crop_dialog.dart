import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'theme.dart';

/// Opens a pure-Flutter circular profile photo cropper (pan, zoom, 90° rotate).
/// Returns cropped square PNG bytes (ready for CircleAvatar) or null if cancelled.
Future<Uint8List?> showPhotoCropDialog(
  BuildContext context,
  Uint8List imageBytes, {
  String title = 'Crop Profile Photo',
}) {
  return showDialog<Uint8List>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _PhotoCropDialog(imageBytes: imageBytes, title: title),
  );
}

class _PhotoCropDialog extends StatefulWidget {
  final Uint8List imageBytes;
  final String title;
  const _PhotoCropDialog({required this.imageBytes, required this.title});

  @override
  State<_PhotoCropDialog> createState() => _PhotoCropDialogState();
}

class _PhotoCropDialogState extends State<_PhotoCropDialog> {
  static const double _viewport = 276.0;
  final GlobalKey _boundaryKey = GlobalKey();

  double _imgW = 0;
  double _imgH = 0;
  bool _decoded = false;
  String? _decodeError;

  double _zoom = 1.0;
  int _quarterTurns = 0; // 0, 1, 2, 3
  Offset _offset = Offset.zero;
  double _startZoom = 1.0;
  Offset _startFocal = Offset.zero;
  Offset _startOffset = Offset.zero;
  bool _dragging = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _decodeDimensions();
  }

  Future<void> _decodeDimensions() async {
    try {
      final codec = await ui.instantiateImageCodec(widget.imageBytes);
      final frame = await codec.getNextFrame();
      final w = frame.image.width.toDouble();
      final h = frame.image.height.toDouble();
      frame.image.dispose();
      codec.dispose();
      if (!mounted) return;
      setState(() {
        _imgW = w > 0 ? w : 1;
        _imgH = h > 0 ? h : 1;
        _decoded = true;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _decodeError = 'Unable to open this image. Try another photo.');
    }
  }

  double _baseScale(int turns) {
    if (!_decoded) return 1.0;
    final rw = turns.isOdd ? _imgH : _imgW;
    final rh = turns.isOdd ? _imgW : _imgH;
    return math.max(_viewport / rw, _viewport / rh);
  }

  Offset _clampOffset(Offset raw, double zoom, int turns) {
    if (!_decoded) return Offset.zero;
    final rw = turns.isOdd ? _imgH : _imgW;
    final rh = turns.isOdd ? _imgW : _imgH;
    final bs = math.max(_viewport / rw, _viewport / rh);
    final maxX = math.max(0.0, (rw * bs * zoom - _viewport) / 2.0);
    final maxY = math.max(0.0, (rh * bs * zoom - _viewport) / 2.0);
    return Offset(
      raw.dx.clamp(-maxX, maxX).toDouble(),
      raw.dy.clamp(-maxY, maxY).toDouble(),
    );
  }

  void _setZoom(double next) {
    final z = next.clamp(1.0, 3.0).toDouble();
    setState(() {
      _zoom = z;
      _offset = _clampOffset(_offset, z, _quarterTurns);
    });
  }

  void _rotate90() {
    final nextTurns = (_quarterTurns + 1) % 4;
    setState(() {
      _quarterTurns = nextTurns;
      _offset = _clampOffset(_offset, _zoom, nextTurns);
    });
  }

  void _reset() {
    setState(() {
      _zoom = 1.0;
      _quarterTurns = 0;
      _offset = Offset.zero;
    });
  }

  Future<void> _exportCrop() async {
    if (!_decoded || _saving) return;
    setState(() => _saving = true);
    try {
      await WidgetsBinding.instance.endOfFrame;
      final boundary = _boundaryKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) {
        if (mounted) Navigator.pop(context, widget.imageBytes);
        return;
      }
      final image = await boundary.toImage(pixelRatio: 2.0);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (!mounted) return;
      if (data == null) {
        Navigator.pop(context, widget.imageBytes);
        return;
      }
      Navigator.pop(context, data.buffer.asUint8List());
    } catch (_) {
      if (mounted) Navigator.pop(context, widget.imageBytes);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bs = _baseScale(_quarterTurns);
    final dispW = _decoded ? _imgW * bs * _zoom : _viewport;
    final dispH = _decoded ? _imgH * bs * _zoom : _viewport;

    return Dialog(
      backgroundColor: C.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(widget.title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                        const SizedBox(height: 2),
                        Text(
                          'Drag to reposition, pinch/slide to zoom, or rotate',
                          style: TextStyle(color: C.mute, fontSize: 11.5),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: _saving ? null : () => Navigator.pop(context),
                    icon: const Icon(Icons.close, size: 20),
                    tooltip: 'Cancel',
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Center(
                child: _decodeError != null
                    ? Container(
                        width: _viewport,
                        height: _viewport,
                        alignment: Alignment.center,
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: C.card2,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: C.line),
                        ),
                        child: Text(_decodeError!, textAlign: TextAlign.center, style: TextStyle(color: C.red, fontSize: 12.5)),
                      )
                    : SizedBox(
                        width: _viewport,
                        height: _viewport,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(20),
                          child: GestureDetector(
                            onScaleStart: (d) {
                              _startZoom = _zoom;
                              _startFocal = d.focalPoint;
                              _startOffset = _offset;
                              setState(() => _dragging = true);
                            },
                            onScaleUpdate: (d) {
                              if (!_decoded) return;
                              final nextZ = (_startZoom * d.scale).clamp(1.0, 3.0).toDouble();
                              final delta = d.focalPoint - _startFocal;
                              setState(() {
                                _zoom = nextZ;
                                _offset = _clampOffset(_startOffset + delta, nextZ, _quarterTurns);
                              });
                            },
                            onScaleEnd: (_) => setState(() => _dragging = false),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                // Clean RepaintBoundary containing ONLY the cropped image
                                RepaintBoundary(
                                  key: _boundaryKey,
                                  child: Container(
                                    color: const Color(0xFF0F172A),
                                    child: _decoded
                                        ? ClipRect(
                                            child: OverflowBox(
                                              minWidth: 0,
                                              minHeight: 0,
                                              maxWidth: double.infinity,
                                              maxHeight: double.infinity,
                                              child: Transform.translate(
                                                offset: _offset,
                                                child: Transform.rotate(
                                                  angle: _quarterTurns * math.pi / 2.0,
                                                  child: Image.memory(
                                                    widget.imageBytes,
                                                    width: dispW,
                                                    height: dispH,
                                                    fit: BoxFit.fill,
                                                    filterQuality: FilterQuality.high,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          )
                                        : const Center(child: CircularProgressIndicator(strokeWidth: 2.5)),
                                  ),
                                ),
                                // Circular dimmed preview mask overlay (excluded from exported crop)
                                IgnorePointer(
                                  child: CustomPaint(
                                    painter: _CircleCropMaskPainter(showGrid: _dragging),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  IconButton(
                    onPressed: _zoom <= 1.0 ? null : () => _setZoom(_zoom - 0.15),
                    icon: const Icon(Icons.zoom_out, size: 20),
                    tooltip: 'Zoom out',
                  ),
                  Expanded(
                    child: Slider(
                      value: _zoom,
                      min: 1.0,
                      max: 3.0,
                      activeColor: C.orange,
                      onChanged: _decoded ? _setZoom : null,
                    ),
                  ),
                  IconButton(
                    onPressed: _zoom >= 3.0 ? null : () => _setZoom(_zoom + 0.15),
                    icon: const Icon(Icons.zoom_in, size: 20),
                    tooltip: 'Zoom in',
                  ),
                  SizedBox(
                    width: 38,
                    child: Text(
                      '${_zoom.toStringAsFixed(1)}x',
                      textAlign: TextAlign.right,
                      style: TextStyle(fontFamilyFallback: kMono, fontSize: 12, fontWeight: FontWeight.w700, color: C.mute),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  OutlinedButton.icon(
                    onPressed: _decoded ? _rotate90 : null,
                    icon: const Icon(Icons.rotate_right, size: 17),
                    label: const Text('Rotate 90°'),
                  ),
                  const SizedBox(width: 10),
                  OutlinedButton.icon(
                    onPressed: _decoded ? _reset : null,
                    icon: const Icon(Icons.refresh, size: 17),
                    label: const Text('Reset'),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: TextButton(
                      onPressed: _saving ? null : () => Navigator.pop(context),
                      style: TextButton.styleFrom(
                        backgroundColor: C.chip,
                        foregroundColor: C.text,
                        minimumSize: const Size.fromHeight(44),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                      child: const Text('Cancel', style: TextStyle(fontWeight: FontWeight.w700)),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: (!_decoded || _saving || _decodeError != null) ? null : _exportCrop,
                      icon: _saving
                          ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                          : const Icon(Icons.check, size: 18),
                      label: const Text('Save Photo', style: TextStyle(fontWeight: FontWeight.w800)),
                      style: FilledButton.styleFrom(
                        backgroundColor: C.orange,
                        foregroundColor: Colors.white,
                        minimumSize: const Size.fromHeight(44),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CircleCropMaskPainter extends CustomPainter {
  final bool showGrid;
  const _CircleCropMaskPainter({required this.showGrid});

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final center = rect.center;
    final radius = math.min(size.width, size.height) / 2.0 - 2.0;

    final scrimPath = Path()
      ..addRect(rect)
      ..addOval(Rect.fromCircle(center: center, radius: radius))
      ..fillType = PathFillType.evenOdd;

    canvas.drawPath(scrimPath, Paint()..color = const Color(0x8A0F172A));

    if (showGrid) {
      canvas.save();
      canvas.clipPath(Path()..addOval(Rect.fromCircle(center: center, radius: radius)));
      final gp = Paint()
        ..color = const Color(0x55FFFFFF)
        ..strokeWidth = 0.8;
      canvas.drawLine(Offset(size.width / 3, 0), Offset(size.width / 3, size.height), gp);
      canvas.drawLine(Offset(size.width * 2 / 3, 0), Offset(size.width * 2 / 3, size.height), gp);
      canvas.drawLine(Offset(0, size.height / 3), Offset(size.width, size.height / 3), gp);
      canvas.drawLine(Offset(0, size.height * 2 / 3), Offset(size.width, size.height * 2 / 3), gp);
      canvas.restore();
    }

    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..color = const Color(0xEEFFFFFF),
    );
  }

  @override
  bool shouldRepaint(covariant _CircleCropMaskPainter old) => old.showGrid != showGrid;
}
