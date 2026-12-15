import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_windows/webview_windows.dart' as windows;

import '../../core/windows_webview_environment.dart';
import '../../data/chat_state.dart';
import '../../data/composer_modes.dart';
import '../../data/models.dart';
import '../../data/ui_prefs.dart';
import 'widgets/conversation_groups.dart';

/// A local HTML document. The existing controller owns drafts, generation
/// and persistence. Only visible message fields cross the WebView boundary.
class CssChatPane extends StatefulWidget {
  const CssChatPane({
    super.key,
    required this.chat,
    required this.input,
    required this.ui,
    required this.modelReady,
    required this.supportsEffort,
    required this.recent,
    required this.showSidebar,
    required this.onSelectConversation,
    required this.onAction,
    required this.onUnavailable,
    required this.onFollowing,
    required this.fallbackBuilder,
    required this.isCurrentConversation,
  });

  final ChatState chat;
  final TextEditingController input;
  final UiPrefs ui;
  final bool modelReady;
  final bool supportsEffort;
  final Conversation? recent;
  final bool showSidebar;
  final Future<void> Function(String) onSelectConversation;
  final FutureOr<void> Function(String) onAction;
  final VoidCallback onUnavailable;
  final ValueChanged<bool> onFollowing;
  final WidgetBuilder fallbackBuilder;
  final bool Function(String?) isCurrentConversation;

  static bool get supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          WebViewPlatform.instance != null);

  @override
  State<CssChatPane> createState() => _CssChatPaneState();
}

class _CssChatPaneState extends State<CssChatPane> {
  final _session = const Uuid().v4();
  windows.WebviewController? _windows;
  WebViewController? _mobile;
  StreamSubscription<dynamic>? _messages;
  Timer? _startupTimer;
  bool _ready = false;
  bool _failed = false;
  bool _publishing = false;
  bool _dirty = false;
  bool _editingFromPage = false;
  int _revision = 0;
  String? _publishedConversation;
  List<ChatMessage> _publishedPath = const [];
  String? _publishedPlainReply;

  @override
  void initState() {
    super.initState();
    widget.input.addListener(_draftChanged);
    _startupTimer = Timer(const Duration(seconds: 12), _unavailable);
    unawaited(_open());
  }

  void _unavailable() {
    if (!mounted || _failed) return;
    _failed = true;
    _startupTimer?.cancel();
    widget.onUnavailable();
  }

  Future<void> _open() async {
    windows.WebviewController? pending;
    try {
      if (defaultTargetPlatform == TargetPlatform.windows) {
        await ensureWindowsWebviewEnvironment();
        if (!mounted || _failed) return;
      }
      final files = await Future.wait([
        for (final file in ['index.html', 'chat.css', 'chat.js'])
          rootBundle.loadString('assets/chat_ui/$file'),
      ]);
      final document = files[0]
          .replaceFirst("style-src 'self' file:", 'style-src')
          .replaceFirst(
            '<link rel="stylesheet" href="chat.css">',
            '<style>${files[1]}</style>',
          )
          .replaceFirst('src="chat.js"></script>', '>${files[2]}</script>')
          .replaceAll('__SESSION__', _session);
      if (!mounted || _failed) return;
      if (defaultTargetPlatform == TargetPlatform.windows) {
        final controller = windows.WebviewController();
        await controller.initialize();
        pending = controller;
        await controller.setPopupWindowPolicy(
          windows.WebviewPopupWindowPolicy.deny,
        );
        if (!mounted || _failed) return;
        _windows = controller;
        pending = null;
        _messages = controller.webMessage.listen(
          _receive,
          onError: (Object _) => _unavailable(),
        );
        await controller.loadStringContent(document);
      } else {
        final controller = WebViewController();
        await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
        await controller.addJavaScriptChannel(
          'ChatHost',
          onMessageReceived: (message) => _receive(message.message),
        );
        const base = 'https://chat.invalid/';
        await controller.setNavigationDelegate(
          NavigationDelegate(
            onNavigationRequest: (request) =>
                request.url == base ||
                    request.url == 'about:blank' ||
                    (!_ready && request.url.startsWith('data:text/html'))
                ? NavigationDecision.navigate
                : NavigationDecision.prevent,
            onWebResourceError: (error) {
              if (error.isForMainFrame == true) _unavailable();
            },
          ),
        );
        if (!mounted || _failed) return;
        _mobile = controller;
        await controller.loadHtmlString(document, baseUrl: base);
      }
      if (mounted && !_failed) setState(() {});
    } catch (_) {
      _unavailable();
    } finally {
      await pending?.dispose();
    }
  }

