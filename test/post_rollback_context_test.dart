import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:expert_chat/domain/llm/llm_provider.dart';
import 'package:expert_chat/domain/llm/openai_compatible_files_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Files cache is scoped to endpoint, credential, and content', () async {
    final adapter = _FilesAdapter();
    final client = OpenAiCompatibleFilesClient(
      dio: Dio()..httpClientAdapter = adapter,
    );
    const original = LlmConfig(
      baseUrl: 'https://api.deepseek.com',
      apiKey: 'account-a-secret',
      model: 'vision',
    );
    final bytes = Uint8List.fromList([1, 2, 3]);

    Future<String> upload(LlmConfig config, [Uint8List? content]) =>
        client.uploadBytes(
          config: config,
          bytes: content ?? bytes,
          filename: 'image.png',
          mimeType: 'image/png',
        );

    expect(await upload(original), 'file-api-1');
    expect(await upload(original), 'file-api-1');
    expect(
      await upload(original.copyWith(apiKey: 'account-b-secret')),
      'file-api-2',
    );
    expect(
      await upload(original.copyWith(baseUrl: 'https://other.example/v1')),
      'file-api-3',
    );
    expect(
      await upload(original.copyWith(baseUrl: 'https://api.deepseek.com/')),
      'file-api-1',
    );
    expect(await upload(original, Uint8List.fromList([3, 2, 1])), 'file-api-4');
    expect(adapter.uploadCount, 4);
    expect(adapter.authorizationHeaders, [
      'Bearer account-a-secret',
      'Bearer account-b-secret',
      'Bearer account-a-secret',
      'Bearer account-a-secret',
    ]);
  });
}

class _FilesAdapter implements HttpClientAdapter {
  var uploadCount = 0;
  final authorizationHeaders = <String>[];

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    uploadCount += 1;
    authorizationHeaders.add(options.headers['Authorization'] as String);
    return ResponseBody.fromString(
      jsonEncode({
        'id': 'file-api-$uploadCount',
        'object': 'file',
        'filename': 'image.png',
        'purpose': 'user_data',
      }),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }
}
