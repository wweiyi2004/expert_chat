import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../../../domain/llm/model_list_client.dart';

Future<String?> pickModel(
  BuildContext context, {
  required String selected,
  required List<String> models,
  String? endpoint,
  String? apiKey,
}) => showModalBottomSheet<String>(
  context: context,
  useSafeArea: true,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => _Picker(
    selected: selected,
    models: models,
    endpoint: endpoint,
    apiKey: apiKey,
  ),
);

class _Picker extends StatefulWidget {
  const _Picker({
    required this.selected,
    required this.models,
    this.endpoint,
    this.apiKey,
  });
  final String selected;
  final List<String> models;
  final String? endpoint;
  final String? apiKey;
  @override
  State<_Picker> createState() => _PickerState();
}

class _PickerState extends State<_Picker> {
  final _client = ModelListClient();
  final _token = CancelToken();
  String _filter = '';
  String? _notice;
  List<String>? _remote;
  bool _loading = false;
  @override
  void dispose() {
    _token.cancel();
    _client.close();
    super.dispose();
  }

  Future<void> _fetch() async {
    setState(() {
      _loading = true;
      _notice = null;
    });
    try {
      final ids = await _client.fetch(
        widget.endpoint!,
        widget.apiKey ?? '',
        _token,
      );
      if (!mounted) return;
      if (ids.isEmpty) {
        _notice = '服务商没有返回可用模型，仍可手动填写。';
      } else {
        _remote = ids;
        _notice = '已读取 ${ids.length} 个模型，请选择对话模型。';
      }
    } catch (e) {
      if (!mounted) return;
      _notice = e is DioException && [401, 403].contains(e.response?.statusCode)
          ? '请检查 API Key 和读取权限。'
          : '无法读取列表，可以返回手动填写模型 ID。';
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final choices = (_remote ?? widget.models)
        .where((s) => s.toLowerCase().contains(_filter))
        .toList();
    final colors = Theme.of(context).colorScheme;
    return AnimatedPadding(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 150),
      curve: Curves.easeOutCubic,
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: FractionallySizedBox(
          heightFactor: .82,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '选择模型',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    if (widget.endpoint != null)
                      TextButton.icon(
                        onPressed: _loading ? null : _fetch,
                        icon: _loading
                            ? const SizedBox.square(
                                dimension: 15,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(
                                Icons.cloud_download_outlined,
                                size: 19,
                              ),
                        label: Text(_loading ? '读取中…' : '从服务商获取'),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search_rounded),
                    hintText: '搜索模型 ID',
                  ),
                  onChanged: (s) =>
                      setState(() => _filter = s.trim().toLowerCase()),
                ),
                if (_notice != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(
                      _notice!,
                      style: TextStyle(
                        fontSize: 13,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                const SizedBox(height: 8),
                Expanded(
                  child: choices.isEmpty
                      ? Center(
                          child: Text(
                            widget.models.isEmpty && _remote == null
                                ? '可从服务商获取，也可以返回手动填写。'
                                : '没有匹配的模型',
                          ),
                        )
                      : ListView.builder(
                          itemCount: choices.length,
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          itemBuilder: (context, i) {
                            final model = choices[i];
                            return ListTile(
                              title: Text(model),
                              selected: model == widget.selected,
                              trailing: model == widget.selected
                                  ? const Icon(Icons.check_rounded)
                                  : null,
                              onTap: () => Navigator.pop(context, model),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