  void _receive(dynamic raw) {
    if (!mounted || _failed || raw is! String) return;
    dynamic packet;
    try {
      packet = jsonDecode(raw);
    } on FormatException {
      return;
    }
    if (packet is! Map || packet['session'] != _session) return;
    final action = packet['action'];
    if (action == 'ready') {
      _startupTimer?.cancel();
      setState(() => _ready = true);
      _publishedPath = const [];
      _schedule();
      return;
    }
    final conversationId = widget.chat.current?.id;
    if (!_ready ||
        packet['conversation'] != conversationId ||
        !widget.isCurrentConversation(conversationId)) {
      return;
    }
    final value = packet['value'];
    if (action == 'select' && value is String) {
      if (widget.chat.conversations.any((c) => c.id == value)) {
        unawaited(widget.onSelectConversation(value));
      }
      return;
    }
    if (action == 'link' && value is String) {
      final uri = Uri.tryParse(value);
      if (uri != null &&
          uri.host.isNotEmpty &&
          const {'http', 'https'}.contains(uri.scheme)) {
        unawaited(launchUrl(uri, mode: LaunchMode.externalApplication));
      }
      return;
    }
    if (action == 'following' && value is bool) {
      widget.onFollowing(value);
      return;
    }
    if (action is! String ||
        !const {
          'draft',
          'send',
          'new',
          'stop',
          'thinking',
          'effort-low',
          'effort-high',
          'effort-max',
          'dictate',
          'attach',
          'search',
          'advanced',
          'setup',
          'recent',
          'photo',
          'voice',
          'library',
          'pasteFile',
        }.contains(action)) {
      return;
    }
    if (action == 'draft' || action == 'send') {
      final revision = packet['revision'];
      if (value is! String || revision is! int || revision < _revision) return;
      _revision = revision;
      if (widget.input.text != value) {
        _editingFromPage = true;
        widget.input.value = TextEditingValue(
          text: value,
          selection: TextSelection.collapsed(offset: value.length),
        );
        _editingFromPage = false;
      }
    }
    if (action != 'draft') {
      unawaited(
        Future<void>.sync(
          () => widget.onAction(action),
        ).whenComplete(_schedule),
      );
    }
  }

  void _draftChanged() {
    if (!_editingFromPage) _schedule();
  }

