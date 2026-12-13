# Changelog

## 0.1.1

- `check` works on a plain project without the skill `flutter-code-guard`: the
  plugin ships a copy of its script. An installed skill still wins, and
  `CODE_GUARD_SCRIPT` over both (spec CA-8).

## 0.1.0

First release, as a Claude Code plugin (spec CA-7).

- MCP server `code-agent` with three read-only tools: `map`, `query`, `check`.
- Skill `use-code-agent`: when to call a tool instead of reading files.
- `check` says which skill is missing when it cannot find the code guard.
