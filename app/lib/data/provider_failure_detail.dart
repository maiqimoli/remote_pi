/// Shared trust boundary for live provider diagnostics and cached detail lines.
/// Only known types and recognizable, parameter-free provider diagnostics may
/// enter chat history. A denylist alone cannot catch unlabeled secrets or echoes.
abstract final class ProviderFailureDetail {
  static const maxInputLength = 4096;
  static const _separator = ' — ';
  static const _types = {
    'api_error',
    'authentication_error',
    'billing_error',
    'insufficient_quota',
    'insufficient_user_quota',
    'invalid_request_error',
    'model_not_found',
    'not_found_error',
    'overloaded_error',
    'permission_denied_error',
    'permission_error',
    'rate_limit_error',
    'rate_limit_exceeded',
    'request_too_large',
    'server_error',
    'service_unavailable',
    'timeout_error',
    'too_many_requests',
    'upstream_error',
  };
  static const _sessionIdMigration =
      'session-id has been removed; use x-session-id';
  static final _metadata = RegExp(r'^(?:([0-9]{3})(?: |$))?([a-z0-9_]+)?$');
  static final _controls = RegExp(r'[\p{C}\p{Zl}\p{Zp}]', unicode: true);
  // Match the whole diagnostic, with no free-text slots (IDs, URLs, keys,
  // stacks, prompt echoes, etc.). Reuse the actual wording when recognized.
  static final _englishReason = RegExp(
    r'(?:'
    r'(?:the )?(?:upstream|provider|server|service|model|API)'
    r'(?: (?:service|server|connection|stream|response|request))? '
    r'(?:is |was |has been )?(?:temporarily )?'
    r'(?:unavailable|overloaded|interrupted|timed out|closed|disconnected|returned an error)'
    r'|(?:the )?(?:request|response|stream|connection) '
    r'(?:timed out|failed|was interrupted|was closed|is too large|exceeds the size limit)'
    r'|(?:the )?(?:rate limit|quota|token limit|context length)(?: was| has been)? exceeded'
    r'|(?:an )?upstream error occurred'
    r'|too many requests|service unavailable|invalid request|authentication failed|permission denied'
    r')(?:[.;] (?:please )?try again(?: later)?)?[.!]?',
    caseSensitive: false,
  );
  static final _chineseReason = RegExp(
    r'(?:上游(?:流传输|流式传输|服务|连接)(?:已|暂时)?(?:中断|超时|不可用|过载)'
    r'|请求(?:超时|过大|次数过多|过于频繁)|服务暂时不可用)(?:[。，；]请稍后重试)?[。！]?',
  );

  static String? _safeReason(Object? value) {
    if (value is! String || value.length > 240 || _controls.hasMatch(value)) {
      return null;
    }
    final reason = value.trim();
    if (reason == _sessionIdMigration ||
        _englishReason.matchAsPrefix(reason)?.end == reason.length ||
        _chineseReason.matchAsPrefix(reason)?.end == reason.length) {
      return reason;
    }
    return null;
  }

  static final _quotaAmounts = RegExp(
    r'user quota:\s*[＄$]?\s*([0-9.]+).*?need quota:\s*[＄$]?\s*([0-9.]+)',
    caseSensitive: false,
  );

  /// new-api / one-api style pre-consume failures. Only the two amounts are
  /// echoed — request ids, keys and free text stay out of history.
  static String? _quotaReason(Object? reason, Object? code, Object? type) {
    final c = code is String ? code.toLowerCase() : '';
    final ty = type is String ? type.toLowerCase() : '';
    final m = reason is String ? reason : '';
    // fromStored re-formats our own output; keep it verbatim.
    if (m.startsWith('额度不足')) return m;
    final hit = c.contains('quota') ||
        ty.contains('quota') ||
        m.toLowerCase().contains('quota failed') ||
        m.toLowerCase().contains('insufficient') ||
        // Chinese quota exhaustion wording (e.g. ZCode/中转站 failures
        // wrapped as invalid_request_error): no free text is echoed —
        // the fixed phrase below is the only output.
        m.contains('额度已用尽') ||
        m.contains('额度已耗尽') ||
        m.contains('余额不足') ||
        m.contains('套餐额度');
    if (!hit) return null;
    final amounts = _quotaAmounts.firstMatch(m);
    if (amounts != null) {
      return '额度不足：余额 ${amounts[1] ?? ''}，需 ${amounts[2] ?? ''}';
    }
    return 'provider 额度已用尽，请切换模型或充值';
  }

  static final _rateLimit = RegExp(r'rate[\s_-]?limit|too many requests', caseSensitive: false);

  static final _streamBroken = RegExp(
    r'stream ended (?:without|before) a (?:stop reason|terminal response event)'
    r'|stream ended unexpectedly|response stream (?:closed|interrupted)',
    caseSensitive: false,
  );
  static final _aborted = RegExp(
    r'operation was aborted|operation aborted|request (?:was )?aborted',
    caseSensitive: false,
  );
  static final _timedOut = RegExp(
    r'request timed out|timed out|timeout',
    caseSensitive: false,
  );
  static final _noCapacity = RegExp(
    r'no_capacity|high demand|cannot process your request|no available capacity',
    caseSensitive: false,
  );

