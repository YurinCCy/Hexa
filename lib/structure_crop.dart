import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart' show XFile;
import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:material_ui/material_ui.dart';

import 'hexa_motion.dart';
import 'motion_zoom.dart';

class StructureCropPage extends StatefulWidget {
  const StructureCropPage({
    super.key,
    required this.file,
    this.reviewLabel,
    this.editAttachment = false,
    this.forOfflineRecognition = false,
    this.confirmOriginal = false,
  });

  final XFile file;
  final String? reviewLabel;
  final bool editAttachment;
  final bool forOfflineRecognition;
  final bool confirmOriginal;

  @override
  State<StructureCropPage> createState() => _StructureCropPageState();
}

class _StructureCropPageState extends State<StructureCropPage> {
  ui.Image? _image;
  final _viewport = TransformationController();
  Offset? _anchor;
  Rect? _selectionAtDragStart;
  Alignment? _grabbedCorner;
  bool _movingSelection = false;
  final _selection = ValueNotifier<Rect?>(null);
  bool _saving = false;
  late bool _zooming = widget.confirmOriginal;
  int _turns = 0;
  String? _error;
  static const _wholeImage = Rect.fromLTWH(0, 0, 1, 1);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    try {
      buffer = await ui.ImmutableBuffer.fromUint8List(
        await widget.file.readAsBytes(),
      );
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final scale = math.min(
        1.0,
        4096 / math.max(descriptor.width, descriptor.height),
      );
      codec = await descriptor.instantiateCodec(
        targetWidth: math.max(1, (descriptor.width * scale).round()),
        targetHeight: math.max(1, (descriptor.height * scale).round()),
      );
      final image = (await codec.getNextFrame()).image;
      if (mounted) {
        setState(() => _image = image);
      } else {
        image.dispose();
      }
    } catch (_) {
      if (mounted) setState(() => _error = '无法打开这张图片，请重新选择。');
    } finally {
      codec?.dispose();
      descriptor?.dispose();
      buffer?.dispose();
    }
  }

  @override
  void dispose() {
    _image?.dispose();
    _viewport.dispose();
    _selection.dispose();
    super.dispose();
  }

  Future<void> _save(Rect selection) async {
    final image = _image;
    if (_saving || image == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final file = await _cropImage(
        image,
        selection,
        widget.file.name,
        _turns,
        forOfflineRecognition: widget.forOfflineRecognition,
      );
      if (mounted) Navigator.pop(context, file);
    } catch (_) {
      if (mounted) setState(() => _error = '无法保存选区，请重试。');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Offset _point(Offset position, Size size) => Offset(
    (position.dx / size.width).clamp(0.0, 1.0),
    (position.dy / size.height).clamp(0.0, 1.0),
  );

  void _beginSelection(Offset local, Size size) {
    final point = _point(local, size);
    final selection = _selection.value;
    _anchor = point;
    _selectionAtDragStart = selection;
    _grabbedCorner = null;
    _movingSelection = false;
    if (selection != null) {
      for (final (alignment, corner) in [
        (Alignment.topLeft, selection.topLeft),
        (Alignment.topRight, selection.topRight),
        (Alignment.bottomLeft, selection.bottomLeft),
        (Alignment.bottomRight, selection.bottomRight),
      ]) {
        if ((Offset(corner.dx * size.width, corner.dy * size.height) - local)
                .distance <=
            18) {
          _grabbedCorner = alignment;
          return;
        }
      }
      if (selection.contains(point)) {
        _movingSelection = true;
        return;
      }
    }
    _selection.value = Rect.fromPoints(point, point);
  }

  void _extendSelection(Offset local, Size size) {
    final anchor = _anchor;
    if (anchor == null) return;
    final point = _point(local, size);
    final initial = _selectionAtDragStart;
    final corner = _grabbedCorner;
    final Rect next;
    if (initial != null && corner != null) {
      next = Rect.fromPoints(
        corner.alongOffset(-initial.size.center(Offset.zero)) + initial.center,
        point,
      );
    } else if (initial != null && _movingSelection) {
      final delta = point - anchor;
      next = initial.shift(
        Offset(
          delta.dx.clamp(-initial.left, 1 - initial.right),
          delta.dy.clamp(-initial.top, 1 - initial.bottom),
        ),
      );
    } else {
      next = Rect.fromPoints(anchor, point);
    }
    _selection.value = next;
  }

  void _endSelection() {
    _anchor = null;
    _selectionAtDragStart = null;
    _grabbedCorner = null;
    _movingSelection = false;
  }

  void _rotate() {
    final selection = _selection.value;
    setState(() {
      _turns = (_turns + 1) % 4;
      _viewport.value = Matrix4.identity();
      if (selection != null) {
        _selection.value = Rect.fromLTRB(
          1 - selection.bottom,
          selection.left,
          1 - selection.top,
          selection.right,
        );
      }
    });
  }

  Widget _preview(ui.Image image) => LayoutBuilder(
    builder: (context, constraints) {
      final size = applyBoxFit(
        BoxFit.contain,
        Size(
          (_turns.isOdd ? image.height : image.width).toDouble(),
          (_turns.isOdd ? image.width : image.height).toDouble(),
        ),
        constraints.biggest,
      ).destination;
      final preview = RepaintBoundary(
        child: RotatedBox(
          quarterTurns: _turns,
          child: RawImage(
            image: image,
            fit: BoxFit.fill,
            filterQuality: FilterQuality.medium,
          ),
        ),
      );
      final accent = Theme.of(context).colorScheme.primary;
      final canvas = Center(
        child: GestureDetector(
          onPanStart: _zooming || _saving
              ? null
              : (details) => _beginSelection(details.localPosition, size),
          dragStartBehavior: DragStartBehavior.down,
          onPanUpdate: _zooming || _saving
              ? null
              : (details) => _extendSelection(details.localPosition, size),
          onPanEnd: _zooming || _saving ? null : (_) => _endSelection(),
          onPanCancel: _zooming || _saving ? null : _endSelection,
          child: SizedBox.fromSize(
            size: size,
            child: ValueListenableBuilder(
              valueListenable: _selection,
              child: preview,
              builder: (context, selection, preview) => Stack(
                fit: StackFit.expand,
                clipBehavior: Clip.none,
                children: [
                  preview!,
                  if (selection != null) ...[
                    Positioned.fromRect(
                      rect: Rect.fromLTRB(
                        selection.left * size.width,
                        selection.top * size.height,
                        selection.right * size.width,
                        selection.bottom * size.height,
                      ),
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            border: Border.all(color: accent, width: 2),
                          ),
                        ),
                      ),
                    ),
                    for (final corner in [
                      selection.topLeft,
                      selection.topRight,
                      selection.bottomLeft,
                      selection.bottomRight,
                    ])
                      Positioned(
                        left: corner.dx * size.width - 5,
                        top: corner.dy * size.height - 5,
                        child: IgnorePointer(
                          child: SizedBox.square(
                            dimension: 10,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: accent,
                                shape: BoxShape.circle,
                                border: Border.all(color: Colors.white),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
      if (_zooming) {
        return MotionZoom(
          transformationController: _viewport,
          maxScale: 5,
          child: canvas,
        );
      }
      return ClipRect(
        child: Transform(transform: _viewport.value, child: canvas),
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final image = _image;
    final reviewLabel = widget.reviewLabel;
    final scopedOffline = widget.forOfflineRecognition && reviewLabel != null;
    final title = widget.confirmOriginal
        ? '核对完整题图'
        : reviewLabel != null && !scopedOffline
        ? '框选补传区域'
        : widget.editAttachment
        ? '预览附件'
        : '框选分子结构';
    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [
          MotionPress(
            builder: (states) => IconButton(
              statesController: states,
              tooltip: '顺时针旋转',
              onPressed: image == null || _saving ? null : _rotate,
              icon: const Icon(Icons.rotate_right),
            ),
          ),
        ],
      ),
      body: SafeArea(
        minimum: const EdgeInsets.all(16),
        child: Column(
          children: [
            Text(
              widget.confirmOriginal
                  ? '请核对「$reviewLabel」及题图范围。可双指缩放查看。'
                  : _zooming
                  ? '双指缩放或拖动图片。切回框选时保留当前视野。'
                  : widget.editAttachment
                  ? '拖动可裁剪，或保留整图。'
                  : reviewLabel == null
                  ? '拖动框住一个完整的结构，保留原子和基团标签。'
                  : '拖动框住「$reviewLabel」中需要核对的结构，保留完整键线和标签。',
            ),
            const SizedBox(height: 12),
            Expanded(
              child: image != null
                  ? _preview(image)
                  : _error == null
                  ? const Center(child: MotionProgress('正在打开图片'))
                  : const SizedBox(),
            ),
            if (_error != null) Text(_error!),
            if (image != null && !widget.confirmOriginal)
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                children: [
                  TextButton.icon(
                    onPressed: _saving
                        ? null
                        : () => setState(() => _zooming = !_zooming),
                    icon: MotionIcon(
                      _zooming ? Icons.crop_free : Icons.zoom_in,
                    ),
                    label: Text(_zooming ? '返回框选' : '放大查看'),
                  ),
                  TextButton.icon(
                    onPressed: _saving
                        ? null
                        : () => setState(() {
                            _viewport.value = Matrix4.identity();
                            _selection.value = null;
                          }),
                    icon: const Icon(Icons.refresh),
                    label: const Text('重置选区'),
                  ),
                ],
              ),
            if (widget.confirmOriginal)
              FilledButton(
                onPressed: image == null
                    ? null
                    : () => Navigator.pop(context, widget.file),
                child: const Text('确认这张题图'),
              )
            else
              Wrap(
                spacing: 12,
                children: [
                  if (!scopedOffline)
                    TextButton(
                      onPressed: image == null || _saving
                          ? null
                          : (_turns == 0 &&
                                (widget.editAttachment || reviewLabel != null))
                          ? () => Navigator.pop(context, widget.file)
                          : () => _save(_wholeImage),
                      child: const Text('使用整图'),
                    ),
                  ValueListenableBuilder(
                    valueListenable: _selection,
                    builder: (context, selection, _) {
                      final canCrop =
                          image != null &&
                          selection != null &&
                          selection.width *
                                  (_turns.isOdd ? image.height : image.width) >=
                              16 &&
                          selection.height *
                                  (_turns.isOdd ? image.width : image.height) >=
                              16;
                      return FilledButton(
                        onPressed: !canCrop || _saving
                            ? null
                            : () => _save(selection),
                        child: Text(_saving ? '正在处理' : '使用选区'),
                      );
                    },
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

Future<XFile> _cropImage(
  ui.Image image,
  Rect selection,
  String name,
  int turns, {
  required bool forOfflineRecognition,
}) async {
  final rotatedWidth = turns.isOdd ? image.height : image.width;
  final rotatedHeight = turns.isOdd ? image.width : image.height;
  final source = Rect.fromLTRB(
    (selection.left * rotatedWidth).floorToDouble(),
    (selection.top * rotatedHeight).floorToDouble(),
    (selection.right * rotatedWidth).ceilToDouble(),
    (selection.bottom * rotatedHeight).ceilToDouble(),
  );
  final padding = forOfflineRecognition ? 0.0 : 20.0;
  final scale = math.min(
    forOfflineRecognition ? 1.0 : 3.0,
    2200 / source.longestSide,
  );
  final width = (source.width * scale + 2 * padding).ceil();
  final height = (source.height * scale + 2 * padding).ceil();
  final recorder = ui.PictureRecorder();
  Canvas(recorder)
    ..drawColor(Colors.white, BlendMode.src)
    ..clipRect(
      Rect.fromLTWH(
        padding,
        padding,
        source.width * scale,
        source.height * scale,
      ),
    )
    ..translate(padding, padding)
    ..scale(scale)
    ..translate(
      -source.left + rotatedWidth / 2,
      -source.top + rotatedHeight / 2,
    )
    ..rotate(turns * math.pi / 2)
    ..drawImage(
      image,
      Offset(-image.width / 2, -image.height / 2),
      Paint()..filterQuality = FilterQuality.medium,
    );
  final picture = recorder.endRecording();
  ui.Image? cropped;
  try {
    cropped = await picture.toImage(width, height);
    final png = (await cropped.toByteData(format: ui.ImageByteFormat.png))!;
    final stem = name.replaceFirst(RegExp(r'\.[^.]+$'), '');
    return XFile.fromData(
      png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
      name: '$stem-选区.png',
      path: '$stem-选区.png',
      mimeType: 'image/png',
    );
  } finally {
    cropped?.dispose();
    picture.dispose();
  }
}
