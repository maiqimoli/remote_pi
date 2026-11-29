import 'package:app/data/local/records/message_record.dart';
import 'package:app/domain/session_state.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('provider detail: hydration revalidates the display string', () {
    const reason = 'session-id has been removed; use x-session-id';
    const prefix = '422 invalid_request_error';
    const provider = {
      'id': 'error_u1',
      'seq': 1,
      'role': 'assistant',
      'ts': 1,
      'failure': 'providerError',
      'failure_code': 'provider_error',
    };
    for (final (input, expected) in <(Object?, String?)>[
      for (final value in [
        '422',
        'invalid_request_error',
        prefix,
        reason,
        '422 — $reason',
        'invalid_request_error — $reason',
        '$prefix — $reason',
        'upstream_error — 上游流传输中断',
        '429 too_many_requests — Rate limit exceeded. Please try again later.',
        'Request timed out',
      ])
        (value, value),
      ('$prefix — Bearer sk-private-token', prefix),
      ('$prefix — $reason\n#0 private stack', prefix),
      ('$prefix — Rate limit exceeded. You asked: private prompt', prefix),
      (
        '$prefix — Rate limit exceeded: https://vendor.invalid/path?key=private',
        prefix,
      ),
      ('$prefix — QWxhZGRpbjpvcGVuIHNlc2FtZTEyMzQ1Ng==', prefix),
      ('$prefix — Request timed out\u200b', prefix),
      ('$prefix — {"message":"Request timed out"}', prefix),
      ('$prefix\n', null),
      ('req_private123', null),
      ('422 private_secret', '422'),
      ('599 req_private123 — https://vendor.invalid/?key=private', '599'),
      ('600', null),
      ('x' * 10000, null),
      ({'message': reason}, null),
      (null, null),
    ]) {
      final restored = MessageRecord.fromJson({
        ...provider,
        'failure_detail': input,
      }).copyWith(seq: 3);
      expect(restored.failureDetail, expected);
      expect(restored.toJson()['failure_detail'], expected);
      expect(restored.toJson().containsKey('failure_detail'), expected != null);
    }

    for (final override in <Map<String, dynamic>>[
      {'failure': 'chatError', 'failure_code': 'internal_error'},
      {'failure': 'providerRestriction'},
      {'failure_code': 'unknown'},
      {'failure_code': null},
      {'failure': null},
      {'role': 'user'},
    ]) {
      final restored = MessageRecord.fromJson({
        ...provider,
        ...override,
        'failure_detail': '$prefix — $reason',
      });
      expect(restored.toJson().containsKey('failure_detail'), isFalse);
    }
  });

  test('provider detail: assistant equality includes the detail', () {
    const notice = AssistantMsg(
      id: 'error_u1',
      text: '',
      failure: MessageFailure.providerError,
      failureCode: MessageFailureCode.providerError,
    );
    const detailed = AssistantMsg(
      id: 'error_u1',
      text: '',
      failure: MessageFailure.providerError,
      failureCode: MessageFailureCode.providerError,
      failureDetail: '422',
    );
    expect(notice, isNot(detailed));
  });

  test('failure metadata round trips and old JSON remains compatible', () {
    final old = {
      'id': 'a',
      'seq': 1,
      'role': 'assistant',
      'text': 'hello',
      'ts': 1,
    };
    expect(MessageRecord.fromJson(old).failure, isNull);
    final row = MessageRecord(
      id: 'error_u1',
      seq: 2,
      role: MsgRole.assistant,
      failure: MessageFailure.providerRestriction,
      failureTurnId: 'u1',
      ts: DateTime(2026),
    );
    final legacyNotice = row.toJson();
    final restored = MessageRecord.fromJson(legacyNotice).copyWith(seq: 3);
    expect(restored.failure, MessageFailure.providerRestriction);
    expect(restored.failureCode, isNull);
    expect(restored.toJson().containsKey('failure_code'), isFalse);
    expect(restored.failureTurnId, 'u1');
    expect((restored.toChatMessage() as AssistantMsg).failure, row.failure);
    for (final entry in [
      ('chatError', MessageFailure.chatError, MessageFailureCode.internalError),
      (
        'providerError',
        MessageFailure.providerError,
        MessageFailureCode.providerError,
      ),
    ]) {
      final (serialized, failure, code) = entry;
      final notice = MessageRecord.fromJson({
        ...legacyNotice,
        'failure': serialized,
        'failure_code': code.code,
      }).copyWith(seq: 3);
      expect(notice.toJson()['failure_code'], code.code);
      expect(notice.failureTurnId, 'u1');
      final projected = notice.toChatMessage() as AssistantMsg;
      expect(projected.failure, failure);
      expect(projected.failureCode, code);
      expect(
        projected,
        isNot(AssistantMsg(id: notice.id, text: '', failure: failure)),
      );
      final withoutCode = MessageRecord.fromJson({
        ...legacyNotice,
        'failure': serialized,
      });
      expect(withoutCode.failure, failure);
      expect(withoutCode.failureCode, isNull);
      expect(withoutCode.toJson().containsKey('failure_code'), isFalse);
    }
    for (final unsafe in [
      'private-request-id',
      123,
      {'details': 'raw'},
    ]) {
      final notice = MessageRecord.fromJson({
        ...legacyNotice,
        'failure': 'chatError',
        'failure_code': unsafe,
      });
      expect(notice.failure, MessageFailure.chatError);
      expect(notice.failureCode, isNull);
      expect(notice.toJson().containsKey('failure_code'), isFalse);
    }
    expect(
      MessageRecord.fromJson({...old, 'failure': 'futureReason'}).failure,
      isNull,
    );
  });
}
