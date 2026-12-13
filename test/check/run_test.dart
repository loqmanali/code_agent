// spec: CA-1, CA-6, CA-8
import 'dart:io';

import 'package:code_agent/src/check/finding.dart';
import 'package:code_agent/src/check/run.dart';
import 'package:code_agent/src/project.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/fixtures.dart';
import '../support/workspace.dart';

const guardOk =
    'flutter_code_guard: 0 failures, 0 warnings, 2 files (baseline: off)\n';
const archOk = 'check_architecture: OK (1 pubspecs)\n';
const guardScript = '/skills/code guard.dart';
const skillScript =
    '.claude/skills/flutter-code-guard/scripts/flutter_code_guard.dart';
const bundledGuard = 'tool/.vendor/flutter_code_guard.dart';

/// Records each call and answers with the next of [results].
final class FakeScanners {
  FakeScanners(this.results);
  final List<ProcessResult> results;
  final calls = <(String, List<String>, String)>[];

  Future<ProcessResult> run(String exe, List<String> args, String cwd) async {
    calls.add((exe, args, cwd));
    return results[calls.length - 1];
  }
}

ProcessResult result(String stdout, [int code = 0, String stderr = '']) =>
    ProcessResult(0, code, stdout, stderr);

void main() {
  Future<List<Finding>> plain(
    ProcessResult r, {
    Set<String>? rules,
    List<String>? paths,
    Map<String, String> files = const {'lib/a.dart': '', 'lib/b.dart': ''},
  }) => check(
    Project.open(tempProject(files: files)),
    codeGuardScript: guardScript,
    run: FakeScanners([r]).run,
    rules: rules,
    paths: paths,
  );

  test('a plain project runs only the code guard, all its rules', () async {
    final root = tempProject();
    final fake = FakeScanners([result(guardOk)]);
    await check(
      Project.open(root),
      codeGuardScript: guardScript,
      run: fake.run,
    );
    expect(fake.calls, hasLength(1));
    final (exe, args, cwd) = fake.calls.single;
    expect((exe, cwd), ('dart', root));
    // Not `dart run`: that resolves packages and writes into the project.
    expect(args, [guardScript, '--root', root]);
  });

  for (final (name, files, script) in [
    ('the skill\'s code guard', <String, String>{}, null),
    (
      'the project\'s own code guard',
      {'tool/flutter_code_guard.dart': ''},
      'tool/flutter_code_guard.dart',
    ),
  ]) {
    test(
      'a starter-kit project runs its architecture check and $name',
      () async {
        final root = tempProject(kit: true, files: files);
        final fake = FakeScanners([result(archOk), result(guardOk)]);
        await check(
          Project.open(root),
          codeGuardScript: guardScript,
          run: fake.run,
        );
        expect(fake.calls.map((c) => c.$3), [root, root]);
        expect(fake.calls[0].$2, ['tool/check_architecture.dart']);
        expect(fake.calls[1].$2, [
          script == null ? guardScript : p.join(root, script),
          '--root',
          root,
          '--rules',
          'lines,duplicates',
        ]);
      },
    );
  }

  test('findings of both scanners come back together', () async {
    final found = await check(
      Project.open(tempProject(kit: true)),
      codeGuardScript: guardScript,
      run: FakeScanners([
        result('[set-state] lib/a.dart:1 x\n$archOk', 1),
        result('[lines] lib/b.dart:1 y\n$guardOk', 1),
      ]).run,
    );
    expect(found.map((f) => f.rule), ['set-state', 'lines']);
  });

  test('any exit code but 0 and 1 is an error carrying stderr', () {
    expect(
      plain(result(guardOk, 255, 'Error: boom')),
      checkError('Error: boom'),
    );
  });

  test('exit 1 with no finding is an error', () {
    expect(plain(result(guardOk, 1, 'half a run')), checkError('half a run'));
  });

  test('output without the summary line is an error, never clean', () {
    expect(plain(result('')), checkError('no summary'));
    expect(
      plain(result('[lines] lib/a.dart:1 y\n', 1)),
      checkError('no summary'),
    );
  });

  test('a missing default code guard is an error naming it', () {
    final missing = p.join(tempDir(), 'guard.dart');
    expect(
      check(
        Project.open(tempProject()),
        environment: {'CODE_GUARD_SCRIPT': missing},
      ),
      checkError(missing),
    );
  });

  // spec: CA-8
  test('without the skill, the bundled code guard runs', () async {
    final found = await check(
      Project.open(
        tempProject(
          files: {'lib/a.dart': 'void f() {\n  setState(() {});\n}\n'},
        ),
      ),
      environment: {'HOME': tempDir()},
    );
    expect(found.map((f) => (f.rule, f.path, f.line)), [
      ('set-state', 'lib/a.dart', 2),
    ]);
  });

  // spec: CA-8
  test(
    'the installed skill wins over the bundled copy, env over both',
    () async {
      final home = tempDir({skillScript: '', 'mine.dart': ''});
      Future<String> used(Map<String, String> environment) async {
        final fake = FakeScanners([result(guardOk)]);
        await check(
          Project.open(tempProject()),
          environment: environment,
          run: fake.run,
        );
        return fake.calls.single.$2.first;
      }

      expect(await used({'HOME': home}), p.join(home, skillScript));
      final mine = p.join(home, 'mine.dart');
      expect(await used({'HOME': home, 'CODE_GUARD_SCRIPT': mine}), mine);
    },
  );

  // spec: CA-8
  final installed = File(
    p.join(Platform.environment['HOME'] ?? '', skillScript),
  );
  test('the bundled copy is the installed skill script', () {
    expect(
      File(bundledGuard).readAsBytesSync(),
      installed.readAsBytesSync(),
      reason:
          'the bundled code guard is stale; refresh it from the repo root: '
          'cp "${installed.path}" $bundledGuard',
    );
  }, skip: installed.existsSync() ? false : 'the skill is not installed');

  const dup =
      '[duplicates] lib/a.dart:1 9-line block [0123456789] also at: lib/b.dart:4\n'
      '[lines] lib/a.dart:1 401 lines\n'
      '$guardOk';

  test('paths keep a duplicate that also sits in one of them', () async {
    final found = await plain(result(dup, 1), paths: ['lib/b.dart']);
    expect(found.map((f) => f.rule), ['duplicates']);
  });

  test('paths take folders and absolute paths', () async {
    expect(await plain(result(dup, 1), paths: ['lib']), hasLength(2));
    final root = tempProject(files: {'lib/a.dart': ''});
    final found = await check(
      Project.open(root),
      codeGuardScript: guardScript,
      run: FakeScanners([result(dup, 1)]).run,
      paths: [p.join(root, 'lib/a.dart')],
    );
    expect(found, hasLength(2));
  });

  test('a path that does not exist is an error, not a clean result', () {
    expect(
      plain(result(dup, 1), paths: ['lib/typo.dart']),
      checkError('lib/typo.dart'),
    );
  });

  test('rules drop the other findings', () async {
    final found = await plain(result(dup, 1), rules: {'lines'});
    expect(found.map((f) => f.rule), ['lines']);
  });

  test('a rule no scanner has is an error, not a clean result', () {
    expect(plain(result(dup, 1), rules: {'setstate'}), checkError('setstate'));
  });

  test('changed keeps only findings in changed files', () async {
    final root = tempProject(files: {'lib/b.dart': ''});
    git(root, ['init', '-q']);
    git(root, [
      '-c',
      'user.name=t',
      '-c',
      'user.email=t@t',
      'commit',
      '-qm',
      'i',
      '--allow-empty',
    ]);
    final found = await check(
      Project.open(root),
      codeGuardScript: guardScript,
      run: FakeScanners([
        result(
          '[lines] lib/b.dart:1 y\n[lines] lib/gone.dart:1 y\n$guardOk',
          1,
        ),
      ]).run,
      changed: true,
    );
    expect(found.map((f) => f.path), ['lib/b.dart']);
  });

  test('in a member, the gate runs at the root and only it is shown', () async {
    final root = tempDir(workspace);
    final output =
        '[lines] lib/app.dart:1 y\n'
        '[lines] packages/a/lib/a.dart:1 y\n'
        '$guardOk';
    for (final paths in [
      null,
      ['lib/a.dart'],
      ['packages/a/lib'],
    ]) {
      final fake = FakeScanners([result(output, 1)]);
      final found = await check(
        Project.open(p.join(root, 'packages/a')),
        codeGuardScript: guardScript,
        run: fake.run,
        paths: paths,
      );
      expect(fake.calls.single.$3, root);
      expect(fake.calls.single.$2, [guardScript, '--root', root]);
      expect(found.map((f) => f.path), ['packages/a/lib/a.dart']);
    }
  });
}
