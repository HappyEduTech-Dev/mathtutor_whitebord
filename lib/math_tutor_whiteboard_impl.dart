import 'dart:async';
import 'dart:developer';
import 'dart:io';
import 'dart:math' hide log;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:math_tutor_whiteboard/types/features.dart';
// ignore: depend_on_referenced_packages
import 'package:vector_math/vector_math_64.dart' show Quad;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:math_tutor_whiteboard/states/chat_message_state.dart';
import 'package:path_provider/path_provider.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'change_notifier_builder.dart';
import 'ink_rendering.dart';
import 'types/types.dart';
import 'whiteboard_controller.dart';
import 'whiteboard_controller_view.dart';

class MathTutorWhiteboardImpl extends ConsumerStatefulWidget {
  final WhiteboardController? controller;
  final ui.Image? preloadImage;
  final Stream? inputStream;
  final void Function(dynamic data)? onOutput;
  final WhiteboardUser me;
  final FutureOr<void> Function() onAttemptToClose;
  final VoidCallback onTapRecordButton;
  final void Function(File file)? onLoadNewImage;
  final Duration maxRecordingDuration;
  final Set<WhiteboardFeature> enabledFeatures;
  final String? hostID;
  final BatchDrawingData? preDrawnData;
  const MathTutorWhiteboardImpl({
    this.preDrawnData,
    this.hostID,
    required this.enabledFeatures,
    required this.maxRecordingDuration,
    required this.onLoadNewImage,
    super.key,
    this.controller,
    this.preloadImage,
    this.inputStream,
    this.onOutput,
    required this.me,
    required this.onAttemptToClose,
    required this.onTapRecordButton,
  });

  @override
  ConsumerState<MathTutorWhiteboardImpl> createState() =>
      _MathTutorWhiteboardState();
}

class _MathTutorWhiteboardState extends ConsumerState<MathTutorWhiteboardImpl> {
  Map<String, List<List<DrawingData>>> userDrawingData = {};
  PenType penType = PenType.pen;
  double strokeWidth = 2;
  Color color = Colors.black;
  Map<String, int> userLimitCursor = {};
  Timer? timer;
  final Map<String, Map<int, int>> userDeletedStrokes = {};
  StreamSubscription<BroadcastPaintData>? _inputDrawingStreamSubscription;
  StreamSubscription<ImageChangeEvent>? _inputImageStreamSubscription;
  StreamSubscription<WhiteboardChatMessage>? _inputChatStreamSubscription;
  StreamSubscription<ViewportChangeEvent>? _viewportChangeStreamSubscription;
  StreamSubscription<PermissionChangeEvent>? _authorityChangeStreamSubscription;
  StreamSubscription<LiveEndTimeChangeEvent>? _durationChangeStreamSubscription;
  StreamSubscription<RequestDrawingData>? _requestDrawingDataSubscription;
  final transformationController = TransformationController();
  late final Size boardSize;
  ui.Image? image;
  bool drawable = true;
  late final WhiteboardController controller;
  Map<String, List<List<DrawingData>>> hydratedUserDrawingData = {};

