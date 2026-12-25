MAKEFLAGS += --warn-undefined-variables
SHELL := /bin/bash
.SHELLFLAGS := -euo pipefail -c
.ONESHELL:

PKGS ?= all
FORCE ?= 0
YES ?= 0
MSG ?=
CARCH ?= $(shell uname -m)

pkgs := $(if $(filter all,$(PKGS)),standard bin,$(PKGS))
ifneq ($(filter-out standard bin,$(pkgs)),)
$(error PKGS must be one of: standard, bin, all)
endif

.DEFAULT_GOAL := help
.PHONY: help build install sum srcinfo check clean update bin-tar pre commit

help:
	@echo 'Usage: make <target> [PKGS=standard|bin|all]'
	echo
	echo 'Targets:'
	echo '  build      Build selected package(s) with makepkg -sf          [PKGS]'
	echo '  install    Build and install one package with makepkg -si     [PKGS]'
	echo '  sum        Refresh checksums with updpkgsums                   [PKGS]'
	echo '  srcinfo    Regenerate .SRCINFO for both packages'
	echo '  check      Run shellcheck, shfmt and namcap                    [PKGS]'
	echo '  clean      Trash git-ignored build artifacts                    [YES=1]'
	echo '  update     Bump pkgver/pkgrel from the latest upstream release [FORCE=1]'
	echo '  bin-tar    Pack the built standard tree for hyperclix-bin'
	echo '  pre        Format PKGBUILDs, refresh .SRCINFO and stage changes'
	echo '  commit     Commit staged package changes                        [MSG=...]'
	echo
	echo 'Variables:'
	echo '  PKGS   standard, bin or all (default: all; install needs one)'
	echo '  FORCE  1 = bump pkgrel even when pkgver is unchanged'
	echo '  YES    1 = skip confirmation prompts'
	echo '  MSG    commit message (default: hyperclix <pkgver>-<pkgrel>)'
	echo '  CARCH  asset architecture (default: uname -m)'

build:
	@for pkg in $(pkgs); do
		echo "==> building $$pkg"
		(cd "$$pkg" && makepkg -sf)
	done

install:
	@if [ "$(words $(pkgs))" -ne 1 ]; then
		echo "install takes one package: make install PKGS=standard|bin" >&2
		exit 1
	fi
	echo "==> building and installing $(pkgs)"
	(cd "$(pkgs)" && makepkg -si)

sum:
	@for pkg in $(pkgs); do
		echo "==> updating checksums in $$pkg"
		(cd "$$pkg" && updpkgsums)
		if command -v shfmt >/dev/null; then
			shfmt -i 4 -w "$$pkg/PKGBUILD"
		fi
	done

srcinfo:
	@for pkg in standard bin; do
		echo "==> regenerating $$pkg/.SRCINFO"
		out=$$(cd "$$pkg" && makepkg --printsrcinfo)
		printf '%s\n' "$$out" > "$$pkg/.SRCINFO"
	done

check:
	@status=0
	for pkg in $(pkgs); do
		echo "==> checking $$pkg"
		if command -v shellcheck >/dev/null; then
			(cd "$$pkg" && shellcheck -e SC2148 -e SC2034 -e SC2154 PKGBUILD) || status=1
		else
			echo "skip shellcheck: not installed"
		fi
		if command -v shfmt >/dev/null; then
			(cd "$$pkg" && shfmt -i 4 -d PKGBUILD) || status=1
		else
			echo "skip shfmt: not installed"
		fi
		if command -v namcap >/dev/null; then
			(cd "$$pkg" && namcap -i PKGBUILD) || status=1
			shopt -s nullglob
			built=("$$pkg"/*.pkg.tar.*)
			shopt -u nullglob
			if [ $${#built[@]} -gt 0 ]; then
				(cd "$$pkg" && namcap -i "$${built[@]##*/}") || status=1
			fi
		else
			echo "skip namcap: not installed"
		fi
	done
	exit "$$status"

