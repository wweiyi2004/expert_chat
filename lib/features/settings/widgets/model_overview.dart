import 'package:flutter/material.dart';

import '../../../domain/llm/llm_provider.dart';
import 'chat_skills_editor.dart';

class ModelOverview extends StatelessWidget {
  const ModelOverview({
    super.key,
    required this.config,
    required this.name,
    required this.promptName,
    required this.onConnect,
  });
  final LlmConfig config;
  final String name;
  final String promptName;
  final VoidCallback onConnect;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color.lerp(colors.surface, colors.primary, .12)!,
                Color.lerp(colors.surface, colors.primary, .038)!,
              ],
            ),
            borderRadius: BorderRadius.circular(22),
          ),
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.hub_outlined, color: colors.primary, size: 19),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: colors.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Text(
                    config.isReady ? '已配置' : '待连接',
                    style: TextStyle(
                      fontSize: 12,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                config.model.isEmpty ? '选择对话模型' : config.model,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 8),
              ModelAbilities(model: config.model),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: onConnect,
                  icon: const Icon(Icons.cable_rounded, size: 18),
                  label: Text(config.isReady ? '验证模型连接' : '连接模型，开始使用'),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Card(
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            key: const ValueKey('open-prompt-library'),
            leading: Icon(
              Icons.edit_note_rounded,
              color: colors.primary,
              size: 27,
            ),
            title: const Text('提示词库'),
            subtitle: Text(
              '默认使用「$promptName」',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const PromptLibraryPage()),
            ),
          ),
        ),
      ],
    );
  }
}

class ModelAbilities extends StatelessWidget {
  const ModelAbilities({super.key, required this.model});
  final String model;

  @override
  Widget build(BuildContext context) {
    if (model.trim().isEmpty) return const SizedBox.shrink();
    final c = ModelCapabilities.resolve(model);
    final scheme = Theme.of(context).colorScheme;
    final labels = [
      if (c.isReasoner || c.supportsReasoningEffort || c.sendThinkingField)
        '思考',
      if (c.supportsVision) '视觉',
      if (c.supportsTools) '工具',
      if (c.supportsServerWebSearch) '官方联网',
    ];
    if (labels.isEmpty) return const SizedBox.shrink();
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          '预计支持',
          style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
        ),
        for (final label in labels)
          DecoratedBox(
            decoration: BoxDecoration(
              color: scheme.surface.withValues(alpha: .85),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Text(
                label,
                style: TextStyle(fontSize: 12, color: scheme.primary),
              ),
            ),
          ),
      ],
    );
  }
}
