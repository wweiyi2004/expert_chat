import 'package:expert_chat/core/providers.dart';
import 'package:expert_chat/data/composer_modes.dart';
import 'package:expert_chat/data/gateway_config.dart';
import 'package:expert_chat/domain/mcp/mcp_host_tools.dart';
import 'package:expert_chat/state/settings_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_secure_storage/test/test_flutter_secure_storage_platform.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages - test-only transitive platform dep
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

class _PrefsStore extends SharedPreferencesStorePlatform {
  _PrefsStore([Map<String, Object>? values]) : values = {...?values};

  final Map<String, Object> values;
  String? failKey;
  bool throwOnWrite = false;
  bool writeResult = true;

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (key == failKey) {
      if (throwOnWrite) throw StateError('模拟偏好存储失败');
      return writeResult;
    }
    values[key] = value;
    return true;
  }

  @override
  Future<bool> remove(String key) async {
    values.remove(key);
    return true;
  }

  @override
  Future<bool> clear() async {
    values.clear();
    return true;
  }

  @override
  Future<Map<String, Object>> getAll() async => {...values};
}

class _SecureStorage extends TestFlutterSecureStoragePlatform {
  _SecureStorage() : super({});

  bool failNextWrite = false;

  @override
  Future<void> write({
    required String key,
    required String value,
    required Map<String, String> options,
  }) async {
    if (failNextWrite) {
      failNextWrite = false;
      throw StateError('模拟安全存储失败');
    }
    await super.write(key: key, value: value, options: options);
  }
}

Future<ProviderContainer> _container(
  _PrefsStore prefsStore,
  _SecureStorage secure,
) async {
  SharedPreferences.setMockInitialValues(prefsStore.values);
  SharedPreferencesStorePlatform.instance = prefsStore;
  FlutterSecureStoragePlatform.instance = secure;
  final prefs = await SharedPreferences.getInstance();
  final container = ProviderContainer(
    overrides: [
      sharedPrefsProvider.overrideWithValue(prefs),
      secureStorageProvider.overrideWithValue(const FlutterSecureStorage()),
    ],
  );
  addTearDown(container.dispose);
  await container.read(settingsControllerProvider.future);
  return container;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    FlutterSecureStoragePlatform.instance = TestFlutterSecureStoragePlatform(
      {},
    );
    SharedPreferences.setMockInitialValues({});
  });

  for (final throws in [true, false]) {
    test(
      'search mode surfaces ${throws ? 'thrown' : 'false'} save failure',
      () async {
        final prefs = _PrefsStore();
        final container = await _container(prefs, _SecureStorage());
        prefs.failKey = 'flutter.composerSearchMode';
        prefs.throwOnWrite = throws;
        prefs.writeResult = false;

        await expectLater(
          container
              .read(settingsControllerProvider.notifier)
              .setSearchMode(SearchMode.off),
          throwsA(isA<StateError>()),
        );
        expect(
          container.read(settingsControllerProvider).requireValue.searchMode,
          SearchMode.auto,
        );
      },
    );

    test(
      'image mode surfaces ${throws ? 'thrown' : 'false'} save failure',
      () async {
        final prefs = _PrefsStore();
        final container = await _container(prefs, _SecureStorage());
        prefs.failKey = 'flutter.composerImageGenMode';
        prefs.throwOnWrite = throws;
        prefs.writeResult = false;

        await expectLater(
          container
              .read(settingsControllerProvider.notifier)
              .setImageGenMode(ImageGenMode.always),
          throwsA(isA<StateError>()),
        );
        expect(
          container.read(settingsControllerProvider).requireValue.imageGenMode,
          ImageGenMode.auto,
        );
      },
    );
  }

  test('API key is published only after secure write succeeds', () async {
    final secure = _SecureStorage();
    final container = await _container(_PrefsStore(), secure);
    final controller = container.read(settingsControllerProvider.notifier);
    final profileId = container
        .read(settingsControllerProvider)
        .requireValue
        .activeProfileId!;

    await controller.setProfileApiKey(profileId, 'old-key');
    expect(
      container.read(settingsControllerProvider).requireValue.apiKey,
      'old-key',
    );

    secure.failNextWrite = true;
    await expectLater(
      controller.setProfileApiKey(profileId, 'new-key'),
      throwsA(isA<StateError>()),
    );
    expect(
      container.read(settingsControllerProvider).requireValue.apiKey,
      'old-key',
    );
    expect(
      await secure.read(key: 'apikey_$profileId', options: const {}),
      'old-key',
    );

    await controller.setProfileApiKey(profileId, 'new-key');
    expect(
      container.read(settingsControllerProvider).requireValue.apiKey,
      'new-key',
    );
  });

  test('document tool names cannot shadow built-in tools', () {
    final routed = McpHostTools.mergeForModel(
      documentTools: const [
        DiscoveredMcpTool(name: 'web_search'),
        DiscoveredMcpTool(name: 'document_lookup'),
      ],
      customServers: const [],
    );

    expect(routed[0].exposedName, 'expert_chat__web_search');
    expect(routed[0].originalName, 'web_search');
    expect(routed[0].isDocumentMcp, isTrue);
    expect(routed[1].exposedName, 'document_lookup');
  });
}
