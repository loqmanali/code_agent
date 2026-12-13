// spec: CA-2, CA-6
import 'dart:io';

import 'package:code_agent/src/model/map.dart';
import 'package:code_agent/src/project.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/fixtures.dart';

const items = {
  'lib/features/items/items.dart': "export 'presentation/routes.dart';\n",
  'lib/features/items/presentation/items_screen.dart': '''
class ItemsScreen extends ConsumerWidget {}
class ScreenHeader extends StatelessWidget {}
class FakeScreen {}
''',
  'lib/features/items/application/items_providers.dart': '''
final itemsControllerProvider =
    AsyncNotifierProvider<ItemsController, List<Item>>(
      ItemsController.new,
      retry: (_, _) => null,
    );

final itemProvider = FutureProvider.autoDispose.family<Item, String>(
  (ref, id) => ref.watch(itemsRepositoryProvider).byId(id),
);

final itemsServiceProvider = Provider<ItemsService>(
  (ref) => ItemsService(),
);

final selectedProvider = itemProvider('1');
final other = Object();
''',
  'lib/features/items/presentation/routes.dart': r'''
const String itemsPath = '/items';
const String newItemPath = '$itemsPath/new';
const String itemsTitle = 'Items';
const searchPath = '/search';
const otherPath = Object();
String itemPath(String id) => '/items/$id';
''',
};

ProjectMap mapOf(Map<String, String> files, {bool kit = false}) =>
    buildMap(Project.open(tempProject(kit: kit, files: files)));

void main() {
  test('maps a feature: layers, screens, providers, routes', () {
    final map = mapOf(items, kit: true);
    expect(
      (map.name, map.kind, map.fileCount),
      ('demo', ProjectKind.starterKit, 4),
    );
    final feature = map.features.single;
    expect(feature.name, 'items');
    expect(feature.layers, ['application', 'presentation']);
    expect(feature.screens, ['ItemsScreen']);
    expect(feature.providers.map((p) => (p.name, p.type, p.line)), [
      ('itemsControllerProvider', 'AsyncNotifierProvider', 1),
      ('itemProvider', 'FutureProvider', 7),
      ('itemsServiceProvider', 'Provider', 11),
    ]);
    expect(
      feature.providers.first.path,
      'lib/features/items/application/items_providers.dart',
    );
    expect(feature.routes, ['/items', '/items/new', '/search']);
    expect(map.otherProviders, isEmpty);
    expect(map.longFiles, isEmpty);
    expect(map.brokenFiles, isEmpty);
  });

  test('a file with a syntax error is named and the rest is still mapped', () {
    final map = mapOf({
      ...items,
      'lib/features/items/domain/broken.dart':
          "final brokenProvider = Provider((ref) => 1);\nclass A {\n",
    });
    expect(map.brokenFiles, ['lib/features/items/domain/broken.dart']);
    final feature = map.features.single;
    expect(feature.screens, ['ItemsScreen']);
    expect(feature.providers.map((p) => p.name), contains('brokenProvider'));
    expect(feature.providers, hasLength(4));
  });

  test('a file that is not UTF-8 is named, not a crash', () {
    final root = tempProject(files: items);
    // `// café` in Latin-1.
    File(p.join(root, 'lib/latin.dart'))
        .writeAsBytesSync([47, 47, 32, 99, 97, 102, 0xE9, 10]);
    final map = buildMap(Project.open(root));
    expect(map.brokenFiles, ['lib/latin.dart']);
    expect(map.features.single.screens, ['ItemsScreen']);
  });

  test('providers outside lib/features are listed apart', () {
    final map = mapOf({
      'lib/a.dart': 'final countProvider = StateProvider<int>((ref) => 0);\n',
      'packages/x/lib/b.dart':
          'final xProvider = rp.NotifierProvider.autoDispose<A, int>(A.new);\n',
    });
    expect(map.features, isEmpty);
    expect(map.otherProviders.map((p) => (p.name, p.type)), [
      ('countProvider', 'StateProvider'),
      ('xProvider', 'NotifierProvider'),
    ]);
  });

  test('long files are those over 300 lines', () {
    final map = mapOf({
      'lib/short.dart': '//\n' * 300,
      'lib/long.dart': '//\n' * 301,
    });
    expect(map.longFiles.map((f) => (f.path, f.lines)), [
      ('lib/long.dart', 301),
    ]);
  });

  const router = r'''
class AppRoutes {
  static const String home = '/home';
  static const orders = '/orders';
  static const String title = 'Home';
}

class ApiConfig {
  static const String orders = '/api/orders';
}

final routes = [
  GoRoute(
    path: AppRoutes.home,
    routes: [
      GoRoute(path: 'profile', routes: [const GoRoute(path: 'edit')]),
      pending(path: 'chat'),
    ],
  ),
  GoRoute(path: '${AppRoutes.orders}/all'),
  GoRoute(path: Missing.path),
];

GoRoute pending({required String path}) => GoRoute(path: path);

GoRoute computed(String id) => GoRoute(path: '/items/$id');
''';

  test('routes: constants in classes, GoRoute paths and factories', () {
    final map = mapOf({'lib/core/router.dart': router});
    expect(map.otherRoutes, [
      '/home',
      '/orders',
      '/home/profile',
      '/home/profile/edit',
      '/home/chat',
      '/orders/all',
      'Missing.path',
    ]);
    expect(map.unlistedRoutes, 1);
  });

  test('a name defined twice is shown as written, not guessed', () {
    final map = mapOf({
      'lib/a.dart': "const aPath = '/a';\n",
      'lib/b.dart': "const aPath = '/b';\n",
      'lib/r.dart': 'final r = GoRoute(path: aPath);\n',
    });
    expect(map.otherRoutes, ['/a', '/b', 'aPath']);
  });

  test('generated files are not counted as long, nor as files', () {
    final long = '//\n' * 301;
    final map = mapOf({
      'lib/a.g.dart': long,
      'lib/b.freezed.dart': long,
      'lib/c.dart': '// GENERATED CODE - DO NOT MODIFY BY HAND\n$long',
      'lib/d.g.dart': 'final dProvider = Provider((ref) => 1);\n',
    });
    expect(map.fileCount, 0);
    expect(map.longFiles, isEmpty);
    // Code generation declares providers: still listed.
    expect(map.otherProviders.map((p) => p.name), ['dProvider']);
  });

  test('screens outside features are listed apart', () {
    final map = mapOf({
      ...items,
      'lib/core/not_found.dart':
          'class NotFoundScreen extends StatelessWidget {}\n',
    });
    expect(map.otherScreens, ['NotFoundScreen']);
    expect(map.features.single.screens, ['ItemsScreen']);
  });
}
