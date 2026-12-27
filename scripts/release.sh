#!/usr/bin/env bash
# Cuts a gtok release from the Mac: checks the repo is clean and in sync with
# origin (Gitea) and that the source is at this version, runs the acceptance
# checks, makes a signed tag, waits until Gitea has passed it on to GitHub,
# publishes a GitHub release with the matching CHANGELOG.md section as notes,
# then updates the Homebrew tap's formula.
# Usage: scripts/release.sh X.Y.Z   (or: make release VERSION=X.Y.Z), with the
# GitHub token in the environment for gh (Ryan: prefix it with `gtok github`)
set -euo pipefail

REPO="sheatsley/gtok"
# Signs the tag; scripts/update-tap.sh accepts no other key
KEY="D4FA4A5C5DA6CCB90433D9921A2405C9E6BFBE34"

die() { echo "error: $*" >&2; exit 1; }

cd "$(dirname "$0")/.."

# Validate the version argument against the version in the source
VERSION="${1:-}"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "usage: scripts/release.sh X.Y.Z"
TAG="v$VERSION"
SOURCE_VERSION="$(sed -n 's/^let gtokVersion = "\([0-9.]*\)"$/\1/p' Sources/gtok/Support.swift)"
[ "$SOURCE_VERSION" = "$VERSION" ] || die "gtokVersion in Sources/gtok/Support.swift is $SOURCE_VERSION, not $VERSION"

# The GitHub CLI must be installed and signed in
command -v gh >/dev/null || die "the GitHub CLI is required (brew install gh)"
gh auth status >/dev/null 2>&1 || die "sign in to GitHub first (gh auth login)"

# On main, clean, in sync with origin, and the tag is new
[ "$(git rev-parse --abbrev-ref HEAD)" = "main" ] || die "releases are cut from main"
[ -z "$(git status --porcelain)" ] || die "the working tree has uncommitted changes"
git fetch --quiet --tags origin main
[ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || die "main isn't in sync with origin/main (push or pull first)"
! git rev-parse -q --verify "refs/tags/$TAG" >/dev/null || die "tag $TAG already exists"

# This version's release notes from CHANGELOG.md
NOTES="$(awk -v v="$VERSION" '
    $0 ~ "^## \\[" v "\\]" { found = 1; next }
    found && /^## \[/      { exit }
    /^\[[^]]+\]: /         { next }
    found                  { print }
' CHANGELOG.md)"
[ -n "$(printf '%s' "$NOTES" | tr -d '[:space:]')" ] || die "add a '## [$VERSION]' section to CHANGELOG.md first"

# The acceptance checks (which build gtok), without the GitHub token
env -u GH_TOKEN -u GITHUB_TOKEN tests/checks.sh || die "the checks failed; nothing was tagged"

# Signed tag, checked, then pushed (only after the checks passed)
git tag --local-user="$KEY" "$TAG" -m "gtok $VERSION"
git tag --verify "$TAG" >/dev/null 2>&1 || { git tag --delete "$TAG" >/dev/null; die "the signature on tag $TAG did not verify; tag removed, nothing pushed"; }
git push --quiet origin "$TAG"

# Gitea passes the tag on to GitHub, usually within seconds and at the latest
# on its next retry (15 minutes). The release and the formula need it there
TAG_SHA="$(git rev-parse "refs/tags/$TAG")"
echo "Waiting for $TAG to reach GitHub..."
TRIES=0
until [ "$(git ls-remote "https://github.com/$REPO.git" "refs/tags/$TAG" | cut -f 1)" = "$TAG_SHA" ]; do
    TRIES=$((TRIES + 1))
    if [ "$TRIES" -gt 120 ]; then
        mkdir -p .build
        printf '%s\n' "$NOTES" > .build/release-notes.md
        echo "error: $TAG is on origin but not on GitHub after 20 minutes. Check the mirror, then finish with:" >&2
        echo "  gh release create $TAG --repo $REPO --title 'gtok $VERSION' --notes-file .build/release-notes.md --verify-tag" >&2
        echo "  scripts/update-tap.sh $VERSION" >&2
        exit 1
    fi
    sleep 10
done

# Publish the GitHub release (Homebrew builds from the tag's source tarball)
gh release create "$TAG" \
    --repo "$REPO" \
    --title "gtok $VERSION" \
    --notes "$NOTES" \
    --verify-tag

# Point the Homebrew formula at the new release, without the GitHub token
env -u GH_TOKEN -u GITHUB_TOKEN scripts/update-tap.sh "$VERSION"

echo "Released gtok $VERSION: https://github.com/$REPO/releases/tag/$TAG"
