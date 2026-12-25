import 'dart:async';

import 'package:app/data/images/image_picker_service.dart';
import 'package:app/l10n/app_localizations.dart';
import 'package:app/domain/session_state.dart';
import 'package:app/ui/chat/attachment/states/attachment_state.dart';
import 'package:app/ui/chat/attachment/viewmodels/attachment_viewmodel.dart';
import 'package:app/ui/chat/voice/states/voice_input_state.dart';
import 'package:app/ui/chat/voice/viewmodels/voice_input_viewmodel.dart';
import 'package:app/ui/chat/voice/widgets/recording_strip.dart';
import 'package:app/ui/core/themes/themes.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

// InputBar — bottom message composer.
// - Disabled (grayed) when offline.
// - During streaming, empty composer shows Stop; typed text sends steering.
// - Plan/28 — quick actions (⚙) icon sits to the left of the attach
//   button and is visible only while the field is empty (so it never
//   competes with the send affordance).
// - Plan/29 — when [voice] is provided, the mic becomes hold-to-talk:
//   long-press starts recording (a WhatsApp-style RecordingStrip replaces
//   the row), slide left past the threshold cancels, release transcribes
//   and drops the text into the (empty) field for manual review/send. The
//   recognizer never auto-sends.

/// One-shot UI hint the composer asks the host page to surface (snackbar /
/// settings deep-link). Keeps InputBar free of `BuildContext`-bound effects.
enum VoiceHint {
  /// User tapped the mic instead of holding it.
  holdToTalk,

  /// Mic / speech permission was denied — guide to system Settings (#10).
  permissionDenied,
}

class InputBar extends StatefulWidget {
  final bool disabled; // offline or no peer
  final bool streaming; // show cancel instead of send

  /// Plan/117 — send-undo window in seconds. `0` sends immediately with
  /// no pending state / undo button; otherwise the draft stays local for
  /// this long before [_sendDraft] fires.
  final int sendUndoSeconds;
  final FutureOr<void> Function(String text) onSend;
  final VoidCallback? onCancel;
  final VoidCallback? onOpenQuickActions;
  final Future<void> Function()? onRetryLastFailure;
  final VoidCallback? onStartAudio;

  /// Pi-side queued follow-ups. Empty means no queued messages.
  final List<QueuedMsg> queuedMessages;
  final void Function(String text)? onSetQueued;
  final void Function(String id)? onClearQueued;

  /// Plan/29 — voice-input ViewModel. When null the mic falls back to the
  /// legacy [onStartAudio] tap (and existing tests pump InputBar without it).
  final VoiceInputViewModel? voice;

  /// Item 6 — plain composer insertion (e.g. `@path` from the file picker).
  /// Unlike [insertions] this appends the text verbatim, no quoting.
  final ValueNotifier<String?>? plainInsertions;

  /// Plan/29 — surfaces a [VoiceHint] to the host page for a snackbar /
  /// settings deep-link.
  final void Function(VoiceHint hint)? onVoiceHint;

  /// Plan/30 — image-attachment ViewModel (preview state + model vision).
  /// Null in tests / when attachments aren't wired.
  final AttachmentViewModel? attachment;

  /// Item 6 — @ session quick-switch: fired when the composer content is
  /// exactly "@" (cheap, unambiguous trigger — mid-text @ stays literal).
  /// The host opens the session picker and clears the char on cancel.
  final Future<void> Function()? onAtTrigger;

  /// Plan/30 — open the Camera/Gallery sheet. Null disables the attach
  /// button (offline/streaming); vision/has-image gating is internal.
  final VoidCallback? onOpenAttach;

  /// Plan/125 — seed the controller with the durable draft for this
  /// (epk, room). Empty (default) keeps the old "start blank" behavior.
  final String initialDraft;

  /// Plan/125 — persist the composer text as the user types. The host
  /// (ChatPage → ChatViewModel.saveDraft) writes Hive; an empty string
  /// deletes the key. Send-success clear also lands here, wiping the draft.
  final void Function(String text)? onDraftChange;

  /// Plan/126 — long-press quote lands here. Non-null text is appended
  /// as a markdown blockquote; the host clears the notifier after we
  /// consume it so a rebuild doesn't re-insert.
  final ValueListenable<String?>? insertions;

