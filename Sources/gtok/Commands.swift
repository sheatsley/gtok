// The commands: set, unset, move, list, export, import, and run.

import Darwin
import Foundation

// First line of an export's contents, before encryption
let exportHeader = "gtok-export1"

/// Store tokens in a namespace. Takes the namespace, the variable names, and
/// whether existing values may be replaced. Every check runs before the first
/// prompt, so a refused command never asks for input.
func commandSet(namespace: String, variables: [String], force: Bool) {
    // Validate all names up front
    guard isValidNamespace(namespace) else { fail("invalid namespace '\(namespace)'") }
    for variable in variables where !isValidVariable(variable) { fail("invalid variable name '\(variable)'") }
    guard Set(variables).count == variables.count else { fail("a variable is listed more than once") }

    // Refuse to replace existing tokens unless --force was given
    let existing = Set(variables.filter { keychainExists(namespace: namespace, variable: $0) })
    if !existing.isEmpty && !force {
        let names = variables.filter { existing.contains($0) }.map { "\(namespace)/\($0)" }
        fail("already set: \(names.joined(separator: ", ")) (use --set --force to replace)")
    }

    // Prompt for, encrypt, and store each token in turn
    for variable in variables {
        let label = "\(namespace)/\(variable)"
        var token = readConfirmedToken(label: label)
        let ciphertext = gpgEncrypt(token)
        wipe(&token)
        let keyIDs = recipientKeyIDs(ciphertext)
        guard !keyIDs.isEmpty else { fail("could not determine the recipient of \(label)") }
        let record = recordPrefix + ciphertext
        if existing.contains(variable) {
            keychainUpdate(namespace: namespace, variable: variable, record: record)
        } else {
            keychainAdd(namespace: namespace, variable: variable, record: record)
        }
        note("stored \(label) (encrypted to key \(keyIDs.joined(separator: ", ")))")
    }
}

/// Delete tokens from a namespace. Takes the namespace and variable names.
/// Checks that every variable exists before deleting any of them.
func commandUnset(namespace: String, variables: [String]) {
    // Validate names and confirm every variable exists
    guard isValidNamespace(namespace) else { fail("invalid namespace '\(namespace)'") }
    for variable in variables where !isValidVariable(variable) { fail("invalid variable name '\(variable)'") }
    let missing = variables.filter { !keychainExists(namespace: namespace, variable: $0) }
    guard missing.isEmpty else { fail("not set: \(missing.map { "\(namespace)/\($0)" }.joined(separator: ", "))") }

    // Delete each one
    for variable in variables {
        keychainDelete(namespace: namespace, variable: variable)
        note("removed \(namespace)/\(variable)")
    }
}

/// Move tokens from one namespace to another without decrypting them. Takes
/// the source namespace, destination namespace, and variable names. Every
/// check runs before the first move, so a refused command changes nothing.
func commandMove(from source: String, to destination: String, variables: [String]) {
    // Validate all names up front
    for namespace in [source, destination] where !isValidNamespace(namespace) { fail("invalid namespace '\(namespace)'") }
    guard source != destination else { fail("source and destination are the same namespace") }
    for variable in variables where !isValidVariable(variable) { fail("invalid variable name '\(variable)'") }
    guard Set(variables).count == variables.count else { fail("a variable is listed more than once") }

    // Require every variable in the source and none in the destination
    let missing = variables.filter { !keychainExists(namespace: source, variable: $0) }
    guard missing.isEmpty else { fail("not set: \(missing.map { "\(source)/\($0)" }.joined(separator: ", "))") }
    let taken = variables.filter { keychainExists(namespace: destination, variable: $0) }
    guard taken.isEmpty else { fail("already set: \(taken.map { "\(destination)/\($0)" }.joined(separator: ", "))") }

    // Rename each item in place
    for variable in variables {
        keychainRename(namespace: source, variable: variable, to: destination)
        note("moved \(source)/\(variable) to \(destination)/\(variable)")
    }
}

