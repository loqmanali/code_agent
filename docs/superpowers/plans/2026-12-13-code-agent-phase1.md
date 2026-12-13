# code_agent phase 1 (map, query, check) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A read-only MCP server that tells an agent a Flutter project's shape and rule violations in short output.

**Architecture:** A Dart package: `check` runs the project's existing scanners and normalises their lines; `map` and `query` read the source with `package:analyzer`; a thin MCP layer formats the results. Only `lib/src/server/` imports MCP.

**Tech Stack:** Dart 3.14, `analyzer ^14.7.0`, `dart_mcp ^0.5.2`, `path`, `test`, `lints`.

**Spec:** `docs/superpowers/specs/2026-12-13-code-agent-design.md` (phase 1 only; `act` gets its own plan).

## Global Constraints

- Code, output and docs in English. No code generation. No file over 400 lines, no duplicated blocks.
- Every source and test file carries `// spec: CA-<n>` (IDs in each task title).
- Read-only: no tool writes into the target project.
- No `git init`, no commit, no push (owner has not asked). Skip the skill's commit steps.
- Tests: `dart test -r failures-only`. After each task: `dart analyze` prints `No issues found!`.
- Before using an `analyzer` or `dart_mcp` API, read it in the resolved package; analyzer 14 renamed AST members.
- Reference for MCP structure and tests: `packages/semantics_agent_mcp/` of the repository `loqmanali/semantics_agent` (`bin/`, `lib/src/server.dart`, `test/server_test.dart`, `scripts/semantics-agent-mcp.sh`).

## Review Focus

1. A project path with spaces: every tool works.
2. `root` is not a Dart project: an error naming the path, never "0 findings".
3. A file with a syntax error: `map`/`query` still answer and name the file.
4. A target project without `pub get`: `check` and `map` work; `query` with usages says it needs `pub get`.
5. A scanner that crashes or prints an unknown line: an error with its text, never a clean result.

## Files

```
pubspec.yaml  analysis_options.yaml  README.md
lib/src/project.dart          find the root, its kind, list Dart files, changed files
lib/src/check/finding.dart    Finding, CheckException
lib/src/check/parse.dart      scanner stdout -> findings
lib/src/check/run.dart        which scanners, run them, filter
lib/src/model/sources.dart    parse every file once
lib/src/model/map.dart        features, layers, screens, providers, routes
lib/src/model/query.dart      declarations and usages
lib/src/server/{server,tools,format}.dart
bin/code_agent_mcp.dart   scripts/code-agent-mcp.sh
test/...                  mirrors lib/src; test/support/fixtures.dart builds temp projects
```

---

### Task 1: Project and `check` (CA-1)

**Files:** Create `pubspec.yaml`, `analysis_options.yaml`, `lib/src/project.dart`, `lib/src/check/{finding,parse,run}.dart`; tests `test/project_test.dart`, `test/check/{parse,run}_test.dart`, `test/support/fixtures.dart`.

**Interfaces — produces:**
```dart
enum ProjectKind { starterKit, plain }          // starterKit: tool/check_architecture.dart exists
final class Project {
  final String root; final ProjectKind kind; final String name;
  static Project open(String path);             // nearest ancestor with pubspec.yaml; else CheckException
  List<String> dartFiles();                     // relative, lib/ and packages/*/lib, generated l10n excluded
  Set<String> changedFiles();                   // git diff HEAD + untracked; CheckException without git
}
final class Finding { final String rule, path, message; final int line;
  final bool baselined, exempt; final List<String> alsoAt; }
final class CheckException implements Exception { final String message; }
List<Finding> parseScannerOutput(String stdout);
typedef RunProcess = Future<ProcessResult> Function(String exe, List<String> args, String cwd);
Future<List<Finding>> check(Project p, {Set<String>? rules, List<String>? paths,
    bool changed = false, String? codeGuardScript, RunProcess? run});
```

