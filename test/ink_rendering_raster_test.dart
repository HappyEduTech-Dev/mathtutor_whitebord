import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:math_tutor_whiteboard/ink_rendering.dart';
import 'package:math_tutor_whiteboard/types/types.dart';
import 'package:perfect_freehand/perfect_freehand.dart';

const _size = Size(160, 160);
const _paper = Color(0xFFF2E8D5);

List<DrawingData> _line(
  Offset from,
  Offset to, {
  Color color = Colors.black,
  PenType penType = PenType.pen,
  double width = 16,
}) {
  // Several evenly spaced, collinear samples keep probes away from end caps
  // and exercise the real smoothing/path implementation, without copying it.
  return [
    for (var i = 0; i <= 8; i++)
      DrawingData(
        userID: 'student',
        point: PointVector(
          from.dx + (to.dx - from.dx) * i / 8,
          from.dy + (to.dy - from.dy) * i / 8,
          0.5,
        ),
        penType: penType,
        strokeWidth: width,
        color: color,
      ),
  ];
}

class _Raster {
  final Uint8List rgba;

  _Raster(this.rgba);

  List<int> at(int x, int y) {
    final offset = (y * _size.width.toInt() + x) * 4;
    return rgba.sublist(offset, offset + 4);
  }
}

Future<_Raster> _render(
  void Function(Canvas canvas, Size size) paint, {
  Color background = _paper,
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(Offset.zero & _size, Paint()..color = background);
  paint(canvas, _size);
  final picture = recorder.endRecording();
  try {
    final image = await picture.toImage(
      _size.width.toInt(),
      _size.height.toInt(),
    );
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (bytes == null) throw StateError('Raster image did not expose pixels');
      return _Raster(Uint8List.fromList(bytes.buffer.asUint8List(
        bytes.offsetInBytes,
        bytes.lengthInBytes,
      )));
    } finally {
      image.dispose();
    }
  } finally {
    picture.dispose();
  }
}

void _expectColor(_Raster image, int x, int y, Color color) {
  final argb = color.toARGB32();
  final expected = [
    (argb >> 16) & 0xff,
    (argb >> 8) & 0xff,
    argb & 0xff,
    (argb >> 24) & 0xff,
  ];
  final actual = image.at(x, y);
  for (var channel = 0; channel < 4; channel++) {
    expect(
      actual[channel],
      closeTo(expected[channel], 2),
      reason: 'Pixel ($x, $y), RGBA channel $channel: $actual vs $expected',
    );
  }
}