/// Print namespaces, variable names, and creation dates to stdout. Takes an
/// optional namespace to restrict the listing to. Never reads token data.
func commandList(namespace: String?) {
    // Validate the filter and fetch metadata
    if let namespace, !isValidNamespace(namespace) { fail("invalid namespace '\(namespace)'") }
    let entries = keychainEntries(namespace: namespace)
    if let namespace, entries.isEmpty { fail("namespace '\(namespace)' has no tokens") }

    // Print each namespace followed by its variables, with dates aligned
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyy-MM-dd"
    let width = (entries.map { $0.variable.count }.max() ?? 0) + 2
    var current = ""
    for entry in entries {
        if entry.namespace != current {
            print(entry.namespace)
            current = entry.namespace
        }
        let date = entry.created.map { formatter.string(from: $0) } ?? "unknown"
        print("  " + entry.variable.padding(toLength: width, withPad: " ", startingAt: 0) + date)
    }
}

/// Write every stored token to a new file, encrypted to and signed by the
/// user's own key. Takes the file's path. The tokens are never decrypted: the
/// file wraps the ciphertext already in the Keychain, hiding the names too.
func commandExport(path: String) {
    // Refuse to replace a file before asking for anything
    var info = stat()
    guard lstat(path, &info) != 0 else { fail("'\(path)' already exists") }

    // Collect the records, one "namespace variable base64" line each
    let entries = keychainEntries(namespace: nil)
    guard !entries.isEmpty else { fail("no tokens to export") }
    requireImportableNames(entries.map { ($0.namespace, $0.variable) })
    var bundle = exportHeader + "\n"
    for entry in entries {
        let ciphertext = keychainLoadCiphertext(namespace: entry.namespace, variable: entry.variable)
        bundle += "\(entry.namespace) \(entry.variable) \(Data(ciphertext).base64EncodedString())\n"
    }

    // Seal the whole bundle before creating the file
    writeNewFile(path: path, contents: gpgSeal(Array(bundle.utf8)))
    note("exported \(entries.count) token(s) to \(path)")
}

/// Store every token from a file written by commandExport. Takes the file's
/// path and whether existing values may be replaced. Nothing in the file is
/// used until its signature is verified as the user's own, every check runs
/// before the first write, and a failed write or a signal undoes the earlier
/// ones.
func commandImport(path: String, force: Bool) {
    // Decrypt the bundle and verify who signed it
    guard let file = FileManager.default.contents(atPath: path) else { fail("cannot read '\(path)'") }
    let (contents, signedAt) = gpgOpenSealed([UInt8](file))

    // Parse strictly: the header, then one record per line. The header also
    // rejects anything else the user may have signed and encrypted.
    let lines = String(decoding: contents, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false)
    guard lines.count > 2, lines[0] == exportHeader, lines[lines.count - 1].isEmpty else { fail("not a gtok export") }
    let tokens = lines[1..<(lines.count - 1)].map { line -> (namespace: String, variable: String, ciphertext: [UInt8]) in
        let fields = line.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        guard fields.count == 3, let ciphertext = Data(base64Encoded: fields[2]) else { fail("malformed gtok export") }
        return (fields[0], fields[1], [UInt8](ciphertext))
    }
    requireImportableNames(tokens.map { ($0.namespace, $0.variable) })
    for token in tokens where recipientKeyIDs(token.ciphertext).isEmpty {
        fail("\(token.namespace)/\(token.variable) in the export is not GPG ciphertext")
    }
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyy-MM-dd HH:mm"
    note("export of \(tokens.count) token(s), signed by your key on \(formatter.string(from: signedAt))")

    // Refuse to replace existing tokens unless --force was given
    let existing = tokens.filter { keychainExists(namespace: $0.namespace, variable: $0.variable) }
    if !existing.isEmpty && !force {
        let names = existing.map { "\($0.namespace)/\($0.variable)" }
        fail("already set: \(names.joined(separator: ", ")) (nothing imported; use --import --force to replace)")
    }

    // Read the values about to be replaced, so that they can be put back
    var previous: [String: [UInt8]] = [:]
    for token in existing {
        previous["\(token.namespace)/\(token.variable)"] =
            recordPrefix + keychainLoadCiphertext(namespace: token.namespace, variable: token.variable)
    }

    // Store the records; fail() runs the rollback steps if any write fails. A
    // signal only sets a flag, so it can't end gtok between a write and its undo
    // step: it takes effect after the write, or once its macOS dialog is answered.
    catchInterrupts()
    for token in tokens {
        failIfInterrupted()
        let record = recordPrefix + token.ciphertext
        if let old = previous["\(token.namespace)/\(token.variable)"] {
            keychainUpdate(namespace: token.namespace, variable: token.variable, record: record)
            rollback.append { keychainUpdate(namespace: token.namespace, variable: token.variable, record: old) }
        } else {
            keychainAdd(namespace: token.namespace, variable: token.variable, record: record)
            rollback.append { keychainDelete(namespace: token.namespace, variable: token.variable) }
        }
    }
    failIfInterrupted()
    rollback = []
    for token in tokens { note("imported \(token.namespace)/\(token.variable)") }
}

