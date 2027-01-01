#!/bin/sh
# Runs everything that must pass before a commit. Usage: tools/check.sh [random programs]
set -e
cd "$(dirname "$0")/.."
# Keep temporary files next to the build instead of on the system drive.
mkdir -p target/tmp
TMP="$(pwd -W 2>/dev/null || pwd)/target/tmp"
export TMP TEMP="$TMP"
cargo build --release
cargo test --no-fail-fast
python tools/fuzz.py target/release/arccc.exe "${1:-200}" "${2:-1}"
python tools/ppfuzz.py target/release/arccc.exe 60 "${2:-1}"
python tools/ppfuzz.py target/release/arccc.exe 60 "${2:-1}" --c23
python tools/condfuzz.py target/release/arccc.exe 20 "${2:-1}"
python tools/headers.py target/release/arccc.exe
python tools/scale.py target/release/arccc.exe 1 8
echo "ALL CHECKS PASSED"
