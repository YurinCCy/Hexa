import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';

import 'chat_attachment.dart';

typedef AttachmentView = ({String label, String dataUrl});

bool isWorksheetDetail(AttachmentView view) => view.label.endsWith('小题分栏');

/// Images can be downscaled separately by the vision service. Send overlapping
/// details as supplementary views while retaining the original attachment.
Future<List<AttachmentView>> prepareAttachmentViews(
  List<DraftAttachment> files, {
  List<ChatAttachment>? uploaded,
  bool Function()? cancelled,
}) async {
  final views = <AttachmentView>[];
  final details = <AttachmentView>[];
  for (final (index, file) in files.indexed) {
    if (cancelled?.call() == true || views.length >= 15) break;
    if (!file.isImage) continue;
    if (uploaded != null && index >= uploaded.length) continue;
    final digest = uploaded?[index].sha256Digest;
    if (uploaded != null && digest == null) continue;
    await _addImageViews(file, views, details, digest, cancelled);
  }
  return [...views, ...details];
}

Future<void> _addImageViews(
  DraftAttachment file,
  List<AttachmentView> views,
  List<AttachmentView> details,
  String? uploadedDigest,
  bool Function()? cancelled,
) async {
  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? image;
  try {
    final input = BytesBuilder(copy: false);
    await for (final chunk in file.openRead()) {
      if (cancelled?.call() == true) return;
      input.add(chunk);
    }
    final bytes = input.takeBytes();
    if (uploadedDigest != null &&
        sha256.convert(bytes).toString() != uploadedDigest) {
      return;
    }
    buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final sourceLongest = math.max(descriptor.width, descriptor.height);
    if (sourceLongest < 720 ||
        math.min(descriptor.width, descriptor.height) < 240) {
      return;
    }
    final sourceScale = math.min(1.0, 3000 / sourceLongest);
    codec = await descriptor.instantiateCodec(
      targetWidth: math.max(1, (descriptor.width * sourceScale).round()),
      targetHeight: math.max(1, (descriptor.height * sourceScale).round()),
    );
    image = (await codec.getNextFrame()).image;
    final content = await _unletterbox(image);
    for (final (label, region) in _regions(content, image)) {
      if (views.length >= 15 || cancelled?.call() == true) return;
      final dataUrl = await _encodeRegion(image, region);
      if (dataUrl != null) {
        views.add((label: '${file.name}的$label', dataUrl: dataUrl));
      }
    }
    if (cancelled?.call() != true &&
        details.length < 12 &&
        content.width >= content.height * 1.25) {
      final rows = await _worksheetRows(image, content);
      for (final (index, row) in rows.indexed) {
        for (final (side, left, right) in [
          ('左', 0.0, 0.48),
          ('右', 0.46, 1.0),
        ]) {
          if (details.length >= 12 || cancelled?.call() == true) return;
          final dataUrl = await _encodeRegion(
            image,
            ui.Rect.fromLTRB(
              row.left + row.width * left,
              row.top,
              row.left + row.width * right,
              row.bottom,
            ),
          );
          if (dataUrl != null) {
            details.add((
              label: '${file.name}的第 ${index + 1} 个横条区域$side侧小题分栏',
              dataUrl: dataUrl,
            ));
          }
        }
      }
    }
  } catch (_) {
    // The original image remains available when a supplementary view fails.
  } finally {
    image?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer?.dispose();
  }
}

Future<List<ui.Rect>> _worksheetRows(ui.Image image, ui.Rect area) async {
  // Long horizontal rules provide cut positions without trying to infer
  // question numbers from page geometry. Keep the source page for context.
  final width = area.width.round();
  final height = math.min(area.height.round(), 1200);
  final probe = await _rasterize(image, area, width, height);
  final separators = <int>[];
  try {
    final bytes = await probe.toByteData();
    if (bytes == null) return [];
    var lastLine = -2;
    const samples = 176;
    for (var y = (height * 0.06).ceil(); y < height * 0.94; y++) {
      var ink = 0;
      for (var i = 0; i < samples; i++) {
        final x = (width * (0.10 + 0.80 * i / samples)).floor();
        final index = (y * width + x) * 4;
        if (bytes.getUint8(index) +
                bytes.getUint8(index + 1) +
                bytes.getUint8(index + 2) <
            708) {
          ink++;
        }
      }
      if (ink < samples * 0.88) continue;
      if (y > lastLine + 2) separators.add(y);
      lastLine = y;
    }
  } finally {
    probe.dispose();
  }
  if (separators.length < 2 || separators.length > 6) return [];
  final gaps = [
    for (var i = 1; i < separators.length; i++)
      separators[i] - separators[i - 1],
  ]..sort();
  if (gaps.first < height * 0.075 || gaps.last > height * 0.43) return [];
  final typical = gaps[gaps.length ~/ 2];
  final ends = [
    ...separators.skip(1),
    math.min(height, separators.last + (typical * 1.2).round()),
  ];
  return [
    for (final (i, top) in separators.indexed)
      if (ends[i] - top >= height * 0.06)
        ui.Rect.fromLTRB(
          area.left,
          area.top + (top + 2) / height * area.height,
          area.right,
          area.top + (ends[i] - 2) / height * area.height,
        ),
  ];
}

