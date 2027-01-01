import '../core/values.dart' show webUri;

final _badAddress = RegExp(
  r'[\s\x00-\x1f\x7f\\<>"\u202a-\u202e\u2066-\u2069]|%(?![a-f\d]{2})|%(?:00|0a|0d)',
  caseSensitive: false,
);
final _authority = RegExp(r'^(?:[a-zA-Z][a-zA-Z0-9+.-]*:)?//([^/?#]*)');
final _badHost = RegExp(r'[/\\@?#\s%\x00-\x1f\x7f]');
const _tracking = {
  'utm_source',
  'utm_medium',
  'utm_campaign',
  'utm_term',
  'utm_content',
  'utm_id',
  'gclid',
  'fbclid',
  'msclkid',
  'mc_cid',
  'mc_eid',
};

Uri normalizeFeedUri(String value) {
  final uri = resolveWeb(value);
  if (uri == null) {
    throw const FormatException('请输入有效的 HTTP 或 HTTPS 地址，地址中不能包含账号密码');
  }
  return uri.removeFragment();
}

Uri? resolveWeb(String? value, [Uri? base]) {
  if (value == null || value.length > 8192) return null;
  final raw = value.trim();
  if (raw.isEmpty || _badAddress.hasMatch(raw)) return null;
  final authority = _authority.firstMatch(raw)?[1];
  if (authority != null &&
      (authority.isEmpty ||
          authority.contains('@') ||
          authority.endsWith(':'))) {
    return null;
  }
  try {
    final resolved = base == null ? raw : base.resolve(raw).toString();
    final parsed = webUri(resolved, allowHttp: true);
    if (parsed == null) return null;
    final host = Uri.decodeComponent(parsed.host);
    if (_badHost.hasMatch(host) ||
        host.startsWith('.') ||
        host.contains('..')) {
      return null;
    }
    var uri = parsed.normalizePath();
    if (uri.path.isEmpty) uri = uri.replace(path: '/');
    if (!uri.hasQuery) return uri;
    final parts = uri.query.split('&');
    parts.removeWhere((part) => _tracking.contains(_key(part)));
    if (parts.isNotEmpty) return uri.replace(query: parts.join('&'));
    final withoutQuery = uri.toString().split('?').first;
    return Uri.parse(
      uri.hasFragment ? '$withoutQuery#${uri.fragment}' : withoutQuery,
    );
  } on FormatException {
    return null;
  } on ArgumentError {
    return null;
  }
}

String _key(String part) =>
    Uri.decodeQueryComponent(part.split('=').first).toLowerCase();

final _privateKey = RegExp(
  r'(?:token|secret|password|passwd|passkey|apikey|signature|credential|authorization|sessionid|authkey|accesskey)|^(?:auth|key|sig|session|pwd|jwt|bearer|privatekey|hash|sid|userkey|feedkey|authcode|clientkey)$',
);

bool hasPrivateParameters(Uri uri) {
  for (final parameters in [uri.query, uri.fragment]) {
    for (final part in parameters.split(RegExp('[&;]'))) {
      try {
        final key = _key(part);
        final decoded = key.contains('%')
            ? Uri.decodeQueryComponent(key).toLowerCase()
            : key;
        final name = decoded.replaceAll(RegExp(r'[-_.\s\[\]]'), '');
        if (name.contains('%') || _privateKey.hasMatch(name)) return true;
      } on FormatException {
        return true;
      } on ArgumentError {
        return true;
      }
    }
  }
  return false;
}
