import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import '../../data/models.dart';
import '../llm/llm_provider.dart';
import 'error_describe.dart';
import 'generation_execution.dart';

/// Executes a model's tool batch sequentially and returns one protocol reply
/// for every requested call, including calls skipped by cancellation/limits.
class ToolCallRunner {
  const ToolCallRunner(this.execution);

  final GenerationExecution execution;

  Future<List<LlmRequestMessage>> run({
    required List<ToolCall> calls,
    required int maxCalls,
    required CancelToken cancelToken,
    required FutureOr<String> Function(ToolCall call) execute,
    void Function(ToolCall call)? onStart,
    void Function(ToolCall call, String content)? onResult,
  }) => execution.runTools(() async {
    final replies = <LlmRequestMessage>[];
    // A later call may depend on an earlier call's side effects (for example,
    // copy then delete). After an unexpected error, answer every requested
    // call but do not execute the remainder of this batch.
    String? failedTool;
    for (var index = 0; index < calls.length; index++) {
      final call = calls[index];
      onStart?.call(call);
      late final String content;
      if (index >= maxCalls) {
        content = '本轮最多执行 $maxCalls 次工具调用；其余请求已跳过。';
      } else if (failedTool != null) {
        content =
            '未执行：同一批次中前面的 $failedTool 出错，后续调用可能依赖其结果，'
            '已跳过。请核对后重新发起。';
      } else if (execution.isCancelled ||
          cancelToken.isCancelled ||
          !(execution.budget?.takeTool() ?? true)) {
        content = '未执行：${execution.budget?.reason ?? '本地请求已停止'}。请基于已有资料回答。';
      } else {
        try {
          content = await execute(call);
        } catch (error) {
          if (isCancelError(error) ||
              execution.isCancelled ||
              cancelToken.isCancelled) {
            rethrow;
          }
          final name = call.name ?? '工具';
          failedTool = name;
          content = jsonEncode({
            'ok': false,
            'execution_outcome': 'unknown',
            'error':
                '$name 执行出错：${describeError(error)}。副作用可能已发生，'
                '请先核对目标状态再决定是否重试。',
          });
        }
      }
      onResult?.call(call, content);
      replies.add(
        LlmRequestMessage(
          role: MessageRole.tool,
          content: content,
          toolCallId: call.id ?? '',
        ),
      );
    }
    return replies;
  });
}
