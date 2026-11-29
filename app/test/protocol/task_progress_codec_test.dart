import 'package:app/protocol/codec.dart';
import 'package:app/protocol/protocol.dart';
import 'package:flutter_test/flutter_test.dart';

// Inner frames captured in pi-extension/docs/mobile-task-progress.md.
const _captures = [
  '{"type":"task_progress","room":"room-smoke","session_id":"5ba15686b608784ae075bd391ce9d453","runs":[{"id":"afc522fef2c0b7d5197e3a852d8617d9","state":"queued","label":"Background task","stages":[{"id":"da4c8f081ff7d84770cb0c4fa5f7564d","state":"queued","label":"Stage 1"},{"id":"0f5070d5a1df8bed28088948134ac838","state":"queued","label":"Stage 2"}]}],"in_reply_to":"sync-1"}',
  '{"type":"task_progress","room":"room-smoke","session_id":"5ba15686b608784ae075bd391ce9d453","runs":[{"id":"afc522fef2c0b7d5197e3a852d8617d9","state":"running","label":"Background task","stages":[{"id":"da4c8f081ff7d84770cb0c4fa5f7564d","state":"complete","label":"Stage 1"},{"id":"0f5070d5a1df8bed28088948134ac838","state":"running","label":"Stage 2"}]}]}',
  '{"type":"task_progress","room":"room-smoke","session_id":"5ba15686b608784ae075bd391ce9d453","runs":[{"id":"afc522fef2c0b7d5197e3a852d8617d9","state":"complete","label":"Background task","stages":[{"id":"da4c8f081ff7d84770cb0c4fa5f7564d","state":"complete","label":"Stage 1"},{"id":"0f5070d5a1df8bed28088948134ac838","state":"complete","label":"Stage 2"}]}]}',
];

void main() {
  test('session_sync remains compatible and opts in with its current room', () {
    expect(
      encodeClient(SessionSync(id: 'sync-1', limit: 10)),
      '{"type":"session_sync","id":"sync-1","limit":10}\n',
    );
    expect(
      encodeClient(SessionSync(id: 'sync-1', taskProgressRoom: 'room-smoke')),
      '{"type":"session_sync","id":"sync-1","task_progress_room":"room-smoke"}\n',
    );
    expect(
      decodeServer(
        '{"type":"session_history","in_reply_to":"sync-1","session_started_at":0,"events":[],"eos":true}',
      ),
      isA<SessionHistory>().having((h) => h.truncated, 'legacy default', false),
    );
  });

  test(
    'captured frames preserve scope, correlation, stable IDs and ordered stages',
    () {
      final frames = _captures
          .map((line) => decodeServer(line) as TaskProgressSnapshot)
          .toList();
      expect(frames.map((frame) => frame.room), everyElement('room-smoke'));
      expect(
        frames.map((frame) => frame.sessionId),
        everyElement('5ba15686b608784ae075bd391ce9d453'),
      );
      expect(frames.map((frame) => frame.inReplyTo), ['sync-1', null, null]);
      expect(
        frames.map((frame) => frame.runs.single.id),
        everyElement('afc522fef2c0b7d5197e3a852d8617d9'),
      );
      expect(frames.map((frame) => frame.runs.single.status), [
        TaskProgressStatus.queued,
        TaskProgressStatus.running,
        TaskProgressStatus.complete,
      ]);
      expect(frames[1].runs.single.stages, [
        (
          id: 'da4c8f081ff7d84770cb0c4fa5f7564d',
          status: TaskProgressStatus.complete,
          number: 1,
        ),
        (
          id: '0f5070d5a1df8bed28088948134ac838',
          status: TaskProgressStatus.running,
          number: 2,
        ),
      ]);
    },
  );

  test(
    'unknown states stay unknown, duplicate IDs do not add rows, unsafe labels are discarded',
    () {
      final frame =
          decodeServer(
                '{"type":"task_progress","room":"main","session_id":"session","runs":['
                '{"id":"a","state":"partial","stages":[{"id":"stage","state":"later","label":"/unsafe/path"},{"id":"stage","state":"complete"}]},'
                '{"id":"a","state":"complete"},{"id":"b","state":"rejected"}]}',
              )
              as TaskProgressSnapshot;
      expect(frame.runs.map((r) => r.status), [
        TaskProgressStatus.unknown,
        TaskProgressStatus.rejected,
      ]);
      expect(frame.runs.first.stages.single, (
        id: 'stage',
        status: TaskProgressStatus.unknown,
        number: null,
      ));
      expect(frame.runs.last.stages, isEmpty);
    },
  );

  test(
    'explicit empty snapshot clears; missing or malformed fields cannot masquerade as one',
    () {
      const prefix =
          '{"type":"task_progress","room":"main","session_id":"session"';
      expect(
        (decodeServer('$prefix,"runs":[]}') as TaskProgressSnapshot).runs,
        isEmpty,
      );
      for (final tail in [
        '}',
        ',"runs":null}',
        ',"runs":[null]}',
        ',"runs":[],"in_reply_to":null}',
      ]) {
        expect(() => decodeServer('$prefix$tail'), throwsFormatException);
      }
    },
  );
}