  const InputBar({
    super.key,
    required this.onSend,
    this.onAtTrigger,
    this.plainInsertions,
    this.onCancel,
    this.onOpenQuickActions,
    this.onRetryLastFailure,
    this.onStartAudio,
    this.queuedMessages = const [],
    this.onSetQueued,
    this.onClearQueued,
    this.voice,
    this.onVoiceHint,
    this.attachment,
    this.onOpenAttach,
    this.initialDraft = '',
    this.onDraftChange,
    this.insertions,
    this.disabled = false,
    this.streaming = false,
    this.sendUndoSeconds = 3,
  });

  @override
  State<InputBar> createState() => _InputBarState();
}

class _InputBarState extends State<InputBar> {
  /// How far left the press must slide to arm slide-to-cancel (logical px).
  static const double _cancelThreshold = 90;

  final _controller = TextEditingController();
  // Owns the field's focus so we can intercept hardware Enter on its OWN
  // node (the primary/leaf focus). An ancestor Focus runs too late: the
  // FocusManager dispatches leaf→root, so the field's multiline newline
  // handling would consume Enter before an ancestor ever sees it.
  late final FocusNode _focusNode = FocusNode(onKeyEvent: _onComposerKey);
  bool _empty = true;
  bool _submitting = false;
  Timer? _pendingSend;
  int _textRevision = 0;
  String _lastText = '';
  bool _cancelArmed = false;
  // True while the hold-to-talk gesture is active. Lets `_beginVoice` tell
  // whether the user is still holding once `startRecording` resolves — if not
  // (the permission prompt ended the hold), the recording is discarded.
  bool _holding = false;
  StreamSubscription<String>? _transcriptSub;

  @override
  void initState() {
    super.initState();
    // Plan/125 — seed BEFORE the change listener so restoring a draft does
    // not immediately write the same string back through onDraftChange.
    final seed = widget.initialDraft;
    if (seed.isNotEmpty) {
      _controller.text = seed;
      _controller.selection = TextSelection.collapsed(offset: seed.length);
      _empty = false;
      _lastText = seed;
    }
    _controller.addListener(_onTextChange);
    widget.insertions?.addListener(_onInsert);
    widget.plainInsertions?.addListener(_onPlainInsert);
    _subscribeTranscripts();
  }

  /// Item 6 — verbatim composer insertion (e.g. `@src/main.dart` from the
  /// @ file picker). Appends raw text, no quote prefix.
  void _onPlainInsert() {
    final text = widget.plainInsertions?.value;
    if (!mounted || text == null || text.isEmpty) return;
    final cur = _controller.text;
    final next = cur.isEmpty ? text : '$cur $text';
    _controller.text = next;
    _controller.selection = TextSelection.collapsed(offset: next.length);
  }

  /// Plan/126 — consume a long-press quote. Always append (never replace)
  /// so the user doesn't lose a half-typed prompt.
  void _onInsert() {
    final text = widget.insertions?.value;
    if (!mounted || text == null || text.isEmpty) return;
    final quoted = text.split('\n').map((l) => '> $l').join('\n');
    final cur = _controller.text;
    final next = cur.isEmpty ? '$quoted\n' : '$cur\n$quoted\n';
    _controller.text = next;
    _controller.selection = TextSelection.collapsed(offset: next.length);
  }

  @override
  void didUpdateWidget(InputBar old) {
    super.didUpdateWidget(old);
    if (!identical(old.voice, widget.voice)) {
      _transcriptSub?.cancel();
      _subscribeTranscripts();
    }
  }

  void _subscribeTranscripts() {
    _transcriptSub = widget.voice?.transcripts.listen(_onTranscript);
  }

  void _onTranscript(String text) {
    if (!mounted || text.isEmpty) return; // empty → no-op (#12)
    // The field is empty by construction (mic only shows when empty), so we
    // replace rather than concatenate (#non-objetivo: no merge).
    _controller.text = text;
    _controller.selection = TextSelection.collapsed(offset: text.length);
  }

  void _onTextChange() {
    final text = _controller.text;
    // Item 6 — "@" alone in the composer opens the session quick-switch.
    if (text == '@') {
      _lastText = text;
      unawaited(_fireAtTrigger());
      return;
    }
    if (text != _lastText) {
      _lastText = text;
      _textRevision++;
      // Plan/125 — every real edit (and the send-success clear) lands in the
      // durable store. Cheap string put; empty deletes the key.
      widget.onDraftChange?.call(text);
    }
    final next = text.isEmpty;
    if (next == _empty) return;
    setState(() {
      _empty = next;
    });
  }

