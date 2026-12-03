import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart';
import 'package:image_picker/image_picker.dart' show ImagePicker, ImageSource;

enum AttachmentSource { photos, files }

typedef PickChatAttachments = Future<List<XFile>> Function(
  AttachmentSource source,
  int limit,
);

const maxChatAttachments = 4;
const maxAttachmentBytes = 20 * 1024 * 1024;
const attachmentLifetime = Duration(days: 30);
const _imageExtensions = {'jpg', 'jpeg', 'png', 'gif', 'webp'};
const _documentExtensions = {'pdf', 'doc', 'docx', 'ppt', 'pptx'};
const _otherExtensions = {'txt', 'md', 'csv', 'json', 'xls', 'xlsx'};

Future<List<XFile>> pickChatAttachments(
  AttachmentSource source,
  int limit,
) async {
  if (source == AttachmentSource.photos) {
    final picker = ImagePicker();
    if (limit == 1) {
      final photo = await picker.pickImage(
        source: ImageSource.gallery,
        requestFullMetadata: false,
      );
      return [?photo];
    }
    return picker.pickMultiImage(limit: limit, requestFullMetadata: false);
  }
  return openFiles(
    acceptedTypeGroups: const [
      XTypeGroup(
        label: '文档',
        extensions: [..._documentExtensions, ..._otherExtensions],
        mimeTypes: [
          'text/plain',
          'text/markdown',
          'text/csv',
          'application/json',
        ],
        uniformTypeIdentifiers: [
          'com.adobe.pdf',
          'com.microsoft.word.doc',
          'org.openxmlformats.wordprocessingml.document',
          'com.microsoft.powerpoint.ppt',
          'org.openxmlformats.presentationml.presentation',
          'com.microsoft.excel.xls',
          'org.openxmlformats.spreadsheetml.sheet',
          'public.plain-text',
          'net.daringfireball.markdown',
          'public.comma-separated-values-text',
          'public.json',
        ],
      ),
    ],
  );
}

Future<List<XFile>> recoverChatPhotos() async {
  if (!Platform.isAndroid) return [];
  final lost = await ImagePicker().retrieveLostData();
  if (lost.exception != null) {
    throw const AttachmentFailure('无法恢复相册选择，请重新选图。');
  }
  return lost.files ?? [];
}

Future<List<XFile>> pickWorksheetAttachments(
  AttachmentSource source,
  int limit,
) async {
  if (source == AttachmentSource.files) {
    return pickChatAttachments(source, limit);
  }
  final image = await openFile(
    acceptedTypeGroups: const [
      XTypeGroup(
        label: '题图',
        mimeTypes: ['image/*'],
        uniformTypeIdentifiers: ['public.image'],
      ),
    ],
  );
  return [?image];
}

class AttachmentFailure implements Exception {
  const AttachmentFailure(this.message);

  final String message;
}

class DraftAttachment {
  DraftAttachment._(this.file, this.length, this.isImage, this.purpose);

  final XFile file;
  final int length;
  final bool isImage;
  final String purpose;
  ChatAttachment? uploaded;
  Future<Uint8List?>? _thumbnail;

  String get name => file.name;

  Stream<List<int>> openRead() async* {
    var count = 0;
    await for (final chunk in file.openRead()) {
      count += chunk.length;
      if (count > length) break;
      yield chunk;
    }
    if (count != length) {
      throw AttachmentFailure('「$name」已发生变化，请重新选择。');
    }
  }

  Future<String> fingerprint() async =>
      (await sha256.bind(openRead()).single).toString();

  Future<Uint8List?>? get thumbnail => _thumbnail;

  Future<void> prepareThumbnail(Future<void> previous) {
    if (!isImage) return previous;
    // Decode one original at a time so a multi-image draft does not hold
    // several full-sized input buffers simultaneously.
    _thumbnail ??= previous.then((_) async {
      try {
        return await _scaledPng(file, 128);
      } catch (_) {
        return null;
      }
    });
    return _thumbnail!.then<void>((_) {});
  }

