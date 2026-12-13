// spec: CA-4, CA-6
import 'dart:io';

import 'package:code_agent/src/server/server.dart';
import 'package:dart_mcp/client.dart';
import 'package:path/path.dart' as p;
import 'package:stream_channel/stream_channel.dart';
import 'package:test/test.dart';

import '../support/app.dart';
import '../support/fixtures.dart';
import '../support/workspace.dart';

/// Stands in for the code guard: a real process, known output.
const fakeGuard = r'''
import 'dart:io';
void main() {
  print('[classes] lib/core.dart:4 4 public top-level classes');
  print('[set-state] lib/reader.dart:5 setState: move state to Riverpod');
  print('flutter_code_guard: 1 failures, 1 warnings, 2 files (baseline: off)');
  exitCode = 1;
}
''';

Future<ServerConnection> connect(String root) async {
  final controller = StreamChannelController<String>();
  final guard = p.join(tempDir({'guard.dart': fakeGuard}), 'guard.dart');
  CodeAgentServer(controller.local, defaultRoot: root, codeGuardScript: guard);
  final client = MCPClient(Implementation(name: 'test', version: '0'));
  final server = client.connectServer(controller.foreign);
  await server.initialize(
    InitializeRequest(
      protocolVersion: ProtocolVersion.latestSupported,
      capabilities: client.capabilities,
      clientInfo: client.implementation,
    ),
  );
  server.notifyInitialized();
  return server;
}

void main() {
  late String root;
  late ServerConnection server;

  setUp(() async {
    root = tempProject(files: app);
    server = await connect(root);
  });

  Future<(bool, String)> call(
    String name, [
    Map<String, Object?> args = const {},
  ]) async {
    final r = await server.callTool(
      CallToolRequest(name: name, arguments: args),
    );
    return (r.isError == true, (r.content.first as TextContent).text);
  }

  test('lists exactly map, query and check, all read-only', () async {
    final tools = (await server.listTools()).tools;
    expect(tools.map((t) => t.name), ['map', 'query', 'check']);
    expect(tools.map((t) => t.toolAnnotations?.readOnlyHint), [
      true,
      true,
      true,
    ]);
  });

  test('map uses the default root, or the one given', () async {
    final (error, text) = await call('map');
    expect(error, isFalse, reason: text);
    expect(text, startsWith('plain project "demo"'));
    final other = tempDir({'pubspec.yaml': 'name: other\n'});
    expect((await call('map', {'root': other})).$2, contains('"other"'));
  });

  test('check formats what the scanner printed', () async {
    final (error, text) = await call('check');
    expect(error, isFalse, reason: text);
    expect(text, contains('[classes] lib/core.dart:4 warning: 4 public'));
    expect(text, contains('counts: classes=1, set-state=1'));
    expect(
      (await call('check', {
        'paths': ['lib/reader.dart'],
      })).$2,
      startsWith('[set-state]'),
    );
    expect(
      (await call('check', {
        'rules': ['classes'],
        'from': 0,
      })).$2,
      startsWith('[classes]'),
    );
  });

  test('query finds, with usages, and names broken files', () async {
    File(p.join(root, 'lib/broken.dart')).writeAsStringSync('class {\n');
    final (error, text) = await call('query', {
      'text': 'XCard',
      'kind': 'widget',
      'usages': true,
    });
    expect(error, isFalse, reason: text);
    expect(text, contains('widget XCard packages/x/lib/x.dart:3  used=3'));
    expect(text, contains('lib/routes.dart:6,7,8'));
    expect(text, contains('searched only partly: lib/broken.dart'));
  });

  test('a folder that is no project is an error naming it', () async {
    final dir = tempDir({'a.txt': ''});
    for (final tool in ['map', 'check']) {
      final (error, text) = await call(tool, {'root': dir});
      expect(error, isTrue);
      expect(text, contains(dir));
    }
  });

  test('a member folder is answered from its workspace, and told so', () async {
    final ws = tempDir(workspace);
    final member = p.join(ws, 'packages/a');
    final (error, used) = await call('query', {
      'text': 'AKit',
      'usages': true,
      'root': member,
    });
    expect(error, isFalse, reason: used);
    expect(used, startsWith('root: $ws'));
    // The app's use, outside the folder asked for.
    expect(used, contains('lib/app.dart:3'));
    final mapped = (await call('map', {'root': member})).$2;
    expect(mapped, startsWith('root: $ws'));
    expect(mapped, contains('only packages/a'));
    expect(mapped, contains('"a"'));
    expect((await call('check', {'root': member})).$2, startsWith('root: $ws'));
  });

  test('scope changed with nothing changed says nothing was checked', () async {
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
    expect(
      (await call('check', {'scope': 'changed'})).$2,
      'no changed files: nothing was checked',
    );
    File(p.join(root, 'lib/reader.dart')).writeAsStringSync('// x\n');
    expect(
      (await call('check', {'scope': 'changed'})).$2,
      allOf(startsWith('[set-state]'), endsWith('changed files: 1')),
    );
  });

  test('query pages with from', () async {
    final all = (await call('query', {'text': 'items'})).$2.split('\n');
    final rest = (await call('query', {'text': 'items', 'from': 1})).$2;
    expect(rest.split('\n'), all.sublist(1));
  });

  final refused = <String, (String, Map<String, Object?>)>{
    'empty paths': ('check', {'paths': <String>[]}),
    'empty paths with their scope': (
      'check',
      {'scope': 'paths', 'paths': <String>[]},
    ),
    'scope paths without paths': ('check', {'scope': 'paths'}),
    'paths with another scope': (
      'check',
      {
        'scope': 'all',
        'paths': ['lib'],
      },
    ),
    'empty rules': ('check', {'rules': <String>[]}),
    'a negative page': ('check', {'from': -1}),
    'a negative query page': ('query', {'text': 'a', 'from': -1}),
    'an unknown scope': ('check', {'scope': 'everything'}),
    'a misspelt argument': ('check', {'path': 'lib'}),
    'an unknown kind': ('query', {'text': 'a', 'kind': 'method'}),
    'a query without text': ('query', {}),
  };
  for (final MapEntry(key: name, value: (tool, args)) in refused.entries) {
    test('refuses $name', () async {
      expect((await call(tool, args)).$1, isTrue);
    });
  }

  test('an unexpected exception is an answer, and the server lives', () async {
    final bad = tempDir();
    File(p.join(bad, 'pubspec.yaml')).writeAsBytesSync([0xE9, 0xFF]);
    final (error, text) = await call('map', {'root': bad});
    expect(error, isTrue);
    expect(text, contains('FileSystemException'));
    expect(text, isNot(contains('#0')), reason: 'no stack trace');
    expect((await call('map')).$1, isFalse);
  });
}
