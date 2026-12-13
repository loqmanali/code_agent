#!/bin/sh
# spec: CA-4 starts the MCP server from source. stdout is the MCP channel:
# nothing here may write to it, so every message and `dart pub get` go to stderr.
# The working directory stays the caller's: it is the default project.
# no external commands before dart is found: PATH may be empty
root=$(cd "${0%/*}/.." && pwd)

if command -v dart >/dev/null 2>&1; then
  dart=$(command -v dart)
elif [ -n "${FLUTTER_ROOT:-}" ] && [ -x "$FLUTTER_ROOT/bin/dart" ]; then
  dart="$FLUTTER_ROOT/bin/dart"
elif fl=$(command -v flutter 2>/dev/null) && [ -x "${fl%/*}/dart" ]; then
  dart="${fl%/*}/dart"
else
  echo "code_agent: Dart not found. Put dart on the PATH the client starts with, or set FLUTTER_ROOT to your Flutter SDK folder." >&2
  exit 1
fi
# `check` starts the scanners as `dart`.
PATH="${dart%/*}:$PATH"
export PATH

pc="$root/.dart_tool/package_config.json"
if [ ! -f "$pc" ] || [ "$root/pubspec.yaml" -nt "$pc" ] || [ "$root/pubspec.lock" -nt "$pc" ]; then
  (cd "$root" && "$dart" pub get) >&2 || { echo "code_agent: dart pub get failed." >&2; exit 1; }
fi
# Not `dart run`: it would resolve packages in the caller's project and write there.
exec "$dart" "$root/bin/code_agent_mcp.dart"