  static Future<DraftAttachment> read(XFile file) async {
    var extension = file.name.split('.').last.toLowerCase();
    int length;
    try {
      length = await file.length();
    } catch (_) {
      throw AttachmentFailure('无法读取「${file.name}」，请重新选择。');
    }
    _checkSize(file.name, length);
    if (extension == 'heic' || extension == 'heif') {
      file = await _convertHeif(file);
      length = await file.length();
      _checkSize(file.name, length);
      extension = 'png';
    }
    final isImage = _imageExtensions.contains(extension);
    final isDocument = _documentExtensions.contains(extension);
    if (!isImage && !isDocument && !_otherExtensions.contains(extension)) {
      throw AttachmentFailure('「${file.name}」的格式暂不支持。');
    }
    return DraftAttachment._(
      file,
      length,
      isImage,
      isDocument ? 'rich_layout_recognition' : 'user_data',
    );
  }

  static void _checkSize(String name, int length) {
    if (length < 1 || length > maxAttachmentBytes) {
      throw AttachmentFailure('「$name」为空或超过 20 MB。');
    }
  }

  static Future<XFile> _convertHeif(XFile file) async {
    try {
      final png = await _scaledPng(file, 2048);
      final name = file.name.substring(0, file.name.lastIndexOf('.'));
      return XFile.fromData(png, path: '$name.png');
    } catch (_) {
      throw const AttachmentFailure('无法转换这张 HEIC 图片，请选择 JPEG 或 PNG。');
    }
  }

  static Future<Uint8List> _scaledPng(XFile file, int maxEdge) async {
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    ui.Image? image;
    try {
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in file.openRead()) {
        if (bytes.length + chunk.length > maxAttachmentBytes) {
          throw const AttachmentFailure('图片超过 20 MB。');
        }
        bytes.add(chunk);
      }
      _checkSize(file.name, bytes.length);
      buffer = await ui.ImmutableBuffer.fromUint8List(bytes.takeBytes());
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final longest = math.max(descriptor.width, descriptor.height);
      final scale = math.min(1.0, maxEdge / longest);
      codec = await descriptor.instantiateCodec(
        targetWidth: math.max(1, (descriptor.width * scale).round()),
        targetHeight: math.max(1, (descriptor.height * scale).round()),
      );
      image = (await codec.getNextFrame()).image;
      final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
    } finally {
      image?.dispose();
      codec?.dispose();
      descriptor?.dispose();
      buffer?.dispose();
    }
  }
}

class ChatAttachment {
  const ChatAttachment({
    required this.name,
    required this.fileId,
    required this.isImage,
    required this.expiresAt,
    this.sha256Digest,
  });

  final String name;
  final String fileId;
  final bool isImage;
  final DateTime expiresAt;
  final String? sha256Digest;

  bool expiredAt(DateTime time) => !expiresAt.isAfter(time);

  Map<String, Object> toJson() => {
    'name': name,
    'fileId': fileId,
    'isImage': isImage,
    'expiresAt': expiresAt.toIso8601String(),
    'sha256': ?sha256Digest,
  };

  static bool validId(String id) => id.startsWith('file-api-') && id.length > 9;

  static ChatAttachment? parse(Object? value) {
    if (value
        case {
          'name': final String name,
          'fileId': final String id,
          'isImage': final bool isImage,
          'expiresAt': final String expiresAt,
        }
        when name.isNotEmpty && validId(id)) {
      final expiry = DateTime.tryParse(expiresAt);
      if (expiry != null) {
        return ChatAttachment(
          name: name,
          fileId: id,
          isImage: isImage,
          expiresAt: expiry,
          sha256Digest: switch (value['sha256']) {
            final String digest
                when RegExp(r'^[0-9a-f]{64}$').hasMatch(digest) =>
              digest,
            _ => null,
          },
        );
      }
    }
    return null;
  }
}
