// spec: CA-3, CA-6
import 'dart:io';

import 'package:code_agent/src/model/query.dart';
import 'package:code_agent/src/project.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/app.dart';
import '../support/fixtures.dart';

Future<List<Match>> run(
  String text, {
  QueryKind? kind,
  bool usages = false,
  Map<String, String> files = app,
}) => query(
  Project.open(tempProject(files: files)),
  text,
  kind: kind,
  usages: usages,
);

void main() {
  test('finds a widget by part of its name, without its users', () async {
    final m = (await run('temsscr', kind: QueryKind.widget)).single;
    expect(
      (m.name, m.path, m.kind, m.line),
      ('ItemsScreen', 'lib/items_screen.dart', QueryKind.widget, 4),
    );
    expect(m.usedAt, isEmpty);
  });

  test('works without pub get when usages are not asked for', () async {
    final found = await run(
      'XCard',
      files: {...app}..remove('.dart_tool/package_config.json'),
    );
    expect(found.single.path, 'packages/x/lib/x.dart');
  });

  test('a class query includes widgets; no kind reports each once', () async {
    final classes = await run('ItemsScreen', kind: QueryKind.klass);
    expect(classes.map((m) => (m.path, m.kind)), [
      ('lib/items_screen.dart', QueryKind.widget),
      ('lib/other/items_screen.dart', QueryKind.klass),
    ]);
    final all = await run('items_screen');
    expect(all.map((m) => m.kind), [QueryKind.file, QueryKind.file]);
  });

  test(
    'a widget is used where it is constructed, told apart by element',
    () async {
      final found = await run('ItemsScreen', usages: true);
      expect(found.map((m) => m.usedAt), [
        ['lib/routes.dart:4', 'lib/routes.dart:5'],
        ['lib/other/items_screen.dart:3'],
      ]);
    },
  );

  test('the exact name comes first', () async {
    final found = await run(
      'xcard',
      files: {...app, 'lib/aaa.dart': 'class XCardBig {}\n'},
    );
    expect(found.map((m) => m.name), ['XCard', 'XCardBig']);
  });

  test('a file that only repeats a class beside it is left out', () async {
    final files = {
      ...app,
      'lib/x_card.dart': 'class XCard {}\nclass Other {}\n',
    };
    final both = await run('card', files: files);
    expect(both.where((m) => m.kind == QueryKind.file), isEmpty);
    final asked = await run('card', kind: QueryKind.file, files: files);
    expect(asked.map((m) => m.name), ['x_card.dart']);
    // Nothing beside it says where it is.
    final alone = await run('x_c', files: files);
    expect(alone.map((m) => m.name), ['x_card.dart']);
  });

  test('usages reach into a path package', () async {
    final found = await run('XCard', usages: true);
    expect(found.single.usedAt, [
      'lib/routes.dart:6',
      'lib/routes.dart:7',
      'lib/routes.dart:8',
    ]);
  });

  test('a provider is used where it is read, tests included', () async {
    final m = (await run(
      'itemsRepository',
      kind: QueryKind.provider,
      usages: true,
    )).single;
    expect((m.kind, m.line), (QueryKind.provider, 3));
    expect(m.usedAt, [
      'lib/reader.dart:5',
      'lib/reader.dart:6',
      'test/reader_test.dart:3',
    ]);
  });

  test('a family provider is used where it is called', () async {
    final found = await run('itemProvider', usages: true);
    expect(found.single.usedAt, ['lib/reader.dart:7']);
  });

  test('a file is used where it is imported', () async {
    final found = await run('providers', kind: QueryKind.file, usages: true);
    expect((found.single.name, found.single.line), ('providers.dart', 1));
    expect(found.single.usedAt, [
      'lib/reader.dart:2',
      'test/reader_test.dart:1',
    ]);
  });

  test('a local or member of the same name is not a use', () async {
    final found = await run(
      'itemProvider',
      usages: true,
      files: {
        ...app,
        'lib/providers.dart':
            '${app['lib/providers.dart']}'
            'void f() {\n  final itemProvider = 1;\n  itemProvider.isEven;\n}\n',
      },
    );
    expect(found.single.usedAt, ['lib/reader.dart:7']);
  });

  test('a file with a syntax error is named and still answered', () async {
    final root = tempProject(
      files: {...app, 'lib/broken.dart': 'class Broken {}\nclass {\n'},
    );
    final broken = <String>[];
    final found = await query(
      Project.open(root),
      'Broken',
      kind: QueryKind.klass,
      usages: true,
      onBroken: broken.add,
    );
    expect(found.single.path, 'lib/broken.dart');
    expect(broken, ['lib/broken.dart']);
  });

  test('a broken file outside lib is named when usages search it', () async {
    final root = tempProject(
      files: {...app, 'test/broken_test.dart': 'class {\n'},
    );
    final broken = <String>[];
    await query(
      Project.open(root),
      'ItemsScreen',
      usages: true,
      onBroken: broken.add,
    );
    expect(broken, ['test/broken_test.dart']);
  });

  group('usages are never silently short:', () {
    final noConfig = {...app}..remove('.dart_tool/package_config.json');
    final cases = {
      'no package_config': noConfig,
      'a package the config does not know': {
        ...app,
        'lib/new.dart': "import 'package:gone/gone.dart';\n",
      },
      'a package the config points nowhere for': {
        ...app,
        '.dart_tool/package_config.json': packageConfig.replaceFirst(
          '../packages/x',
          '../packages/moved',
        ),
      },
      'a missing file, exported': {
        ...app,
        'lib/new.dart': "export 'gone.dart';\n",
      },
    };
    for (final MapEntry(key: name, value: files) in cases.entries) {
      test(name, () {
        expect(
          run('ItemsScreen', usages: true, files: files),
          checkError('pub get'),
        );
      });
    }

    test('a file that is not UTF-8', () {
      final root = tempProject(files: app);
      File(p.join(root, 'test/latin.dart'))
          .writeAsBytesSync([47, 47, 32, 0xE9, 10]);
      expect(
        query(Project.open(root), 'ItemsScreen', usages: true),
        checkError('test/latin.dart'),
      );
    });
  });
}
