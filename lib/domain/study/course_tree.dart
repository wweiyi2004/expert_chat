import 'dart:convert';

import '../../data/study_models.dart';
import 'quiz_codec.dart';

/// Parse AI-generated course outlines into [StudyCourse] + [StudyNode] trees.
class CourseTreeCodec {
  const CourseTreeCodec();

  static const int maxNodes = 40;

  /// Build course + nodes from model JSON. Returns null if unusable.
  ({StudyCourse course, List<StudyNode> nodes})? parse({
    required String raw,
    required String title,
    String sourceSummary = '',
    StudySourceType sourceType = StudySourceType.topic,
  }) {
    final blob = QuizCodec.extractJsonBlob(raw);
    if (blob == null) return null;
    try {
      final decoded = jsonDecode(blob);
      if (decoded is! Map && decoded is! List) return null;

      final course = StudyCourse(
        title: title.trim().isEmpty ? '未命名课程' : title.trim(),
        sourceType: sourceType,
        sourceSummary: sourceSummary,
      );

      final nodes = <StudyNode>[];
      if (decoded is List) {
        _walkList(
          decoded,
          courseId: course.id,
          parentId: null,
          nodes: nodes,
          orderBase: 0,
        );
      } else {
        final map = Map<String, dynamic>.from(decoded);
        final rootTitle = map['title'] ?? map['name'];
        final children = map['children'] ?? map['nodes'] ?? map['chapters'];
        if (children is List) {
          _walkList(
            children,
            courseId: course.id,
            parentId: null,
            nodes: nodes,
            orderBase: 0,
          );
        } else if (children == null &&
            rootTitle is String &&
            rootTitle.trim().isNotEmpty) {
          // Explicitly named single leaf course.
          nodes.add(
            StudyNode(
              courseId: course.id,
              parentId: null,
              title: rootTitle,
              orderIndex: 0,
              kind: StudyNodeKind.leaf,
              progress: StudyNodeProgress.available,
            ),
          );
        }
      }

      final firstLeaf = nodes.indexWhere((n) => n.kind == StudyNodeKind.leaf);
      if (firstLeaf == -1) return null;
      nodes[firstLeaf] = nodes[firstLeaf].copyWith(
        progress: StudyNodeProgress.available,
      );
      return (course: course, nodes: nodes);
    } catch (_) {
      return null;
    }
  }

  void _walkList(
    List list, {
    required String courseId,
    required String? parentId,
    required List<StudyNode> nodes,
    required int orderBase,
  }) {
    for (var i = 0; i < list.length; i++) {
      if (nodes.length >= maxNodes) return;
      final entry = list[i];
      if (entry is! Map) continue;
      final map = Map<String, dynamic>.from(entry);
      final title = map['title'] ?? map['name'];
      if (title is! String || title.trim().isEmpty) continue;
      final children = map['children'] ?? map['nodes'] ?? map['sections'];
      if (children != null && children is! List) continue;
      final hasChildren = children is List && children.isNotEmpty;
      final node = StudyNode(
        courseId: courseId,
        parentId: parentId,
        title: title.trim(),
        orderIndex: orderBase + i,
        kind: hasChildren ? StudyNodeKind.section : StudyNodeKind.leaf,
        progress: hasChildren
            ? StudyNodeProgress.available
            : StudyNodeProgress.locked,
        explainCache: (map['explain'] ?? map['summary'] ?? '').toString(),
      );
      nodes.add(node);
      if (hasChildren) {
        final sectionEnd = nodes.length;
        _walkList(
          children,
          courseId: courseId,
          parentId: node.id,
          nodes: nodes,
          orderBase: 0,
        );
        if (nodes.length == sectionEnd) nodes.removeLast();
      }
    }
  }

  /// Fallback mini course when AI parse fails.
  ({StudyCourse course, List<StudyNode> nodes}) fallback({
    required String title,
    String sourceSummary = '',
    StudySourceType sourceType = StudySourceType.topic,
  }) {
    final course = StudyCourse(
      title: title.trim().isEmpty ? '未命名课程' : title.trim(),
      sourceType: sourceType,
      sourceSummary: sourceSummary,
    );
    final node = StudyNode(
      courseId: course.id,
      parentId: null,
      title: '入门',
      orderIndex: 0,
      kind: StudyNodeKind.leaf,
      progress: StudyNodeProgress.available,
    );
    return (course: course, nodes: [node]);
  }

  /// Mark [doneId] done and unlock the next leaf in tree order.
  List<StudyNode> completeLeaf(List<StudyNode> all, String doneId) {
    final nodes = [...all];
    // Stable DFS order by parent groups.
    final ordered = leafOrder(nodes);
    final idx = ordered.indexWhere((n) => n.id == doneId);
    for (var i = 0; i < nodes.length; i++) {
      if (nodes[i].id == doneId) {
        nodes[i] = nodes[i].copyWith(
          progress: StudyNodeProgress.done,
          mastery: nodes[i].mastery ?? StudyMastery.familiar,
        );
      }
    }
    if (idx >= 0 && idx + 1 < ordered.length) {
      final nextId = ordered[idx + 1].id;
      for (var i = 0; i < nodes.length; i++) {
        if (nodes[i].id == nextId &&
            nodes[i].progress == StudyNodeProgress.locked) {
          nodes[i] = nodes[i].copyWith(progress: StudyNodeProgress.available);
        }
      }
    }
    return nodes;
  }

  /// Leaves in the same stable depth-first order used for progression.
  List<StudyNode> leafOrder(List<StudyNode> nodes) {
    final byParent = <String?, List<StudyNode>>{};
    for (final n in nodes) {
      byParent.putIfAbsent(n.parentId, () => []).add(n);
    }
    for (final list in byParent.values) {
      list.sort((a, b) => a.orderIndex.compareTo(b.orderIndex));
    }
    final out = <StudyNode>[];
    void walk(String? parentId) {
      for (final n in byParent[parentId] ?? const <StudyNode>[]) {
        if (n.kind == StudyNodeKind.leaf) {
          out.add(n);
        } else {
          walk(n.id);
        }
      }
    }

    walk(null);
    return out;
  }

  double progressRatio(List<StudyNode> nodes) {
    final leaves = nodes.where((n) => n.kind == StudyNodeKind.leaf).toList();
    if (leaves.isEmpty) return 0;
    final done = leaves
        .where((n) => n.progress == StudyNodeProgress.done)
        .length;
    return done / leaves.length;
  }
}