  /// Plain-text diagnostics that carry no status code and no type. Only a
  /// fixed Chinese phrase is produced, so nothing upstream can leak through.
  static String? _plainHint(Object? reason, String? typeStr) {
    if (reason is! String || typeStr != null) return null;
    if (reason.contains('上游流中断') ||
        reason.contains('请求被中断') ||
        reason.contains('请求超时') ||
        reason.contains('上游暂无容量')) {
      return reason;
    }
    if (_streamBroken.hasMatch(reason)) return '上游流中断，未收到结束标记';
    if (_aborted.hasMatch(reason)) return '请求被中断';
    if (_noCapacity.hasMatch(reason)) return '上游暂无容量，请稍后重试';
    if (_timedOut.hasMatch(reason)) return '请求超时';
    return null;
  }

  static final _channelFull = RegExp(
    r'concurrent session limit|concurrent limit reached|no available channel'
    r'|无可用渠道|并发(?:已满|上限)',
    caseSensitive: false,
  );

  /// Provider-side channel exhaustion: either every channel for the model is
  /// busy, or the key's group has no channel for that model at all.
  static String? _channelReason(Object? reason, String? typeStr) {
    if (reason is! String) return null;
    if (reason.contains('渠道并发已满') || reason.contains('无可用渠道')) {
      return reason;
    }
    // Concurrency exhaustion arriving under a typed error (e.g. ZCode
    // "user concurrency limit exceeded" wrapped as invalid_request_error):
    // fixed phrase only — account/terminal details stay out of history.
    if (reason.contains('并发额度') ||
        reason.contains('并发上限') ||
        reason.contains('并发额度被占用') ||
        reason.contains('concurrency limit')) {
      return 'provider 并发额度被占用，请稍后再试或换账号';
    }
    // The rest of the channel heuristics only apply to untyped failures.
    if (typeStr != null) return null;
    final hit = _channelFull.firstMatch(reason);
    if (hit == null) return null;
    return hit.group(0)!.toLowerCase().contains('channel') &&
            hit.group(0)!.toLowerCase().startsWith('no available')
        ? '该模型当前无可用渠道'
        : '渠道并发已满，请稍后重试';
  }

  /// Provider throttling (e.g. 'exceeded token rate limit', 429).
  ///
  /// A named rate-limit type is trusted on its own; otherwise free text only
  /// counts when no other type was recognized, so an unrelated failure that
  /// merely mentions throttling keeps its own wording.
  static String? _rateLimitReason(
    Object? reason,
    Object? code,
    Object? type,
    String? typeStr,
  ) {
    final c = code is String ? code.toLowerCase() : '';
    final ty = type is String ? type.toLowerCase() : '';
    final m = reason is String ? reason : '';
    if (m.startsWith('已达速率限制')) return m;
    final named = c.contains('rate_limit') || ty.contains('rate_limit');
    final hit = named || (typeStr == null && _rateLimit.hasMatch(m));
    return hit ? '已达速率限制' : null;
  }

  static String? format({
    int? status,
    Object? type,
    Object? reason,
    Object? code,
  }) {
    String? typeStr;
    if (type is String && _types.contains(type)) typeStr = type;
    if (typeStr == null && code is String && _types.contains(code)) {
      typeStr = code;
    }
    final metadata = [
      if (status != null && status >= 400 && status <= 599) '$status',
      ?typeStr,
    ].join(' ');
    final quota = _quotaReason(reason, code, type);
    if (quota != null) {
      return metadata.isEmpty ? quota : '$metadata$_separator$quota';
    }
    final safeReason = _safeReason(reason);
    if (safeReason != null) {
      return metadata.isEmpty ? safeReason : '$metadata$_separator$safeReason';
    }
    // Throttling that the whitelist cannot recognize verbatim.
    final plain = _plainHint(reason, typeStr);
    if (plain != null) {
      return metadata.isEmpty ? plain : '$metadata$_separator$plain';
    }
    final channel = _channelReason(reason, typeStr);
    if (channel != null) {
      return metadata.isEmpty ? channel : '$metadata$_separator$channel';
    }
    final throttled = _rateLimitReason(reason, code, type, typeStr);
    if (throttled != null) {
      return metadata.isEmpty ? throttled : '$metadata$_separator$throttled';
    }
    // No whitelisted wording and no known type: hint the bare status code.
    final hint = typeStr == null ? _statusHint(status) : null;
    if (hint != null) {
      return metadata.isEmpty ? hint : '$metadata$_separator$hint';
    }
    return metadata.isEmpty ? null : metadata;
  }

  static String? _statusHint(int? status) => switch (status) {
    401 => '凭据无效',
    402 => '账户余额不足',
    403 => '无访问权限',
    404 => '模型或接口不存在',
    408 => '上游超时',
    413 => '请求体过大',
    429 => '请求过于频繁',
    431 => '请求头过大',
    500 => '上游内部错误',
    502 => '上游网关错误',
    503 => '上游不可用',
    504 => '上游网关超时',
    _ => null,
  };

  static String? fromStored(Object? value) {
    if (value is! String || value.length > maxInputLength) return null;
    final separator = value.indexOf(_separator);
    if (separator == -1) {
      final reason = _safeReason(value);
      if (reason != null) return reason;
    }
    final metadata = separator == -1 ? value : value.substring(0, separator);
    final match = _metadata.firstMatch(metadata);
    if (match == null || match.end != metadata.length) return null;
    return format(
      status: int.tryParse(match[1] ?? ''),
      type: match[2],
      reason: separator == -1
          ? null
          : value.substring(separator + _separator.length),
    );
  }
}
