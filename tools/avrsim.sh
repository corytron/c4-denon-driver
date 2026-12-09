#!/usr/bin/env bash
# RealAVR: run the avrsim Monte Carlo (gpu-toolkit) against this checkout. Copyright 2026 Cory Fair. Apache-2.0.
# `tools/avrsim.sh --trials N --seed S ...` passes its arguments to gpu_toolkit.avrsim;
# `tools/avrsim.sh --write-fixture` rewrites tests/fixtures/avrsim_cases.lua (40 cases).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export AVR_REPO="$ROOT"
PY="$HOME/projects/gpu-toolkit/.venv/bin/python"
cd "$HOME/projects/gpu-toolkit"
if [ "${1:-}" = "--write-fixture" ]; then
	shift
	exec "$PY" -m gpu_toolkit.avrsim --write-cases "$ROOT/tests/fixtures/avrsim_cases.lua" --cases 40 "$@"
fi
exec "$PY" -m gpu_toolkit.avrsim "$@"