  @override
  void didUpdateWidget(CssChatPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.input != oldWidget.input) {
      oldWidget.input.removeListener(_draftChanged);
      widget.input.addListener(_draftChanged);
    }
    if (widget.chat.current?.id != oldWidget.chat.current?.id) _revision = 0;
    _schedule();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _schedule();
  }

  void _schedule() {
    if (!mounted || !_ready || _failed) return;
    _dirty = true;
    if (!_publishing) unawaited(_publish());
  }

  Future<void> _publish() async {
    _publishing = true;
    try {
      while (_dirty && !_failed) {
        if (!mounted) return;
        _dirty = false;
        final current = widget.chat.current;
        final path = current?.activePath ?? const <ChatMessage>[];
        final sameConversation = current?.id == _publishedConversation;
        final previous = sameConversation
            ? _publishedPath
            : const <ChatMessage>[];
        final sameOrder =
            sameConversation &&
            previous.length == path.length &&
            Iterable<int>.generate(
              path.length,
            ).every((i) => path[i].id == previous[i].id);
        final colors = Theme.of(context).colorScheme;
        String css(Color color) =>
            '#${color.toARGB32().toRadixString(16).padLeft(8, '0').substring(2)}';
        final streamingHere =
            current != null && widget.chat.streamingConvoId == current.id;
        final plainReply = streamingHere && !widget.ui.liveMarkdown
            ? path.lastOrNull?.id
            : null;
        final oldById = sameOrder ? null : {for (final m in previous) m.id: m};
        final changed = <Map<String, Object?>>[];
        for (var i = 0; i < path.length; i++) {
          final message = path[i];
          final prior = sameOrder ? previous[i] : oldById?[message.id];
          if (!identical(prior, message) ||
              (message.id == plainReply) !=
                  (message.id == _publishedPlainReply)) {
            changed.add(_message(message, markdown: message.id != plainReply));
          }
        }
        final payload = jsonEncode({
          'conversation': current?.id,
          'showSidebar': widget.showSidebar,
          if (widget.showSidebar) 'history': [
            for (final group in groupConversations(widget.chat.conversations))
              {
                'label': group.label,
                'items': [for (final c in group.items) {'id': c.id, 'title': c.title}],
              },
          ],
          'draft': widget.input.text,
          'revision': _revision,
          'ready': widget.modelReady,
          'recent': widget.recent?.title,
          'streamingHere': streamingHere,
          'busy': widget.chat.isStreaming,
          'thinking': widget.chat.deepThink,
          'supportsEffort': widget.supportsEffort,
          'effort': widget.chat.reasoningEffort.name,
          'searchEnabled': widget.chat.searchMode != SearchMode.off,
          'searchLabel': widget.chat.searchMode.composerLabel,
          'dark': colors.brightness == Brightness.dark,
          'reduceMotion': MediaQuery.disableAnimationsOf(context),
          'density': widget.ui.density.name,
          'messageStyle': widget.ui.messageStyle.name,
          'markdownStyle': widget.ui.markdownStyle.name,
          'style': {
            '--theme-paper': css(colors.surface),
            '--theme-panel': css(colors.surfaceContainer),
            '--theme-input': css(colors.surfaceContainerHighest),
            '--theme-ink': css(colors.onSurface),
            '--theme-line': css(colors.outlineVariant),
            '--theme-muted': css(colors.onSurfaceVariant),
            '--theme-accent': css(colors.primary),
            '--theme-on-accent': css(colors.onPrimary),
            '--theme-soft': css(colors.surfaceContainerHigh),
            '--theme-column': '${widget.ui.contentWidth.maxWidth}px',
            '--theme-radius': '${widget.ui.cornerStyle.radiusMd}px',
            '--theme-text-size':
                '${MediaQuery.textScalerOf(context).scale(16)}px',
          },
          if (!sameOrder) 'order': [for (final message in path) message.id],
          'changed': changed,
        });
        // A document reached by an unexpected navigation never receives chat
        // data. The session is embedded only in the bundled local document.
        final script =
            'if(window.expertChatSession === "$_session") window.renderChat($payload);';
        if (_windows != null) {
          await _windows!.executeScript(script);
        } else {
          await _mobile!.runJavaScript(script);
        }
        _publishedConversation = current?.id;
        _publishedPath = path;
        _publishedPlainReply = plainReply;
      }
    } catch (_) {
      _unavailable();
    } finally {
      _publishing = false;
    }
  }

  Map<String, Object?> _message(
    ChatMessage message, {
    required bool markdown,
  }) => {
    'id': message.id,
    'role': message.role.name,
    'label': message.role == MessageRole.user
        ? '你'
        : message.speakerName ?? 'Expert Chat',
    'reasoning': message.reasoning,
    if (message.role == MessageRole.assistant && markdown)
      'html': md.markdownToHtml(
        message.content,
        extensionSet: md.ExtensionSet.gitHubFlavored,
      )
    else
      'text': message.content,
  };

  @override
  void dispose() {
    _startupTimer?.cancel();
    widget.input.removeListener(_draftChanged);
    unawaited(_messages?.cancel());
    unawaited(_windows?.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) return widget.fallbackBuilder(context);
    if (_windows != null) {
      return windows.Webview(
        _windows!,
        permissionRequested: (_, _, _) =>
            windows.WebviewPermissionDecision.deny,
      );
    }
    if (_mobile != null) return WebViewWidget(controller: _mobile!);
    return widget.fallbackBuilder(context);
  }
}
