// Shared constants, output helpers, name validation, and memory wiping.

import Darwin
import Foundation

// Version string. checks.sh builds a variant with GTOK_VARIANT defined to get
// a binary whose code differs, to confirm the Keychain prompts for it.
#if GTOK_VARIANT
let gtokVersion = "0.1.0-variant"
#else
let gtokVersion = "0.1.0"
#endif

let usageText = """
    usage: gtok NAMESPACE[,NAMESPACE...] COMMAND [ARGS...]
           gtok --set [--force] NAMESPACE VAR [VAR...]
           gtok --unset NAMESPACE VAR [VAR...]
           gtok --move FROM TO VAR [VAR...]
           gtok --list [NAMESPACE]
           gtok --help | --version
    """

/// Print an error to stderr and exit. Takes the message and an exit status
/// (1 by default; 2 for usage errors). Never returns. Messages must never
/// contain token material.
func fail(_ message: String, status: Int32 = 1) -> Never {
    if clipboardPending { clearClipboard() }
    FileHandle.standardError.write(Data("gtok: \(message)\n".utf8))
    exit(status)
}

/// Print an informational line to stderr. Takes the message. stderr keeps
/// stdout clean for commands whose output is meant to be read or piped.
func note(_ message: String) {
    FileHandle.standardError.write(Data("gtok: \(message)\n".utf8))
}

/// Print the usage text to stderr and exit with status 2. Never returns.
func usageError() -> Never {
    FileHandle.standardError.write(Data((usageText + "\n").utf8))
    exit(2)
}

// Allowed characters for names. Namespaces may not start with "-", so they
// can never be mistaken for an option.
let namespaceCharacters = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
let variableStartCharacters = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ_")
let variableCharacters = variableStartCharacters.union("0123456789")

/// Check a namespace name. Takes the name and returns true if it is non-empty,
/// does not start with "-", and uses only letters, digits, ".", "_", and "-".
func isValidNamespace(_ name: String) -> Bool {
    return !name.isEmpty && !name.hasPrefix("-") && name.allSatisfy { namespaceCharacters.contains($0) }
}

/// Check an environment variable name. Takes the name and returns true if it
/// matches [A-Za-z_][A-Za-z0-9_]*.
func isValidVariable(_ name: String) -> Bool {
    guard let first = name.first, variableStartCharacters.contains(first) else { return false }
    return name.allSatisfy { variableCharacters.contains($0) }
}

/// Overwrite an array's bytes with zeros. Takes the array to wipe in place.
/// Best effort only: copies made earlier by Swift or Foundation are not reachable.
func wipe<T>(_ values: inout [T]) {
    _ = values.withUnsafeMutableBytes { memset_s($0.baseAddress, $0.count, 0, $0.count) }
}
