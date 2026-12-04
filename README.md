# gtok

gtok stores API tokens as GPG ciphertext in the macOS login Keychain and
injects them into a single command's environment at launch. Scripts keep
reading ordinary environment variables; nothing needs to be exported, and no
`.env` file sits on disk.

> **Status:** proof of concept. The `poc/` directory contains a minimal
> prototype used to validate the design. The full command-line interface is
> not yet available.

## How it works

| Component | Role |
|---|---|
| macOS login Keychain | Stores encrypted records |
| GnuPG | Encrypts and decrypts records |
| gpg-agent, pinentry, smartcard (e.g. YubiKey) | Private-key operations and authentication |
| gtok | Moves data between these and launches the command |

1. A token is entered at a hidden terminal prompt and encrypted to your default
   GPG key. Only the ciphertext is written to the Keychain.
2. When a command is launched, gtok reads the ciphertext, decrypts it through
   GPG (which prompts for a PIN or touch as your setup requires), sets the
   environment variable, and replaces itself with the command via `exec`.

gtok implements no cryptography of its own.

## Requirements

- macOS on Apple Silicon
- Xcode Command Line Tools
- GnuPG installed with Homebrew (`/opt/homebrew/bin/gpg`) and a default key
  capable of encryption; a smartcard-backed key is recommended

## Usage (proof of concept)

```sh
# Build and sign the prototype
./poc/build.sh

# Store a token (prompts twice, input hidden)
./poc/gtok-poc set github

# Run a command with the token in GITHUB_TOKEN
./poc/gtok-poc run github GITHUB_TOKEN -- gh auth status

# Remove a token
./poc/gtok-poc delete github
```

`./poc/checks.sh` builds the prototype and runs its acceptance tests
interactively using a dummy token.

## Security model

gtok is designed to keep tokens out of files, shell history, and command-line
arguments, and to limit plaintext exposure to the process that needs it.

**Guarantees**

- Tokens can only be entered at a hidden terminal prompt; piped input is
  ignored, and entry fails without a terminal.
- Every stored token is GPG-encrypted. There is no plaintext storage mode.
- No command prints a stored token.
- Plaintext is exchanged with GPG only over pipes, never through arguments or
  temporary files.
- Each token is exposed only to the command gtok launches.

**Limitations**

- **Keychain access control identifies programs, not users.** Keychain items
  trust the gtok binary, so other programs reading them directly trigger a
  macOS prompt. Any process running as your user can still invoke gtok.
- **Authentication caching is shared.** While gpg-agent or your smartcard has
  cached a PIN or touch, any process running as your user can decrypt tokens
  through gtok without a new prompt.
- **Environment variables are not private.** An injected token is readable by
  the launched process, inherited by its children, and visible to same-user
  process inspection (for example, `ps -E`).
- **Binary integrity depends on your user account.** GPG is invoked by absolute
  path, but the Homebrew prefix is writable by your user.
- **Upgrades require reauthorization.** A new gtok build has a new code
  signature, so macOS asks once before it can access existing items.
- **Key loss means token loss.** Tokens are encrypted to a single key; if it is
  lost, reissue the tokens with their providers.
- **No system-wide disk guarantee.** gtok never writes plaintext to files, but
  GPG, macOS paging, and diagnostics are outside its control.

gtok does not defend against malware running as your user or against root.

## License

[MIT](LICENSE)
