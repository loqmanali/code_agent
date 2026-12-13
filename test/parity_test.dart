// spec: CA-5
@Tags(['slow'])
@Timeout(Duration(minutes: 20))
library;

import 'dart:convert';
import 'dart:io';

import 'package:code_agent/src/check/run.dart';
import 'package:code_agent/src/model/map.dart';
import 'package:code_agent/src/model/query.dart';
import 'package:code_agent/src/project.dart';
import 'package:code_agent/src/server/format.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/parity.dart';

void main() {
  late String temp;

  setUpAll(() {
    temp = Directory.systemTemp
        .createTempSync('parity proof ')
        .resolveSymbolicLinksSync();
  });
  tearDownAll(() => Directory(temp).deleteSync(recursive: true));

  Future<String> scaffold(String into, [List<String> args = const []]) async {
    await sh(temp, 'bash', [
      p.join(kitSkill, 'scripts/create.sh'),
      'demo',
      '--dir',
      p.join(temp, into),
      ...args,
    ]);
    return p.join(temp, into, 'demo');
  }

  void sizes(String label, String root, List<String> checked) => printSize(
    label,
    root,
    formatMap(buildMap(Project.open(root))),
    checked.single,
  );

  group('starter-kit app', () {
    late String root;
    setUpAll(() async {
      Directory(p.join(temp, 'plain kit')).createSync();
      root = await scaffold('plain kit');
    });

    test('clean as generated', () async {
      final found = await expectParity(
        root,
        gateCommands(root),
        label: 'generated',
      );
      expect(found, isEmpty);
    });

    test('map lists its features and query finds who uses a screen', () async {
      final project = Project.open(root);
      expect(buildMap(project).features.map((f) => f.name), [
        'auth',
        'items',
        'settings',
        'update_required',
      ]);
      final screen = (await query(project, 'ItemsScreen', usages: true)).single;
      expect(
        screen.usedAt,
        contains(startsWith('lib/features/items/presentation/routes.dart:')),
      );
    });

    test('seeded violations are reported as the gate reports them', () async {
      sizes('generated app, clean', root, [
        formatFindings(await check(Project.open(root))),
      ]);
      write(root, violations());
      final found = await expectParity(
        root,
        gateCommands(root),
        label: 'seeded',
      );
      expect(
        {for (final f in found) f.rule},
        {'set-state', 'widget-method', 'layer-boundary', 'lines', 'duplicates'},
      );
      sizes('generated app, seeded', root, [formatFindings(found)]);
    });
  });

  test('kit app: exempt kits and the ignore file', () async {
    Directory(p.join(temp, 'with kits')).createSync();
    final root = await scaffold('with kits', ['--kits', 'toast,confirm']);
    final ignore = File(p.join(root, '.flutter_code_guard_ignore'))
        .readAsStringSync();
    expect(ignore, contains('packages/demo_toast/'));

    final clean = await expectParity(
      root,
      gateCommands(root),
      label: 'kits, generated',
    );
    expect(clean, isNotEmpty);
    expect(clean.every((f) => f.exempt), isTrue);

    write(root, {
      ...violations(),
      'packages/demo_toast/lib/seeded_state.dart':
          'void f() {\n  setState(() {});\n}\n',
      // Ignored by the code guard: no `duplicates` for these two.
      'packages/demo_toast/lib/seeded_a.dart':
          'void a() {\n${block('kit', 'onlyInTheKit')}\n}\n',
      'packages/demo_confirm/lib/seeded_b.dart':
          'void b() {\n${block('kit', 'onlyInTheKit')}\n}\n',
    });
    final found = await expectParity(
      root,
      gateCommands(root),
      label: 'kits, seeded',
    );
    expect(found.where((f) => f.path.endsWith('toast/lib/seeded_state.dart')), [
      predicate<dynamic>((f) => f.exempt == true, 'exempt'),
    ]);
    expect(found.where((f) => f.rule == 'duplicates').map((f) => f.path), [
      'lib/core/seeded_a.dart',
    ]);
    sizes('app with toast and confirm kits', root, [formatFindings(found)]);
  });

  test('plain flutter app', () async {
    Directory(p.join(temp, 'plain app')).createSync();
    await sh(p.join(temp, 'plain app'), 'flutter', [
      'create',
      'demo',
      '--no-pub',
      '--platforms=ios',
    ]);
    final root = p.join(temp, 'plain app', 'demo');
    final commands = [
      ['run', guardScript],
    ];
    write(root, violations());
    final found = await expectParity(root, commands, label: 'flutter create');
    // The counter's own setState, and no layer rule outside the starter kit.
    expect(found.map((f) => f.path), contains('lib/main.dart'));
    expect(found.map((f) => f.rule), isNot(contains('layer-boundary')));
  });

  test('plain project with a baseline: old pass, new and worse fail', () async {
    final root = p.join(temp, 'baselined');
    final commands = [
      [guardScript],
    ];
    write(root, guardFixtures());
    final strict = await expectParity(root, commands, label: 'no baseline');
    expect(
      {for (final f in strict) f.rule},
      {'lines', 'widget-method', 'set-state', 'classes', 'duplicates'},
    );

    await sh(root, 'dart', [guardScript, '--write-baseline']);
    final old = await expectParity(root, commands, label: 'baselined');
    expect(old.where((f) => !f.baselined).map((f) => f.rule), ['classes']);

    write(root, {
      'lib/big.dart': '//\n' * 420,
      'lib/state.dart':
          'class A { void f() { setState(() {}); setState(() {}); } }\n',
      'lib/new_long.dart': '//\n' * 401,
      'lib/new_a.dart': 'void a() {\n${block('thing', 'brandNewCall')}\n}\n',
      'lib/new_b.dart': 'void b() {\n${block('thing', 'brandNewCall')}\n}\n',
    });
    final worse = await expectParity(root, commands, label: 'worse');
    expect(
      {
        for (final f in worse)
          if (!f.baselined && f.rule != 'classes') f.path,
      },
      {'lib/big.dart', 'lib/state.dart', 'lib/new_long.dart', 'lib/new_a.dart'},
    );
  });

  test('every seed of the architecture selftest', () async {
    // The seeds are public in the selftest: read them, do not copy them.
    final selftest = p.join(
      kitSkill,
      'template/tool/check_architecture_selftest.dart',
    );
    final dumper = p.join(temp, 'dump seeds.dart');
    File(dumper).writeAsStringSync('''
import 'dart:convert';
import '${Uri.file(selftest)}';
void main() => print(jsonEncode({'base': base(), 'seeds': [
  for (final s in seeds)
    {'name': s.name, 'rule': s.rule, 'files': s.files, 'args': s.args},
]}));
''');
    final dump = jsonDecode(await sh(temp, 'dart', [dumper])) as Map;
    final base = (dump['base'] as Map).cast<String, String>();
    final seeds = (dump['seeds'] as List).cast<Map>();
    expect(seeds.length, greaterThan(50));
    final script = p.join(kitSkill, 'template/tool/check_architecture.dart');
    final source = File(script).readAsStringSync();

    Future<void> prove(int i) async {
      final seed = seeds[i];
      final rule = seed['rule'] as String?;
      final args = (seed['args'] as List).cast<String>();
      final root = p.join(temp, 'seed $i');
      // What `check` reads exemptions from, filled in as create.sh does.
      final exempt = args.isEmpty ? '' : "'${args.last}',\n  ";
      write(root, {
        ...base,
        ...(seed['files'] as Map).cast<String, String>(),
        'tool/check_architecture.dart': source.replaceFirst(
          '// __EXEMPT_KITS__',
          '$exempt// __EXEMPT_KITS__',
        ),
      });
      await sh(root, 'git', ['init', '-q']);
      await sh(root, 'git', ['add', '-A', '-f']);
      final found = await expectParity(root, [
        [script, '--root', root, ...args],
        [guardScript, '--root', root, '--rules', 'lines,duplicates'],
      ], label: '${seed['name']}');
      final enforced = found.where((f) => !f.exempt).map((f) => f.rule);
      expect(
        enforced,
        rule == null ? isEmpty : contains(rule),
        reason: '${seed['name']}',
      );
    }

    for (var i = 0; i < seeds.length; i += 6) {
      await Future.wait([
        for (var j = i; j < i + 6 && j < seeds.length; j++) prove(j),
      ]);
    }
    print('architecture selftest seeds proven: ${seeds.length}');
  });

  test('check on code_agent itself is clean', () async {
    expect(
      formatFindings(await check(Project.open(Directory.current.path))),
      'clean: 0 findings',
    );
  });
}
