import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'common_widgets.dart';

/// Interactive HSV colour wheel picker dialog for selecting any custom accent colour.
Future<Color?> showColorWheelDialog(BuildContext context, Color initial) {
  return showLocoBlurDialog<Color>(
    context: context,
    builder: (ctx) => _ColorWheelDialog(initial: initial),
  );
}

class _ColorWheelDialog extends StatefulWidget {
  final Color initial;
  const _ColorWheelDialog({required this.initial});

  @override
  State<_ColorWheelDialog> createState() => _ColorWheelDialogState();
}

class _ColorWheelDialogState extends State<_ColorWheelDialog> {
  late HSVColor _hsv;

  @override
  void initState() {
    super.initState();
    _hsv = HSVColor.fromColor(widget.initial);
  }

  void _updateFromOffset(Offset localPos, double size) {
    final center = Offset(size / 2, size / 2);
    final radius = size / 2;
    final delta = localPos - center;
    final dist = delta.distance;
    final sat = (dist / radius).clamp(0.0, 1.0);
    var angle = math.atan2(delta.dy, delta.dx) * 180.0 / math.pi;
    if (angle < 0) angle += 360.0;
    setState(() {
      _hsv = _hsv.withHue(angle).withSaturation(sat);
    });
  }

  String _toHex(Color c) {
    final r = (c.r * 255).round().toRadixString(16).padLeft(2, '0');
    final g = (c.g * 255).round().toRadixString(16).padLeft(2, '0');
    final b = (c.b * 255).round().toRadixString(16).padLeft(2, '0');
    return '#${(r + g + b).toUpperCase()}';
  }

  @override
  Widget build(BuildContext context) {
    final current = _hsv.toColor();
    const double wheelSize = 230;
    final angleRad = _hsv.hue * math.pi / 180.0;
    final markerR = _hsv.saturation * (wheelSize / 2);
    final markerX = (wheelSize / 2) + math.cos(angleRad) * markerR;
    final markerY = (wheelSize / 2) + math.sin(angleRad) * markerR;

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      title: Row(
        children: [
          Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              color: current,
              shape: BoxShape.circle,
              border: Border.all(color: Theme.of(context).dividerColor),
            ),
          ),
          const SizedBox(width: 10),
          const Text('Pick Accent Colour'),
        ],
      ),
      content: SizedBox(
        width: 280,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            GestureDetector(
              onPanDown: (d) => _updateFromOffset(d.localPosition, wheelSize),
              onPanUpdate: (d) => _updateFromOffset(d.localPosition, wheelSize),
              child: SizedBox(
                width: wheelSize,
                height: wheelSize,
                child: Stack(
                  children: [
                    CustomPaint(
                      size: const Size(wheelSize, wheelSize),
                      painter: _HsvWheelPainter(value: _hsv.value),
                    ),
                    Positioned(
                      left: markerX - 11,
                      top: markerY - 11,
                      child: Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: current,
                          border: Border.all(color: Colors.white, width: 3),
                          boxShadow: const [
                            BoxShadow(color: Colors.black38, blurRadius: 4),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                const Icon(Icons.brightness_6_outlined, size: 18),
                Expanded(
                  child: Slider(
                    value: _hsv.value,
                    min: 0.25,
                    max: 1.0,
                    activeColor: current,
                    onChanged: (v) => setState(() => _hsv = _hsv.withValue(v)),
                  ),
                ),
                Text(
                  _toHex(current),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: () => Navigator.pop(context, current),
          style: ElevatedButton.styleFrom(backgroundColor: current),
          child: const Text('Apply'),
        ),
      ],
    );
  }
}

class _HsvWheelPainter extends CustomPainter {
  final double value;
  const _HsvWheelPainter({required this.value});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2;

    final sweepColors = [
      for (var deg = 0; deg <= 360; deg += 30)
        HSVColor.fromAHSV(1, deg.toDouble() % 360, 1, value).toColor(),
    ];
    final huePaint = Paint()
      ..shader = SweepGradient(colors: sweepColors).createShader(
        Rect.fromCircle(center: center, radius: radius),
      );
    canvas.drawCircle(center, radius, huePaint);

    final satPaint = Paint()
      ..shader = RadialGradient(
        colors: [
          HSVColor.fromAHSV(1, 0, 0, value).toColor(),
          HSVColor.fromAHSV(0, 0, 0, value).toColor(),
        ],
      ).createShader(Rect.fromCircle(center: center, radius: radius));
    canvas.drawCircle(center, radius, satPaint);
  }

  @override
  bool shouldRepaint(covariant _HsvWheelPainter oldDelegate) =>
      oldDelegate.value != value;
}
