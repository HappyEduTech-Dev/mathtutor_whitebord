import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'stroke_smoothing.dart';
import 'types/types.dart';

/// Reuse geometry of completed strokes. Original coordinates and pressure
/// stay untouched for live sharing, recording and grading.
class InkStrokePathCache {
  final _entries = Expando<_PathEntry>();
  int computedPathCount = 0;

  Path pathFor(List<DrawingData> stroke) {
    if (stroke.isEmpty) return Path();
    final cached = _entries[stroke];
    if (cached != null && cached.length == stroke.length &&
        identical(cached.first, stroke.first) &&
        identical(cached.last, stroke.last)) {
      return cached.path;
    }
    final first = stroke.first;
    final points = getStroke(
      densifyStrokePoints(stroke.map((e) => e.point).toList(),
          spacing: math.max(1.5, first.strokeWidth * 0.75)),
      options: StrokeOptions(
        size: first.strokeWidth,
        thinning: first.penType == PenType.pen ? 0.5 : 0.0,
      ),
    );
    final path = strokeOutlinePath(
      [for (final p in points) Offset(p.dx, p.dy)], first.strokeWidth,
    );
    computedPathCount++;
    _entries[stroke] = _PathEntry(stroke.length, first, stroke.last, path);
    return path;
  }
}

class _PathEntry {
  final int length;
  final DrawingData first, last;
  final Path path;
  _PathEntry(this.length, this.first, this.last, this.path);
}

/// Respect undo/redo and stroke erasure in O(strokes + deletions).
List<List<DrawingData>> visibleInkStrokes(
  Map<String, List<List<DrawingData>>> data,
  Map<String, int> cursors,
  Map<String, Map<int, int>> deletions,
) {
  final result = <List<DrawingData>>[];
  for (final entry in data.entries) {
    final cursor = math.max(0, math.min(cursors[entry.key] ?? 0, entry.value.length));
    final removed = <int>{
      for (final d in (deletions[entry.key] ?? const <int,int>{}).entries)
        if (d.key <= cursor) d.value,
    };
    for (var i = 0; i < cursor; i++) {
      if (!removed.contains(i) && entry.value[i].isNotEmpty) result.add(entry.value[i]);
    }
  }
  return result;
}

bool _hasEraser(List<List<DrawingData>> strokes) =>
    strokes.any((s) => s.isNotEmpty && s.first.penType == PenType.penEraser);

void _drawStroke(Canvas canvas, List<DrawingData> stroke, InkStrokePathCache paths) {
  if (stroke.isEmpty) return;
  final first = stroke.first;
  final paint = Paint()
    ..color = first.penType == PenType.highlighter
        ? first.color.withValues(alpha: 0.5) : first.color
    ..strokeCap = first.penType == PenType.pen ? StrokeCap.round : StrokeCap.square
    ..style = PaintingStyle.fill
    ..strokeWidth = first.strokeWidth
    ..isAntiAlias = true;
  if (first.penType == PenType.penEraser) {
    paint.blendMode = BlendMode.clear;
    paint.style = PaintingStyle.stroke;
  }
  canvas.drawPath(paths.pathFor(stroke), paint);
}

/// Record completed ink in bounded vector chunks, not an 8192px bitmap.
/// Appending only updates the final chunk. No asynchronous toImage race.
class InkPictureCache {
  final InkStrokePathCache paths;
  final int chunkSize;
  final _chunks = <_PictureChunk>[];
  int recordedChunkCount = 0;

  InkPictureCache(this.paths, {this.chunkSize = 32}) : assert(chunkSize > 0);

