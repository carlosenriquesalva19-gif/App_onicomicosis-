import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'yolo_service.dart';

class NailDetectionPainter extends CustomPainter {
  const NailDetectionPainter(this.result);

  final NailDetectionResult result;

  @override
  void paint(Canvas canvas, Size size) {
    if (result.width <= 0 || result.height <= 0) return;
    final source = Size(result.width.toDouble(), result.height.toDouble());
    final scale = math.max(
      size.width / source.width,
      size.height / source.height,
    );
    final offsetX = (size.width - source.width * scale) / 2;
    final offsetY = (size.height - source.height * scale) / 2;
    final border = Paint()
      ..color = const Color(0xFF18D18B)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3;

    for (final detection in result.detections) {
      final rect = Rect.fromLTRB(
        offsetX + detection.x1 * source.width * scale,
        offsetY + detection.y1 * source.height * scale,
        offsetX + detection.x2 * source.width * scale,
        offsetY + detection.y2 * source.height * scale,
      );
      canvas.drawRect(rect, border);
      final label = TextPainter(
        text: TextSpan(
          text: 'Uña ${(detection.confidence * 100).round()}%',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 12,
            fontWeight: FontWeight.w700,
            backgroundColor: Color(0xFF087443),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      label.paint(
        canvas,
        Offset(
          rect.left.clamp(0, size.width - label.width),
          (rect.top - label.height).clamp(0, size.height - label.height),
        ),
      );
    }
  }

  @override
  bool shouldRepaint(NailDetectionPainter oldDelegate) =>
      oldDelegate.result != result;
}
