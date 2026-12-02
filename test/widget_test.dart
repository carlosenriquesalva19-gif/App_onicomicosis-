import 'package:flutter_test/flutter_test.dart';

import 'package:app_movil/main.dart';
import 'package:app_movil/yolo_service.dart';

void main() {
  test('OnicoScan root widget can be created', () {
    expect(const OnicoApp(), isA<OnicoApp>());
  });

  test('parses normalized nail detection boxes from the API', () {
    final result = NailDetectionResult.fromMap({
      'width': 120,
      'height': 80,
      'inference_ms': 12.5,
      'detections': [
        {'x1': 0.1, 'y1': 0.125, 'x2': 0.6, 'y2': 0.625, 'confidence': 0.91},
      ],
    });

    expect(result.width, 120);
    expect(result.height, 80);
    expect(result.detections.single.x1, 0.1);
    expect(result.detections.single.confidence, 0.91);
  });

  test('rejects a detection response with a missing dimensions field', () {
    expect(
      () => NailDetectionResult.fromMap({
        'width': 120,
        'inference_ms': 12.5,
        'detections': [],
      }),
      throwsFormatException,
    );
  });
}
