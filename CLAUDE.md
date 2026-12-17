# gtok

A small macOS command-line tool that keeps API tokens as GPG ciphertext in the
login Keychain and injects them into one launched command, with insecure use
impossible by design. Tight security comes before everything else.

Open work is in this repository's issues on Gitea; decisions are below.
`ledger.md` only keeps the `## Waiting on Ryan` section that the Reminders sync
reads.

## Toolchain

- Swift tools 5.9, macOS 13+, Xcode Command Line Tools only (no Xcode).
  `ld: warning: search path … not found` during builds is harmless.
- GnuPG at `/opt/homebrew/bin/gpg`, with a default encryption key
  (YubiKey-backed).
- Claude's VM (Debian) can't build or run gtok: that needs macOS, the login
  Keychain and the YubiKey. Code is drafted there, but it is not verified until
  Ryan has built and run it on a Mac (see "Ryan only").

## Commands

Only the syntax check runs in Claude's VM; the rest need a Mac.

- Syntax check of the scripts: `for f in scripts/*.sh tests/checks.sh; do bash -n "$f"; done`
- Build: `scripts/build.sh` (release build plus hardened-runtime ad-hoc
  signing; prints the binary path last). Extra arguments go to `swift build`.
- Test: `./tests/checks.sh` (interactive acceptance suite; asks y/n for macOS
  dialogs; uses throwaway `gtok-check*` namespaces and dummy tokens; exits
  nonzero on any failure).
- Install: `cp "$(swift build -c release --show-bin-path)/gtok" /opt/homebrew/bin/`
- Release to the tap: `scripts/update-tap.sh [VERSION]` after the signed tag
  is pushed to Gitea and has reached GitHub (seconds later). It verifies the
  tag and GitHub's tarball, fills in
  `packaging/homebrew/gtok.rb`, runs the tap's `make check`, shows the diff,
  then commits (signed) and pushes to the tap's `main` on confirmation.
  `TAP_DIR` overrides the tap checkout (default `~/repos/homebrew-tap`).
- Every rebuild changes the code signature, so macOS shows one "Always Allow"
  Keychain prompt per stored token on next use.

## Implementation rules

- Call gpg by absolute path, exchanging plaintext only over pipes. Never pass
  `--passphrase`, `--output` or `--verbose`.
- Token input only through `readpassphrase` with `RPP_REQUIRE_TTY`, entered
  twice, at most 3 attempts.
- Clear the clipboard after a confirmed token (write-only; gtok never reads or
  copies to the clipboard).
- `exec` into the launched command; the exit status is the command's.
- Keychain records: service `gtok:<namespace>`, account `<VAR>`, value
  `gtok1:` followed by binary OpenPGP ciphertext.
- Namespaces match `[A-Za-z0-9._-]` and must not start with `-`.
- Never rewrite history. The PoC binary committed in 497a853 stays.

## Ryan only

These can't be done in Claude's VM. Give the exact command, say in the pull
request which of them a change needs, and work from the output Ryan pastes.

- Building and testing a pull request that changes code, before merging it, on
  a Mac with the YubiKey inserted:
  `cd ~/repos/gtok && git fetch origin && git switch --detach origin/claude/<topic> && ./tests/checks.sh`,
  then `git switch main`.
- Anything that uses gtok itself, the login Keychain, gpg with Ryan's key, or a
  stored token.
- Releases, after the version bump (`gtokVersion` in
  `Sources/gtok/Support.swift`) is merged and the checks pass, from an
  up-to-date `main`: `git tag -s vX.Y.Z -m "gtok vX.Y.Z"`,
  `git push origin vX.Y.Z`, then `scripts/update-tap.sh`.
- Everything that publishes to `sheatsley/homebrew-tap`. Claude changes the
  formula only through `packaging/homebrew/gtok.rb` here.
- Approving a changed `Brewfile`: the dotfiles pin its SHA-256, so call out
  every change to it in the pull request. It lists only what building, testing
  or running gtok needs, as plain `brew "name"` lines.

Claude needs no API token for this repository: the tests use dummy tokens, and
Ryan's output covers the rest.

## Locked decisions

- Swift with only these Apple frameworks: Security, Foundation, Darwin, and
  AppKit (used only to clear the clipboard). Any new import needs Ryan's
  sign-off. No third-party dependencies, no deprecated Apple APIs, no custom
  crypto.
- Authentication is delegated entirely to gpg, gpg-agent, pinentry and the
  YubiKey.
- Keep the codebase small. Out of scope: GUI, notifications, audit logs,
  clipboard copying, `.env` import, sharing, sync, expiry enforcement,
  agent-specific code, a separate keychain, a config file, a `get` command,
  a plaintext mode.
- gtok owns its formula in `sheatsley/homebrew-tap`. The template is
  `packaging/homebrew/gtok.rb`, and `scripts/update-tap.sh` publishes it.
- The README's install path is `/opt/homebrew/bin`.
- Ideas beyond the ask are proposed to Ryan, never added on their own.
- The README is public-facing, professional and concise: no design-decision
  notes, and no list of "things gtok can't reach".
- Accepted limitations (same-user processes, `ps -E`, a user-writable Homebrew
  prefix, key loss) are documented in the README, not engineered around.

## Merging

- Ryan merges with `prmerge gtok <N>`. Gitea then passes `main` and tags on to
  the public copy on GitHub, which the README, the formula and Homebrew use.
