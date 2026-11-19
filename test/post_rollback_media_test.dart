import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:expert_chat/data/media_api_config.dart';
import 'package:expert_chat/domain/media/openai_compatible_media_provider.dart';
import 'package:expert_chat/domain/tools/search_provider.dart';
import 'package:flutter_test/flutter_test.dart';

class _FetchAdapter implements HttpClientAdapter {
  _FetchAdapter(this.onFetch);

  final Future<ResponseBody> Function(RequestOptions options) onFetch;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => onFetch(options);

  @override
  void close({bool force = false}) {}
}

ResponseBody _textResponse(String text, int status) => ResponseBody.fromString(
  text,
  status,
  headers: {
    Headers.contentTypeHeader: ['text/plain'],
  },
);

ResponseBody _cancellableResponse(
  int status,
  void Function() onCancel, {
  Map<String, List<String>> headers = const {},
}) {
  late final StreamController<Uint8List> controller;
  controller = StreamController<Uint8List>(
    onCancel: () {
      onCancel();
      return controller.close();
    },
  );
  return ResponseBody(controller.stream, status, headers: headers);
}

HttpSearchProvider _searchProvider(Dio pageDio) => HttpSearchProvider(
  backend: SearchBackend.duckduckgo,
  apiKey: '',
  pageDio: pageDio,
  hostResolver: (_) async => ['8.8.8.8'],
);

