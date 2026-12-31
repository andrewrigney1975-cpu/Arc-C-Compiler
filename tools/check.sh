#!/bin/sh
# Runs everything that must pass before a commit. Usage: tools/check.sh [random programs]
set -e
cd "$(dirname "$0")/.."
cargo build --release
cargo test --no-fail-fast
python tools/fuzz.py target/release/arccc.exe "${1:-200}" "${2:-1}"
echo "ALL CHECKS PASSED"
