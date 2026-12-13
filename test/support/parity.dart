// spec: CA-5
// What the scanners say when run on their own, to hold `check` against. Nothing
// here may use `lib/src/check/parse.dart` or `run.dart`'s choice of commands.
import 'dart:convert';
import 'dart:io';

import 'package:code_agent/src/check/finding.dart';
import 'package:code_agent/src/check/run.dart';
import 'package:code_agent/src/project.dart';
import 'package:code_agent/src/server/format.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

final skills = p.join(Platform.environment['HOME']!, '.claude', 'skills');
final kitSkill = p.join(skills, 'flutter-starter-kit');
final guardScript = p.join(
  skills,
  'flutter-code-guard/scripts/flutter_code_guard.dart',
);

/// Sorted `[exempt |baselined ][rule] path:line`, and whether a gate would fail.
typedef Verdict = ({List<String> lines, bool failed});

Future<String> sh(
  String cwd,
  String exe,
  List<String> args, {
  Set<int> ok = const {0},
}) async {
  final r = await Process.run(exe, args, workingDirectory: cwd);
  if (!ok.contains(r.exitCode)) {
    fail('$exe ${args.join(' ')} exited ${r.exitCode}\n${r.stdout}${r.stderr}');
  }
  return '${r.stdout}';
}

Future<Verdict> byHand(String cwd, List<List<String>> commands) async {
  final lines = <String>[];
  var failed = false;
  for (final args in commands) {
    final r = await Process.run('dart', args, workingDirectory: cwd);
    expect(r.exitCode, anyOf(0, 1), reason: '$args\n${r.stdout}${r.stderr}');
    failed = failed || r.exitCode == 1;
    for (final line in LineSplitter.split('${r.stdout}')) {
      final m = RegExp(r'^(exempt )?(\[[a-z-]+\] .+?:\d+) ').firstMatch(line);
      if (m == null) continue;
      final old = line.contains('(baselined)') ? 'baselined ' : '';
      lines.add('${m[1] ?? ''}$old${m[2]}');
    }
  }
  return (lines: lines..sort(), failed: failed);
}

/// The two scanner commands `tool/check_all.sh` of a generated project runs.
List<List<String>> gateCommands(String root) {
  final commands = [
    for (final m in RegExp(
      r'^run "(?:architecture|code-guard)" dart (.+)$',
      multiLine: true,
    ).allMatches(File(p.join(root, 'tool/check_all.sh')).readAsStringSync()))
      m[1]!.split(' '),
  ];
  expect(commands, hasLength(2), reason: 'check_all.sh changed');
  return commands;
}

/// Runs `check`, then [commands], and requires the same findings and verdict,
/// both in the findings and in the text the agent reads.
Future<List<Finding>> expectParity(
  String root,
  List<List<String>> commands, {
  required String label,
}) async {
  final found = await check(Project.open(root));
  final theirs = await byHand(root, commands);
  final mine = [
    for (final f in found)
      '${f.exempt ? 'exempt ' : ''}${f.baselined ? 'baselined ' : ''}'
          '[${f.rule}] ${f.path}:${f.line}',
  ]..sort();
  expect(mine, theirs.lines, reason: label);
  expect(
    found.any((f) => !f.exempt && !f.baselined && f.rule != 'classes'),
    theirs.failed,
    reason: '$label: verdict',
  );
  final shown = [
    for (final line in formatFindings(found, limit: 100000).split('\n'))
      if (line.startsWith('['))
        RegExp(r'^\[[a-z-]+\] .+?:\d+').firstMatch(line)![0],
  ]..sort();
  expect(shown, [
    for (final l in theirs.lines)
      if (l.startsWith('[')) l,
  ], reason: '$label: tool text');
  return found;
}

void write(String root, Map<String, String> files) {
  for (final e in files.entries) {
    File(p.join(root, e.key))
      ..createSync(recursive: true)
      ..writeAsStringSync(e.value);
  }
}

/// Ten lines the duplicate rule counts, as in the code guard's selftest.
String block(String name, String call) =>
    List.generate(10, (i) => '  final $name$i = $call($i);').join('\n');

/// One of each violation a scaffolded app can have.
Map<String, String> violations() => {
  'lib/features/items/presentation/seeded_state.dart':
      'void f() {\n  setState(() {});\n}\n',
  'lib/features/items/presentation/seeded_widget.dart':
      'class B {\n  Widget _row() {\n    return x;\n  }\n}\n',
  'lib/features/items/presentation/seeded_layer.dart':
      "import 'package:demo/features/items/data/items_service.dart';\n",
  'lib/core/seeded_long.dart': '//\n' * 401,
  'lib/core/seeded_a.dart':
      'void a() {\n${block('value', 'computeSomethingLong')}\n}\n',
  'lib/core/seeded_b.dart':
      'void b() {\n${block('value', 'computeSomethingLong')}\n}\n',
};

/// The fixtures of the code guard's selftest, side by side in one project.
Map<String, String> guardFixtures() {
  final same = block('value', 'computeSomethingLong');
  final boiler = "import 'a.dart';\n" * 12 + '    ),\n  ],\n' * 12;
  final long = [for (var i = 0; i < 500; i++) 'var v$i = $i;'].join('\n');
  return {
    'pubspec.yaml': 'name: fx\n',
    'lib/big.dart': '//\n' * 401,
    'lib/ok.dart': '//\n' * 400,
    'lib/widgets.dart': '''
class A extends StatelessWidget {
  Widget _buildHeader() {
    return const SizedBox();
  }
  Widget get header => const SizedBox();
  @override
  Widget build(BuildContext context) => _buildHeader();
}
Widget helper(int x) => const SizedBox();
''',
    'lib/allowed.dart': '''
typedef Make = Widget Function(BuildContext c);
class A extends Base {
  final Widget child = const SizedBox();
  static const s = 'Widget _inString() {';
  @override
  Widget get header => const SizedBox();
  @override Widget buildFooter() => const SizedBox();
  void f(Widget Function(BuildContext) cb, Widget child) {}
}
''',
    'lib/state.dart': 'class A { void f() { setState(() {}); } }\n',
    'lib/quiet_state.dart':
        "// setState(() {})\nconst a = 'setState(x)';\n"
        'void f(){ ref.setState(1); } /* setState( */\n',
    'lib/classes4.dart': 'class A{}\nclass B{}\nclass C{}\nclass D{}\n',
    'lib/classes3.dart': 'class A{}\nclass B{}\nclass C{}\nclass _D{}\n',
    'lib/dup_a.dart': 'void a() {\n$same\n}\n',
    'lib/dup_b.dart': 'void b() {\n$same\n}\n',
    'lib/boiler_a.dart': boiler,
    'lib/boiler_b.dart': boiler,
    'lib/x.g.dart': long,
    'lib/generated.dart': '// GENERATED CODE - DO NOT MODIFY\n$long',
    'lib/vendor/z.dart': long,
    '.flutter_code_guard_ignore': '# vendored\nlib/vendor/\n',
  };
}

/// Characters of `map` + `check` against those of the Dart files an agent would
/// read to learn the same.
void printSize(String label, String root, String map, String checked) {
  final project = Project.open(root);
  final files = project.dartFiles();
  final source = files.fold(
    0,
    (n, f) => n + File(p.join(project.root, f)).readAsStringSync().length,
  );
  final out = map.length + checked.length;
  print(
    'size $label: map=${map.length} check=${checked.length} total=$out chars; '
    '${files.length} Dart files in lib and packages/*/lib=$source chars; '
    'ratio 1:${(source / out).toStringAsFixed(0)}',
  );
}
