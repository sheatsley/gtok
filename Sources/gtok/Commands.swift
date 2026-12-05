// The commands: set, unset, move, list, and run.

import Darwin
import Foundation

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

    // Decrypt each token and copy it into the environment, wiping our copies
    for entry in selected {
        var plaintext = gpgDecrypt(keychainLoadCiphertext(namespace: entry.namespace, variable: entry.variable))
        guard !plaintext.contains(0) else { fail("\(entry.namespace)/\(entry.variable) contains a NUL byte") }
        var cValue = plaintext.map { CChar(bitPattern: $0) } + [0]
        let status = setenv(entry.variable, &cValue, 1)
        wipe(&cValue)
        wipe(&plaintext)
        guard status == 0 else { fail("could not set \(entry.variable)") }
    }

    // Replace this process with the command; argv holds only the user's command
    let argv: [UnsafeMutablePointer<CChar>?] = command.map { strdup($0) } + [nil]
    execvp(command[0], argv)
    let error = errno
    fail("cannot run '\(command[0])': \(String(cString: strerror(error)))", status: error == ENOENT ? 127 : 126)
}
