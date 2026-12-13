// spec: CA-1
import 'dart:convert';

import 'finding.dart';

/// `[rule] path:line message`, as both scanners print it; the architecture
/// check puts `exempt ` in front for a copied kit.
final _finding = RegExp(r'^(exempt )?\[([a-z0-9-]+)\] (.+?):(\d+) (.*)$');
final _summary = RegExp(
  r'^(flutter_code_guard: |check_architecture: |exempt-package: )',
);
final _alsoAt = RegExp(r' also at: (.*)$');

/// Reads a scanner's stdout. A line it does not know is an error: it may be a
/// crash, and dropping it would report a broken run as clean.
List<Finding> parseScannerOutput(String stdout) {
  final out = <Finding>[];
  for (final line in LineSplitter.split(stdout)) {
    if (line.trim().isEmpty || _summary.hasMatch(line)) continue;
    final m = _finding.firstMatch(line);
    if (m == null) throw CheckException('unknown scanner line: $line');
    final rule = m[2]!, message = m[5]!;
    out.add(
      Finding(
        rule,
        m[3]!,
        int.parse(m[4]!),
        message,
        // The code guard writes it before `also at:` on a duplicate.
        baselined: message.contains('(baselined)'),
        exempt: m[1] != null,
        alsoAt: rule == 'duplicates'
            ? _alsoAt.firstMatch(message)?.group(1)?.split(', ') ?? const []
            : const [],
      ),
    );
  }
  return out;
}
