import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../data/composer_modes.dart';
import '../../../data/models.dart';
import '../../../domain/llm/llm_provider.dart';
import '../../../core/theme.dart';
import 'attachment_chip.dart';
import 'design_controls.dart';
import 'composer_tool_tray.dart';

class ChatComposer extends StatefulWidget {
  const ChatComposer({
    super.key,
    required this.controller,
    required this.isStreaming,
    required this.deepThink,
    this.reasoningEffort = ReasoningEffort.high,
    this.supportsReasoningEffort = false,
    required this.searchMode,
    required this.imageGenMode,
    required this.attachments,
    required this.picking,
    required this.storyLike,
    this.isStudy = false,
    required this.directorMode,
    required this.canAttachImages,
    required this.imageGenerationConfigured,
    required this.imageMode,
    required this.longTaskMode,
    required this.longTaskAvailable,
    this.maxImageEditReferences = 1,
    this.documentEditAvailable = false,
    required this.speechBusy,
    required this.speechListening,
    required this.speechUsesCloudAsr,
    required this.onToggleDeepThink,
    this.onReasoningEffortChanged,
    required this.onToggleSearch,
    this.mcpAvailable = false,
    this.mcpSelectedCount = 0,
    this.onPickMcpServers,
    required this.onSetImageGenMode,
    required this.onToggleImageMode,
    required this.onToggleLongTask,
    required this.onPickDocuments,
    required this.onPickImages,
    required this.onPickLibrary,
    required this.onPaste,
    required this.onRemoveAttachment,
    required this.onToggleSpeech,
    this.onVoiceConversation,
    required this.onSend,
    this.onDocumentEdit,
    required this.onStop,
  });

  final TextEditingController controller;
  final bool isStreaming;
  final bool deepThink;
  final ReasoningEffort reasoningEffort;
  final bool supportsReasoningEffort;
  final SearchMode searchMode;
  final ImageGenMode imageGenMode;
  final List<Attachment> attachments;
  final bool picking;
  final bool storyLike;
  final bool isStudy;
  final bool directorMode;
  final bool canAttachImages;
  final bool imageGenerationConfigured;
  final bool imageMode;
  final bool longTaskMode;
  final bool longTaskAvailable;
  final int maxImageEditReferences;
  final bool documentEditAvailable;
  final bool speechBusy;
  final bool speechListening;
  final bool speechUsesCloudAsr;
  final VoidCallback onToggleDeepThink;
  final ValueChanged<ReasoningEffort>? onReasoningEffortChanged;
  final VoidCallback onToggleSearch;
  final bool mcpAvailable;
  final int mcpSelectedCount;
  final VoidCallback? onPickMcpServers;
  final ValueChanged<ImageGenMode> onSetImageGenMode;
  final VoidCallback onToggleImageMode;
  final VoidCallback onToggleLongTask;
  final VoidCallback onPickDocuments;
  final VoidCallback onPickImages;
  final VoidCallback onPickLibrary;
  final Future<void> Function() onPaste;
  final ValueChanged<String> onRemoveAttachment;
  final VoidCallback onToggleSpeech;

  /// Opens hands-free voice conversation mode; hidden when null.
  final VoidCallback? onVoiceConversation;
  final VoidCallback onSend;
  final VoidCallback? onDocumentEdit;
  final VoidCallback onStop;

  @override
  State<ChatComposer> createState() => _ComposerState();
}

class _ComposerState extends State<ChatComposer> {
  /// DeepSeek-style expandable “+” tray for upload / image actions.
  bool _plusOpen = false;
  late final FocusNode _focusNode;

  @override
  void initState() {
    super.initState();
    _focusNode = FocusNode();
    _focusNode.addListener(_refreshFocus);
    HardwareKeyboard.instance.addHandler(_onHardwareKey);
  }