  Future<void> _fireAtTrigger() async {
    try {
      await widget.onAtTrigger?.call();
      if (!mounted) return;
      // The picker handled it (switch) or was cancelled — either way the
      // lone "@" has no meaning in the composer; clear it.
      if (_controller.text == '@') _controller.clear();
    } catch (_) {
      if (mounted && _controller.text == '@') _controller.clear();
    }
  }

  @override
  void dispose() {
    _pendingSend?.cancel();
    _transcriptSub?.cancel();
    _controller.removeListener(_onTextChange);
    widget.insertions?.removeListener(_onInsert);
    widget.plainInsertions?.removeListener(_onPlainInsert);
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _submit() {
    if (_pendingSend != null || _submitting || widget.disabled) return;
    final text = _controller.text.trim();
    final attachment = widget.attachment;
    if (text.isEmpty && !(attachment?.hasImage ?? false)) return;
    final revision = _textRevision;
    final attachmentRevision = attachment?.attachmentRevision;
    final undoSeconds = widget.sendUndoSeconds;
    if (undoSeconds <= 0) {
      // Plan/117 — no undo window: send immediately, no pending state,
      // no undo button. Undo below only ever cancels a local Timer.
      unawaited(_sendDraft(text, revision));
      return;
    }
    setState(() {
      // Keep the draft intact until it's actually accepted. Undo only has
      // to cancel the timer; nothing has reached Pi or the local outbox yet.
      _pendingSend = Timer(Duration(seconds: undoSeconds), () {
        setState(() => _pendingSend = null);
        if (widget.disabled ||
            revision != _textRevision ||
            !identical(attachment, widget.attachment) ||
            attachmentRevision != attachment?.attachmentRevision) {
          return;
        }
        unawaited(_sendDraft(text, revision));
      });
    });
  }

  void _undoSend() {
    _pendingSend?.cancel();
    setState(() => _pendingSend = null);
  }

  Future<void> _sendDraft(String text, int revision) async {
    _submitting = true;
    try {
      await widget.onSend(text);
      if (mounted && revision == _textRevision) _controller.clear();
    } on DraftSendRejected {
      // The host reports the scoped local failure. Nothing was cleared.
    } finally {
      _submitting = false;
    }
  }

  void _editQueued(QueuedMsg item) {
    if (!item.editable) return;
    widget.onClearQueued?.call(item.id);
    _controller.text = item.text;
    _controller.selection = TextSelection.collapsed(offset: item.text.length);
    _focusNode.requestFocus();
  }

  /// Hardware-keyboard behaviour (iPad keyboard case, etc.): plain Enter
  /// SENDS, Shift+Enter inserts a newline. On a touch soft-keyboard the
  /// newline arrives via `performAction` (not a key event), so this never
  /// fires there — the field keeps growing and the user sends with the
  /// composer button, exactly as before.
  KeyEventResult _onComposerKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final isEnter =
        event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter;
    if (!isEnter) return KeyEventResult.ignored;
    if (_pendingSend != null) return KeyEventResult.handled;
    // TEMP diag (input multiline Enter): if this line never prints when you
    // press Enter on the emulator, Android is routing it through the IME and
    // NOT as a hardware key event — remove once the behaviour is confirmed.
    debugPrint(
      '[input.enter] shift=${HardwareKeyboard.instance.isShiftPressed} '
      'disabled=${widget.disabled} streaming=${widget.streaming}',
    );
    // Don't intercept while disabled, or mid-IME-composition (a CJK
    // candidate is confirmed with Enter, not sent) — let the field/IME deal.
    if (widget.disabled || !_controller.value.composing.isCollapsed) {
      return KeyEventResult.ignored;
    }
    if (HardwareKeyboard.instance.isShiftPressed) {
      // Shift+Enter → newline. Inserted explicitly (and consumed) so the
      // behaviour is identical on every platform instead of depending on
      // the framework's default multiline key handling.
      _insertNewlineAtCursor();
      return KeyEventResult.handled;
    }
    _submit();
    return KeyEventResult.handled;
  }

