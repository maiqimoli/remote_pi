import 'dart:async' show unawaited;

import 'package:app/config/dependencies.dart';
import 'package:app/data/preferences/preferences.dart';
import 'package:app/data/transport/connection_manager.dart';
import 'package:app/data/preferences/task_dismissal_store.dart';
import 'package:app/data/transport/relay_config.dart'
    show defaultRelayLabel, relayShortLabel;
import 'package:app/domain/session_state.dart';
import 'package:app/l10n/app_localizations.dart';
import 'package:app/pairing/storage.dart';
import 'package:app/protocol/protocol.dart';
import 'package:app/ui/core/themes/themes.dart';
import 'package:app/ui/chat/quick_actions/widgets/model_picker_sheet.dart';
import 'package:app/ui/chat/quick_actions/widgets/quick_actions_sheet.dart';
import 'package:app/ui/chat/attachment/states/attachment_state.dart';
import 'package:app/ui/chat/attachment/viewmodels/attachment_viewmodel.dart';
import 'package:app/ui/chat/states/chat_state.dart';
import 'package:app/ui/chat/viewmodels/chat_viewmodel.dart';
import 'package:app/ui/chat/widgets/attach_sheet.dart';
import 'package:app/ui/chat/widgets/input_bar.dart';
import 'package:app/ui/chat/widgets/message_bubble.dart';
import 'package:app/ui/chat/widgets/streaming_bubble.dart';
import 'package:app/ui/chat/widgets/task_progress_panel.dart';
import 'package:app/ui/chat/widgets/tool_request_card.dart';
import 'package:app/ui/chat/widgets/extension_ui_sheet.dart';
import 'package:app/ui/chat/widgets/forward_sheet.dart';
import 'package:app/ui/settings/settings_sheet.dart' show showRelaySwitchSheet;
import 'package:app_settings/app_settings.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

class ChatPage extends StatelessWidget {
  /// Plan/24-fix-title: optional title hint passed via `go_router`
  /// `extra` from the Home tile. Used as the peer-label fallback in
  /// the AppBar so the user sees the right name *immediately* on
  /// navigation, instead of "—" / "Remote Pi" until the PeerRecord
  /// is loaded by the ViewModel and the first `room_meta_updated`
  /// arrives.
  final String? initialTitle;

  /// Paired-device hint for the header tooltip before the PeerRecord loads.
  final String? initialDevice;

  /// Plan/32g — the live state of the tile Home tapped (its green dot). Seeds
  /// the AppBar status dot so it doesn't flash "reconnecting" before the VM
  /// reads the real runtime. Superseded by the live signal once it resolves
  /// ([ChatViewModel.connectionResolved]).
  final bool initialOnline;

  /// Plan/tablet — `false` when the chat is embedded as the tablet's
  /// detail pane (no navigation stack to pop back to). Hides the back
  /// arrow; defaults to `true` for the phone full-screen route.
  final bool showBack;

  const ChatPage({
    super.key,
    this.initialTitle,
    this.initialDevice,
    this.initialOnline = false,
    this.showBack = true,
  });

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<ChatViewModel>();
    final state = vm.state;

    // A local write warning must not follow the user into another chat.
    final scaffold = ScaffoldMessenger(
      key: ValueKey(vm),
      child: Scaffold(
        backgroundColor: context.colors.bg,
        body: SafeArea(
          child: Column(
            children: [
              ValueListenableBuilder(
                key: const ValueKey('task-progress'),
                valueListenable: vm.taskProgress,
                builder: (context, progress, _) {
                  final owned =
                      state is ChatReady &&
                      progress != null &&
                      vm.ownsTaskProgress(progress);
                  return TaskProgressPanel(
                    roomKey: owned ? (progress.peer, progress.room) : null,
                    runs: owned ? progress.runs : const [],
                    disconnected: owned && progress.disconnected,
                    store: context.read<TaskDismissalStore?>(),
                    clearUndoSeconds: context.select<Preferences, int>(
                      (prefs) => prefs.taskClearUndoSeconds,
                    ),
                    layoutBuilder: (context, panel, hiddenTasks) => Column(
                      children: [
                        _buildTopBar(
                          context,
                          state,
                          hiddenTasks: hiddenTasks == null
                              ? null
                              : (
                                  count: hiddenTasks.count,
                                  expanded: hiddenTasks.expanded,
                                  onPressed: () {
                                    final current = vm.taskProgress.value;
                                    if (vm.state is ChatReady &&
                                        current != null &&
                                        vm.ownsTaskProgress(current) &&
                                        current.peer == progress?.peer &&
                                        current.room == progress?.room) {
                                      hiddenTasks.onPressed();
                                    }
                                  },
                                ),
                        ),
                        // Pairing revocation is the only banner kept: other
                        // connection states are shown in the top bar.
                        if (state is ChatReady && state.pairingRevoked)
                          _RevokedBanner(onRePair: () => context.go('/pair')),
                        panel,
                      ],
                    ),
                  );
                },
              ),
              Expanded(child: _buildBody(context, state, vm)),
              Builder(builder: (context) => _buildInput(context, state, vm)),
            ],
          ),
        ),
      ),
    );