  @override
  void initState() {
    drawable = true;
    userLimitCursor = {widget.me.id: 0};
    userDeletedStrokes.addAll({widget.me.id: {}});
    userDrawingData.addAll({widget.me.id: []});
    controller = widget.controller ??
        WhiteboardController(
            recordDuration: widget.maxRecordingDuration,
            recorder: DefaultRecorder());

    /// 만약 미리 주입된 이미지가 있다면, 그 이미지를 미리 불러옵니다.
    if (widget.preloadImage != null) {
      image = widget.preloadImage;
    }

    WidgetsBinding.instance.addPostFrameCallback((timeStamp) {
      if (widget.preDrawnData != null) {
        setState(() {
          userDrawingData = Map<String, List<List<DrawingData>>>.from(
              widget.preDrawnData!.drawingData);
          userLimitCursor =
              Map<String, int>.from(widget.preDrawnData!.limitCursor);
          userDeletedStrokes.clear();
          userDeletedStrokes.addAll(widget.preDrawnData!.deletedStrokes);
        });
        if (userDrawingData[widget.me.id] == null) {
          userDrawingData.addAll({widget.me.id: []});
        }
        if (userLimitCursor[widget.me.id] == null) {
          userLimitCursor.addAll({widget.me.id: 0});
        }

        if (userDeletedStrokes[widget.me.id] == null) {
          userDeletedStrokes.addAll({widget.me.id: {}});
        }
      }
      boardSize = Size(MediaQuery.of(context).size.width,
          MediaQuery.of(context).size.width * (16 / 9));
      // boardSize = MediaQuery.of(context).size;
      if (widget.enabledFeatures.contains(WhiteboardFeature.chat)) {
        ref.read(chatMessageStateProvider.notifier).addMessage(
            WhiteboardChatMessage(
                nickname: '시스템',
                message: '채팅방에 입장하셨습니다.',
                sentAt: DateTime.now()));
      }
    });
    if (widget.inputStream != null) {
      widget.inputStream?.listen((event) {
        log('Whiteboard Received Event: $event');
      });

      /// 여기서는 서버의 데이터를 받습니다.
      _inputDrawingStreamSubscription = widget.inputStream
          ?.where((event) => event is BroadcastPaintData)
          .map((event) => event as BroadcastPaintData)
          .listen((_inputDrawingStreamListener));

      _inputImageStreamSubscription = widget.inputStream
          ?.where((event) => event is ImageChangeEvent)
          .map((event) => event as ImageChangeEvent)
          .listen(_inputImageStreamListener);

      _inputChatStreamSubscription = widget.inputStream
          ?.where((event) => event is WhiteboardChatMessage)
          .map((event) => event as WhiteboardChatMessage)
          .listen((event) {
        ref.read(chatMessageStateProvider.notifier).addMessage(event);
      });

      _viewportChangeStreamSubscription = widget.inputStream
          ?.where((event) => event is ViewportChangeEvent)
          .map((event) => event as ViewportChangeEvent)
          .listen((event) {
        transformationController.value = event.adjustedMatrix(boardSize);
      });
      _authorityChangeStreamSubscription = widget.inputStream
          ?.where((event) => event is PermissionChangeEvent)
          .map((event) => event as PermissionChangeEvent)
          .listen((event) {
        if (event.drawing != null && widget.me.id == event.userID) {
          setState(() {
            drawable = event.drawing!;
          });
        }
        if (event.microphone != null && widget.me.id == event.userID) {
          controller.adjustPermissionOfUser(
              userID: event.userID!,
              permissionEvent:
                  PermissionChangeEvent(microphone: event.microphone!));
        }
        if (event.drawing != null) {
          controller.adjustPermissionOfUser(
              userID: event.userID!,
              permissionEvent: PermissionChangeEvent(drawing: event.drawing!));
        }
      });
      _durationChangeStreamSubscription = widget.inputStream
          ?.where((event) => event is LiveEndTimeChangeEvent)
          .map((event) => event as LiveEndTimeChangeEvent)
          .listen((event) {
        controller.setLiveTime(
          liveEndAt: event.endAt,
          liveEndExtraDuration: event.duration,
        );
        controller.startUpdatingLiveTime();
      });

      _requestDrawingDataSubscription = widget.inputStream
          ?.where((event) => event is RequestDrawingData)
          .map((event) => event as RequestDrawingData)
          .listen((event) {
        widget.onOutput?.call(
          BatchDrawingData(
            drawingData: userDrawingData,
            limitCursor: userLimitCursor,
            deletedStrokes: userDeletedStrokes,
            userID: event.participantID,
          ),
        );
      });
    }
    super.initState();
  }