  /// Replaces the current selection (or inserts at the caret) with a newline
  /// and leaves the caret right after it.
  void _insertNewlineAtCursor() {
    final value = _controller.value;
    final sel = value.selection;
    if (!sel.isValid) {
      final text = '${value.text}\n';
      _controller.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
      return;
    }
    final text = '${sel.textBefore(value.text)}\n${sel.textAfter(value.text)}';
    _controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: sel.start + 1),
    );
  }

  // --- voice gesture ---------------------------------------------------------

  void _onVoiceStart() {
    setState(() {
      _holding = true;
      _cancelArmed = false;
    });
    unawaited(_beginVoice());
  }

  Future<void> _beginVoice() async {
    final voice = widget.voice;
    if (voice == null) return;
    await voice.startRecording();
    if (!mounted) return;
    // Bug fix: on first use the OS permission prompt steals the hold — the
    // finger lifts to tap "Allow", so the press ends BEFORE recording actually
    // begins (state isn't VoiceRecording yet, so the release no-ops). When
    // `startRecording` then resolves and starts, the composer was left stuck
    // "recording" with no finger down. If the gesture is already over by the
    // time we get here, discard that phantom recording.
    if (!_holding && voice.state is VoiceRecording) {
      await voice.cancel();
      if (!mounted) return;
    }
    final s = voice.state;
    if (s is VoiceUnavailable &&
        s.reason == VoiceUnavailableReason.permissionDenied) {
      widget.onVoiceHint?.call(VoiceHint.permissionDenied);
    }
  }

  void _onVoiceMove(LongPressMoveUpdateDetails details) {
    if (widget.voice?.state is! VoiceRecording) return;
    final armed = details.offsetFromOrigin.dx < -_cancelThreshold;
    if (armed != _cancelArmed) setState(() => _cancelArmed = armed);
  }

  void _onVoiceEnd() {
    final voice = widget.voice;
    final armed = _cancelArmed;
    setState(() {
      _holding = false;
      _cancelArmed = false;
    });
    if (voice == null || voice.state is! VoiceRecording) return;
    if (armed) {
      unawaited(voice.cancel());
    } else {
      // Transcript arrives via voice.transcripts → _onTranscript, the same
      // path the 60s cap uses — release never populates the field directly.
      unawaited(voice.stopAndTranscribe());
    }
  }

  void _onVoiceTap() => widget.onVoiceHint?.call(VoiceHint.holdToTalk);

  @override
  Widget build(BuildContext context) {
    final listenables = <Listenable>[
      if (widget.voice != null) widget.voice!,
      if (widget.attachment != null) widget.attachment!,
    ];
    if (listenables.isEmpty) return _composer(context);
    // Rebuild on every voice/attachment emit (tick / level / availability /
    // pick) so the strip + preview animate even when no ancestor watches them.
    return ListenableBuilder(
      listenable: Listenable.merge(listenables),
      builder: (context, _) => _composer(context),
    );
  }

  bool get _canRetry =>
      widget.onRetryLastFailure != null &&
      !widget.disabled &&
      !widget.streaming &&
      _controller.text.isEmpty &&
      _controller.value.composing.isCollapsed &&
      !_holding &&
      widget.queuedMessages.isEmpty &&
      widget.attachment?.state is! AttachmentAttached &&
      widget.attachment?.state is! AttachmentPicking &&
      widget.voice?.state is! VoiceRecording &&
      widget.voice?.state is! VoiceTranscribing;

  Future<void> _retry() async {
    if (_canRetry) await widget.onRetryLastFailure!();
  }

  Widget _composer(BuildContext context) {
    final colors = context.colors;
    final l10n = AppLocalizations.of(context)!;
    final voiceState = widget.voice?.state;
    final attachState = widget.attachment?.state;
    final canInteract = !widget.disabled;
    final pendingSend = _pendingSend != null;
    final hasQuickActions = widget.onOpenQuickActions != null;
    final recording = voiceState is VoiceRecording;
    final transcribing = voiceState is VoiceTranscribing;
    final showStrip = recording || transcribing;
    final voiceUnsupported =
        voiceState is VoiceUnavailable &&
        voiceState.reason == VoiceUnavailableReason.unsupported;

    // Plan/30 — attachment.
    final hasImage = attachState is AttachmentAttached;
    final visionBlocked = attachState?.attachBlockedByVision ?? false;
    final hasContent = !_empty || hasImage;
    final attachEnabled =
        widget.onOpenAttach != null &&
        canInteract &&
        !pendingSend &&
        !widget.streaming &&
        !showStrip &&
        !visionBlocked &&
        !hasImage;

    final showQuickActions =
        _empty &&
        !hasImage &&
        canInteract &&
        !widget.streaming &&
        !showStrip &&
        hasQuickActions;

    // During a working turn with typed content, the main action sends steering;
    // keep a compact Stop affordance beside it so cancellation remains reachable.
    final showInlineStop =
        widget.streaming &&
        hasContent &&
        canInteract &&
        !showStrip &&
        widget.onCancel != null;

    final showRetry = _canRetry;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 2, 14, 2),
      decoration: BoxDecoration(
        color: colors.bg,
        border: Border(top: BorderSide(color: colors.border)),
      ),
      child: Stack(
        children: [
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (hasImage)
                _AttachmentPreview(
                  image: attachState.image,
                  onRemove: pendingSend ? null : widget.attachment!.removeImage,
                ),
              for (final item in widget.queuedMessages)
                _QueuedMessagePreview(
                  text: item.text,
                  editable: item.editable,
                  onTap: item.editable && !pendingSend
                      ? () => _editQueued(item)
                      : null,
                  onClear: item.editable
                      ? () => widget.onClearQueued?.call(item.id)
                      : null,
                ),
              if (pendingSend)
                Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          l10n.composerSending,
                          style: TextStyle(color: colors.text),
                        ),
                      ),
                    ),
                    TextButton(
                      key: const Key('input-bar-undo-send'),
                      style: TextButton.styleFrom(
                        foregroundColor: colors.accent,
                        minimumSize: const Size(48, 48),
                      ),
                      onPressed: _undoSend,
                      child: Text(l10n.composerUndoSend),
                    ),
                  ],
                ),
              Row(
                children: [
                  _QuickActionsButton(
                    show: showQuickActions,
                    onPressed: widget.onOpenQuickActions,
                  ),
                  _AttachButton(
                    enabled: attachEnabled,
                    onTap: widget.onOpenAttach,
                  ),
                  SizedBox(width: showRetry ? 4 : 10),
                  // Text field (doubles as the image caption when one is set).
                  Expanded(
                    child: TextField(
                      // Intercept hardware Enter on the field's OWN focus
                      // node (the primary/leaf): plain Enter sends,
                      // Shift+Enter newlines — see _onComposerKey. Must be
                      // the leaf, not an ancestor Focus, or the multiline
                      // newline handling consumes Enter first.
                      focusNode: _focusNode,
                      controller: _controller,
                      enabled: canInteract,
                      readOnly: pendingSend,
                      // Grow with the content: starts at one line, expands up
                      // to 6 then scrolls internally. On a touch soft-keyboard
                      // Enter inserts a newline; sending is via the composer
                      // button (hardware Enter sends — see _onComposerKey).
                      minLines: 1,
                      maxLines: 6,
                      keyboardType: TextInputType.multiline,
                      textInputAction: TextInputAction.newline,
                      style: TextStyle(
                        fontFamily: kMonoFamily,
                        fontSize: 13,
                        color: colors.text,
                      ),
                      cursorColor: colors.accent,
                      decoration: InputDecoration(
                        hintText: widget.disabled
                            ? l10n.offlineHint
                            : widget.streaming
                            ? l10n.steerHint
                            : hasImage
                            ? l10n.addCaptionHint
                            : l10n.sendMessageHint,
                        hintStyle: TextStyle(
                          color: colors.muted,
                          fontFamily: kMonoFamily,
                        ),
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: showRetry ? 8 : 14,
                          vertical: 10,
                        ),
                        filled: true,
                        fillColor: colors.inputFill,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(19),
                          borderSide: BorderSide(color: colors.border),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(19),
                          borderSide: BorderSide(color: colors.border),
                        ),
                        disabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(19),
                          borderSide: BorderSide(
                            color: colors.border.withValues(alpha: 0.5),
                          ),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(19),
                          borderSide: BorderSide(
                            color: colors.accent,
                            width: 1.2,
                          ),
                        ),
                      ),
                    ),
                  ),
                  // Keep this slot even when hidden so a mic hold survives
                  // the rebuild that removes Retry.
                  if (showRetry)
                    Tooltip(
                      message: l10n.qaResendFailed,
                      excludeFromSemantics: true,
                      child: SizedBox.square(
                        dimension: 48,
                        child: IconButton(
                          key: const Key('composer-resend'),
                          icon: Icon(
                            Icons.replay,
                            size: 18,
                            color: colors.muted2,
                            semanticLabel: l10n.qaResendFailed,
                          ),
                          onPressed: _retry,
                        ),
                      ),
                    )
                  else
                    // Reuse the gaps beside Send for the larger Stop target,
                    // preserving the text field's width while steering.
                    SizedBox(width: showInlineStop ? 4 : 10),
                  _ComposerActionButton(
                    streaming: widget.streaming,
                    hasContent: hasContent,
                    disabled: widget.disabled || pendingSend,
                    onSendText: _submit,
                    onCancel: widget.onCancel,
                    onStartAudio: widget.onStartAudio,
                    voiceEnabled: widget.voice != null,
                    voiceUnsupported: voiceUnsupported,
                    onVoiceLongPressStart: _onVoiceStart,
                    onVoiceLongPressMoveUpdate: _onVoiceMove,
                    onVoiceLongPressEnd: _onVoiceEnd,
                    onVoiceTap: _onVoiceTap,
                  ),
                  if (showInlineStop) ...[
                    const SizedBox(width: 4),
                    _StopButton(
                      buttonKey: const Key('input-bar-inline-stop'),
                      onPressed: widget.onCancel,
                    ),
                  ],
                ],
              ),
            ],
          ),
          // Recording strip — overlays the row (decision #11) while the mic's
          // GestureDetector stays mounted underneath so the same long-press
          // keeps feeding move/end events across the swap. IgnorePointer so
          // the overlay never steals the in-flight gesture.
          if (showStrip)
            Positioned.fill(
              child: IgnorePointer(
                child: ColoredBox(
                  color: colors.bg,
                  child: Center(
                    child: recording
                        ? RecordingStrip(
                            level: voiceState.level,
                            elapsed: voiceState.elapsed,
                            maxDuration:
                                widget.voice?.maxDuration ??
                                const Duration(seconds: 60),
                            cancelArmed: _cancelArmed,
                          )
                        : const _TranscribingStrip(),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Shows the message committed for auto-send after the current turn ends.
/// Tapping pulls it back into the composer for edit and cancels the pending
/// auto-send; X drops it.
class _QueuedMessagePreview extends StatelessWidget {
  const _QueuedMessagePreview({
    required this.text,
    required this.editable,
    this.onTap,
    this.onClear,
  });

  final String text;
  final bool editable;
  final VoidCallback? onTap;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.only(left: 4, right: 4, bottom: 10),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: const Key('input-bar-queued-preview'),
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(12, 9, 8, 9),
            decoration: BoxDecoration(
              color: colors.accent.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: colors.accent.withValues(alpha: 0.35)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(
                    LucideIcons.messageCircle,
                    size: 15,
                    color: colors.accent,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        editable ? 'Queued. Tap to edit.' : 'Queued follow-up.',
                        style: TextStyle(
                          color: colors.accent,
                          fontFamily: kMonoFamily,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        text,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: colors.text,
                          fontFamily: kMonoFamily,
                          fontSize: 12,
                          height: 1.25,
                        ),
                      ),
                    ],
                  ),
                ),
                if (onClear != null) ...[
                  const SizedBox(width: 6),
                  SizedBox(
                    width: 28,
                    height: 28,
                    child: IconButton(
                      key: const Key('input-bar-clear-queued'),
                      tooltip: 'Clear queued message',
                      padding: EdgeInsets.zero,
                      iconSize: 16,
                      splashRadius: 16,
                      onPressed: onClear,
                      icon: Icon(LucideIcons.x, color: colors.muted2),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Widget _composerActionFace(
  BuildContext context, {
  required bool enabled,
  required Widget child,
}) {
  final colors = context.colors;
  return AnimatedContainer(
    duration: const Duration(milliseconds: 200),
    width: 38,
    height: 38,
    decoration: BoxDecoration(
      color: enabled ? colors.accent : colors.muted.withValues(alpha: 0.3),
      borderRadius: BorderRadius.circular(19),
      boxShadow: enabled
          ? [
              BoxShadow(
                color: colors.accent.withValues(alpha: 0.33),
                blurRadius: 16,
              ),
            ]
          : null,
    ),
    child: child,
  );
}

class _StopButton extends StatelessWidget {
  const _StopButton({
    required this.buttonKey,
    required this.onPressed,
    this.primary = false,
  });

  final Key buttonKey;
  final VoidCallback? onPressed;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final label = AppLocalizations.of(context)!.stopResponse;
    final icon = Icon(LucideIcons.square600, size: 18, semanticLabel: label);
    return Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: IconButton(
        key: buttonKey,
        onPressed: onPressed,
        style: IconButton.styleFrom(
          foregroundColor: primary ? colors.onAccent : colors.text,
          disabledForegroundColor: colors.muted,
          minimumSize: const Size.square(48),
          padding: EdgeInsets.zero,
          visualDensity: VisualDensity.standard,
          alignment: primary ? Alignment.centerRight : Alignment.center,
        ),
        icon: primary
            ? _composerActionFace(
                context,
                enabled: onPressed != null,
                child: Center(child: icon),
              )
            : icon,
      ),
    );
  }
}

/// Plan/30 — the attach (paperclip) button. Always visible; greyed + inert
/// when [enabled] is false (offline/streaming, a text-only model #9, or an
/// image is already attached).
class _AttachButton extends StatelessWidget {
  const _AttachButton({required this.enabled, required this.onTap});

  final bool enabled;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 32,
      height: 32,
      child: IconButton(
        key: const Key('input-bar-attach'),
        padding: EdgeInsets.zero,
        iconSize: 18,
        splashRadius: 18,
        tooltip: 'Attach image',
        icon: Icon(
          LucideIcons.paperclip,
          color: enabled
              ? context.colors.muted2
              : context.colors.muted.withValues(alpha: 0.35),
        ),
        onPressed: enabled ? onTap : null,
      ),
    );
  }
}

/// Plan/30 — the composer image preview: a rounded thumbnail with an "X" to
/// discard before sending (decision #4).
class _AttachmentPreview extends StatelessWidget {
  const _AttachmentPreview({required this.image, required this.onRemove});

  final PickedImage image;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    return Padding(
      key: const Key('attach-preview'),
      padding: const EdgeInsets.only(left: 4, bottom: 10),
      child: SizedBox(
        width: 84,
        height: 84,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Image.memory(
                image.bytes,
                width: 72,
                height: 72,
                fit: BoxFit.cover,
                gaplessPlayback: true,
              ),
            ),
            if (onRemove != null)
              Positioned(
                top: -4,
                right: 8,
                child: GestureDetector(
                  key: const Key('attach-remove'),
                  onTap: onRemove,
                  child: Container(
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.75),
                      shape: BoxShape.circle,
                      border: Border.all(color: context.colors.border),
                    ),
                    padding: const EdgeInsets.all(3),
                    child: Icon(
                      LucideIcons.x,
                      size: 13,
                      color: context.colors.text,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _TranscribingStrip extends StatelessWidget {
  const _TranscribingStrip();

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Row(
      key: const Key('transcribing-strip'),
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        SizedBox(
          width: 13,
          height: 13,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: colors.accent,
          ),
        ),
        const SizedBox(width: 10),
        Text(
          'transcribing…',
          style: TextStyle(
            fontFamily: kMonoFamily,
            fontSize: 12,
            color: colors.muted2,
          ),
        ),
      ],
    );
  }
}

class _QuickActionsButton extends StatefulWidget {
  const _QuickActionsButton({required this.show, required this.onPressed});

  final bool show;
  final VoidCallback? onPressed;

  @override
  State<_QuickActionsButton> createState() => _QuickActionsButtonState();
}

class _QuickActionsButtonState extends State<_QuickActionsButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _sizeFactor;
  late final Animation<double> _fade;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 320),
      value: widget.show ? 1.0 : 0.0,
    );
    // Timeline (forward = appear): first grow [0.0–0.5], then fade in [0.5–1.0].
    // On reverse (disappear) the order flips → fade out first, then shrink.
    _sizeFactor = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.0, 0.5, curve: Curves.easeInOut),
    );
    _fade = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.5, 1.0, curve: Curves.easeInOut),
    );
  }

  @override
  void didUpdateWidget(covariant _QuickActionsButton old) {
    super.didUpdateWidget(old);
    if (widget.show == old.show) return;
    if (widget.show) {
      _controller.forward();
    } else {
      _controller.reverse();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizeTransition(
      sizeFactor: _sizeFactor,
      axis: Axis.horizontal,
      // -1.0 = start (centerLeft) — `alignment:` only exists on Flutter
      // ≥3.44 and breaks the 3.41 CI toolchain; drop the ignore once CI
      // moves to ≥3.44.
      // ignore: deprecated_member_use
      axisAlignment: -1.0,
      child: FadeTransition(
        opacity: _fade,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 32,
              height: 32,
              child: IconButton(
                key: const Key('input-bar-quick-actions'),
                padding: EdgeInsets.zero,
                iconSize: 18,
                splashRadius: 18,
                tooltip: 'Quick actions',
                icon: Icon(
                  LucideIcons.slidersHorizontal,
                  color: context.colors.muted,
                ),
                onPressed: widget.onPressed,
              ),
            ),
            const SizedBox(width: 6),
          ],
        ),
      ),
    );
  }
}

