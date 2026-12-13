// spec: CA-1
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:code_agent/src/check/finding.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// A temp folder holding [files] (path -> content), removed after the test.
/// The space in its name is on purpose: every tool must cope with one.
String tempDir([Map<String, String> files = const {}]) {
  final dir = Directory.systemTemp.createTempSync('code agent ');
  addTearDown(() => dir.deleteSync(recursive: true));
  final root = dir.resolveSymbolicLinksSync();
  for (final e in files.entries) {
    File(p.join(root, e.key))
      ..createSync(recursive: true)
      ..writeAsStringSync(e.value);
  }
  return root;
}

/// A minimal Dart project named `demo`; [kit] makes it a starter-kit one.
String tempProject({bool kit = false, Map<String, String> files = const {}}) =>
    tempDir({
      'pubspec.yaml': 'name: demo\n',
      if (kit) 'tool/check_architecture.dart': '',
      ...files,
    });

void git(String root, List<String> args) {
  final r = Process.runSync('git', args, workingDirectory: root);
  if (r.exitCode != 0) throw StateError('git ${args.join(' ')}: ${r.stderr}');
}

Matcher checkError(String part) => throwsA(
  isA<CheckException>().having((e) => e.message, 'message', contains(part)),
);

CompilationUnit parseEmpty() => parseString(content: '').unit;
