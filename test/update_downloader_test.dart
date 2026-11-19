import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:expert_chat/domain/update/update_downloader.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');

  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('update_downloader_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, (call) async {
          if (call.method == 'getDownloadsDirectory') return null;
          if (call.method == 'getTemporaryDirectory') {
            return '${root.path}${Platform.pathSeparator}tmp';
          }
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, null);
    try {
      root.deleteSync(recursive: true);
    } catch (_) {}
  });

  File targetFile() => File(
    '${root.path}${Platform.pathSeparator}tmp'
    '${Platform.pathSeparator}expert-chat-v2.1.0.apk',
  );

  File partialFile() => File('${targetFile().path}.part');

  Future<void> seedOldTarget() async {
    await targetFile().create(recursive: true);
    await targetFile().writeAsBytes(const [0x50, 0x4b, 3, 4, 1]);
  }

  test('cancel removes only .part and preserves the old target', () async {
    await seedOldTarget();
    final downloader = UpdateDownloader(
      dio: _FakeDio((savePath) async {
        await File(savePath).writeAsBytes(const [1, 2, 3]);
        throw DioException(
          requestOptions: RequestOptions(path: 'https://example/update.apk'),
          type: DioExceptionType.cancel,
          error: '用户取消',
        );
      }),
    );

    await expectLater(
      downloader.download(
        url: 'https://example/update.apk',
        fileName: 'expert-chat-v2.1.0.apk',
      ),
      throwsA(isA<DioException>()),
    );

    await _expectFileGone(partialFile());
    expect(await targetFile().readAsBytes(), const [0x50, 0x4b, 3, 4, 1]);
  });

  test('failed and invalid downloads never replace the old target', () async {
    for (final invalidPackage in [false, true]) {
      await seedOldTarget();
      final downloader = UpdateDownloader(
        dio: _FakeDio((savePath) async {
          await File(savePath).writeAsBytes(
            invalidPackage ? const [60, 104, 116, 109] : const [1, 2, 3],
          );
          if (!invalidPackage) {
            throw DioException(
              requestOptions: RequestOptions(
                path: 'https://example/update.apk',
              ),
              type: DioExceptionType.connectionTimeout,
            );
          }
        }),
      );

      await expectLater(
        downloader.download(
          url: 'https://example/update.apk',
          fileName: 'expert-chat-v2.1.0.apk',
        ),
        throwsA(anything),
      );

      await _expectFileGone(partialFile());
      expect(await targetFile().readAsBytes(), const [0x50, 0x4b, 3, 4, 1]);
    }
  });

  test('validated .part is promoted over the old target', () async {
    await seedOldTarget();
    final savePaths = <String>[];
    final downloader = UpdateDownloader(
      dio: _FakeDio((savePath) async {
        savePaths.add(savePath);
        await File(savePath).writeAsBytes(const [0x50, 0x4b, 3, 4, 2, 3]);
      }),
    );

    final path = await downloader.download(
      url: 'https://example/update.apk',
      fileName: 'expert-chat-v2.1.0.apk',
    );

    expect(savePaths.single, partialFile().path);
    expect(path, targetFile().path);
    expect(await targetFile().readAsBytes(), const [0x50, 0x4b, 3, 4, 2, 3]);
    expect(await partialFile().exists(), isFalse);
  });

  test('the same target cannot be downloaded concurrently', () async {
    final started = Completer<void>();
    final release = Completer<void>();
    final first =
        UpdateDownloader(
          dio: _FakeDio((savePath) async {
            await File(savePath).writeAsBytes(const [0x50, 0x4b, 3, 4, 9]);
            started.complete();
            await release.future;
          }),
        ).download(
          url: 'https://example/update.apk',
          fileName: 'expert-chat-v2.1.0.apk',
        );
    await started.future;

    await expectLater(
      UpdateDownloader(
        dio: _FakeDio((_) async => fail('concurrent download reached Dio')),
      ).download(
        url: 'https://example/other.apk',
        fileName: 'expert-chat-v2.1.0.apk',
      ),
      throwsA(isA<StateError>()),
    );

    release.complete();
    expect(await first, targetFile().path);
    expect(await targetFile().readAsBytes(), const [0x50, 0x4b, 3, 4, 9]);
  });
}

Future<void> _expectFileGone(File file) async {
  for (var i = 0; i < 100; i++) {
    if (!file.existsSync()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('partial file was not removed: ${file.path}');
}

class _FakeDio with DioMixin implements Dio {
  _FakeDio(this.handler) {
    options = BaseOptions();
    httpClientAdapter = _UnusedAdapter();
  }

  final Future<void> Function(String savePath) handler;

  @override
  Future<Response> download(
    String urlPath,
    dynamic savePath, {
    ProgressCallback? onReceiveProgress,
    Map<String, dynamic>? queryParameters,
    CancelToken? cancelToken,
    bool deleteOnError = true,
    FileAccessMode fileAccessMode = FileAccessMode.write,
    String lengthHeader = Headers.contentLengthHeader,
    Object? data,
    Options? options,
  }) async {
    final file = File(savePath as String);
    await file.create(recursive: true);
    await handler(file.path);
    return Response(requestOptions: RequestOptions(path: urlPath));
  }
}

class _UnusedAdapter implements HttpClientAdapter {
  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    throw UnimplementedError();
  }
}
