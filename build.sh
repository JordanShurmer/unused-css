#!/usr/bin/env bash
set -e
cd "$(dirname "$0")"

OUT=${1:-uncss}

echo "Building $OUT..."
odin build . -out:$OUT -o:speed -vet -strict-style
echo "Done: ./$OUT"