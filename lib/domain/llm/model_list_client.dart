import 'package:dio/dio.dart';

/// OpenAI-compatible endpoints use the same base path for /models and chat.
class ModelListClient {
  ModelListClient({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 12),
            ),
          );
  final Dio _dio;

  Future<List<String>> fetch(
    String endpoint,
    String key,
    CancelToken token,
  ) async {
    final url = endpoint.trim().replaceFirst(RegExp(r'/+$'), '');
    final uri = Uri.tryParse(url);
    if (uri == null ||
        !['http', 'https'].contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw const FormatException('请检查服务地址');
    }
    final response = await _dio.get<Object?>(
      '$url/models',
      cancelToken: token,
      options: Options(
        followRedirects: false,
        headers: {
          if (key.trim().isNotEmpty) 'Authorization': 'Bearer ${key.trim()}',
        },
      ),
    );
    final data = response.data;
    if (data is! Map || data['data'] is! List) {
      throw const FormatException('未返回模型列表');
    }
    final ids = <String>{};
    for (final item in data['data'] as List) {
      if (item is Map && item['id'] is String) {
        final id = (item['id'] as String).trim();
        if (id.isNotEmpty) ids.add(id);
      }
    }
    return ids.toList()..sort();
  }

  void close() => _dio.close(force: true);
}