void _expectSameRegion(_Raster actual, _Raster expected, Rect region) {
  var maxDelta = 0;
  for (var y = region.top.toInt(); y < region.bottom.toInt(); y++) {
    for (var x = region.left.toInt(); x < region.right.toInt(); x++) {
      final a = actual.at(x, y);
      final b = expected.at(x, y);
      for (var channel = 0; channel < 4; channel++) {
        final delta = (a[channel] - b[channel]).abs();
        if (delta > maxDelta) maxDelta = delta;
      }
    }
  }
  expect(
    maxDelta,
    lessThanOrEqualTo(2),
    reason: 'Raster output differs in $region',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('eraser in a later picture chunk clears earlier ink but preserves paper',
      () async {
    final paths = InkStrokePathCache();
    final pictures = InkPictureCache(paths);
    addTearDown(pictures.dispose);
    final strokes = <List<DrawingData>>[
      _line(const Offset(16, 40), const Offset(144, 40)),
      // Complete the first 32-stroke chunk away from the checked line.
      for (var i = 0; i < 31; i++)
        _line(
          Offset(20 + (i % 8) * 16.0, 108 + (i ~/ 8) * 10.0),
          Offset(26 + (i % 8) * 16.0, 108 + (i ~/ 8) * 10.0),
          width: 2,
        ),
    ];
    final before = await _render((canvas, size) {
      InkLayerPainter(strokes, paths, pictures: pictures).paint(canvas, size);
    });
    _expectColor(before, 54, 40, Colors.black);

    // This is stroke 33, so the clear blend must affect the preceding picture.
    strokes.add(_line(
      const Offset(60, 8),
      const Offset(60, 84),
      color: Colors.transparent,
      penType: PenType.penEraser,
      width: 24,
    ));
    final cached = await _render((canvas, size) {
      InkLayerPainter(strokes, paths, pictures: pictures).paint(canvas, size);
    });
    final direct = await _render((canvas, size) {
      InkLayerPainter(strokes, InkStrokePathCache()).paint(canvas, size);
    });

    // Interior probes avoid the outline's antialiased border and end caps.
    _expectColor(cached, 54, 40, _paper);
    _expectColor(cached, 116, 40, Colors.black);
    _expectColor(cached, 54, 72, _paper);
    _expectColor(cached, 4, 4, _paper);
    _expectSameRegion(cached, direct, const Rect.fromLTRB(24, 30, 128, 50));
  });

  test('pen erasure undo redo clear and new ink update the retained picture cache',
      () async {
    final paths = InkStrokePathCache();
    final pictures = InkPictureCache(paths);
    addTearDown(pictures.dispose);
    final history = <List<DrawingData>>[
      _line(const Offset(16, 40), const Offset(144, 40)),
      _line(
        const Offset(60, 8),
        const Offset(60, 84),
        color: Colors.transparent,
        penType: PenType.penEraser,
        width: 24,
      ),
    ];
    final data = {'student': history};
    final cursors = {'student': 1};
    final deleted = <String, Map<int, int>>{'student': {}};
    Future<_Raster> frame() => _render((canvas, size) {
          InkLayerPainter(
            visibleInkStrokes(data, cursors, deleted),
            paths,
            pictures: pictures,
          ).paint(canvas, size);
        });

    _expectColor(await frame(), 54, 40, Colors.black);
    cursors['student'] = 2;
    _expectColor(await frame(), 54, 40, _paper);
    cursors['student'] = 1; // Undo the erasing operation.
    _expectColor(await frame(), 54, 40, Colors.black);
    cursors['student'] = 2; // Redo it using the same cache instance.
    _expectColor(await frame(), 54, 40, _paper);

    history.clear();
    cursors['student'] = 0;
    final cleared = await frame();
    _expectColor(cleared, 54, 40, _paper);
    _expectColor(cleared, 116, 40, _paper);
    history.add(_line(
      const Offset(16, 96),
      const Offset(144, 96),
      color: Colors.green,
    ));
    cursors['student'] = 1;
    final restarted = await frame();
    _expectColor(restarted, 64, 96, Colors.green);
    _expectColor(restarted, 116, 40, _paper);
  });

  test('stroke deletion undo and redo change pixels without disturbing other ink',
      () async {
    final paths = InkStrokePathCache();
    final pictures = InkPictureCache(paths);
    addTearDown(pictures.dispose);
    final data = <String, List<List<DrawingData>>>{
      'student': [
        _line(const Offset(16, 40), const Offset(144, 40)),
        _line(
          const Offset(16, 88),
          const Offset(144, 88),
          color: Colors.blue,
        ),
        <DrawingData>[], // Stroke eraser records a command, not new ink.
      ],
    };
    final deleted = <String, Map<int, int>>{
      'student': {3: 0},
    };
    Future<_Raster> frame(int cursor) => _render((canvas, size) {
          InkLayerPainter(
            visibleInkStrokes(data, {'student': cursor}, deleted),
            paths,
            pictures: pictures,
          ).paint(canvas, size);
        });

    final removed = await frame(3);
    _expectColor(removed, 64, 40, _paper);
    _expectColor(removed, 64, 88, Colors.blue);
    final undone = await frame(2);
    _expectColor(undone, 64, 40, Colors.black);
    _expectColor(undone, 64, 88, Colors.blue);
    final redone = await frame(3);
    _expectColor(redone, 64, 40, _paper);
    _expectColor(redone, 64, 88, Colors.blue);
  });

  test('active highlighter moves to completed ink without shifting or darkening',
      () async {
    final paths = InkStrokePathCache();
    final pictures = InkPictureCache(paths);
    final changes = ValueNotifier<int>(0);
    addTearDown(pictures.dispose);
    addTearDown(changes.dispose);
    final prior = _line(
      const Offset(84, 12),
      const Offset(84, 68),
      color: const Color(0xFF0000FF),
    );
    final highlight = _line(
      const Offset(16, 40),
      const Offset(144, 40),
      color: const Color(0xFFFF0000),
      penType: PenType.highlighter,
      width: 20,
    );
    final active = await _render((canvas, size) {
      InkLayerPainter([prior], paths, pictures: pictures).paint(canvas, size);
      ActiveInkPainter(() => highlight, paths, repaint: changes)
          .paint(canvas, size);
    }, background: Colors.white);
    final completed = await _render((canvas, size) {
      InkLayerPainter([prior, highlight], paths, pictures: pictures)
          .paint(canvas, size);
      ActiveInkPainter(() => null, paths, repaint: changes).paint(canvas, size);
    }, background: Colors.white);

    // The highlighter is drawn once at 50%, including where it crosses blue.
    // A duplicated active/completed stroke would instead darken these pixels.
    _expectColor(active, 64, 40, const Color(0xFFFF8080));
    _expectColor(completed, 64, 40, const Color(0xFFFF8080));
    _expectColor(active, 84, 40, const Color(0xFF80007F));
    _expectColor(completed, 84, 40, const Color(0xFF80007F));
    _expectSameRegion(active, completed, const Rect.fromLTRB(24, 30, 128, 50));
    _expectColor(completed, 64, 76, Colors.white);
  });
}
