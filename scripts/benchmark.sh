#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift run -c release CielBenchmarks \
    --budget-ms-per-1000 100 \
    --output "$PWD/.build/performance/search-engine.json" "$@"
swift run -c release CielBenchmarks files \
    --sizes 100000,300000 \
    --budget-p95-ms 30 \
    --max-bytes-per-entry 120 \
    --output "$PWD/.build/performance/file-index.json"
swift run -c release CielBenchmarks meaning \
    --budget-prune-ms 3000 \
    --output "$PWD/.build/performance/meaning-index.json"
