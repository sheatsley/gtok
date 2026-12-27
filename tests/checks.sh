#!/bin/bash
# Acceptance checks for gtok.
#
# Builds gtok, then exercises every command against throwaway namespaces using
# dummy tokens. Checks it can verify itself are automatic; for macOS dialogs it
# asks you y/n. Exits 0 only if every check passes, so it can gate a commit:
#   ./tests/checks.sh && git commit ...
#
# Needs: Xcode Command Line Tools, gpg at /opt/homebrew/bin/gpg, YubiKey inserted.
set -u
cd "$(dirname "$0")/.."

NS=gtok-check
NS2=gtok-check2
NS3=gtok-check3
NS4=gtok-check4
NS_PIPE=gtok-check-pipe
# Typed tokens are short to avoid typos; pasted ones are put on the clipboard for you
A=k7q2
B=m3x9
C=gtok-dummy-p5w8
D=gtok-dummy-r4z6
GPG=/opt/homebrew/bin/gpg
LOG=$(mktemp -t gtok-check)
XDIR=""
XGTOK=""
GTOK=""
FAILED=0

# Helpers for reporting results and asking about things only a human can see
pass() { printf '  \033[32mPASS\033[0m %s\n' "$1"; }
fail() { printf '  \033[31mFAIL\033[0m %s\n' "$1"; FAILED=$((FAILED + 1)); }
info() { printf '  \033[33mINFO\033[0m %s\n' "$1"; }
step() { printf '\n\033[1m== %s\033[0m\n' "$1"; }
say() { printf '  %s\n' "$@"; }
ask() { local reply; read -r -p "  $1 [y/n] " reply </dev/tty; [[ $reply == [yY]* ]]; }
sha() { printf %s "$1" | shasum -a 256 | cut -d' ' -f1; }
leaks() { [[ $1 == *"$A"* || $1 == *"$B"* || $1 == *"$C"* || $1 == *"$D"* ]]; }
exists() { security find-generic-password -s "gtok:$1" -a "$2" >/dev/null 2>&1; }
stop() { say "Stopping: later checks depend on this one."; cleanup; exit 1; }
cleanup() {
    if [[ -n $GTOK ]]; then
        "$GTOK" --unset "$NS" TOKEN_A >/dev/null 2>&1
        "$GTOK" --unset "$NS" TOKEN_B >/dev/null 2>&1
        "$GTOK" --unset "$NS2" TOKEN_C >/dev/null 2>&1
        "$GTOK" --unset "$NS3" TOKEN_C >/dev/null 2>&1
        "$GTOK" --unset "$NS4" TOKEN_C >/dev/null 2>&1
        "$GTOK" --unset "$NS_PIPE" PIPE_VAR >/dev/null 2>&1
    fi
    if [[ -n $XGTOK ]]; then
        "$XGTOK" --unset "$NS" TOKEN_A >/dev/null 2>&1
        "$XGTOK" --unset "$NS" TOKEN_B >/dev/null 2>&1
    fi
    if [[ -n $XDIR ]]; then
        [[ -d $XDIR/gnupg ]] && GNUPGHOME=$XDIR/gnupg /opt/homebrew/bin/gpgconf --kill all
        rm -rf "$XDIR"
    fi
    rm -rf "$LOG" /tmp/gtok-variant /tmp/gtok-variant-build /tmp/gtok-noruntime
}

# Build gtok and confirm the hardened-runtime flag is in its signature
step "Build"
out=$(./scripts/build.sh) || { fail "build failed"; exit 1; }
GTOK=$(printf '%s\n' "$out" | tail -1)
if codesign --display --verbose "$GTOK" 2>&1 | grep -q 'runtime'; then pass "signed with hardened runtime"; else fail "hardened runtime flag missing"; fi
cleanup