/// Require valid, distinct names in a bundle. Takes the namespace and variable
/// of each token. Export checks too, so it never writes a file import refuses.
func requireImportableNames(_ names: [(namespace: String, variable: String)]) {
    for name in names where !isValidNamespace(name.namespace) || !isValidVariable(name.variable) {
        fail("invalid token name '\(name.namespace)/\(name.variable)'")
    }
    guard Set(names.map { "\($0.namespace)/\($0.variable)" }).count == names.count else {
        fail("a token is listed more than once")
    }
}

/// Decrypt every token in the given namespaces, set them as environment
/// variables, and replace this process with the command. Takes the
/// comma-separated namespace list and the command with its arguments. Never
/// returns on success; on exec failure exits 127 (not found) or 126.
func commandRun(namespaceList: String, command: [String]) -> Never {
    // Parse and validate the namespace list
    let namespaces = namespaceList.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
    for namespace in namespaces where !isValidNamespace(namespace) { fail("invalid namespace '\(namespace)'") }

    // Collect the variables, refusing any defined in more than one namespace
    var owner: [String: String] = [:]
    var selected: [Entry] = []
    for namespace in namespaces {
        let entries = keychainEntries(namespace: namespace)
        guard !entries.isEmpty else { fail("namespace '\(namespace)' has no tokens") }
        for entry in entries {
            if let previous = owner[entry.variable] {
                fail("\(entry.variable) is defined in both '\(previous)' and '\(namespace)'")
            }
            owner[entry.variable] = namespace
            selected.append(entry)
        }
    }

    // Decrypt every token before setting any, so that no gpg process (or an
    // agent it starts) inherits one
    var values: [[CChar]] = []
    for entry in selected {
        var plaintext = gpgDecrypt(keychainLoadCiphertext(namespace: entry.namespace, variable: entry.variable))
        guard !plaintext.contains(0) else { fail("\(entry.namespace)/\(entry.variable) contains a NUL byte") }
        values.append(plaintext.map { CChar(bitPattern: $0) } + [0])
        wipe(&plaintext)
    }

    // Copy them into the environment, wiping our copies
    for (index, entry) in selected.enumerated() {
        let status = setenv(entry.variable, values[index], 1)
        wipe(&values[index])
        guard status == 0 else { fail("could not set \(entry.variable)") }
    }

    // Replace this process with the command; argv holds only the user's command
    let argv: [UnsafeMutablePointer<CChar>?] = command.map { strdup($0) } + [nil]
    execvp(command[0], argv)
    let error = errno
    fail("cannot run '\(command[0])': \(String(cString: strerror(error)))", status: error == ENOENT ? 127 : 126)
}
