import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:dio/dio.dart';

import 'network.dart';
import 'values.dart';

String clientPlatform() {
  if (Platform.isAndroid) return 'android';
  if (Platform.isIOS) return 'ios';
  if (Platform.isWindows) return 'windows';
  if (Platform.isMacOS) return 'macos';
  if (Platform.isLinux) return 'linux';
  throw const UserProblem('当前平台暂不支持更新检查');
}

String clientArchitecture() {
  final abi = Abi.current().toString();
  if (abi.endsWith('_arm64')) return 'arm64';
  if (abi.endsWith('_x64')) return 'x64';
  throw const UserProblem('当前设备架构暂不支持更新检查');
}

bool updateArchitectureMatches(String released, String current) {
  final aliases = switch (current) {
    'arm64' => const {'arm64', 'aarch64'},
    'x64' => const {'x64', 'x86_64', 'amd64'},
    _ => const <String>{},
  };
  return released
      .split(RegExp(r'\s+'))
      .any((architecture) => aliases.contains(architecture.toLowerCase()));
}

final class ClientVersion implements Comparable<ClientVersion> {
  const ClientVersion._(
    this.major,
    this.minor,
    this.patch,
    this.preRelease,
    this._label,
  );

  factory ClientVersion.parse(String value) {
    final match = RegExp(
      r'^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?(?:\+[0-9A-Za-z-]+)?$',
    ).firstMatch(value);
    if (match == null) throw const FormatException('客户端版本格式无效');
    final preRelease = match[4];
    if (preRelease != null && preRelease.length > 40) {
      throw const FormatException('客户端预发布标识过长');
    }
    return ClientVersion._(
      int.parse(match[1]!),
      int.parse(match[2]!),
      int.parse(match[3]!),
      preRelease?.split('.'),
      value,
    );
  }

  final int major;
  final int minor;
  final int patch;
  final List<String>? preRelease;
  final String _label;

  @override
  String toString() => _label;

  @override
  int compareTo(ClientVersion other) {
    for (final pair in [
      (major, other.major),
      (minor, other.minor),
      (patch, other.patch),
    ]) {
      final result = pair.$1.compareTo(pair.$2);
      if (result != 0) return result;
    }
    if (preRelease == null) return other.preRelease == null ? 0 : 1;
    if (other.preRelease == null) return -1;
    final length = preRelease!.length < other.preRelease!.length
        ? preRelease!.length
        : other.preRelease!.length;
    for (var index = 0; index < length; index++) {
      final left = preRelease![index];
      final right = other.preRelease![index];
      final leftNumber = int.tryParse(left);
      final rightNumber = int.tryParse(right);
      final result = leftNumber != null && rightNumber != null
          ? leftNumber.compareTo(rightNumber)
          : leftNumber == null && rightNumber == null
          ? left.compareTo(right)
          : leftNumber == null
          ? 1
          : -1;
      if (result != 0) return result;
    }
    return preRelease!.length.compareTo(other.preRelease!.length);
  }
}

final class UpdateRelease {
  const UpdateRelease._({
    required this.platform,
    required this.arch,
    required this.version,
    required this.channel,
    required this.releasedAt,
    required this.commit,
    required this.url,
    required this.notesUrl,
    required this.supportsDealLinks,
    this.sha256,
    this.size,
  });

  final String platform;
  final String arch;
  final ClientVersion version;
  final String channel;
  final DateTime releasedAt;
  final String commit;
  final Uri url;
  final Uri notesUrl;
  final bool supportsDealLinks;
  final String? sha256;
  final int? size;
}

final class UpdateManifest {
  const UpdateManifest._(this.revision, this.generatedAt, this.releases);
  final int revision;
  final DateTime generatedAt;
  final List<UpdateRelease> releases;

  factory UpdateManifest.parse(List<int> bytes) {
    if (bytes.length > 512 * 1024) {
      throw const FormatException('更新清单超过大小限制');
    }
    final data = jsonObject(jsonDecode(utf8.decode(bytes)), '更新清单');
    _only(data, const {'schemaVersion', 'revision', 'generatedAt', 'releases'});
    if (data['schemaVersion'] != 1) {
      throw const FormatException('更新清单主版本不兼容');
    }
    final revision = data.positive('revision');
    final generatedAt = _catalogTime(data, 'generatedAt');
    final items = data.objects('releases', required: true);
    if (items.length > 100) throw const FormatException('更新条目过多');
    final releases = <UpdateRelease>[];
    final identities = <(String, String, String, String)>{};
    for (final item in items) {
      final release = _release(item);
      if (release.releasedAt.isAfter(generatedAt)) {
        throw const FormatException('更新目录生成时间早于版本发布日期');
      }
      final identity = (
        release.platform,
        release.arch,
        release.version.toString(),
        release.channel,
      );
      if (!identities.add(identity)) {
        throw const FormatException('同一平台与渠道存在重复版本');
      }
      releases.add(release);
    }
    return UpdateManifest._(revision, generatedAt, releases);
  }