  void _inputDrawingStreamListener(BroadcastPaintData event) {
    /// Command가 clear면 모든 데이터를 지웁니다.
    if (event.command == BroadcastCommand.clear) {
      _onReceiveClear(event.userID);
    } else {
      if (userLimitCursor[event.userID] == null) {
        userLimitCursor[event.userID] = 0;
      }

      if (userDeletedStrokes[event.userID] == null) {
        userDeletedStrokes[event.userID] = {};
      }

      if (userDrawingData[event.userID] == null) {
        userDrawingData[event.userID] = [[]];
      }

      /// 중간에 들어온 경우에는 현재의 limitCursor와 서버에서 내려준 limitCursor가 차이가 납니다.
      /// 정합성을 위해서 부족한 limit Cursor 만큼 빈 스트로크를 추가합니다.
      if (userLimitCursor[event.userID] == 0 && event.limitCursor > 1) {
        userDrawingData[event.userID]!.addAll(List.generate(
            event.limitCursor - userLimitCursor[event.userID]! - 1,
            (index) => []));
        userLimitCursor[event.userID] = event.limitCursor - 1;
      }

      /// 선 지우기 인덱스가 null이 아닌 경우에는
      /// 선을 지우는 동작을 합니다.
      /// 이 경우에는 drawingData가 null입니다.
      if (event.removeStrokeIndex != null) {
        if (userDeletedStrokes[event.userID] == null) {
          userDeletedStrokes[event.userID] = {};
        }
        setState(() {
          userDeletedStrokes[event.userID]![event.limitCursor] =
              event.removeStrokeIndex!;
          userLimitCursor[event.userID] = event.limitCursor;
          userDrawingData[event.userID]!.add([]);
        });
      }

      /// 선 지우기 인덱스가 null인 경우에는
      /// 그리기 동작이거나 Redo Undo 동작입니다.
      /// 그리기 동작이 아닐 경우에는 drawingData가 null입니다.
      /// darwingData가 null이 아닐 경우에는
      /// 호스트의 보드 크기를 참조해 좌표를 조정합니다.
      else {
        final heightCoefficient = boardSize.height / event.boardSize.height;
        final widthCoefficient = boardSize.width / event.boardSize.width;
        setState(() {
          if (event.limitCursor == userLimitCursor[event.userID]) {
            if (event.drawingData != null) {
              userDrawingData[event.userID]!.last.add(
                    event.drawingData!.copyWith(
                      point: event.drawingData!.point.copyWith(
                          x: event.drawingData!.point.x * widthCoefficient,
                          y: event.drawingData!.point.y * heightCoefficient),
                      userID: event.userID,
                    ),
                  );
            }
          } else {
            userLimitCursor[event.userID] = event.limitCursor;
            if (event.drawingData != null) {
              if (userDrawingData[event.userID]!.length <
                  userLimitCursor[event.userID]!) {
                userDrawingData[event.userID]!.add([]);
              }

              /// 간혹 멀티 터치 오류로 limitCursor가 더하기 1을 건너뛰고 들어오는 경우가 있습니다.
              /// 원리 상 . 하나일 수밖에 없기 때문에 생략을 해도 상관이 없어서 정합성을 위해 그냥 빈 스트로크 하나를 추가하고
              /// 그 다음에 들어오는 데이터를 추가합니다.
              if (userLimitCursor[event.userID]! >
                  userDrawingData[event.userID]!.length) {
                userDrawingData[event.userID]!.add([]);
              }
              userDrawingData[event.userID]![
                  userLimitCursor[event.userID]! - 1] = [
                event.drawingData!.copyWith(
                  point: event.drawingData!.point.copyWith(
                      x: event.drawingData!.point.x * widthCoefficient,
                      y: event.drawingData!.point.y * heightCoefficient),
                  userID: event.userID,
                )
              ];
            }
          }
        });
      }
    }
  }

