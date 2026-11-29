// Session domain model — chat message variants + streaming buffer.
// Lives in domain/ → no Flutter, no network, no storage.

// ---------------------------------------------------------------------------
// ChatMessage — sealed union of message variants in the conversation history
// ---------------------------------------------------------------------------

sealed class ChatMessage {
  final String id;

  /// Wall-clock time the wire event carried (history replay) or the
  /// receive time (live). Null for locally-synthetic rows. Rendered as
  /// small HH:mm metadata next to the bubble.
  final DateTime? ts;
  const ChatMessage({required this.id, this.ts});
}

/// The composer still owns this draft; it need not discard text or images.
class DraftSendRejected implements Exception {
  final bool localWriteFailed;
  const DraftSendRejected.localWrite() : localWriteFailed = true;
  const DraftSendRejected.sessionChanged() : localWriteFailed = false;
}

/// Plan/24-fix-app-source-of-truth: every UserMsg is tagged with the
/// lifecycle stage of its rebroadcast. `pending` = sent over WS but Pi
/// hasn't echoed it back yet; `confirmed` = Pi rebroadcast it (or it
/// came from `session_history` / another device's echo); `failed` =
/// 15s elapsed without echo, user can retry.
///
/// Default is `confirmed` for back-compat — every persisted UserMsg
/// from before this fix was effectively confirmed (the Pi wasn't
/// rebroadcasting then, but the local cache treated it as
/// authoritative).
enum UserMsgStatus {
  pending,
  confirmed,
  failed,

  /// Plan/93 — this App never called transport (e.g. offline or the original
  /// send target changed while saving), so the message did not leave it.
  notSent,

  /// Plan/93 — the transport was called but the Pi never echoed the id. The
  /// Pi may or may not have received it; the App cannot tell.
  unconfirmed,
}

/// Plan/30 — an image attached to a user message. Carries the JPEG bytes
/// base64-encoded plus its mime type, mirroring the SDK's `ImageContent`.
/// Bytes always travel inline (decision #8: history replays the image too),
/// so the bubble can render straight from [data] with no extra round-trip.
class MessageImage {
  /// Base64-encoded image bytes (no data-URI prefix).
  final String data;

  /// Mime type, e.g. `image/jpeg`.
  final String mime;

  /// Original picker basename, when known on the sending device. Local only.
  final String? filename;

  const MessageImage({required this.data, required this.mime, this.filename});

  /// Never retain a directory or a basename that could disrupt the UI.
  static String? safeFilename(String? value) {
    final name = value?.split(RegExp(r'[/\\]')).last.trim();
    if (name == null ||
        name.isEmpty ||
        name == '.' ||
        name == '..' ||
        RegExp(
          r'[\x00-\x1F\x7F-\x9F\u202A-\u202E\u2066-\u2069]',
        ).hasMatch(name)) {
      return null;
    }
    return name;
  }

  @override
  bool operator ==(Object other) =>
      other is MessageImage &&
      other.data == data &&
      other.mime == mime &&
      other.filename == filename;

  @override
  int get hashCode => Object.hash(data, mime, filename);
}

/// Android-owned queued follow-up shown above the composer. Protocol-free
/// domain value; SyncService maps wire items into this shape.
class QueuedMsg {
  final String id;
  final String text;
  final bool editable;
  final DateTime createdAt;

  const QueuedMsg({
    required this.id,
    required this.text,
    required this.editable,
    required this.createdAt,
  });

  @override
  bool operator ==(Object other) =>
      other is QueuedMsg &&
      other.id == id &&
      other.text == text &&
      other.editable == editable &&
      other.createdAt == createdAt;

  @override
  int get hashCode => Object.hash(id, text, editable, createdAt);
}

class UserMsg extends ChatMessage {
  final String text;
  final UserMsgStatus status;
  final bool steering;

  /// Plan/30 — optional attached image (one max). `null` for text-only
  /// messages, which is every message before this feature.
  final MessageImage? image;

  /// Plan/93 — sent from this App on this device. Drives the local
  /// `<device> · HH:mm` label only; it is never serialized to the wire.
  final bool localOrigin;

  const UserMsg({
    required super.id,
    required this.text,
    this.status = UserMsgStatus.confirmed,
    this.steering = false,
    this.image,
    this.localOrigin = false,
    super.ts,
  });

  UserMsg copyWith({
    UserMsgStatus? status,
    bool? steering,
    bool? localOrigin,
  }) => UserMsg(
    id: id,
    text: text,
    status: status ?? this.status,
    steering: steering ?? this.steering,
    image: image,
    localOrigin: localOrigin ?? this.localOrigin,
  );

  @override
  bool operator ==(Object other) =>
      other is UserMsg &&
      other.id == id &&
      other.text == text &&
      other.status == status &&
      other.steering == steering &&
      other.image == image;

  @override
  int get hashCode => Object.hash(id, text, status, steering, image);
}

enum MessageFailure { providerRestriction, providerError, chatError }

/// Safe diagnostic values for persisted chat notices, never raw error details.
enum MessageFailureCode {
  providerError('provider_error'),
  internalError('internal_error'),
  contentBlocked('content_blocked'),
  contentRestricted('content_restricted'),
  contentFilter('content_filter'),
  toolApprovalRequired('tool_approval_required'),
  invalidMessage('invalid_message'),
  unsupportedType('unsupported_type'),
  tooLarge('too_large'),
  rateLimited('rate_limited'),
  timeout('timeout');