# Argument handling that never touches the Keychain
step "Command line"
VERSION=$(sed -n 's/^let gtokVersion = "\([0-9.]*\)"$/\1/p' Sources/gtok/Support.swift)
if [[ $("$GTOK" --version) == "gtok $VERSION" ]]; then pass "--version"; else fail "--version printed '$("$GTOK" --version)'"; fi
"$GTOK" >/dev/null 2>&1; rc=$?
if [[ $rc == 2 ]]; then pass "no arguments is a usage error"; else fail "no arguments: rc=$rc"; fi
"$GTOK" --bogus >/dev/null 2>&1; rc=$?
if [[ $rc == 2 ]]; then pass "unknown option is a usage error"; else fail "unknown option: rc=$rc"; fi
"$GTOK" "$NS" >/dev/null 2>&1; rc=$?
if [[ $rc == 2 ]]; then pass "missing command is a usage error"; else fail "missing command: rc=$rc"; fi
if ! "$GTOK" --set bad:name TOKEN >/dev/null 2>&1; then pass "invalid namespace rejected"; else fail "invalid namespace accepted"; fi
if ! "$GTOK" --set "$NS" 1BAD >/dev/null 2>&1; then pass "invalid variable name rejected"; else fail "invalid variable name accepted"; fi

# Store two tokens in one command, and verify recipient, location, and contents
step "--set: store tokens"
say "Type $A for TOKEN_A, then $B for TOKEN_B (each twice; input hidden; 3 attempts each)."
if "$GTOK" --set "$NS" TOKEN_A TOKEN_B 2>"$LOG"; then
    pass "stored two tokens"
    sed 's/^/    /' "$LOG"
else
    fail "--set failed: $(cat "$LOG")"
    stop
fi
card_key=$("$GPG" --card-status --with-colons 2>/dev/null | awk -F: '$1=="fpr"{print toupper($3)}')
card_id=$(printf %s "$card_key" | tail -c 16)
if [[ -z $card_id ]]; then
    fail "could not read the card's encryption key (is the YubiKey inserted?)"
elif [[ $(grep -c "encrypted to key $card_id" "$LOG") == 2 ]]; then
    pass "both encrypted to the card's encryption key ($card_id)"
else
    fail "recipient does not match the card's encryption key ($card_id)"
fi
location=$(security find-generic-password -s "gtok:$NS" -a TOKEN_A 2>/dev/null | awk -F'"' '/^keychain:/{print $2}')
if [[ $location == */login.keychain-db ]]; then pass "stored in the login keychain as service 'gtok:$NS'"; else fail "unexpected keychain: ${location:-none}"; fi

# A direct read through Apple's security tool must prompt and return only ciphertext
say "Next, Apple's 'security' tool tries to read TOKEN_A directly, bypassing gtok." \
    "A macOS dialog should ask whether 'security' may access 'gtok:$NS'. Click Allow (not Always Allow)."
raw=$(security find-generic-password -s "gtok:$NS" -a TOKEN_A -w 2>/dev/null)
if ask "Did that dialog appear?"; then pass "direct read via 'security' required approval"; else fail "direct read via 'security' did not prompt"; fi
lower=$(printf %s "$raw" | tr 'A-F' 'a-f')
if [[ -z $raw ]]; then
    fail "no value returned (was Deny clicked?); cannot inspect contents"
elif [[ $raw == *"$A"* || $lower == *"$(printf %s "$A" | xxd -p | tr -d '\n')"* ]]; then
    fail "PLAINTEXT FOUND IN KEYCHAIN"
elif [[ $raw == gtok1:* || $lower == 67746f6b313a* ]]; then
    pass "keychain holds only a gtok1 ciphertext record"
else
    fail "unexpected record format"
fi

