import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hexa/attachment_vision.dart';
import 'package:hexa/chat_attachment.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Supplementary crops require a match with the uploaded bytes', () async {
    final directory = await Directory.systemTemp.createTemp('hexa-crop-test-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}${Platform.pathSeparator}changing.png');
    Future<List<int>> png(ui.Color color) async {
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder).drawColor(color, ui.BlendMode.src);
      final picture = recorder.endRecording();
      final image = await picture.toImage(800, 640);
      final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      image.dispose();
      picture.dispose();
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    }

    await file.writeAsBytes(await png(const ui.Color(0xffff0000)));
    final draft = await DraftAttachment.read(XFile(file.path));
    final uploaded = ChatAttachment(
      name: draft.name,
      fileId: 'file-api-fixture',
      isImage: true,
      expiresAt: DateTime.utc(2099),
      sha256Digest: await draft.fingerprint(),
    );
    expect(
      await prepareAttachmentViews([draft], uploaded: [uploaded]),
      isNotEmpty,
    );
    expect(
      await prepareAttachmentViews(
        [draft],
        uploaded: [uploaded],
        cancelled: () => true,
      ),
      isEmpty,
    );
    await file.writeAsBytes(await png(const ui.Color(0xff0000ff)));
    expect(
      await prepareAttachmentViews([draft], uploaded: [uploaded]),
      isEmpty,
    );
  });

  test(
    'Camera-sized original remains intact and supplementary views stay bounded',
    () async {
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder)
        ..drawColor(const ui.Color(0xffffffff), ui.BlendMode.src);
      canvas.drawLine(
        const ui.Offset(1200, 1300),
        const ui.Offset(2100, 2100),
        ui.Paint()..strokeWidth = 5,
      );
      final picture = recorder.endRecording();
      final image = await picture.toImage(4032, 3024);
      final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      image.dispose();
      picture.dispose();
      final original = png.buffer.asUint8List(
        png.offsetInBytes,
        png.lengthInBytes,
      );
      final draft = await DraftAttachment.read(
        XFile.fromData(original, path: 'camera.png'),
      );
      final views = await prepareAttachmentViews([draft]);
      expect(views, isNotEmpty);
      expect(views, hasLength(5));
      expect(await draft.file.readAsBytes(), orderedEquals(original));
      for (final view in views) {
        final bytes = base64Decode(view.dataUrl.split(',').last);
        expect(bytes.length, lessThanOrEqualTo(512 * 1024));
        final codec = await ui.instantiateImageCodec(bytes);
        final crop = (await codec.getNextFrame()).image;
        expect(crop.width, lessThanOrEqualTo(1100));
        expect(crop.height, lessThanOrEqualTo(1100));
        crop.dispose();
        codec.dispose();
      }
    },
  );

  test('Adds bounded original-detail crops for a worksheet image', () async {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawColor(const ui.Color(0xffffffff), ui.BlendMode.src);
    canvas.drawRect(
      const ui.Rect.fromLTWH(820, 140, 125, 300),
      ui.Paint()..color = const ui.Color(0xff000000),
    );
    final picture = recorder.endRecording();
    final image = await picture.toImage(1000, 600);
    final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    image.dispose();
    picture.dispose();
    final file = await DraftAttachment.read(
      XFile.fromData(
        png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
        path: 'worksheet.png',
      ),
    );
    final views = await prepareAttachmentViews([file]);
    expect(views, hasLength(5));
    expect(views.map((view) => view.label).toSet(), hasLength(5));
    for (final view in views) {
      expect(view.dataUrl, startsWith('data:image/png;base64,'));
      final bytes = base64Decode(view.dataUrl.split(',').last);
      expect(bytes.length, lessThanOrEqualTo(512 * 1024));
      final codec = await ui.instantiateImageCodec(bytes);
      final crop = (await codec.getNextFrame()).image;
      expect(crop.width, lessThanOrEqualTo(1100));
      if (view.label.endsWith('横向局部')) {
        expect(crop.width / crop.height, greaterThan(3));
      } else {
        expect(crop.width / crop.height, greaterThan(1.5));
      }
      crop.dispose();
      codec.dispose();
    }
  });

  test('finds the worksheet between broad dark screenshot bars', () async {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawColor(const ui.Color(0xff000000), ui.BlendMode.src);
    canvas.drawRect(
      const ui.Rect.fromLTWH(0, 710, 864, 505),
      ui.Paint()..color = const ui.Color(0xffffffff),
    );
    final picture = recorder.endRecording();
    final page = await picture.toImage(864, 1920);
    final png = (await page.toByteData(format: ui.ImageByteFormat.png))!;
    page.dispose();
    picture.dispose();
    final file = await DraftAttachment.read(
      XFile.fromData(
        png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
        path: 'screenshot.png',
      ),
    );
    final views = await prepareAttachmentViews([file]);
    expect(views, hasLength(6));
    expect(views.first.label, endsWith('去除黑边的全图'));
    final codec = await ui.instantiateImageCodec(
      base64Decode(views.first.dataUrl.split(',').last),
    );
    final cropped = (await codec.getNextFrame()).image;
    expect(cropped.width / cropped.height, greaterThan(1.45));
    cropped.dispose();
    codec.dispose();
    expect(
      views.map((view) => view.label),
      containsAll([endsWith('右上结构局部'), endsWith('右下结构局部')]),
    );
  });

  test(
    'Extracts separate columns for question bands delimited by rules',
    () async {
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      canvas.drawColor(const ui.Color(0xffffffff), ui.BlendMode.src);
      for (final y in [140.0, 320.0, 500.0]) {
        canvas.drawRect(
          ui.Rect.fromLTWH(45, y, 915, 2),
          ui.Paint()..color = const ui.Color(0xffd7dce3),
        );
        canvas.drawRect(
          ui.Rect.fromLTWH(240, y + 55, 83, 56),
          ui.Paint()..color = const ui.Color(0xff000000),
        );
      }
      final picture = recorder.endRecording();
      final image = await picture.toImage(1000, 700);
      final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      image.dispose();
      picture.dispose();
      final file = await DraftAttachment.read(
        XFile.fromData(
          png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
          path: 'worksheet.png',
        ),
      );
      final views = await prepareAttachmentViews([file]);
      final rows = views.where(isWorksheetDetail).toList();
      expect(rows, hasLength(6));
      expect(rows.first.label, contains('第 1 个横条区域左侧'));
      expect(rows.last.label, contains('第 3 个横条区域右侧'));
    },
  );
}