void main() {
  group('direct page fetch regressions', () {
    test(
      'HTTP failures throw while a 200 Page Not Found tutorial stays readable',
      () async {
        var status = 404;
        final provider = _searchProvider(
          Dio()
            ..httpClientAdapter = _FetchAdapter(
              (options) async => _textResponse('Page Not Found', status),
            ),
        );

        for (final code in [404, 503]) {
          status = code;
          await expectLater(
            provider.fetchPage('https://example.com/missing'),
            throwsA(
              isA<SearchUnavailableException>().having(
                (error) => error.toString(),
                'message',
                contains('HTTP $code'),
              ),
            ),
          );
        }

        status = 200;
        final result = await provider.fetchPage('https://example.com/tutorial');
        expect(result.content, 'Page Not Found');
        expect(result.statusCode, 200);
      },
    );

    test(
      'connection failures throw instead of becoming an empty page',
      () async {
        final provider = _searchProvider(
          Dio()
            ..httpClientAdapter = _FetchAdapter((options) async {
              throw DioException(
                requestOptions: options,
                type: DioExceptionType.connectionError,
              );
            }),
        );

        await expectLater(
          provider.fetchPage('https://example.com/offline'),
          throwsA(
            isA<SearchUnavailableException>().having(
              (error) => error.toString(),
              'message',
              contains('connectionError'),
            ),
          ),
        );
      },
    );

    test('redirect and HTTP error response streams are cancelled', () async {
      var cancellations = 0;
      final provider = _searchProvider(
        Dio()
          ..httpClientAdapter = _FetchAdapter((options) async {
            if (options.uri.path == '/redirect') {
              return _cancellableResponse(
                302,
                () => cancellations++,
                headers: {
                  'location': ['/final'],
                },
              );
            }
            if (options.uri.path == '/missing') {
              return _cancellableResponse(404, () => cancellations++);
            }
            if (options.uri.path == '/unavailable') {
              return _cancellableResponse(503, () => cancellations++);
            }
            return _textResponse('Readable final page', 200);
          }),
      );

      final redirected = await provider.fetchPage(
        'https://example.com/redirect',
      );
      expect(redirected.content, 'Readable final page');
      expect(cancellations, 1);

      for (final path in ['/missing', '/unavailable']) {
        await expectLater(
          provider.fetchPage('https://example.com$path'),
          throwsA(isA<SearchUnavailableException>()),
        );
      }
      expect(cancellations, 3);
    });
  });

  group('generated image URL regressions', () {
    test('data:image output is embedded without a second request', () async {
      var requests = 0;
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              requests++;
              handler.resolve(
                Response<dynamic>(
                  requestOptions: options,
                  statusCode: 200,
                  data: {
                    'data': [
                      {'url': 'data:image/png;base64,AQID'},
                    ],
                  },
                ),
              );
            },
          ),
        );

      final image = await OpenAiCompatibleMediaProvider(dio: dio).generateImage(
        config: const MediaApiConfig(
          baseUrl: 'https://api.example.com/v1',
          model: 'image-1',
        ),
        apiKey: 'fixture-key',
        prompt: 'fixture',
      );

      expect(image.base64, 'AQID');
      expect(image.mimeType, 'image/png');
      expect(image.remoteUrl, isNull);
      expect(requests, 1);
    });

    test(
      'relative image URLs resolve against the configured API base',
      () async {
        for (final fixture in [
          (
            raw: '/images/generated.png',
            resolved: 'https://api.example.com/images/generated.png',
          ),
          (
            raw: 'images/generated.png',
            resolved: 'https://api.example.com/v1/images/generated.png',
          ),
        ]) {
          final dio = Dio()
            ..interceptors.add(
              InterceptorsWrapper(
                onRequest: (options, handler) {
                  if (options.method == 'POST') {
                    handler.resolve(
                      Response<dynamic>(
                        requestOptions: options,
                        statusCode: 200,
                        data: {
                          'data': [
                            {'url': fixture.raw},
                          ],
                        },
                      ),
                    );
                    return;
                  }
                  expect(options.uri.toString(), fixture.resolved);
                  handler.resolve(
                    Response<List<int>>(
                      requestOptions: options,
                      statusCode: 200,
                      data: const [1, 2, 3],
                    ),
                  );
                },
              ),
            );

          final image = await OpenAiCompatibleMediaProvider(dio: dio)
              .generateImage(
                config: const MediaApiConfig(
                  baseUrl: 'https://api.example.com/v1',
                  model: 'image-1',
                ),
                apiKey: 'fixture-key',
                prompt: 'fixture',
              );
          expect(image.base64, base64Encode(const [1, 2, 3]));
          expect(image.remoteUrl, fixture.resolved);
        }
      },
    );
  });

  group('generated image download retry regressions', () {
    final transientCases =
        <({String label, int? status, DioExceptionType type})>[
          (label: 'HTTP 408', status: 408, type: DioExceptionType.badResponse),
          (label: 'HTTP 429', status: 429, type: DioExceptionType.badResponse),
          (label: 'HTTP 500', status: 500, type: DioExceptionType.badResponse),
          (label: 'HTTP 503', status: 503, type: DioExceptionType.badResponse),
          (
            label: 'connection error',
            status: null,
            type: DioExceptionType.connectionError,
          ),
          (
            label: 'connection timeout',
            status: null,
            type: DioExceptionType.connectionTimeout,
          ),
          (
            label: 'receive timeout',
            status: null,
            type: DioExceptionType.receiveTimeout,
          ),
          (
            label: 'send timeout',
            status: null,
            type: DioExceptionType.sendTimeout,
          ),
        ];

    for (final fixture in transientCases) {
      test('${fixture.label} retries only the image GET once', () async {
        var generations = 0;
        var downloads = 0;
        final dio = Dio()
          ..interceptors.add(
            InterceptorsWrapper(
              onRequest: (options, handler) {
                if (options.method == 'POST') {
                  generations++;
                  handler.resolve(
                    Response<dynamic>(
                      requestOptions: options,
                      statusCode: 200,
                      data: {
                        'data': [
                          {'url': 'https://cdn.example.com/generated.png'},
                        ],
                      },
                    ),
                  );
                  return;
                }
                downloads++;
                if (downloads == 2) {
                  handler.resolve(
                    Response<List<int>>(
                      requestOptions: options,
                      statusCode: 200,
                      data: const [1, 2, 3],
                    ),
                  );
                  return;
                }
                handler.reject(
                  DioException(
                    requestOptions: options,
                    type: fixture.type,
                    response: fixture.status == null
                        ? null
                        : Response<dynamic>(
                            requestOptions: options,
                            statusCode: fixture.status,
                          ),
                  ),
                );
              },
            ),
          );

        final image = await OpenAiCompatibleMediaProvider(dio: dio)
            .generateImage(
              config: const MediaApiConfig(
                baseUrl: 'https://api.example.com/v1',
                model: 'image-1',
              ),
              apiKey: 'fixture-key',
              prompt: 'fixture',
            );

        expect(image.base64, base64Encode(const [1, 2, 3]));
        expect(generations, 1);
        expect(downloads, 2);
      });
    }

    test(
      'persistent HTTP 503 stops after one retry with redacted diagnostics',
      () async {
        var generations = 0;
        var downloads = 0;
        final dio = Dio()
          ..interceptors.add(
            InterceptorsWrapper(
              onRequest: (options, handler) {
                if (options.method == 'POST') {
                  generations++;
                  handler.resolve(
                    Response<dynamic>(
                      requestOptions: options,
                      statusCode: 200,
                      data: {
                        'data': [
                          {
                            'url':
                                'https://cdn.example.com/generated.png?sig=private-token',
                          },
                        ],
                      },
                    ),
                  );
                  return;
                }
                downloads++;
                handler.reject(
                  DioException(
                    requestOptions: options,
                    type: DioExceptionType.badResponse,
                    response: Response<dynamic>(
                      requestOptions: options,
                      statusCode: 503,
                    ),
                  ),
                );
              },
            ),
          );

        await expectLater(
          OpenAiCompatibleMediaProvider(dio: dio).generateImage(
            config: const MediaApiConfig(
              baseUrl: 'https://api.example.com/v1',
              model: 'image-1',
            ),
            apiKey: 'fixture-key',
            prompt: 'fixture',
          ),
          throwsA(
            isA<FormatException>().having(
              (error) => error.toString(),
              'message',
              (message) {
                expect(message, contains('cdn.example.com'));
                expect(message, contains('HTTP 503'));
                expect(message, contains('已重试图片下载一次'));
                expect(message, isNot(contains('private-token')));
                expect(message, isNot(contains('sig=')));
                return true;
              },
            ),
          ),
        );
        expect(generations, 1);
        expect(downloads, 2);
      },
    );

    test('HTTP 403 is not retried and never leaks URL credentials', () async {
      var generations = 0;
      var downloads = 0;
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              if (options.method == 'POST') {
                generations++;
                handler.resolve(
                  Response<dynamic>(
                    requestOptions: options,
                    statusCode: 200,
                    data: {
                      'data': [
                        {
                          'url':
                              'https://user:private-user-info@cdn.example.com/generated.png?sig=private-token',
                        },
                      ],
                    },
                  ),
                );
                return;
              }
              downloads++;
              handler.reject(
                DioException(
                  requestOptions: options,
                  type: DioExceptionType.badResponse,
                  response: Response<dynamic>(
                    requestOptions: options,
                    statusCode: 403,
                  ),
                ),
              );
            },
          ),
        );

      await expectLater(
        OpenAiCompatibleMediaProvider(dio: dio).generateImage(
          config: const MediaApiConfig(
            baseUrl: 'https://api.example.com/v1',
            model: 'image-1',
          ),
          apiKey: 'fixture-key',
          prompt: 'fixture',
        ),
        throwsA(
          isA<FormatException>().having(
            (error) => error.toString(),
            'message',
            (message) {
              expect(message, contains('cdn.example.com'));
              expect(message, contains('HTTP 403'));
              expect(message, isNot(contains('private-user-info')));
              expect(message, isNot(contains('private-token')));
              expect(message, isNot(contains('sig=')));
              return true;
            },
          ),
        ),
      );
      expect(generations, 1);
      expect(downloads, 1);
    });
  });
}
