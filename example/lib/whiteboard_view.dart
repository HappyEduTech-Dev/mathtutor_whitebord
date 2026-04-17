import 'dart:async';
import 'dart:developer';
import 'dart:io';
import 'package:example/livekit_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_background/flutter_background.dart';

import 'package:math_tutor_whiteboard/math_tutor_whiteboard.dart';
import 'package:math_tutor_whiteboard/types/features.dart';
import 'package:math_tutor_whiteboard/types/types.dart';
import 'package:math_tutor_whiteboard/whiteboard_controller.dart';

const kFileCode = 100;

const kDrawingCode = 200;

const kChatMessageCode = 300;

const kServerEventCode = 400;

const kViewportCode = 500;

const kUserCode = 600;

class WhiteboardView extends StatefulWidget {
  final WhiteboardMode mode;
  final WhiteboardUser me;
  final String? hostID;

  const WhiteboardView({
    super.key,
    required this.mode,
    required this.me,
    this.hostID,
  });

  @override
  State<WhiteboardView> createState() => _WhiteboardViewState();
}

class _WhiteboardViewState extends State<WhiteboardView> {
  Stream? inputStream;
  StreamController? outputStream;
  late final LivekitService service;
  late final Future initFuture;
  late final WhiteboardController controller;
  bool isConnected = false;
  BatchDrawingData? preDrawnData;
  @override
  void initState() {
    if (widget.mode.isUsingWebSocket) {
      service = LivekitService(
        onConnected: (preDrawnData) {
          setState(() {
            this.preDrawnData = preDrawnData;
            isConnected = true;
          });
          controller.addUser(
            WhiteboardUser(
              isHost: widget.hostID == widget.me.id,
              nickname: widget.me.nickname,
              micEnabled: true,
              drawingEnabled: widget.hostID == widget.me.id,
              id: widget.me.id,
            ),
          );
          final whiteboardUsers = service.getUserList();
          if (whiteboardUsers.isNotEmpty) {
            for (final user in whiteboardUsers) {
              controller.addUser(user);
            }
          }
        },
      );
      initFuture = (() async {
        try {
          if (Platform.isAndroid) {
            await startService();
          }
          await service.joinRoom(widget.hostID != widget.me.id, widget.me);
        } catch (e, stackTrace) {
          log(e.toString(), stackTrace: stackTrace);
          if (!mounted) return;
          Navigator.of(context).pop();
        }
      })();
    }
    controller = WhiteboardController(
        recordDuration: const Duration(minutes: 20),
        recorder: DefaultRecorder());
    controller.addListener(_controllerListener);
    super.initState();
    if (widget.mode.isUsingWebSocket) {
      inputStream = service.incomingStream;
      service.incomingStream.listen((event) {
        if (event is UserEvent) {
          if (event.isJoin) {
            if (controller.users
                .any((element) => element.id == event.user.id)) {
              return;
            }
            controller.addUser(event.user);
            if (!mounted) return;
            showDialog(
              context: context,
              builder: (context) {
                return AlertDialog(
                  title: Text('${event.user.nickname} joined the room'),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('OK'),
                    ),
                  ],
                );
              },
            );
          } else {
            controller.removeUser(event.user);
            if (!mounted) return;
            showDialog(
              context: context,
              builder: (context) {
                return AlertDialog(
                  title: Text('${event.user.nickname} left the room'),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('OK'),
                    ),
                  ],
                );
              },
            );
          }
        }
      });
    }
  }

  @override
  Future<void> dispose() async {
    if (widget.mode.isUsingWebSocket) {
      service.leaveRoom();
    }
    controller.removeListener(_controllerListener);
    super.dispose();
    if (isConnected && Platform.isAndroid) {
      await endService();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      child: widget.mode != WhiteboardMode.liveTeaching &&
              widget.mode != WhiteboardMode.participant
          ? MathTutorWhiteBoard(
              enabledFeatures: const {
                WhiteboardFeature.modifyPhoto,
                WhiteboardFeature.recording,
                WhiteboardFeature.span
              },
              controller: controller,
              // preloadImage: const NetworkImage('https://picsum.photos/640/320'),
              me: widget.me,
              hostID: widget.hostID,
              onAttemptToClose: () async {
                final result = await showDialog(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: const Text('Are you sure?'),
                    content: const Text(
                        'You will lose all unsaved changes if you close the whiteboard.'),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: const Text('Cancel'),
                      ),
                      TextButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: const Text('Close'),
                      ),
                    ],
                  ),
                );
                if (!context.mounted) return;
                if (result == true) {
                  Navigator.of(context).pop();
                }
              },
              onOutput: (data) {},
              onTapRecordButton: () async {
                switch (controller.recordingState) {
                  case RecordingState.idle:
                    controller.startRecording();
                    break;
                  case RecordingState.recording:
                    await controller.pauseRecording();
                    if (context.mounted) {
                      final result = await showDialog(
                        context: context,
                        builder: (context) => AlertDialog(
                          title: const Text('Are you sure?'),
                          content: const Text(
                              'You will lose all unsaved changes if you close the whiteboard.'),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(context, false),
                              child: const Text('Cancel'),
                            ),
                            TextButton(
                              onPressed: () => Navigator.pop(context, true),
                              child: const Text('Close'),
                            ),
                          ],
                        ),
                      );
                      if (result == true) {
                        await controller.stopRecording();
                        if (!context.mounted) return;
                        Navigator.of(context)
                            .pop(File(controller.recordingPath!));
                      } else {
                        await controller.resumeRecording();
                      }
                    } else {
                      await controller.resumeRecording();
                    }
                    break;
                  case RecordingState.paused:
                    controller.resumeRecording();
                    break;
                  case RecordingState.completed:
                    break;
                  case RecordingState.error:
                    break;
                }
              },
            )
          : FutureBuilder(
              future: initFuture,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.done &&
                    isConnected) {
                  inputStream?.listen((event) {
                    if (event is DrawingPermissionRequest) {
                      if (!context.mounted) return;
                      showDialog(
                        context: context,
                        builder: (context) {
                          return AlertDialog(
                            title: const Text('Drawing Permission Request'),
                            content: Text(
                                '${event.nickname} wants to draw on the whiteboard.'),
                            actions: [
                              TextButton(
                                  onPressed: () {
                                    service.changeDrawingPermission(
                                        event.userID, true);
                                    Navigator.of(context).pop();
                                  },
                                  child: const Text('Grant')),
                              TextButton(
                                  onPressed: Navigator.of(context).pop,
                                  child: const Text('Deny')),
                            ],
                          );
                        },
                      );
                    } else if (event is PermissionChangeEvent) {
                      if (event.drawing != null &&
                          widget.hostID != widget.me.id &&
                          event.userID == widget.me.id) {
                        if (event.drawing!) {
                          if (!context.mounted) return;
                          showDialog(
                              context: context,
                              builder: (context) {
                                return AlertDialog(
                                  title:
                                      const Text('Drawing Permission Granted'),
                                  content: const Text(
                                      'You can now draw on the whiteboard.'),
                                  actions: [
                                    TextButton(
                                        onPressed: Navigator.of(context).pop,
                                        child: const Text('OK')),
                                  ],
                                );
                              });
                        } else {
                          if (!context.mounted) return;
                          showDialog(
                              context: context,
                              builder: (context) {
                                return AlertDialog(
                                  title:
                                      const Text('Drawing Permission Denied'),
                                  content: const Text(
                                      'You can no longer draw on the whiteboard.'),
                                  actions: [
                                    TextButton(
                                        onPressed: Navigator.of(context).pop,
                                        child: const Text('OK')),
                                  ],
                                );
                              });
                        }
                      }
                    } else if (event is DrawingPermissionTryGranting) {
                      // Host is trying to grant drawing permission to a user
                      // Would you accept it?
                      if (!context.mounted) return;
                      showDialog(
                        context: context,
                        builder: (context) {
                          return AlertDialog(
                            title: const Text('Drawing Permission Granted'),
                            content: const Text(
                                'Tutor wants to draw on the whiteboard.'),
                            actions: [
                              TextButton(
                                  onPressed: () {
                                    service
                                        .respondToDrawingPermissionGrant(true);
                                    Navigator.of(context).pop();
                                  },
                                  child: const Text('Grant')),
                              TextButton(
                                  onPressed: () {
                                    service
                                        .respondToDrawingPermissionGrant(false);
                                    Navigator.of(context).pop();
                                  },
                                  child: const Text('Deny')),
                            ],
                          );
                        },
                      );
                    }
                  });
                  return MathTutorWhiteBoard(
                    enabledFeatures: {
                      if (widget.mode == WhiteboardMode.liveTeaching) ...{
                        WhiteboardFeature.modifyPhoto,
                      },
                      WhiteboardFeature.span,
                      WhiteboardFeature.chat,
                    },
                    controller: controller,
                    hostID: widget.hostID,
                    // preloadImage:
                    //     const NetworkImage('https://picsum.photos/640/320'),
                    me: widget.me,
                    inputStream: inputStream,
                    onLoadNewImage: (file) {
                      service.shareImageFile(file);
                    },
                    preDrawnData: preDrawnData,
                    onOutput: (event) {
                      if (event is WhiteboardChatMessage) {
                        service.sendChatMessage(event);
                      } else if (event is File) {
                        service.shareImageFile(event);
                      } else if (event is BroadcastPaintData) {
                        service.sendDrawingData(event);
                      } else if (event is ViewportChangeEvent) {
                        service.sendViewportChangeData(event);
                      } else if (event is PermissionChangeEvent) {
                        if (event.microphone != null) {
                          if (event.userID! != widget.me.id) {
                            service.changeMicrophonePermission(
                                event.userID!, event.microphone!);
                          } else {
                            service.changeMyMicrophone(event.microphone!);
                          }
                        }
                        if (event.drawing != null) {
                          if (event.drawing == true) {
                            service.tryGrantingDrawingPermission(
                              event.userID!,
                            );
                          } else {
                            service.changeDrawingPermission(
                                event.userID!, event.drawing!);
                          }
                        }
                      } else if (event is BatchDrawingData) {
                        service.sendBatchDrawingData(data: event);
                      } else if (event is DrawingPermissionRequest) {
                        service.requestPermissionChange(event);
                      } else {
                        throw UnimplementedError();
                      }
                    },
                    onAttemptToClose: () async {
                      if (controller.recordingState ==
                          RecordingState.recording) {
                        controller.pauseRecording();
                      }
                      final result = await showDialog(
                        context: context,
                        builder: (context) => AlertDialog(
                          title: const Text('Are you sure?'),
                          content: const Text(
                              'You will lose all unsaved changes if you close the whiteboard.'),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(context, false),
                              child: const Text('Cancel'),
                            ),
                            TextButton(
                              onPressed: () => Navigator.pop(context, true),
                              child: const Text('Close'),
                            ),
                          ],
                        ),
                      );
                      if (!context.mounted) return;
                      if (result == true) {
                        service.leaveRoom();
                        controller.stopRecording();
                        Navigator.pop(context);
                      } else {
                        if (controller.recordingState ==
                            RecordingState.paused) {
                          controller.resumeRecording();
                        }
                      }
                    },
                    onTapRecordButton: () async {
                      switch (controller.recordingState) {
                        case RecordingState.idle:
                          controller.startRecording();
                          break;
                        case RecordingState.recording:
                          controller.pauseRecording();
                          final result = await showDialog(
                            context: context,
                            builder: (context) => AlertDialog(
                              title: const Text('Are you sure?'),
                              content: const Text(
                                  'You will lose all unsaved changes if you close the whiteboard.'),
                              actions: [
                                TextButton(
                                  onPressed: () =>
                                      Navigator.pop(context, false),
                                  child: const Text('Cancel'),
                                ),
                                TextButton(
                                  onPressed: () => Navigator.pop(context, true),
                                  child: const Text('Close'),
                                ),
                              ],
                            ),
                          );
                          if (!context.mounted) return;
                          if (result == true) {
                            await controller.stopRecording();
                            if (!context.mounted) return;
                            Navigator.of(context)
                                .pop(File(controller.recordingPath!));
                          } else {
                            controller.resumeRecording();
                          }
                          break;
                        case RecordingState.paused:
                          controller.resumeRecording();
                          break;
                        case RecordingState.completed:
                          break;
                        case RecordingState.error:
                          break;
                      }
                    },
                  );
                } else {
                  return const Center(
                    child: CircularProgressIndicator(),
                  );
                }
              }),
    );
  }

  void _controllerListener() {}

  Future<void> startService() async {
    const androidConfig = FlutterBackgroundAndroidConfig(
      notificationTitle: '매쓰튜터 개발용 화면 공유',
      notificationText: '라이브 화면을 공유 중입니다.',
      notificationImportance: AndroidNotificationImportance
          .normal, // Default is ic_launcher from folder mipmap
    );
    await FlutterBackground.initialize(androidConfig: androidConfig);
    final result = await FlutterBackground.enableBackgroundExecution();
    if (!result) {
      throw Exception('Background execution not enabled');
    }
  }

  Future<void> endService() async {
    final result = await FlutterBackground.disableBackgroundExecution();
    if (!result) {
      throw Exception('Background execution not disabled');
    }
  }
}
