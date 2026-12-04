#!/bin/bash
# Acceptance checks for the gtok v0.1 proof of concept.
#
# Builds the prototype, then walks through each acceptance test. Checks it can
# verify itself are automatic; for macOS dialogs it can't see, it asks you
# y/n. Uses a dummy token only. Exits 0 only if every check passes, so it can
# gate a commit:  ./poc/checks.sh && git commit ...
#
# Needs: Xcode Command Line Tools, gpg at /opt/homebrew/bin/gpg, YubiKey inserted.
set -u
cd "$(dirname "$0")"

DUMMY="gtok-dummy-1234"
NAME="gtok-poc-check"
SERVICE="gtok-poc"
GPG=/opt/homebrew/bin/gpg
LOG=$(mktemp -t gtok-poc-check)
FAILED=0

# Helpers for reporting results and asking about things only a human can see
pass() { printf '  \033[32mPASS\033[0m %s\n' "$1"; }
fail() { printf '  \033[31mFAIL\033[0m %s\n' "$1"; FAILED=$((FAILED + 1)); }
info() { printf '  \033[33mINFO\033[0m %s\n' "$1"; }
step() { printf '\n\033[1m== %s\033[0m\n' "$1"; }
ask() { local reply; read -r -p "  $1 [y/n] " reply </dev/tty; [[ $reply == [yY]* ]]; }
sha() { printf %s "$1" | shasum -a 256 | cut -d' ' -f1; }
record_exists() { security find-generic-password -s "$SERVICE" -a "$1" >/dev/null 2>&1; }
cleanup() {
    ./gtok-poc delete "$NAME" 2>/dev/null
    ./gtok-poc delete "$NAME-pipe" 2>/dev/null
    rm -f "$LOG" /tmp/gtok-poc-variant /tmp/gtok-poc-noruntime
}

# Build the prototype and confirm the hardened-runtime flag is in its signature
step "Build"
./build.sh || { fail "build failed"; exit 1; }
if codesign --display --verbose gtok-poc 2>&1 | grep -q 'runtime'; then pass "signed with hardened runtime"; else fail "hardened runtime flag missing"; fi
cleanup

# Test 1: store a dummy token and verify recipient, location, and contents
step "Test 1: store ciphertext"
echo "  Type exactly:  $DUMMY   (twice; input is hidden; 3 attempts allowed)"
if ./gtok-poc set "$NAME" 2>"$LOG"; then
    pass "set succeeded"
    sed 's/^/    /' "$LOG"
else
    fail "set failed: $(cat "$LOG")"
    echo "  Stopping: every later check needs the stored record."
    cleanup
    exit 1
fi

# Check the recipient is the YubiKey's encryption key
card_key=$("$GPG" --card-status --with-colons 2>/dev/null | awk -F: '$1=="fpr"{print toupper($3)}')
card_id=$(printf %s "$card_key" | tail -c 16)
key_ids=$(grep -o 'key ID(s): .*' "$LOG" | cut -d' ' -f3-)
if [[ -z $card_key ]]; then
    fail "could not read the card's encryption key (is the YubiKey inserted?)"
elif [[ $key_ids == *0000000000000000* ]]; then
    fail "recipient hidden (throw-keyids in gpg.conf); cannot verify it automatically"
elif [[ " $key_ids " == *" $card_id "* ]]; then
    pass "encrypted to the card's encryption key ($card_id)"
else
    fail "recipient(s) [$key_ids] do not include the card's encryption key ($card_id)"
fi

# Check the item landed in the login keychain
location=$(security find-generic-password -s "$SERVICE" -a "$NAME" 2>/dev/null | awk -F'"' '/^keychain:/{print $2}')
if [[ $location == */login.keychain-db ]]; then pass "stored in the login keychain"; else fail "stored in unexpected keychain: ${location:-none}"; fi

# Check a direct read through /usr/bin/security prompts, and returns only ciphertext
echo "  Next, Apple's 'security' tool tries to read the item directly, bypassing gtok-poc."
echo "  A macOS dialog should ask whether 'security' may access 'gtok-poc-check'. Click Allow (not Always Allow)."
raw=$(security find-generic-password -s "$SERVICE" -a "$NAME" -w 2>/dev/null)
if ask "Did that dialog appear?"; then pass "direct read via 'security' required approval"; else fail "direct read via 'security' did not prompt"; fi
dummy_hex=$(printf %s "$DUMMY" | xxd -p | tr -d '\n')
lower=$(printf %s "$raw" | tr 'A-F' 'a-f')
if [[ -z $raw ]]; then
    fail "no value returned (was Deny clicked?); cannot inspect contents"
elif [[ $raw == *"$DUMMY"* || $lower == *"$dummy_hex"* ]]; then
    fail "PLAINTEXT FOUND IN KEYCHAIN"
elif [[ $raw == gtok1:* || $lower == 67746f6b313a* ]]; then
    pass "keychain holds only a gtok1 ciphertext record"
else
    fail "unexpected record format"
fi

# Check piped input is ignored: the prompt must still come from the terminal
step "Test 1b: piped input is ignored"
echo "  The next prompt should ignore piped text. Press Enter WITHOUT typing anything."
if echo "$DUMMY" | ./gtok-poc set "$NAME-pipe" 2>/dev/null; then fail "set accepted input"; else pass "set refused empty terminal input"; fi
if record_exists "$NAME-pipe"; then fail "a record was created from piped input"; else pass "no record created from piped input"; fi