# Replacing requires --force, and the refusal happens before any prompt
step "--set: replacing requires --force"
say "This should fail immediately. If a prompt appears, press Enter (that is a failure)."
err=$("$GTOK" --set "$NS" TOKEN_B 2>&1); rc=$?
if [[ $rc != 0 && $err == *"--force"* ]]; then pass "refused to replace without --force"; else fail "replace without --force: rc=$rc, '$err'"; fi
printf %s "$C" | pbcopy
say "The new value for TOKEN_B is on your clipboard. PASTE it (Cmd-V, then Enter) at both prompts."
if "$GTOK" --set --force "$NS" TOKEN_B 2>/dev/null; then pass "--force replaced TOKEN_B; pasting at both prompts works"; else fail "--set --force failed"; fi
if [[ -z $(pbpaste) ]]; then pass "clipboard cleared after the token was confirmed"; else fail "clipboard still holds '$(pbpaste)'"; fi

# Piped input must be ignored: the prompt still reads the terminal
step "--set: piped input is ignored"
say "The next prompt should ignore piped text. Press Enter WITHOUT typing anything."
if echo "$A" | "$GTOK" --set "$NS_PIPE" PIPE_VAR 2>/dev/null; then fail "accepted input"; else pass "refused empty terminal input"; fi
if exists "$NS_PIPE" PIPE_VAR; then fail "a token was stored from piped input"; else pass "nothing stored from piped input"; fi

# A second namespace, for combining
step "--set: second namespace"
printf %s "$D" | pbcopy
say "TOKEN_C's value is on your clipboard. PASTE it (Cmd-V, then Enter) at both prompts."
if "$GTOK" --set "$NS2" TOKEN_C 2>/dev/null; then pass "stored TOKEN_C in $NS2"; else fail "--set $NS2 failed"; stop; fi

# Listing shows names and today's date, never values
step "--list"
listing=$("$GTOK" --list 2>&1)
printf '%s\n' "$listing" | sed 's/^/    /'
today=$(date +%F)
if [[ $listing == *"$NS"* && $listing == *TOKEN_A* && $listing == *TOKEN_B* && $listing == *"$NS2"* && $listing == *"$today"* ]]; then
    pass "lists namespaces, variables, and dates"
else
    fail "listing is missing expected entries"
fi
if leaks "$listing"; then fail "TOKEN VALUE IN LISTING"; else pass "no values in listing"; fi
one=$("$GTOK" --list "$NS2" 2>&1)
if [[ $one == *TOKEN_C* && $one != *TOKEN_A* ]]; then pass "--list NAMESPACE filters"; else fail "--list $NS2 printed '$one'"; fi

# Running: decryption, correct values, scoping, and conflicts
step "Run"
say "Approve pinentry / touch the YubiKey if asked."
if "$GTOK" "$NS" /usr/bin/true; then pass "decrypted and launched the command"; else fail "decryption or launch failed"; stop; fi
got=$("$GTOK" "$NS,$NS2" /bin/sh -c 'for v in "$TOKEN_A" "$TOKEN_B" "$TOKEN_C"; do printf %s "$v" | shasum -a 256 | cut -d" " -f1; done')
want=$(printf '%s\n%s\n%s' "$(sha "$A")" "$(sha "$C")" "$(sha "$D")")
if [[ $got == "$want" ]]; then
    pass "combined namespaces deliver the correct values (TOKEN_B shows the --force value)"
else
    fail "wrong values delivered"
    say "Diagnostic (dummy tokens only, safe to show). Command saw:"
    "$GTOK" "$NS,$NS2" /bin/sh -c 'printf "    TOKEN_A=%s\n    TOKEN_B=%s\n    TOKEN_C=%s\n" "$TOKEN_A" "$TOKEN_B" "$TOKEN_C"'
    say "Expected: TOKEN_A=$A TOKEN_B=$C TOKEN_C=$D"