Iterable<(String, ui.Rect)> _regions(ui.Rect area, ui.Image source) sync* {
  if (area.width < source.width || area.height < source.height) {
    yield ('去除黑边的全图', area);
  }
  if (area.width >= area.height * 1.25) {
    // Preserve the connection between question numbers and diagrams on the right.
    for (final (label, fraction) in [('上', 0.0), ('中', 0.24), ('下', 0.48)]) {
      yield (
        '$label部横向局部',
        ui.Rect.fromLTWH(
          area.left,
          area.top + area.height * fraction,
          area.width,
          area.height * 0.52,
        ),
      );
    }
    // Fewer unrelated structures per crop makes attachment points easier to see.
    for (final (label, fraction) in [('上', 0.0), ('下', 0.38)]) {
      yield (
        '右$label结构局部',
        ui.Rect.fromLTWH(
          area.left + area.width * 0.40,
          area.top + area.height * fraction,
          area.width * 0.60,
          area.height * 0.62,
        ),
      );
    }
    return;
  }
  final width = area.width * 0.68;
  final height = area.height * 0.68;
  for (final (horizontal, dx) in [
    ('左', area.left),
    ('右', area.right - width),
  ]) {
    for (final (vertical, dy) in [
      ('上', area.top),
      ('下', area.bottom - height),
    ]) {
      yield ('$horizontal$vertical局部', ui.Rect.fromLTWH(dx, dy, width, height));
    }
  }
}

Future<ui.Rect> _unletterbox(ui.Image source) async {
  final full = ui.Rect.fromLTWH(
    0,
    0,
    source.width.toDouble(),
    source.height.toDouble(),
  );
  final scale = 96 / full.longestSide;
  final width = (full.width * scale).round().clamp(1, 96);
  final height = (full.height * scale).round().clamp(1, 96);
  final probe = await _rasterize(source, full, width, height);
  try {
    final bytes = await probe.toByteData();
    if (bytes == null) return full;
    (int, int) edges(int length, int cross, int Function(int, int) offset) {
      var first = 0;
      var last = length;
      bool isDark(int line) {
        var light = 0;
        for (var i = 0; i < cross; i++) {
          final index = offset(line, i) * 4;
          if (bytes.getUint8(index) > 26 ||
              bytes.getUint8(index + 1) > 26 ||
              bytes.getUint8(index + 2) > 26) {
            if (++light > cross * 0.04) return false;
          }
        }
        return true;
      }

      while (first < length && isDark(first)) {
        first++;
      }
      while (last > first && isDark(last - 1)) {
        last--;
      }
      // Only remove substantial bars on both sides with visible content between.
      if (first < 2 || length - last < 2 || last - first < length * 0.16) {
        return (0, length);
      }
      return (first - 1, last + 1);
    }

    final (top, bottom) = edges(height, width, (y, x) => y * width + x);
    final (left, right) = edges(
      width,
      bottom - top,
      (x, y) => (y + top) * width + x,
    );
    return ui.Rect.fromLTRB(
      left / width * full.width,
      top / height * full.height,
      right / width * full.width,
      bottom / height * full.height,
    );
  } finally {
    probe.dispose();
  }
}

Future<String?> _encodeRegion(ui.Image source, ui.Rect region) async {
  for (final limit in [1100, 760, 525]) {
    final scale = math.min(1.0, limit / region.longestSide);
    final width = math.max(1, (region.width * scale).round());
    final height = math.max(1, (region.height * scale).round());
    final tile = await _rasterize(source, region, width, height);
    try {
      final data = await tile.toByteData(format: ui.ImageByteFormat.png);
      if (data != null && data.lengthInBytes <= 512 * 1024) {
        final bytes = data.buffer.asUint8List(
          data.offsetInBytes,
          data.lengthInBytes,
        );
        return 'data:image/png;base64,${base64Encode(bytes)}';
      }
    } finally {
      tile.dispose();
    }
  }
  return null;
}

Future<ui.Image> _rasterize(
  ui.Image source,
  ui.Rect region,
  int width,
  int height,
) async {
  final target = ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawColor(const ui.Color(0xffffffff), ui.BlendMode.src);
  canvas.drawImageRect(
    source,
    region,
    target,
    ui.Paint()..filterQuality = ui.FilterQuality.medium,
  );
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(width, height);
  } finally {
    picture.dispose();
  }
}
