# hyperclix-aur

AUR packaging for [HyperClix](https://github.com/ZeroFormStudio/HyperClix), split
into a source package and a prebuilt package.

| Directory | AUR package | Content |
| --- | --- | --- |
| `standard/` | `hyperclix` | Builds the upstream release archive locally |
| `bin/` | `hyperclix-bin` | Downloads a tarball built by this repository's CI |

Both packages install the same files, including the `ufw` application profile
used by phone-initiated screen mirroring, and both `provides=('hyperclix')` and
`conflicts=('hyperclix')`.

## Automation

`update.yml` runs daily at 07:21 UTC and on demand inside a single
`archlinux/archlinux:base-devel` container. It has two steps:

1. **Update PKGBUILDs and .SRCINFO** — runs `make update` and `make srcinfo`.
   `make update` resolves the latest upstream release (skipping when
   `standard/PKGBUILD` already carries that version, unless `force` is set),
   computes `pkgrel` by scanning each `PKGBUILD`'s git history for the newest
   commit with the same `pkgver` (`pkgrel + 1`, or `1` if the version never
   appeared), refreshes `standard` checksums, and writes the upstream release
   notes to `out/release-notes.md`. It stops without releasing only when the
   PKGBUILDs are unchanged and a release already exists for the current
   `v<pkgver>-<pkgrel>` tag. A missing release for the current tag (for example
   after a maintainer manually bumps `pkgrel`) still proceeds to release.
2. **Build, publish and open PR** — builds `standard` with `make build`, test
   installs the package with `pacman -U`, runs `make check`, packs the installed
   tree into `hyperclix-bin-<pkgver>-<pkgrel>-x86_64.tar.zst` with `make
   bin-tar`, and uploads it as release `v<pkgver>-<pkgrel>`. If the tag already
   exists, its asset is replaced (`--clobber`) and the release notes are
   updated. Once the asset is public, `make sum PKGS=bin` refreshes the `bin`
   checksum and `make srcinfo` updates `.SRCINFO`. It then commits the refreshed
   files on `update/v<pkgver>-<pkgrel>` and opens or updates the PR titled
   `hyperclix <pkgver>-<pkgrel>` with the upstream changelog in the body.

Merging the PR triggers `publish.yml`, which pushes the changed directories to
AUR from an Arch container: it mirrors the directory into a fresh clone of the
AUR repository, regenerates `.SRCINFO` with `makepkg --printsrcinfo`, and pushes
only when the tree changed. Nothing is compiled there; `hyperclix-bin` points at
the release tarball built by `update.yml`. There is no approval gate beyond the
PR review itself.

Each `v<pkgver>-<pkgrel>` maps to one release. The release step never changes
`pkgrel`; that only changes through a new upstream version or a manual `rel`
bump (`force` or editing the PKGBUILD). Re-running the workflow for the same
tag overwrites that release's asset and notes instead of creating a new tag.

### Inputs

`update.yml` takes one `workflow_dispatch` input:

- `force` — rebuild even when the upstream version is already packaged; bumps
  `pkgrel` past the last one used for that version.

## Setup

Remote:

```sh
git remote add origin git@github.com:Nixie24/hyperclix-aur.git
git push -u origin main
```

Secrets required by `publish.yml`:

| Secret | Value |
| --- | --- |
| `AUR_USERNAME` | AUR account name |
| `AUR_EMAIL` | Commit email for AUR pushes |
| `AUR_SSH_PRIVATE_KEY` | Private key registered in the AUR account |

The AUR package pages must exist before the first push: create `hyperclix` and
`hyperclix-bin` on <https://aur.archlinux.org/submit/> with any placeholder
`PKGBUILD` and push key, then let the workflow overwrite them.

Bootstrap order for a fresh repository:

1. Build both packages once, then publish them to AUR directly over SSH
   (`ssh://aur@aur.archlinux.org/<pkgname>.git`, branch `master`). `hyperclix-bin`
   points at a GitHub release that does not exist yet; the package is briefly
   unbuildable until step 3.
2. Push `main` with the AUR repositories already up to date, so the `publish.yml`
   run started by the push has nothing to commit.
3. Create release `v0.2.0-1` with the tarball produced in step 1.

From then on the schedule handles new upstream releases. `0.2.0-1` was
bootstrapped this way; later runs use the automated path above.

Repository settings:

- Enable *Settings → Actions → General → Allow GitHub Actions to create and
  approve pull requests*, otherwise `gh pr create` fails.
- Workflows use the default `GITHUB_TOKEN`; no personal token is needed.

## Developer helper

The root `Makefile` wraps the common maintenance steps. `PKGS` selects
`standard`, `bin` or `all` and defaults to `all`:

```sh
make build [PKGS=standard|bin|all]   # makepkg -sf
make install PKGS=standard|bin       # makepkg -si
make sum [PKGS=standard|bin|all]     # updpkgsums
make srcinfo                         # regenerate .SRCINFO
make check [PKGS=standard|bin|all]   # shellcheck, shfmt, namcap
make clean [YES=1]                   # trash git-ignored build artifacts
make update [FORCE=1]                # bump from the latest upstream release
make bin-tar                         # pack standard/pkg/hyperclix for hyperclix-bin
make pre                             # shfmt, .SRCINFO, git add standard bin
make commit [MSG="..."]              # commit staged package changes
```

`update` scans the git history of both PKGBUILDs to compute `pkgrel`, refreshes
`standard` checksums via `updpkgsums`, and writes the upstream release notes to
`out/release-notes.md`. Run `make srcinfo` after `make update`; the `bin`
checksum is refreshed with `make sum PKGS=bin` once the matching release asset
exists.

## Local checks

Every workflow job runs inside `archlinux/archlinux:base-devel`, so build and
packaging steps always see current Arch repositories. These checks also run on a
local Arch install:

```sh
make srcinfo
make check
(cd standard && makepkg --verifysource)
```

Building locally on Arch:

```sh
make build PKGS=standard
make install PKGS=standard
make build PKGS=bin
```

`bin` downloads its tarball from the release, so it only builds after
`update.yml` has published the matching release.