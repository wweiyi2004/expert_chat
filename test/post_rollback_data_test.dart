import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:expert_chat/data/db/app_database.dart';
import 'package:expert_chat/data/settings_storage.dart';
import 'package:expert_chat/data/study_models.dart';
import 'package:expert_chat/data/study_repository.dart';
import 'package:expert_chat/domain/gateway/gateway_auth_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_secure_storage/test/test_flutter_secure_storage_platform.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('StudyRepository damaged rows', () {
    late AppDatabase db;
    late StudyRepository repository;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      db = AppDatabase(NativeDatabase.memory());
      repository = StudyRepository(db, prefs);
      await repository.load();
    });

    tearDown(() => db.close());

    for (final payload in ['{}', '{"id":"healthy"}']) {
      test(
        'identity mismatch is hidden and never rewritten: $payload',
        () async {
          await repository.save(
            StudyLibrary(
              courses: [StudyCourse(id: 'healthy', title: 'Original')],
            ),
          );
          await db
              .into(db.studyEntities)
              .insert(
                StudyEntitiesCompanion.insert(
                  kind: 'course',
                  id: 'damaged',
                  payloadJson: payload,
                  updatedAt: DateTime.utc(2026),
                ),
              );
          final visible = await repository.load();
          expect(visible.courses.single.id, 'healthy');
          final before = await db.select(db.studyEntities).get();
          await expectLater(repository.save(visible), throwsFormatException);
          await expectLater(
            repository.update((lib) => lib),
            throwsFormatException,
          );
          expect(
            await db.select(db.studyEntities).get(),
            unorderedEquals(before),
          );
        },
      );
    }

    test(
      'display skips damage but save and update preserve every row',
      () async {
        final healthy = StudyCard(id: 'healthy', front: 'Q', back: 'A');
        await repository.save(StudyLibrary(cards: [healthy]));
        const damagedPayload = '{not-json';
        await db
            .into(db.studyEntities)
            .insert(
              StudyEntitiesCompanion.insert(
                kind: 'course',
                id: 'broken',
                payloadJson: damagedPayload,
                sortIndex: const Value(0),
                updatedAt: DateTime.utc(2026, 11, 10),
              ),
            );

        final visible = await repository.load();
        expect(visible.cards.map((card) => card.id), ['healthy']);
        expect(visible.courses, isEmpty);

        await expectLater(
          repository.save(
            StudyLibrary(
              cards: [StudyCard(id: 'replacement', front: 'new', back: 'new')],
            ),
          ),
          throwsFormatException,
        );
        await expectLater(
          repository.update(
            (library) => library.copyWith(
              cards: [
                ...library.cards,
                StudyCard(id: 'updated', front: 'new', back: 'new'),
              ],
            ),
          ),
          throwsFormatException,
        );

        final rows = await db.select(db.studyEntities).get();
        expect(rows, hasLength(2));
        expect(
          rows.singleWhere((row) => row.id == 'broken').payloadJson,
          damagedPayload,
        );
        expect(rows.map((row) => row.id), contains('healthy'));
        expect(rows.map((row) => row.id), isNot(contains('replacement')));
        expect(rows.map((row) => row.id), isNot(contains('updated')));
      },
    );
  });

  test(
    'corrupt Gateway JSON fails before migration and preserves the raw value',
    () async {
      const corrupt = '{broken-gateway';
      SharedPreferences.setMockInitialValues({
        'expertChatGateway': corrupt,
        'longTaskGateway': jsonEncode({
          'enabled': true,
          'baseUrl': 'https://legacy-gateway.example.com',
        }),
      });
      FlutterSecureStoragePlatform.instance = TestFlutterSecureStoragePlatform(
        {},
      );
      addTearDown(() {
        FlutterSecureStoragePlatform.instance =
            TestFlutterSecureStoragePlatform({});
      });
      final prefs = await SharedPreferences.getInstance();
      final storage = SettingsStorage(
        prefs: prefs,
        secure: const FlutterSecureStorage(),
        authService: GatewayAuthService(),
        freshGatewayToken: () async => '',
      );

      await expectLater(storage.load(), throwsFormatException);
      expect(prefs.getString('expertChatGateway'), corrupt);
      expect(prefs.containsKey('taskBudget'), isFalse);
    },
  );
}
