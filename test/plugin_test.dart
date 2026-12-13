// spec: CA-7
// The manifests agree with the package and point at files that exist.
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

Map<String, Object?> json(String path) =>
    jsonDecode(File(path).readAsStringSync()) as Map<String, Object?>;

void main() {
  final plugin = json('.claude-plugin/plugin.json');

  test('plugin, marketplace and package agree', () {
    final market = json('.claude-plugin/marketplace.json');
    final entry = (market['plugins'] as List).single as Map;
    expect(market['name'], 'loqman-code-agent');
    expect((entry['name'], entry['source']), (plugin['name'], './'));
    expect(
      File('pubspec.yaml').readAsStringSync(),
      contains('\nversion: ${plugin['version']}\n'),
    );
  });

  test('the server command is the executable launcher', () {
    final server = (plugin['mcpServers'] as Map)['code-agent'] as Map;
    const prefix = r'${CLAUDE_PLUGIN_ROOT}/';
    final command = server['command'] as String;
    expect(command, startsWith(prefix));
    final launcher = File(command.substring(prefix.length)).statSync();
    expect(launcher.type, FileSystemEntityType.file);
    expect(launcher.mode & 0x49, isNot(0), reason: 'not executable');
  });
}
