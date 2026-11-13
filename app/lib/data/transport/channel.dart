import 'package:app/protocol/protocol.dart';

/// Abstract channel — testable interface over [PlainPeerChannel].
/// LOCAL(20261113-4) — a decoded [ServerMessage] that arrived for a room
/// other than the channel's active one (see WsTransport.backgroundFrames).
class BackgroundMessage {
  final String room;
  final ServerMessage msg;
  /// LOCAL(20261113-9): sender peer id when the transport exposed it.
  final String? sender;
  const BackgroundMessage({required this.room, required this.msg, this.sender});
}

abstract class IChannel {
  Stream<ServerMessage> get serverMessages;

  /// LOCAL(20261113-4): frames for non-active rooms (unread feed). Empty
  /// for transports that don't demux background frames.
  Stream<BackgroundMessage> get backgroundMessages => const Stream.empty();
  Future<void> send(ClientMessage msg);
  Future<void> close();
}

/// Optional capability mixed into a channel that also speaks raw relay
/// control frames (subscribe_presence, peer_online, etc — see plano 12).
/// ConnectionManager does an `is IControlLink` cast to drive presence;
/// channels that don't implement it simply skip the subsystem.
abstract class IControlLink {
  Stream<ControlInbound> get controlFrames;
  void sendControl(Map<String, dynamic> json);
}
