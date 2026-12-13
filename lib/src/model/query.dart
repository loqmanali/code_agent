// spec: CA-3, CA-6
import 'dart:io';

import 'package:analyzer/dart/ast/ast.dart';
import 'package:path/path.dart' as p;

import '../check/finding.dart';
import '../project.dart';
import 'analysis.dart';
import 'map.dart';
import 'references.dart';
import 'sources.dart';

enum QueryKind { klass, widget, provider, file }

final class Match {
  const Match(
    this.name,
    this.path,
    this.kind,
    this.line, [
    this.usedAt = const [],
  ]);
  final String name, path;
  final QueryKind kind;
  final int line;

  /// `path:line` of every reference, when usages were asked for.
  final List<String> usedAt;
}

/// Declarations and files whose name holds [text], ignoring case. A class
/// query includes widgets. [onBroken] gets each file with a syntax error, which
/// was searched only as far as the parser recovered it. Without [analysis] the
/// usages are searched in one made for this call.
Future<List<Match>> query(
  Project project,
  String text, {
  QueryKind? kind,
  bool usages = false,
  void Function(String path)? onBroken,
  Analysis? analysis,
}) async {
  final needle = text.toLowerCase();
  bool wanted(String name, QueryKind k) =>
      name.toLowerCase().contains(needle) &&
      (kind == null ||
          kind == k ||
          (kind == QueryKind.klass && k == QueryKind.widget));

  final broken = <String>{};
  // Each match with the key its references resolve to.
  final found = <(Match, String)>[];
  for (final file in parseSources(project)) {
    if (file.hasSyntaxError) broken.add(file.path);
    final path = p.join(project.root, file.path);
    void add(String name, QueryKind k, int line) {
      if (!wanted(name, k)) return;
      found.add((
        Match(name, file.path, k, line),
        k == QueryKind.file ? path : declarationKey(path, name),
      ));
    }

    add(p.basename(file.path), QueryKind.file, 1);
    for (final c in file.unit.declarations.whereType<ClassDeclaration>()) {
      final name = c.namePart.typeName;
      add(
        name.lexeme,
        isWidget(c) ? QueryKind.widget : QueryKind.klass,
        file.lineOf(name.offset),
      );
    }
    for (final x in providersIn(file)) {
      add(x.name, QueryKind.provider, x.line);
    }
  }
  _dropRepeatedFiles(found, kind);
  // Exact names first, otherwise as found.
  final ordered = [
    ...found.where((f) => _isNamed(f.$1, needle)),
    ...found.where((f) => !_isNamed(f.$1, needle)),
  ];

  var used = const <String, List<String>>{};
  if (usages) {
    _requirePackages(project.root);
    if (found.isNotEmpty) {
      final live = analysis ?? Analysis();
      try {
        used = await references(live, project.root, {
          for (final (_, key) in found) key,
        }, broken.add);
      } finally {
        if (analysis == null) await live.dispose();
      }
    }
  }
  broken.forEach(onBroken ?? (_) {});
  return [
    for (final (m, key) in ordered)
      Match(m.name, m.path, m.kind, m.line, used[key] ?? const []),
  ];
}

bool _isNamed(Match m, String needle) =>
    m.name.toLowerCase() == needle ||
    (m.kind == QueryKind.file && m.name.toLowerCase() == '$needle.dart');

/// `items_screen.dart` beside `ItemsScreen` of the same file says nothing more.
/// Asked for by [kind], files are all listed.
void _dropRepeatedFiles(List<(Match, String)> found, QueryKind? kind) {
  if (kind != null) return;
  String plain(String name) =>
      name.replaceAll('.dart', '').replaceAll('_', '').toLowerCase();
  final declared = {
    for (final (m, _) in found)
      if (m.kind != QueryKind.file) '${m.path}|${plain(m.name)}',
  };
  found.removeWhere(
    (f) =>
        f.$1.kind == QueryKind.file &&
        declared.contains('${f.$1.path}|${plain(f.$1.name)}'),
  );
}

/// `pub get` writes the config here, or above for a workspace member.
void _requirePackages(String root) {
  var dir = root;
  while (!File(p.join(dir, '.dart_tool', 'package_config.json')).existsSync()) {
    if (p.dirname(dir) == dir) {
      throw CheckException(
        'usages need resolved packages: run `pub get` in $root',
      );
    }
    dir = p.dirname(dir);
  }
}
