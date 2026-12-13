// spec: CA-4, CA-6
import 'dart:io';

import 'package:dart_mcp/server.dart';
import 'package:path/path.dart' as p;

import '../check/finding.dart';
import '../check/run.dart';
import '../model/analysis.dart';
import '../model/map.dart';
import '../model/query.dart';
import '../project.dart';
import 'format.dart';
import 'tools.dart';

base class CodeAgentServer extends MCPServer with ToolsSupport {
  CodeAgentServer(super.channel, {String? defaultRoot, this.codeGuardScript})
    : defaultRoot = defaultRoot ?? Directory.current.path,
      super.fromStreamChannel(
        implementation: Implementation(name: 'code_agent', version: '0.1.1'),
        instructions:
            'Reads a Flutter project without changing it: map for its shape, '
            'query for declarations and their users, check for rule '
            'violations.',
      ) {
    registerTool(mapTool, _answer(_map));
    registerTool(queryTool, _answer(_query));
    registerTool(checkTool, _answer(_check));
  }

  final String defaultRoot;
  final String? codeGuardScript;

  /// The one kept analysis: only the first `usages` call on a project is slow.
  final _analysis = Analysis();

  /// Whatever a tool throws becomes its answer; the server stays up.
  Future<CallToolResult> Function(CallToolRequest) _answer(
    Future<String> Function(Map<String, Object?> args) tool,
  ) => (request) async {
    try {
      final text = await tool(request.arguments ?? const {});
      return CallToolResult(content: [TextContent(text: text)]);
    } catch (e, s) {
      if (e is! CheckException) stderr.writeln('code_agent: $e\n$s');
      return CallToolResult(content: [TextContent(text: '$e')], isError: true);
    }
  };

  Project _project(Map<String, Object?> args) =>
      Project.open(p.join(defaultRoot, args['root'] as String? ?? ''));

  /// Says which root answered when it is not the folder that was asked in.
  String _from(Project project, String covers) => [
    if (project.package != null)
      'root: ${project.root} (asked in ${project.package}; $covers)\n',
    if (project.note != null) 'note: ${project.note}\n',
  ].join();

  Future<String> _map(Map<String, Object?> args) async {
    final project = _project(args);
    final only =
        'mapped only ${project.package}, paths below are relative to it';
    return _from(project, only) + formatMap(buildMap(project.asked));
  }

  Future<String> _query(Map<String, Object?> args) async {
    final project = _project(args);
    final usages = args['usages'] == true;
    final broken = <String>[];
    final found = await query(
      project,
      args['text'] as String,
      kind: queryKinds[args['kind']],
      usages: usages,
      onBroken: broken.add,
      analysis: _analysis,
    );
    return _from(project, 'names and usages cover the whole root') +
        formatMatches(
          found,
          from: args['from'] as int? ?? 0,
          usages: usages,
          broken: broken,
        );
  }

  Future<String> _check(Map<String, Object?> args) async {
    final paths = (args['paths'] as List?)?.cast<String>();
    final rules = (args['rules'] as List?)?.cast<String>().toSet();
    final scope = args['scope'] ?? (paths == null ? 'all' : 'paths');
    // Each of these would filter everything out and read as clean.
    if (paths != null && paths.isEmpty) {
      throw const CheckException('paths is empty: name files, or leave it out');
    }
    if (rules != null && rules.isEmpty) {
      throw const CheckException('rules is empty: name rules, or leave it out');
    }
    if ((scope == 'paths') != (paths != null)) {
      throw const CheckException('scope "paths" and `paths` go together');
    }
    final project = _project(args);
    final head = _from(project, 'only its findings are shown');
    var tail = '';
    if (scope == 'changed') {
      final inside = project.package;
      final changed = project.changedFiles().where(
        (f) => inside == null || p.isWithin(inside, f),
      );
      // A clean verdict over no files would read as a clean project.
      if (changed.isEmpty) {
        return '${head}no changed files: nothing was checked';
      }
      tail = '\nchanged files: ${changed.length}';
    }
    final found = await check(
      project,
      rules: rules,
      paths: paths,
      changed: scope == 'changed',
      codeGuardScript: codeGuardScript,
    );
    final from = args['from'] as int? ?? 0;
    return head + formatFindings(found, from: from) + tail;
  }
}
