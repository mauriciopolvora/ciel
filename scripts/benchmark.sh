#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
run_args=(-c release)
if [[ -n "${CIEL_SCRATCH_PATH:-}" ]]; then
    run_args+=(--scratch-path "$CIEL_SCRATCH_PATH")
fi
swift run "${run_args[@]}" CielBenchmarks \
    --budget-ms-per-1000 "${CIEL_BENCHMARK_P95_MS_PER_1000:-100}" \
    --output "${CIEL_BENCHMARK_OUTPUT:-$PWD/.build/performance/search-engine.json}" "$@"
file_args=(
    --sizes "${CIEL_FILE_BENCHMARK_SIZES:-100000,300000}"
    --budget-p95-ms "${CIEL_FILE_P95_MS:-30}"
    --max-bytes-per-entry "${CIEL_FILE_MAX_BYTES_PER_ENTRY:-120}"
    --output "${CIEL_FILE_BENCHMARK_OUTPUT:-$PWD/.build/performance/file-index.json}"
)
if [[ -n "${CIEL_FILE_MAX_LOAD_MS:-}" ]]; then
    file_args+=(--max-load-ms "$CIEL_FILE_MAX_LOAD_MS")
fi
swift run "${run_args[@]}" CielBenchmarks files "${file_args[@]}"
swift run "${run_args[@]}" CielBenchmarks meaning \
    --budget-prune-ms "${CIEL_MEANING_PRUNE_MS:-3000}" \
    --output "${CIEL_MEANING_BENCHMARK_OUTPUT:-$PWD/.build/performance/meaning-index.json}"
