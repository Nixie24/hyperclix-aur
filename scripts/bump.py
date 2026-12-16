#!/usr/bin/env python3
"""Rewrite pkgver, pkgrel and sha256sums in both PKGBUILDs."""

import argparse
import hashlib
import re
from pathlib import Path


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def set_var(text: str, name: str, value: str) -> str:
    pattern = rf"^{name}=.*$"
    if not re.search(pattern, text, flags=re.MULTILINE):
        raise SystemExit(f"{name}= not found")
    return re.sub(pattern, f"{name}={value}", text, count=1, flags=re.MULTILINE)


def set_sums(text: str, sums: list[str]) -> str:
    block = "sha256sums=(\n" + "".join(f"  '{value}'\n" for value in sums) + ")"
    pattern = r"^sha256sums=\((?:[^)]*)\)"
    new, count = re.subn(
        pattern, block, text, count=1, flags=re.MULTILINE | re.DOTALL
    )
    if count != 1:
        raise SystemExit("sha256sums=(...) not found")
    return new


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--standard", type=Path, required=True)
    parser.add_argument("--bin", type=Path, required=True)
    parser.add_argument("--pkgver", required=True)
    parser.add_argument("--pkgrel", required=True)
    parser.add_argument("--standard-sha", required=True)
    parser.add_argument("--ufw", type=Path, required=True)
    parser.add_argument("--bin-sha", required=True)
    args = parser.parse_args()

    standard = args.standard.read_text()
    standard = set_var(standard, "pkgver", args.pkgver)
    standard = set_var(standard, "pkgrel", args.pkgrel)
    standard = set_sums(
        standard, [args.standard_sha, sha256(args.ufw)]
    )

    bin_pkgbuild = args.bin.read_text()
    bin_pkgbuild = set_var(bin_pkgbuild, "pkgver", args.pkgver)
    bin_pkgbuild = set_var(bin_pkgbuild, "pkgrel", args.pkgrel)
    bin_pkgbuild = set_sums(bin_pkgbuild, [args.bin_sha])

    args.standard.write_text(standard)
    args.bin.write_text(bin_pkgbuild)


if __name__ == "__main__":
    main()