  @override
  void dispose() {
    if (timer != null && timer!.isActive) {
      timer!.cancel();
    }

    _inputDrawingStreamSubscription?.cancel();
    _inputImageStreamSubscription?.cancel();
    _inputChatStreamSubscription?.cancel();
    _viewportChangeStreamSubscription?.cancel();
    _authorityChangeStreamSubscription?.cancel();
    _durationChangeStreamSubscription?.cancel();
    _requestDrawingDataSubscription?.cancel();

    transformationController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      child: SafeArea(child: Consumer(builder: (context, ref, _) {
        return Column(
          children: [
            ChangeNotifierBuilder(
                notifier: controller,
                builder: (context, controller, _) {
                  if (controller != null) {
                    return WhiteboardControllerView(
                      recordable: widget.enabledFeatures
                          .contains(WhiteboardFeature.recording),
                      controller: controller,
                      onPenSelected: _onPenSelected,
                      onTapEraser: _onTapEraser,
                      onTapUndo: _onTapUndo,
                      me: widget.me,
                      onTapClear: _onTapClear,
                      hostID: widget.hostID,
                      onTapClose: widget.onAttemptToClose,
                      onColorSelected: _onColorSelected,
                      canLoadImage: widget.enabledFeatures
                          .contains(WhiteboardFeature.modifyPhoto),
                      onTapRedo: _onTapRedo,
                      penType: penType,
                      selectedColor: color,
                      isRedoable: userLimitCursor[widget.me.id]! <
                          userDrawingData[widget.me.id]!.length,
                      isUndoable: userLimitCursor[widget.me.id]! > 0,
                      strokeWidth: strokeWidth,
                      onStrokeWidthChanged: _onStrokeWidthChanged,
                      onTapRecord: widget.onTapRecordButton,
                      onTapStrokeEraser: _onTapStrokeEraswer,
                      onLoadImage: _onLoadImage,
                      onSendChatMessage: _onSendChatMessage,
                      drawable: drawable,
                      onDrawingPermissionChanged: _onDrawingPermissionChanged,
                      onMicPermissionChanged: _onMicPermissionChanged,
                      onRequestDrawingPermission: _onRequestDrawingPermission,
                    );
                  } else {
                    return const SizedBox();
                  }
                }),
            Expanded(
              child: _WhiteBoard(
                key: _whiteBoardKey,
                onStartDrawing: _onStartDrawing,
                userDeletedStrokes: userDeletedStrokes,
                transformationController: transformationController,
                onDrawing: _onDrawing,
                onEndDrawing: _onEndDrawing,
                onCommitDrawing: _onCommitDrawing,
                localUserId: widget.me.id,
                localOnly: widget.inputStream == null,
                userDrawingData: userDrawingData,
                userLimitCursor: userLimitCursor,
                onViewportChange: _onViewportChange,
                controller: controller,
                backgroundImage: image,
                drawable: drawable,
                isSpannable:
                    widget.enabledFeatures.contains(WhiteboardFeature.span),
                penType: penType,
              ),
            )
          ],
        );
      })),
    );
  }

  // Store the actual pointer-down sample. Rebuild controls only on
  // stroke boundaries; normal pointer moves repaint the ink layer.
  void _onStartDrawing(PointerEvent? event) {
    if (penType != PenType.strokeEraser) {
      final cursor = userLimitCursor[widget.me.id]!;
      final strokes = userDrawingData[widget.me.id]!;
      if (cursor < strokes.length) {
        strokes.removeRange(cursor, strokes.length);
        userDeletedStrokes[widget.me.id]!.removeWhere((k, _) => k > cursor);
      }
      strokes.add([]);
      userLimitCursor[widget.me.id] = cursor + 1;
    }
    setState(() {});
    if (event != null) _draw(event);
  }

  void _onEndDrawing(PointerUpEvent event) => _draw(event);

  void _onDrawing(PointerMoveEvent event) => _draw(event);

  void _onCommitDrawing() {
    if (mounted) setState(() {});
  }

  void _onTapClear() {
    setState(() {
      setState(() {
        userDrawingData[widget.me.id]!.clear();
        userDeletedStrokes[widget.me.id]!.clear();
        userLimitCursor[widget.me.id] = 0;
        widget.onOutput?.call(BroadcastPaintData(
            drawingData: null,
            command: BroadcastCommand.clear,
            limitCursor: userLimitCursor[widget.me.id]!,
            userID: widget.me.id,
            boardSize: boardSize));
        log('clear');
      });
    });
  }

  void _onReceiveClear(String userID) {
    setState(() {
      userDrawingData[userID]?.clear();
      userDeletedStrokes[userID]?.clear();
      userLimitCursor[userID] = 0;
    });
  }

  void _onTapUndo() {
    setState(() {
      if (userLimitCursor[widget.me.id]! > 0) {
        userLimitCursor[widget.me.id] = userLimitCursor[widget.me.id]! - 1;
        widget.onOutput?.call(
          BroadcastPaintData(
            drawingData: null,
            command: BroadcastCommand.draw,
            limitCursor: userLimitCursor[widget.me.id]!,
            userID: widget.me.id,
            boardSize: boardSize,
          ),
        );
      }
      log('undo: $userLimitCursor');
    });
  }

  void _onTapEraser() {
    setState(() {
      penType = PenType.penEraser;
      log('eraser selected');
    });
    // Recompose the vector layer when switching tools.
  }

  void _onTapStrokeEraswer() {
    setState(() {
      penType = PenType.strokeEraser;
      log('stroke eraser selected');
    });
    // Recompose the vector layer when switching tools.
  }

  // _WhiteBoardState의 캐시를 무효화하기 위한 GlobalKey 사용
  final GlobalKey<_WhiteBoardState> _whiteBoardKey =
      GlobalKey<_WhiteBoardState>();

  void _onPenSelected(PenType type) {
    setState(() {
      penType = type;
      log('pen selected: $type');
    });
  }

  void _onColorSelected(Color color) {
    setState(() {
      this.color = color;
      log('color selected: $color');
    });
  }

  void _onTapRedo() {
    if (userLimitCursor[widget.me.id]! <
        userDrawingData[widget.me.id]!.length) {
      setState(() {
        userLimitCursor[widget.me.id] = userLimitCursor[widget.me.id]! + 1;

        widget.onOutput?.call(BroadcastPaintData(
            drawingData: null,
            command: BroadcastCommand.draw,
            limitCursor: userLimitCursor[widget.me.id]!,
            boardSize: boardSize,
            userID: widget.me.id));
      });
      log('redo: $userLimitCursor');
    }
  }

  void _onStrokeWidthChanged(double strokeWidth) {
    setState(() {
      this.strokeWidth = strokeWidth;
      log('stroke width changed: $strokeWidth');
    });
  }

  void _draw(PointerEvent event) {
    void appendOrErase() {
        if (penType == PenType.penEraser) {
          // 펜 지우개 모드일 때에는 그냥 투명색으로 똑같이 그려줍니다.
          userDrawingData[widget.me.id]!.last.add(DrawingData(
              point: PointVector(event.localPosition.dx, event.localPosition.dy,
                  event.pressure),
              color: Colors.transparent,
              userID: widget.me.id,
              penType: penType,
              strokeWidth: strokeWidth));
          widget.onOutput?.call(
            BroadcastPaintData(
              drawingData: userDrawingData[widget.me.id]!.last.last,
              command: BroadcastCommand.draw,
              limitCursor: userLimitCursor[widget.me.id]!,
              userID: widget.me.id,
              boardSize: boardSize,
            ),
          );
        } else if (penType == PenType.strokeEraser) {
          /// 선지우기 모드일 때에는 좌표가 해당 선을 스칠 때 선을 통째로 지웁니다.
          /// 지우는 방식은 undo와 redo를 위해서 실제로 지우지 않습니다.
          /// 대신 [deletedStrokes] 라는 [Map]에 key-value로 {지워진 cursor}-{지워진 stroke의 index}를 저장합니다.
          /// 그리고 limitCursor의 정합성을 위해 [limitCursor]를 1 증가시키면서 drawingData에는 빈 스트로크를 채워줍니다.
          /// 그러나 deletedStrokes에 이미 지워진 stroke의 index가 있으면 지우지 않습니다.
          /// 또한 투명색은 펜 지우개 모드가 아니면 선택할 수가 없는 색상이므로
          /// 투명색은 지우개 모드에서 그린 선으로 간주하고 지우지 않습니다.
          for (int i = 0; i < userDrawingData[widget.me.id]!.length; i++) {
            for (int j = 0; j < userDrawingData[widget.me.id]![i].length; j++) {
              if (userDeletedStrokes[widget.me.id]!.containsValue(i) ||
                  userDrawingData[widget.me.id]![i][j].color ==
                      Colors.transparent) {
                continue;
              }
              final distance = sqrt(pow(
                      userDrawingData[widget.me.id]![i][j].point.x -
                          event.localPosition.dx,
                      2) +
                  pow(
                      userDrawingData[widget.me.id]![i][j].point.y -
                          event.localPosition.dy,
                      2));
              if (distance < strokeWidth) {
                widget.onOutput?.call(
                  BroadcastPaintData(
                    drawingData: null,
                    command: BroadcastCommand.removeStroke,
                    limitCursor: userLimitCursor[widget.me.id]!,
                    userID: widget.me.id,
                    boardSize: boardSize,
                    removeStrokeIndex: i,
                  ),
                );

                setState(
                  () {
                    userDrawingData[widget.me.id]!.add([]);
                    userLimitCursor[widget.me.id] =
                        userLimitCursor[widget.me.id]! + 1;
                    userDeletedStrokes[widget.me.id]![
                        userLimitCursor[widget.me.id]!] = i;
                    log('Stroke Erased: $i, $userLimitCursor');
                  },
                );
              }
            }
          }
        } else {
          userDrawingData[widget.me.id]!.last.add(
                DrawingData(
                  point: PointVector(
                      event.localPosition.dx,
                      event.localPosition.dy,
                      penType == PenType.pen ? event.pressure : 0.5),
                  color: color,
                  userID: widget.me.id,
                  penType: penType,
                  strokeWidth: strokeWidth,
                ),
              );
          widget.onOutput?.call(
            BroadcastPaintData(
              drawingData: userDrawingData[widget.me.id]!.last.last,
              boardSize: boardSize,
              command: BroadcastCommand.draw,
              limitCursor: userLimitCursor[widget.me.id]!,
              userID: widget.me.id,
            ),
          );
        }
    }
    if (penType == PenType.strokeEraser || widget.inputStream != null) {
      // Structural deletion/live mode retains the existing update contract.
      setState(appendOrErase);
    } else {
      appendOrErase();
      _whiteBoardKey.currentState?.onInkChanged();
    }
  }

  Future<void> _onLoadImage(ui.Image uiImage) async {
    setState(() {
      image = uiImage;
    });
    final file = File('${(await getTemporaryDirectory()).path}/image.png');
    final imageFile = await file.create();
    final imageByte = await uiImage.toByteData(format: ui.ImageByteFormat.png);
    await imageFile.writeAsBytes(imageByte!.buffer.asUint8List());
    widget.onLoadNewImage?.call(imageFile);
  }

  Future<void> _inputImageStreamListener(ImageChangeEvent event) async {
    await _turnImageUrlToUiImage(event.imageUrl).then((image) => setState(() {
          this.image = image;
        }));
  }

  void _onViewportChange(Matrix4 matrix) {
    widget.onOutput?.call(
      ViewportChangeEvent(
        matrix: matrix,
        boardSize: boardSize,
      ),
    );
  }

  void _onSendChatMessage(String message) {
    widget.onOutput?.call(
      WhiteboardChatMessage(
        message: message,
        nickname: widget.me.nickname,
        sentAt: DateTime.now(),
      ),
    );
    ref.read(chatMessageStateProvider.notifier).addMessage(
          WhiteboardChatMessage(
            message: message,
            nickname: widget.me.nickname,
            sentAt: DateTime.now(),
          ),
        );
  }

  void _onMicPermissionChanged(WhiteboardUser user, bool allow) {
    widget.onOutput
        ?.call(PermissionChangeEvent(microphone: allow, userID: user.id));
    controller.adjustPermissionOfUser(
        userID: user.id,
        permissionEvent:
            PermissionChangeEvent(microphone: allow, userID: user.id));
  }

  void _onDrawingPermissionChanged(WhiteboardUser user, bool allow) {
    widget.onOutput
        ?.call(PermissionChangeEvent(drawing: allow, userID: user.id));
    controller.adjustPermissionOfUser(
        userID: user.id,
        permissionEvent:
            PermissionChangeEvent(drawing: allow, userID: user.id));
  }

  void _onRequestDrawingPermission() {
    widget.onOutput?.call(
      DrawingPermissionRequest(
        nickname: widget.me.nickname,
        userID: widget.me.id,
      ),
    );
  }

  Future<ui.Image?> _turnImageUrlToUiImage(String imageUrl) async {
    if (imageUrl.isNotEmpty) {
      final completer = Completer<ImageInfo>();
      final img = NetworkImage(imageUrl);
      img.resolve(ImageConfiguration.empty).addListener(
        ImageStreamListener((info, _) {
          completer.complete(info);
        }),
      );
      final imageInfo = await completer.future;

      return imageInfo.image;
    } else {
      return null;
    }
  }
}