    // Plan/57 — an interactive extension_ui_request (ask_user via pi-ask)
    // renders as a full-screen modal layered ABOVE the Scaffold. Purely
    // reactive: the overlay leaves the tree when the pending request clears
    // (completed dismiss) — no route lifecycle to manage. `error` carries a
    // submit-result rejection so the modal can offer a retry instead of a dead
    // end.
    final ready = state is ChatReady ? state : null;
    final uiRequest = ready?.pendingUiRequest;
    if (uiRequest == null) return scaffold;
    return Stack(
      children: [
        scaffold,
        Positioned.fill(
          // Keyed by request id: a new flow must get a fresh State — question
          // ids repeat across flows (e.g. "goal"), so reusing the State would
          // leak old selections/custom text into the new modal.
          child: ExtensionUiSheet(
            key: ValueKey(uiRequest.id),
            request: uiRequest,
            error: ready?.pendingUiError,
            onRespond: vm.respondExtensionUi,
          ),
        ),
      ],
    );
  }

  Widget _buildTopBar(
    BuildContext context,
    ChatState state, {
    required ({int count, bool expanded, VoidCallback onPressed})? hiddenTasks,
  }) {
    final colors = context.colors;
    final l10n = AppLocalizations.of(context)!;
    final vm = context.watch<ChatViewModel>();
    final room = vm.activeRoom;
    final roomName = _roomDisplayName(room, state, initialTitle);
    final peer = vm.activePeer;
    final owner = peer == null && initialDevice == null
        ? null
        : _peerDisplayName(peer, initialDevice);
    final model = room?.model;
    final relaySwitcher = vm.relaySwitcher;
    final relayUrl = relaySwitcher.currentUrl;
    // The picker and fallback both write Preferences; listen to that same
    // source even when the chat's connection status does not change.
    final relayHistory = context.watch<Preferences>().relayHistory;
    final defaultLabel = defaultRelayLabel(relayUrl);
    final relayLabel =
        relayHistory
            .where((entry) => entry.url == relayUrl)
            .firstOrNull
            ?.label ??
        defaultLabel;
    // One shorthand per line (L / N / N6 / T), the same as Home — it follows
    // the selected preset; custom relays keep their own label.
    final relayText = relayShortLabel(relayUrl, relayLabel);
    final relayDescription = '${l10n.sectionRelay}: $relayLabel · $relayUrl';

    // Trust the Home hint until the live room signal resolves. Preserve the
    // priority of working > relay reconnecting > peer online/offline.
    final resolved = vm.connectionResolved;
    final isOnline = resolved ? vm.isRoomLive : initialOnline;
    final isReconnecting = resolved && state is ChatReady && state.isOffline;
    final (statusColor, statusLabel) = vm.isWorking
        ? (colors.working, l10n.statusWorking)
        : isReconnecting
        ? (colors.warning, l10n.statusReconnecting)
        : isOnline
        ? (colors.success, l10n.statusOnline)
        : (colors.muted, l10n.statusOfflinePill);

    final headerActionStyle = IconButton.styleFrom(
      minimumSize: const Size.square(48),
    );

    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      color: colors.bg,
      foregroundDecoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: colors.border)),
      ),
      child: Row(
        children: [
          if (showBack)
            IconButton(
              style: headerActionStyle,
              icon: Icon(LucideIcons.chevronLeft, size: 18, color: colors.text),
              tooltip: l10n.backTooltip,
              onPressed: () =>
                  context.canPop() ? context.pop() : context.go('/home'),
            )
          else
            const SizedBox(width: 12),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final dense = constraints.maxWidth < 100;
                final gap = dense ? 2.0 : 8.0;
                // Leave space for the independent title, status and model.
                final relayMaxWidth = (constraints.maxWidth / 3).clamp(
                  24.0,
                  72.0,
                );
                return Row(
                  children: [
                    Flexible(
                      flex: 4,
                      child: Tooltip(
                        message: owner == null
                            ? roomName
                            : '$roomName · $owner',
                        child: Text(
                          roomName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: kMonoFamily,
                            fontSize: 13,
                            color: colors.text,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ),
                    SizedBox(width: gap),
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: statusColor,
                      ),
                    ),
                    SizedBox(width: dense ? 2 : 4),
                    Flexible(
                      flex: 3,
                      child: Tooltip(
                        message: statusLabel,
                        excludeFromSemantics: true,
                        child: Text(
                          statusLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.typo.monoSmall.copyWith(
                            color: statusColor,
                          ),
                        ),
                      ),
                    ),
                    SizedBox(width: gap),
                    ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: relayMaxWidth),
                      child: Tooltip(
                        message: relayDescription,
                        excludeFromSemantics: true,
                        child: TextButton(
                          key: const Key('chat-current-relay'),
                          style: TextButton.styleFrom(
                            minimumSize: const Size(24, 48),
                            padding: EdgeInsets.symmetric(
                              horizontal: dense ? 1 : 4,
                            ),
                            visualDensity: VisualDensity.standard,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            foregroundColor: colors.accent,
                            textStyle: context.typo.monoSmall,
                          ),
                          onPressed: () =>
                              showRelaySwitchSheet(context, relaySwitcher),
                          child: Text(
                            relayText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            semanticsLabel: relayDescription,
                          ),
                        ),
                      ),
                    ),
                    if (model != null && model.isNotEmpty) ...[
                      SizedBox(width: gap),
                      Flexible(
                        flex: 4,
                        child: Tooltip(
                          message: model,
                          excludeFromSemantics: true,
                          // Plan/126 — tap the model to switch it. A plain
                          // GestureDetector keeps the exact AppBar layout the
                          // truncation tests pin (a TextButton shrinks it to 0).
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => unawaited(showModelPickerSheet(context)),
                            child: Text(
                              model,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.typo.monoSmall.copyWith(
                                color: colors.accent,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                );
              },
            ),
          ),
          if (hiddenTasks != null)
            IconButton(
              style: headerActionStyle.copyWith(
                padding: const WidgetStatePropertyAll(EdgeInsets.zero),
              ),
              icon: ExcludeSemantics(
                child: SizedBox.square(
                  dimension: 48,
                  child: Center(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      // Keep the count to the physical right in RTL.
                      textDirection: TextDirection.ltr,
                      children: [
                        Icon(
                          Icons.visibility_outlined,
                          size: 18,
                          color: colors.muted2,
                        ),
                        const SizedBox(width: 1),
                        ConstrainedBox(
                          constraints: const BoxConstraints(
                            maxWidth: 24,
                            maxHeight: 12,
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.topLeft,
                            child: Text(
                              '${hiddenTasks.count}',
                              maxLines: 1,
                              style: context.typo.monoSmall.copyWith(
                                color: colors.accent,
                                height: 1,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              tooltip: hiddenTasks.expanded
                  ? l10n.taskProgressHideHidden(hiddenTasks.count)
                  : l10n.taskProgressShowHidden(hiddenTasks.count),
              onPressed: hiddenTasks.onPressed,
            ),
          if (state is ChatReady && state.historyTruncated)
            const _HistoryTruncationButton(),
          // Keep the info entry visible while the PeerRecord loads.
          IconButton(
            style: headerActionStyle,
            icon: Icon(LucideIcons.info, size: 18, color: colors.muted2),
            tooltip: l10n.sessionInfoTitle,
            onPressed: () {
              final p = vm.activePeer;
              if (p != null) {
                _showSessionInfo(context, p, vm.activeRoom, roomName);
              }
            },
          ),
        ],
      ),
    );
  }

  /// Session details dialog — surfaced from the AppBar info action.
  /// Shows the human name, the Pi-side path (cwd), the owning device,
  /// plus model/room/paired-date when known.
  static Future<void> _showSessionInfo(
    BuildContext context,
    PeerRecord peer,
    RoomInfo? room,
    String name,
  ) {
    final owner = (peer.nickname?.isNotEmpty ?? false)
        ? peer.nickname!
        : peer.sessionName.isNotEmpty
        ? peer.sessionName
        : peer.remoteEpk.substring(0, 8);
    final model = room?.model;
    final paired = peer.pairedAt.contains('T')
        ? peer.pairedAt.split('T').first
        : peer.pairedAt;
    return showDialog<void>(
      context: context,
      builder: (dCtx) {
        final colors = dCtx.colors;
        return AlertDialog(
          scrollable: true,
          backgroundColor: colors.bg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(color: colors.border),
          ),
          title: Text(
            AppLocalizations.of(dCtx)!.sessionInfoTitle,
            style: TextStyle(
              fontFamily: kMonoFamily,
              fontSize: 15,
              color: colors.text,
            ),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _InfoRow(label: AppLocalizations.of(dCtx)!.infoName, value: name),
              _InfoRow(
                label: AppLocalizations.of(dCtx)!.infoPath,
                value: room?.cwd ?? '—',
              ),
              _InfoRow(
                label: AppLocalizations.of(dCtx)!.infoOwner,
                value: owner,
              ),
              if (model != null && model.isNotEmpty)
                _InfoRow(
                  label: AppLocalizations.of(dCtx)!.infoModel,
                  value: model,
                ),
              _InfoRow(
                label: AppLocalizations.of(dCtx)!.infoRoom,
                value: room?.roomId ?? '—',
              ),
              _InfoRow(
                label: AppLocalizations.of(dCtx)!.infoPaired,
                value: paired,
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dCtx).pop(),
              child: Text(
                'Close',
                style: TextStyle(fontFamily: kMonoFamily, color: colors.accent),
              ),
            ),
          ],
        );
      },
    );
  }

  static String _roomDisplayName(
    RoomInfo? room,
    ChatState state,
    String? initialTitle,
  ) {
    if (room != null) {
      if (room.name != null && room.name!.isNotEmpty) return room.name!;
      final cwd = room.cwd;
      if (cwd != null && cwd.isNotEmpty) {
        final segs = cwd.split('/').where((s) => s.isNotEmpty).toList();
        if (segs.isNotEmpty) return segs.last;
      }
    }
    if (state is ChatReady && state.messages.isNotEmpty) {
      return _inferSessionName(state.messages);
    }
    // Plan/24-fix-title: Home knows the peer label before /chat
    // mounts; use it instead of the generic 'Remote Pi' placeholder
    // while we wait for the first room_meta_updated to populate
    // `room.name`.
    if (initialTitle != null && initialTitle.isNotEmpty) return initialTitle;
    return 'QH Dev';
  }

  static String _peerDisplayName(PeerRecord? peer, String? fallback) {
    if (peer == null) {
      // Plan/32g: while the ViewModel hasn't loaded the PeerRecord yet, fall
      // back to the device label Home passed (initialDevice) — same value the
      // PeerRecord resolves to, so no flicker on load.
      if (fallback != null && fallback.isNotEmpty) return fallback;
      return '—';
    }
    if (peer.nickname != null && peer.nickname!.isNotEmpty) {
      return peer.nickname!;
    }
    if (peer.sessionName.isNotEmpty) return peer.sessionName;
    return peer.remoteEpk.substring(0, 8);
  }

  Widget _buildBody(BuildContext context, ChatState state, ChatViewModel vm) {
    final hideToolCalls = context.watch<Preferences>().hideToolCalls;
    return switch (state) {
      // Edge case: opened /chat without a peer (e.g. peer revoked while
      // user was here). The chat is not the place to pair — render
      // a minimal empty state without an action. User navigates back
      // and uses Home / Settings → pairing.
      ChatNoPeer() => const _EmptyState(
        icon: LucideIcons.messageCircle,
        message: 'No active device',
      ),
      ChatConnecting() => const _EmptyState(
        icon: LucideIcons.refreshCw,
        message: 'Connecting…',
      ),
      ChatFatalError(:final message) => _EmptyState(
        icon: LucideIcons.circleAlert,
        message: message,
        actionLabel: 'Re-pair',
        onAction: () => context.go('/pair'),
      ),
      ChatReady(
        :final messages,
        :final streaming,
        :final currentProviderFailureId,
        :final historyReady,
      ) =>
        () {
          // Waiting for tokens is a header state, not a message or separator.
          final isWorking = vm.isWorking;
          final visibleStream =
              streaming != null &&
                  (streaming.buffer.isNotEmpty || streaming.thinking.isNotEmpty)
              ? streaming
              : null;
          final peer = vm.activePeer;
          return _MessageList(
            key: ValueKey((peer?.remoteEpk, peer?.roomId)),
            messages: messages,
            historyReady: historyReady,
            hideToolCalls: hideToolCalls,
            streaming: visibleStream,
            currentProviderFailureId: currentProviderFailureId,
            isWorking: isWorking,
            onDecide: vm.approveTool,
            onDeleteUserMsg: vm.deleteUserMessage,
            onRetry: (msg) => vm.retryLastFailure(msg),
            onForward: (msg) => _forwardMessage(context, vm, msg),
            onForwardText: (text) => _forwardText(context, vm, text),
          );
        }(),
    };
  }

  /// Item 5 — forward: pick a target session, switch the chat there and
  /// pre-fill its composer with the message text. Nothing auto-sends: the
  /// user reviews and presses send, so a wrong picker tap can't misfire
  /// a message to another device.
  Future<void> _forwardMessage(
    BuildContext context,
    ChatViewModel vm,
    ChatMessage message,
  ) async {
    // Only user/assistant rows carry forwardable prose; tool/system rows
    // (reasoning cards, compaction, failures) are skipped.
    final body = switch (message) {
      UserMsg(:final text) => text.trim(),
      AssistantMsg(:final text) => text.trim(),
      _ => '',
    };
    if (body.isEmpty) return;
    await _forwardText(context, vm, body);
  }

  Future<void> _forwardText(
    BuildContext context,
    ChatViewModel vm,
    String body,
  ) async {
    final target = await showForwardSheet(
      context,
      currentEpk: vm.activePeer?.remoteEpk,
      currentRoomId: vm.activeRoom?.roomId,
    );
    if (target == null || !context.mounted) return;
    await vm.switchSession(target.epk, target.roomId, draft: body);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(AppLocalizations.of(context)!.forwardPrefilled(target.title)),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  /// Item 6 — "@" in the composer opens the @ picker: switch session, or
  /// browse the Pi workspace and insert `@<relative path>` (the agent
  /// reads it as a file reference). Cancelling just clears the '@'.
  Future<void> _atQuickSwitch(BuildContext context, ChatViewModel vm) async {
    await showAtPickerSheet(
      context,
      injector.get<ConnectionManager>(),
      onPickSession: () async {
        final target = await showForwardSheet(
          context,
          currentEpk: vm.activePeer?.remoteEpk,
          currentRoomId: vm.activeRoom?.roomId,
        );
        if (target == null) return;
        await vm.switchSession(target.epk, target.roomId);
      },
      onPickFile: (rel) async {
        // Force re-notify when the same file is picked twice.
        vm.composerPlainInsert.value = null;
        vm.composerPlainInsert.value = '@$rel';
      },
    );
  }

  Widget _buildInput(BuildContext context, ChatState state, ChatViewModel vm) {
    final isReady = state is ChatReady;
    final isOffline = isReady && state.isOffline;
    final isRevoked = isReady && state.pairingRevoked;
    final isPeerOffline = isReady && state.peerOfflineReason != null;
    // Live relay-reported offline (no `bye`): Pi is just not reachable.
    final isPresenceOffline = isReady && state.peerPresence is PresenceOffline;
    // Plan/31 — the composer is locked + the send button becomes "stop" for
    // the WHOLE working turn (send/echo → agent_done), not just the narrow
    // token-streaming window. Driven by the broad working signal so it matches
    // the AppBar/Home "working" indicator.
    final isWorking = isReady && vm.isWorking;
    final cancelId = vm.cancelTargetId;
    // Quick actions need an open channel to dispatch — only offer the
    // entry point when the chat input itself is enabled. Hiding the
    // ⚙ button on offline avoids a tap that would just throw inside
    // the sheet.
    final actionsEnabled =
        isReady &&
        !isOffline &&
        !isRevoked &&
        !isPeerOffline &&
        !isPresenceOffline;

    final retry = vm.retryCandidate;
    final attachment = context.read<AttachmentViewModel>();
    // Plan/117 — send-undo window comes straight from Preferences; the
    // composer re-reads it per build so a settings change applies live.
    final sendUndoSeconds = context.select<Preferences, int>(
      (p) => p.sendUndoSeconds,
    );
    final peer = vm.activePeer;
    return InputBar(
      key: ValueKey((peer?.remoteEpk, peer?.roomId)),
      // Plan/125 — durable draft for this (epk, room). The ValueKey above
      // rebuilds the bar's State on a room switch so the other room's draft
      // is picked up on initState.
      initialDraft: vm.composerDraft,
      onDraftChange: vm.saveDraft,
      insertions: vm.composerInsert,
      plainInsertions: vm.composerPlainInsert,
      onRetryLastFailure: retry == null
          ? null
          : () => vm.retryLastFailure(retry),
      disabled:
          !isReady ||
          isOffline ||
          isRevoked ||
          isPeerOffline ||
          isPresenceOffline,
      streaming: isWorking,
      sendUndoSeconds: sendUndoSeconds,
      onCancel: cancelId != null ? () => vm.cancel(cancelId) : null,
      onOpenQuickActions: actionsEnabled
          ? () => showQuickActionsSheet(context)
          : null,
      onAtTrigger: isReady
          ? () => _atQuickSwitch(context, vm)
          : null,
      queuedMessages: isReady ? state.queuedMessages : const [],
      onSetQueued: vm.queueMessage,
      onClearQueued: vm.clearQueuedMessage,
      attachment: attachment,
      onOpenAttach: actionsEnabled
          ? () => _openAttach(context, attachment)
          : null,
      onSend: (text) async {
        final image = attachment.imageForSend;
        final attachmentRevision = attachment.attachmentRevision;
        try {
          await vm.sendMessage(text, image: image);
        } on DraftSendRejected catch (error) {
          if (error.localWriteFailed &&
              context.mounted &&
              vm.composerSelected) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  AppLocalizations.of(context)!.draftLocalWriteFailed,
                ),
              ),
            );
          }
          rethrow;
        }
        // Acceptance belongs to this widget's original draft, even if its
        // route lost selection while saving. Replacements have their own VM;
        // new picks made here have a different attachment revision.
        if (context.mounted &&
            image != null &&
            attachment.attachmentRevision == attachmentRevision) {
          attachment.removeImage();
        }
      },
    );
  }

  /// Open the Camera/Gallery sheet and drive the picker. Captures the
  /// messenger up front so a permission-denied hint can deep-link to Settings
  /// after the async pick.
  static Future<void> _openAttach(
    BuildContext context,
    AttachmentViewModel vm,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final source = await showAttachSheet(context);
    if (source == null) return;
    AttachHint? hint;
    final sub = vm.hints.listen((h) => hint = h);
    switch (source) {
      case AttachSource.camera:
        await vm.pickFromCamera();
      case AttachSource.gallery:
        await vm.pickFromGallery();
    }
    await Future<void>.delayed(Duration.zero); // flush the hint microtask
    await sub.cancel();
    if (hint != null) _handleAttachHint(messenger, hint!);
  }

  static void _handleAttachHint(
    ScaffoldMessengerState messenger,
    AttachHint hint,
  ) {
    messenger.hideCurrentSnackBar();
    switch (hint) {
      case AttachHint.cameraPermissionDenied:
        messenger.showSnackBar(
          SnackBar(
            content: const Text(
              'Camera access is off — enable it in Settings to attach a photo.',
            ),
            duration: const Duration(seconds: 5),
            behavior: SnackBarBehavior.floating,
            action: SnackBarAction(
              label: 'Settings',
              onPressed: AppSettings.openAppSettings,
            ),
          ),
        );
      case AttachHint.pickFailed:
        messenger.showSnackBar(
          const SnackBar(
            content: Text("Couldn't attach that image."),
            duration: Duration(seconds: 3),
            behavior: SnackBarBehavior.floating,
          ),
        );
    }
  }

  static String _inferSessionName(List<ChatMessage> msgs) {
    for (final m in msgs) {
      if (m is UserMsg) return m.text.substring(0, m.text.length.clamp(0, 32));
    }
    return 'QH Dev';
  }
}

/// Lives in the one-row header so truncation never takes space from the list.
class _HistoryTruncationButton extends StatelessWidget {
  const _HistoryTruncationButton();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final label = l10n.historyTruncatedTitle;
    return Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: IconButton(
        style: IconButton.styleFrom(
          minimumSize: const Size.square(48),
          padding: EdgeInsets.zero,
          visualDensity: VisualDensity.standard,
          foregroundColor: context.colors.warning,
        ),
        icon: Icon(Icons.history, size: 14, semanticLabel: label),
        onPressed: () => showDialog<void>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            scrollable: true,
            title: Text(label),
            content: Text(l10n.historyTruncatedBody),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: Text(
                  MaterialLocalizations.of(dialogContext).closeButtonLabel,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------

typedef _MessageRow = ({ChatMessage message, int count, bool historical});

class _MessageList extends StatefulWidget {
  final List<ChatMessage> messages;

  /// LOCAL(20261213-1): false until the first server snapshot for this room
  /// has been applied. Cached rows are held back while false.
  final bool historyReady;
  final bool hideToolCalls;
  final StreamingMessage? streaming;
  final String? currentProviderFailureId;
  final bool isWorking;
  final void Function(String, ApproveDecision) onDecide;
  final Future<void> Function(UserMsg message)? onDeleteUserMsg;

  /// Plan/126 — quote a message into the composer.
  /// Plan/126 — retry a failed user send.
  final Future<void> Function(UserMsg message)? onRetry;

  /// Item 5 — forward: opens the session picker, then hands the message
  /// text to the chosen session's composer (via the parent's vm wiring).
  final Future<void> Function(ChatMessage message)? onForward;

  /// Item 5 — merged multi-forward: [text] is the joined body of the
  /// user-ticked messages.
  final Future<void> Function(String text)? onForwardText;

  const _MessageList({
    super.key,
    required this.messages,
    this.historyReady = true,
    required this.hideToolCalls,
    this.onForward,
    this.onForwardText,
    required this.streaming,
    required this.currentProviderFailureId,
    required this.isWorking,
    required this.onDecide,
    this.onDeleteUserMsg,
    this.onRetry,
  });

  /// Plan/123 — confirm before dropping a settled unconfirmed/notSent bubble.
  Future<void> _confirmDelete(BuildContext context, UserMsg msg) async {
    final l = AppLocalizations.of(context)!;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ctx.colors.surface,
        title: Text(l.msgDelete, style: TextStyle(color: ctx.colors.text)),
        content: Text(
          l.msgDeleteConfirm,
          style: TextStyle(color: ctx.colors.muted2),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(
              l.cancelLabel,
              style: TextStyle(color: ctx.colors.muted2),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l.msgDelete, style: TextStyle(color: ctx.colors.error)),
          ),
        ],
      ),
    );
    if (ok == true) await onDeleteUserMsg?.call(msg);
  }

  /// Plan/126 — long-press sheet: retry / delete / forward.
  void _showMsgMenu(BuildContext context, ChatMessage message) {
    // LOCAL(20261215): copy/quote moved to the native text-selection
    // toolbar (SelectableText / SelectionArea). This menu keeps only the
    // message-specific actions: retry and delete.
    final userMsg = message is UserMsg ? message : null;
    // Plan/126 — retry only what the send-outcome row already flags
    // (failed / notSent / unconfirmed); retryLastFailure revalidates on tap,
    // but a confirmed/pending message must not offer a dead action.
    final canRetry =
        userMsg != null &&
        onRetry != null &&
        userMsg.status != UserMsgStatus.pending &&
        userMsg.status != UserMsgStatus.confirmed;
    final canDelete = userMsg != null && onDeleteUserMsg != null;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: context.colors.bg,
      builder: (sheetCtx) {
        final c = sheetCtx.colors;
        final l2 = AppLocalizations.of(sheetCtx)!;
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Item 5 — forward (any user/assistant message with text;
              // targets another session, composer pre-filled, user sends
              // manually).
              if (message is UserMsg || message is AssistantMsg)
                ListTile(
                  leading: Icon(
                    Icons.forward_to_inbox_outlined,
                    color: c.accent,
                  ),
                  title: Text(l2.forwardAction, style: TextStyle(color: c.text)),
                  onTap: () {
                    Navigator.of(sheetCtx).pop();
                    unawaited(onForward?.call(message) ?? Future.value());
                  },
                ),
              // Item 5 — multi-select forward (tick messages, merge, then
              // the normal forward flow pre-fills the target composer).
              if (onForwardText != null)
                ListTile(
                  leading: Icon(Icons.checklist_outlined, color: c.accent),
                  title: Text(l2.multiForwardAction, style: TextStyle(color: c.text)),
                  onTap: () async {
                    Navigator.of(sheetCtx).pop();
                    final merged = await showMultiForwardSheet(context, messages);
                    if (merged == null || merged.isEmpty) return;
                    await onForwardText!(merged);
                  },
                ),
              if (canRetry)
                ListTile(
                  leading: Icon(LucideIcons.rotateCcw, color: c.accent),
                  title: Text(l2.msgRetry, style: TextStyle(color: c.text)),
                  onTap: () {
                    Navigator.of(sheetCtx).pop();
                    unawaited(onRetry!(userMsg));
                  },
                ),
              if (canDelete)
                ListTile(
                  leading: Icon(LucideIcons.trash2, color: c.error),
                  title: Text(l2.msgDelete, style: TextStyle(color: c.text)),
                  onTap: () {
                    Navigator.of(sheetCtx).pop();
                    unawaited(_confirmDelete(context, userMsg));
                  },
                ),
            ],
          ),
        );
      },
    );
  }

  List<_MessageRow> _visibleRows() {
    // A historical detail belongs only to its explicitly identified prompt.
    // Neither position, timestamps nor the working flag prove that ownership.
    final promptIndices = <String, int?>{};
    final promptEnd = <int, int>{};
    int? nextPrompt;
    for (var i = messages.length - 1; i >= 0; i--) {
      if (messages[i] case UserMsg(
        :final id,
        status: UserMsgStatus.confirmed,
        steering: false,
      ) when id.isNotEmpty) {
        promptIndices.update(id, (_) => null, ifAbsent: () => i);
        promptEnd[i] = nextPrompt ?? messages.length;
        nextPrompt = i;
      }
    }

    bool isProviderNotice(ChatMessage message) =>
        message is AssistantMsg &&
        (message.failure == MessageFailure.providerError ||
            message.failure == MessageFailure.providerRestriction);

    final rows = <(int, _MessageRow)>[];
    final lateBefore = <int, List<_MessageRow>>{};
    _MessageRow? current;
    var i = 0;
    while (i < messages.length) {
      final start = i++;
      final message = messages[start];
      if (hideToolCalls && message is ToolEvent) continue;
      if (message is AssistantMsg && isProviderNotice(message)) {
        if (message.id == currentProviderFailureId) {
          current ??= (message: message, count: 1, historical: false);
          continue;
        }
        final owner = promptIndices[message.retryUserId];
        final hasDetails =
            message.failure == MessageFailure.providerRestriction ||
            (message.failureCode == MessageFailureCode.providerError &&
                message.failureDetail?.isNotEmpty == true);
        if (owner == null || !hasDetails) continue;
        final row = (message: message, count: 1, historical: true);
        final end = promptEnd[owner]!;
        if (start > owner && start < end) {
          rows.add((start, row));
        } else {
          lateBefore.putIfAbsent(end, () => []).add(row);
        }
        continue;
      }
      if (message is AssistantMsg && message.failure != null) {
        // Only non-provider failure rows keep the existing run grouping.
        while (i < messages.length) {
          final next = messages[i];
          if (next is! AssistantMsg ||
              next.failure != message.failure ||
              next.failureCode != message.failureCode ||
              next.failureDetail != message.failureDetail) {
            break;
          }
          i++;
        }
      }
      rows.add((
        start,
        (message: messages[i - 1], count: i - start, historical: false),
      ));
    }
    return [
      for (final (index, row) in rows) ...[...?lateBefore[index], row],
      ...?lateBefore[messages.length],
      ?current,
    ];
  }

  @override
  State<_MessageList> createState() => _MessageListState();

  Widget _buildList(
    ScrollController controller,
    List<_MessageRow> rows,
    ValueNotifier<(StreamingMessage?, bool)> live,
  ) {
    final streamingOffset = streaming != null ? 1 : 0;
    int rowIndex(int index) => rows.length - 1 - (index - streamingOffset);

    // `reverse: true` anchors the viewport to the bottom as content arrives.
    // Only the explicit jump action moves the reader back to the newest end.
    return ListView.separated(
      controller: controller,
      reverse: true,
      padding: const EdgeInsets.all(12),
      itemCount: rows.length + streamingOffset,
      // Keep rows in a turn close, with a larger gap above each opener
      // (user message / compaction marker).
      separatorBuilder: (_, index) {
        // In a reversed list item index is the newer side of the separator.
        final newer = index < streamingOffset
            ? null
            : rows[rowIndex(index)].message;
        return SizedBox(
          height: newer is UserMsg || newer is CompactionMsg ? 12 : 6,
        );
      },
      itemBuilder: (ctx, i) {
        // Index 0 = bottom = newest. Stable keys are REQUIRED here: when the
        // streaming bubble appears/disappears at index 0 every other item's
        // index shifts by 1, and without keys Flutter re-matches elements by
        // position — briefly painting the wrong message at a slot (the
        // momentary C/B/A → B/C/A reorder). Keying by message id makes it
        // match by identity instead.
        if (i < streamingOffset) {
          return KeyedSubtree(
            key: const ValueKey('streaming'),
            child: ValueListenableBuilder(
              valueListenable: live,
              builder: (_, turn, _) =>
                  StreamingBubble(turn.$1, isWorking: turn.$2),
            ),
          );
        }
        final index = rowIndex(i);
        final (message: msg, :count, :historical) = rows[index];
        return KeyedSubtree(
          key: ValueKey(msg.id),
          child: switch (msg) {
            UserMsg() => UserBubble(
              msg,
              onDelete: onDeleteUserMsg == null
                  ? null
                  : () => unawaited(_confirmDelete(ctx, msg)),
              onLongPress: () => _showMsgMenu(ctx, msg),
            ),
            AssistantMsg() => AssistantBubble(
              msg,
              // The run uses its newest message, but occupies the turn slot
              // of its first visible message (before compaction).
              showMeta: index == 0 || rows[index - 1].message is! AssistantMsg,
              failureCount: count,
              historicalFailure: historical,
              onLongPress: () => _showMsgMenu(ctx, msg),
            ),
            ToolEvent() => ToolRequestCard(tool: msg, onDecide: onDecide),
            CompactionMsg() => CompactionBubble(msg),
          },
        );
      },
    );
  }
}

