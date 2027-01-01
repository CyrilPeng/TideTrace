part of 'plugin_sdk.dart';

const _defaultWorkshopRadius = 20;
const _workshopHistoryLimit = 100;

final class _WorkshopRevision {
  const _WorkshopRevision(this.project, this.radius);

  final PluginProject project;
  final num radius;

  Json toJson() => {'source': base64Encode(project.bytes), 'radius': radius};
}

num _workshopRadius(Object? value) {
  _range(value, 'radius', 0, 48);
  return value as num;
}

String _creativeInstruction(String value) {
  final controls = value.replaceAll(RegExp(r'[\t\n\r]'), '');
  _check(
    value.trim().isNotEmpty &&
        value.runes.length <= 4000 &&
        !_control.hasMatch(controls),
    'TEXT',
    'instruction',
    '创作需求须为 1–4000 字的文本',
  );
  return value;
}

final class PluginWorkshop {
  PluginWorkshop(PluginProject project)
    : this._([_WorkshopRevision(project, _defaultWorkshopRadius)], 0);

  PluginWorkshop._(this._revisions, this._position);

  factory PluginWorkshop.fromJson(Json json) {
    final data = _fields(
      json,
      'workshop',
      {'schemaVersion', 'history', 'index'},
      {'radius'},
    );
    _integer(data['schemaVersion'], 'schemaVersion');
    final savedRadius = data.containsKey('radius')
        ? _workshopRadius(data['radius'])
        : _defaultWorkshopRadius;
    final rawHistory = data['history'];
    _check(
      rawHistory is List &&
          rawHistory.isNotEmpty &&
          rawHistory.length <= _workshopHistoryLimit,
      'STATE',
      'history',
      '工坊历史须包含 1–$_workshopHistoryLimit 个修订',
    );
    final revisions = <_WorkshopRevision>[];
    for (final raw in rawHistory as List) {
      final record = _fields(raw, 'history', {'source'}, {'radius'});
      final project = PluginProject.parse(
        _savedBytes(record['source'], _artifactLimit),
      );
      final radius = record.containsKey('radius')
          ? _workshopRadius(record['radius'])
          : savedRadius;
      if (revisions.isNotEmpty) {
        final first = revisions.first.project.manifest;
        _check(
          project.manifest.id == first.id &&
              project.manifest.kind == first.kind,
          'STATE',
          'history',
          '工坊历史必须属于同一个插件',
        );
      }
      revisions.add(_WorkshopRevision(project, radius));
    }
    final index = data['index'];
    _check(
      index is int && index >= 0 && index < revisions.length,
      'RANGE',
      'index',
      '工坊历史位置无效',
    );
    if (data.containsKey('radius')) {
      _check(
        savedRadius == revisions[index as int].radius,
        'STATE',
        'radius',
        '当前圆角与历史记录不符',
      );
    }
    return PluginWorkshop._(revisions, index as int);
  }

  final List<_WorkshopRevision> _revisions;
  int _position;
  Object? _activeOperation;
  CancelToken? _activeToken;
  PluginProblem? _lastError;

  PluginProject get current => _revisions[_position].project;
  num get radius => _revisions[_position].radius;
  int get revision => _position;
  bool get canUndo => _position > 0;
  bool get canRedo => _position + 1 < _revisions.length;
  bool get isGenerating => _activeOperation != null;
  PluginProblem? get error => _lastError;
  PluginProblem? get lastError => _lastError;
  List<PluginProject> get revisions =>
      List.unmodifiable(_revisions.map((entry) => entry.project));
  List<PluginProject> get history => revisions;

  Json get overrides {
    _requireTheme();
    return <String, dynamic>{...current.theme!, 'radius': radius};
  }

  Json get themeOverrides {
    _requireTheme();
    return <String, dynamic>{...current.theme!};
  }

