import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:math_tutor_whiteboard/math_tutor_whiteboard.dart';
import 'package:math_tutor_whiteboard/types/features.dart';
import 'package:math_tutor_whiteboard/types/types.dart';
import 'package:math_tutor_whiteboard/whiteboard_controller.dart';
import 'package:math_tutor_whiteboard/whiteboard_controller_view.dart';

const _student = WhiteboardUser(
  id: 'pointer-test-student',
  nickname: 'Student',
  isHost: true,
  micEnabled: false,
  drawingEnabled: true,
);

/// Exercises the public widget and its normal output contract. No private
/// State, pointer-handler callback, or duplicate drawing algorithm is used.
class _BoardHarness {
  _BoardHarness(this.controller, this.output, this.origin, this.paintKey);

  final WhiteboardController controller;
  final List<BroadcastPaintData> output;
  final Offset origin;
  final GlobalKey paintKey;

  List<BroadcastPaintData> get samples =>
      output.where((event) => event.drawingData != null).toList();

  Offset at(double x, double y) => origin + Offset(x, y);
}

Future<_BoardHarness> _mountBoard(
  WidgetTester tester, {
  bool live = false,
}) async {
  final controller = WhiteboardController(
    recordDuration: const Duration(minutes: 20),
  );
  final output = <BroadcastPaintData>[];
  final input = live ? StreamController<dynamic>.broadcast() : null;
  final paintKey = GlobalKey();

  await tester.pumpWidget(MaterialApp(
    home: RepaintBoundary(
      key: paintKey,
      child: MathTutorWhiteBoard(
        controller: controller,
        me: _student,
        enabledFeatures: const <WhiteboardFeature>{},
        inputStream: input?.stream,
        onOutput: (event) {
          if (event is BroadcastPaintData) output.add(event);
        },
        onAttemptToClose: () {},
        onTapRecordButton: () {},
      ),
    ),
  ));
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);

  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await input?.close();
    controller.dispose();
  });

  return _BoardHarness(
    controller,
    output,
    tester.getTopLeft(find.byType(InteractiveViewer)),
    paintKey,
  );
}

/// Captures the real widget subtree, including the active/completed ink
/// boundaries. The small interior patch tolerates raster antialiasing while
/// still distinguishing actual dark ink from the blank board background.
Future<int> _darkPixelsNear(
  WidgetTester tester,
  _BoardHarness board,
  Offset boardPoint,
) async {
  await tester.pump();
  final finder = find.byKey(board.paintKey);
  final boundary = tester.renderObject<RenderRepaintBoundary>(finder);
  final center = board.origin + boardPoint - tester.getTopLeft(finder);
  final count = await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (data == null) throw StateError('Widget image has no RGBA bytes.');
      final cx = center.dx.round();
      final cy = center.dy.round();
      const radius = 5;
      if (cx - radius < 0 || cy - radius < 0 ||
          cx + radius >= image.width || cy + radius >= image.height) {
        throw StateError('Ink sample falls outside the captured widget.');
      }
      var darkPixels = 0;
      for (var y = cy - radius; y <= cy + radius; y++) {
        for (var x = cx - radius; x <= cx + radius; x++) {
          final offset = (y * image.width + x) * 4;
          if (data.getUint8(offset) < 100 &&
              data.getUint8(offset + 1) < 100 &&
              data.getUint8(offset + 2) < 100 &&
              data.getUint8(offset + 3) > 200) {
            darkPixels++;
          }
        }
      }
      return darkPixels;
    } finally {
      image.dispose();
    }
  });
  expect(count, isNotNull, reason: 'The real widget image must be readable.');
  return count!;
}

Finder _clearButton() => find.descendant(
      of: find.byType(WhiteboardControllerView),
      matching: find.byType(InkWell),
    ).first;

