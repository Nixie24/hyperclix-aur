#!/usr/bin/env bash
# Runs as root inside an Arch container. Builds the source package from the
# upstream archive, packs the installed tree for hyperclix-bin, and emits
# refreshed PKGBUILDs and .SRCINFO files.
#
# Usage: ci-build.sh <pkgver> <pkgrel> <source-sha256> [<bin-sha256>]
# When bin-sha256 is given the package is not rebuilt; the existing release
# asset is reused and only the PKGBUILDs are rewritten.
# REPO_DIR and OUT_DIR override the default /repo and /out paths.
set -euo pipefail

version=$1
rel=$2
standard_sha=$3
bin_sha=${4:-}

repo=${REPO_DIR:-/repo}
out=${OUT_DIR:-/out}
work=/work

pacman -Syu --noconfirm
pacman -S --needed --noconfirm base-devel git python zstd

rm -rf "$work"
install -d "$work"
cp -a "$repo/standard" "$repo/bin" "$repo/scripts" "$work/"

# makepkg refuses to run as root.
useradd -m builder
chown -R builder:builder "$work"

if [ -z "$bin_sha" ]; then
  mapfile -t pkgdeps < <(
    cd "$work/standard"
    bash -c 'source ./PKGBUILD; printf "%s\n" "${depends[@]}" "${makedepends[@]}"'
  )
  pacman -S --needed --noconfirm "${pkgdeps[@]}"

  runuser -u builder -- bash -c "cd $work/standard && makepkg -f --noconfirm"
  tarball="hyperclix-bin-${version}-${rel}-x86_64.tar.zst"
  SOURCE_DATE_EPOCH=${SOURCE_DATE_EPOCH:-0} \
    "$work/scripts/make-bin-tar.sh" "$work/standard/pkg/hyperclix" "$out/$tarball"
  bin_sha=$(sha256sum "$out/$tarball" | cut -d ' ' -f1)
  printf '%s\n' "$bin_sha" >"$out/bin-sha256"
fi

python3 "$work/scripts/bump.py" \
  --standard "$work/standard/PKGBUILD" \
  --bin "$work/bin/PKGBUILD" \
  --pkgver "$version" \
  --pkgrel "$rel" \
  --standard-sha "$standard_sha" \
  --ufw "$work/standard/ufw-hyperclix" \
  --bin-sha "$bin_sha"

chown -R builder:builder "$work"
runuser -u builder -- bash -c "cd $work/standard && makepkg --printsrcinfo >.SRCINFO"
runuser -u builder -- bash -c "cd $work/bin && makepkg --printsrcinfo >.SRCINFO"

install -Dm644 "$work/standard/PKGBUILD" "$out/standard/PKGBUILD"
install -Dm644 "$work/standard/.SRCINFO" "$out/standard/.SRCINFO"
install -Dm644 "$work/bin/PKGBUILD" "$out/bin/PKGBUILD"
install -Dm644 "$work/bin/.SRCINFO" "$out/bin/.SRCINFO"