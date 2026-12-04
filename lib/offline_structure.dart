import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'chat_attachment.dart';

class OfflineStructure {
  const OfflineStructure();

  static const _channel = MethodChannel('hexa/offline_structure');

  Future<bool> available() async {
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS)) {
      return false;
    }
    try {
      return await _channel.invokeMethod<bool>('available') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<String> recognize(String id, Uint8List image) async {
    try {
      final result = await _channel
          .invokeMethod<String>('recognize', {'id': id, 'image': image})
          .timeout(const Duration(seconds: 40));
      if (result == null || result.isEmpty) {
        throw const OfflineFailure('incomplete');
      }
      return result;
    } on TimeoutException {
      await cancel(id);
      throw const OfflineFailure('timeout');
    } on PlatformException catch (error) {
      throw OfflineFailure(error.code);
    } on MissingPluginException {
      throw const OfflineFailure('unavailable');
    }
  }

  Future<void> cancel(String id) async {
    try {
      await _channel.invokeMethod<void>('cancel', {'id': id});
    } on PlatformException {
      // Leaving the page already discards its result.
    } on MissingPluginException {
      // The engine is absent.
    }
  }
}

class OfflineFailure implements Exception {
  const OfflineFailure(this.code);

  final String code;

  String get message => switch (code) {
    'image' => '选区太小、对比度太低或无法读取。请重新框选。',
    'incomplete' => '模型未读出完整结构。请重新框选或手动输入。',
    'unsupported' => '候选含扩展标注或未指定的原子。请重新框选或手动输入。',
    'cancelled' => '识别已取消。可以重新识别。',
    'timeout' => '设备识别超时。请缩小选区后重试。',
    'busy' => '上一轮识别仍在结束。请稍后重试。',
    'unavailable' => '此设备上的离线模型暂不可用。',
    _ => '本机识别失败。请重试或手动输入。',
  };
}

// Use a separate picker so Android's lost-data recovery for cloud attachments
// can never recover this selection into a chat draft.
Future<XFile?> pickOfflineStructurePhoto() async {
  final photo = await openFile(
    acceptedTypeGroups: const [
      XTypeGroup(
        label: '图片',
        mimeTypes: ['image/*'],
        uniformTypeIdentifiers: ['public.image'],
      ),
    ],
  );
  if (photo == null) return null;
  final length = await photo.length();
  if (length <= 0 || length > maxAttachmentBytes) {
    throw const AttachmentFailure('请选择 20 MB 以内且可读取的图片。');
  }
  return photo;
}
