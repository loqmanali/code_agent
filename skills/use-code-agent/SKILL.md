---
name: use-code-agent
description: Use when you need to learn the layout of a Flutter or Dart project, find a class, widget, provider or file and who uses it, or list rule violations. Call the code-agent tools map, query and check instead of reading many files or grepping.
---

<!-- spec: CA-7, CA-8 -->
# Reading a Flutter project with code-agent

Tools (MCP server `code-agent`): `map`, `query`, `check`. They answer in short lines and read the files as they are on disk.

The server is **read-only**: it never edits your files, adds no packages and renames nothing. Make changes with your own editing tools, then call `check` again. (`check` runs the project's own scanner scripts in `tool/`, if it has them.)

Every tool takes `root`, the project folder. Leave it out when the working directory is the project.

## Which tool

| You want | Call | Instead of |
|---|---|---|
| The shape of a project: features, layers, screens, providers, routes, long and broken files | `map` | listing folders and opening files |
| Where a class, widget, provider or file is declared | `query` with `text`, and `kind` if known | grep for the name |
| Who refers to it | `query` with `usages: true` | grep, which also hits comments and namesakes |
| Rule violations | `check`; `scope: changed` for your own edits, `scope: paths` with `paths` for some folders | running the scanners and reading all their output |

Start a task on an unknown project with `map`. Read a file only when you need its body; `map` and `query` give `path:line`.

Use grep for what is not a declaration or file name: string contents, comments, ARB keys, YAML.

## Before `usages`

- The project needs `flutter pub get` (or `dart pub get`). Without it `usages` refuses, so run it and call again.
- The first `usages` call on a large app is slow (seconds; about 25 on 950 files) and uses a few gigabytes of memory. Later calls are fast. Do not treat it as hung or retry it.
- It searches this project only, not other projects that depend on it.

## Reading the answers

- `more: N (from: X)` means there is more: call again with `from: X`.
- `no changed files: nothing was checked` is not a clean result.
- An error is never "no findings". `check` carries its own code guard; `code guard not found` means `CODE_GUARD_SCRIPT` points at no file (or the plugin install is broken). `map` and `query` still work.
