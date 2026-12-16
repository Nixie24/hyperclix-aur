#!/usr/bin/env bash
# Pack an installed package tree into the release tarball consumed by
# hyperclix-bin. Metadata is pinned so rebuilds stay byte-identical.
set -euo pipefail

pkgdir=$1
out=$2
mtime=${SOURCE_DATE_EPOCH:-0}
# makepkg extracts into $srcdir, so the payload must sit in a single top-level
# directory named after the tarball; hyperclix-bin's package() copies from it.
topdir=$(basename "$out" .tar.zst)

tar \
  --sort=name \
  --mtime="@$mtime" \
  --owner=0 \
  --group=0 \
  --numeric-owner \
  --transform="s|^\./|$topdir/|" \
  --exclude=./.PKGINFO \
  --exclude=./.BUILDINFO \
  --exclude=./.MTREE \
  --exclude=./.INSTALL \
  --exclude=./.CHANGELOG \
  -C "$pkgdir" \
  -cf - . | zstd -19 --threads=0 --quiet --force -o "$out"