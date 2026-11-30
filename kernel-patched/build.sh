#!/bin/bash
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
release=${1:-$(uname -r)}
tag=v${release%-*}
work="${KERNEL_TREE:-$HOME/linux-src}"
mkdir -p "$work"
if [[ ! -f $work/$tag.tar.gz ]]; then
  curl -fL --retry 3 -o "$work/$tag.tar.gz" "https://github.com/archlinux/linux/archive/refs/tags/$tag.tar.gz"
fi
rm -rf "$work/tree"
mkdir "$work/tree"
tar -xzf "$work/$tag.tar.gz" -C "$work/tree" --strip-components=1
cd "$work/tree"
for patch in "$HERE"/*.patch; do patch -Np1 -i "$patch"; done
cp "/usr/lib/modules/$release/build/.config" .config
echo "-${release##*-}" >localversion.10-pkgrel
touch .scmversion
make olddefconfig >/dev/null
make -j"$(nproc)" modules_prepare >/dev/null
grep -q "\"$release\"" include/generated/utsrelease.h
cp "/usr/lib/modules/$release/build/Module.symvers" .
make -j"$(nproc)" M=drivers/gpu/drm/xe modules >/dev/null
strip --strip-debug -o "$work/xe.ko" drivers/gpu/drm/xe/xe.ko
zstd -q -19 -T0 -f "$work/xe.ko" -o "$work/xe-$release.ko.zst"
echo "$work/xe-$release.ko.zst"
