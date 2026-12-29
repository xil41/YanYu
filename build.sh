#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build/tmp .build/cache
export TMPDIR="$PWD/.build/tmp/" CLANG_MODULE_CACHE_PATH="$PWD/.build/cache" SWIFT_MODULECACHE_PATH="$PWD/.build/cache"
compiler=(xcrun swiftc -swift-version 5 -O -whole-module-optimization -target "$(uname -m)-apple-macosx14.0" -file-prefix-map "$PWD=.")
mkdir -p .build/reference .build/tables
# Always check the inputs and outputs together. A stale copy of either half
# of the shared index must never be paired with a newly generated table.
packed=(.build/reference/{Pinyin,Words,Initials,Shortcuts,Readings,Lattice,Spelling}.yyp)
inputs=(Tools/PackTables.swift Resources/{Pinyin,Words,Initials}.tsv Resources/{Lattice,Spelling}.yyp)
stamp=.build/reference/packed-v3.sha256
if [[ ! -f "$stamp" ]] ||
   ! shasum -a 256 .build/Pack "${inputs[@]}" "${packed[@]}" 2>/dev/null | cmp -s - "$stamp"; then
  # Rebuild a missing/stale compiler even after checkout preserves mtimes.
  if [[ ! -x .build/Pack || ! -f "$stamp" ]] ||
     ! shasum -a 256 .build/Pack Tools/PackTables.swift | cmp -s - <(head -n 2 "$stamp"); then
    "${compiler[@]}" Tools/PackTables.swift -o .build/Pack
  fi
  .build/Pack .build/reference
  shasum -a 256 .build/Pack "${inputs[@]}" "${packed[@]}" > "$stamp.tmp"
  mv "$stamp.tmp" "$stamp"
fi
# Only validated dictionary resources may enter the bundle, even in a dirty checkout.
tables=(.build/reference/{Pinyin,Shortcuts,Readings}.yyp)
while read -r digest resource; do
  [[ "$digest" =~ ^[a-f0-9]{64}$ && "$resource" =~ ^Resources/Adaptive/[A-Za-z0-9]+\.(yyp|bin)$ ]]
  [[ -f "$resource" && ! -L "$resource" ]]
  tables+=("$resource")
done < Resources/adaptive.sha256
[[ ${#tables[@]} == 19 ]]
shasum -a 256 -c Resources/adaptive.sha256 --quiet
cp "${tables[@]}" .build/tables/
cp "${tables[@]}" .build/
xcrun clang++ -std=c++20 -O3 -target "$(uname -m)-apple-macosx14.0" -c Sources/AdaptiveSearch.cpp -o .build/search.o
case "${1:-app}" in
  test|bench|extended|ui-check|profile-ui)
    "${compiler[@]}" -D OFFLINE_CHECKS Sources/*.swift Tests/*.swift .build/search.o -Xlinker -lc++ -o .build/Checks
    case "$1" in
      test) .build/Checks ;;
      bench) shift; .build/Checks --bench "$@" ;;
      extended) shift; .build/Checks --extended "$@" ;;
      ui-check) .build/Checks --ui-check ;;
      profile-ui) .build/Checks --ui-check --profile-ui ;;
    esac ;;
  app)
    mkdir -p dist
    stage=$(mktemp -d .build/tmp/bundle.XXXXXXXX)
    dest="$stage/YanYu.app"
    mkdir -p "$dest/Contents/MacOS" "$dest/Contents/Resources"
    plutil -lint Info.plist
    cp Info.plist "$dest/Contents/"
    cp "${tables[@]}" Resources/Jieba-LICENSE.txt Resources/Wanxiang-NOTICE.txt Resources/WowType-NOTICE.txt LICENSE "$dest/Contents/Resources/"
    "${compiler[@]}" Sources/*.swift .build/search.o -Xlinker -lc++ -o "$dest/Contents/MacOS/YanYu"
    xcrun swiftc -swift-version 5 Tools/MenuIcon.swift -o .build/MenuIcon
    .build/MenuIcon "$dest/Contents/Resources/YanYu.tiff"
    # Keep diagnostics outside the installed bundle. Preserve the UUID
    # and export names. Strip only local linker symbols before signing.
    binary="$dest/Contents/MacOS/YanYu"
    uuid=$(xcrun dwarfdump --uuid "$binary" | awk 'NR==1{print $2}')
    [[ -n "$uuid" ]]
    saved=".build/symbols/$uuid"
    mkdir -p "$saved"
    cp -p "$binary" "$saved/YanYu"
    xcrun strip -x "$binary"
    test "$(xcrun dwarfdump --uuid "$binary" | awk 'NR==1{print $2}')" = "$uuid"
    codesign --force --sign - --timestamp=none "$dest"
    codesign --verify --deep --strict "$dest"
    target=dist/YanYu.app
    if [[ -e "$target" || -L "$target" ]]; then
      [[ -d "$target" && ! -L "$target" && -f "$target/Contents/MacOS/YanYu" ]] || exit 1
      mv "$target" "$stage/previous.app"
    fi
    if ! mv "$dest" "$target"; then
      if [[ -d "$stage/previous.app" ]]; then mv "$stage/previous.app" "$target"; fi
      exit 1
    fi
    # Only discard the generated bundle we moved into this private staging
    # directory, after the signed replacement has been installed successfully.
    if [[ -d "$stage/previous.app" ]]; then
      rm -rf -- "$stage/previous.app"
    fi
    rmdir "$stage"
    du -sh "$target" ;;
  *) echo "usage: ./build.sh [app|test|bench|extended|ui-check|profile-ui]" >&2; exit 2 ;;
esac