  PluginChanges get changes {
    if (_position == 0) {
      return PluginChanges._(
        [],
        current.manifest.permissions,
        current.manifest.permissions,
      );
    }
    final previous = _revisions[_position - 1];
    final result = current.changesFrom(previous.project);
    if (previous.radius == radius) return result;
    return PluginChanges._(
      [...result.fields, 'radius'],
      previous.project.manifest.permissions,
      current.manifest.permissions,
    );
  }

  Json toJson() => {
    'schemaVersion': 1,
    'index': _position,
    'radius': radius,
    'history': [for (final entry in _revisions) entry.toJson()],
  };

  void _requireTheme() {
    _check(
      current.manifest.kind == 'theme' && current.theme != null,
      'KIND',
      'theme',
      '请选择主题插件',
    );
  }

  void _requireShare() {
    _check(
      current.manifest.kind == 'share' && current.template != null,
      'KIND',
      'share',
      '请选择分享插件',
    );
  }

  PluginProject _guard(PluginProject Function() action) {
    try {
      return action();
    } on PluginProblem catch (problem) {
      _lastError = problem;
      rethrow;
    }
  }

  PluginProject _commit(PluginProject project, num nextRadius) {
    final previous = _revisions[_position];
    if (previous.project.digest == project.digest &&
        previous.radius == nextRadius) {
      _lastError = null;
      return current;
    }
    if (canRedo) _revisions.removeRange(_position + 1, _revisions.length);
    _revisions.add(_WorkshopRevision(project, nextRadius));
    if (_revisions.length > _workshopHistoryLimit) {
      _revisions.removeAt(0);
    } else {
      _position++;
    }
    _lastError = null;
    return current;
  }

  PluginProject editTheme(Json values, {num? radius}) {
    return _guard(() {
      _requireTheme();
      final nextRadius = radius == null ? this.radius : _workshopRadius(radius);
      final merged = <String, dynamic>{...current.theme!, ...values};
      final checked = _theme(merged);
      final projectJson = current.toJson();
      projectJson['theme'] = checked;
      return _commit(PluginProject.fromJson(projectJson), nextRadius);
    });
  }

  PluginProject pasteTheme(String source) {
    return _guard(() {
      _requireTheme();
      final theme = _theme(_decode(utf8.encode(source)));
      final projectJson = current.toJson();
      projectJson['theme'] = theme;
      return _commit(PluginProject.fromJson(projectJson), radius);
    });
  }

  PluginProject editShare(String template) {
    return _guard(() {
      _requireShare();
      final permissions = _sharePermissions(template);
      final projectJson = current.toJson();
      projectJson['manifest'] = {
        ...current.manifest.toJson(),
        'permissions': permissions,
      };
      projectJson['share'] = {'template': template};
      return _commit(PluginProject.fromJson(projectJson), radius);
    });
  }

  PluginProject undo() {
    if (!canUndo) return current;
    _position--;
    _lastError = null;
    return current;
  }

  PluginProject redo() {
    if (!canRedo) return current;
    _position++;
    _lastError = null;
    return current;
  }

  Json _parameters() {
    if (current.manifest.kind == 'theme') {
      return <String, dynamic>{...current.theme!};
    }
    return <String, dynamic>{'template': current.template};
  }

  String _systemPrompt() {
    if (current.manifest.kind == 'theme') {
      return '你是 TideTrace 插件工坊的主题编辑器。'
          '只输出一个 JSON 对象，不要 Markdown、解释或其他字段。'
          '对象必须包含 seed，只能包含 seed、background、text、fontSize、lineHeight。'
          '颜色使用 #RRGGBB，fontSize 为 12–32，lineHeight 为 1.2–2.4，'
          '正文与背景对比度至少 4.5:1。不要输出 manifest、权限、脚本、链接或安装信息。'
          '当前受限参数：${jsonEncode(_parameters())}';
    }
    return '你是 TideTrace 插件工坊的分享模板编辑器。'
        '只输出一个 JSON 对象，形如 {"template":"{title}\\n{url}"}，不要 Markdown 或解释。'
        'template 只能是纯文本，必须包含 {title} 和 {url}，可选 {author}，'
        '不能包含其他占位符、脚本、远程链接或控制字符。不要输出 manifest 或权限。'
        '当前受限参数：${jsonEncode(_parameters())}';
  }

