import 'package:flutter/material.dart';

class DetectionBox {
  final Rect rect;
  final String label;
  final double confidence;
  DetectionBox({required this.rect, required this.label, required this.confidence});
}

class DetectionOverlay extends StatelessWidget {
  final List<DetectionBox> detections;
  final Size previewSize;
  const DetectionOverlay({super.key, required this.detections, required this.previewSize});

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _DetectionPainter(detections: detections, previewSize: previewSize),
      size: Size.infinite,
    );
  }
}

class _DetectionPainter extends CustomPainter {
  final List<DetectionBox> detections;
  final Size previewSize;

  _DetectionPainter({required this.detections, required this.previewSize});

  @override
  void paint(Canvas canvas, Size size) {
    final double scaleX = size.width / previewSize.width;
    final double scaleY = size.height / previewSize.height;
    final Paint boxPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = Colors.redAccent;

    for (final d in detections) {
      final Rect scaled = Rect.fromLTRB(
        d.rect.left * scaleX,
        d.rect.top * scaleY,
        d.rect.right * scaleX,
        d.rect.bottom * scaleY,
      );
      canvas.drawRect(scaled, boxPaint);

      final String label = "${d.label} ${(d.confidence * 100).toStringAsFixed(0)}%";
      final TextPainter tp = TextPainter(
        text: TextSpan(
          text: label,
          style: const TextStyle(color: Colors.white, fontSize: 12, backgroundColor: Colors.black87),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(scaled.left, scaled.top - tp.height));
    }
  }

  @override
  bool shouldRepaint(covariant _DetectionPainter oldDelegate) {
    return oldDelegate.detections != detections || oldDelegate.previewSize != previewSize;
  }
}


