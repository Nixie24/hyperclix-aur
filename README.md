# hyperclix-aur

AUR packaging for [HyperClix](https://github.com/ZeroFormStudio/HyperClix), split
into a source package and a prebuilt package.

| Directory | AUR package | Content |
| --- | --- | --- |
| `standard/` | `hyperclix` | Builds the upstream release archive locally |
| `bin/` | `hyperclix-bin` | Downloads a tarball built by this repository's CI |

Both packages install the same files, including the `ufw` application profile
used by phone-initiated screen mirroring, so they conflict with each other.

## Automation

`update.yml` runs daily at 07:21 UTC and on demand. Its `check` job only reads
state; the `update` job starts when that check reports work to do:

1. Resolve the latest upstream release and skip when `standard/PKGBUILD` already
   carries that version (unless `force` is set).
2. Compute `pkgrel` by scanning the history of each `PKGBUILD` for the newest
   commit with the same `pkgver`; the new value is that `pkgrel + 1`, or `1` if
   the version never appeared.
3. Build both packages inside `archlinux/archlinux:base-devel`, so binaries link
   against the Arch libraries currently in the repositories. The installed tree
   of the source package is packed into
   `hyperclix-bin-<pkgver>-<pkgrel>-x86_64.tar.zst` with pinned metadata.
4. Publish that tarball as release `v<pkgver>-<pkgrel>`.
5. Commit the refreshed `PKGBUILD` and `.SRCINFO` files on
   `update/v<pkgver>-<pkgrel>` and open a PR titled `hyperclix <pkgver>-<pkgrel>`,
   with the upstream changelog in the body.

Merging the PR triggers `publish.yml`, which pushes the changed directories to
AUR from an Arch container: it mirrors the directory into a fresh clone of the
AUR repository, regenerates `.SRCINFO` with `makepkg --printsrcinfo`, and pushes
only when the tree changed. Nothing is compiled there; `hyperclix-bin` points at
the release tarball built by `update.yml`. There is no approval gate beyond the
PR review itself.

Re-running the workflow is safe: an existing release is reused (its tarball is
downloaded and hashed instead of rebuilt), and an open PR for the same branch
stops the run.

### Inputs

`update.yml` takes two `workflow_dispatch` inputs:

- `force` — rebuild even when the upstream version is already packaged; bumps
  `pkgrel` past the last one used for that version.
- `dry_run` — build and show the diff, but create no release and no PR.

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

## Local checks

Every workflow job runs inside `archlinux/archlinux:base-devel`, so build and
packaging steps always see current Arch repositories. These checks also run on a
local Arch install:

```sh
python3 scripts/rel.py --file standard/PKGBUILD --pkgver 0.2.0
(cd standard && makepkg --printsrcinfo >/dev/null)
(cd standard && makepkg --verifysource)
```

Building locally on Arch:

```sh
cd standard && makepkg -f
cd ../bin && makepkg -f
```

`bin` downloads its tarball from the release, so it only builds after
`update.yml` has published the matching release.