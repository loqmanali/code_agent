// spec: CA-3, CA-6
import 'package:analyzer/dart/analysis/analysis_context.dart';
import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:path/path.dart' as p;

import '../check/finding.dart';
import 'analysis.dart';

/// A top-level declaration: the file that holds it and its name. A string, so
/// that it matches across analysis contexts.
String declarationKey(String path, String name) => '$path|$name';

/// For each of [keys], the `path:line` of every reference under [root]. A key
/// is a [declarationKey], or a file's path for the directives that name it.
///
/// Throws [CheckException] rather than return a list that may be short.
/// [onBroken] gets each file with a syntax error, searched only as far as the
/// parser recovered it.
Future<Map<String, List<String>>> references(
  Analysis analysis,
  String root,
  Set<String> keys,
  void Function(String file) onBroken,
) async {
  final found = {for (final k in keys) k: <(String, int)>{}};
  await analysis.run(root, (collection, paths) async {
    for (final path in paths) {
      final file = p.relative(path, from: root);
      var entry = analysis.cache[path];
      if (entry == null) {
        entry = await _read(collection, path, file, root);
        analysis.cache[path] = entry;
        analysis.resolved++;
      }
      if (entry.broken) onBroken(file);
      for (final key in keys) {
        for (final line in entry.lines[key] ?? const <int>[]) {
          found[key]!.add((file, line));
        }
      }
    }
  });
  return {
    for (final MapEntry(:key, :value) in found.entries)
      key: [
        for (final (file, line)
            in value.toList()..sort((a, b) {
              final byFile = a.$1.compareTo(b.$1);
              return byFile != 0 ? byFile : a.$2.compareTo(b.$2);
            }))
          '$file:$line',
      ],
  };
}

/// Everything [path] refers to, so that any later question is answered by it.
Future<FileReferences> _read(
  AnalysisContextCollection collection,
  String path,
  String file,
  String root,
) async {
  final unit = await _resolve(collection, path, file);
  final dependencies = <String>{};
  final lines = <String, List<int>>{};
  void add(String key, int offset) =>
      (lines[key] ??= []).add(unit.lineInfo.getLocation(offset).lineNumber);
  for (final d in unit.unit.directives) {
    final LibraryFragment? target;
    switch (d) {
      case ImportDirective():
        target = d.libraryImport?.importedLibrary?.firstFragment;
      case ExportDirective():
        target = d.libraryExport?.exportedLibrary?.firstFragment;
      case PartDirective():
        target = d.partInclude?.includedFragment;
      default:
        continue;
    }
    if (target == null || !target.source.exists()) {
      final line = unit.lineInfo.getLocation(d.offset).lineNumber;
      throw CheckException(
        '$file:$line does not resolve: ${d.toSource()}\n'
        'Run `pub get` in $root (or fix the directive) and ask again.',
      );
    }
    dependencies.add(target.source.fullName);
    add(target.source.fullName, d.offset);
  }
  // A part sees what its library imports.
  final library = unit.libraryElement.firstFragment.source.fullName;
  if (library != path) dependencies.add(library);
  unit.unit.accept(_References(add));
  return FileReferences(
    dependencies,
    lines,
    broken: parseString(
      content: unit.content,
      throwIfDiagnostics: false,
    ).errors.isNotEmpty,
  );
}

Future<ResolvedUnitResult> _resolve(
  AnalysisContextCollection collection,
  String path,
  String file,
) async {
  final result = await _contextFor(
    collection,
    path,
  ).currentSession.getResolvedUnit(path);
  if (result is! ResolvedUnitResult) {
    throw CheckException('cannot resolve $file, usages would be incomplete');
  }
  return result;
}

/// The innermost context around [path]. `contextFor` refuses files that
/// `analysis_options.yaml` excludes, and those can use a declaration too.
AnalysisContext _contextFor(AnalysisContextCollection c, String path) {
  final around =
      c.contexts
          .where((x) => p.isWithin(x.contextRoot.root.path, path))
          .toList()
        ..sort(
          (a, b) => b.contextRoot.root.path.length.compareTo(
            a.contextRoot.root.path.length,
          ),
        );
  return around.firstOrNull ?? c.contexts.first;
}

/// Every name that resolves to a top-level declaration. Doc comments are not
/// uses.
final class _References extends RecursiveAstVisitor<void> {
  _References(this.add);
  final void Function(String key, int offset) add;

  @override
  void visitComment(Comment node) {}

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    // A class naming itself in its constructor declaration is not a use.
    if (node.parent case ConstructorDeclaration d when d.typeName == node) {
      return;
    }
    _element(node.element, node.offset);
  }

  @override
  void visitNamedType(NamedType node) {
    _element(node.element, node.name.offset);
    super.visitNamedType(node);
  }

  void _element(Element? element, int offset) {
    var e = element;
    // Reading a variable resolves to its getter; `.new()` to a constructor.
    if (e is PropertyAccessorElement) e = e.variable;
    if (e is ConstructorElement) e = e.enclosingElement;
    if (e == null || e.enclosingElement is! LibraryElement) return;
    final path = e.firstFragment.libraryFragment?.source.fullName;
    final name = e.name;
    if (path != null && name != null) add(declarationKey(path, name), offset);
  }
}