fi
if "$GTOK" "$NS2" /bin/sh -c 'test -z "${TOKEN_A:-}"'; then pass "only the requested namespaces are injected"; else fail "TOKEN_A leaked into a run of $NS2"; fi
err=$("$GTOK" "$NS,$NS" /usr/bin/true 2>&1); rc=$?
if [[ $rc != 0 && $err == *TOKEN_A* ]]; then pass "duplicate variable across namespaces is an error"; else fail "duplicate variable: rc=$rc, '$err'"; fi
if ! "$GTOK" gtok-no-such-namespace /usr/bin/true 2>/dev/null; then pass "unknown namespace is an error"; else fail "unknown namespace ran"; fi
"$GTOK" "$NS" /bin/sh -c 'exit 42'; rc=$?
if [[ $rc == 42 ]]; then pass "exit code passes through"; else fail "expected exit 42, got $rc"; fi
err=$("$GTOK" "$NS" /nonexistent/command 2>&1); rc=$?
if [[ $rc == 127 ]] && ! leaks "$err"; then pass "missing command exits 127 without leaking tokens"; else fail "missing command: rc=$rc"; fi

# After exec, only the command's own arguments remain
"$GTOK" "$NS" /bin/sleep 5 &
pid=$!
args=""
for _ in 1 2 3 4 5 6 7 8 9 10; do
    args=$(ps -ww -o args= -p "$pid" 2>/dev/null)
    [[ $args == "/bin/sleep 5" ]] && break
    sleep 0.5
done
if [[ $args == "/bin/sleep 5" ]]; then pass "gtok replaced by the command; argv is just '/bin/sleep 5'"; else fail "unexpected argv: '$args'"; fi
if leaks "$args"; then fail "TOKEN VISIBLE IN ARGV"; fi
wait "$pid" 2>/dev/null

# Moving tokens between namespaces without decrypting them
step "--move"
if ! "$GTOK" --move "$NS2" "$NS2" TOKEN_C 2>/dev/null; then pass "same source and destination is an error"; else fail "moved into the same namespace"; fi
if ! "$GTOK" --move "$NS2" "$NS4" NO_SUCH_VAR 2>/dev/null; then pass "moving a missing token is an error"; else fail "moved a missing token"; fi
printf %s "$D" | pbcopy
say "A conflicting TOKEN_C value is on your clipboard. PASTE it (Cmd-V, then Enter) at both prompts."
if "$GTOK" --set "$NS3" TOKEN_C 2>/dev/null; then pass "stored a conflicting TOKEN_C in $NS3"; else fail "--set $NS3 failed"; fi
err=$("$GTOK" --move "$NS2" "$NS3" TOKEN_C 2>&1); rc=$?
if [[ $rc != 0 && $err == *"already set"* ]] && exists "$NS2" TOKEN_C; then pass "refused to overwrite in the destination; source untouched"; else fail "conflicting move: rc=$rc, '$err'"; fi
"$GTOK" --unset "$NS3" TOKEN_C >/dev/null 2>&1
say "The next two moves should not show a macOS Keychain dialog. (A YubiKey prompt for the decrypt check in between is fine.)"
if "$GTOK" --move "$NS2" "$NS4" TOKEN_C 2>/dev/null && exists "$NS4" TOKEN_C && ! exists "$NS2" TOKEN_C; then pass "moved TOKEN_C to $NS4"; else fail "--move to $NS4 failed"; fi
got=$("$GTOK" "$NS4" /bin/sh -c 'printf %s "$TOKEN_C" | shasum -a 256 | cut -d" " -f1')
if [[ $got == "$(sha "$D")" ]]; then pass "moved token still decrypts to the right value"; else fail "moved token has the wrong value"; fi
if "$GTOK" --move "$NS4" "$NS2" TOKEN_C 2>/dev/null && exists "$NS2" TOKEN_C; then pass "moved TOKEN_C back"; else fail "move back failed"; stop; fi
if ask "Did a macOS Keychain dialog appear during the moves?"; then fail "a move prompted"; else pass "moves needed no Keychain approval"; fi

# Removing tokens
step "--unset"
if "$GTOK" --unset "$NS2" TOKEN_C 2>/dev/null && ! exists "$NS2" TOKEN_C; then pass "removed TOKEN_C"; else fail "--unset failed"; fi
if [[ $("$GTOK" --list 2>&1) != *"$NS2"* ]]; then pass "empty namespace no longer listed"; else fail "$NS2 still listed"; fi
if ! "$GTOK" --unset "$NS2" TOKEN_C 2>/dev/null; then pass "removing a missing token is an error"; else fail "removing a missing token succeeded"; fi