  void paint(Canvas canvas, Size size, List<List<DrawingData>> strokes) {
    final count = (strokes.length + chunkSize - 1) ~/ chunkSize;
    while (_chunks.length > count) {
      _chunks.removeLast().picture.dispose();
    }
    for (var i = 0; i < count; i++) {
      final part = strokes.sublist(i * chunkSize,
          math.min((i + 1) * chunkSize, strokes.length));
      if (i < _chunks.length && _chunks[i].matches(part)) continue;
      final recorder = ui.PictureRecorder();
      final recordingCanvas = Canvas(recorder);
      for (final stroke in part) {
        _drawStroke(recordingCanvas, stroke, paths);
      }
      final chunk = _PictureChunk(part, recorder.endRecording(), _hasEraser(part));
      recordedChunkCount++;
      if (i < _chunks.length) {
        _chunks[i].picture.dispose();
        _chunks[i] = chunk;
      } else {
        _chunks.add(chunk);
      }
    }
    final erases = _chunks.any((c) => c.hasEraser);
    if (erases) canvas.saveLayer(Offset.zero & size, Paint());
    for (final chunk in _chunks) {
      canvas.drawPicture(chunk.picture);
    }
    if (erases) canvas.restore();
  }

  void dispose() {
    for (final c in _chunks) {
      c.picture.dispose();
    }
    _chunks.clear();
  }
}

class _PictureChunk {
  final List<List<DrawingData>> strokes;
  final List<int> lengths;
  final List<DrawingData> firsts, lasts;
  final ui.Picture picture;
  final bool hasEraser;

  _PictureChunk(this.strokes, this.picture, this.hasEraser)
      : lengths = [for (final s in strokes) s.length],
        firsts = [for (final s in strokes) s.first],
        lasts = [for (final s in strokes) s.last];

  bool matches(List<List<DrawingData>> candidate) {
    if (candidate.length != strokes.length) return false;
    for (var i = 0; i < candidate.length; i++) {
      if (!identical(candidate[i], strokes[i]) ||
          candidate[i].length != lengths[i] ||
          !identical(candidate[i].first, firsts[i]) ||
          !identical(candidate[i].last, lasts[i])) {
        return false;
      }
    }
    return true;
  }
}

class InkBackgroundPainter extends CustomPainter {
  final ui.Image? image;
  InkBackgroundPainter(this.image);

  @override
  void paint(Canvas canvas, Size size) {
    final background = image;
    if (background == null) return;
    paintImage(canvas: canvas, rect: Offset.zero & size, image: background,
        alignment: Alignment.topLeft, fit: BoxFit.fitWidth);
  }

  @override
  bool shouldRepaint(covariant InkBackgroundPainter oldDelegate) =>
      !identical(image, oldDelegate.image);
}

class InkLayerPainter extends CustomPainter {
  final List<List<DrawingData>> strokes;
  final InkStrokePathCache paths;
  final InkPictureCache? pictures;
  final bool alwaysRepaint;
  InkLayerPainter(this.strokes, this.paths, {this.pictures,
      this.alwaysRepaint = false, super.repaint});

  @override
  void paint(Canvas canvas, Size size) {
    if (pictures != null) {
      pictures!.paint(canvas, size, strokes);
      return;
    }
    final erases = _hasEraser(strokes);
    if (erases) canvas.saveLayer(Offset.zero & size, Paint());
    for (final stroke in strokes) {
      _drawStroke(canvas, stroke, paths);
    }
    if (erases) canvas.restore();
  }

  @override
  bool shouldRepaint(covariant InkLayerPainter oldDelegate) =>
      alwaysRepaint || oldDelegate.alwaysRepaint ||
      !identical(pictures, oldDelegate.pictures) ||
      !listEquals(strokes, oldDelegate.strokes);
}

class ActiveInkPainter extends CustomPainter {
  final List<DrawingData>? Function() activeStroke;
  final InkStrokePathCache paths;

  ActiveInkPainter(this.activeStroke, this.paths, {required Listenable repaint})
      : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = activeStroke();
    if (stroke != null) _drawStroke(canvas, stroke, paths);
  }

  @override
  bool shouldRepaint(covariant ActiveInkPainter oldDelegate) => true;
}
