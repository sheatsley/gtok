#!/bin/sh
# Publish a gtok release to the Homebrew tap (sheatsley/tap). Called by
# release.sh once the signed vVERSION tag has reached GitHub. It checks that
# this clone is an unchanged, up-to-date main (the formula's template comes from
# it), that the tag is signed with Ryan's key and that GitHub's tarball matches
# it, fills in packaging/homebrew/gtok.rb, runs the tap's checks, shows the diff, and on
# confirmation pushes it as a signed commit that opens a pull request into the
# tap's main (Gitea's refs/for/). Gitea merges that by itself once the security
# review passes and copies main to GitHub, where Homebrew reads it; this waits
# for that. The local main never keeps the commit, so if a check fails, you
# cancel, or the merge doesn't come, the tap checkout is unchanged: fix the cause
# and run this again by hand, which updates the pull request if it is still open.
#
# usage: scripts/update-tap.sh [VERSION]   (default: the version in the source)
# TAP_DIR overrides the tap checkout (default: ~/repos/homebrew-tap).
set -eu
cd "$(dirname "$0")/.."
repo=$(pwd)

die() { echo "update-tap: $*" >&2; exit 1; }
# Put the tap's formula back as committed (or remove a new one)
restore() {
  if git cat-file -e HEAD:Formula/gtok.rb 2>/dev/null; then
    git checkout HEAD -- Formula/gtok.rb
  else
    git rm --quiet --cached --ignore-unmatch Formula/gtok.rb
    rm -f Formula/gtok.rb
  fi
}

# Succeed if git's raw signature status ($1) has a good signature by Ryan's key
# (the last VALIDSIG field is the primary key, which also covers its subkeys)
signed_by_ryan() {
  echo "$1" | awk -v key="$key" \
    '$1 == "[GNUPG:]" && $2 == "VALIDSIG" && $NF == key { ok = 1 } END { exit !ok }'
}

key=D4FA4A5C5DA6CCB90433D9921A2405C9E6BFBE34
tap_github=https://github.com/sheatsley/homebrew-tap.git
tap_dir=${TAP_DIR:-$HOME/repos/homebrew-tap}

# This clone must be a clean main in sync with origin, as in release.sh
[ "$(git rev-parse --abbrev-ref HEAD)" = main ] || die "$repo is not on main"
[ -z "$(git status --porcelain)" ] || die "$repo has uncommitted changes"
git fetch --quiet origin main
[ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] \
  || die "$repo is not in sync with origin/main; run git pull, then this again"

version=${1:-$(sed -n 's/^let gtokVersion = "\([0-9.]*\)"$/\1/p' Sources/gtok/Support.swift)}
tag="v$version"
url="https://github.com/sheatsley/gtok/archive/refs/tags/$tag.tar.gz"
echo "$version" | grep -Eqx '[0-9]+\.[0-9]+\.[0-9]+' || die "bad version: $version"

# The tag must be on origin, unchanged, and signed by Ryan
git fetch --quiet origin "refs/tags/$tag:refs/tags/$tag" || die "no tag $tag on origin"
status=$(git verify-tag --raw "$tag" 2>&1) || die "$tag has no good signature"
signed_by_ryan "$status" || die "$tag is not signed by $key"

# GitHub's tarball must hold exactly the tagged tree
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
curl --fail --silent --show-error --location --proto '=https' --output "$work/src.tar.gz" "$url"
sha256=$(shasum -a 256 "$work/src.tar.gz" | cut -d ' ' -f 1)
mkdir "$work/github" "$work/tag"
tar -xzf "$work/src.tar.gz" -C "$work/github"
git archive --prefix="gtok-$version/" "$tag" | tar -x -C "$work/tag"
diff -r "$work/github" "$work/tag" >/dev/null || die "GitHub tarball differs from $tag"

# The tap must be a clean, up-to-date main whose HEAD Ryan signed
cd "$tap_dir"
[ "$(git symbolic-ref --short HEAD)" = main ] || die "$tap_dir is not on main"
[ -z "$(git status --porcelain)" ] || die "$tap_dir has uncommitted changes"
git pull --quiet --ff-only origin main
base=$(git rev-parse HEAD)
[ "$base" = "$(git rev-parse origin/main)" ] || die "$tap_dir has commits that are not on origin/main"
status=$(git verify-commit --raw HEAD 2>&1) || die "tap HEAD has no good signature"
signed_by_ryan "$status" || die "tap HEAD is not signed by $key"

# Fill in the formula, check it, and confirm before publishing
sed -e "s/@VERSION@/$version/g" -e "s/@SHA256@/$sha256/g" \
  "$repo/packaging/homebrew/gtok.rb" > Formula/gtok.rb
if [ -z "$(git status --porcelain Formula/gtok.rb)" ]; then
  echo "Formula/gtok.rb is already at $version"
  exit 0
fi
make check || { restore; die "tap checks failed; tap left unchanged. Fix the cause, then run: scripts/update-tap.sh $version"; }
git add --intent-to-add Formula/gtok.rb
git --no-pager diff Formula/gtok.rb
printf 'Open a pull request for gtok %s in the tap? [y/N] ' "$version"
read -r answer
if [ "$answer" != y ]; then
  restore
  die "cancelled; tap left unchanged"
fi
git commit --quiet --gpg-sign="$key" -m "feat(gtok): update formula to $version" Formula/gtok.rb
commit=$(git rev-parse HEAD)
git verify-commit "$commit" >/dev/null 2>&1 \
  || { git reset --quiet --hard "$base"; die "the new tap commit's signature did not verify; nothing pushed"; }

# Open the pull request, or replace the commit in an open one for this version
# (force-push affects only that pull request), then take the commit off main
pushed=yes
git push -o force-push origin "HEAD:refs/for/main/gtok-$version" || pushed=no
git reset --quiet --hard "$base"
[ "$pushed" = yes ] || die "the push failed; tap left unchanged. Fix the cause, then run: scripts/update-tap.sh $version"

# Gitea merges the commit unchanged, so it is done once GitHub's main holds it
echo "Waiting for the pull request to merge and reach GitHub (up to 15 minutes; Ctrl-C only stops the wait)..."
tries=0
until git fetch --quiet "$tap_github" main 2>/dev/null \
  && git merge-base --is-ancestor "$commit" FETCH_HEAD; do
  tries=$((tries + 1))
  [ "$tries" -lt 90 ] || die "gtok $version is not in the tap on GitHub yet. Its pull request merges by itself once its security review passes; if main has moved on since, run: scripts/update-tap.sh $version"
  sleep 10
done
echo "Updated the tap to gtok $version"
