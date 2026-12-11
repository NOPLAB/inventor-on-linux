#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# SharedViews loads .NET 10 references through Wine Mono and aborts Inventor.
set -euo pipefail
source "$(dirname -- "$0")/common.sh"
prefix=$INVENTOR_PREFIX
bin="$prefix/drive_c/Program Files/Autodesk/Inventor 2027/Bin"
disable_file() {
  local source_file="$bin/$1" dest="$bin/Addins-disabled/$2" archive source_hash dest_hash
  if [[ ! -f $source_file ]]; then return; fi
  mkdir -p -- "$(dirname -- "$dest")"
  if [[ -e $dest || -L $dest ]]; then
    # Use coreutils, already present in the packaged runtime PATH.
    if [[ -f $dest ]] && source_hash=$(sha256sum < "$source_file") &&
       dest_hash=$(sha256sum < "$dest") && [[ $source_hash == "$dest_hash" ]]; then
      unlink -- "$source_file"
      return
    fi
    archive=$(mktemp -- "$dest.$(date -u +%Y%m%dT%H%M%SZ).XXXXXX")
    mv -T -- "$dest" "$archive"
    printf 'Preserved previous add-in backup: %s\n' "$archive"
  fi
  mv -T -- "$source_file" "$dest"
}

# Keep the original flat backup layout for SharedViews.
disable_file Addins/Autodesk.SharedViews.Inventor.addin Autodesk.SharedViews.Inventor.addin
# InteractiveTutorial triggers the same unsupported Mono attribute lookup.
for relative in Addins/Autodesk.InteractiveTutorial.Inventor.addin InteractiveTutorial.dll en-US/InteractiveTutorial.resources.dll ja-JP/InteractiveTutorial.resources.dll; do
  disable_file "$relative" "$relative"
done