  void _refreshFocus() => setState(() {});

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onHardwareKey);
    _focusNode.dispose();
    super.dispose();
  }

  bool _onHardwareKey(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    if (!_focusNode.hasFocus) return false;
    if (widget.controller.value.composing.isValid) return false;
    if (event.logicalKey != LogicalKeyboardKey.keyV) return false;
    if (HardwareKeyboard.instance.isAltPressed) return false;
    if (!HardwareKeyboard.instance.isControlPressed &&
        !HardwareKeyboard.instance.isMetaPressed) {
      return false;
    }
    widget.onPaste();
    return true;
  }

  void _togglePlus() {
    if (widget.isStreaming) return;
    if (!_plusOpen && MediaQuery.sizeOf(context).width < 600) {
      _focusNode.unfocus();
    }
    setState(() => _plusOpen = !_plusOpen);
  }

  void _closePlus() {
    if (_plusOpen) setState(() => _plusOpen = false);
  }

  void _runAndClose(VoidCallback action) {
    _closePlus();
    action();
  }

  @override
  void didUpdateWidget(covariant ChatComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Collapse the tray while a turn is in flight so it doesn't sit open over
    // the stop button / streaming UI.
    if (widget.isStreaming && _plusOpen) {
      _plusOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final media = MediaQuery.of(context);
    final phone = media.size.width < 600;
    final narrow = media.size.width < 375;
    final reduced = media.disableAnimations;
    final compactHeight = media.size.height - media.viewInsets.bottom < 720;
    final hint = widget.imageMode
        ? (widget.attachments.any((a) => a.isImage)
              ? '描述如何修改参考图（图生图）…'
              : '描述要生成的图片；可点 + 上传参考图…')
        : widget.directorMode
        ? '发导演指令，或使用“写下一场 / 续写当前场”…'
        : widget.storyLike
        ? '续写反应，或输入旁白…'
        : '写下你的想法…';
    final canAttachDocs =
        !widget.isStreaming && !widget.picking && !widget.imageMode;
    final canAttachImages =
        !widget.isStreaming &&
        !widget.picking &&
        ((widget.imageMode && widget.imageGenerationConfigured) ||
            (!widget.imageMode && widget.canAttachImages));
    final editor = CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter): () {
          if (!widget.isStreaming &&
              !widget.speechBusy &&
              !widget.speechListening &&
              !widget.controller.value.composing.isValid) {
            onSendViaWidget();
          }
        },
      },
      child: TextField(
        key: const ValueKey('composer-text-field'),
        controller: widget.controller,
        focusNode: _focusNode,
        style: phone ? TextStyle(fontSize: 16, color: scheme.onSurface) : null,
        minLines: 1,
        maxLines: phone || compactHeight ? 3 : 5,
        readOnly: widget.speechListening,
        textInputAction: TextInputAction.newline,
        onTap: _closePlus,
        contextMenuBuilder: (context, editableTextState) {
          return AdaptiveTextSelectionToolbar.buttonItems(
            anchors: editableTextState.contextMenuAnchors,
            buttonItems: [
              for (final item in editableTextState.contextMenuButtonItems)
                if (item.type == ContextMenuButtonType.paste)
                  ContextMenuButtonItem(
                    onPressed: () {
                      editableTextState.hideToolbar();
                      widget.onPaste();
                    },
                    type: ContextMenuButtonType.paste,
                  )
                else
                  item,
            ],
          );
        },
        decoration: InputDecoration(
          hintText: hint,
          filled: false,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 4,
            vertical: 7,
          ),
        ),
      ),
    );
    final metrics =
        Theme.of(context).extension<AppMetrics>() ?? AppMetrics.fallback;
    // Design §03: toggles live on the input row, not on their own strip.
    // On phone the reasoning-effort control collapses to the active value.
    final reasoningControls = widget.deepThink && widget.supportsReasoningEffort
        ? EffortSegments<ReasoningEffort>(
            values: ReasoningEffort.values,
            selected: widget.reasoningEffort,
            labelOf: (v) => v.label,
            onChanged: widget.onReasoningEffortChanged,
            caption: '强度',
            compact: phone,
          )
        : null;
    final toggles = SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          TogglePill(
            label: phone ? '思考' : '深度思考',
            iconOnly: narrow && reasoningControls != null,
            selected: widget.deepThink,
            icon: Icons.psychology_outlined,
            onTap: widget.onToggleDeepThink,
          ),
          if (reasoningControls != null) ...[
            SizedBox(width: phone ? 3 : 6),
            reasoningControls,
          ],
          if (!widget.storyLike && !widget.isStudy) ...[
            SizedBox(width: phone ? 3 : 6),
            TogglePill(
              label: phone
                  ? widget.searchMode.composerLabel.split('·').last
                  : widget.searchMode.composerLabel,
              semanticsLabel: widget.searchMode.composerLabel,
              selected: widget.searchMode != SearchMode.off,
              icon: Icons.public,
              onTap: widget.onToggleSearch,
            ),
          ],
        ],
      ),
    );
    return Container(
      key: const ValueKey('chat-composer'),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            scheme.surface.withValues(alpha: 0),
            scheme.surface.withValues(alpha: 0.94),
            scheme.surface,
          ],
          stops: const [0, 0.32, 1],
        ),
      ),
      child: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                narrow ? 6 : 12,
                compactHeight ? 6 : 8,
                narrow ? 6 : 12,
                compactHeight ? 7 : 12,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AnimatedSize(
                    duration: reduced
                        ? Duration.zero
                        : const Duration(milliseconds: 180),
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.topCenter,
                    child: _plusOpen
                        ? Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: ComposerToolTray(
                              onVoiceConversation:
                                  phone &&
                                      widget.onVoiceConversation != null &&
                                      !widget.speechBusy &&
                                      !widget.speechListening
                                  ? () => _runAndClose(
                                      widget.onVoiceConversation!,
                                    )
                                  : null,
                              imageGenerationConfigured:
                                  widget.imageGenerationConfigured,
                              imageMode: widget.imageMode,
                              picking: widget.picking,
                              searchMode: widget.searchMode,
                              imageGenMode: widget.imageGenMode,
                              mcpAvailable: widget.mcpAvailable,
                              mcpSelectedCount: widget.mcpSelectedCount,
                              documentEditAvailable:
                                  widget.documentEditAvailable &&
                                  !widget.isStreaming,
                              longTaskAvailable: widget.longTaskAvailable,
                              longTaskMode: widget.longTaskMode,
                              onPickDocuments: canAttachDocs
                                  ? () => _runAndClose(widget.onPickDocuments)
                                  : null,
                              onPickImages: canAttachImages
                                  ? () => _runAndClose(widget.onPickImages)
                                  : null,
                              onPickLibrary: widget.isStreaming
                                  ? null
                                  : () => _runAndClose(widget.onPickLibrary),
                              onToggleImageMode: widget.isStreaming
                                  ? null
                                  : () =>
                                        _runAndClose(widget.onToggleImageMode),
                              onToggleSearch: widget.storyLike || widget.isStudy
                                  ? null
                                  : widget.onToggleSearch,
                              onSetImageGenMode:
                                  widget.imageGenerationConfigured &&
                                      !widget.imageMode &&
                                      !widget.isStudy
                                  ? widget.onSetImageGenMode
                                  : null,
                              onPickMcpServers: widget.mcpAvailable
                                  ? () => _runAndClose(
                                      widget.onPickMcpServers ?? () {},
                                    )
                                  : null,
                              onDocumentEdit: widget.documentEditAvailable
                                  ? () => _runAndClose(
                                      widget.onDocumentEdit ?? () {},
                                    )
                                  : null,
                              onToggleLongTask: widget.longTaskAvailable
                                  ? widget.onToggleLongTask
                                  : null,
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                  const SizedBox(height: 6),
                  AnimatedContainer(
                    duration: reduced
                        ? Duration.zero
                        : const Duration(milliseconds: 160),
                    curve: Curves.easeOutCubic,
                    // Design §03 `padding: 8px 8px 7px`; a short window trims it
                    // so the composer still fits above the fold.
                    padding: compactHeight
                        ? const EdgeInsets.fromLTRB(8, 4, 8, 4)
                        : const EdgeInsets.fromLTRB(8, 8, 8, 7),
                    decoration: BoxDecoration(
                      // Design §03: the shell is the page colour with a 1px
                      // rule and a very light shadow. A grey fill plus a 24px
                      // blur made it read as a floating card.
                      color: scheme.surface,
                      borderRadius: BorderRadius.circular(
                        phone ? 24 : metrics.radiusComposer,
                      ),
                      border: Border.all(
                        color: phone && _focusNode.hasFocus
                            ? Color.lerp(
                                scheme.outlineVariant,
                                scheme.primary,
                                .58,
                              )!
                            : scheme.outlineVariant,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: scheme.shadow.withValues(alpha: 0.04),
                          blurRadius: 2,
                          offset: const Offset(0, 2),
                        ),
                        BoxShadow(
                          color: scheme.shadow.withValues(
                            alpha: phone ? .05 : .02,
                          ),
                          blurRadius: phone ? 20 : 10,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (widget.attachments.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(4, 2, 4, 4),
                            child: SingleChildScrollView(
                              key: const ValueKey('composer-attachment-strip'),
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: [
                                  for (
                                    var i = 0;
                                    i < widget.attachments.length;
                                    i++
                                  )
                                    Padding(
                                      padding: EdgeInsets.only(
                                        right:
                                            i == widget.attachments.length - 1
                                            ? 0
                                            : 6,
                                      ),
                                      child: AttachmentChip(
                                        attachment: widget.attachments[i],
                                        onRemove: () =>
                                            widget.onRemoveAttachment(
                                              widget.attachments[i].id,
                                            ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        if (widget.speechListening)
                          Padding(
                            key: const ValueKey('speech-listening-indicator'),
                            padding: const EdgeInsets.fromLTRB(8, 3, 8, 1),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.graphic_eq_rounded,
                                  size: 16,
                                  color: scheme.error,
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    // Cloud ASR only transcribes after a second
                                    // mic tap; system ASR streams partial text.
                                    widget.speechUsesCloudAsr
                                        ? '正在录音… 说完后再点麦克风识别（不会自动发送）'
                                        : '正在听… 识别文字不会自动发送',
                                    style: Theme.of(context).textTheme.bodySmall
                                        ?.copyWith(
                                          color: scheme.onSurfaceVariant,
                                          fontWeight: FontWeight.w600,
                                        ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        // Design §03: two rows — text on top, then a single
                        // row holding the toggles (left) and actions (right).
                        Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              child: editor,
                            ),
                            if (!compactHeight) const SizedBox(height: 2),
                            Padding(
                              padding: EdgeInsets.fromLTRB(
                                0,
                                compactHeight ? 0 : 2,
                                0,
                                compactHeight ? 0 : 2,
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  Expanded(child: toggles),
                                  // Design §03 `.comp-actions { gap: 3px }`.
                                  // The 44px hit areas already pad out the
                                  // painted 32px circles, so a large gap here
                                  // pushed the group 70px wider than drawn.
                                  if (!phone &&
                                      widget.onVoiceConversation != null)
                                    RoundIconButton(
                                      key: const ValueKey(
                                        'composer-voice-conversation-button',
                                      ),
                                      icon: Icons.headset_mic_rounded,
                                      tooltip: '语音对话（说完自动发送并朗读回复）',
                                      onPressed:
                                          widget.isStreaming ||
                                              widget.speechBusy ||
                                              widget.speechListening
                                          ? null
                                          : () {
                                              _closePlus();
                                              widget.onVoiceConversation!();
                                            },
                                    ),
                                  RoundIconButton(
                                    key: const ValueKey(
                                      'composer-microphone-button',
                                    ),
                                    icon: widget.speechListening
                                        ? Icons.mic_rounded
                                        : Icons.mic_none_rounded,
                                    active: widget.speechListening,
                                    busy: widget.speechBusy,
                                    tooltip: widget.speechBusy
                                        ? widget.speechUsesCloudAsr
                                              ? '正在上传语音；点按取消'
                                              : '正在准备语音输入'
                                        : widget.speechListening
                                        ? widget.speechUsesCloudAsr
                                              ? '结束录音并识别'
                                              : '停止语音输入'
                                        : '语音输入',
                                    onPressed:
                                        widget.isStreaming ||
                                            (widget.speechBusy &&
                                                !widget.speechUsesCloudAsr)
                                        ? null
                                        : () {
                                            // Call the action first: closing
                                            // the tray triggers setState(),
                                            // which would defer the speech
                                            // controller's async start by a
                                            // microtask and break the
                                            // single-pump expectations.
                                            widget.onToggleSpeech();
                                            _closePlus();
                                          },
                                  ),
                                  AnimatedRotation(
                                    turns: phone && _plusOpen ? .125 : 0,
                                    duration: reduced
                                        ? Duration.zero
                                        : const Duration(milliseconds: 200),
                                    curve: Curves.easeOutCubic,
                                    child: RoundIconButton(
                                      key: const ValueKey(
                                        'composer-plus-button',
                                      ),
                                      icon: Icons.add,
                                      tooltip: _plusOpen
                                          ? '收起更多操作'
                                          : '更多（文件、图片、素材库）',
                                      onPressed: widget.isStreaming
                                          ? null
                                          : _togglePlus,
                                    ),
                                  ),
                                  widget.isStreaming
                                      ? RoundIconButton(
                                          icon: Icons.stop_rounded,
                                          tooltip: '停止',
                                          danger: true,
                                          onPressed: widget.onStop,
                                        )
                                      : RoundIconButton(
                                          key: const ValueKey(
                                            'composer-send-button',
                                          ),
                                          icon: Icons.arrow_upward_rounded,
                                          tooltip: '发送',
                                          filled: true,
                                          onPressed: () {
                                            _closePlus();
                                            widget.onSend();
                                          },
                                        ),
                                ],
                              ),
                            ),
                          ],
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

  void onSendViaWidget() {
    _closePlus();
    widget.onSend();
  }
}
