// spec: CA-2, CA-6
import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:path/path.dart' as p;

import '../project.dart';

final class SourceFile {
  const SourceFile(
    this.path,
    this.lines,
    this.hasSyntaxError,
    this.unit, {
    this.generated = false,
  });

  /// Relative to the project root.
  final String path;
  final int lines;

  /// Also set for a file that is not UTF-8. [unit] is then what the parser
  /// could recover.
  final bool hasSyntaxError;
  final CompilationUnit unit;

  /// Written by a tool, as the code guard tells it apart.
  final bool generated;

  int lineOf(int offset) => unit.lineInfo.getLocation(offset).lineNumber;
}

/// Every file of [project], parsed only: works before `pub get`.
List<SourceFile> parseSources(Project project) => [
  for (final path in project.dartFiles()) _parse(project.root, path),
];

/// The code guard's patterns.
final _generatedName = RegExp(
  r'\.(g|freezed|gr|mocks|config)\.dart$|^app_localizations.*\.dart$',
);
final _generatedHead = RegExp(
  'GENERATED CODE|DO NOT EDIT|// coverage:ignore-file',
);

SourceFile _parse(String root, String path) {
  final bytes = File(p.join(root, path)).readAsBytesSync();
  var isUtf8 = true;
  String content;
  try {
    content = utf8.decode(bytes);
  } on FormatException {
    isUtf8 = false;
    content = utf8.decode(bytes, allowMalformed: true);
  }
  final result = parseString(
    content: content,
    path: p.join(root, path),
    throwIfDiagnostics: false,
  );
  return SourceFile(
    path,
    // As the code guard counts them.
    LineSplitter.split(content).length,
    !isUtf8 || result.errors.isNotEmpty,
    result.unit,
    generated:
        _generatedName.hasMatch(p.basename(path)) ||
        _generatedHead.hasMatch(LineSplitter.split(content).take(5).join('\n')),
  );
}
