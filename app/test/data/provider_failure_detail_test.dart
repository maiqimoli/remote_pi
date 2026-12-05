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
}
