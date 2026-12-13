# code_agent: design

Date: 2026-12-13. Status: approved by the owner in chat (2026-12-13).

## Intent
`semantics_agent` gives an agent a short, structured view of a **running** app and runs many steps
in one call. `code_agent` does the same for the **source code** of a Flutter project: the rules of
the skills `flutter-code-guard`, `flutter-setstate-to-riverpod` and `flutter-starter-kit` become
tools the agent calls, not text it has to read and apply by hand.

Success: on a real project the agent learns its shape and every rule violation in two calls
(`map`, `check`) without reading files, and adds a feature or moves code in one `act` call that
does not leave the project failing analysis.

## Goals
- Four MCP tools: `map`, `query`, `check`, `act`.
- `map`, `query` and `act` read the real Dart syntax tree (`package:analyzer`), not text.
- `check` gives exactly the verdict the project's own gate gives.
- Short output, capped, one finding per line.

## Non-goals
- Not a replacement for the official Dart MCP server (analyze, pub, hot reload stay there).
- Not an automatic `setState` to Riverpod migration (it needs judgement, see the skill's traps).
- Not automatic de-duplication.
- Not replacing the guards inside generated projects until parity is proven.
- No IDE integration in this version.

## Anti-goals
It has failed if: it reports a rule as passing that the old scanners report as failing; `act`
leaves a file half-edited; a `check` result is so long the agent would rather read the files.

## Constraints
- Dart SDK 3.14, `analyzer` ^14, `dart_mcp` ^0.5.2 (same server library as `semantics_agent`).
- No code generation. English for all code, output and docs.
- Owner rules apply to its own code (400 lines, no duplicates).
- Works on any Flutter project; layer and kit rules only where the project has
  `tool/check_architecture.dart` (a starter-kit project).

## Approaches
1. Official analyzer plugin: shows in IDE and `dart analyze`; per the SDK's guide, plugin fixes
   cannot be applied in bulk, and there is no project map or batched steps.
2. **MCP server over a rule library (chosen by the owner).** Batched, compact, verifies itself;
   more work, and tracks analyzer releases.
3. JSON output on the current code guard: cheapest; still a text scan, no actions.

## Layout
```
code_agent/
  lib/src/project/   find the root, load files, read the baseline and ignore file
  lib/src/check/     runs the existing scanners and normalises their output
  lib/src/model/     the map: features, layers, providers, widgets, routes
  lib/src/actions/   one file per action, each: (args) -> file edits
  lib/src/server/    MCP tools and output formatting
  bin/code_agent_mcp.dart
```
`check`, `model`, `actions` do not import MCP.

`map` uses parsing only (fast, works before `pub get`). `query` for usages and the move
actions use resolved analysis (builder's call how to cache it). Each call reads the files as they
are on disk; no watcher.

## Tools

### map
Input: `root` (optional, default: working directory). Output: project kind, then per feature its
layers, screens, providers (name, kind, file), routes, and files over 300 lines.
```
starter-kit app "demo"  features=4  files=47
auth   layers=domain,application,data,presentation  screens=SignInScreen  providers=4
items  layers=...  screens=ItemsScreen,ItemDetailScreen  providers=4  routes=/items,/items/:id
```

### query
Input: `text`, optional `kind` (class, widget, provider, file), `usages: true`.
Output: matching declarations with `path:line`, and their users.

### check
Input: `scope` (`all`, `changed`, or `paths`), optional `rules`, `from` for paging.
`check` does not reimplement any rule. It runs the existing scanners and reads their output:
- **Starter-kit project** (has `tool/check_architecture.dart`): that script, the project's own copy,
  so its `exemptPackages` and banned list apply; plus the code guard with `--rules lines,duplicates`
  (the project's copy, else the skill's). This is what `tool/check_all.sh` runs.
- **Any other project**: the code guard from the skill, all its rules, with the project's baseline
  and ignore file.

So there is one implementation per rule, existing baselines keep working, and the two scanners'
differences (`@override`, `this.setState`, folders) stay as each project's gate has them.
Output: at most 50 lines, then `more: N`, then a count per rule. `scope` and `rules` filter the
output. A scanner that crashes or prints an unknown line is an error, never "no findings".
```
[widget-method] lib/features/items/presentation/items_screen.dart:41 _buildRow  fix=extract_widget
[set-state] lib/a.dart:88  fix=manual (skill flutter-setstate-to-riverpod)
```

### act (phase 2)
Input: `steps`, run in order, stops at the first failure.

| action | args | does |
|---|---|---|
| `new_feature` | name | a compiling list-only feature copied from `items`, with its repository, controller, widget and request-count tests, and placeholder strings in both ARB files; fields and paths are left as `DECISION POINT` |
| `extract_widget` | path, method, name | a widget-returning method becomes a private widget class |
| `move_declaration` | path, name, to | moves a top-level declaration and fixes imports |
| `expect` | rule, path | changes nothing; fails if the finding is still there |

After each changing step: analyze the touched files and their dependents. A step that adds an
analysis error is **undone** and the run stops; earlier steps stay. A step that cannot be done
safely (for example a method that reads `State` fields it would have to change) is refused with the
reason. `act` writes only inside `root`. Running tests stays with the agent.

Output: per step one line, then files written.

## Phases
1. `map`, `query`, `check`. Read-only. Proof: on a generated starter-kit project and on seeded
   violations (reuse the seeds of both selftests) `check` reports what the scanners report.
2. `act`. Proof: each action on a generated project leaves `tool/check_all.sh` all PASS; a step
   made to fail leaves the file byte-identical.
3. Later, only if wanted: skills point to the tool; a Claude Code plugin is published; the
   scanners are rewritten on the syntax tree, with a re-baseline step.

## Calls made without asking (change any)
- Name `code_agent`.
- Packaged like `semantics_agent`: a launcher script, registered as a local Claude Code plugin in
  phase 3; in phases 1-2 it is run from source.
- No git repository or commit until you ask.
- CI needs no new command: it keeps calling the scanners.
- `new_feature` starts as one fixed skeleton, not a generator with options; `--offline` projects
  are refused until asked for.

## Left to the builder
Internal class names, caching, exact column format within the examples above.

## Fixes after the first real trial (CA-6)
The first run on a real project (a pub workspace of about 950 Dart files) changed
this behaviour.

- **Which root.** A folder of a workspace member, or of any path package that an
  enclosing project reaches through its pubspecs, opens that project. `usages`
  searches all of it, `check` runs the gate there and shows the package's part,
  `map` shows the package alone. The answer names the root. A project that is
  only inside another folder stays its own root. When membership cannot be told,
  the answer says so.
- **Routes** come from top-level path constants, static constants of route
  classes, `GoRoute(path: ..)` with its parent routes' paths, and functions that
  wrap `GoRoute`. A registration whose path is computed at run time is counted.
- **`usages`** keeps what each file refers to. A changed file is resolved again,
  and so is every file that reads it, directly or not.
- **One analysis** is held: another project replaces it.
- **`query`** lists exact names first, leaves out a file that only repeats a
  class beside it, and pages with `from`.
- **`map`** does not count generated files as files or long files, wraps long
  lines, and lists screens and routes outside features.
- **`check`** with scope `changed` and no changed file says nothing was checked.

## Plugin packaging (CA-7)
The repository is a Claude Code plugin and its own marketplace, so installing
needs no clone and no `claude mcp add`. This brings forward the plugin of phase 3.

- Plugin `code-agent`, marketplace `loqman-code-agent`, version 0.1.1 (the same
  as `pubspec.yaml`), MIT. MCP server `code-agent`, started by
  `scripts/code-agent-mcp.sh` from `${CLAUDE_PLUGIN_ROOT}`, from source.
- Skill `use-code-agent`: when to call a tool instead of reading files.
- The launcher works from a fresh clone without `.dart_tool`, also from a path
  with spaces. `pubspec.lock` is committed.
- Replaced by CA-8: the code guard script is copied in. No skill is.
- The repository holds no client project names and no personal paths.

## Bundled code guard (CA-8)
`check` must work on a plain project on a machine without the owner's skills.
This replaces the CA-7 rule that the skills are not copied in.

- The repository ships `tool/.vendor/flutter_code_guard.dart`, a byte-for-byte
  copy of the script of the skill `flutter-code-guard`. Only the script. The
  folder is hidden so that `dart format` and `dart analyze` skip it.
- Order: `CODE_GUARD_SCRIPT`, else the installed skill script (newer on the
  owner's machine), else the copy. A starter-kit project's own
  `tool/flutter_code_guard.dart` still comes before all three.
- The copy is found from the server's own package, whatever the working
  directory.
- A `CODE_GUARD_SCRIPT` that points at no file is an error, never a fallback
  and never clean.
- A test fails when the copy differs from the installed skill and says how to
  refresh it; it is skipped where the skill is absent.
