import 'package:expert_chat/data/models.dart';
import 'package:expert_chat/features/chat/widgets/conversation_groups.dart';
import 'package:flutter_test/flutter_test.dart';

Conversation _c(String id, DateTime at) =>
    Conversation(id: id, title: id, updatedAt: at);

void main() {
  final now = DateTime(2026, 11, 14, 15, 30);

  group('groupConversations', () {
    test('buckets into 今天 / 昨天 / 更早, preserving order', () {
      final groups = groupConversations([
        _c('a', DateTime(2026, 11, 14, 9)),
        _c('b', DateTime(2026, 11, 14, 0, 1)),
        _c('c', DateTime(2026, 11, 13, 23, 59)),
        _c('d', DateTime(2026, 11, 13, 0, 0)),
        _c('e', DateTime(2026, 11, 1, 12)),
      ], now: now);

      expect(groups.map((g) => g.label), ['今天', '昨天', '更早']);
      expect(groups[0].items.map((c) => c.id), ['a', 'b']);
      expect(groups[1].items.map((c) => c.id), ['c', 'd']);
      expect(groups[2].items.map((c) => c.id), ['e']);
    });

    test('drops empty buckets instead of drawing a bare label', () {
      final groups = groupConversations([
        _c('only', DateTime(2026, 10, 2)),
      ], now: now);
      expect(groups, hasLength(1));
      expect(groups.single.label, '更早');
    });

    test('a future timestamp still lands in 今天', () {
      // Clock skew between the device and a synced row must not lose the row.
      final groups = groupConversations([
        _c('skewed', DateTime(2026, 11, 20)),
      ], now: now);
      expect(groups.single.label, '今天');
    });

    test('midnight belongs to the new day', () {
      final groups = groupConversations([
        _c('midnight', DateTime(2026, 11, 14)),
      ], now: now);
      expect(groups.single.label, '今天');
    });

    test('an empty list produces no groups', () {
      expect(groupConversations(const [], now: now), isEmpty);
    });
  });
}