clean:
	@mapfile -t trash < <(LC_ALL=C git clean -ndX | sed 's/^Would remove //')
	if [ $${#trash[@]} -eq 0 ]; then
		echo "nothing to clean"
		exit 0
	fi
	printf 'git-ignored paths to remove:\n'
	printf '  %s\n' "$${trash[@]}"
	if [ "$(YES)" != 1 ]; then
		read -r -p "Remove these? [y/N] " ans
		[[ $${ans,,} == y* ]] || { echo "aborted"; exit 0; }
	fi
	if command -v trash-put >/dev/null; then
		trash-put -v -- "$${trash[@]}"
	else
		rm -rf -- "$${trash[@]}"
	fi

update:
	@command -v gh >/dev/null || { echo "gh is required" >&2; exit 1; }
	command -v jq >/dev/null || { echo "jq is required" >&2; exit 1; }
	url=$$(sed -n "s/^url='\(.*\)'$$/\1/p" standard/PKGBUILD)
	upstream=$${url#https://github.com/}
	if [ "$$upstream" = "$$url" ]; then
		echo "cannot derive GitHub repository from url: $$url" >&2
		exit 1
	fi
	release=$$(gh release view --repo "$$upstream" --json tagName,url,publishedAt,author,body)
	tag=$$(jq -r .tagName <<<"$$release")
	version=$${tag#v}
	if [[ $$tag != "v$$version" || ! $$version =~ ^[0-9][A-Za-z0-9._+]*$$ ]]; then
		echo "unsupported upstream tag: $$tag" >&2
		exit 1
	fi
	body=$$(jq -r '.body // ""' <<<"$$release")
	mkdir -p out
	if [ -n "$$body" ]; then
		printf '%s\n' "$$body" > out/release-notes.md
	else
		: > out/release-notes.md
	fi
	current=$$(sed -n 's/^pkgver=//p' standard/PKGBUILD)
	if [ "$$current" = "$$version" ] && [ "$(FORCE)" != 1 ]; then
		echo "==> already at $$version (use FORCE=1 to bump pkgrel)"
		exit 0
	fi
	rel_for() {
		local file=$$1 version=$$2 commit v r
		while read -r commit; do
			[ -n "$$commit" ] || continue
			v=$$(git show "$$commit:$$file" 2>/dev/null | sed -n 's/^pkgver=//p' || true)
			[ "$$v" = "$$version" ] || continue
			r=$$(git show "$$commit:$$file" 2>/dev/null | sed -n 's/^pkgrel=//p' || true)
			if [[ "$$r" =~ ^[0-9]+$$ ]]; then
				echo $$((r + 1))
				return
			fi
		done < <(git log --format=%H -- "$$file")
		echo 1
	}
	rel_standard=$$(rel_for standard/PKGBUILD "$$version")
	rel_bin=$$(rel_for bin/PKGBUILD "$$version")
	rel=$$((rel_standard > rel_bin ? rel_standard : rel_bin))
	echo "tag:       $$tag"
	echo "url:       $$(jq -r .url <<<"$$release")"
	echo "published: $$(jq -r .publishedAt <<<"$$release") by $$(jq -r .author.login <<<"$$release")"
	echo "release notes:"
	sed 's/^/  /' out/release-notes.md
	echo
	sed -i "s/^pkgver=.*/pkgver=$$version/; s/^pkgrel=.*/pkgrel=$$rel/" standard/PKGBUILD bin/PKGBUILD
	echo "==> bumped to $$version-$$rel"
	$(MAKE) --no-print-directory sum PKGS=standard
	echo "==> hyperclix-bin checksum refreshes after its release asset is uploaded: make sum PKGS=bin"

bin-tar:
	@version=$$(sed -n 's/^pkgver=//p' standard/PKGBUILD)
	rel=$$(sed -n 's/^pkgrel=//p' standard/PKGBUILD)
	[ -d standard/pkg/hyperclix ] || { echo "missing standard/pkg/hyperclix; run: make build PKGS=standard" >&2; exit 1; }
	ls standard/hyperclix-"$$version-$$rel-$(CARCH)".pkg.tar.* >/dev/null 2>&1 ||
		{ echo "no built package for $$version-$$rel; run: make build PKGS=standard" >&2; exit 1; }
	out="out/hyperclix-bin-$$version-$$rel-$(CARCH).tar.zst"
	mkdir -p out
	scripts/make-bin-tar.sh standard/pkg/hyperclix "$$out"
	echo "==> $$out"

pre:
	@if command -v shfmt >/dev/null; then
		shfmt -i 4 -w standard/PKGBUILD bin/PKGBUILD
	else
		echo "skip shfmt: not installed"
	fi
	$(MAKE) --no-print-directory srcinfo
	git diff
	git add -- standard bin

commit:
	@if git diff --cached --quiet; then
		echo "nothing staged; run 'make pre' first" >&2
		exit 1
	fi
	msg=$${MSG:-}
	if [ -z "$$msg" ]; then
		default_msg="hyperclix $$(sed -n 's/^pkgver=//p' standard/PKGBUILD)-$$(sed -n 's/^pkgrel=//p' standard/PKGBUILD)"
		read -r -p "commit message [$$default_msg]: " input
		msg=$${input:-$$default_msg}
	fi
	git diff --cached --stat
	if [ "$(YES)" != 1 ]; then
		read -r -p "Commit staged changes as \"$$msg\"? [y/N] " ans
		[[ $${ans,,} == y* ]] || { echo "aborted"; exit 0; }
	fi
	git commit -m "$$msg"
