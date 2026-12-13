// spec: CA-1

/// One violation, as a scanner printed it.
final class Finding {
  const Finding(
    this.rule,
    this.path,
    this.line,
    this.message, {
    this.baselined = false,
    this.exempt = false,
    this.alsoAt = const [],
  });

  /// [path] is relative to the project root; [line] is 0 for a whole file.
  final String rule, path, message;
  final int line;

  /// Known from the project's baseline, or inside an exempt kit: not enforced.
  final bool baselined, exempt;

  /// The other `path:line` places of a duplicated block.
  final List<String> alsoAt;
}

/// The check could not give a verdict. Never to be read as "no findings".
final class CheckException implements Exception {
  const CheckException(this.message);
  final String message;

  @override
  String toString() => message;
}
