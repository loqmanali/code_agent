// spec: CA-3
// A small two-package project for the tests that resolve code.

/// What `pub get` writes, for `demo` and its path package `x`.
const packageConfig = '''
{"configVersion": 2, "packages": [
  {"name": "demo", "rootUri": "../", "packageUri": "lib/", "languageVersion": "3.10"},
  {"name": "x", "rootUri": "../packages/x", "packageUri": "lib/", "languageVersion": "3.10"}
]}
''';

const app = {
  '.dart_tool/package_config.json': packageConfig,
  'lib/core.dart': '''
class StatelessWidget { const StatelessWidget(); }
class Provider<T> {
  Provider(T Function() create);
  Provider<T> get notifier => this;
}
class FamilyProvider<T> { T? call(String id) => null; }
class Ref { void watch(Object? provider) {} }
''',
  'lib/items_screen.dart': '''
import 'package:demo/core.dart';

/// The [ItemsScreen] comment is not a use.
class ItemsScreen extends StatelessWidget {
  const ItemsScreen({this.title = ''});
  const ItemsScreen.empty() : title = '';
  final String title;
}
''',
  'lib/providers.dart': '''
import 'package:demo/core.dart';

final itemsRepositoryProvider = Provider<int>(() => 1);
final itemProvider = FamilyProvider<int>();
''',
  'lib/routes.dart': '''
import 'package:demo/items_screen.dart';
import 'package:x/x.dart';

Object a() => const ItemsScreen();
Object b() => const ItemsScreen.empty();
Object c() => const XCard();
void take(XCard card) {}
void d() => take(const .new());
''',
  'lib/reader.dart': '''
import 'core.dart';
import 'providers.dart' as di;

void read(Ref ref) {
  ref.watch(di.itemsRepositoryProvider);
  ref.watch(di.itemsRepositoryProvider.notifier);
  ref.watch(di.itemProvider('1'));
}
''',
  'lib/other/items_screen.dart': '''
class ItemsScreen {}

Object other() => ItemsScreen();
''',
  'test/reader_test.dart': '''
import 'package:demo/providers.dart';

Object used() => itemsRepositoryProvider;
''',
  'packages/x/pubspec.yaml': 'name: x\n',
  'packages/x/lib/x.dart': '''
import 'package:demo/core.dart';

class XCard extends StatelessWidget {
  const XCard();
}
''',
};