  String externalPrompt(String instruction) {
    final cleanInstruction = _creativeInstruction(instruction);
    return '${_systemPrompt()}\n\n创作需求：\n$cleanInstruction\n\n'
        '请根据需求修改受限参数，并严格遵守上述输出格式。';
  }

  Object _begin(CancelToken token) {
    _activeToken?.cancel();
    final operation = Object();
    _activeOperation = operation;
    _activeToken = token;
    return operation;
  }

  bool _active(Object operation, CancelToken token) =>
      identical(_activeOperation, operation) && !token.isCancelled;

  void _finish(Object operation) {
    if (!identical(_activeOperation, operation)) return;
    _activeOperation = null;
    _activeToken = null;
  }

  void cancel() {
    final token = _activeToken;
    _activeOperation = null;
    _activeToken = null;
    token?.cancel();
  }

  PluginProject _generatedProject(PluginProject base, String content) {
    if (base.manifest.kind == 'theme') {
      final theme = _theme(_decode(utf8.encode(content)));
      final projectJson = base.toJson();
      projectJson['theme'] = theme;
      return PluginProject.fromJson(projectJson);
    }
    String template = content;
    Json? value;
    try {
      value = _decode(utf8.encode(content));
    } on PluginProblem {
      value = null;
    }
    if (value != null) {
      final share = _fields(value, 'share', {'template'});
      template = share.str('template');
    }
    final permissions = _sharePermissions(template);
    final projectJson = base.toJson();
    projectJson['manifest'] = {
      ...base.manifest.toJson(),
      'permissions': permissions,
    };
    projectJson['share'] = {'template': template};
    return PluginProject.fromJson(projectJson);
  }

  Future<PluginProject> generate(
    Transport transport,
    WorkshopModel model,
    String instruction, {
    required bool confirmed,
    String? apiKey,
    CancelToken? cancel,
  }) async {
    Object? operation;
    CancelToken? token;
    _WorkshopRevision? base;
    try {
      _check(confirmed, 'CONSENT', 'confirmed', '请确认本次模型接收方、操作和费用提示');
      final cleanInstruction = _creativeInstruction(instruction);
      model._validateKey(apiKey);
      token = cancel ?? CancelToken();
      base = _revisions[_position];
      final startingPosition = _position;
      operation = _begin(token);
      _lastError = null;
      final content = await model._complete(
        transport,
        systemPrompt: _systemPrompt(),
        instruction: cleanInstruction,
        confirmed: confirmed,
        apiKey: apiKey,
        cancel: token,
      );
      _check(_active(operation, token), 'CANCELLED', 'request', '生成请求已取消');
      _check(
        startingPosition == _position && identical(base, _revisions[_position]),
        'STALE',
        'project',
        '生成期间作品已修改，请重试',
      );
      final candidate = _generatedProject(base.project, content);
      _check(_active(operation, token), 'CANCELLED', 'request', '生成请求已取消');
      _check(
        startingPosition == _position && identical(base, _revisions[_position]),
        'STALE',
        'project',
        '生成期间作品已修改，请重试',
      );
      return _commit(candidate, base.radius);
    } on PluginProblem catch (problem) {
      if (operation == null ||
          _activeOperation == null ||
          identical(_activeOperation, operation)) {
        _lastError = problem;
      }
      rethrow;
    } catch (_) {
      const problem = PluginProblem('OFFLINE', 'request', '模型暂不可用，请稍后重试');
      if (operation == null ||
          _activeOperation == null ||
          identical(_activeOperation, operation)) {
        _lastError = problem;
      }
      throw problem;
    } finally {
      if (operation != null) _finish(operation);
    }
  }
}
