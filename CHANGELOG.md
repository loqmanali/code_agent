# Changelog

## 0.1.0

First release, as a Claude Code plugin (spec CA-7).

- MCP server `code-agent` with three read-only tools: `map`, `query`, `check`.
- Skill `use-code-agent`: when to call a tool instead of reading files.
- `check` says which skill is missing when it cannot find the code guard.
