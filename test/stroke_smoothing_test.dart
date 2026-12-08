import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:math_tutor_whiteboard/stroke_smoothing.dart';
import 'package:perfect_freehand/perfect_freehand.dart';

void main() {
  test('좌표 사이가 멀면 곡선 위 점을 채우고 원래 좌표는 그대로 둔다', () {
    final input = [
      PointVector(0, 0, 0.5),
      PointVector(30, 0, 0.5),
      PointVector(30, 30, 0.5),
    ];
    final out = densifyStrokePoints(input, spacing: 5);
    expect(out.length, greaterThan(input.length));
    for (final p in input) {
      expect(out.any((q) => q.x == p.x && q.y == p.y), isTrue);
    }
    expect(out.first.x, 0);
    expect(out.last.y, 30);
  });

  test('좌표가 촘촘하면 점을 더하지 않는다', () {
    final input = [PointVector(0, 0), PointVector(1, 0), PointVector(2, 0)];
    expect(densifyStrokePoints(input, spacing: 5).length, 3);
  });

  test('한 구간에 넣는 점은 상한을 넘지 않는다', () {
    final input = [PointVector(0, 0), PointVector(1000, 0), PointVector(1001, 0)];
    final out = densifyStrokePoints(input, spacing: 1, maxInsertPerSegment: 8);
    expect(out.length, lessThanOrEqualTo(3 + 8 + 1));
  });

  test('외곽선 경로는 점 수에 상관없이 만들어진다', () {
    expect(strokeOutlinePath(const [], 2).getBounds().isEmpty, isTrue);
    expect(strokeOutlinePath(const [Offset(5, 5)], 2).getBounds().width, greaterThan(0));
    final square = strokeOutlinePath(const [
      Offset(0, 0), Offset(10, 0), Offset(10, 10), Offset(0, 10),
    ], 2);
    final bounds = square.getBounds();
    expect(bounds.width, greaterThan(0));
    expect(bounds.height, greaterThan(0));
  });
}
