# gtok ledger

Kept in sync with the project ledger. Update when work starts, finishes or
gets blocked.

## Done

- [x] Merge single-token namespaces with `--move` (confirmed 2026-12-08).
- [x] Workstream 3: add CLAUDE.md and this ledger (PR 1, 2026-12-09).
- [x] Two-week personal trial: no friction found (2026-12-09).

## Open

- [ ] Signed `v0.1.0` tag (made locally by Ryan).
- [ ] Build-from-source formula in `sheatsley/homebrew-tap`, after the tag.

## Decisions

- Allowed imports: Security, Foundation, Darwin, and AppKit (clipboard
  clearing only). Any new import needs Ryan's sign-off (2026-12-09).
- README install path is `/opt/homebrew/bin` (2026-12-08).
- gtok owns its own Homebrew contribution in `sheatsley/homebrew-tap`
  (2026-12-09).

## Later

- Apple Developer account, leading to the data-protection/iCloud keychain
  (one query attribute, entitlements, a one-time migrate command), stable
  signing, and maybe homebrew-core (notability unverified). Decision shared
  with Stagehand.
