import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:math_tutor_whiteboard/ink_rendering.dart';
import 'package:math_tutor_whiteboard/types/types.dart';
import 'package:math_tutor_whiteboard/whiteboard_controller.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:flutter/gestures.dart';

DrawingData point(double x, double y) => DrawingData(
    userID: 'student', point: PointVector(x, y, 0.5),
    penType: PenType.pen, strokeWidth: 2, color: Colors.black);
List<DrawingData> stroke(int i) => [
  point(i.toDouble(), 10), point(i + 1.0, 20), point(i + 3.0, 24),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('1000 completed paths are reused; only the changed stroke is recomputed', () {
    final cache = InkStrokePathCache();
    final done = [for (var i = 0; i < 1000; i++) stroke(i)];
    for (final s in done) { cache.pathFor(s); }
    expect(cache.computedPathCount, 1000);
    final active = stroke(1001);
    for (var i = 0; i < 200; i++) {
      active.add(point(1001 + i.toDouble(), 30));
      cache.pathFor(active);
      for (final s in done) { cache.pathFor(s); }
    }
    expect(cache.computedPathCount, 1200);
  });

  test('only the changed vector chunk is recorded; undo removes chunks', () {
    final paths = InkStrokePathCache();
    final cache = InkPictureCache(paths, chunkSize: 8);
    addTearDown(cache.dispose);
    final strokes = [for (var i = 0; i < 64; i++) stroke(i)];
    void paint(List<List<DrawingData>> data) {
      final recorder = ui.PictureRecorder();
      cache.paint(Canvas(recorder), const Size(400, 2800), data);
      recorder.endRecording().dispose();
    }
    paint(strokes);
    expect(cache.recordedChunkCount, 8);
    paint(strokes);
    expect(cache.recordedChunkCount, 8);
    strokes.add(stroke(64));
    paint(strokes);
    expect(cache.recordedChunkCount, 9);
    strokes[2].add(point(5, 40));
    paint(strokes);
    expect(cache.recordedChunkCount, 10);
    paint(strokes.take(56).toList());
    expect(cache.recordedChunkCount, 10);
  });

  test('visible vector ink preserves undo, redo and deletion order', () {
    final a = stroke(1), b = stroke(2);
    final data = {'s': [a, b, <DrawingData>[]]};
    final deleted = {'s': {3: 0}};
    expect(visibleInkStrokes(data, {'s': 1}, deleted), [a]);
    expect(visibleInkStrokes(data, {'s': 2}, deleted), [a, b]);
    expect(visibleInkStrokes(data, {'s': 3}, deleted), [b]);
  });

  test('single remaining finger can draw after a second finger lifts', () {
    final c = WhiteboardController(recordDuration: const Duration(minutes: 20));
    addTearDown(c.dispose);
    c.addPointer(pointer: 1, deviceKind: PointerDeviceKind.touch);
    c.addPointer(pointer: 2, deviceKind: PointerDeviceKind.touch);
    expect(c.isInMultiplePointers, isTrue);
    c.popPointer(pointer: 2, deviceKind: PointerDeviceKind.touch);
    expect(c.isInMultiplePointers, isFalse);
    expect(c.activeDrawingPointerId, 1);
  });
}
