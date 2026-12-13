// spec: CA-2, CA-6
import 'package:analyzer/dart/ast/ast.dart';

import '../project.dart';
import 'routes.dart';
import 'sources.dart';

final class ProviderInfo {
  const ProviderInfo(this.name, this.type, this.path, this.line);

  /// [type] is the Riverpod class, without modifiers: `FutureProvider`.
  final String name, type, path;
  final int line;
}

final class FeatureInfo {
  const FeatureInfo(
    this.name, {
    required this.layers,
    required this.screens,
    required this.routes,
    required this.providers,
  });
  final String name;
  final List<String> layers, screens, routes;
  final List<ProviderInfo> providers;
}

final class ProjectMap {
  const ProjectMap(
    this.name,
    this.kind, {
    required this.fileCount,
    required this.features,
    required this.otherProviders,
    this.otherScreens = const [],
    this.otherRoutes = const [],
    this.unlistedRoutes = 0,
    required this.longFiles,
    required this.brokenFiles,
  });
  final String name;
  final ProjectKind kind;
  final int fileCount;
  final List<FeatureInfo> features;

  /// Providers declared outside `lib/features/`.
  final List<ProviderInfo> otherProviders;

  /// Screens and routes outside `lib/features/`.
  final List<String> otherScreens, otherRoutes;

  /// Registered routes whose path could not be listed.
  final int unlistedRoutes;

  /// Over 300 lines.
  final List<SourceFile> longFiles;

  /// Files with a syntax error; what the parser recovered is still mapped.
  final List<String> brokenFiles;
}

const _longFile = 300;

/// The base classes that make a class a widget, told apart by name alone.
const widgetBases = {
  'StatelessWidget',
  'StatefulWidget',
  'ConsumerWidget',
  'ConsumerStatefulWidget',
};

bool isWidget(ClassDeclaration c) =>
    widgetBases.contains(c.extendsClause?.superclass.name.lexeme);

final _providerClass = RegExp(r'^([A-Z]\w*)?Provider$');

ProjectMap buildMap(Project project) {
  final files = parseSources(project);
  // Providers are read from generated files too: code generation declares them.
  final hand = [
    for (final f in files)
      if (!f.generated) f,
  ];
  final routes = findRoutes(hand);
  final byFeature = <String, List<SourceFile>>{};
  final others = <SourceFile>[];
  for (final file in files) {
    final parts = file.path.split('/');
    if (parts.length > 3 && parts[0] == 'lib' && parts[1] == 'features') {
      (byFeature[parts[2]] ??= []).add(file);
    } else {
      others.add(file);
    }
  }
  List<String> routesOf(List<SourceFile> of) =>
      {for (final f in of) ...?routes.byFile[f.path]}.toList();
  final features = [
    for (final name in byFeature.keys.toList()..sort())
      _feature(name, byFeature[name]!, routesOf(byFeature[name]!)),
  ];
  final listed = {for (final f in features) ...f.routes};
  return ProjectMap(
    project.name,
    project.kind,
    fileCount: hand.length,
    features: features,
    otherProviders: [for (final f in others) ...providersIn(f)],
    otherScreens: [for (final f in others) ..._screens(f)],
    otherRoutes: routesOf(others).where((r) => !listed.contains(r)).toList(),
    unlistedRoutes: routes.unlisted,
    longFiles: [
      for (final f in hand)
        if (f.lines > _longFile) f,
    ],
    brokenFiles: [
      for (final f in files)
        if (f.hasSyntaxError) f.path,
    ],
  );
}

FeatureInfo _feature(
  String name,
  List<SourceFile> files,
  List<String> routes,
) => FeatureInfo(
  name,
  // `lib/features/<name>/<layer>/...`
  layers: {
    for (final f in files)
      if (f.path.split('/') case [_, _, _, final layer, _, ...]) layer,
  }.toList()..sort(),
  screens: [for (final f in files) ..._screens(f)],
  routes: routes,
  providers: [for (final f in files) ...providersIn(f)],
);

List<String> _screens(SourceFile file) => [
  if (!file.generated)
    for (final c in file.unit.declarations.whereType<ClassDeclaration>())
      if (c.namePart.typeName.lexeme.endsWith('Screen') && isWidget(c))
        c.namePart.typeName.lexeme,
];

Iterable<TopLevelVariableDeclaration> _variables(SourceFile file) =>
    file.unit.declarations.whereType<TopLevelVariableDeclaration>();

/// Top-level provider variables of [file].
List<ProviderInfo> providersIn(SourceFile file) => [
  for (final d in _variables(file))
    for (final v in d.variables.variables)
      if (_createdProvider(v.initializer) case final type?)
        ProviderInfo(
          v.name.lexeme,
          type,
          file.path,
          file.lineOf(v.name.offset),
        ),
];

/// The provider class a call creates: `FutureProvider` for
/// `FutureProvider.autoDispose.family<..>(..)`. Unresolved, a constructor call
/// is a method invocation.
String? _createdProvider(Expression? initializer) {
  if (initializer is! MethodInvocation) return null;
  return [
    ...?initializer.target?.toSource().split('.'),
    initializer.methodName.name,
  ].where(_providerClass.hasMatch).firstOrNull;
}
