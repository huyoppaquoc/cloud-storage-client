import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_storage_client/services/s3_service.dart';
import 'package:cloud_storage_client/services/secure_config_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('custom endpoint upload encodes and signs the object path', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final requestReceived = Completer<Map<String, String>>();
    final serverSubscription = server.listen((request) async {
      requestReceived.complete({
        'authorization': request.headers.value(
          HttpHeaders.authorizationHeader,
        )!,
        'payloadHash': request.headers.value('x-amz-content-sha256')!,
        'contentLength': request.headers.value(
          HttpHeaders.contentLengthHeader,
        )!,
        'path': request.uri.path,
        'body': utf8.decode(
          await request.fold<List<int>>(
            [],
            (bytes, chunk) => bytes..addAll(chunk),
          ),
        ),
      });
      request.response.statusCode = HttpStatus.ok;
      await request.response.close();
    });
    final directory = await Directory.systemTemp.createTemp();
    final file = File(
      '${directory.path}/Affections Across Time (Inuyasha) piano.mp4',
    );

    try {
      await file.writeAsString('upload content');
      final service = S3Service(
        AppConfig(
          region: 'us-east-1',
          bucket: 'test-bucket',
          accessKey: 'test-access-key',
          secretKey: 'test-secret-key',
          sessionToken: '',
          googleClientId: '',
          endpoint: 'http://127.0.0.1:${server.port}',
        ),
      );

      await service.upload(file, '');

      final request = await requestReceived.future;
      expect(request['payloadHash'], matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(request['authorization'], contains('SignedHeaders='));
      expect(request['contentLength'], '14');
      expect(
        request['path'],
        '/test-bucket/Affections%20Across%20Time%20%28Inuyasha%29%20piano.mp4',
      );
      expect(request['body'], 'upload content');
    } finally {
      await serverSubscription.cancel();
      await server.close(force: true);
      await file.delete();
      await directory.delete();
    }
  });
}
