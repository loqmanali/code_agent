<!-- spec: CA-4, CA-7, CA-8 -->
# code_agent

An MCP server that tells an agent a Flutter project's shape and rule
violations, so it does not have to read and grep the files. It is read-only: it
does not edit your files. It comes as a Claude Code plugin with the server
`code-agent` and the skill `use-code-agent`.

## Requirements

- macOS or Linux (the launcher is a `sh` script; Windows is untested).
- Dart 3.14 or newer, from the Dart SDK or a Flutter SDK (run with Flutter
  3.50.2, Dart 3.14.2). `dart` or `flutter` on the `PATH` Claude Code starts
  with, or `FLUTTER_ROOT` set.
- Network on the first start: the launcher runs `dart pub get` for the server.

| Feature | Also needs |
|---|---|
| `map`, `query` | nothing; works before `pub get` |
| `query` with `usages` | `pub get` in the target project |
| `check` on a plain project | nothing; the code guard is included |
| `check` on a starter-kit project (has `tool/check_architecture.dart`) | the project's own `tool/flutter_code_guard.dart`; without it, the same code guard as a plain project |
| `check` with scope `changed` | a git repository |

The code guard is the script of the author's skill `flutter-code-guard`, copied
to `tool/.vendor/`. `check` uses the first of: `CODE_GUARD_SCRIPT`, the skill
installed in `~/.claude/skills/`, the copy. The skill `flutter-starter-kit` is
not part of this repository.

## Install

In Claude Code:

```
/plugin marketplace add loqmanali/code_agent
/plugin install code-agent@loqman-code-agent
```

Then restart Claude Code. The first start takes longer, because it fetches the
server's packages.

## Update

```
/plugin marketplace update loqman-code-agent
/plugin update code-agent@loqman-code-agent
```

Then restart Claude Code.

### Without the plugin

From a clone:

```sh
claude mcp add code-agent -- /path/to/code_agent/scripts/code-agent-mcp.sh
```

**The server must run from source.** It finds the Dart SDK from the running
executable, so a compiled (`dart compile exe`) server cannot resolve code.

## Tools

Every tool also takes `root`, the project folder; the default is the server's
working directory.

| Tool | Arguments | Answers |
|---|---|---|
| `map` | | features, layers, screens, providers, routes, long and broken files |
| `query` | `text` (required), `kind` (`class`, `widget`, `provider`, `file`), `usages`, `from` | matching declarations, exact names first, and with `usages` who refers to them |
| `check` | `scope` (`all`, `changed`, `paths`), `paths`, `rules`, `from` | what the project's own scanners report |

`check` runs the scanners as programs, including a starter-kit project's own
`tool/` scripts: use it only on a project whose code you would run.

## Which project answers

A folder of a workspace member, or of a path package that an enclosing project
reaches, is answered from that project, and the answer says so: `usages` covers
all of it, `check` runs its gate and shows the package's findings, `map` shows
the package. A project that only sits inside another folder is its own.

`usages` sees this project only. Another project that depends on it by path is
not searched.

## Limits

- The first `usages` call on a project takes some seconds (about 25 on 950
  files) and a few gigabytes of memory; later ones resolve only what changed and
  what reads it. One project is held at a time. `usages` refuses, rather than
  answer short, when an import does not resolve.
- Path dependencies outside the root are not watched between calls; they are
  read again when a config file changes.
- Dart files under hidden folders and `build/` are not searched.
- `classes` messages list every class name, so `check` is not shorter than the
  code guard on a project that only has warnings.

## Develop

```sh
dart test -x slow -r failures-only
dart analyze
```

The tests tagged `slow` (`dart test`) also need Flutter and the two skills.

A test fails when the copy in `tool/.vendor/` differs from the installed skill.
Refresh it, byte for byte, from the repository root:

```sh
cp ~/.claude/skills/flutter-code-guard/scripts/flutter_code_guard.dart tool/.vendor/
```

## License

[MIT](LICENSE)
