// spec: CA-4, CA-6
import 'dart:io';

import 'package:code_agent/src/model/analysis.dart';
import 'package:code_agent/src/model/query.dart';
import 'package:code_agent/src/project.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/app.dart';
import '../support/fixtures.dart';

void main() {
  late String root;
  late Analysis analysis;

  setUp(() {
    root = tempProject(files: app);
    analysis = Analysis();
    addTearDown(analysis.dispose);
  });

  void write(String path, String content) => File(p.join(root, path))
    ..createSync(recursive: true)
    ..writeAsStringSync(content);

  Future<List<String>> uses(String name) async => (await query(
    Project.open(root),
    name,
    kind: QueryKind.provider,
    usages: true,
    analysis: analysis,
  )).single.usedAt;

  const before = ['lib/reader.dart:7'];
  const use =
      "import 'package:demo/providers.dart';\n\nObject o() => itemProvider;\n";

  test('a use added to, then removed from, a file is seen', () async {
    expect(await uses('itemProvider'), before);
    final reader = app['lib/reader.dart']!;
    write(
      'lib/reader.dart',
      reader.replaceFirst('\n}\n', "\n  ref.watch(di.itemProvider('2'));\n}\n"),
    );
    expect(await uses('itemProvider'), [...before, 'lib/reader.dart:8']);
    write('lib/reader.dart', reader);
    expect(await uses('itemProvider'), before);
    expect(analysis.builds, 1, reason: 'the context was kept');
  });

  test('an edit of the same size is seen', () async {
    expect(await uses('itemProvider'), before);
    write(
      'lib/reader.dart',
      app['lib/reader.dart']!.replaceFirst(
        'di.itemProvider',
        'di.itemProvideX',
      ),
    );
    expect(await uses('itemProvider'), isEmpty);
  });

  test('a new and a deleted file are seen', () async {
    expect(await uses('itemProvider'), before);
    write('lib/new.dart', use);
    expect(await uses('itemProvider'), ['lib/new.dart:3', ...before]);
    File(p.join(root, 'lib/new.dart')).deleteSync();
    expect(await uses('itemProvider'), before);
    expect(analysis.builds, 1);
  });

  test('a changed declaring file is seen', () async {
    expect(await uses('itemProvider'), before);
    write(
      'lib/providers.dart',
      '${app['lib/providers.dart']}Object o() => itemProvider;\n',
    );
    expect(await uses('itemProvider'), ['lib/providers.dart:5', ...before]);
  });

  test('a deleted import is noticed, and so is its return', () async {
    expect(await uses('itemProvider'), before);
    File(p.join(root, 'lib/core.dart')).deleteSync();
    await expectLater(uses('itemProvider'), checkError('pub get'));
    write('lib/core.dart', app['lib/core.dart']!);
    expect(await uses('itemProvider'), before);
    expect(analysis.builds, 1);
  });

  test('a new package_config builds the context again', () async {
    write('lib/new.dart', "import 'package:y/y.dart';\n");
    write('packages/y/lib/y.dart', '');
    await expectLater(uses('itemProvider'), checkError('pub get'));
    write(
      '.dart_tool/package_config.json',
      packageConfig.replaceFirst(
        ']}',
        ', {"name": "y", "rootUri": "../packages/y", "packageUri": "lib/"}]}',
      ),
    );
    expect(await uses('itemProvider'), before);
    expect(analysis.builds, 2);
  });

  test('calls made at the same time both answer', () async {
    final both = await Future.wait([
      uses('itemProvider'),
      uses('itemsRepository'),
    ]);
    expect(both[0], before);
    expect(both[1], hasLength(3));
  });

  /// `thingProvider` of `one.dart` and of `two.dart`, each with its users.
  Future<List<List<String>>> both() async => [
    for (final m in await query(
      Project.open(root),
      'thingProvider',
      usages: true,
      analysis: analysis,
    ))
      m.usedAt,
  ];

  void two() {
    for (final name in ['one', 'two']) {
      write(
        'lib/$name.dart',
        "import 'core.dart';\nfinal thingProvider = Provider<int>(() => 1);\n",
      );
    }
  }

  test('a re-export changed two files away moves the use', () async {
    two();
    write('lib/barrel.dart', "export 'mid.dart';\n");
    write('lib/mid.dart', "export 'one.dart';\n");
    write(
      'lib/user.dart',
      "import 'barrel.dart';\nObject o() => thingProvider;\n",
    );
    expect(await both(), [
      ['lib/user.dart:2'],
      <String>[],
    ]);
    write('lib/mid.dart', "export 'two.dart';\n");
    expect(await both(), [
      <String>[],
      ['lib/user.dart:2'],
    ]);
  });

  test('a part follows the imports of its library', () async {
    two();
    write('lib/lib.dart', "import 'one.dart';\npart 'piece.dart';\n");
    write(
      'lib/piece.dart',
      "part of 'lib.dart';\nObject o() => thingProvider;\n",
    );
    expect((await both()).first, ['lib/piece.dart:2']);
    write('lib/lib.dart', "import 'two.dart';\npart 'piece.dart';\n");
    expect((await both()).last, ['lib/piece.dart:2']);
  });

  test('only what a change can affect is resolved again', () async {
    await uses('itemProvider');
    final all = analysis.resolved;
    expect(all, greaterThan(5));
    await uses('itemsRepository');
    expect(analysis.resolved, all, reason: 'nothing changed');
    write('test/reader_test.dart', '${app['test/reader_test.dart']}// x\n');
    await uses('itemProvider');
    expect(analysis.resolved, all + 1, reason: 'nothing imports a test');
    write('lib/core.dart', '${app['lib/core.dart']}// x\n');
    await uses('itemProvider');
    expect(analysis.resolved, greaterThan(all + 4), reason: 'core is imported');
  });

  test('another project replaces the one kept', () async {
    expect(await uses('itemProvider'), before);
    final other = tempProject(files: app);
    final there = await query(
      Project.open(other),
      'itemProvider',
      usages: true,
      analysis: analysis,
    );
    expect(there.single.usedAt, before);
    expect(analysis.root, other);
    expect(await uses('itemProvider'), before);
    expect(analysis.builds, 3);
  });
}
