# gtok

A small macOS command-line tool that keeps API tokens as GPG ciphertext in the
login Keychain and injects them into one launched command, with insecure use
impossible by design. Tight security comes before everything else.

Project status, open TODOs and decisions are tracked in `ledger.md`.

## Toolchain

- Swift tools 5.9, macOS 13+, Xcode Command Line Tools only (no Xcode).
  `ld: warning: search path … not found` during builds is harmless.
- GnuPG at `/opt/homebrew/bin/gpg`, with a default encryption key
  (YubiKey-backed).
- Building and testing are local only: they need macOS, the login Keychain and
  the YubiKey. Code can be drafted elsewhere, but it is not verified until it
  has been built and run on the Mac.

## Commands

- Build: `scripts/build.sh` (release build plus hardened-runtime ad-hoc
  signing; prints the binary path last). Extra arguments go to `swift build`.
- Test: `./tests/checks.sh` (interactive acceptance suite; asks y/n for macOS
  dialogs; uses throwaway `gtok-check*` namespaces and dummy tokens; exits
  nonzero on any failure).
- Install: `cp "$(swift build -c release --show-bin-path)/gtok" /opt/homebrew/bin/`
- Release to the tap: `scripts/update-tap.sh [VERSION]` after the signed tag
  is pushed. It verifies the tag and GitHub's tarball, fills in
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
- Ideas beyond the ask are proposed to Ryan, never added on their own.
- The README is public-facing, professional and concise: no design-decision
  notes, and no list of "things gtok can't reach".
- Accepted limitations (same-user processes, `ps -E`, a user-writable Homebrew
  prefix, key loss) are documented in the README, not engineered around.