# Export and import cover every token, so they are tested in a build whose
# Keychain items are separate from the real ones
step "--export and --import"
XDIR=$(mktemp -d /tmp/gtok-check.XXXXXX) || stop # short path: gpg-agent's socket goes in it
XFILE=$XDIR/tokens.gpg
say "Building a copy of gtok that can't see your real tokens; this takes a moment."
out=$(./scripts/build.sh -Xswiftc -DGTOK_CHECK_STORE --build-path "$XDIR/build" 2>&1)
XGTOK=$(printf '%s\n' "$out" | tail -1)
if [[ -x $XGTOK ]]; then pass "built the separate copy"; else fail "could not build the separate copy"; XGTOK=""; stop; fi
if ! "$XGTOK" --export "$XFILE" 2>/dev/null && [[ ! -e $XFILE ]]; then pass "exporting no tokens is an error"; else fail "exported without tokens"; fi
say "Type $A for TOKEN_A, then $B for TOKEN_B (each twice)."
if "$XGTOK" --set "$NS" TOKEN_A TOKEN_B 2>/dev/null; then pass "stored two tokens"; else fail "--set failed"; stop; fi
say "Exporting signs with your GPG key, and importing decrypts with it. Approve pinentry / touch the YubiKey if asked."
if "$XGTOK" --export "$XFILE"; then pass "exported"; else fail "--export failed"; stop; fi
if [[ $(stat -f %Lp "$XFILE") == 600 ]]; then pass "only you can read the file"; else fail "file mode is $(stat -f %Lp "$XFILE")"; fi
if ! LC_ALL=C grep -qaE "TOKEN_|gtok|$A|$B" "$XFILE"; then pass "the file shows no names or values"; else fail "NAMES OR VALUES READABLE IN THE FILE"; fi
before=$(sha "$(base64 <"$XFILE")")
err=$("$XGTOK" --export "$XFILE" 2>&1); rc=$?
if [[ $rc != 0 && $err == *"already exists"* && $before == "$(sha "$(base64 <"$XFILE")")" ]]; then pass "refused to replace an existing file"; else fail "export over a file: rc=$rc, '$err'"; fi
err=$("$XGTOK" --import "$XFILE" 2>&1); rc=$?
if [[ $rc != 0 && $err == *"$NS/TOKEN_A, $NS/TOKEN_B"* && $err == *"--force"* ]]; then pass "refused to replace existing tokens without --force"; else fail "clashing import: rc=$rc, '$err'"; fi
values() { "$XGTOK" "$NS" /bin/sh -c 'printf %s "$TOKEN_A,$TOKEN_B" | shasum -a 256 | cut -d" " -f1'; }
"$XGTOK" --unset "$NS" TOKEN_A TOKEN_B 2>/dev/null
if "$XGTOK" --import "$XFILE" && [[ $(values) == "$(sha "$A,$B")" ]]; then pass "restored both tokens into an empty store"; else fail "restore failed"; fi
printf %s "$C" | pbcopy
say "A newer value for TOKEN_A is on your clipboard. PASTE it (Cmd-V, then Enter) at both prompts."
"$XGTOK" --set --force "$NS" TOKEN_A 2>/dev/null
if [[ $(values) != "$(sha "$C,$B")" ]]; then fail "could not store the newer value"; fi
if "$XGTOK" --import --force "$XFILE" 2>/dev/null && [[ $(values) == "$(sha "$A,$B")" ]]; then pass "--import --force replaced the newer value"; else fail "--import --force failed"; fi

