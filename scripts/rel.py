#!/usr/bin/env python3
"""Resolve the next pkgrel for a package from its committed history."""

import argparse
import re
import subprocess


def read_var(text: str, name: str) -> str | None:
    match = re.search(rf"^{name}=(\S+)\s*$", text, re.MULTILINE)
    return match.group(1) if match else None


def next_rel(pkgbuild: str, version: str) -> int:
    try:
        commits = subprocess.check_output(
            ["git", "log", "--format=%H", "--", pkgbuild],
            text=True,
            stderr=subprocess.DEVNULL,
        ).split()
    except subprocess.CalledProcessError:
        return 1
    for commit in commits:
        try:
            text = subprocess.check_output(
                ["git", "show", f"{commit}:{pkgbuild}"],
                text=True,
                stderr=subprocess.DEVNULL,
            )
        except subprocess.CalledProcessError:
            continue
        if read_var(text, "pkgver") != version:
            continue
        rel = read_var(text, "pkgrel")
        return int(rel) + 1 if rel else 2
    return 1


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--file", required=True, help="PKGBUILD path in the repo")
    parser.add_argument("--pkgver", required=True)
    args = parser.parse_args()
    print(next_rel(args.file, args.pkgver))


if __name__ == "__main__":
    main()