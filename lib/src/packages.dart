// spec: CA-6
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'check/finding.dart';

const _dependencySections = [
  'dependencies',
  'dev_dependencies',
  'dependency_overrides',
];

/// [root] and every package folder inside it that its pubspecs reach: workspace
/// members, path dependencies, and theirs in turn. A folder with a pubspec that
/// nothing reaches is a project of its own.
Set<String> packagesOf(String root) {
  final found = [root];
  for (var i = 0; i < found.length; i++) {
    for (final entry in _referenced(found[i])) {
      for (final dir in _expand(found[i], entry)) {
        if (p.isWithin(root, dir) &&
            !found.contains(dir) &&
            File(p.join(dir, 'pubspec.yaml')).existsSync()) {
          found.add(dir);
        }
      }
    }
  }
  return found.toSet();
}

/// The folders the pubspec of [dir] names: workspace entries and `path:` values.
List<String> _referenced(String dir) {
  final entries = <String>[];
  for (final name in ['pubspec.yaml', 'pubspec_overrides.yaml']) {
    final file = File(p.join(dir, name));
    if (!file.existsSync()) continue;
    final Object? yaml;
    try {
      yaml = loadYaml(file.readAsStringSync());
    } on Exception catch (e) {
      throw CheckException('cannot read ${file.path}: $e');
    }
    if (yaml is! YamlMap) continue;
    if (yaml['workspace'] case final YamlList members) {
      entries.addAll(members.whereType<String>());
    }
    for (final section in _dependencySections) {
      if (yaml[section] case final YamlMap dependencies) {
        for (final value in dependencies.values) {
          if (value case {'path': final String path}) entries.add(path);
        }
      }
    }
  }
  return entries;
}

/// [entry] from [dir]; a workspace entry may hold `*` in a segment.
List<String> _expand(String dir, String entry) {
  var dirs = [dir];
  for (final part in p.split(entry)) {
    if (!part.contains('*')) {
      dirs = [for (final d in dirs) p.join(d, part)];
      continue;
    }
    final name = RegExp('^${part.split('*').map(RegExp.escape).join('.*')}\$');
    dirs = [
      for (final d in dirs.map(Directory.new))
        if (d.existsSync())
          for (final e in d.listSync().whereType<Directory>())
            if (name.hasMatch(p.basename(e.path))) e.path,
    ];
  }
  return [for (final d in dirs) p.normalize(d)];
}