  static DateTime _catalogTime(Json data, String key) {
    final value = data.str(key);
    if (!RegExp(
      r'^\d{4}-\d{2}-\d{2}T\d\d:\d\d:\d\d(?:\.\d{3})?Z$',
    ).hasMatch(value)) {
      throw FormatException('$key 需要 UTC 秒或毫秒时间');
    }
    return data.requiredTime(key);
  }

  static UpdateRelease _release(Json data) {
    const fields = {
      'platform',
      'arch',
      'version',
      'channel',
      'releasedAt',
      'commit',
      'url',
      'notesUrl',
      'supportsDealLinks',
      'sha256',
      'size',
    };
    _only(data, fields);
    final platform = data.require('platform', limit: 16);
    if (!const {
      'android',
      'ios',
      'windows',
      'macos',
      'linux',
    }.contains(platform)) {
      throw const FormatException('更新平台不受支持');
    }
    final arch = data.require('arch', limit: 16);
    final version = ClientVersion.parse(data.require('version', limit: 64));
    final channel = data.require('channel', limit: 16);
    if (!const {'direct', 'store'}.contains(channel)) {
      throw const FormatException('更新渠道不受支持');
    }
    final commit = data.require('commit', limit: 40);
    if (!RegExp(r'^[a-f0-9]{40}$').hasMatch(commit)) {
      throw const FormatException('更新提交标识无效');
    }
    final url = _https(data, 'url');
    final notesUrl = _https(data, 'notesUrl');
    final digest = data.str('sha256');
    final size = data.integer('size');
    if (channel == 'direct') {
      if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(digest) || size <= 0) {
        throw const FormatException('直装包缺少摘要或大小');
      }
      if (!url.path.split('/').contains(data.str('version'))) {
        throw const FormatException('直装包地址未按版本隔离');
      }
    } else if (data.containsKey('sha256') || data.containsKey('size')) {
      throw const FormatException('商店条目不能携带直装包摘要');
    }
    if (data['supportsDealLinks'] is! bool) {
      throw const FormatException('缺少深链能力标识');
    }
    return UpdateRelease._(
      platform: platform,
      arch: arch,
      version: version,
      channel: channel,
      releasedAt: _catalogTime(data, 'releasedAt'),
      commit: commit,
      url: url,
      notesUrl: notesUrl,
      supportsDealLinks: data.flag('supportsDealLinks'),
      sha256: channel == 'direct' ? digest : null,
      size: channel == 'direct' ? size : null,
    );
  }

  static final _publicHost = RegExp(
    r'^(?:[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,}$',
  );
  static const _localDomains = {
    'localhost',
    'local',
    'internal',
    'lan',
    'home',
    'corp',
  };

  static Uri _https(Json data, String field) {
    final value = data.require(field, limit: 2048);
    final uri = webUri(value);
    if (uri == null ||
        uri.hasQuery ||
        uri.hasFragment ||
        !_publicHost.hasMatch(uri.host) ||
        _localDomains.contains(uri.host.split('.').last)) {
      throw FormatException('$field 必须是无查询参数的公开 HTTPS 地址');
    }
    return uri;
  }

  static void _only(Json data, Set<String> fields) {
    final unknown = data.keys.toSet().difference(fields);
    final missing = fields.difference(data.keys.toSet()).difference(const {
      'sha256',
      'size',
    });
    if (unknown.isNotEmpty || missing.isNotEmpty) {
      throw const FormatException('更新条目字段不完整或含未知字段');
    }
  }
}

final class UpdateService {
  UpdateService(this.transport, this.origin);
  final Transport transport;
  final Uri origin;

  Future<UpdateRelease?> check({
    required String platform,
    required String arch,
    required String currentVersion,
    String channel = 'direct',
    CancelToken? cancel,
  }) async {
    final response = await transport.get(
      origin.resolve('/v1/releases.json'),
      limit: 512 * 1024,
      cancel: cancel,
    );
    final manifest = UpdateManifest.parse(response.ensureOk().bytes);
    final current = ClientVersion.parse(currentVersion);
    final candidates = manifest.releases
        .where(
          (release) =>
              release.platform == platform &&
              updateArchitectureMatches(release.arch, arch) &&
              release.channel == channel &&
              release.version.compareTo(current) > 0,
        )
        .toList();
    if (candidates.isEmpty) return null;
    candidates.sort((left, right) {
      final order = right.version.compareTo(left.version);
      return order != 0 ? order : right.releasedAt.compareTo(left.releasedAt);
    });
    return candidates.first;
  }
}
