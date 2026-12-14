// PlainPeerChannel — protocol message channel without E2E cipher.
//
// Wraps a connected PeerTransport. After pairing, use this to exchange
// ClientMessage / ServerMessage with the Pi extension.
//
//   send(ClientMessage)   → JSON          → transport.send()
//   serverMessages stream ← transport.receive() → JSON → ServerMessage

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:app/data/transport/channel.dart';
import 'package:app/pairing/pair_request_flow.dart';
import 'package:app/protocol/codec.dart';
// ControlInbound + IControlLink come from these.
import 'package:app/protocol/protocol.dart';

class PeerChannelError implements Exception {
  final String message;
  const PeerChannelError(this.message);

  @override
  String toString() => 'PeerChannelError: $message';
}

class PlainPeerChannel implements IChannel, IControlLink {
  final PeerTransport _transport;

  final _controller = StreamController<ServerMessage>.broadcast();

  /// LOCAL(20261113-4): decoded frames for non-active rooms.
  final _backgroundController =
      StreamController<BackgroundMessage>.broadcast();
  StreamSubscription<BackgroundFrame>? _bgSub;
  bool _bgStarted = false;

  bool _started = false;
  bool _closed = false;

  PlainPeerChannel({required PeerTransport transport}) : _transport = transport;

  // ---- IControlLink — forwards to the underlying transport when it
  //      supports raw control frames (production: WsTransport). For
  //      non-WS transports (tests / in-memory), returns an empty stream
  //      and silently drops outbound control frames.
  @override
  Stream<ControlInbound> get controlFrames {
    final t = _transport;
    if (t is IControlLink) return (t as IControlLink).controlFrames;
    return const Stream.empty();
  }

  @override
  void sendControl(Map<String, dynamic> json) {
    final t = _transport;
    if (t is IControlLink) (t as IControlLink).sendControl(json);
  }

  /// Plan 17 — propagate the active Pi-side room to the underlying
  /// transport so subsequent `send`s carry the right outer `room` field.
  /// No-op when the transport doesn't support it (in-memory test fakes).
  void setActiveRoom(String roomId) {
    final t = _transport;
    try {
      (t as dynamic).setActiveRoom(roomId);
    } catch (_) {
      // Non-WS transports don't track rooms — fine to ignore.
    }
  }

  /// LOCAL(20261214-126) — tell the transport whether the UI is on screen so
  /// the demux can mirror the on-screen room's frames into the background
  /// lane and background replies can raise a notification.
  void setUiForeground(bool foreground) {
    final t = _transport;
    try {
      (t as dynamic).setUiForeground(foreground);
    } catch (_) {
      // Non-WS transports don't demux — fine to ignore.
    }
  }

  @override
  Stream<ServerMessage> get serverMessages {
    if (!_started) {
      _started = true;
      _receiveLoop();
    }
    return _controller.stream;
  }

  /// LOCAL(20261113-4): frames for rooms OTHER than the active one. The
  /// WsTransport demux used to drop them; now they surface here so the
  /// app can maintain unread badges without touching the active chat.
  /// Empty stream for transports without background demux (test fakes).
  @override
  Stream<BackgroundMessage> get backgroundMessages {
    _ensureBackgroundLoop();
    return _backgroundController.stream;
  }

  void _ensureBackgroundLoop() {
    if (_bgStarted || _closed) return;
    _bgStarted = true;
    try {
      final frames =
          (_transport as dynamic).backgroundFrames as Stream<BackgroundFrame>?;
      if (frames == null) return;
      _bgSub = frames.listen(
        (BackgroundFrame f) {
          try {
            final msg = decodeServer(utf8.decode(f.bytes));
            if (!_backgroundController.isClosed) {
              _backgroundController.add(
                BackgroundMessage(room: f.room, msg: msg, sender: f.sender),
              );
            }
          } catch (_) {
            // Malformed / unknown background frame — drop silently (no
            // ErrorMessage conversion here; it's not the active chat).
          }
        },
        onError: (Object _) {},
        cancelOnError: false,
      );
    } catch (_) {
      // Transport doesn't expose backgroundFrames — fine (in-memory fakes).
    }
  }

  @override
  Future<void> send(ClientMessage msg) async {
    final bytes = Uint8List.fromList(utf8.encode(encodeClient(msg).trimRight()));
    await _transport.send(bytes);
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _transport.close();
    await _bgSub?.cancel();
    if (!_controller.isClosed) await _controller.close();
    if (!_backgroundController.isClosed) {
      await _backgroundController.close();
    }
  }

  Future<void> _receiveLoop() async {
    try {
      while (!_closed) {
        final bytes = await _transport.receive();
        _handleFrame(bytes);
      }
    } catch (_) {
      if (!_controller.isClosed) await _controller.close();
    }
  }

  void _handleFrame(Uint8List bytes) {
    try {
      final msg = decodeServer(utf8.decode(bytes));
      if (!_controller.isClosed) _controller.add(msg);
    } on UnsupportedTypeException {
      // Forward-compat: surface unknown server types as ErrorMessage.
      if (!_controller.isClosed) {
        _controller.add(
          ErrorMessage(code: 'unsupported_type', message: 'unknown server type'),
        );
      }
    } catch (_) {
      // Malformed frame — drop silently. Previous diagnostic logging
      // for cast / decode errors lived here; we trust upstream codecs
      // now that the channel pipeline is stable.
    }
  }
}
