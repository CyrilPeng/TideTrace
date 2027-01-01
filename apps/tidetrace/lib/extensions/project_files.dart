part of 'plugin_sdk.dart';

const _projectFile = 'plugin.json';
const _localHeader = 30 + _projectFile.length;
const _centralHeader = 46 + _projectFile.length;
const _zipOverhead = _localHeader + _centralHeader + 22;

Uint8List _pack(Uint8List bytes) {
  final output = Uint8List(bytes.length + _zipOverhead);
  final header = ByteData.sublistView(output);
  final checksum = getCrc32(bytes);
  final name = ascii.encode(_projectFile);
  final directory = _localHeader + bytes.length;
  final end = directory + _centralHeader;

  void entry(int start) {
    header.setUint16(start, 20, Endian.little);
    header.setUint16(start + 8, 33, Endian.little);
    header.setUint32(start + 10, checksum, Endian.little);
    header.setUint32(start + 14, bytes.length, Endian.little);
    header.setUint32(start + 18, bytes.length, Endian.little);
    header.setUint16(start + 22, name.length, Endian.little);
  }

  header.setUint32(0, 0x04034b50, Endian.little);
  entry(4);
  output.setRange(30, _localHeader, name);
  output.setRange(_localHeader, directory, bytes);
  header.setUint32(directory, 0x02014b50, Endian.little);
  header.setUint16(directory + 4, 0x0314, Endian.little);
  entry(directory + 6);
  header.setUint32(directory + 38, 0x81a40000, Endian.little);
  output.setRange(directory + 46, end, name);
  header.setUint32(end, 0x06054b50, Endian.little);
  header.setUint16(end + 8, 1, Endian.little);
  header.setUint16(end + 10, 1, Endian.little);
  header.setUint32(end + 12, _centralHeader, Endian.little);
  header.setUint32(end + 16, directory, Endian.little);
  return output;
}

Uint8List _unpack(List<int> source) {
  final bytes = _copyBytes(source, _artifactLimit + _zipOverhead);
  const invalid = PluginProblem(
    'ARCHIVE',
    'zip',
    '请使用 SDK 导出的单文件无压缩 plugin.json 归档',
  );
  if (bytes.length <= _zipOverhead) throw invalid;
  final payload = Uint8List.sublistView(
    bytes,
    _localHeader,
    bytes.length - _centralHeader - 22,
  );
  if (!const ListEquality<int>().equals(bytes, _pack(payload))) throw invalid;
  return payload;
}

const _invalidPath = PluginProblem(
  'PATH',
  'path',
  '请选择本地普通文件或仅含 plugin.json 的目录，路径中禁止链接与越界',
);

String _absolutePath(String path) {
  if (path.trim().isEmpty ||
      _control.hasMatch(path) ||
      path.split(RegExp(r'[/\\]')).contains('..') ||
      path.startsWith(r'\\') ||
      path.startsWith('//')) {
    throw _invalidPath;
  }
  final full = paths.normalize(paths.absolute(path));
  if (Platform.isWindows) {
    final parts = paths.split(full).skip(1);
    final reserved = RegExp(
      r'^(con|prn|aux|nul|com[0-9]|lpt[0-9])(\.|$)',
      caseSensitive: false,
    );
    if (parts.any(
      (part) =>
          part.contains(':') ||
          part.endsWith('.') ||
          part.endsWith(' ') ||
          reserved.hasMatch(part),
    )) {
      throw _invalidPath;
    }
  }
  return full;
}

Future<FileSystemEntityType> _pathType(String full) async {
  final parts = paths.split(full);
  var current = parts.first;
  var type = FileSystemEntityType.directory;
  for (final part in parts.skip(1)) {
    current = paths.join(current, part);
    type = await FileSystemEntity.type(current, followLinks: false);
    if (type == FileSystemEntityType.link) throw _invalidPath;
    if (type == FileSystemEntityType.directory && Platform.isWindows) {
      final resolved = await Directory(current).resolveSymbolicLinks();
      if (!paths.equals(current, resolved)) throw _invalidPath;
    }
  }
  return type;
}

Future<PluginProject> _readProject(String path) async {
  try {
    var full = _absolutePath(path);
    if (await _pathType(full) == FileSystemEntityType.directory) {
      final entries = await Directory(
        full,
      ).list(followLinks: false).take(2).toList();
      if (entries.length != 1 ||
          entries.single is! File ||
          paths.basename(entries.single.path) != _projectFile) {
        throw _invalidPath;
      }
      full = paths.join(full, _projectFile);
    }
    final extension = paths.extension(full).toLowerCase();
    if (!{'.zip', '.json'}.contains(extension) ||
        await _pathType(full) != FileSystemEntityType.file) {
      throw _invalidPath;
    }
    final file = File(full);
    final limit = extension == '.zip'
        ? _artifactLimit + _zipOverhead
        : _artifactLimit;
    final before = await file.stat();
    _size(before.size, limit);
    final handle = await file.open();
    try {
      if (await _pathType(full) != FileSystemEntityType.file) {
        throw _invalidPath;
      }
      final bytes = await handle.read(limit + 1);
      final after = await file.stat();
      if (bytes.length != before.size ||
          after.size != before.size ||
          after.modified != before.modified ||
          await _pathType(full) != FileSystemEntityType.file) {
        throw _invalidPath;
      }
      return extension == '.zip'
          ? PluginProject.fromZip(bytes)
          : PluginProject.parse(bytes);
    } finally {
      await handle.close();
    }
  } on FileSystemException {
    throw _invalidPath;
  }
}

Future<void> _exportProject(PluginProject project, String path) async {
  try {
    var full = _absolutePath(path);
    final extension = paths.extension(full).toLowerCase();
    _check(
      await _pathType(full) == FileSystemEntityType.notFound,
      'EXISTS',
      'path',
      '请指定新路径，避免覆盖已有文件',
    );
    if (extension != '.json' && extension != '.zip') {
      full = paths.join(full, _projectFile);
    }
    final file = File(full);
    await file.parent.create(recursive: true);
    if (await _pathType(full) != FileSystemEntityType.notFound) {
      throw _invalidPath;
    }
    await file.create(exclusive: true);
    if (await _pathType(full) != FileSystemEntityType.file) throw _invalidPath;
    await file.writeAsBytes(
      extension == '.zip' ? project.toZip() : project.bytes,
      flush: true,
    );
  } on FileSystemException {
    throw const PluginProblem('PATH', 'path', '无法写入，请核对路径、权限与可用空间');
  }
}
