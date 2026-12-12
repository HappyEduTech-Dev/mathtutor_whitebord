import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/svg.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:math_tutor_whiteboard/change_notifier_builder.dart';
import 'package:math_tutor_whiteboard/states/chat_message_state.dart';
import 'package:math_tutor_whiteboard/whiteboard_controller.dart';
import 'popups/chat_message_bottom_sheet.dart';
// import 'popups/media_source_selection_bottom_sheet.dart';
import 'popups/tool_selection_popup.dart';
import 'popups/user_list_bottom_sheet.dart';
import 'types/types.dart';
import 'dart:ui' as ui;

class WhiteboardControllerView extends ConsumerStatefulWidget {
  final bool canLoadImage;
  final void Function(PenType type) onPenSelected;
  final VoidCallback onTapEraser;
  final VoidCallback onTapUndo;
  final VoidCallback onTapClear;
  final VoidCallback onTapClose;
  final void Function(String message) onSendChatMessage;
  final void Function(Color color) onColorSelected;
  final Color selectedColor;
  final PenType penType;
  final PenType drawingTool;
  final double eraserWidth;
  final VoidCallback onTapRedo;
  final bool isUndoable;
  final bool isRedoable;
  final double strokeWidth;
  final void Function(double strokeWidth) onStrokeWidthChanged;
  final VoidCallback onTapRecord;
  final VoidCallback onTapStrokeEraser;
  final bool drawable;
  final void Function(ui.Image file) onLoadImage;
  final void Function(WhiteboardUser user, bool allow) onMicPermissionChanged;
  final void Function(WhiteboardUser user, bool allow)
      onDrawingPermissionChanged;
  final WhiteboardUser me;
  final WhiteboardController controller;
  final bool recordable;
  final String? hostID;
  final VoidCallback onRequestDrawingPermission;

  const WhiteboardControllerView(
      {required this.onRequestDrawingPermission,
      this.hostID,
      required this.recordable,
      required this.controller,
      required this.me,
      required this.onMicPermissionChanged,
      required this.onDrawingPermissionChanged,
      required this.drawable,
      required this.onSendChatMessage,
      required this.onLoadImage,
      required this.onTapStrokeEraser,
      super.key,
      required this.onPenSelected,
      required this.onTapEraser,
      required this.onTapUndo,
      required this.onTapClear,
      required this.onTapClose,
      required this.onColorSelected,
      required this.canLoadImage,
      required this.selectedColor,
      required this.penType,
      this.drawingTool = PenType.pen,
      this.eraserWidth = 16,
      required this.onTapRedo,
      required this.isUndoable,
      required this.isRedoable,
      required this.strokeWidth,
      required this.onStrokeWidthChanged,
      required this.onTapRecord});

  @override
  ConsumerState<WhiteboardControllerView> createState() =>
      _WhiteboardControllerState();
}