# Files the user's key didn't sign, made with two throwaway keys in a separate
# GnuPG home (without the smartcard, so nothing here asks for the YubiKey)
"$XGTOK" --unset "$NS" TOKEN_A TOKEN_B 2>/dev/null
mkdir -m 700 "$XDIR/gnupg"
printf 'disable-scdaemon\npinentry-program %s\n' "$XDIR/pinentry" >"$XDIR/gnupg/gpg-agent.conf"
tgpg() { GNUPGHOME=$XDIR/gnupg "$GPG" --batch --quiet --trust-model always "$@" 2>/dev/null; }
for name in own other; do tgpg --pinentry-mode loopback --passphrase '' --quick-generate-key "gtok-check-$name" default default never; done
own=$(tgpg --with-colons --list-keys gtok-check-own | awk -F: '$1=="fpr"{print $10; exit}')
echo "default-key $own" >"$XDIR/gnupg/gpg.conf"
forged() { GNUPGHOME=$XDIR/gnupg "$XGTOK" --import "$1" 2>&1; }
echo x | tgpg --recipient "$own" --encrypt >"$XDIR/unsigned"
echo x | tgpg --recipient "$own" --local-user gtok-check-other --sign --encrypt >"$XDIR/other"
echo x | tgpg --recipient "$own" --sign --encrypt >"$XDIR/unrelated"
err=$(forged "$XDIR/unsigned")
if [[ $err == *"refused: the file does not have"* ]]; then pass "refused an unsigned file"; else fail "unsigned file: '$err'"; fi
err=$(forged "$XDIR/other")
if [[ $err == *"refused: signed by key"* ]]; then pass "refused a file signed by another key in the keyring"; else fail "other signer: '$err'"; fi
err=$(forged "$XDIR/unrelated")
if [[ $err == *"not a gtok export"* ]]; then pass "refused an unrelated file signed by the right key"; else fail "unrelated file: '$err'"; fi
head -c 200 "$XFILE" >"$XDIR/truncated"
if ! "$XGTOK" --import "$XDIR/truncated" 2>/dev/null; then pass "refused a truncated file"; else fail "accepted a truncated file"; fi
if [[ -z $("$XGTOK" --list) ]]; then pass "refused files stored nothing"; else fail "a refused file stored tokens"; fi

