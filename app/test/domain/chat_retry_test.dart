import 'package:app/domain/session_state.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const prompt = UserMsg(id: 'u', text: 'original');
  const failure = AssistantMsg(
    id: 'notice',
    text: '',
    failure: MessageFailure.providerError,
    retryUserId: 'u',
  );
  const notSent = UserMsg(
    id: 'offline',
    text: 'not sent',
    localOrigin: true,
    status: UserMsgStatus.notSent,
  );

  test('density step 4: requires a definite latest original', () {
    expect(retryableLastUserMessage([prompt, failure]), same(prompt));
    expect(retryableLastUserMessage([prompt, notSent]), same(notSent));
    for (final status in [
      UserMsgStatus.pending,
      UserMsgStatus.unconfirmed,
      UserMsgStatus.failed,
    ]) {
      expect(
        retryableLastUserMessage([prompt.copyWith(status: status), failure]),
        isNull,
      );
      expect(
        retryableLastUserMessage([
          prompt,
          failure,
          notSent.copyWith(status: status),
        ]),
        isNull,
      );
    }
    for (final messages in <List<ChatMessage>>[
      [failure],
      [prompt, prompt, failure],
      [prompt, failure, const UserMsg(id: 'new', text: 'newer')],
      [prompt, failure, const AssistantMsg(id: 'ok', text: 'success')],
      [prompt, const CompactionMsg(id: 'compacted', summary: ''), failure],
      [
        prompt,
        const AssistantMsg(
          id: 'legacy',
          text: '',
          failure: MessageFailure.providerError,
        ),
      ],
      [
        prompt,
        const AssistantMsg(
          id: 'internal',
          text: '',
          failure: MessageFailure.chatError,
          retryUserId: 'u',
        ),
      ],
      [prompt.copyWith(steering: true), failure],
      [notSent.copyWith(localOrigin: false)],
    ]) {
      expect(retryableLastUserMessage(messages), isNull, reason: '$messages');
    }
  });
}
