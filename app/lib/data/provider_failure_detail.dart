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
    'invalid_request_error',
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

  static String? format({int? status, Object? type, Object? reason}) {
    final metadata = [
      if (status != null && status >= 400 && status <= 599) '$status',
      if (type is String && _types.contains(type)) type,
    ].join(' ');
    final safeReason = _safeReason(reason);
    if (safeReason == null) return metadata.isEmpty ? null : metadata;
    return metadata.isEmpty ? safeReason : '$metadata$_separator$safeReason';
  }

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