enum _ComposerMode { sendAudio, sendText }

class _ComposerActionButton extends StatelessWidget {
  const _ComposerActionButton({
    required this.streaming,
    required this.hasContent,
    required this.disabled,
    required this.onSendText,
    required this.onCancel,
    required this.onStartAudio,
    required this.voiceEnabled,
    required this.voiceUnsupported,
    required this.onVoiceLongPressStart,
    required this.onVoiceLongPressMoveUpdate,
    required this.onVoiceLongPressEnd,
    required this.onVoiceTap,
  });

  final bool streaming;

  /// Text typed OR an image attached → the button is "send" (decision #6).
  final bool hasContent;
  final bool disabled;
  final VoidCallback onSendText;
  final VoidCallback? onCancel;
  final VoidCallback? onStartAudio;

  // Plan/29 voice wiring.
  final bool voiceEnabled;
  final bool voiceUnsupported;
  final VoidCallback onVoiceLongPressStart;
  final void Function(LongPressMoveUpdateDetails) onVoiceLongPressMoveUpdate;
  final VoidCallback onVoiceLongPressEnd;
  final VoidCallback onVoiceTap;

  _ComposerMode get _mode =>
      hasContent || (!voiceEnabled && onStartAudio == null)
      ? _ComposerMode.sendText
      : _ComposerMode.sendAudio;

