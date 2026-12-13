// spec: CA-1, CA-6, CA-8
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import '../project.dart';
import 'finding.dart';
import 'parse.dart';

typedef RunProcess = Future<ProcessResult> Function(
  String exe,
  List<String> args,
  String cwd,
);

/// Rules of the two scanners. A project's own scanner may add more; those are
/// accepted when they show up in its output.
const _knownRules = {
  'lines', 'widget-method', 'set-state', 'classes', 'duplicates', //
  'git-dependency', 'banned-package', 'undeclared-package',
  'path-leaves-project', 'codegen', 'hooks', 'physical-direction',
  'layer-boundary', 'secret-file', 'secret-content',
};

/// Runs the scanners [project]'s own gate runs and returns what they print.
/// [rules], [paths] and [changed] only filter that output.
Future<List<Finding>> check(
  Project project, {
  Set<String>? rules,
  List<String>? paths,
  bool changed = false,
  String? codeGuardScript,
  RunProcess? run,
  Map<String, String>? environment,
}) async {
  final root = project.root;
  final scope = _scope(project, paths, changed);
  final kit = project.kind == ProjectKind.starterKit;
  final own = p.join(root, 'tool', 'flutter_code_guard.dart');
  final guard = kit && File(own).existsSync()
      ? own
      : codeGuardScript ??
            await _defaultCodeGuard(environment ?? Platform.environment);
  final runner = run ?? _run;
  final found = [
    if (kit)
      ...await _scan(runner, root, [
        'tool/check_architecture.dart',
      ], 'check_architecture: '),
    ...await _scan(runner, root, [
      guard,
      '--root',
      root,
      if (kit) ...['--rules', 'lines,duplicates'],
    ], 'flutter_code_guard: '),
  ];

  final unknown = rules?.difference({
    ..._knownRules,
    for (final f in found) f.rule,
  });
  if (unknown != null && unknown.isNotEmpty) {
    throw CheckException('unknown rule: ${unknown.join(', ')}');
  }
  // The gate ran on the whole root; a package asks for its own part of it.
  final package = project.package;
  bool inside(List<String> keep, Finding f) =>
      [
        f.path,
        for (final l in f.alsoAt) l.substring(0, l.lastIndexOf(':')),
      ].any((path) {
        final file = p.join(root, path);
        return keep.any((k) => p.equals(k, file) || p.isWithin(k, file));
      });

  return [
    for (final f in found)
      if ((rules == null || rules.contains(f.rule)) &&
          (package == null || inside([p.join(root, package)], f)) &&
          (scope == null || inside(scope, f)))
        f,
  ];
}

/// The absolute files and folders to keep, or null for everything.
List<String>? _scope(Project project, List<String>? paths, bool changed) {
  if (changed) {
    return [for (final f in project.changedFiles()) p.join(project.root, f)];
  }
  if (paths == null) return null;
  return [for (final path in paths) _existing(project, path)];
}

/// [asked] as written from the package that was asked for, else from the root.
String _existing(Project project, String asked) {
  for (final base in [
    p.join(project.root, project.package ?? ''),
    project.root,
  ]) {
    final file = p.join(base, asked);
    if (FileSystemEntity.typeSync(file) != FileSystemEntityType.notFound) {
      // The root is resolved, so an absolute path through a symlink must be too.
      return File(file).resolveSymbolicLinksSync();
    }
  }
  throw CheckException('no such path in the project: $asked');
}

/// spec: CA-8. `CODE_GUARD_SCRIPT`, else the installed skill (newer than any
/// copy on the machine that writes it), else the copy this server ships.
Future<String> _defaultCodeGuard(Map<String, String> env) async {
  var script = env['CODE_GUARD_SCRIPT'];
  if (script == null) {
    // With no HOME the path would be read under the working directory.
    final home = env['HOME'] ?? '';
    final skill = p.join(
      home,
      '.claude/skills/flutter-code-guard/scripts/flutter_code_guard.dart',
    );
    script = home.isNotEmpty && File(skill).existsSync()
        ? skill
        : await _bundledCodeGuard();
  }
  script = p.absolute(script);
  if (!File(script).existsSync()) {
    throw CheckException(
      'code guard not found: $script. Point CODE_GUARD_SCRIPT at the script, '
      'or unset it; `map` and `query` work without it.',
    );
  }
  return script;
}

/// Found from this package, not from the working directory: that is the
/// caller's project. The folder is hidden so that neither `dart format` nor
/// `dart analyze` touches the copy.
Future<String> _bundledCodeGuard() async {
  final lib = await Isolate.resolvePackageUri(Uri.parse('package:code_agent/'));
  return p.normalize(
    p.join(lib!.toFilePath(), '../tool/.vendor/flutter_code_guard.dart'),
  );
}

/// `dart <script>`, not `dart run`: that one resolves packages first and writes
/// `pubspec.lock` and `.dart_tool/` into the project. The scanners use only
/// `dart:` libraries.
Future<List<Finding>> _scan(
  RunProcess run,
  String root,
  List<String> args,
  String summary,
) async {
  final script = args.first;
  final r = await run('dart', args, root);
  final out = '${r.stdout}';
  Never fail(String why) =>
      throw CheckException('$script $why\n$out${r.stderr}'.trim());
  // 0 is clean, 1 is findings; anything else is a crash or bad usage.
  if (r.exitCode != 0 && r.exitCode != 1) fail('exited ${r.exitCode}');
  final found = parseScannerOutput(out);
  if (!LineSplitter.split(out).any((l) => l.startsWith(summary))) {
    fail('printed no summary line');
  }
  if (r.exitCode == 1 && found.isEmpty) fail('failed without a finding');
  return found;
}

Future<ProcessResult> _run(String exe, List<String> args, String cwd) async {
  try {
    return await Process.run(
      exe,
      args,
      workingDirectory: cwd,
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
  } on ProcessException catch (e) {
    throw CheckException('cannot run $exe: ${e.message}');
  }
}