# More imports with the throwaway key: records made here, so nothing is typed.
# bundle VAR=RECIPIENT... prints a signed export whose values are $A
bundle() {
    local item
    { echo gtok-export1
      for item in "$@"; do echo "$NS ${item%%=*} $(printf %s "$A" | tgpg --recipient "${item#*=}" --encrypt | base64 | tr -d '\n')"; done
    } | tgpg --recipient "$own" --sign --encrypt
}

# No gpg process may have a token in its environment. The second token's key has
# a passphrase, and the stand-in pinentry lists gpg's environment when asked for it
cat >"$XDIR/pinentry" <<END
#!/bin/sh
ps -Eww -x -o command | grep -e '--decrypt' | grep GTOK_CHECK_MARKER >"$XDIR/gpg-environment"
exit 1
END
chmod +x "$XDIR/pinentry"
tgpg --pinentry-mode loopback --passphrase "$B" --quick-generate-key gtok-check-locked default default never
GNUPGHOME=$XDIR/gnupg /opt/homebrew/bin/gpgconf --kill gpg-agent # forgets the passphrase
bundle TOKEN_A="$own" TOKEN_B=gtok-check-locked >"$XDIR/two-keys"
forged "$XDIR/two-keys" >/dev/null
GTOK_CHECK_MARKER=1 GNUPGHOME=$XDIR/gnupg "$XGTOK" "$NS" /usr/bin/true 2>/dev/null
if [[ ! -s $XDIR/gpg-environment ]]; then
    fail "could not see the environment of gpg while it decrypts"
elif grep -q -e "$A" -e TOKEN_A= "$XDIR/gpg-environment"; then
    fail "TOKEN VISIBLE IN GPG'S ENVIRONMENT"
else
    pass "gpg never has a token in its environment"
fi
"$XGTOK" --unset "$NS" TOKEN_A TOKEN_B 2>/dev/null

# A signal during an import undoes it. The import is made long enough to hit
bulk=()
for i in $(seq 1000 1999); do bulk+=("BULK_$i"); done
record=$(printf %s "$A" | tgpg --recipient "$own" --encrypt | base64 | tr -d '\n')
{ echo gtok-export1; for v in "${bulk[@]}"; do echo "$NS $v $record"; done; } | tgpg --recipient "$own" --sign --encrypt >"$XDIR/bulk"
GNUPGHOME=$XDIR/gnupg "$XGTOK" --import "$XDIR/bulk" 2>"$LOG" &
pid=$!
while kill -0 "$pid" 2>/dev/null && [[ -z $("$XGTOK" --list) ]]; do :; done
kill -TERM "$pid" 2>/dev/null
wait "$pid"; rc=$?
left=$("$XGTOK" --list | grep -c BULK_)
if [[ $rc == 1 && $left == 0 ]] && grep -q interrupted "$LOG"; then
    pass "an interrupted import is undone"
else
    fail "interrupted import: rc=$rc, $left of ${#bulk[@]} tokens left (rc=0 means it finished before the signal)"
    "$XGTOK" --list | awk '/BULK_/{print $1}' | while read -r v; do "$XGTOK" --unset "$NS" "$v" 2>/dev/null; done
fi

# Hardened runtime: dyld should ignore DYLD_INSERT_LIBRARIES for the signed build
step "Hardened runtime"
DYLD_INSERT_LIBRARIES=/tmp/gtok-does-not-exist.dylib "$GTOK" "$NS" /usr/bin/true; rc=$?
if [[ $rc == 0 ]]; then pass "DYLD_INSERT_LIBRARIES ignored"; else fail "affected by DYLD_INSERT_LIBRARIES (rc=$rc)"; fi
cp "$GTOK" /tmp/gtok-noruntime && codesign --force --sign - /tmp/gtok-noruntime 2>/dev/null
(DYLD_INSERT_LIBRARIES=/tmp/gtok-does-not-exist.dylib /tmp/gtok-noruntime --unset gtok-no-such-namespace X) >/dev/null 2>&1; rc=$?
if [[ $rc == 1 ]]; then info "unhardened copy also ignored the variable"; else info "unhardened copy was affected (rc=$rc), so the runtime flag matters"; fi

# A binary with different code must not get silent access
step "Changed executable"
say "Building a modified copy of gtok (one string changed); this takes a moment."
vout=$(./scripts/build.sh -Xswiftc -DGTOK_VARIANT --build-path /tmp/gtok-variant-build 2>&1)
cp "$(printf '%s\n' "$vout" | tail -1)" /tmp/gtok-variant 2>/dev/null
if [[ $(/tmp/gtok-variant --version 2>/dev/null) == *variant* ]]; then pass "built the modified copy"; else fail "could not build the modified copy"; fi
say "Next, the modified copy (standing in for an upgraded or tampered gtok) tries to read" \
    "your tokens. A macOS dialog should ask whether 'gtok-variant' may access 'gtok:$NS'. Click Deny."
/tmp/gtok-variant "$NS" /usr/bin/true 2>/dev/null; rc=$?
if ask "Did that dialog appear?"; then pass "changed executable required approval"; else fail "changed executable was not prompted"; fi
if [[ $rc != 0 ]]; then pass "denied copy could not read the token"; else fail "denied copy still ran"; fi
if "$GTOK" "$NS" /usr/bin/true 2>/dev/null; then pass "original build still has access"; else fail "original build lost access"; fi

# Remove test tokens and temporary files, then report
step "Cleanup"
cleanup
if exists "$NS" TOKEN_A || exists "$NS" TOKEN_B; then fail "test tokens still present"; else pass "test tokens removed"; fi

echo
if [[ $FAILED == 0 ]]; then
    printf '\033[32mAll checks passed.\033[0m\n'
    exit 0
fi
printf '\033[31m%d check(s) failed.\033[0m Paste this output back.\n' "$FAILED"
exit 1
