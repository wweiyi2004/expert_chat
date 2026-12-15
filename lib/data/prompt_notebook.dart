import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'chat_skill.dart';

/// Drafts and history stay local. Only the active catalog is sent to the router.
class PromptNotebook {
  PromptNotebook(this.prefs);
  final SharedPreferences prefs;
  static const _new = 'new';
  String _draft(String? id) => 'prompt.draft.${id == null ? _new : 'id.$id'}';
  String _history(String id) => 'prompt.history.$id';

  bool hasDraft(String? id) => prefs.containsKey(_draft(id));

  ChatSkill? draft(String? id) {
    try {
      final raw = prefs.getString(_draft(id));
      if (raw == null) return null;
      final skill = ChatSkill.fromJson(jsonDecode(raw) as Map<String, dynamic>);
      if (skill.id.isEmpty || (id != null && id != skill.id)) return null;
      return skill;
    } catch (_) {
      return null;
    }
  }

  Future<void> write(String? id, ChatSkill? skill) async {
    final ok = skill == null
        ? await prefs.remove(_draft(id))
        : await prefs.setString(_draft(id), jsonEncode(skill.toJson()));
    if (!ok) throw StateError('草稿未能保存');
  }

  List<({DateTime date, ChatSkill skill})> versions(String id) {
    final result = <({DateTime date, ChatSkill skill})>[];
    for (final raw in prefs.getStringList(_history(id)) ?? const <String>[]) {
      try {
        final entry = jsonDecode(raw) as Map<String, dynamic>;
        final skill = ChatSkill.fromJson(entry);
        if (skill.id == id) {
          result.add((
            date: DateTime.parse(entry['date'] as String),
            skill: skill,
          ));
        }
      } catch (_) {
        // One damaged entry need not hide the other versions.
      }
    }
    return result;
  }

  Future<void> archive(ChatSkill previous) async {
    final key = _history(previous.id);
    final entries = prefs.getStringList(key) ?? const <String>[];
    final ok = await prefs.setStringList(key, [
      jsonEncode({
        ...previous.toJson(),
        'date': DateTime.now().toIso8601String(),
      }),
      ...entries.take(9),
    ]);
    if (!ok) throw StateError('未能保留旧版本');
  }

  Future<void> clear(String id) async {
    await write(id, null);
    if (!await prefs.remove(_history(id))) throw StateError('未能清除历史版本');
  }
}