# Tests 2 and 3: decrypt and inject, comparing hashes so the token never prints
step "Tests 2-3: decrypt and inject"
echo "  Approve pinentry / touch the YubiKey if asked."
if ./gtok-poc run "$NAME" TOKEN -- /usr/bin/true; then pass "decrypted and launched the child"; else fail "decryption or launch failed"; fi
got=$(./gtok-poc run "$NAME" TOKEN -- /bin/sh -c 'printf %s "$TOKEN" | shasum -a 256 | cut -d" " -f1')
if [[ $got == "$(sha "$DUMMY")" ]]; then
    pass "child received the correct token"
else
    fail "child received a different value than '$DUMMY'"
    echo "    Diagnostic (dummy token only, safe to show). Child saw, byte by byte:"
    ./gtok-poc run "$NAME" TOKEN -- /bin/sh -c 'printf %s "$TOKEN" | od -c' | sed 's/^/      /'
    echo "    Expected:"
    printf %s "$DUMMY" | od -c | sed 's/^/      /'
fi

# Check the child's exit code passes straight through exec
./gtok-poc run "$NAME" TOKEN -- /bin/sh -c 'exit 42'
rc=$?
if [[ $rc == 42 ]]; then pass "exit code passes through exec"; else fail "expected exit 42, got $rc"; fi

# Check argv: after exec, only the child's own arguments remain
./gtok-poc run "$NAME" TOKEN -- /bin/sleep 5 &
pid=$!
args=""
for _ in 1 2 3 4 5 6 7 8 9 10; do
    args=$(ps -ww -o args= -p "$pid" 2>/dev/null)
    [[ $args == "/bin/sleep 5" ]] && break
    sleep 0.5
done
if [[ $args == "/bin/sleep 5" ]]; then pass "process replaced by child; argv is just '/bin/sleep 5'"; else fail "unexpected argv: '$args'"; fi
if [[ $args == *"$DUMMY"* ]]; then fail "TOKEN VISIBLE IN ARGV"; fi
if ps -E -ww -o args= -p "$pid" 2>/dev/null | grep -q "TOKEN=$DUMMY"; then
    info "token visible in the child's environment via 'ps -E' (documented, accepted risk)"
else
    info "token not visible via 'ps -E' on this system"
fi
wait "$pid" 2>/dev/null

# Check a failed exec reports an error without leaking the token
err=$(./gtok-poc run "$NAME" TOKEN -- /nonexistent/command 2>&1)
rc=$?
if [[ $rc != 0 && $err != *"$DUMMY"* ]]; then pass "exec failure handled without leaking the token"; else fail "exec failure: rc=$rc"; fi

# Hardened runtime: dyld should ignore DYLD_INSERT_LIBRARIES for the signed build
step "Hardened runtime"
DYLD_INSERT_LIBRARIES=/tmp/gtok-does-not-exist.dylib ./gtok-poc run "$NAME" TOKEN -- /usr/bin/true
rc=$?
if [[ $rc == 0 ]]; then pass "DYLD_INSERT_LIBRARIES ignored by the hardened build"; else fail "hardened build affected by DYLD_INSERT_LIBRARIES (rc=$rc)"; fi

# Contrast: an unhardened copy should honor the variable (delete on a missing name touches no item)
cp gtok-poc /tmp/gtok-poc-noruntime && codesign --force --sign - /tmp/gtok-poc-noruntime 2>/dev/null
DYLD_INSERT_LIBRARIES=/tmp/gtok-does-not-exist.dylib /tmp/gtok-poc-noruntime delete gtok-poc-no-such-record 2>/dev/null
rc=$?
if [[ $rc == 1 ]]; then info "unhardened copy also ignored the variable (runtime flag made no observable difference)"; else info "unhardened copy was affected by the variable (rc=$rc), so the runtime flag matters"; fi

# Changed code: a different build must not get silent access to the item
step "Changed executable"
if swiftc -O -D GTOK_VARIANT poc.swift -o /tmp/gtok-poc-variant && codesign --force --sign - --options runtime /tmp/gtok-poc-variant 2>/dev/null; then
    pass "built a variant binary with different code"
else
    fail "could not build the variant binary"
fi
echo "  Next, a modified copy of gtok-poc (one string changed, standing in for an upgraded or"
echo "  tampered binary) tries to read the token. A macOS dialog should ask whether"
echo "  'gtok-poc-variant' may access 'gtok-poc-check'. Click Deny."
/tmp/gtok-poc-variant run "$NAME" TOKEN -- /usr/bin/true 2>/dev/null
rc=$?
if ask "Did that dialog appear?"; then pass "changed executable required approval"; else fail "changed executable was not prompted"; fi
if [[ $rc != 0 ]]; then pass "denied build could not read the item"; else fail "denied build still ran (rc=0)"; fi
if ./gtok-poc run "$NAME" TOKEN -- /usr/bin/true 2>/dev/null; then pass "original build still has access"; else fail "original build lost access"; fi

# Clean up records and temporary binaries, then report
step "Cleanup"
cleanup
if record_exists "$NAME"; then fail "test record still present"; else pass "test records removed"; fi

echo
if [[ $FAILED == 0 ]]; then
    printf '\033[32mAll checks passed.\033[0m\n'
    exit 0
fi
printf '\033[31m%d check(s) failed.\033[0m Paste this output back.\n' "$FAILED"
exit 1
