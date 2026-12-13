// spec: CA-6
// Routes read without resolving types: path constants, `GoRoute(path: ..)`
// registrations, and functions that wrap one.
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

import 'sources.dart';

/// Classes whose string constants are route paths, and those whose are not.
final _routeClass = RegExp(r'Rout|Paths?$');
final _apiClass = RegExp('Api|Endpoint');

/// Each file's routes, and how many registrations have a path that is computed
/// at run time and so cannot be listed.
({Map<String, List<String>> byFile, int unlisted}) findRoutes(
  List<SourceFile> files,
) {
  final constants = _Constants(files);
  final registrations = _Registrations(files);
  var unlisted = 0;
  final byFile = <String, List<String>>{};
  for (final file in files) {
    final routes = byFile[file.path] = constants.declaredIn(file);
    for (final node in registrations.of(file)) {
      final full = _fullPath(node, registrations, constants);
      full == null ? unlisted++ : routes.add(full);
    }
  }
  return (byFile: byFile, unlisted: unlisted + registrations.neverCalled);
}

/// The path of [node] under those of the routes it is nested in, or null when
/// its own is computed.
String? _fullPath(AstNode node, _Registrations all, _Constants constants) {
  final path = _pathArgument(node);
  if (path == null || _usesParameter(path)) return null;
  final own = constants.value(path, _className(path)) ?? path.toSource();
  if (own.startsWith('/')) return own;
  for (var above = node.parent; above != null; above = above.parent) {
    if (!all.isRoute(above)) continue;
    final parent = _fullPath(above, all, constants);
    if (parent == null) break;
    return parent.endsWith('/') ? '$parent$own' : '$parent/$own';
  }
  return own;
}

String? _calledName(AstNode node) => switch (node) {
  MethodInvocation() => node.methodName.name,
  InstanceCreationExpression() => node.constructorName.type.name.lexeme,
  Annotation() => node.name.name,
  _ => null,
};

ArgumentList? _arguments(AstNode node) => switch (node) {
  MethodInvocation() => node.argumentList,
  InstanceCreationExpression() => node.argumentList,
  Annotation() => node.arguments,
  _ => null,
};

Expression? _pathArgument(AstNode node) =>
    _arguments(node)?.arguments
        .whereType<NamedArgument>()
        .where((a) => a.name.lexeme == 'path')
        .firstOrNull
        ?.argumentExpression;

String? _className(AstNode node) =>
    node.thisOrAncestorOfType<ClassDeclaration>()?.namePart.typeName.lexeme;

/// The function around [node] whose parameter [path] is built from, if any.
({String function, bool whole})? _parameterUse(Expression path) {
  for (var above = path.parent; above != null; above = above.parent) {
    final (String, FormalParameterList?)? declared = switch (above) {
      FunctionDeclaration() => (
        above.name.lexeme,
        above.functionExpression.parameters,
      ),
      MethodDeclaration() => (above.name.lexeme, above.parameters),
      _ => null,
    };
    if (declared == null) continue;
    final names = {
      for (final x in declared.$2?.parameters ?? <FormalParameter>[])
        x.name?.lexeme,
    };
    final used = _Identifiers();
    path.accept(used);
    if (!used.names.any(names.contains)) return null;
    return (function: declared.$1, whole: path is SimpleIdentifier);
  }
  return null;
}

bool _usesParameter(Expression path) => _parameterUse(path) != null;

final class _Identifiers extends RecursiveAstVisitor<void> {
  final names = <String>[];

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) => names.add(node.name);
}

/// The `GoRoute`s of a project. One that only passes its `path` parameter on is
/// a factory: its calls are the routes.
final class _Registrations {
  _Registrations(List<SourceFile> files) {
    for (final file in files) {
      final calls = _Calls();
      file.unit.accept(calls);
      _calls[file.path] = calls.found;
    }
    for (final node in _calls.values.expand((c) => c)) {
      final path = _pathArgument(node);
      if (_isGoRoute(node) && path != null) {
        final use = _parameterUse(path);
        if (use != null && use.whole) _factories.add(use.function);
      }
    }
  }

  final _calls = <String, List<AstNode>>{};
  final _factories = <String>{};

  bool _isGoRoute(AstNode node) =>
      const {'GoRoute', 'TypedGoRoute'}.contains(_calledName(node));

  bool isRoute(AstNode node) =>
      _isGoRoute(node) ||
      (_factories.contains(_calledName(node)) && _pathArgument(node) != null);

