import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers.dart';
import '../../../data/chat_skill.dart';
import '../../../data/prompt_notebook.dart';
import '../../../state/settings_controller.dart';
import '../prompt_editor_page.dart';

class PromptLibraryPage extends StatelessWidget {
  const PromptLibraryPage({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('提示词库')),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 30),
            children: const [ChatSkillsEditor(showDrafts: true)],
          ),
        ),
      ),
    ),
  );
}

enum _Filter {
  all('全部'),
  custom('自定义'),
  builtin('内置'),
  disabled('已停用');

  const _Filter(this.label);
  final String label;
}

class ChatSkillsEditor extends ConsumerStatefulWidget {
  const ChatSkillsEditor({super.key, this.showDrafts = false});
  final bool showDrafts;
  @override
  ConsumerState<ChatSkillsEditor> createState() => _EditorState();
}

class _EditorState extends ConsumerState<ChatSkillsEditor> {
  _Filter _filter = _Filter.all;
  String _query = '';
  bool _search = false;
  bool _busy = false;
  ChatSkillCatalog get _catalog {
    final s = ref.read(settingsControllerProvider).requireValue;
    return s.chatSkills.sanitize(legacySystemPrompt: s.systemPrompt);
  }

  PromptNotebook get _book => PromptNotebook(ref.read(sharedPrefsProvider));

