#!/usr/bin/env bash
# Every check CI runs: luacheck, busted, ruff (Python tools, if any), build.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
echo "== luacheck" && luacheck src tests
echo "== busted" && busted
if compgen -G "tools/*.py" >/dev/null; then echo "== ruff" && ruff check tools; fi
echo "== python tests" && python3 -m unittest discover -s tools/tests
echo "== surface" && lua5.1 tools/gen_surface.lua --check
echo "== frozen surface" && python3 -I tools/frozen_surface.py
echo "== private data" && {
	if git ls-files --error-unmatch local >/dev/null 2>&1; then echo "local/ is tracked" >&2; exit 1; fi
	if git grep -nE '\b(192\.168|172\.(1[6-9]|2[0-9]|3[01]))\.[0-9]+\.[0-9]+\b|\b10\.0\.1\.[0-9]+\b' -- . ':!tools/check.sh'; then
		echo "a LAN address is tracked: use the placeholders in CLAUDE.md" >&2; exit 1
	fi
}
echo "== build" && tools/build.sh
echo "all checks passed"
