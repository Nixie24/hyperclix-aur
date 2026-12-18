#!/usr/bin/env bash
# Mirror a package directory into its AUR repository and push. Runs as root in
# an Arch container; makepkg refuses root, so the Git work happens as builder.
#
# Required environment: PKGNAME, ASSET_DIR, AUR_USERNAME, AUR_EMAIL,
# AUR_SSH_PRIVATE_KEY. COMMIT_MESSAGE is optional.
set -euo pipefail

pkgname=${PKGNAME:?}
asset_dir=${ASSET_DIR:?}
aur_username=${AUR_USERNAME:?}
aur_email=${AUR_EMAIL:?}
commit_message=${COMMIT_MESSAGE:-Update PKGBUILD and .SRCINFO with GitHub Actions}

id builder >/dev/null 2>&1 || useradd --create-home --shell /bin/bash builder

install -d -m 700 -o builder -g builder /home/builder/.ssh
printf '%s\n' "${AUR_SSH_PRIVATE_KEY:?}" >/home/builder/.ssh/aur
chmod 600 /home/builder/.ssh/aur
ssh-keyscan -t rsa,ecdsa,ed25519 aur.archlinux.org >>/home/builder/.ssh/known_hosts 2>/dev/null
chmod 600 /home/builder/.ssh/known_hosts

cat >/home/builder/.ssh/config <<'EOF'
Host aur.archlinux.org
  IdentityFile ~/.ssh/aur
  User aur
  BatchMode yes
EOF

chown -R builder:builder /home/builder/.ssh

runuser -u builder -- env \
  HOME=/home/builder \
  GIT_SSH_COMMAND='ssh -o BatchMode=yes' \
  PKGNAME="$pkgname" \
  ASSET_DIR="$asset_dir" \
  AUR_USERNAME="$aur_username" \
  AUR_EMAIL="$aur_email" \
  COMMIT_MESSAGE="$commit_message" \
  bash -c '
    set -euo pipefail

    git config --global user.name "$AUR_USERNAME"
    git config --global user.email "$AUR_EMAIL"

    rm -rf /tmp/aur-repo
    git clone --quiet "https://aur.archlinux.org/$PKGNAME.git" /tmp/aur-repo
    cd /tmp/aur-repo

    # The asset directory is the source of truth: drop everything the AUR repo
    # tracks, then mirror the directory back in.
    if git rev-parse --verify --quiet HEAD >/dev/null; then
      git ls-tree -r --name-only -z HEAD | xargs -0 -r rm -f
    fi
    rsync -a --exclude=.git "$ASSET_DIR/" .

    makepkg --printsrcinfo >.SRCINFO
    git add --all
    git add -f PKGBUILD .SRCINFO

    if git rev-parse --verify --quiet HEAD >/dev/null && git diff-index --quiet HEAD; then
      echo "AUR repository already up to date"
      exit 0
    fi

    git commit -m "$COMMIT_MESSAGE"
    git push "ssh://aur@aur.archlinux.org/$PKGNAME.git" HEAD:master
  '