// spec: CA-1, CA-6
import 'dart:io';

import 'package:code_agent/src/project.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/fixtures.dart';
import 'support/workspace.dart';

void main() {
  test('opens the nearest pubspec above, in a path with a space', () {
    final root = tempProject(files: {'lib/src/a.dart': ''});
    final project = Project.open(p.join(root, 'lib', 'src'));
    expect(root, contains(' '));
    expect(
      (project.root, project.name, project.kind),
      (root, 'demo', ProjectKind.plain),
    );
  });

  test('a project with the architecture check is a starter-kit one', () {
    expect(Project.open(tempProject(kit: true)).kind, ProjectKind.starterKit);
  });

  test('a folder that is no project is an error naming it', () {
    final dir = tempDir({'a.dart': ''});
    expect(() => Project.open(dir), checkError(dir));
  });

  test('a path that does not exist is an error, not its parent project', () {
    final missing = p.join(tempProject(), 'nope');
    expect(() => Project.open(missing), checkError(missing));
  });

  test('lists lib and packages/*/lib, without generated l10n', () {
    final root = tempProject(
      files: {
        'lib/a.dart': '',
        'lib/l10n/app_localizations.dart': '',
        'lib/l10n/app_localizations_ar.dart': '',
        'lib/notes.txt': '',
        'packages/x/lib/b.dart': '',
        'packages/x/test/c.dart': '',
        'test/d.dart': '',
      },
    );
    expect(Project.open(root).dartFiles(), [
      'lib/a.dart',
      'packages/x/lib/b.dart',
    ]);
  });

  test('changed files are the diff against HEAD plus untracked ones', () {
    final root = tempProject(
      files: {'lib/a.dart': '', 'lib/same.dart': '', '.gitignore': 'x.dart\n'},
    );
    git(root, ['init', '-q']);
    git(root, ['add', '.']);
    git(root, [
      '-c',
      'user.name=t',
      '-c',
      'user.email=t@t',
      'commit',
      '-qm',
      'i',
    ]);
    File(p.join(root, 'lib/a.dart')).writeAsStringSync('// changed');
    File(p.join(root, 'lib/new file.dart')).writeAsStringSync('');
    File(p.join(root, 'lib/x.dart')).writeAsStringSync('');
    expect(Project.open(root).changedFiles(), {
      'lib/a.dart',
      'lib/new file.dart',
    });
  });

  test('changed files without git is an error', () {
    final project = Project.open(tempProject());
    expect(project.changedFiles, checkError('git'));
  });

  group('a folder inside an enclosing project opens that project:', () {
    for (final (name, folder) in [
      ('a workspace member', 'packages/a'),
      ('a member listed by a glob', 'modules/m'),
      ('a path package', 'packages/b'),
      ('a path package of a path package', 'packages/c'),
    ]) {
      test(name, () {
        final root = tempDir(workspace);
        final project = Project.open(p.join(root, folder));
        expect(
          (project.root, project.name, project.package, project.note),
          (root, 'ws', folder, null),
        );
      });
    }

    test('its root is opened as itself', () {
      final root = tempDir(workspace);
      final project = Project.open(p.join(root, 'lib'));
      expect((project.root, project.package), (root, null));
    });

    test('every member\'s lib is listed', () {
      expect(Project.open(tempDir(workspace)).dartFiles(), [
        'lib/app.dart',
        'modules/m/lib/m.dart',
        'packages/a/lib/a.dart',
      ]);
    });
  });

  group('a project of its own is not swallowed:', () {
    for (final (name, folder) in [
      ('an app that only sits inside', 'sandbox/gen'),
      ('an example that depends on a member', 'packages/a/example'),
    ]) {
      test(name, () {
        final root = tempDir(workspace);
        final project = Project.open(p.join(root, folder));
        expect(
          (project.root, project.package, project.note),
          (p.join(root, folder), null, null),
        );
      });
    }
  });

  test('a member whose workspace cannot be found says so', () {
    final dir = tempDir({
      'lost/pubspec.yaml': 'name: lost\nresolution: workspace\n',
    });
    final project = Project.open(p.join(dir, 'lost'));
    expect(project.package, isNull);
    expect(project.note, contains('only this package was read'));
  });
}
