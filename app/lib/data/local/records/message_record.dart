import 'package:app/data/provider_failure_detail.dart';
import 'package:app/domain/session_state.dart';

/// Plan/31 — one persisted chat message (row-granular SSOT). Stored in the
/// per-session `msgs:<epk>:<roomId>` box, keyed by [seq]. Maps to the domain
/// [ChatMessage] the UI widgets already render.
enum MsgRole { user, assistant, tool, compaction }

class MessageRecord {
  /// Protocol id — the dedupe key (optimistic send ↔ Pi echo share it).
  final String id;

  /// Monotonic order within the session (the box key).
  final int seq;
  final MsgRole role;
  final String text;

  /// Plan/30 — attached image (user messages only).
  final MessageImage? image;

  /// Tool request+result collapsed into one row (tool messages only).
  final ToolEventData? tool;
  final DateTime ts;

  /// Optimistic: sent locally, not yet echoed by the Pi.
  final bool pending;

  /// Local-only hint: this pending user row was sent while the Pi was busy.
  final bool steering;

  /// Plan/32 — tokens reclaimed by a compaction (compaction rows only).
  final int? tokensBefore;

  /// Local typed failure notice; never inferred from provider text or IDs.
  final MessageFailure? failure;
  final MessageFailureCode? failureCode;

  /// Plan/98 — sanitized provider detail, never the original diagnostic.
  final String? failureDetail;

  /// Retains useful failed-turn partials across snapshots that omit them.
  final String? failureTurnId;

  /// Explicit wire reply-to for provider failures; never populated by fallback.
  final String? retryUserId;

  /// Plan/93 — outcome of a send the Pi never confirmed:
  /// [UserMsgStatus.notSent] (no channel at send time, the transport was never
  /// called) or [UserMsgStatus.unconfirmed] (no echo in time; the Pi may have
  /// received). Null for every other row.
  final UserMsgStatus? sendOutcome;

  /// Plan/93 — written by this App on this device. Local only: kept after the
  /// Pi confirms the id, never sent to the Relay or the Pi.
  final bool localOrigin;

  const MessageRecord({
    required this.id,
    required this.seq,
    required this.role,
    this.text = '',
    this.image,
    this.tool,
    required this.ts,
    this.pending = false,
    this.steering = false,
    this.tokensBefore,
    this.failure,
    this.failureCode,
    this.failureDetail,
    this.failureTurnId,
    this.retryUserId,
    this.sendOutcome,
    this.localOrigin = false,
  });

  MessageRecord copyWith({
    int? seq,
    String? text,
    MessageImage? image,
    ToolEventData? tool,
    DateTime? ts,
    bool? pending,
    bool? steering,
    UserMsgStatus? sendOutcome,
    bool? localOrigin,
    bool clearSendOutcome = false,
  }) => MessageRecord(
    id: id,
    seq: seq ?? this.seq,
    role: role,
    text: text ?? this.text,
    image: image ?? this.image,
    tool: tool ?? this.tool,
    ts: ts ?? this.ts,
    pending: pending ?? this.pending,
    steering: steering ?? this.steering,
    tokensBefore: tokensBefore,
    failure: failure,
    failureCode: failureCode,
    failureDetail: failureDetail,
    failureTurnId: failureTurnId,
    retryUserId: retryUserId,
    sendOutcome: clearSendOutcome ? null : sendOutcome ?? this.sendOutcome,
    localOrigin: localOrigin ?? this.localOrigin,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'seq': seq,
    'role': role.name,
    'text': text,
    if (image case final image?)
      'image': {
        'data': image.data,
        'mime': image.mime,
        'filename': ?MessageImage.safeFilename(image.filename),
      },
    if (tool != null) 'tool': tool!.toJson(),
    'ts': ts.millisecondsSinceEpoch,
    'pending': pending,
    if (steering) 'steering': true,
    if (tokensBefore != null) 'tokens_before': tokensBefore,
    if (failure != null) 'failure': failure!.name,
    if (failureCode != null) 'failure_code': failureCode!.code,
    if (failureDetail != null) 'failure_detail': failureDetail,
    if (failureTurnId != null) 'failure_turn_id': failureTurnId,
    if (retryUserId != null) 'retry_user_id': retryUserId,
    if (sendOutcome != null) 'send_outcome': sendOutcome!.name,
    if (localOrigin) 'local_origin': true,
  };

