import '../../../data/models.dart';

/// One time bucket in the sidebar history list.
///
/// Design §09「会话抽屉」groups by 今天 / 昨天 / 更早 so long histories stay
/// scannable. Buckets are computed from [Conversation.updatedAt] in local time,
/// and empty buckets are dropped rather than rendered as a bare label.
class ConversationGroup {
  const ConversationGroup({required this.label, required this.items});

  final String label;
  final List<Conversation> items;
}

/// Splits [conversations] into 今天 / 昨天 / 更早, preserving their order
/// inside each bucket.
///
/// A conversation updated in the future (clock skew, test fixtures) counts as
/// 今天 rather than landing in no bucket at all.
List<ConversationGroup> groupConversations(
  List<Conversation> conversations, {
  DateTime? now,
}) {
  final today = _startOfDay(now ?? DateTime.now());
  final yesterday = today.subtract(const Duration(days: 1));
  final current = <Conversation>[];
  final prior = <Conversation>[];
  final older = <Conversation>[];
  for (final c in conversations) {
    final at = c.updatedAt.toLocal();
    if (!at.isBefore(today)) {
      current.add(c);
    } else if (!at.isBefore(yesterday)) {
      prior.add(c);
    } else {
      older.add(c);
    }
  }
  return [
    if (current.isNotEmpty)
      ConversationGroup(label: '今天', items: current),
    if (prior.isNotEmpty) ConversationGroup(label: '昨天', items: prior),
    if (older.isNotEmpty) ConversationGroup(label: '更早', items: older),
  ];
}

DateTime _startOfDay(DateTime t) {
  final local = t.toLocal();
  return DateTime(local.year, local.month, local.day);
}
