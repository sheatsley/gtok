# gtok

gtok stores API tokens as GPG ciphertext in the macOS login Keychain and
injects them into a single command's environment at launch. Scripts keep
reading ordinary environment variables; nothing needs to be exported, and no
`.env` file sits on disk.

> **Status:** early development. Interfaces may change.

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

- macOS 13 or later on Apple Silicon
- Xcode Command Line Tools
- GnuPG installed with Homebrew (`/opt/homebrew/bin/gpg`) and a default key
  capable of encryption; a smartcard-backed key is recommended

## Installation

With [Homebrew](https://brew.sh), which builds gtok from source:

```sh
brew install sheatsley/tap/gtok
```

Or build from source and copy the binary to a directory on your `PATH`:

```sh
git clone https://github.com/sheatsley/gtok.git
cd gtok
./scripts/build.sh
cp "$(swift build -c release --show-bin-path)/gtok" /opt/homebrew/bin/
```

`build.sh` compiles a release build and signs it with the hardened runtime.

## Usage

Tokens are grouped into namespaces. Each token is stored under a namespace and
the environment variable name it will be injected as.

```sh
# Store a token (prompts twice, input hidden; clears the clipboard afterward)
gtok --set github GITHUB_TOKEN

# Run a command with every token in a namespace
gtok github gh auth status

# Combine namespaces
gtok github,openai python3 script.py

# Replace an existing token
gtok --set --force github GITHUB_TOKEN

# List namespaces, variables, and creation dates (never values)
gtok --list

# Move a token to another namespace (also renames namespaces)
gtok --move oldname github GITHUB_TOKEN

# Remove a token
gtok --unset github GITHUB_TOKEN

# Back up every token to an encrypted file, and restore it
gtok --export tokens.gpg
gtok --import tokens.gpg
```

| Command | Description |
|---|---|
| `gtok NS[,NS...] COMMAND [ARGS...]` | Decrypt every token in the namespaces, set them, and `exec` the command. The exit status is the command's. |
| `gtok --set [--force] NS VAR [VAR...]` | Prompt for and store tokens. Existing tokens are only replaced with `--force`. |
| `gtok --unset NS VAR [VAR...]` | Remove tokens. |
| `gtok --move FROM TO VAR [VAR...]` | Move tokens between namespaces without decrypting them. Refuses if `TO` already has the variable. |
| `gtok --list [NS]` | List namespaces, variables, and creation dates. |
| `gtok --export FILE` | Write every token to a new file, encrypted to and signed by your default GPG key. |
| `gtok --import [--force] FILE` | Store every token from an export signed by your default GPG key. Existing tokens are only replaced with `--force`; otherwise a clash imports nothing. |
| `gtok --help`, `gtok --version` | Show usage or version. |

Namespaces may contain letters, digits, `.`, `_`, and `-`, and may not start
with `-`. A variable defined in more than one of the namespaces passed to a
single command is an error.

Each token is a Keychain item with service `gtok:<namespace>` and account
`<VAR>`; the item's value is the GPG ciphertext.

### Backup and transfer

`--export` and `--import` keep a backup of your tokens or move them to another
Mac that uses the same GPG key. Tokens stay encrypted throughout, and the file
hides their names as well.

On the other Mac, first import your GPG public key from a source you trust and
connect the key's smartcard with `gpg --card-status`. `gpg -K` should then list
the key; if it lists several, set `default-key` in `gpg.conf` to the same key on
both Macs.

An export is a snapshot. It can be opened for as long as the key exists, so
delete it after a transfer, and make a new backup after replacing tokens:
importing an old one with `--force` brings back the old values.

gtok imports an export only while the key that signed it is valid and is your
default key. Make a new backup before a key or signing subkey expires (or extend
its expiry date), and after you replace or revoke one. Leave `local-user` out of
`gpg.conf`: it adds a second signature, and gtok refuses an export with two.

## Testing

`./tests/checks.sh` builds gtok and runs interactive acceptance tests against
throwaway namespaces using dummy tokens. It exits nonzero if any check fails.

## Security model

gtok is designed to keep tokens out of files, shell history, and command-line
arguments, and to limit plaintext exposure to the process that needs it.

**Guarantees**

- Tokens can only be entered at a hidden terminal prompt; piped input is
  ignored, and entry fails without a terminal.
- The clipboard is cleared after each token is entered, so a pasted token does
  not remain on it.
- Every stored token is GPG-encrypted. There is no plaintext storage mode.
- No command prints a stored token, and exports contain only ciphertext.
- An export is imported only if your default GPG key signed it.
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
  lost, reissue the tokens with their providers. Exports need the same key.
- **No system-wide disk guarantee.** gtok never writes plaintext to files, but
  GPG, macOS paging, and diagnostics are outside its control.

gtok does not defend against malware running as your user or against root.

## License

[MIT](LICENSE)
