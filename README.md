# gtok

A small macOS command-line tool that stores API tokens as GPG ciphertext in the
login Keychain and injects them into a single launched process as environment
variables.

gtok is deliberately thin glue, not a password manager:

| Component | Responsibility |
|---|---|
| macOS login Keychain | Stores encrypted records |
| GPG | Encrypts and decrypts |
| gpg-agent / pinentry / YubiKey | All private-key operations and authentication |
| gtok | Moves bytes between them and `exec`s the command |

## Status

Pre-release. `poc/` holds the v0.1 proof of concept that validates the core
architecture before the real CLI is written. Run `poc/checks.sh` to build it and
run its acceptance checks.

## Security model (draft)

gtok avoids intentionally writing plaintext tokens to files and limits their
exposure to the period in which a launched process needs them. Specifically:

- Tokens are entered only through a hidden terminal prompt. Piped input is not
  possible.
- Every stored token is GPG-encrypted; there is no plaintext mode.
- There is no command that prints a token.
- Plaintext passes to and from gpg only through pipes and is never placed in
  command-line arguments.

Known limitations:

- **Keychain ACLs identify programs, not people.** Items trust the gtok binary,
  so other programs reading the Keychain directly get a prompt, but any process
  running as you can still invoke gtok itself.
- **Authentication caching applies to everyone.** While gpg-agent or the YubiKey
  has cached your PIN or touch, any process running as you can decrypt through
  gtok without a new prompt.
- **Environment variables are not private.** Once injected, a token is readable
  by the target process, inherited by its children, and visible to same-user
  process inspection (`ps -E`).
- **The Homebrew prefix is user-writable.** gpg is called by absolute path, but
  a same-user attacker could replace that binary.
- **Upgrades re-prompt.** A new gtok build has a new code signature, so macOS
  asks once whether it may access existing items.
- **Losing your GPG key loses your tokens.** There is no backup recipient;
  recovery means reissuing tokens with their providers.
- **No absolute no-disk guarantee.** gtok writes no plaintext files, but GPG,
  macOS paging, and diagnostics are outside its control.