  /// Without the `GoRoute` inside a factory, which stands for its calls.
  Iterable<AstNode> of(SourceFile file) => _calls[file.path]!.where((node) {
    if (!isRoute(node)) return false;
    final path = _pathArgument(node);
    final use = path == null ? null : _parameterUse(path);
    return !(use != null && use.whole);
  });

  int get neverCalled => _factories
      .where(
        (f) => !_calls.values
            .expand((c) => c)
            .any((n) => _calledName(n) == f && _pathArgument(n) != null),
      )
      .length;
}

/// Every call and annotation that has a `path:` argument, or is a `GoRoute`.
final class _Calls extends RecursiveAstVisitor<void> {
  final found = <AstNode>[];

  void _add(AstNode node) {
    if (_calledName(node) == 'GoRoute' || _pathArgument(node) != null) {
      found.add(node);
    }
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    _add(node);
    super.visitMethodInvocation(node);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    _add(node);
    super.visitInstanceCreationExpression(node);
  }

  @override
  void visitAnnotation(Annotation node) {
    _add(node);
    super.visitAnnotation(node);
  }
}

/// String constants by name, `name` or `Class.name`.
final class _Constants {
  _Constants(List<SourceFile> files) {
    for (final file in files) {
      for (final c in _fields(file)) {
        final key = c.owner == null ? c.name : '${c.owner}.${c.name}';
        (_byName[key] ??= []).add(c);
      }
    }
  }

  final _byName = <String, List<_Constant>>{};

  static Iterable<_Constant> _fields(SourceFile file) sync* {
    for (final d in file.unit.declarations) {
      if (d is TopLevelVariableDeclaration && d.variables.isConst) {
        yield* _declared(d.variables, null);
      } else if (d is ClassDeclaration) {
        for (final m in d.body.members.whereType<FieldDeclaration>()) {
          if (m.isStatic && (m.fields.isConst || m.fields.isFinal)) {
            yield* _declared(m.fields, d.namePart.typeName.lexeme);
          }
        }
      }
    }
  }

  static Iterable<_Constant> _declared(
    VariableDeclarationList list,
    String? owner,
  ) sync* {
    for (final v in list.variables) {
      if (v.initializer case final value?) {
        yield _Constant(v.name.lexeme, owner, list.type?.toSource(), value);
      }
    }
  }

  /// Constants of [file] that are route paths by their name.
  List<String> declaredIn(SourceFile file) => [
    for (final c in _fields(file)) ?_route(c),
  ];

  String? _route(_Constant c) {
    final text = value(c.value, c.owner);
    final owner = c.owner;
    if (owner == null) {
      if (!c.name.endsWith('Path')) return null;
      // A declared `String` is listed as written when it cannot be read.
      return text ?? (c.type == 'String' ? c.value.toSource() : null);
    }
    if (_apiClass.hasMatch(owner) || !(text?.startsWith('/') ?? false)) {
      return null;
    }
    return _routeClass.hasMatch(owner) || c.name.endsWith('Path') ? text : null;
  }

  /// The string [e] stands for, found by name; null when unknown or when two
  /// declarations of the name differ.
  String? value(Expression e, String? owner, [Set<String> seen = const {}]) {
    String? named(List<String> keys) {
      for (final key in keys) {
        final declared = _byName[key];
        if (declared == null || seen.contains(key)) continue;
        final values = {
          for (final c in declared) value(c.value, c.owner, {...seen, key}),
        };
        return values.length == 1 ? values.single : null;
      }
      return null;
    }

    String? joined(Iterable<String?> parts) =>
        parts.contains(null) ? null : parts.join();

    return switch (e) {
      StringInterpolation() => joined([
        for (final part in e.elements)
          switch (part) {
            InterpolationString() => part.value,
            InterpolationExpression() => value(part.expression, owner, seen),
          },
      ]),
      StringLiteral() => e.stringValue,
      SimpleIdentifier() => named([
        if (owner != null) '$owner.${e.name}',
        e.name,
      ]),
      PrefixedIdentifier() => named([
        '${e.prefix.name}.${e.identifier.name}',
        // An import prefix.
        if (e.prefix.name.startsWith(RegExp('[a-z_]'))) e.identifier.name,
      ]),
      PropertyAccess(target: PrefixedIdentifier(:final identifier)) => named([
        '${identifier.name}.${e.propertyName.name}',
      ]),
      BinaryExpression() when e.operator.lexeme == '+' => joined([
        value(e.leftOperand, owner, seen),
        value(e.rightOperand, owner, seen),
      ]),
      _ => null,
    };
  }
}

final class _Constant {
  const _Constant(this.name, this.owner, this.type, this.value);
  final String name;
  final String? owner, type;
  final Expression value;
}
