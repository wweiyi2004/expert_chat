import 'dart:async';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../../data/chat_skill.dart';
import '../../data/prompt_notebook.dart';

class PromptEditorPage extends StatefulWidget {
  const PromptEditorPage({
    super.key,
    required this.skill,
    required this.notebook,
    required this.catalog,
    required this.onSave,
  });
  final ChatSkill? skill;
  final ChatSkillCatalog catalog;
  final PromptNotebook notebook;
  final Future<void> Function(ChatSkill) onSave;

  @override
  State<PromptEditorPage> createState() => _PromptEditorPageState();
}

class _PromptEditorPageState extends State<PromptEditorPage>
    with WidgetsBindingObserver {
  final _name = TextEditingController();
  final _when = TextEditingController();
  final _prefix = TextEditingController();
  final _body = TextEditingController();
  final _undo = UndoHistoryController();
  late final ChatSkill _base;
  Timer? _timer;
  Future<void> _pending = Future.value();
  int _revision = 0;
  bool _saving = false;
  bool _dirty = false;
  bool _leaving = false;
  String _status = '已保存';
  String? get _id => widget.skill?.id;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _base =
        widget.skill ??
        ChatSkill(
          id: 'custom_${const Uuid().v4()}',
          name: '',
          when: '',
          prompt: '',
        );
    final draft = widget.notebook.draft(_id);
    _load(draft ?? _base);
    if (draft != null) {
      _dirty = true;
      _status = '已恢复草稿';
    } else if (_id == null) {
      _status = '新提示词';
    }
  }

  void _load(ChatSkill skill) {
    _name.text = skill.name;
    _when.text = skill.when;
    _prefix.text = skill.prefix;
    _body.text = skill.prompt;
  }

  ChatSkill get _value => _base.copyWith(
    name: _name.text.trim(),
    when: _when.text.trim(),
    prefix: _prefix.text.trim(),
    prompt: _body.text,
  );

  void _changed([String? _]) {
    _revision++;
    _timer?.cancel();
    if (!_dirty || _status != '编辑中') {
      setState(() {
        _dirty = true;
        _status = '编辑中';
      });
    }
    _timer = Timer(const Duration(milliseconds: 550), _flush);
  }

  Future<void> _flush() async {
    _timer?.cancel();
    if (!_dirty || _saving) return;
    final revision = _revision;
    final value = _value;
    final book = widget.notebook;
    final id = _id;
    final next = _pending
        .catchError((Object _) {})
        .then((_) => book.write(id, value));
    _pending = next;
    try {
      await next;
      if (mounted && revision == _revision) setState(() => _status = '草稿已保存');
    } catch (_) {
      if (mounted) setState(() => _status = '草稿保存失败');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      unawaited(_flush());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    for (final c in [_name, _when, _prefix, _body]) {
      c.dispose();
    }
    _undo.dispose();
    super.dispose();
  }

  void _notice(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _exit({bool discard = false}) async {
    if (_leaving || _saving) return;
    _leaving = true;
    try {
      if (discard) {
        _timer?.cancel();
        await _pending.catchError((Object _) {});
        await widget.notebook.write(_id, null);
      } else if (_dirty) {
        await _flush();
        if (!mounted || _status != '草稿已保存') return;
      }
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) _notice('草稿处理失败，内容仍保留在编辑器里。');
    } finally {
      _leaving = false;
    }
  }

  Future<void> _details() async {
    final result = await showModalBottomSheet<ChatSkill>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _PromptDetails(skill: _value, catalog: widget.catalog),
    );
    if (result == null || !mounted) return;
    setState(() {
      _name.text = result.name;
      _when.text = result.when;
      _prefix.text = result.prefix;
    });
    _changed();
  }

  Future<void> _save() async {
    if (_saving || _leaving) return;
    if (_name.text.trim().isEmpty || _when.text.trim().isEmpty) {
      await _details();
      if (!mounted || _name.text.trim().isEmpty || _when.text.trim().isEmpty) {
        return;
      }
    }
    final value = _value;
    if (value.prefix.isNotEmpty &&
        widget.catalog.skills.any(
          (s) => s.id != value.id && s.prefix.trim() == value.prefix,
        )) {
      _notice('这个前缀已被使用，请换一个。');
      return;
    }
    _timer?.cancel();
    setState(() => _saving = true);
    try {
      await _pending.catchError((Object _) {});
      if (widget.skill != null && _dirty) await widget.notebook.archive(_base);
      await widget.onSave(value);
      await widget.notebook.write(_id, null);
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(() => _saving = false);
        _changed();
        _notice('保存未完成，编辑内容已保留，请重试。');
      }
    }
  }

  Future<void> _history() async {
    final entries = widget.notebook.versions(_base.id);
    final factory = ChatSkillCatalog.factory().skillById(_base.id);
    final selected = await showModalBottomSheet<ChatSkill>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (sheet) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          children: [
            Text('历史版本', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 6),
            const Text('保留最近 10 个旧版本。选中后会放回编辑器，保存后才会生效。'),
            const SizedBox(height: 12),
            for (final item in [
              if (widget.skill != null) (title: '当前生效版本', skill: _base),
              for (final e in entries)
                (
                  title: e.date.toLocal().toString().substring(0, 16),
                  skill: e.skill,
                ),
              if (factory != null) (title: '出厂预设', skill: factory),
            ])
              ListTile(
                title: Text(item.title),
                subtitle: Text(
                  item.skill.prompt,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: const Icon(Icons.restore_rounded),
                onTap: () => Navigator.pop(sheet, item.skill),
              ),
          ],
        ),
      ),
    );
    if (selected != null && mounted) {
      setState(() => _load(selected));
      _changed();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    return PopScope<bool>(
      canPop: !_dirty && !_saving,
      onPopInvokedWithResult: (popped, result) {
        if (!popped) unawaited(_exit());
      },
      child: Scaffold(
        appBar: AppBar(
          leading: BackButton(onPressed: () => _exit()),
          title: Text(_id == null ? '新建提示词' : '编辑提示词'),
          actions: [
            TextButton(
              onPressed: _saving ? null : _save,
              child: Text(_saving ? '保存中…' : '保存'),
            ),
            const SizedBox(width: 6),
          ],
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                    child: Material(
                      color: Color.lerp(colors.surface, colors.primary, .065),
                      borderRadius: BorderRadius.circular(18),
                      child: InkWell(
                        key: const ValueKey('prompt-details'),
                        borderRadius: BorderRadius.circular(18),
                        onTap: _saving ? null : _details,
                        child: Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: 15,
                            vertical: keyboard ? 9 : 14,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.tune_rounded,
                                color: colors.primary,
                                size: 21,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _name.text.isEmpty
                                          ? '名称与使用场景'
                                          : _name.text,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    if (!keyboard)
                                      Text(
                                        _when.text.isEmpty
                                            ? '设置何时选用和快捷前缀'
                                            : _when.text,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 13,
                                          color: colors.onSurfaceVariant,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              if (_prefix.text.isNotEmpty)
                                ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 82,
                                  ),
                                  child: Text(
                                    _prefix.text,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(color: colors.primary),
                                  ),
                                ),
                              const Icon(Icons.chevron_right_rounded, size: 18),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: TextField(
                        key: const ValueKey('prompt-body'),
                        controller: _body,
                        undoController: _undo,
                        readOnly: _saving,
                        expands: true,
                        maxLines: null,
                        minLines: null,
                        keyboardType: TextInputType.multiline,
                        textAlignVertical: TextAlignVertical.top,
                        style: TextStyle(
                          fontSize: 16,
                          height: 1.86,
                          color: colors.onSurface,
                        ),
                        decoration: const InputDecoration(
                          hintText:
                              '希望模型怎样回答？\n\n可以写下它的角色、需要遵守的规则，再给一个你喜欢的回答示例。',
                          hintMaxLines: 6,
                          filled: false,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          contentPadding: EdgeInsets.symmetric(vertical: 14),
                        ),
                        onChanged: _changed,
                      ),
                    ),
                  ),
                  const Divider(),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(left: 6),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                ValueListenableBuilder(
                                  valueListenable: _body,
                                  builder: (context, v, _) => Text(
                                    '${v.text.characters.length} 字',
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: colors.onSurface,
                                    ),
                                  ),
                                ),
                                Text(
                                  _status,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: colors.onSurfaceVariant,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                        ),
                        ValueListenableBuilder(
                          valueListenable: _undo,
                          builder: (context, v, _) => Row(
                            children: [
                              IconButton(
                                tooltip: '撤销',
                                onPressed: v.canUndo && !_saving
                                    ? _undo.undo
                                    : null,
                                icon: const Icon(Icons.undo_rounded),
                              ),
                              IconButton(
                                tooltip: '重做',
                                onPressed: v.canRedo && !_saving
                                    ? _undo.redo
                                    : null,
                                icon: const Icon(Icons.redo_rounded),
                              ),
                            ],
                          ),
                        ),
                        if (_id != null)
                          IconButton(
                            tooltip: '历史版本',
                            onPressed: _saving ? null : _history,
                            icon: const Icon(Icons.history_rounded),
                          ),
                        if (keyboard)
                          IconButton(
                            tooltip: '收起键盘',
                            onPressed: () => FocusScope.of(context).unfocus(),
                            icon: const Icon(Icons.keyboard_hide_outlined),
                          )
                        else if (_dirty)
                          IconButton(
                            tooltip: '丢弃草稿',
                            icon: const Icon(Icons.delete_outline_rounded),
                            onPressed: _saving
                                ? null
                                : () async {
                                    final yes = await showDialog<bool>(
                                      context: context,
                                      builder: (d) => AlertDialog(
                                        title: const Text('丢弃未保存的修改？'),
                                        actions: [
                                          TextButton(
                                            onPressed: () => Navigator.pop(d),
                                            child: const Text('继续编辑'),
                                          ),
                                          TextButton(
                                            onPressed: () =>
                                                Navigator.pop(d, true),
                                            child: const Text('丢弃草稿'),
                                          ),
                                        ],
                                      ),
                                    );
                                    if (yes == true && mounted) {
                                      await _exit(discard: true);
                                    }
                                  },
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PromptDetails extends StatefulWidget {
  const _PromptDetails({required this.skill, required this.catalog});
  final ChatSkill skill;
  final ChatSkillCatalog catalog;
  @override
  State<_PromptDetails> createState() => _PromptDetailsState();
}

class _PromptDetailsState extends State<_PromptDetails> {
  final _form = GlobalKey<FormState>();
  late String name = widget.skill.name,
      when = widget.skill.when,
      prefix = widget.skill.prefix;
  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: EdgeInsets.fromLTRB(
      20,
      0,
      20,
      MediaQuery.viewInsetsOf(context).bottom + 24,
    ),
    child: SafeArea(
      top: false,
      child: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('名称与使用场景', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 20),
            TextFormField(
              initialValue: name,
              decoration: const InputDecoration(
                labelText: '名称',
                hintText: '例如，论文精读',
              ),
              onChanged: (v) => name = v,
              validator: (v) => v!.trim().isEmpty ? '请填写名称' : null,
            ),
            const SizedBox(height: 16),
            TextFormField(
              initialValue: when,
              maxLines: 3,
              minLines: 2,
              decoration: const InputDecoration(
                labelText: '何时选用',
                hintText: '例如，解释论文里的算法和实验',
                alignLabelWithHint: true,
              ),
              onChanged: (v) => when = v,
              validator: (v) => v!.trim().isEmpty ? '请描述适用场景' : null,
            ),
            const SizedBox(height: 16),
            TextFormField(
              initialValue: prefix,
              decoration: const InputDecoration(
                labelText: '快捷前缀',
                hintText: '/精读',
                helperText: '在问题开头输入前缀可直接使用。',
              ),
              onChanged: (v) => prefix = v,
              validator: (v) =>
                  v!.trim().isNotEmpty &&
                      widget.catalog.skills.any(
                        (s) =>
                            s.id != widget.skill.id &&
                            s.prefix.trim() == v.trim(),
                      )
                  ? '这个前缀已被使用'
                  : null,
            ),
            const SizedBox(height: 18),
            FilledButton(
              onPressed: () {
                if (!_form.currentState!.validate()) return;
                Navigator.pop(
                  context,
                  widget.skill.copyWith(
                    name: name.trim(),
                    when: when.trim(),
                    prefix: prefix.trim(),
                  ),
                );
              },
              child: const Text('完成'),
            ),
          ],
        ),
      ),
    ),
  );
}
