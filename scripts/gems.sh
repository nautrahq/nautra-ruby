#!/bin/bash
# SPDX-License-Identifier: Apache-2.0
# Makes a gem for each platform in pkg/, with nautra in it.
#   scripts/gems.sh [linux-x86_64 | linux-aarch64 | macos-aarch64 ...]
set -euo pipefail
cd "$(dirname "$0")/.."
nautra=0.9.0
from="https://github.com/nautrahq/nautra/releases/download/v$nautra"
work="$(mktemp -d)"
trap 'rm -rf "$work" lib/nautra/bin' EXIT
mkdir -p pkg lib/nautra/bin
curl -fsSL "$from/nautra-checksums.sha256" -o "$work/sums"
for platform in "${@:-linux-x86_64 linux-aarch64 macos-aarch64}"; do
  for p in $platform; do
    archive="nautra-$p.tar.gz"
    curl -fsSL "$from/$archive" -o "$work/$archive"
    (cd "$work" && grep " $archive\$" sums | shasum -a 256 -c -)
    tar -xzf "$work/$archive" -C "$work"
    install -m 755 "$work/nautra-$p/nautra" lib/nautra/bin/nautra
    case "$p" in
      linux-x86_64) gem=x86_64-linux ;;
      linux-aarch64) gem=aarch64-linux ;;
      macos-aarch64) gem=arm64-darwin ;;
    esac
    NAUTRA_PLATFORM="$gem" gem build nautra.gemspec
    mv nautra-*-"$gem".gem pkg/
  done
done