void _expectSample(
  BroadcastPaintData event, {
  required Offset point,
  required int cursor,
}) {
  expect(event.userID, _student.id);
  expect(event.command, BroadcastCommand.draw);
  expect(event.limitCursor, cursor);
  expect(event.drawingData, isNotNull);
  expect(event.drawingData!.point.x, closeTo(point.dx, 0.001));
  expect(event.drawingData!.point.y, closeTo(point.dy, 0.001));
}

void _expectNoActivePointer(_BoardHarness board) {
  expect(board.controller.pointers, isEmpty);
  expect(board.controller.activeDrawingPointerId, isNull);
  expect(board.controller.isInMultiplePointers, isFalse);
}

Future<void> _drawStroke(
  WidgetTester tester,
  _BoardHarness board, {
  required int pointer,
  required double y,
}) async {
  final pen = await tester.startGesture(
    board.at(70, y),
    pointer: pointer,
    kind: PointerDeviceKind.stylus,
  );
  await pen.moveTo(board.at(100, y + 10));
  await pen.up();
  await tester.pump();
}

void main() {
  for (final cancelPen in <bool>[false, true]) {
    testWidgets(
        'local widget paints active ink and preserves it after '
        '${cancelPen ? 'cancel' : 'up'}, undo, redo and clear', (tester) async {
      final board = await _mountBoard(tester);
      const sample = Offset(110, 100);
      expect(await _darkPixelsNear(tester, board, sample), 0);

      final pen = await tester.startGesture(
        board.at(70, 100),
        pointer: 61,
        kind: PointerDeviceKind.stylus,
      );
      // Finish the pointer-down rebuild before moving. This ensures that
      // subsequent visibility depends on the active painter's repaint signal,
      // rather than an unrelated rebuild still pending from pointer down.
      await tester.pump();
      expect(await _darkPixelsNear(tester, board, sample), 0);
      for (final x in <double>[90, 110, 130, 150]) {
        await pen.moveTo(board.at(x, 100));
      }
      expect(await _darkPixelsNear(tester, board, sample), greaterThan(2),
          reason: 'Pointer moves must repaint visible active ink before up.');

      if (cancelPen) {
        await pen.cancel();
      } else {
        await pen.up();
      }
      expect(await _darkPixelsNear(tester, board, sample), greaterThan(2),
          reason: 'Ink must remain at the same location after stroke commit.');

      await tester.tap(find.byIcon(Icons.undo));
      expect(await _darkPixelsNear(tester, board, sample), 0,
          reason: 'Undo must remove the completed stroke from the screen.');

      await tester.tap(find.byIcon(Icons.redo));
      expect(await _darkPixelsNear(tester, board, sample), greaterThan(2),
          reason: 'Redo must repaint the completed stroke.');

      await tester.tap(_clearButton());
      expect(await _darkPixelsNear(tester, board, sample), 0,
          reason: 'Clear must remove both cached and active ink.');
      _expectNoActivePointer(board);
      expect(tester.takeException(), isNull);
    });
  }

  for (final live in <bool>[false, true]) {
    for (final kind in <PointerDeviceKind>[
      PointerDeviceKind.stylus,
      PointerDeviceKind.invertedStylus,
    ]) {
      for (final cancelPalm in <bool>[false, true]) {
        testWidgets(
          '${live ? 'live' : 'local'} $kind: palm '
          '${cancelPalm ? 'cancel' : 'up'} keeps every pen sample in one stroke',
          (tester) async {
            final board = await _mountBoard(tester, live: live);
            final pen = await tester.startGesture(
              board.at(80, 80),
              pointer: 1,
              kind: kind,
            );
            await pen.moveTo(board.at(100, 90));
            await tester.pump();
            expect(board.samples, hasLength(2));

            final palm = await tester.startGesture(
              board.at(260, 160),
              pointer: 2,
              kind: PointerDeviceKind.touch,
            );
            await palm.moveTo(board.at(270, 170));
            expect(board.samples, hasLength(2),
                reason: 'Palm input must not be added to the pen stroke.');

            await pen.moveTo(board.at(120, 100));
            await tester.pump();
            expect(board.samples, hasLength(3),
                reason: 'The pen must keep drawing while the palm is down.');
            _expectSample(board.samples.last,
                point: const Offset(120, 100), cursor: 1);

            if (cancelPalm) {
              await palm.cancel();
            } else {
              await palm.up();
            }
            expect(board.samples, hasLength(3),
                reason: 'Lifting/cancelling a palm must not finish the pen.');

            await pen.moveTo(board.at(140, 110));
            await pen.up();
            await tester.pump();

            final samples = board.samples;
            expect(samples, hasLength(5));
            const expectedPoints = <Offset>[
              Offset(80, 80),
              Offset(100, 90),
              Offset(120, 100),
              Offset(140, 110),
              Offset(140, 110),
            ];
            for (var i = 0; i < expectedPoints.length; i++) {
              _expectSample(samples[i], point: expectedPoints[i], cursor: 1);
            }
            _expectNoActivePointer(board);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }

  testWidgets('pen takes over an existing touch without later palm interference',
      (tester) async {
    final board = await _mountBoard(tester);
    final palm = await tester.startGesture(
      board.at(260, 160),
      pointer: 11,
      kind: PointerDeviceKind.touch,
    );
    await palm.moveTo(board.at(270, 170));
    final beforePen = board.samples.length;

    final pen = await tester.startGesture(
      board.at(80, 80),
      pointer: 12,
      kind: PointerDeviceKind.stylus,
    );
    await pen.moveTo(board.at(100, 90));
    await palm.moveTo(board.at(280, 180));
    await palm.up();
    await pen.moveTo(board.at(120, 100));
    await pen.up();
    await tester.pump();

    final penSamples = board.samples.skip(beforePen).toList();
    expect(penSamples, hasLength(4));
    const expectedPoints = <Offset>[
      Offset(80, 80),
      Offset(100, 90),
      Offset(120, 100),
      Offset(120, 100),
    ];
    for (var i = 0; i < expectedPoints.length; i++) {
      _expectSample(penSamples[i], point: expectedPoints[i], cursor: 2);
    }
    _expectNoActivePointer(board);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a palm still down after pen-up cannot become a new drawing stroke',
      (tester) async {
    final board = await _mountBoard(tester);
    final pen = await tester.startGesture(
      board.at(80, 80),
      pointer: 21,
      kind: PointerDeviceKind.stylus,
    );
    final palm = await tester.startGesture(
      board.at(260, 160),
      pointer: 22,
      kind: PointerDeviceKind.touch,
    );
    await pen.moveTo(board.at(100, 90));
    await pen.up();
    final afterPen = board.samples.length;
    await palm.moveTo(board.at(280, 180));
    await palm.up();
    expect(board.samples, hasLength(afterPen));
    _expectNoActivePointer(board);

    final finger = await tester.startGesture(
      board.at(80, 140),
      pointer: 23,
      kind: PointerDeviceKind.touch,
    );
    await finger.moveTo(board.at(100, 150));
    await finger.up();
    await tester.pump();
    expect(board.samples, hasLength(afterPen + 3));
    _expectSample(board.samples[afterPen],
        point: const Offset(80, 140), cursor: 2);
    _expectNoActivePointer(board);
    expect(tester.takeException(), isNull);
  });

  for (final firstFingerSurvives in <bool>[false, true]) {
    testWidgets(
        'two touches pause drawing; '
        '${firstFingerSurvives ? 'first' : 'second'} remaining finger resumes',
        (tester) async {
      final board = await _mountBoard(tester);
      final first = await tester.startGesture(
        board.at(80, 80),
        pointer: 31,
        kind: PointerDeviceKind.touch,
      );
      final second = await tester.startGesture(
        board.at(260, 160),
        pointer: 32,
        kind: PointerDeviceKind.touch,
      );
      final beforeMultiMove = board.samples.length;
      await first.moveTo(board.at(100, 90));
      await second.moveTo(board.at(280, 180));
      expect(board.samples, hasLength(beforeMultiMove),
          reason: 'Two-finger motion must not be written as ink.');

      final remaining = firstFingerSurvives ? first : second;
      final lifted = firstFingerSurvives ? second : first;
      await lifted.up();
      expect(board.samples, hasLength(beforeMultiMove),
          reason: 'Lifting the other finger must not invent a sample.');
      expect(board.controller.isInMultiplePointers, isFalse);

      await remaining.moveTo(board.at(160, 150));
      expect(board.samples, hasLength(beforeMultiMove + 1));
      // Both fingers may have moved while in navigation/multitouch mode.
      // Resuming must start a new stroke rather than connect that gap with ink,
      // including when the original drawing finger is the one that remains.
      const resumedCursor = 2;
      _expectSample(board.samples.last,
          point: const Offset(160, 150), cursor: resumedCursor);
      await remaining.moveTo(board.at(180, 160));
      await remaining.up();
      await tester.pump();
      expect(board.samples, hasLength(beforeMultiMove + 3));
      _expectSample(board.samples[beforeMultiMove + 1],
          point: const Offset(180, 160), cursor: resumedCursor);
      _expectSample(board.samples.last,
          point: const Offset(180, 160), cursor: resumedCursor);
      _expectNoActivePointer(board);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('cancelling the drawing pointer allows a clean separate next stroke',
      (tester) async {
    final board = await _mountBoard(tester);
    final cancelled = await tester.startGesture(
      board.at(80, 80),
      pointer: 41,
      kind: PointerDeviceKind.stylus,
    );
    await cancelled.moveTo(board.at(100, 90));
    await cancelled.cancel();
    expect(board.samples, hasLength(2));
    _expectNoActivePointer(board);

    await _drawStroke(tester, board, pointer: 42, y: 140);
    expect(board.samples, hasLength(5));
    expect(board.samples.take(2).map((event) => event.limitCursor), everyElement(1));
    expect(board.samples.skip(2).map((event) => event.limitCursor), everyElement(2));
    _expectSample(board.samples[2],
        point: const Offset(70, 140), cursor: 2);
    _expectNoActivePointer(board);
    expect(tester.takeException(), isNull);
  });

  testWidgets('toolbar undo, redo, new writing and clear preserve stroke cursors',
      (tester) async {
    final board = await _mountBoard(tester);
    await _drawStroke(tester, board, pointer: 51, y: 80);
    await _drawStroke(tester, board, pointer: 52, y: 140);
    expect(board.samples.last.limitCursor, 2);

    await tester.tap(find.byIcon(Icons.undo));
    await tester.pump();
    expect(board.output.last.drawingData, isNull);
    expect(board.output.last.limitCursor, 1);

    await tester.tap(find.byIcon(Icons.redo));
    await tester.pump();
    expect(board.output.last.drawingData, isNull);
    expect(board.output.last.limitCursor, 2);

    await tester.tap(find.byIcon(Icons.undo));
    await tester.pump();
    await _drawStroke(tester, board, pointer: 53, y: 200);
    expect(board.samples.last.limitCursor, 2);
    final beforeRedo = board.output.length;
    await tester.tap(find.byIcon(Icons.redo));
    await tester.pump();
    expect(board.output, hasLength(beforeRedo),
        reason: 'Writing after undo must discard the old redo branch.');

    // Clear is the first InkWell in the public toolbar; the preceding tool
    // selector is a GestureDetector, and the remaining InkWells are undo,
    // redo and close. The current toolbar exposes no key/tooltip for clear.
    final toolbarButtons = find.descendant(
      of: find.byType(WhiteboardControllerView),
      matching: find.byType(InkWell),
    );
    expect(toolbarButtons, findsNWidgets(4));
    await tester.tap(toolbarButtons.first);
    await tester.pump();
    expect(board.output.last.command, BroadcastCommand.clear);
    expect(board.output.last.limitCursor, 0);

    await _drawStroke(tester, board, pointer: 54, y: 80);
    expect(board.samples.last.limitCursor, 1);
    _expectNoActivePointer(board);
    expect(tester.takeException(), isNull);
  });
}
