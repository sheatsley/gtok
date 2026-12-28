# gtok

A small macOS command-line tool that keeps API tokens as GPG ciphertext in the
login Keychain and injects them into one launched command, with insecure use
impossible by design. Tight security comes before everything else.

Open work lives only in this repository's issues on Gitea, labeled `todo`,
`waiting-on-ryan` or `decide`; decisions are below.

## Toolchain

- Swift tools 5.9, macOS 13+, Xcode Command Line Tools only (no Xcode).
  `ld: warning: search path … not found` during builds is harmless.
- GnuPG at `/opt/homebrew/bin/gpg`, with a default encryption key
  (YubiKey-backed).
- Claude's VM (Debian) can't build or run gtok: that needs macOS, the login
  Keychain and the YubiKey. Code is drafted there, but it is not verified until
  Ryan has built and run it on a Mac (see "Ryan only").

## Commands

Only the syntax check and `tests/update-tap.sh` run in Claude's VM; the rest
need a Mac.

- Syntax check of the scripts: `for f in scripts/*.sh tests/*.sh; do bash -n "$f"; done`
- Build: `scripts/build.sh` (release build plus hardened-runtime ad-hoc
  signing; prints the binary path last). Extra arguments go to `swift build`.
- Test: `./tests/checks.sh` (interactive acceptance suite; asks y/n for macOS
  dialogs; uses throwaway `gtok-check*` namespaces and dummy tokens, and a
  build with separate Keychain items for `--export` and `--import`; exits
  nonzero on any failure).
- Test of `scripts/update-tap.sh`: `./tests/update-tap.sh` (throwaway
  repositories and keys and a stand-in for Gitea; touches nothing real).
- Install: `cp "$(swift build -c release --show-bin-path)/gtok" /opt/homebrew/bin/`
- `make help` lists the shortcuts: `make build`, `make test`, `make clean`,
  `make release VERSION=X.Y.Z`.
- Release: `gtok github make release VERSION=X.Y.Z` on the Mac
  (`scripts/release.sh`; `gh` needs the GitHub token). It checks that `main` is
  clean and in sync with Gitea and that `gtokVersion` is X.Y.Z, runs
  `tests/checks.sh` without the token, makes a signed `vX.Y.Z` tag and pushes
  it to Gitea, waits until Gitea has passed it on to GitHub, publishes the
  GitHub release with the `CHANGELOG.md` section as notes, then runs
  `scripts/update-tap.sh X.Y.Z` without the token. That requires a clean `main`
  in sync with Gitea, verifies that Ryan's key signed the tag and that GitHub's
  tarball matches it, fills in `packaging/homebrew/gtok.rb`, runs the tap's `make check`, shows the
  diff, and on confirmation pushes a signed commit to
  `refs/for/main/gtok-X.Y.Z`, which opens a pull request in the tap. Gitea
  merges it by itself once the security review passes (only while its merger
  covers the tap); the script waits up to 15 minutes until GitHub's copy has
  it. `TAP_DIR` overrides the tap checkout (default
  `~/repos/homebrew-tap`). If the tap step fails, the GitHub release is already
  out: fix `packaging/homebrew/`, merge, and rerun
  `scripts/update-tap.sh X.Y.Z`, which updates the open pull request. Once it
  has merged, `brew-upgrade gtok`, a command from Ryan's dotfiles that checks
  the tap's signature before upgrading.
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
- An export is one OpenPGP message, encrypted to and signed by gpg's default key,
  holding a `gtok-export1` line and then one `<namespace> <VAR> <base64
  ciphertext>` line per token. Import uses nothing from a file before checking,
  from gpg's status lines, that the default key signed it; a good signature by
  any other key is refused. It validates everything before the first Keychain
  write and undoes a partial import.
- Namespaces match `[A-Za-z0-9._-]` and must not start with `-`.
- Never rewrite history. The PoC binary committed in 497a853 stays.

## Ryan only

These can't be done in Claude's VM. Give the exact command, say in the pull
request which of them a change needs, and work from the output Ryan pastes.

- Building and testing a pull request that changes code, before merging it, on
  a Mac with the YubiKey inserted. This runs the branch's code as Ryan
  (`Package.swift`, `scripts/`, `tests/` and gtok itself), so he reads all of
  its diff first, then tests it in a throwaway clone, never in `~/repos/gtok`,
  where releases are built:

  ```sh
  cd ~/repos/gtok && git fetch origin
  git diff origin/main...origin/claude/<topic>
  # Only if all of that is fine:
  TRY="$(mktemp -d)" && git clone -q . "$TRY" &&
    git -C "$TRY" fetch -q origin refs/remotes/origin/claude/<topic> &&
    git -C "$TRY" switch -q --detach FETCH_HEAD && (cd "$TRY" && ./tests/checks.sh)
  ```

  The clone gets the commit whose diff he read, even if the branch has moved
  on. Name both steps whenever a pull request needs this test.
- Anything that uses gtok itself, the login Keychain, gpg with Ryan's key, or a
  stored token.
- Releases: Claude's pull request sets `gtokVersion` (both lines) in
  `Sources/gtok/Support.swift` to X.Y.Z and moves `[Unreleased]` in
  `CHANGELOG.md` to `[X.Y.Z] - YYYY-MM-DD` with its compare link; once it's
  merged, from an up-to-date `main`: `gtok github make release VERSION=X.Y.Z`,
  then `brew-upgrade gtok`.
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
  a plaintext mode. The one exception to sharing and sync is a manual
  `--export`/`--import` of all tokens as one encrypted, signed file, for moving
  them between Ryan's own Macs and as a backup; never in plaintext.
  (Ryan, 2026-12-24)
- gtok owns its formula in `sheatsley/homebrew-tap`. The template is
  `packaging/homebrew/gtok.rb`, and `scripts/update-tap.sh` publishes it through
  a pull request, never by a push to the tap's `main`. (Ryan, 2026-12-25)
- The README's install path is `/opt/homebrew/bin`.
- Releases follow Ledgerdemain's flow (`make release`, a Keep a Changelog
  `CHANGELOG.md` with `[Unreleased]` at the top, GitHub releases with its notes),
  adapted to a formula that builds from source: no binary is attached, and the
  version lives in `gtokVersion`. (Ryan, 2026-12-19)
- No Apple Developer account for now, so no data-protection (iCloud) keychain,
  stable signing or homebrew-core: gtok stays ad-hoc signed with its records in
  the login Keychain. (Ryan, 2026-12-19)
- An unmerged branch is tested on Ryan's Mac only after he has read all of its
  diff, not under a separate macOS user. (Ryan, 2026-12-27)
- Ideas beyond the ask are proposed to Ryan, never added on their own.
- The README is public-facing, professional and concise: no design-decision
  notes, and no list of "things gtok can't reach".
- Accepted limitations (same-user processes, `ps -E`, a user-writable Homebrew
  prefix, key loss) are documented in the README, not engineered around.

## Merging

- Ryan merges with `prmerge gtok <N>`. Gitea then passes `main` and tags on to
  the public copy on GitHub, which the README, the formula and Homebrew use.
