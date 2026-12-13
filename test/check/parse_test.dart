// spec: CA-1
import 'package:code_agent/src/check/finding.dart';
import 'package:code_agent/src/check/parse.dart';
import 'package:test/test.dart';

Finding one(String line) => parseScannerOutput('$line\n').single;

void main() {
  test('reads rule, path, line and message', () {
    final f = one('[set-state] lib/a.dart:8 setState: state lives in Riverpod');
    expect((f.rule, f.path, f.line), ('set-state', 'lib/a.dart', 8));
    expect(f.message, 'setState: state lives in Riverpod');
    expect((f.baselined, f.exempt), (false, false));
    expect(f.alsoAt, isEmpty);
  });

  test('keeps a path with spaces and line 0', () {
    final f = one('[secret-file] a dir/.env:0 tracked .env file');
    expect((f.path, f.line), ('a dir/.env', 0));
  });

  test('marks a baselined finding', () {
    final f = one(
      '[set-state] lib/a.dart:8 setState: move state to Riverpod (baselined)',
    );
    expect(f.baselined, isTrue);
  });

  test('marks a baselined duplicate, where the mark is mid-line', () {
    final f = one(
      '[duplicates] lib/a.dart:1 9-line block [0123456789] (baselined) '
      'also at: lib/b.dart:4',
    );
    expect(f.baselined, isTrue);
    expect(f.alsoAt, ['lib/b.dart:4']);
  });

  test('marks an exempt finding', () {
    final f = one('exempt [set-state] packages/x/lib/a.dart:3 msg');
    expect(f.exempt, isTrue);
    expect((f.rule, f.path, f.line), ('set-state', 'packages/x/lib/a.dart', 3));
  });

  test('reads the other places of a duplicate', () {
    final f = one(
      '[duplicates] lib/a.dart:1 9-line block [0123456789] '
      'also at: lib/b.dart:4, lib/c.dart:7',
    );
    expect(f.alsoAt, ['lib/b.dart:4', 'lib/c.dart:7']);
  });

  test('ignores the summary lines', () {
    expect(
      parseScannerOutput('''
flutter_code_guard: 1 failures, 0 warnings, 3 files (baseline: off)
check_architecture: OK (2 pubspecs, 1 exempt package(s))
check_architecture: FAILED with 2 violation(s)
exempt-package: packages/x is exempt (copied kit): 1 violation(s) listed above are not enforced

'''),
      isEmpty,
    );
  });

  test('an unknown line is an error that carries it', () {
    for (final line in ['Unhandled exception:', 'usage: flutter_code_guard']) {
      expect(
        () => parseScannerOutput(line),
        throwsA(
          isA<CheckException>().having(
            (e) => e.message,
            'message',
            contains(line),
          ),
        ),
      );
    }
  });
}