  IconData get _icon {
    switch (_mode) {
      case _ComposerMode.sendText:
        return LucideIcons.send600;
      case _ComposerMode.sendAudio:
        return LucideIcons.mic600;
    }
  }

  VoidCallback? _resolveTap() {
    switch (_mode) {
      case _ComposerMode.sendText:
        return disabled || !hasContent ? null : onSendText;
      case _ComposerMode.sendAudio:
        return disabled ? null : onStartAudio;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (streaming && !hasContent) {
      return _StopButton(
        buttonKey: const Key('input-bar-action'),
        onPressed: disabled ? null : onCancel,
        primary: true,
      );
    }

    // Decision #9 edge — no on-device recognition anywhere: hide the mic so
    // the empty field shows just the attach placeholder (dictate via keyboard).
    if (_mode == _ComposerMode.sendAudio && voiceUnsupported) {
      return const SizedBox.shrink();
    }

    // Hold-to-talk mic (decision #4): long-press records, slide cancels,
    // release transcribes. A plain tap surfaces the "hold to talk" hint.
    if (_mode == _ComposerMode.sendAudio && voiceEnabled) {
      return GestureDetector(
        onTap: disabled ? null : onVoiceTap,
        onLongPressStart: disabled ? null : (_) => onVoiceLongPressStart(),
        onLongPressMoveUpdate: disabled ? null : onVoiceLongPressMoveUpdate,
        onLongPressEnd: disabled ? null : (_) => onVoiceLongPressEnd(),
        child: _button(context),
      );
    }

    return GestureDetector(
      key: const Key('input-bar-action'),
      onTap: _resolveTap(),
      child: _button(context),
    );
  }

  Widget _button(BuildContext context) {
    final colors = context.colors;
    final visualEnabled =
        !disabled && (hasContent || _mode == _ComposerMode.sendAudio);
    return _composerActionFace(
      context,
      enabled: visualEnabled,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 180),
        transitionBuilder: (child, anim) => FadeTransition(
          opacity: anim,
          child: ScaleTransition(scale: anim, child: child),
        ),
        child: Icon(
          _icon,
          key: ValueKey(_mode),
          color: visualEnabled ? colors.onAccent : colors.muted,
          size: 20,
        ),
      ),
    );
  }
}