class _WhiteBoard extends StatefulWidget {
  final void Function(PointerEvent? event) onStartDrawing;
  final void Function(PointerMoveEvent event) onDrawing;
  final void Function(PointerUpEvent event) onEndDrawing;
  final VoidCallback onCommitDrawing;
  final String localUserId;
  final bool localOnly;
  final void Function(Matrix4 data) onViewportChange;
  final ui.Image? backgroundImage;
  final Map<String, List<List<DrawingData>>> userDrawingData;
  final Map<String, int> userLimitCursor;
  final Map<String, Map<int, int>> userDeletedStrokes;
  final TransformationController transformationController;
  final bool drawable;
  final bool isSpannable;
  final WhiteboardController controller;
  final PenType penType;

  const _WhiteBoard({
    super.key,
    required this.onStartDrawing,
    required this.onDrawing,
    required this.onEndDrawing,
    required this.onCommitDrawing,
    required this.localUserId,
    required this.localOnly,
    this.backgroundImage,
    required this.userDrawingData,
    required this.userLimitCursor,
    required this.userDeletedStrokes,
    required this.onViewportChange,
    required this.transformationController,
    required this.drawable,
    required this.isSpannable,
    required this.controller,
    required this.penType,
  });

  @override
  State<_WhiteBoard> createState() => _WhiteBoardState();
}

