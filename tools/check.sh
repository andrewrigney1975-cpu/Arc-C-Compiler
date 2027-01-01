#!/bin/sh
# Runs everything that must pass before a commit. Usage: tools/check.sh [random programs]
set -e
cd "$(dirname "$0")/.."
# Keep temporary files next to the build instead of on the system drive.
mkdir -p target/tmp
TMP="$(pwd -W 2>/dev/null || pwd)/target/tmp"
export TMP TEMP="$TMP"
cargo build --release
# On the CPU first: an endless loop on the GPU can freeze the computer.
python tools/cpu.py target/release/arccc.exe --c99 --fuzz 500 tests/c/*
python tools/cpu.py target/release/arccc.exe --c11 --fuzz 500 tests/c11/*
python tools/cpu.py target/release/arccc.exe --fuzz 500 tests/c23/*
rm -rf target/generic && python tools/genericfuzz.py target/generic 20 "${2:-1}"
python tools/cpu.py target/release/arccc.exe --c11 target/generic/*.c
rm -rf target/constants && python tools/constfuzz.py target/constants 40 "${2:-1}"
python tools/cpu.py target/release/arccc.exe target/constants/*.c
python tools/typefuzz.py target/inferred 40 "${2:-1}"
python tools/cpu.py target/release/arccc.exe target/inferred/*.c
python tools/tablefuzz.py target/lists 40 "${2:-1}"
python tools/cpu.py target/release/arccc.exe --c99 target/lists/*.c
python tools/bitfuzz.py target/bits 40 "${2:-1}"
python tools/cpu.py target/release/arccc.exe target/bits/*.c
# Then the same programs on the GPU, which must make the same code.
python tools/samecode.py target/release/arccc.exe --c99 tests/c/*.c bench/*.c target/lists/*.c
python tools/samecode.py target/release/arccc.exe --c11 tests/c11/*.c target/generic/*.c
python tools/samecode.py target/release/arccc.exe tests/c23/*.c target/constants/*.c target/inferred/*.c target/bits/*.c
cargo test --no-fail-fast
python tools/fuzz.py target/release/arccc.exe "${1:-200}" "${2:-1}"
python tools/ppfuzz.py target/release/arccc.exe 60 "${2:-1}"
python tools/ppfuzz.py target/release/arccc.exe 60 "${2:-1}" --c23
python tools/condfuzz.py target/release/arccc.exe 20 "${2:-1}"
python tools/headers.py target/release/arccc.exe
python tools/scale.py target/release/arccc.exe 1 8
echo "ALL CHECKS PASSED"
