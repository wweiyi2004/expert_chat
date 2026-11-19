import 'package:path_provider/path_provider.dart';
import 'package:webview_windows/webview_windows.dart';

// WebView2 allows one configured environment per plugin instance. Both
// trusted app UI and isolated document previews use this initialization.
Future<void>? _initialization;

Future<void> ensureWindowsWebviewEnvironment() => _initialization ??=
    (() async {
      if (await WebviewController.getWebViewVersion() == null) {
        throw StateError('此电脑尚未安装 WebView2。');
      }
      final folder = await getApplicationSupportDirectory();
      await folder.create(recursive: true);
      await WebviewController.initializeEnvironment(
        userDataPath: '${folder.path}/code-preview-webview',
      );
    })().catchError((Object error) {
      _initialization = null;
      throw error;
    });
