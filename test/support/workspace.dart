// spec: CA-6
// A pub workspace with every way a folder can relate to the project around it.

/// `a` is a member, `m` one through a glob, `b` a path package, `c` a path
/// package of `b`. `a/example` and `sandbox/gen` are projects of their own.
const workspace = {
  'pubspec.yaml': '''
name: ws
workspace:
  - packages/a
  - modules/*
dependencies:
  b:
    path: packages/b
''',
  'lib/app.dart': "import 'package:a/a.dart';\n\nObject o() => const AKit();\n",
  'packages/a/pubspec.yaml': 'name: a\nresolution: workspace\n',
  'packages/a/lib/a.dart': '''
class StatelessWidget { const StatelessWidget(); }

class AKit extends StatelessWidget {
  const AKit();
}
''',
  'packages/a/example/pubspec.yaml':
      'name: ex\ndependencies:\n  a:\n    path: ..\n',
  'packages/b/pubspec.yaml': 'name: b\ndev_dependencies:\n  c: {path: ../c}\n',
  'packages/c/pubspec.yaml': 'name: c\n',
  'modules/m/pubspec.yaml': 'name: m\nresolution: workspace\n',
  'modules/m/lib/m.dart': '',
  'sandbox/gen/pubspec.yaml': 'name: gen\n',
  '.dart_tool/package_config.json': '''
{"configVersion": 2, "packages": [
  {"name": "ws", "rootUri": "../", "packageUri": "lib/", "languageVersion": "3.10"},
  {"name": "a", "rootUri": "../packages/a", "packageUri": "lib/", "languageVersion": "3.10"}
]}
''',
};
