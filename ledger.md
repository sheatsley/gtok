# gtok ledger

Kept in sync with the project ledger. Update when work starts, finishes or
gets blocked.

## Done

- [x] Merge single-token namespaces with `--move` (confirmed 2026-12-08).

## Open

- [ ] Two-week personal trial (about 2026-12-04 to 2026-12-18): collect
      friction for v0.2.
- [ ] After the trial: signed `v0.1.0` tag (local). The Homebrew formula is
      handled by another project.
- [ ] Workstream 3: add CLAUDE.md and this ledger (PR open, 2026-12-08).

## Decisions

- Allowed imports: Security, Foundation, Darwin, and AppKit (clipboard
  clearing only). Any new import needs Ryan's sign-off (2026-12-09).
- README install path is `/opt/homebrew/bin` (2026-12-08).

## Later

- Apple Developer account, leading to the data-protection/iCloud keychain
  (one query attribute, entitlements, a one-time migrate command), stable
  signing, and maybe homebrew-core (notability unverified). Decision shared
  with Stagehand.
