import 'values.dart';

Uri serverOrigin(String raw, {bool local = false}) {
  final address = requireWeb(raw.trim(), local: local);
  if (address.hasFragment ||
      address.hasQuery ||
      (address.path.isNotEmpty && address.path != '/')) {
    throw const FormatException('请仅填写服务的协议、域名与端口');
  }
  return Uri.parse(address.origin);
}

class ReaderConfig {
  const ReaderConfig({
    this.api,
    this.site,
    this.feedback,
    this.market,
    this.updates,
    this.updateChannel = 'direct',
    this.version = '1.0.0-dev.1',
    this.commit = '',
  });
  final Uri? api;
  final Uri? site;
  final Uri? feedback;
  final Uri? market;
  final Uri? updates;
  final String updateChannel;
  final String version;
  final String commit;

  bool get sample => api == null;
  Uri get readingOrigin => api ?? Uri.parse('https://api.tidetrace.example');
  Uri? get updateOrigin => updates ?? site;

  factory ReaderConfig.environment() {
    Uri? optional(String value) => value.isEmpty ? null : serverOrigin(value);
    return ReaderConfig(
      api: optional(const String.fromEnvironment('TIDETRACE_API')),
      site: optional(const String.fromEnvironment('TIDETRACE_SITE')),
      feedback: optional(const String.fromEnvironment('TIDETRACE_FEEDBACK')),
      market: optional(const String.fromEnvironment('TIDETRACE_MARKET')),
      updates: optional(const String.fromEnvironment('TIDETRACE_UPDATES')),
      updateChannel: const String.fromEnvironment(
        'TIDETRACE_UPDATE_CHANNEL',
        defaultValue: 'direct',
      ),
      version: const String.fromEnvironment(
        'TIDETRACE_VERSION',
        defaultValue: '1.0.0-dev.1',
      ),
      commit: const String.fromEnvironment('TIDETRACE_COMMIT'),
    );
  }

  String? linkedItem(Uri link) {
    if (!link.hasAuthority ||
        link.host.isEmpty ||
        link.userInfo.isNotEmpty ||
        link.hasQuery ||
        link.hasFragment ||
        link.authority.contains('@')) {
      return null;
    }
    final custom = link.scheme == 'tidetrace' && !link.hasPort;
    if (!custom && (link.scheme != 'https' || link.origin != site?.origin)) {
      return null;
    }
    final parts = [if (custom) link.host, ...link.pathSegments];
    if (parts.length == 3 && parts.last.isEmpty) parts.removeLast();
    if (parts.length != 2 ||
        !const {'deals', 'article', 'event'}.contains(parts.first)) {
      return null;
    }
    try {
      return identifier(parts.last);
    } on FormatException {
      return null;
    }
  }
}
