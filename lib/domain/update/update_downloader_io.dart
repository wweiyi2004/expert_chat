import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Downloads a full-package update asset (APK / zip) with progress callbacks.
class UpdateDownloader {
  UpdateDownloader({Dio? dio}) : _dio = dio ?? Dio();

  final Dio _dio;
  static final _activeTargets = <String>{};

  /// Download [url] into a local file named from the URL (or [fileName]).
  ///
  /// When [expectedSha256] is set (bare hex from GitHub `digest`), the file is
  /// hashed after download and rejected on mismatch. The previous target is
  /// retained until the new package has been downloaded and validated.
  ///
  /// Returns the absolute path. On Android the file lives under the app cache
  /// so FileProvider can serve it for install. On desktop it prefers Downloads.
  Future<String> download({
    required String url,
    String? fileName,
    String? expectedSha256,
    void Function(int received, int total)? onProgress,
    CancelToken? cancelToken,
  }) async {
    if (kIsWeb) {
      throw UnsupportedError('Web cannot download full-package updates in-app');
    }

    final name = (fileName ?? _nameFromUrl(url)).trim();
    final safeName = name.isEmpty
        ? 'expert-chat-update.bin'
        : name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');

    final dir = await _downloadDir();
    final file = File('${dir.path}${Platform.pathSeparator}$safeName');
    final part = File('${file.path}.part');
    final targetKey = file.absolute.path;
    if (!_activeTargets.add(targetKey)) {
      throw StateError('该安装包正在下载');
    }

    try {
      try {
        if (await part.exists()) await part.delete();
        await _dio.download(
          url,
          part.path,
          cancelToken: cancelToken,
          options: Options(
            headers: {
              'Accept': '*/*',
              'User-Agent': 'expert_chat-update-download',
            },
            receiveTimeout: const Duration(minutes: 10),
            followRedirects: true,
            validateStatus: (s) => s != null && s >= 200 && s < 400,
          ),
          onReceiveProgress: (received, total) {
            if (onProgress != null) onProgress(received, total);
          },
        );

        if (!await part.exists() || await part.length() == 0) {
          throw Exception('下载完成但文件无效');
        }

        final expect = expectedSha256?.trim().toLowerCase();
        if (expect != null && expect.isNotEmpty) {
          final digest = await sha256.bind(part.openRead()).first;
          final actual = digest.toString();
          if (actual != expect) {
            throw Exception('安装包校验失败（SHA-256 不匹配）。请从 GitHub 重新下载，或检查网络是否被篡改。');
          }
        }

        // Cheap magic-byte check for our common artifacts.
        final lower = safeName.toLowerCase();
        if (lower.endsWith('.apk') || lower.endsWith('.zip')) {
          final raf = await part.open();
          try {
            final header = await raf.read(4);
            final isZip =
                header.length >= 2 && header[0] == 0x50 && header[1] == 0x4b;
            if (!isZip) {
              throw Exception('下载文件不是有效的 APK/ZIP 包装格式');
            }
          } finally {
            await raf.close();
          }
        }

        // The temporary file is in the target directory, so promotion is a
        // same-filesystem atomic replace where the platform supports it. Never
        // delete the known-good target before this point.
        await part.rename(file.path);
        return file.path;
      } catch (_) {
        try {
          if (await part.exists()) await part.delete();
        } catch (_) {
          // Best-effort cleanup; ignore errors (e.g. locked file).
        }
        rethrow;
      }
    } finally {
      _activeTargets.remove(targetKey);
    }
  }

  Future<Directory> _downloadDir() async {
    if (!kIsWeb && Platform.isAndroid) {
      final cache = await getTemporaryDirectory();
      final sub = Directory('${cache.path}${Platform.pathSeparator}ota');
      if (!await sub.exists()) await sub.create(recursive: true);
      return sub;
    }
    try {
      final downloads = await getDownloadsDirectory();
      if (downloads != null) return downloads;
    } catch (_) {
      // Fall through.
    }
    return getTemporaryDirectory();
  }

  static String _nameFromUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.pathSegments.isEmpty) {
      return 'expert-chat-update.bin';
    }
    return uri.pathSegments.last;
  }
}
