import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hexa/chat_attachment.dart';
import 'package:hexa/deepseek.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final _jpeg = base64Decode(
  '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAFA3PEY8MlBGQUZaVVBfeMiCeG5uePWvuZHI////////'
  '////////////////////////////////////////////wAALCAABAAEBAREA/8QAFAABAAAAAAAA'
  'AAAAAAAAAAAAAP/EABQQAQAAAAAAAAAAAAAAAAAAAAD/2gAIAQEAAD8AP//Z',
);
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aGfcAAAAASUVORK5CYII=',
);

void main() {
  for (final (path, name, mime, bytes) in [
    ('probe/nested/example.jpg', 'example.jpg', 'image/jpeg', _jpeg),
    (r'probe\nested\example.JPEG', 'example.JPEG', 'image/jpeg', _jpeg),
    (
      'probe/nested/example.png',
      'example.png',
      'application/octet-stream',
      _png,
    ),
  ]) {
    test('upload serializes the basename and file part for $name', () async {
      final client = DeepSeekClient(
        createClient: () => MockClient((request) async {
          expect(request.method, 'POST');
          expect(request.url, Uri.https('api.deepseek.com', '/files'));
          expect(request.headers['authorization'], 'Bearer synthetic-only');
          final type = http.MediaType.parse(request.headers['content-type']!);
          expect(type.mimeType, 'multipart/form-data');
          final boundary = type.parameters['boundary'];
          expect(boundary, isNotEmpty);
          final body = latin1.decode(request.bodyBytes);
          expect(
            body,
            contains(
              'name="purpose"\r\n\r\nuser_data\r\n'
              '--$boundary\r\ncontent-disposition: form-data; '
              'name="expires_after[anchor]"\r\n\r\ncreated_at\r\n'
              '--$boundary\r\ncontent-disposition: form-data; '
              'name="expires_after[seconds]"\r\n\r\n2592000\r\n'
              '--$boundary\r\ncontent-type: $mime\r\n'
              'content-disposition: form-data; name="file"; filename="$name"'
              '\r\n\r\n${latin1.decode(bytes)}\r\n--$boundary--\r\n',
            ),
          );
          return http.Response('{"id":"file-api-synthetic-upload"}', 201);
        }),
      );
      final draft = await DraftAttachment.read(
        XFile.fromData(bytes, path: path),
      );
      final result = await client.upload(
        apiKey: 'synthetic-only',
        attachment: draft,
      );
      expect(result.fileId, 'file-api-synthetic-upload');
    });
  }

  test(
    'upload classifies known 400 fields and codes and masks all other details',
    () async {
      const echoed = 'synthetic-private-filename-or-request-data';
      final draft = await DraftAttachment.read(
        XFile.fromData(_jpeg, path: 'example.jpg'),
      );
      for (final (body, category) in [
        (
          '{"error":{"param":"filename","message":"$echoed"}}',
          UploadBadRequestCategory.filename,
        ),
        (
          '{"error":{"code":"unsupported_file_type","message":"$echoed"}}',
          UploadBadRequestCategory.fileType,
        ),
        (
          '{"error":{"param":"purpose","message":"$echoed"}}',
          UploadBadRequestCategory.purpose,
        ),
        (
          '{"error":{"param":"expires_after[seconds]","message":"$echoed"}}',
          UploadBadRequestCategory.expiration,
        ),
        (
          '{"error":{"code":"invalid_multipart","message":"$echoed"}}',
          UploadBadRequestCategory.multipart,
        ),
        (
          '{"error":{"code":"$echoed","message":"filename"}}',
          UploadBadRequestCategory.unknown,
        ),
        ('<html>$echoed</html>', UploadBadRequestCategory.unknown),
      ]) {
        final client = DeepSeekClient(
          createClient: () => MockClient((_) async => http.Response(body, 400)),
        );
        await expectLater(
          client.upload(apiKey: 'synthetic-only', attachment: draft),
          throwsA(
            isA<ChatFailure>()
                .having(
                  (error) => error.uploadBadRequestCategory,
                  'category',
                  category,
                )
                .having(
                  (error) => error.message,
                  'message',
                  isNot(contains(echoed)),
                ),
          ),
        );
      }
    },
  );
}