  Future<void> _edit([ChatSkill? skill]) async {
    // A floating confirmation from the previous save would otherwise cover
    // history and undo in the next editor.
    ScaffoldMessenger.of(context).removeCurrentSnackBar();
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => PromptEditorPage(
          skill: skill,
          catalog: _catalog,
          notebook: _book,
          onSave: (value) async {
            final current = _catalog;
            final next = current.skillById(value.id) == null
                ? ChatSkillCatalog([...current.skills, value])
                : current.update((s) => s.id == value.id ? value : s);
            await ref
                .read(settingsControllerProvider.notifier)
                .setChatSkills(next);
          },
        ),
      ),
    );
    if (!mounted) return;
    if (saved != true) {
      if (widget.showDrafts) setState(() {});
      return;
    }
    setState(() {
      _filter = _Filter.all;
      _search = false;
      _query = '';
    });
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('提示词已保存')));
  }

  Future<void> _action(ChatSkill skill, String action) async {
    if (_busy) return;
    if (action == 'delete') {
      final yes = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text('删除「${skill.name}」？'),
          content: const Text('草稿和历史版本也会一起删除。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(d),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(d, true),
              child: const Text('删除'),
            ),
          ],
        ),
      );
      if (yes != true || !mounted) return;
    }
    setState(() => _busy = true);
    try {
      final next = switch (action) {
        'delete' => ChatSkillCatalog(
          _catalog.skills.where((s) => s.id != skill.id).toList(),
        ),
        'default' => _catalog.update(
          (s) => s.copyWith(
            fallback: s.id == skill.id,
            enabled: s.id == skill.id ? true : s.enabled,
          ),
        ),
        _ => _catalog.update(
          (s) => s.id == skill.id ? s.copyWith(enabled: !s.enabled) : s,
        ),
      };
      await ref.read(settingsControllerProvider.notifier).setChatSkills(next);
      if (action == 'delete' && mounted) await _book.clear(skill.id);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('修改未完成，请重试。')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final settings = ref.watch(settingsControllerProvider).value;
    if (settings == null) return const SizedBox.shrink();
    final book = widget.showDrafts ? _book : null;
    final resume = book?.hasDraft(null) ?? false;
    final catalog = settings.chatSkills.sanitize(
      legacySystemPrompt: settings.systemPrompt,
    );
    final list = catalog.skills.where((s) {
      if (_query.isNotEmpty &&
          ![
            s.name,
            s.when,
            s.prefix,
            s.prompt,
          ].any((v) => v.toLowerCase().contains(_query))) {
        return false;
      }
      return switch (_filter) {
        _Filter.all => true,
        _Filter.custom => !s.builtIn,
        _Filter.builtin => s.builtIn,
        _Filter.disabled => !s.enabled,
      };
    }).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '默认使用「${catalog.fallback.name}」',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            IconButton(
              tooltip: _search ? '结束搜索' : '搜索提示词',
              onPressed: () => setState(() {
                _search = !_search;
                _query = '';
              }),
              icon: Icon(_search ? Icons.close : Icons.search_rounded),
            ),
          ],
        ),
        AnimatedSize(
          alignment: Alignment.topCenter,
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          child: _search
              ? TextField(
                  autofocus: true,
                  decoration: const InputDecoration(hintText: '搜索名称、前缀或正文'),
                  onChanged: (v) =>
                      setState(() => _query = v.trim().toLowerCase()),
                )
              : const SizedBox.shrink(),
        ),
        Wrap(
          spacing: 5,
          children: [
            for (final f in _Filter.values)
              ChoiceChip(
                showCheckmark: false,
                label: Text(f.label),
                selected: f == _filter,
                onSelected: (_) => setState(() => _filter = f),
              ),
          ],
        ),
        const SizedBox(height: 10),
        FilledButton.tonalIcon(
          onPressed: _busy ? null : () => _edit(),
          icon: Icon(resume ? Icons.edit_note_rounded : Icons.add_rounded),
          label: Text(resume ? '继续撰写新提示词' : '添加任务类型'),
        ),
        const SizedBox(height: 12),
        if (list.isEmpty)
          const Padding(
            padding: EdgeInsets.all(20),
            child: Center(child: Text('没有符合条件的提示词')),
          ),
        for (final s in list)
          Padding(
            padding: const EdgeInsets.only(bottom: 9),
            child: Card(
              key: ValueKey('skill-${s.id}'),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: _busy ? null : () => _edit(s),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 14, 4, 14),
                  child: Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: Color.lerp(
                            scheme.surface,
                            scheme.primary,
                            .10,
                          ),
                          borderRadius: BorderRadius.circular(13),
                        ),
                        child: Icon(
                          switch (s.id) {
                            'writing' => Icons.draw_outlined,
                            'code' => Icons.code_rounded,
                            'translate' => Icons.translate_rounded,
                            'summarize' => Icons.notes_rounded,
                            'image-prompt' => Icons.image_outlined,
                            'general' => Icons.chat_bubble_outline_rounded,
                            _ => Icons.description_outlined,
                          },
                          size: 21,
                          color: s.enabled
                              ? scheme.primary
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    s.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                if (book?.hasDraft(s.id) ?? false)
                                  Text(
                                    '  草稿',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: scheme.secondary,
                                    ),
                                  ),
                                if (!s.enabled || s.fallback)
                                  Text(
                                    s.fallback ? '  默认' : '  已停用',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: s.fallback
                                          ? scheme.primary
                                          : scheme.onSurfaceVariant,
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              s.when,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (s.fallback)
                        const Padding(
                          padding: EdgeInsets.all(13),
                          child: Icon(Icons.chevron_right_rounded, size: 18),
                        )
                      else
                        PopupMenuButton<String>(
                          enabled: !_busy,
                          tooltip: '管理${s.name}',
                          onSelected: (v) => _action(s, v),
                          itemBuilder: (_) => [
                            const PopupMenuItem(
                              value: 'default',
                              child: Text('设为默认'),
                            ),
                            PopupMenuItem(
                              value: 'toggle',
                              child: Text(s.enabled ? '停用' : '启用'),
                            ),
                            if (!s.builtIn)
                              PopupMenuItem(
                                value: 'delete',
                                child: Text(
                                  '删除',
                                  style: TextStyle(color: scheme.error),
                                ),
                              ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        Text(
          '输入前缀可以直接选用。其他消息会按使用场景匹配，无法匹配时使用默认提示词。',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}
