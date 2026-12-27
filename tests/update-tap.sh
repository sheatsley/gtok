#!/bin/bash
# Checks scripts/update-tap.sh against throwaway repositories and keys, with a
# stand-in for Gitea's side: refs/for/ pushes, the merge, and the copy on GitHub.
# Needs git, gpg, python3 and shasum; touches nothing outside its own folder.
# Exits nonzero if a check fails.
set -u
cd "$(dirname "$0")/.." || exit 1
SRC=$PWD
T=$(mktemp -d /tmp/gtok-tap.XXXXXX) || exit 1 # short path: gpg-agent's socket goes in it
trap 'gpgconf --kill all; rm -rf "$T"' EXIT
FAILED=0
export GNUPGHOME=$T/gnupg GIT_CONFIG_GLOBAL=$T/gitconfig GIT_CONFIG_NOSYSTEM=1 TAP_DIR=$T/tap
unset GIT_DIR GIT_WORK_TREE

# Two keys: one stands in for Ryan's, the other is merely in the keyring
mkdir -m 700 "$GNUPGHOME"
newkey() { gpg --quiet --batch --passphrase '' --quick-generate-key "$1" ed25519 sign never 2>/dev/null; gpg --batch --with-colons --list-keys "$1" 2>/dev/null | awk -F: '$1 == "fpr" { print $10; exit }'; }
KEY=$(newkey ryan)
OTHER=$(newkey other)
git config --global user.name test
git config --global user.email test@example.com
git config --global user.signingkey "$KEY"
git config --global init.defaultBranch main
git config --global "url.$T/github.git.insteadOf" https://github.com/sheatsley/homebrew-tap.git

# gtok's clone and its origin, with a tag signed by each key
git init --quiet --bare "$T/gtok.git"
git init --quiet "$T/gtok"
cp -R "$SRC/scripts" "$SRC/packaging" "$SRC/Sources" "$T/gtok/"
cd "$T/gtok" || exit 1
sed "s/^key=.*/key=$KEY/" "$SRC/scripts/update-tap.sh" >scripts/update-tap.sh
git remote add origin "$T/gtok.git"
git add -A
git commit --quiet -m gtok
git tag --local-user="$KEY" v9.0.0 -m x
git tag --local-user="$OTHER" v9.0.1 -m x
git push --quiet origin main v9.0.0 v9.0.1

# The tap, its origin (which opens a pull request for refs/for/) and GitHub's copy
git init --quiet --bare "$T/tap.git"
git init --quiet --bare "$T/github.git"
git -C "$T/tap.git" config receive.advertisePushOptions true
git -C "$T/tap.git" config receive.procReceiveRefs refs/for
cat >"$T/tap.git/hooks/proc-receive" <<'END'
#!/usr/bin/env python3
import subprocess, sys
i, o = sys.stdin.buffer, sys.stdout.buffer
def read():
    lines = []
    while (n := int(i.read(4), 16)) != 0: lines.append(i.read(n - 4).decode().strip())
    return lines
def write(text): o.write(b"%04x" % (len(text) + 4) + text.encode() if text else b"0000"); o.flush()
read(); write("version=1\0push-options\n"); write("")
commands, options = read(), read()
for command in commands:
    new, ref = command.split()[1:]
    open("pushed", "w").write(ref)
    old = subprocess.run(["git", "rev-parse", "-q", "--verify", "refs/pull/1/head"], capture_output=True).stdout
    if old and "force-push" not in options: write(f"ng {ref} needs force-push\n"); continue
    subprocess.run(["git", "update-ref", "refs/pull/1/head", new]); write(f"ok {ref}\n")
write("")
END
chmod +x "$T/tap.git/hooks/proc-receive"
git init --quiet "$T/tap"
cd "$T/tap" || exit 1
git remote add origin "$T/tap.git"
mkdir Formula
echo old >Formula/gtok.rb
printf 'check:\n\t@true\n' >Makefile
git add -A
git commit --quiet --gpg-sign="$KEY" -m tap
git push --quiet origin main
git push --quiet "$T/github.git" main

# curl hands out the tag's tarball, and the merge happens during the third wait
mkdir "$T/bin"
cat >"$T/bin/curl" <<END
#!/bin/sh
while [ "\$1" != --output ]; do shift; done
git -C "$T/gtok" archive --format=tar.gz --prefix="gtok-\$V/" --output="\$2" "v\$V"
END
cat >"$T/bin/sleep" <<END
#!/bin/sh
echo >>"$T/waits"
[ -e "$T/merge" ] && [ "\$(wc -l <"$T/waits")" -eq 3 ] || exit 0
git -C "$T/tap.git" update-ref refs/heads/main refs/pull/1/head
git -C "$T/tap.git" push --quiet "$T/github.git" main
END
chmod +x "$T/bin/curl" "$T/bin/sleep"

# check NAME VERSION ANSWER STATUS TEXT: run the script, compare its exit status
# and output, and require that it left the tap's clone clean and unmoved
check() {
    local out rc
    rm -f "$T/waits"
    out=$(cd "$T/gtok" && echo "$3" | V=$2 PATH="$T/bin:$PATH" scripts/update-tap.sh "$2" 2>&1)
    rc=$?
    if [[ $rc == "$4" && $out == *"$5"* && -z $(git -C "$T/tap" status --porcelain) &&
        -z $(git -C "$T/tap" rev-list origin/main..main) ]]; then
        echo "  PASS $1"
    else
        echo "  FAIL $1 (rc=$rc): $out"
        FAILED=1
    fi
}
in_gtok() { git -C "$T/gtok" "$@" --quiet; }

check "refuses a tag signed by another key" 9.0.1 y 1 "v9.0.1 is not signed by $KEY"
in_gtok checkout --detach
check "refuses a clone that is not on main" 9.0.0 y 1 "is not on main"
in_gtok checkout main
echo >>"$T/gtok/packaging/homebrew/gtok.rb"
check "refuses a changed template" 9.0.0 y 1 "has uncommitted changes"
in_gtok commit --all -m local
check "refuses a commit that is not on origin/main" 9.0.0 y 1 "is not in sync"
in_gtok reset --hard origin/main
check "stops when cancelled" 9.0.0 n 1 "cancelled"
if [[ -e $T/tap.git/pushed ]]; then echo "  FAIL something was pushed before the confirmation"; FAILED=1; fi
check "gives up when nothing merges the pull request" 9.0.0 y 1 "is not in the tap on GitHub yet"
if [[ $(cat "$T/tap.git/pushed") != refs/for/main/gtok-9.0.0 ]]; then echo "  FAIL pushed to $(cat "$T/tap.git/pushed")"; FAILED=1; fi
touch "$T/merge"
check "replaces the open pull request and waits for the merge" 9.0.0 y 0 "Updated the tap to gtok 9.0.0"
check "has nothing to do after the merge" 9.0.0 y 0 "already at 9.0.0"
exit "$FAILED"