class _WhiteBoardState extends State<_WhiteBoard> {
  bool panMode = false;
  late final TransformationController transformationController;
  final ValueNotifier<int> _inkChanges = ValueNotifier(0);
  final InkStrokePathCache _paths = InkStrokePathCache();
  late final InkPictureCache _completed = InkPictureCache(_paths);
  int? _drawingPointer;

  void onInkChanged() {
    if (mounted) _inkChanges.value++;
  }

  void _onTransform() {
    if (panMode && widget.controller.pointers.isNotEmpty) {
      widget.onViewportChange(transformationController.value);
    }
  }

  @override
  void initState() {
    super.initState();
    transformationController = widget.transformationController;
    transformationController.addListener(_onTransform);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual,
          overlays: [SystemUiOverlay.bottom]);
    });
  }

  @override
  void dispose() {
    transformationController.removeListener(_onTransform);
    _inkChanges.dispose();
    _completed.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual,
        overlays: [SystemUiOverlay.top, SystemUiOverlay.bottom]);
    super.dispose();
  }

  bool _allowed(PointerEvent event) =>
      !widget.controller.isStylusMode ||
      event.kind == PointerDeviceKind.stylus ||
      event.kind == PointerDeviceKind.invertedStylus;

  // The controller admits stylus input before touch input and rejects palms
  // while a pen is down. Ignored touches must never change the active stroke,
  // including when the platform later sends their up/cancel events.
  bool _isTrackedPointer(PointerEvent event) =>
      widget.controller.pointers.any((pointer) =>
          pointer.$1 == event.pointer && pointer.$2 == event.kind);

  void _commitStroke() {
    if (_drawingPointer == null) return;
    _drawingPointer = null;
    widget.onCommitDrawing();
  }

  void _startStroke(PointerEvent event) {
    if (_drawingPointer == event.pointer) return;
    _commitStroke();
    _drawingPointer = event.pointer;
    widget.onStartDrawing(event);
  }

  void _pointerDown(PointerDownEvent event) {
    if (!widget.drawable) return;
    widget.controller.addPointer(pointer: event.pointer, deviceKind: event.kind);
    if (!_isTrackedPointer(event) || !_allowed(event) || panMode) return;
    if (widget.controller.isInMultiplePointers) {
      // Two genuine drawing touches pause ink. Close the old stroke now so
      // the remaining finger cannot connect across unrecorded navigation.
      // A palm rejected above cannot commit or split a stylus stroke.
      _commitStroke();
      return;
    }
    if (widget.controller.activeDrawingPointerId != event.pointer) return;
    _startStroke(event);
  }

  void _pointerMove(PointerMoveEvent event) {
    if (!widget.drawable || panMode ||
        !_isTrackedPointer(event) || widget.controller.isInMultiplePointers ||
        !_allowed(event)) {
      return;
    }
    final pointers = widget.controller.pointers;
    if (pointers.length != 1 || pointers.single.$1 != event.pointer) return;
    if (_drawingPointer != event.pointer) {
      // Resume the remaining pointer at its first actual sample, not a
      // phantom empty stroke when a second finger/palm is lifted.
      _startStroke(event);
      return;
    }
    widget.onDrawing(event);
  }

  void _pointerUp(PointerUpEvent event) {
    if (!_isTrackedPointer(event)) return;
    final owned = _drawingPointer == event.pointer;
    if (owned && widget.drawable && !panMode &&
        !widget.controller.isInMultiplePointers && _allowed(event)) {
      widget.onEndDrawing(event);
    }
    widget.controller.popPointer(pointer: event.pointer, deviceKind: event.kind);
    if (owned) _commitStroke();
  }

  void _pointerCancel(PointerCancelEvent event) {
    if (!_isTrackedPointer(event)) return;
    widget.controller.popPointer(pointer: event.pointer, deviceKind: event.kind);
    if (_drawingPointer == event.pointer) _commitStroke();
  }

  List<DrawingData>? _activeStroke() {
    if (_drawingPointer == null || widget.penType == PenType.strokeEraser) {
      return null;
    }
    final strokes = widget.userDrawingData[widget.localUserId];
    final cursor = widget.userLimitCursor[widget.localUserId] ?? 0;
    if (strokes == null || cursor <= 0 || cursor > strokes.length) return null;
    return strokes[cursor - 1];
  }

  Widget _inkCanvas(Size size) {
    final visible = visibleInkStrokes(
      widget.userDrawingData, widget.userLimitCursor, widget.userDeletedStrokes,
    );
    // A clear-blend eraser must composite against all prior ink. Live
    // participants can append to remote strokes at any time; keep their
    // drawing order intact with the combined vector layer.
    final split = widget.localOnly && widget.userDrawingData.length == 1 &&
        widget.penType != PenType.penEraser &&
        widget.penType != PenType.strokeEraser;
    final active = split ? _activeStroke() : null;
    final completed = split
        ? [for (final stroke in visible) if (!identical(stroke, active)) stroke]
        : visible;

    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          RepaintBoundary(
            child: CustomPaint(size: size,
                painter: InkBackgroundPainter(widget.backgroundImage)),
          ),
          RepaintBoundary(
            child: CustomPaint(
              size: size,
              isComplex: true,
              willChange: !split,
              painter: InkLayerPainter(
                completed, _paths,
                pictures: split ? _completed : null,
                repaint: split ? null : _inkChanges,
                alwaysRepaint: !split,
              ),
            ),
          ),
          if (split)
            RepaintBoundary(
              child: CustomPaint(
                size: size, willChange: true,
                painter: ActiveInkPainter(_activeStroke, _paths,
                    repaint: _inkChanges),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.sizeOf(context);
    final boardSize = Size(media.width, media.height * 4);
    return Scaffold(
      floatingActionButtonLocation: FloatingActionButtonLocation.startFloat,
      floatingActionButton: widget.drawable && widget.isSpannable
          ? FloatingActionButton.small(
              onPressed: () {
                _commitStroke();
                setState(() => panMode = !panMode);
              },
              backgroundColor: Colors.black,
              child: Center(child: Icon(
                !panMode ? Icons.pan_tool : Icons.edit, color: Colors.white,
              )),
            )
          : null,
      body: InteractiveViewer.builder(
        panEnabled: panMode,
        scaleEnabled: false,
        transformationController: transformationController,
        builder: (BuildContext context, Quad viewport) => Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: _pointerDown,
          onPointerMove: _pointerMove,
          onPointerUp: _pointerUp,
          onPointerCancel: _pointerCancel,
          child: SizedBox(
            width: boardSize.width,
            height: boardSize.height,
            child: LayoutBuilder(
              builder: (_, constraints) => _inkCanvas(
                Size(constraints.maxWidth, constraints.maxHeight),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
