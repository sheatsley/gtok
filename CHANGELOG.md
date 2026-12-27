# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/).

## [Unreleased]

### Security

- Settle sheatsley/security#139, #557 and #667.

## [0.2.0] - 2026-12-25

### Added

- `--export FILE` writes every token to one file, encrypted to and signed by the
  default GPG key, and `--import [--force] FILE` restores it, for backups and
  for moving tokens to another Mac.

## [0.1.0] - 2026-12-10

### Added

- First release: `--set`, `--unset`, `--move`, `--list` and running a command
  with the tokens of one or more namespaces, installed from `sheatsley/tap` as
  a formula that builds from source.

[Unreleased]: https://github.com/sheatsley/gtok/compare/v0.2.0...HEAD
[0.2.0]: https://github.com/sheatsley/gtok/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/sheatsley/gtok/releases/tag/v0.1.0