class _WhiteboardControllerState
    extends ConsumerState<WhiteboardControllerView> {
  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
          color: Colors.white,
          border: Border(bottom: BorderSide(color: Colors.grey))),
      padding: EdgeInsets.only(
          top: 8 / 360 * MediaQuery.of(context).size.width,
          bottom: 8 / 360 * MediaQuery.of(context).size.width),
      child: Row(
        children: [
          SizedBox(
            width: 72 / 360 * MediaQuery.of(context).size.width,
            child: widget.recordable
                ? RecordButton(
                    isRecording: widget.controller.recordingState ==
                        RecordingState.recording,
                    onTap: widget.onTapRecord,
                    remainingTime: widget.controller.currentSecond,
                  )
                : widget.controller.liveEndAt == null
                    ? const SizedBox()
                    : ChangeNotifierBuilder(
                        notifier: widget.controller,
                        builder: (context, notifier, child) => TimeIndicator(
                          remainingTime: notifier?.liveDuration ??
                              const Duration(minutes: 20),
                        ),
                      ),
          ),
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (widget.drawable)
                  Expanded(
                    child: Container(
                      decoration: BoxDecoration(
                          color: Colors.grey[350],
                          borderRadius: BorderRadius.circular(34)),
                      padding: EdgeInsets.symmetric(
                          vertical:
                              4 / 360 * MediaQuery.of(context).size.width),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Expanded(
                            child: GestureDetector(
                              key: const ValueKey('drawing-tool'),
                              behavior: HitTestBehavior.opaque,
                              onTapUp: (detail) {
                                if (_erasing) {
                                  widget.onPenSelected(widget.drawingTool);
                                } else {
                                  showToolSelectionPopup(
                                      context, detail.globalPosition);
                                }
                              },
                              child: Semantics(
                                label: _erasing ? '필기 도구로 돌아가기' : '필기 도구 설정',
                                button: true,
                                child: SizedBox(
                                  height: 48,
                                  child: Center(child: _toolButtonBuilder()),
                                ),
                              ),
                            ),
                          ),
                          _eraserButton(partial: true),
                          _eraserButton(partial: false),
                          Expanded(
                            child: IconButton(
                              key: const ValueKey('undo-ink'),
                              tooltip: '실행 취소',
                              padding: EdgeInsets.zero,
                              onPressed: widget.isUndoable ? widget.onTapUndo : null,
                              icon: const Icon(Icons.undo),
                            ),
                          ),
                          Expanded(
                            child: IconButton(
                              key: const ValueKey('redo-ink'),
                              tooltip: '다시 실행',
                              padding: EdgeInsets.zero,
                              onPressed: widget.isRedoable ? widget.onTapRedo : null,
                              icon: const Icon(Icons.redo),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                else if (widget.hostID != null && widget.hostID != widget.me.id)
                  TextButton(
                      onPressed: widget.onRequestDrawingPermission,
                      child: const Text('그리기 권한 요청')),
                Padding(
                  padding: EdgeInsets.symmetric(
                      horizontal: 7 / 360 * MediaQuery.of(context).size.width),
                  child: Builder(
                    builder: (context) {
                      final chatUserListState = widget.controller.users;
                      if (chatUserListState.isEmpty) {
                        return const SizedBox();
                      } else {
                        return InkWell(
                          onTap: () => showUserlistModalBottomSheet(context),
                          child: SvgPicture.asset(
                            'assets/user.svg',
                            package: 'math_tutor_whiteboard',
                          ),
                        );
                      }
                    },
                  ),
                ),
                Consumer(
                  builder: (context, ref, child) {
                    final chatMessageState = ref.watch(chatMessageStateProvider
                        .select((value) => value.messages));
                    final hasNew = ref.watch(chatMessageStateProvider
                        .select((value) => value.hasNewMessage));
                    if (chatMessageState.isEmpty) {
                      return const SizedBox();
                    } else {
                      return Badge(
                        isLabelVisible: hasNew,
                        label: const Text(
                          'N',
                          style: TextStyle(color: Colors.white, fontSize: 7),
                        ),
                        backgroundColor: Colors.red,
                        alignment: Alignment.topRight,
                        offset: const Offset(3, -3),
                        child: InkWell(
                          onTap: () => showChatModalBottomSheet(context),
                          child: SvgPicture.asset(
                            'assets/chat.svg',
                            package: 'math_tutor_whiteboard',
                          ),
                        ),
                      );
                    }
                  },
                ),
              ],
            ),
          ),
          SizedBox(width: 14 / 360 * MediaQuery.of(context).size.width),
          InkWell(
            onTap: widget.onTapClose,
            child: SvgPicture.asset('assets/ex.svg',
                package: "math_tutor_whiteboard"),
          ),
          SizedBox(width: 14 / 360 * MediaQuery.of(context).size.width),
        ],
      ),
    );
  }

  bool get _erasing => widget.penType == PenType.penEraser;

  Widget _eraserButton({required bool partial}) {
    final selected = partial && _erasing;
    final label = partial ? '부분 지우개' : '전체 지우기';
    final color = selected ? Colors.white : const Color(0xff282828);
    return Expanded(
      child: Semantics(
        button: true,
        selected: partial ? selected : null,
        label: label,
        hint: partial ? '길게 누르면 지우개 크기를 조절합니다' : null,
        child: GestureDetector(
          key: ValueKey(partial ? 'partial-eraser' : 'clear-all'),
          behavior: HitTestBehavior.opaque,
          onTap: partial ? widget.onTapEraser : widget.onTapClear,
          onLongPressStart: partial
              ? (detail) {
                  if (!_erasing) widget.onTapEraser();
                  showToolSelectionPopup(context, detail.globalPosition,
                      initialTool: PenType.penEraser);
                }
              : null,
          child: Container(
            height: 48,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              color: selected ? const Color(0xff135dd8) : Colors.transparent,
            ),
            child: ExcludeSemantics(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SvgPicture.asset(
                      partial ? 'assets/eraser.svg' : 'assets/clear_all.svg',
                      package: 'math_tutor_whiteboard',
                      width: 28,
                      height: 28,
                      colorFilter: partial
                          ? ColorFilter.mode(color, BlendMode.srcIn)
                          : null,
                    ),
                    Text(partial ? '부분' : '전체',
                        style: TextStyle(
                            color: color,
                            height: 1.15,
                            fontSize: 12,
                            fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _toolButtonBuilder() {
    switch (_erasing ? widget.drawingTool : widget.penType) {
      case PenType.highlighter:
        return FaIcon(FontAwesomeIcons.highlighter,
            color: widget.selectedColor, size: 20);
      case PenType.pen:
        return FaIcon(FontAwesomeIcons.pen,
            color: widget.selectedColor, size: 20);
      case PenType.strokeEraser:
        return const FaIcon(
          FontAwesomeIcons.eraser,
          size: 20,
        );
      case PenType.penEraser:
        return SvgPicture.asset('assets/eraser.svg',
            package: 'math_tutor_whiteboard');
    }
  }

  Future showToolSelectionPopup(BuildContext context, Offset position,
      {PenType? initialTool}) {
    return Navigator.of(context).push(PageRouteBuilder(
      opaque: false,
      pageBuilder: (context, animation, secondaryAnimation) {
        return ToolSelectionPopup(
          initialTool: initialTool ?? widget.penType,
          onColorChanged: widget.onColorSelected,
          initialWidth: widget.strokeWidth,
          initialEraserWidth: widget.eraserWidth,
          onStrokeWidthChanged: widget.onStrokeWidthChanged,
          initialColor: widget.selectedColor,
          onToolChanged: widget.onPenSelected,
          position: position,
        );
      },
    ));
  }

  void showUserlistModalBottomSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (c) => UserListBottomSheet(
        onChangeDrawPermission: widget.onDrawingPermissionChanged,
        controller: widget.controller,
        onChangeMicPermission: widget.onMicPermissionChanged,
        hostID: widget.hostID!,
        me: widget.me,
      ),
      isScrollControlled: true,
    );
  }

  Future<void> showChatModalBottomSheet(BuildContext context) async {
    final notifier = ref.watch(chatMessageStateProvider.notifier);
    notifier.checkLastMessageTime();
    notifier.setSeeingChat(true);
    await showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (c) => ChatMessageBottomSheet(
        onSend: widget.onSendChatMessage,
      ),
      isScrollControlled: true,
    );
    notifier.setSeeingChat(false);
  }
}

class TimeIndicator extends StatelessWidget {
  final Duration remainingTime;

  const TimeIndicator({super.key, required this.remainingTime});

  @override
  Widget build(BuildContext context) {
    return Text(
      '${(remainingTime.inMinutes).toString().padLeft(2, '0')}:${(remainingTime.inSeconds - remainingTime.inMinutes * 60).toString().padLeft(2, '0')}',
      textAlign: TextAlign.center,
      style: const TextStyle(
          fontSize: 11, color: Color(0xff7d7d7d), fontWeight: FontWeight.w300),
    );
  }
}

class RecordButton extends StatelessWidget {
  final bool isRecording;
  final VoidCallback onTap;
  final int? remainingTime;
  const RecordButton({
    super.key,
    required this.isRecording,
    required this.onTap,
    this.remainingTime,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SvgPicture.asset(
              isRecording ? 'assets/stop.svg' : 'assets/record.svg',
              package: 'math_tutor_whiteboard'),
          if (remainingTime != null) ...[
            const SizedBox(
              height: 3,
            ),
            Text(
              '${(remainingTime! ~/ 60).toString().padLeft(2, '0')}:${(remainingTime! % 60).toString().padLeft(2, '0')}',
              style: const TextStyle(
                  fontSize: 11,
                  color: Color(0xff7d7d7d),
                  fontWeight: FontWeight.w300),
            )
          ]
        ],
      ),
    );
  }
}