- [ ] **Step 1: Failing parser tests.** Input lines and expectations:
  - `[set-state] lib/a.dart:8 setState: state lives in Riverpod` → rule `set-state`, path `lib/a.dart`, line 8.
  - a line ending `(baselined)` → `baselined == true`.
  - `exempt [set-state] packages/x/lib/a.dart:3 msg` → `exempt == true`.
  - `[duplicates] lib/a.dart:1 9-line block [0123456789] also at: lib/b.dart:4, lib/c.dart:7` → `alsoAt == ['lib/b.dart:4','lib/c.dart:7']`.
  - the summary lines (`flutter_code_guard: 1 failures, ...`, `check_architecture: OK (...)`, `check_architecture: FAILED with ...`, `exempt-package: ...`) → ignored.
  - `Unhandled exception:` → `throwsA(isA<CheckException>())`.
- [ ] **Step 2:** `dart test test/check/parse_test.dart` fails (no such function).
- [ ] **Step 3: Implement** `parseScannerOutput`.
- [ ] **Step 4: Failing `run`/`project` tests** with a fake `RunProcess`:
  - plain project → one call: `dart run <codeGuardScript> --root <root>`.
  - starter-kit project → `dart run tool/check_architecture.dart` with cwd root, then the code guard with `--rules lines,duplicates`, using `tool/flutter_code_guard.dart` when it exists, else `codeGuardScript`.
  - exit code other than 0 or 1 → `CheckException` carrying stderr; exit 1 with no finding lines → `CheckException`.
  - `paths: ['lib/b.dart']` keeps a duplicate whose `alsoAt` names `lib/b.dart`.
  - `rules: {'lines'}` drops the others.
  - `Project.open` on a directory without `pubspec.yaml` → `CheckException` whose message contains the path; a root containing a space works.
- [ ] **Step 5: Implement** `Project` and `check`. Default script: `$CODE_GUARD_SCRIPT`, else `$HOME/.claude/skills/flutter-code-guard/scripts/flutter_code_guard.dart`; missing → `CheckException` naming it. Arguments go as a list, never a shell string.
- [ ] **Step 6:** `dart test -r failures-only` passes; `dart analyze` clean.

### Task 2: `map` (CA-2)

**Files:** Create `lib/src/model/{sources,map}.dart`; test `test/model/map_test.dart`.

**Interfaces — consumes** `Project`. **Produces:**
```dart
final class SourceFile { final String path; final int lines; final bool hasSyntaxError; final CompilationUnit unit; }
List<SourceFile> parseSources(Project p);       // parse only, no resolution
final class ProviderInfo { final String name, type, path; final int line; }  // type: 'AsyncNotifierProvider'
final class FeatureInfo { final String name; final List<String> layers, screens, routes; final List<ProviderInfo> providers; }
final class ProjectMap { final String name; final ProjectKind kind; final int fileCount;
  final List<FeatureInfo> features; final List<ProviderInfo> otherProviders;
  final List<SourceFile> longFiles; final List<String> brokenFiles; }
ProjectMap buildMap(Project p);
```
Rules: a feature is a folder of `lib/features/`; a screen is a widget class whose name ends in `Screen`; a provider is a top-level variable whose initializer creates a `*Provider` (including `.autoDispose`/`.family` chains); a route is the value of a top-level `const String` whose name ends in `Path`; `longFiles` = over 300 lines.

- [ ] **Step 1: Failing test** on a fixture feature `items` with `presentation/items_screen.dart` (`ItemsScreen`), `application/items_providers.dart` (one `AsyncNotifierProvider` and one `FutureProvider.autoDispose.family`), `presentation/routes.dart` (`const String itemsPath = '/items';`): expect `layers == ['application','presentation']`, `screens == ['ItemsScreen']`, providers typed `AsyncNotifierProvider` and `FutureProvider`, `routes == ['/items']`. A second test: a file with a missing brace appears in `brokenFiles` and the rest is still mapped. A third: a plain project with no `features/` puts providers in `otherProviders`.
- [ ] **Step 2:** run, fails. **Step 3:** implement with `parseString(throwIfDiagnostics: false)`. **Step 4:** tests and analyze pass.

