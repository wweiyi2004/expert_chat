import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:expert_chat/data/media_api_config.dart';
import 'package:expert_chat/domain/media/openai_compatible_media_provider.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('pcm16leToWav writes a 24 kHz mono header around the samples', () {
    final pcm = Uint8List.fromList([1, 2, 3, 4]);
    final wav = pcm16leToWav(pcm, sampleRate: 24000);
    expect(ascii.decode(wav.sublist(0, 4)), 'RIFF');
    expect(ascii.decode(wav.sublist(8, 12)), 'WAVE');
    expect(wav.length, 48);
    expect(ByteData.sublistView(wav).getUint32(24, Endian.little), 24000);
    expect(wav.sublist(44), pcm);
  });

  test('official tools ASR and TTS use /v1/tools with the chat key', () async {
    final adapter = _SpeechAdapter();
    final dio = Dio()..httpClientAdapter = adapter;
    final provider = OpenAiCompatibleMediaProvider(dio: dio);
    const config = MediaApiConfig(
      baseUrl: 'https://api.deepseek.com',
      model: 'deepseek-tools',
      voice: 'tide',
      speechProtocol: SpeechApiProtocol.deepseekTools,
    );

    final text = await provider.transcribeDeepSeekSpeech(
      config: config,
      apiKey: 'sk-test',
      audioBytes: Uint8List.fromList([1, 2, 3, 4]),
    );
    final speech = await provider.synthesizeSpeech(
      config: config,
      apiKey: 'sk-test',
      text: '你好',
    );

    expect(text, '武汉大学');
    expect(adapter.paths, ['/v1/tools/asr', '/v1/tools/tts']);
    expect(adapter.authorization, 'Bearer sk-test');
    expect(speech.mimeType, 'audio/wav');
    expect(speech.bytes.length, greaterThan(44));
  });
}

class _SpeechAdapter implements HttpClientAdapter {
  final paths = <String>[];
  String authorization = '';

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    paths.add(options.uri.path);
    authorization = options.headers['Authorization']?.toString() ?? '';
    if (options.uri.path.endsWith('/asr')) {
      return ResponseBody.fromString(
        jsonEncode({'text': '武汉大学'}),
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      );
    }
    return ResponseBody.fromBytes(
      Uint8List.fromList([9, 8, 7, 6]),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/octet-stream'],
      },
    );
  }
}