  const MessageFailureCode(this.code);
  final String code;

  static MessageFailureCode? fromCode(Object? code) {
    for (final value in values) {
      if (value.code == code) return value;
    }
    return null;
  }
}

class AssistantMsg extends ChatMessage {
  final String text;
  final MessageFailure? failure;
  final MessageFailureCode? failureCode;
  final String? failureDetail;

  /// Explicitly correlated failed prompt; null for inferred or legacy notices.
  final String? retryUserId;
  const AssistantMsg({
    required super.id,
    required this.text,
    this.failure,
    this.failureCode,
    this.failureDetail,
    this.retryUserId,
    super.ts,
  });

  @override
  bool operator ==(Object other) =>
      other is AssistantMsg &&
      other.id == id &&
      other.text == text &&
      other.failure == failure &&
      other.failureCode == failureCode &&
      other.failureDetail == failureDetail &&
      other.retryUserId == retryUserId;

  @override
  int get hashCode =>
      Object.hash(id, text, failure, failureCode, failureDetail, retryUserId);
}

/// Only retry the latest prompt in the room, without guessing from adjacency.
UserMsg? retryableLastUserMessage(List<ChatMessage> messages) {
  AssistantMsg? lastResponse;
  for (final message in messages.reversed) {
    if (message is CompactionMsg) return null;
    if (message is AssistantMsg) lastResponse ??= message;
    if (message is! UserMsg) continue;
    if (message.id.isEmpty ||
        message.steering ||
        (message.text.trim().isEmpty && message.image == null) ||
        messages.whereType<UserMsg>().where((m) => m.id == message.id).length !=
            1) {
      return null;
    }
    if (message.status == UserMsgStatus.notSent &&
        message.localOrigin &&
        lastResponse == null) {
      return message;
    }
    if (message.status == UserMsgStatus.confirmed &&
        (lastResponse?.failure == MessageFailure.providerError ||
            lastResponse?.failure == MessageFailure.providerRestriction) &&
        lastResponse?.retryUserId == message.id) {
      return message;
    }
    return null;
  }
  return null;
}

class ToolEvent extends ChatMessage {
  final String toolCallId;
  final String tool;
  final dynamic args;
  final ToolEventStatus status;
  final dynamic result;
  final String? error;

  const ToolEvent({
    required super.id,
    required this.toolCallId,
    required this.tool,
    required this.args,
    this.status = ToolEventStatus.pending,
    this.result,
    this.error,
    super.ts,
  });

  ToolEvent copyWith({
    ToolEventStatus? status,
    dynamic result,
    String? error,
  }) => ToolEvent(
    id: id,
    toolCallId: toolCallId,
    tool: tool,
    args: args,
    status: status ?? this.status,
    result: result ?? this.result,
    error: error ?? this.error,
  );

  @override
  bool operator ==(Object other) =>
      other is ToolEvent &&
      other.id == id &&
      other.toolCallId == toolCallId &&
      other.status == status;

  @override
  int get hashCode => Object.hash(id, toolCallId, status);
}

/// Plan/32 — `denied` = the user/SDK declined the tool; `failed` = the tool
/// ran but errored (a distinct, red outcome). `expired` = approval timed out.
enum ToolEventStatus { pending, allowed, denied, expired, completed, failed }

/// Plan/32 — a context-compaction marker rendered as a system bubble
/// (distinct from user/assistant). [summary] is the Pi's recap of the
/// compacted thread; [tokensBefore] is the token count reclaimed (null when
/// the Pi didn't report it).
class CompactionMsg extends ChatMessage {
  final String summary;
  final int? tokensBefore;
  const CompactionMsg({
    required super.id,
    required this.summary,
    this.tokensBefore,
    super.ts,
  });

  @override
  bool operator ==(Object other) =>
      other is CompactionMsg &&
      other.id == id &&
      other.summary == summary &&
      other.tokensBefore == tokensBefore;

  @override
  int get hashCode => Object.hash(id, summary, tokensBefore);
}

// ---------------------------------------------------------------------------
// StreamingMessage — accumulated deltas while the assistant is typing
// ---------------------------------------------------------------------------

class StreamingMessage {
  final String inReplyTo; // id of the UserMsg being answered
  final String buffer;

  ///LOCAL(patch): accumulated reasoning deltas (kind:'thinking' chunks).
  /// Rendered as a distinct muted section above [buffer]; finalized as a
  /// "💭 "-prefixed assistant row so history styling matches replay.
  final String thinking;

  const StreamingMessage({
    required this.inReplyTo,
    this.buffer = '',
    this.thinking = '',
  });

  StreamingMessage appendDelta(String delta) => StreamingMessage(
    inReplyTo: inReplyTo,
    buffer: buffer + delta,
    thinking: thinking,
  );

  StreamingMessage appendThinking(String delta) => StreamingMessage(
    inReplyTo: inReplyTo,
    buffer: buffer,
    thinking: thinking + delta,
  );

  @override
  bool operator ==(Object other) =>
      other is StreamingMessage &&
      other.inReplyTo == inReplyTo &&
      other.buffer == buffer &&
      other.thinking == thinking;

  @override
  int get hashCode => Object.hash(inReplyTo, buffer, thinking);
}
