import 'package:flutter/material.dart';
import 'package:flutter_colorpicker/flutter_colorpicker.dart';
import 'package:flutter_svg/svg.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:math_tutor_whiteboard/types/types.dart';

class ToolSelectionPopup extends StatefulWidget {
  final PenType initialTool;
  final double initialWidth;
  final double initialEraserWidth;
  final Color initialColor;
  final void Function(double width) onStrokeWidthChanged;
  final void Function(PenType tool) onToolChanged;
  final Offset position;
  final void Function(Color color) onColorChanged;
  const ToolSelectionPopup(
      {super.key,
      required this.initialTool,
      required this.initialWidth,
      this.initialEraserWidth = 16,
      required this.onStrokeWidthChanged,
      required this.onToolChanged,
      required this.position,
      required this.onColorChanged,
      required this.initialColor});

  @override
  State<ToolSelectionPopup> createState() => _ToolSelectionPopupState();
}

class _ToolSelectionPopupState extends State<ToolSelectionPopup> {
  PenType _tool = PenType.pen;
  late double _inkWidth;
  late double _eraserWidth;
  bool get _erasing => _tool == PenType.penEraser;
  double get _width => _erasing ? _eraserWidth : _inkWidth;
  Color _color = Colors.white;

  @override
  void initState() {
    _tool = widget.initialTool;
    _inkWidth = widget.initialWidth;
    _eraserWidth = widget.initialEraserWidth;
    _color = widget.initialColor;
    super.initState();
  }

  @override
  Widget build(BuildContext context) {
    final maxLeft = MediaQuery.sizeOf(context).width - 200;
    return Material(
      type: MaterialType.transparency,
      color: Colors.transparent,
      child: Stack(
        children: [
          const ModalBarrier(),
          Positioned(
            top: widget.position.dy,
            left: maxLeft <= 0 ? 0 : widget.position.dx.clamp(0.0, maxLeft).toDouble(),
            child: Container(
              width: 200,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.5),
                    spreadRadius: 1,
                    blurRadius: 5,
                    offset: const Offset(0, 3), // changes position of shadow
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(
                    height: 16,
                  ),
                  Text(_tool == PenType.strokeEraser ? '획 지우개' : '도구'),
                  const SizedBox(
                    height: 8,
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _PopupButton(
                          selected: _tool == PenType.pen,
                          onPressed: () {
                            setState(() {
                              _tool = PenType.pen;
                              widget.onToolChanged(_tool);
                            });
                          },
                          child: const FaIcon(FontAwesomeIcons.pen, size: 20)),
                      _PopupButton(
                          onPressed: () {
                            setState(() {
                              _tool = PenType.highlighter;
                              widget.onToolChanged(_tool);
                            });
                          },
                          selected: _tool == PenType.highlighter,
                          child: const FaIcon(FontAwesomeIcons.highlighter,
                              size: 20)),
                      _PopupButton(
                          onPressed: () {
                            setState(() {
                              _tool = PenType.strokeEraser;
                              widget.onToolChanged(_tool);
                            });
                          },
                          selected: _tool == PenType.strokeEraser,
                          child: const FaIcon(FontAwesomeIcons.eraser, size: 20)),
                      _PopupButton(
                        onPressed: () {
                          setState(() {
                            _tool = PenType.penEraser;
                            widget.onToolChanged(_tool);
                          });
                        },
                        selected: _tool == PenType.penEraser,
                        child: SvgPicture.asset('assets/eraser.svg',
                            package: 'math_tutor_whiteboard'),
                      )
                    ],
                  ),
                  const Divider(thickness: 1.5, color: Colors.grey),
                  Text(_erasing ? '부분 지우개 크기' : '굵기'),
                  SizedBox(
                    height: 30,
                    child: Center(
                      child: _erasing
                          ? Container(
                              width: _width,
                              height: _width,
                              decoration: const BoxDecoration(
                                shape: BoxShape.circle,
                                color: Color(0xff135dd8),
                              ),
                            )
                          : Container(height: _width, width: 150, color: _color),
                    ),
                  ),
                  Slider(
                    value: _width,
                    min: 1,
                    max: 20,
                    thumbColor: _color,
                    activeColor: const Color(0xff446d8c),
                    onChanged: (value) {
                      setState(() {
                        if (_erasing) {
                          _eraserWidth = value;
                        } else {
                          _inkWidth = value;
                        }
                        widget.onStrokeWidthChanged(value);
                      });
                    },
                  ),
                  if (!_erasing) ...[
                    const SizedBox(height: 16),
                    const Text('색상'),
                    BlockPicker(
                      pickerColor: _color,
                      onColorChanged: (value) {
                        setState(() {
                          _color = value;
                          widget.onColorChanged(value);
                        });
                      },
                      useInShowDialog: false,
                    ),
                  ],
                ],
              ),
            ),
          )
        ],
      ),
    );
  }
}

class _PopupButton extends StatelessWidget {
  final Widget child;
  final VoidCallback onPressed;
  final bool selected;

  const _PopupButton(
      {
      required this.onPressed,
      required this.selected,
      required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: selected ? Colors.grey[300] : Colors.white,
        borderRadius: BorderRadius.circular(10),
      ),
      child: IconButton(
        onPressed: onPressed,
        icon: child,
      ),
    );
  }
}
