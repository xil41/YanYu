#!/bin/bash
# Optional maintainer operation. App builds use the bundled immutable files.
set -euo pipefail
if [[ $# != 2 ]]; then echo "usage: $0 /path/to/dicts.zip /path/to/wanxiang-lts-zh-hans.gram" >&2; exit 2; fi
dict=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
gram=$(cd "$(dirname "$2")" && pwd)/$(basename "$2")
cd "$(dirname "$0")/.."
dest=.build/sentence-data
mkdir -p "$dest/tmp" "$dest/cache"
export TMPDIR="$PWD/$dest/tmp/" CLANG_MODULE_CACHE_PATH="$PWD/$dest/cache"
check_file() {
    local sum
    sum="$(shasum -a 256 "$2" | cut -c1-64)"
    if [[ "$sum" != "$1" ]]; then echo "Unexpected version of $2" >&2; exit 1; fi
}
check_file 1ddb6a1c5ddb1ccca7409f5e71e873317bfa943baed85343f36c77f5038eaaba "$dict"
check_file f524299e34277883f36068ec2cd036bac91d16656c39f66279c91408aa0a742b "$gram"
python3 -B Tools/SentenceTables.py "$dict" "$dest/Lattice.yyp"
xcrun clang++ -O3 -std=c++20 Tools/ReadGram.cpp -o "$dest/reader"
xcrun clang++ -O3 -std=c++20 Tools/PairingIndex.cpp -o "$dest/filter"
"$dest/reader" "$gram" 2>"$dest/tiers.txt" | "$dest/filter" >"$dest/Pairing.yyp"
xcrun clang++ -O3 -std=c++20 Tools/Backoff.cpp -o "$dest/backoff"
"$dest/reader" "$gram" 2>"$dest/backoff-tiers.txt" | "$dest/backoff" >"$dest/Backoff.yyp"
check_file 6d58e12ef02e74a8fd28af8ef3d5af0377b732535904656e8fe65e9c0e232037 "$dest/Backoff.yyp"
cmp Resources/Backoff.yyp "$dest/Backoff.yyp"
check_file f6ba4b97d779df04104996d7df364157889ff90454c8c7a37bee4082e77d08d2 "$dest/Lattice.yyp"
check_file 1da7dd9866516ba3c36bcc62b53471bc7aa60879f8ac970a7fde85ed63c2b99c "$dest/Pairing.yyp"
cmp Resources/Lattice.yyp "$dest/Lattice.yyp"
cmp Resources/Pairing.yyp "$dest/Pairing.yyp"
echo "Rebuilt sentence data matches the bundled tables."
