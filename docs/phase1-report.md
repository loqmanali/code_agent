<!-- spec: CA-5 -->
# Phase 1 proof: `map`, `query`, `check`

Run on 2026-12-13. Dart 3.14.2, Flutter 3.50.2. Repeat with
`dart test test/parity_test.dart -r expanded` (about two minutes; needs the
skills `flutter-starter-kit` and `flutter-code-guard` and the kits folder).

## Parity with the scanners

**No difference found.** In every case below `check` reports the same
`rule path:line` findings, with the same exempt and baselined marks and the same
pass or fail verdict, as the scanners run on their own. The text the `check`
tool shows lists the same enforced findings.

The scanners are run and read by the test itself, not through `check`'s parser.
For scaffolded apps the two commands come from the app's own `tool/check_all.sh`.

| Case | What it covers |
|---|---|
| `create.sh demo`, as generated | no findings |
| the same, seeded | `set-state`, `widget-method`, `layer-boundary`, `lines`, `duplicates` |
| `create.sh demo --kits toast,confirm` | two exempt packages, the ignore file, as generated and seeded |
| `flutter create`, seeded | all code guard rules; no layer rule outside the starter kit |
| plain project from the code guard selftest fixtures | skips, ignore file; no baseline, baselined, then new and worse violations |
| all 61 seeds of `check_architecture_selftest.dart` | every architecture rule and its negative controls |
| `code_agent` itself | clean |

The code guard's selftest builds its fixtures inside `main`, so those are copied
into `test/support/parity.dart`. The architecture seeds are imported from the
selftest, not copied.

The test was checked against two planted faults, each of which failed it: the
`exempt` mark lost, and the kit app's code guard run without
`--rules lines,duplicates`.

By design, not a difference: the tool text counts exempt and baselined findings
without listing them, and labels `classes` findings as warnings, which do not
fail the gate.

## `map` and `query`

On the generated app `map` lists `auth`, `items`, `settings` and
`update_required`, and `query ItemsScreen` with `usages` names `routes.dart`.

## Output size

Characters of the `map` output plus the `check` output, against all the Dart an
agent would read to learn the same (`lib/` and `packages/*/lib`, without
generated l10n). The second figure is the most an agent would read, not what it
always reads.

| Project | `map` | `check` | Total | Dart source | Ratio |
|---|---|---|---|---|---|
| generated app, clean | 1,418 | 17 | 1,435 | 65,594 (49 files) | 1:46 |
| generated app, seeded | 1,466 | 672 | 2,138 | 67,805 (55 files) | 1:32 |
| app with `toast` and `confirm` kits, seeded | 1,806 | 697 | 2,503 | 185,188 (93 files) | 1:74 |

Against running the scanners by hand instead: on the generated kits app the two
gate commands print 6,829 characters (mostly exempt kit findings) and `check`
prints 42.

## Speed

On the generated app: `map` about 0.2 s, `check` about 0.7 s. The first `query`
with `usages` takes 13 to 14 s (the Flutter libraries load into a new analysis
context), later ones 0.3 to 0.4 s. A server start takes about 5 s, because it
runs from source.

## Not proven

- No run on a real project of the owner: none was named.
- `map` output is not capped. It was measured on scaffolded apps only.

## Known limits

- `map` and `query` tell widgets and providers apart by name, without
  resolution: a screen that extends a project base class or `HookWidget` is not
  listed as a screen.
- A route is a top-level `const String ...Path`. A `static const` in a routes
  class is missed.
- `usages` does not watch path dependencies outside the project, or Dart files
  under hidden folders and `build/`, until a config file changes.
- `query` shows 50 lines and says how many it left out; there is no paging.
