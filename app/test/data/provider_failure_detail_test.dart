import 'package:flutter_test/flutter_test.dart';
import 'package:app/data/provider_failure_detail.dart';

void main() {
  group('provider failure detail: channel exhaustion', () {
    test('anyrouter channel concurrency is named, not echoed', () {
      const text =
          'Channel concurrent session limit reached, please retry later '
          '(request id: 202612041309247236070208268d9d6m3CaLlZe)';
      final detail = ProviderFailureDetail.format(status: 429, reason: text);
      expect(detail, '429 — 渠道并发已满，请稍后重试');
      expect(detail, isNot(contains('202612041309247236070208268d9d6m3CaLlZe')));
    });

    test('no available channel for the group is named', () {
      const text =
          'No available channel for model gpt-6-astra-cc-format under group '
          'default (distributor) (request id: 20261204130925)';
      final detail = ProviderFailureDetail.format(status: 503, reason: text);
      expect(detail, '503 — 该模型当前无可用渠道');
    });

    test('a named type keeps its own wording', () {
      final detail = ProviderFailureDetail.format(
        status: 503,
        type: 'model_not_found',
        reason: 'No available channel for model x under group default',
      );
      expect(detail, '503 model_not_found');
    });
  });

  group('provider failure detail: ZCode quota/concurrency as invalid_request_error', () {
    test('quota exhaustion message maps to a fixed phrase, no echo', () {
      const text =
          'ZCode 额度已用尽（1005 Start Plan 余额不足，请切换模型或订阅 Coding '
          'Plan。）：该账号套餐额度已耗尽,换号或等额度重置。';
      final detail = ProviderFailureDetail.format(
        status: 400,
        type: 'invalid_request_error',
        reason: text,
      );
      expect(detail, '400 invalid_request_error — provider 额度已用尽，请切换模型或充值');
      expect(detail, isNot(contains('ZCode')));
      expect(detail, isNot(contains('1005')));
      expect(detail, isNot(contains('Start Plan')));
    });

    test('concurrency exhaustion message maps to a fixed phrase, no echo', () {
      const text =
          'ZCode 并发额度被占用（3008 user concurrency limit exceeded）：已重试 '
          '4 次、约 40s 仍未拿到额度。通常是同一个账号在别的终端/别的机器（或桌面端 '
          'ZCode）上还有请求在跑。换一个 Z-* 账号，或等那边结束后再试。';
      final detail = ProviderFailureDetail.format(
        status: 400,
        type: 'invalid_request_error',
        reason: text,
      );
      expect(detail, '400 invalid_request_error — provider 并发额度被占用，请稍后再试或换账号');
      expect(detail, isNot(contains('ZCode')));
      expect(detail, isNot(contains('3008')));
    });

    test('channel wording without a named type still wins over the concurrency phrase', () {
      final detail = ProviderFailureDetail.format(
        status: 429,
        reason: 'Channel concurrent session limit reached, please retry later',
      );
      expect(detail, '429 — 渠道并发已满，请稍后重试');
    });
  });
}
