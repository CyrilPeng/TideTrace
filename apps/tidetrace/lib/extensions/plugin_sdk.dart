import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;
import 'package:collection/collection.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:dio/dio.dart' show CancelToken;
import 'package:path/path.dart' as paths;

import '../core/network.dart';
import '../core/values.dart';

part 'validation.dart';
part 'project.dart';
part 'project_files.dart';
part 'market.dart';
part 'plugin_host.dart';
part 'workshop.dart';
part 'workshop_model.dart';

final class PluginProblem extends UserProblem {
  const PluginProblem(this.code, this.field, super.message);

  final String code;
  final String field;

  @override
  String toString() => '$code · $field · $message';
}