### Task 3: `query` (CA-3)

**Files:** Create `lib/src/model/query.dart`; test `test/model/query_test.dart`.

**Interfaces — consumes** `parseSources`, `ProjectMap`. **Produces:**
```dart
enum QueryKind { klass, widget, provider, file }
final class Match { final String name, path; final QueryKind kind; final int line; final List<String> usedAt; } // 'path:line'
Future<List<Match>> query(Project p, String text, {QueryKind? kind, bool usages = false});
```
`text` matches a declaration or file name, case-insensitive substring. A widget is a class extending `StatelessWidget`, `StatefulWidget`, `ConsumerWidget` or `ConsumerStatefulWidget`.

- [ ] **Step 1: Failing tests:** find a widget by part of its name with `kind: widget`; `usages: true` lists the line in another file that constructs it and does not list an unrelated class of the same name declared elsewhere; with no `.dart_tool/package_config.json`, `usages: true` throws `CheckException` containing `pub get`.
- [ ] **Step 2:** run, fails. **Step 3:** declarations from `parseSources`; usages from `AnalysisContextCollection` resolved units, matching by element, not by name. **Step 4:** tests and analyze pass.

### Task 4: MCP server (CA-4)

**Files:** Create `lib/src/server/{server,tools,format}.dart`, `bin/code_agent_mcp.dart`, `scripts/code-agent-mcp.sh`, `README.md`; tests `test/server/{format,server}_test.dart`.

**Interfaces — consumes** `check`, `buildMap`, `query`. **Produces:**
```dart
String formatFindings(List<Finding> f, {int from = 0, int limit = 50});
String formatMap(ProjectMap m);
String formatMatches(List<Match> m, {int limit = 50});
```
Tools (all take optional `root`, default the working directory): `map {}`; `query {text, kind?: class|widget|provider|file, usages?}`; `check {scope?: all|changed|paths, paths?, rules?, from?}`.

- [ ] **Step 1: Failing format tests:** one finding per line `[rule] path:line message`; `fix=manual (skill flutter-setstate-to-riverpod)` appended to `set-state`; 60 findings → 50 lines, `more: 10 (from: 50)`, then counts per rule; baselined and exempt ones are not listed but counted (`baselined: 3, exempt: 2`); none → `clean: 0 findings`. Map output follows the spec's example.
- [ ] **Step 2: Failing server test** (copy the in-memory client of semantics_agent's `server_test.dart`): the tools listed are exactly `map`, `query`, `check`; `check` on a directory that is not a project returns `isError` with the path.
- [ ] **Step 3: Implement** server, bin and launcher (nothing but MCP on stdout; messages to stderr). Read-only tool annotations if `dart_mcp` supports them.
- [ ] **Step 4:** tests and analyze pass. Start `scripts/code-agent-mcp.sh`, send `initialize` and `tools/list` on stdin, see the three tools.

### Task 5: Proof on real projects (CA-5)

**Files:** Create `test/parity_test.dart` tagged `slow`, `dart_test.yaml`, `docs/phase1-report.md`.

- [ ] **Step 1:** In a temp folder: run `bash <flutter-starter-kit skill>/scripts/create.sh demo --dir <tmp>`; expect `check` → no findings.
- [ ] **Step 2:** Seed one `setState`, one widget method, one presentation→data import, one 401-line file and one duplicated block; expect `check` to report exactly the findings the two scripts print when run by hand (compare sets of `rule path:line`). Also run on a plain project (`flutter create`) with the same seeds that apply.
- [ ] **Step 3:** `map` on the demo lists features `auth, items, settings, update_required`; `query 'ItemsScreen' usages` names `routes.dart`.
- [ ] **Step 4:** Run `check` and `map` read-only on one of the owner's real projects only if the owner names one; record output size in characters in `docs/phase1-report.md`.
- [ ] **Step 5:** `dart test` (all, including slow) passes; `check` on `code_agent` itself is clean; report every difference from the scanners, or state there is none.
