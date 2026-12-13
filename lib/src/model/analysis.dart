// spec: CA-4, CA-6
import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:path/path.dart' as p;

import '../check/finding.dart';

/// What decides which contexts there are and how they read a file.
const _configs = [
  'pubspec.yaml',
  'analysis_options.yaml',
  '.dart_tool/package_config.json',
];

/// What resolving one file found. Good until the file, or one it reads, changes.
final class FileReferences {
  const FileReferences(this.dependencies, this.lines, {required this.broken});

  /// The files its directives name, and its library when it is a part.
  final Set<String> dependencies;

  /// The lines that refer to each declaration or file, by key.
  final Map<String, List<int>> lines;

  /// It has a syntax error.
  final bool broken;
}

/// The analysis of one project, kept alive between calls. Loading the Flutter
/// libraries into a new context takes seconds, and resolving every file again
/// takes seconds on a large project; both are kept.
///
/// Every call reads the Dart files under the root and compares them by content.
/// A file that differs is resolved again, and so is everything that reads it,
/// directly or not. A change to a config file starts over. A path dependency
/// outside the root is not watched: it is re-read with its config.
///
/// One project at a time: a second context costs gigabytes.
final class Analysis {
  /// The project now held.
  String root = '';

  /// Contexts built so far: stays 1 while only Dart files change.
  int builds = 0;

  /// Files resolved so far: the rest were answered from [cache].
  int resolved = 0;

  final cache = <String, FileReferences>{};
  AnalysisContextCollection? _collection;
  var _seen = <String, String>{};
  var _config = '';
  Future<void> _last = Future.value();

  /// Runs [action] on contexts of [project] that match the disk now, with every
  /// Dart file under it. One at a time: a change applied while another call
  /// resolves would break it.
  Future<T> run<T>(
    String project,
    Future<T> Function(AnalysisContextCollection, Iterable<String>) action,
  ) {
    final result = _last.then((_) async {
      try {
        if (project != root) {
          await _drop();
          root = project;
        }
        await _refresh();
        return await action(_collection!, _seen.keys);
      } on CheckException {
        rethrow;
      } catch (_) {
        // The contexts may be what broke: the next call starts over.
        await _drop();
        rethrow;
      }
    });
    _last = result.then((_) {}, onError: (_) {});
    return result;
  }

  /// After any call still running.
  Future<void> dispose() => _last = _last.then((_) => _drop());

  Future<void> _drop() async {
    final collection = _collection;
    _collection = null;
    cache.clear();
    await collection?.dispose();
  }

  /// Forgets [changed] files and every file that reads one of them.
  void _forget(Iterable<String> changed) {
    final readers = <String, List<String>>{};
    for (final MapEntry(:key, :value) in cache.entries) {
      for (final dependency in value.dependencies) {
        (readers[dependency] ??= []).add(key);
      }
    }
    final stale = {...changed};
    final queue = [...stale];
    for (var i = 0; i < queue.length; i++) {
      cache.remove(queue[i]);
      for (final reader in readers[queue[i]] ?? const <String>[]) {
        if (stale.add(reader)) queue.add(reader);
      }
    }
  }

  Future<void> _refresh() async {
    final files = <String, String>{};
    final config = StringBuffer();
    // A workspace member takes its config from above.
    for (var dir = p.dirname(root); dir != p.dirname(dir);) {
      _readConfig(dir, config);
      dir = p.dirname(dir);
    }
    _walk(root, files, config);

    var collection = _collection;
    if (collection == null || '$config' != _config) {
      await _drop();
      _collection = AnalysisContextCollection(includedPaths: [root]);
      builds++;
    } else {
      // Edited, new and deleted alike; and a file read from elsewhere that
      // is gone.
      final changed = {
        ..._seen.keys,
        ...files.keys,
      }.where((f) => _seen[f] != files[f]).toSet();
      changed.addAll(
        {
          for (final entry in cache.values)
            for (final dependency in entry.dependencies)
              if (!files.containsKey(dependency)) dependency,
        }.where((f) => !File(f).existsSync()),
      );
      if (changed.isNotEmpty) {
        for (final context in collection.contexts) {
          changed.forEach(context.changeFile);
          await context.applyPendingFileChanges();
        }
        _forget(changed);
      }
    }
    _seen = files;
    _config = '$config';
  }

  void _readConfig(String dir, StringBuffer config) {
    for (final name in _configs) {
      final file = File(p.join(dir, name));
      if (file.existsSync()) {
        config.writeln('${file.path} ${file.readAsBytesSync()}');
      }
    }
  }

  /// Every Dart file, not only `lib/`: a use in a test is a use.
  void _walk(String dir, Map<String, String> files, StringBuffer config) {
    _readConfig(dir, config);
    // Sorted, so that the same configs read the same.
    final entries = Directory(dir).listSync(followLinks: false)
      ..sort((a, b) => a.path.compareTo(b.path));
    for (final e in entries) {
      final name = p.basename(e.path);
      if (e is Directory && !name.startsWith('.') && name != 'build') {
        _walk(e.path, files, config);
      } else if (e is File && name.endsWith('.dart')) {
        try {
          // The analyzer reads a file it cannot decode as empty.
          files[e.path] = e.readAsStringSync();
        } on FileSystemException catch (error) {
          throw CheckException(
            'cannot read ${p.relative(e.path, from: root)}, usages would be '
            'incomplete: ${error.message}',
          );
        }
      }
    }
  }
}
