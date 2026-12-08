import 'dart:math' as math;
import 'dart:ui';

import 'package:perfect_freehand/perfect_freehand.dart';

/// [SMOOTH-CURVE-20261208-01] 2026-12-08 대표 보고(폰에서 판서가 꺾임):
/// 폰은 1초에 받는 펜 좌표가 적어, 빨리 쓰면 좌표 사이가 멀어지고 그 사이를 직선으로 이어 꺾여 보였다.
/// 원래 좌표는 그대로 두고, 좌표 사이가 [spacing] 보다 멀면 Catmull-Rom 곡선 위의 점을 채워 넣는다.
/// 한 구간에 넣는 점은 [maxInsertPerSegment] 개로 제한해 계산량이 크게 늘지 않게 한다.
List<PointVector> densifyStrokePoints(
  List<PointVector> input, {
  required double spacing,
  int maxInsertPerSegment = 8,
}) {
  if (input.length < 3 || !(spacing > 0)) return input;
  final out = <PointVector>[input.first];
  for (var i = 0; i < input.length - 1; i++) {
    final p0 = input[i == 0 ? 0 : i - 1];
    final p1 = input[i];
    final p2 = input[i + 1];
    final p3 = input[i + 2 < input.length ? i + 2 : i + 1];
    final dx = p2.x - p1.x, dy = p2.y - p1.y;
    final distance = math.sqrt(dx * dx + dy * dy);
    final count = math.min(maxInsertPerSegment, (distance / spacing).floor());
    for (var k = 1; k <= count; k++) {
      out.add(_catmullRom(p0, p1, p2, p3, k / (count + 1)));
    }
    out.add(p2);
  }
  return out;
}

PointVector _catmullRom(
  PointVector p0,
  PointVector p1,
  PointVector p2,
  PointVector p3,
  double t,
) {
  final t2 = t * t, t3 = t2 * t;
  double axis(double a, double b, double c, double d) =>
      0.5 *
      ((2 * b) +
          (-a + c) * t +
          (2 * a - 5 * b + 4 * c - d) * t2 +
          (-a + 3 * b - 3 * c + d) * t3);
  final pressure1 = p1.pressure, pressure2 = p2.pressure;
  final pressure = pressure1 == null || pressure2 == null
      ? (pressure1 ?? pressure2)
      : pressure1 + (pressure2 - pressure1) * t;
  return PointVector(
    axis(p0.x, p1.x, p2.x, p3.x),
    axis(p0.y, p1.y, p2.y, p3.y),
    pressure,
  );
}

/// 획 외곽선(perfect_freehand [getStroke] 결과)을 곡선 경로로 만든다.
/// 이웃한 두 점의 중점을 지나고 각 점을 제어점으로 삼는 2차 곡선으로 이어,
/// 외곽선 꼭짓점이 모나게 보이지 않는다(perfect_freehand 권장 그리기 방식과 같다).
Path strokeOutlinePath(List<Offset> outline, double strokeWidth) {
  final path = Path();
  if (outline.isEmpty) return path;
  if (outline.length == 1) {
    return path
      ..addOval(Rect.fromCircle(center: outline.first, radius: strokeWidth));
  }
  if (outline.length == 2) {
    return path
      ..moveTo(outline[0].dx, outline[0].dy)
      ..lineTo(outline[1].dx, outline[1].dy);
  }
  Offset mid(Offset a, Offset b) => Offset((a.dx + b.dx) / 2, (a.dy + b.dy) / 2);
  final start = mid(outline[0], outline[1]);
  path.moveTo(start.dx, start.dy);
  for (var i = 1; i < outline.length; i++) {
    final current = outline[i];
    final next = mid(current, outline[(i + 1) % outline.length]);
    path.quadraticBezierTo(current.dx, current.dy, next.dx, next.dy);
  }
  // 마지막 중점(마지막·첫 점 사이)에서 첫 점을 제어점으로 시작 중점까지 닫는다.
  path.quadraticBezierTo(outline.first.dx, outline.first.dy, start.dx, start.dy);
  path.close();
  return path;
}