class _MessageListState extends State<_MessageList> {
  static const _jumpThreshold = 280.0;
  static const _buttonSize = 48.0;
  static const _inset = 12.0;

  final _scroll = ScrollController(keepScrollOffset: false);
  late final _live = ValueNotifier((widget.streaming, widget.isWorking));
  List<_MessageRow>? _history;
  bool? _hasVisibleHistory;
  Widget? _list;
  bool _showJump = false;

  @override
  void didUpdateWidget(covariant _MessageList oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The VM replaces its message list for every committed history update,
    // including in-place DB changes (e.g. a late ToolResult with the same id).
    if (!identical(oldWidget.messages, widget.messages) ||
        oldWidget.hideToolCalls != widget.hideToolCalls ||
        oldWidget.currentProviderFailureId != widget.currentProviderFailureId) {
      _history = null;
      _hasVisibleHistory = null;
      _list = null;
    }
    if ((oldWidget.streaming == null) != (widget.streaming == null) ||
        oldWidget.onDecide != widget.onDecide) {
      _list = null;
    }
    // On a pure chunk update the existing list and all completed children
    // stay in place; only the live child observes this value.
    _live.value = (widget.streaming, widget.isWorking);
  }

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_updateJumpVisibility);
  }

  void _updateJumpVisibility() {
    final position = _scroll.hasClients ? _scroll.position : null;
    final show =
        position != null &&
        position.hasContentDimensions &&
        position.viewportDimension >= _buttonSize + _inset &&
        position.maxScrollExtent - position.minScrollExtent > _jumpThreshold &&
        position.extentBefore > _jumpThreshold;
    if (_showJump != show) setState(() => _showJump = show);
  }

  Future<void> _jumpToLatest() async {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    if (!position.hasContentDimensions) return;
    await position.animateTo(
      position.minScrollExtent,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void dispose() {
    _live.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // LOCAL(20261213-1): the sync has not landed yet, so whatever Hive holds
    // is last session's window — showing it makes stale rows flash on open.
    if (!widget.historyReady) {
      _showJump = false;
      return const Center(
        child: SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    final hasVisibleHistory = _hasVisibleHistory ??= widget.hideToolCalls
        ? widget.messages.any((m) => m is! ToolEvent)
        : widget.messages.isNotEmpty;
    if (!hasVisibleHistory && widget.streaming == null && !widget.isWorking) {
      _showJump = false;
      return const _EmptyState(
        icon: LucideIcons.terminal,
        message: 'Nothing here',
      );
    }
    final list = _list ??= widget._buildList(
      _scroll,
      _history ??= widget._visibleRows(),
      _live,
    );
    final colors = context.colors;
    final label = AppLocalizations.of(context)!.chatJumpToLatest;
    return Stack(
      fit: StackFit.expand,
      children: [
        NotificationListener<ScrollMetricsNotification>(
          onNotification: (notification) {
            if (notification.depth == 0) _updateJumpVisibility();
            return false;
          },
          child: list,
        ),
        if (_showJump)
          PositionedDirectional(
            end: _inset,
            bottom: _inset,
            child: Tooltip(
              message: label,
              excludeFromSemantics: true,
              child: IconButton(
                key: const ValueKey('chat-jump-to-latest'),
                onPressed: _jumpToLatest,
                icon: Icon(
                  LucideIcons.arrowDown,
                  size: 18,
                  semanticLabel: label,
                ),
                style: IconButton.styleFrom(
                  fixedSize: const Size.square(_buttonSize),
                  visualDensity: VisualDensity.standard,
                  padding: EdgeInsets.zero,
                  tapTargetSize: MaterialTapTargetSize.padded,
                  foregroundColor: colors.text,
                  backgroundColor: colors.surface,
                  side: BorderSide(color: colors.border),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _EmptyState extends StatelessWidget {
  final IconData icon;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  const _EmptyState({
    required this.icon,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: colors.muted, size: 48),
          const SizedBox(height: 16),
          Text(message, style: TextStyle(color: colors.muted, fontSize: 14)),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(height: 24),
            FilledButton(
              onPressed: onAction,
              style: FilledButton.styleFrom(
                backgroundColor: colors.accent,
                foregroundColor: colors.onAccent,
              ),
              child: Text(actionLabel!),
            ),
          ],
        ],
      ),
    );
  }
}

class _RevokedBanner extends StatelessWidget {
  final VoidCallback onRePair;
  const _RevokedBanner({required this.onRePair});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      color: Colors.red.shade900.withValues(alpha: 0.85),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          const Icon(LucideIcons.unlink, color: Colors.white, size: 15),
          const SizedBox(width: 8),
          const Expanded(
            child: Text(
              'Pairing revoked by Mac — re-pair to continue',
              style: TextStyle(
                fontSize: 12,
                color: Colors.white,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          GestureDetector(
            onTap: onRePair,
            child: const Text(
              'Re-pair',
              style: TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w600,
                decoration: TextDecoration.underline,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// One labelled key/value row in the session-info dialog. The value is
/// selectable so the user can copy the path / device name.
class _InfoRow extends StatelessWidget {
  final String label;
  final String value;
  const _InfoRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label.toUpperCase(),
            style: TextStyle(
              fontFamily: kMonoFamily,
              fontSize: 10,
              color: colors.muted,
              letterSpacing: 0.4,
            ),
          ),
          const SizedBox(height: 2),
          SelectableText(
            value,
            style: TextStyle(
              fontFamily: kMonoFamily,
              fontSize: 13,
              color: colors.text,
            ),
          ),
        ],
      ),
    );
  }
}