  factory MessageRecord.fromJson(Map<String, dynamic> j) {
    final imageRaw = j['image'];
    final toolRaw = j['tool'];
    final role = MsgRole.values.firstWhere(
      (r) => r.name == j['role'],
      orElse: () => MsgRole.assistant,
    );
    final failure = switch (j['failure']) {
      'providerRestriction' => MessageFailure.providerRestriction,
      'providerError' => MessageFailure.providerError,
      'chatError' => MessageFailure.chatError,
      _ => null,
    };
    final failureCode = MessageFailureCode.fromCode(j['failure_code']);
    return MessageRecord(
      id: j['id'] as String,
      seq: (j['seq'] as num).toInt(),
      role: role,
      text: (j['text'] as String?) ?? '',
      image: imageRaw is Map
          ? MessageImage(
              data: imageRaw['data'] as String,
              mime: imageRaw['mime'] as String,
              filename: switch (imageRaw['filename']) {
                final String value => MessageImage.safeFilename(value),
                _ => null,
              },
            )
          : null,
      tool: toolRaw is Map
          ? ToolEventData.fromJson(toolRaw.cast<String, dynamic>())
          : null,
      ts: DateTime.fromMillisecondsSinceEpoch((j['ts'] as num).toInt()),
      pending: (j['pending'] as bool?) ?? false,
      steering: (j['steering'] as bool?) ?? false,
      tokensBefore: (j['tokens_before'] as num?)?.toInt(),
      failure: failure,
      failureCode: failureCode,
      failureDetail:
          role == MsgRole.assistant &&
              failure == MessageFailure.providerError &&
              failureCode == MessageFailureCode.providerError
          ? ProviderFailureDetail.fromStored(j['failure_detail'])
          : null,
      failureTurnId: j['failure_turn_id'] as String?,
      retryUserId: j['retry_user_id'] as String?,
      sendOutcome: switch (j['send_outcome']) {
        'notSent' => UserMsgStatus.notSent,
        'unconfirmed' => UserMsgStatus.unconfirmed,
        _ => null,
      },
      localOrigin: j['local_origin'] as bool? ?? false,
    );
  }

  /// Project to the domain [ChatMessage] the chat widgets render.
  ChatMessage toChatMessage() {
    switch (role) {
      case MsgRole.user:
        return UserMsg(
          id: id,
          text: text,
          status:
              sendOutcome ??
              (pending ? UserMsgStatus.pending : UserMsgStatus.confirmed),
          steering: steering,
          image: image,
          localOrigin: localOrigin,
          ts: ts,
        );
      case MsgRole.assistant:
        return AssistantMsg(
          id: id,
          text: text,
          failure: failure,
          failureCode: failureCode,
          failureDetail: failureDetail,
          retryUserId: retryUserId,
          ts: ts,
        );
      case MsgRole.tool:
        final t = tool;
        return ToolEvent(
          id: id,
          toolCallId: t?.toolCallId ?? id,
          tool: t?.tool ?? 'unknown',
          args: t?.args,
          status: t?.status ?? ToolEventStatus.pending,
          result: t?.result,
          error: t?.error,
          ts: ts,
        );
      case MsgRole.compaction:
        return CompactionMsg(
          id: id,
          summary: text,
          tokensBefore: tokensBefore,
          ts: ts,
        );
    }
  }
}

/// Tool request + result collapsed into a single persisted shape.
class ToolEventData {
  final String toolCallId;
  final String tool;
  final dynamic args;
  final ToolEventStatus status;
  final dynamic result;
  final String? error;

  const ToolEventData({
    required this.toolCallId,
    required this.tool,
    this.args,
    this.status = ToolEventStatus.pending,
    this.result,
    this.error,
  });

  ToolEventData copyWith({
    ToolEventStatus? status,
    dynamic result,
    String? error,
  }) => ToolEventData(
    toolCallId: toolCallId,
    tool: tool,
    args: args,
    status: status ?? this.status,
    result: result ?? this.result,
    error: error ?? this.error,
  );

  Map<String, dynamic> toJson() => {
    'tool_call_id': toolCallId,
    'tool': tool,
    'args': args,
    'status': status.name,
    'result': result,
    'error': error,
  };

  factory ToolEventData.fromJson(Map<String, dynamic> j) => ToolEventData(
    toolCallId: j['tool_call_id'] as String,
    tool: (j['tool'] as String?) ?? 'unknown',
    args: j['args'],
    status: ToolEventStatus.values.firstWhere(
      (s) => s.name == j['status'],
      orElse: () => ToolEventStatus.completed,
    ),
    result: j['result'],
    error: j['error'] as String?,
  );
}
