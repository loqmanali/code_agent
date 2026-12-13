// spec: CA-4 the command an MCP client starts: MCP over stdio.
import 'dart:async';
import 'dart:io';

import 'package:code_agent/src/server/server.dart';
import 'package:dart_mcp/stdio.dart';

/// Nothing but MCP may reach stdout: prints and stray errors go to stderr.
void main() => runZonedGuarded(
  () async {
    final server = CodeAgentServer(stdioChannel(input: stdin, output: stdout));
    await server.done; // the client closed stdin
    exit(0);
  },
  (error, stack) => stderr.writeln('code_agent: $error\n$stack'),
  zoneSpecification: ZoneSpecification(
    print: (_, _, _, line) => stderr.writeln(line),
  ),
);
