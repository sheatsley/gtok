# gtok ledger

Kept in sync with the project ledger. Update when work starts, finishes or
gets blocked.

## Waiting on Ryan

### Check
- [ ] T-2 Pin the gtok Brewfile in the dotfiles bootstrap
  Add the `brew:6c343b303c4c3420430f3ccd5ec525cea5266daa83b6783a37c628a12f90ffaa` marker for gtok in the encrypted repo list, then `chezmoi apply`.
- [ ] T-3 Reinstall gtok from the tap
  The old copy at /opt/homebrew/bin/gtok is not a keg: `rm /opt/homebrew/bin/gtok && brew install sheatsley/tap/gtok`

## Done

- [x] Merge single-token namespaces with `--move` (confirmed 2026-12-08).
- [x] Workstream 3: add CLAUDE.md and this ledger (PR 1, 2026-12-09).
- [x] Two-week personal trial: no friction found (2026-12-09).
- [x] Signed `v0.1.0` tag on f7d21a5 (2026-12-10).
- [x] Build-from-source formula `gtok` in `sheatsley/homebrew-tap`, pinned
  to the v0.1.0 tarball (tap PR 2, 2026-12-10).
- [x] Top-level `Brewfile` (`brew "gnupg"`) so the dotfiles bootstrap
  installs gtok's dependency on a new Mac (2026-12-10).

## Open TODOs

- [ ] `scripts/update-tap.sh`: first real run is the next release.

## Decisions

- Allowed imports: Security, Foundation, Darwin, and AppKit (clipboard
  clearing only). Any new import needs Ryan's sign-off (2026-12-09).
- README install path is `/opt/homebrew/bin` (2026-12-08).
- gtok owns its own Homebrew contribution in `sheatsley/homebrew-tap`
  (2026-12-09). The formula template is `packaging/homebrew/gtok.rb`;
  `scripts/update-tap.sh` fills in the version and checksum and publishes it
  to the tap as a signed commit on `main` (2026-12-10).

- The `Brewfile` lists only what building, testing or running gtok needs,
  as plain `brew "name"` lines; Ryan pins its SHA-256 in the dotfiles
  bootstrap, so every change to it is called out in the PR (2026-12-10).

## Later

- Apple Developer account, leading to the data-protection/iCloud keychain
  (one query attribute, entitlements, a one-time migrate command), stable
  signing, and maybe homebrew-core (notability unverified). Decision shared
  with Stagehand.
