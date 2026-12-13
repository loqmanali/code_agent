// spec: CA-4, CA-6
import 'package:code_agent/src/check/finding.dart';
import 'package:code_agent/src/model/map.dart';
import 'package:code_agent/src/model/query.dart';
import 'package:code_agent/src/model/sources.dart';
import 'package:code_agent/src/project.dart';
import 'package:code_agent/src/server/format.dart';
import 'package:test/test.dart';

import '../support/fixtures.dart';

const fix = '  fix=manual (skill flutter-setstate-to-riverpod)';

List<Finding> setStates(int n) => [
  for (var i = 1; i <= n; i++) Finding('set-state', 'lib/a.dart', i, 'no'),
];

void main() {
  group('findings', () {
    test('one per line, then a count per rule', () {
      expect(
        formatFindings(const [
          Finding('set-state', 'lib/a.dart', 8, 'setState: no'),
          Finding('lines', 'lib/b.dart', 1, '401 lines'),
        ]),
        '[set-state] lib/a.dart:8 setState: no$fix\n'
        '[lines] lib/b.dart:1 401 lines\n'
        'counts: set-state=1, lines=1',
      );
    });

    test('a classes finding is labelled a warning', () {
      expect(
        formatFindings(const [
          Finding('classes', 'lib/b.dart', 9, '4 public classes'),
        ]),
        startsWith('[classes] lib/b.dart:9 warning: 4 public classes\n'),
      );
    });

    test('50 lines, then what is left, counted over all of them', () {
      final lines = formatFindings(setStates(60)).split('\n');
      expect(lines, hasLength(52));
      expect(lines[49], '[set-state] lib/a.dart:50 no$fix');
      expect(lines.sublist(50), [
        'more: 10 (from: 50)',
        'counts: set-state=60',
      ]);
      final rest = formatFindings(setStates(60), from: 50).split('\n');
      expect(rest.first, '[set-state] lib/a.dart:51 no$fix');
      expect(rest, hasLength(11));
    });

    test('a page past the end is not called clean', () {
      expect(
        formatFindings(setStates(2), from: 5),
        'nothing from 5\ncounts: set-state=2',
      );
    });

    test('baselined and exempt findings are counted, not listed', () {
      const old = [
        Finding('lines', 'lib/a.dart', 1, 'x', baselined: true),
        Finding('lines', 'lib/b.dart', 1, 'x', baselined: true),
        Finding('hooks', 'packages/x/a.dart', 1, 'x', exempt: true),
      ];
      expect(formatFindings(old), 'clean: 0 findings\nbaselined: 2, exempt: 1');
    });

    test('none is clean', () {
      expect(formatFindings(const []), 'clean: 0 findings');
    });
  });

  test('a map reads like the spec, layers from the inside out', () {
    final long = SourceFile('lib/long.dart', 401, false, parseEmpty());
    final map = ProjectMap(
      'demo',
      ProjectKind.starterKit,
      fileCount: 9,
      features: const [
        FeatureInfo(
          'items',
          layers: ['application', 'data', 'domain', 'extra', 'presentation'],
          screens: ['ItemsScreen', 'ItemDetailScreen'],
          routes: ['/items', '/items/:id'],
          providers: [
            ProviderInfo(
              'aProvider',
              'Provider',
              'lib/features/items/application/p.dart',
              1,
            ),
            ProviderInfo(
              'bProvider',
              'FutureProvider',
              'lib/features/items/application/p.dart',
              2,
            ),
          ],
        ),
        FeatureInfo(
          'empty',
          layers: [],
          screens: [],
          routes: [],
          providers: [],
        ),
      ],
      otherProviders: const [
        ProviderInfo('cProvider', 'Provider', 'lib/core/c.dart', 3),
      ],
      otherScreens: ['NotFoundScreen'],
      otherRoutes: ['/home'],
      unlistedRoutes: 2,
      longFiles: [long],
      brokenFiles: ['lib/x.dart'],
    );
    expect(
      formatMap(map),
      'starter-kit app "demo"  features=2  files=9\n'
      'items  layers=domain,application,data,presentation,extra  '
      'screens=ItemsScreen,\n'
      '    ItemDetailScreen  providers=2  routes=/items,/items/:id\n'
      '  application/p.dart: aProvider Provider, bProvider FutureProvider\n'
      'empty  providers=0\n'
      'other providers=1\n'
      '  lib/core/c.dart: cProvider Provider\n'
      'other screens=NotFoundScreen\n'
      'other routes=/home\n'
      '+2 routes with a computed path, not listed\n'
      'over 300 lines: lib/long.dart (401)\n'
      'broken (syntax error or not UTF-8): lib/x.dart',
    );
  });

  test('a long map line is wrapped at its commas, losing nothing', () {
    final routes = [for (var i = 0; i < 40; i++) '/route-number-$i'];
    final map = ProjectMap(
      'demo',
      ProjectKind.plain,
      fileCount: 1,
      features: const [],
      otherProviders: const [],
      otherScreens: const [],
      otherRoutes: routes,
      unlistedRoutes: 0,
      longFiles: const [],
      brokenFiles: const [],
    );
    final lines = formatMap(map).split('\n').skip(1).toList();
    expect(lines.length, greaterThan(3));
    expect(lines.every((l) => l.length <= 120), isTrue);
    expect(lines.skip(1).every((l) => l.startsWith('    ')), isTrue);
    expect(
      lines.map((l) => l.trim()).join(),
      'other routes=${routes.join(',')}',
    );
  });

  group('matches', () {
    const match = Match('a', 'lib/a.dart', QueryKind.klass, 3, [
      'lib/b.dart:1',
      'lib/b.dart:9',
      'test/c.dart:2',
    ]);

    test('uses are grouped by file', () {
      expect(
        formatMatches([match], usages: true),
        'class a lib/a.dart:3  used=3\n'
        '  lib/b.dart:1,9\n'
        '  test/c.dart:2',
      );
    });

    test('no uses asked, none shown; none found, said', () {
      expect(formatMatches([match]), 'class a lib/a.dart:3');
      expect(
        formatMatches(const [
          Match('b', 'lib/b.dart', QueryKind.widget, 1),
        ], usages: true),
        'widget b lib/b.dart:1  used=0',
      );
    });

    test('broken files are named, with or without matches', () {
      expect(
        formatMatches(const [], broken: ['lib/x.dart', 'test/y.dart']),
        'no matches\n'
        'broken (syntax error or not UTF-8), searched only partly: '
        'lib/x.dart, test/y.dart',
      );
    });

    test('the output is capped and says so', () {
      final out = formatMatches([match, match], usages: true, limit: 4);
      expect(out.split('\n'), hasLength(5));
      expect(out, endsWith('more: 2 lines (from: 4)'));
    });

    test('the next page says whose uses it continues', () {
      expect(
        formatMatches([match, match], usages: true, limit: 4, from: 4),
        'class a lib/a.dart:3  used=3 (continued)\n'
        '  lib/b.dart:1,9\n'
        '  test/c.dart:2',
      );
      expect(formatMatches([match], from: 9), 'nothing from 9');
    });
  });
}
