import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:app/protocol/protocol.dart';
import 'package:app/protocol/codec.dart';

// Regression: agent_chunk decode-variant matrix. Every JSON shape the
// pi-extension can emit must decode. Diagnosis artifact:
// {type:'agent_chunk', in_reply_to, delta, room} (index.ts message_update
// ~:2228-2262, room tag from _broadcastToActive ~:1216). The app decodes
// background frames at peer_channel.dart:101 decodeServer(utf8.decode(f.bytes))
// and silently drops ANY throw at :107.
void main() {
  AgentChunk decode(String json) => decodeServer(json) as AgentChunk;

  test('variant 1: exact emitted shape {type,in_reply_to,delta,room}', () {
    final c = decode(jsonEncode(<String, dynamic>{
      'type': 'agent_chunk',
      'in_reply_to': 't1',
      'delta': 'Hello',
      'room': '2tw0XWhTmAzk',
    }));
    expect(c.inReplyTo, 't1');
    expect(c.delta, 'Hello');
    expect(c.room, '2tw0XWhTmAzk');
    expect(c.kind, isNull);
  });

  test('variant 2: same + kind:"thinking"', () {
    final c = decode(jsonEncode(<String, dynamic>{
      'type': 'agent_chunk',
      'in_reply_to': 't1',
      'delta': 'Hello',
      'kind': 'thinking',
      'room': '2tw0XWhTmAzk',
    }));
    expect(c.kind, 'thinking');
  });

  test('variant 3: same, missing room', () {
    final c = decode(jsonEncode(<String, dynamic>{
      'type': 'agent_chunk',
      'in_reply_to': 't1',
      'delta': 'Hello',
    }));
    expect(c.room, isNull);
    expect(c.delta, 'Hello');
  });

  test('variant 4: same + extra unknown fields (usage / future_field)', () {
    final c = decode(jsonEncode(<String, dynamic>{
      'type': 'agent_chunk',
      'in_reply_to': 't1',
      'delta': 'Hello',
      'room': '2tw0XWhTmAzk',
      'usage': <String, dynamic>{'tokens': 42},
      'future_field': 7,
    }));
    expect(c.delta, 'Hello');
  });

  test('control A: missing delta DOES throw (documents the kill path)', () {
    expect(
      () => decode(jsonEncode(<String, dynamic>{
        'type': 'agent_chunk',
        'in_reply_to': 't1',
      })),
      throwsA(isA<TypeError>()),
    );
  });

  test('control B: agent_done emitted shape decodes', () {
    final msg = decodeServer(jsonEncode(<String, dynamic>{
      'type': 'agent_done',
      'in_reply_to': 't1',
      'room': '2tw0XWhTmAzk',
    })) as AgentDone;
    expect(msg.inReplyTo, 't1');
  });
}

