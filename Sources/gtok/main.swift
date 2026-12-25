// gtok: store API tokens as GPG ciphertext in the macOS login Keychain and
// inject them into a command's environment at launch.
//
// This file parses the command line and dispatches to the commands in
// Commands.swift.

import Darwin

// Read the arguments, ignoring the program name
let arguments = Array(CommandLine.arguments.dropFirst())

// Dispatch on the first argument
switch arguments.first ?? "" {
case "":
    usageError()
case "-h", "--help":
    print(usageText)
case "--version":
    print("gtok \(gtokVersion)")
case "--set":
    var rest = Array(arguments.dropFirst())
    let force = rest.first == "--force"
    if force { rest.removeFirst() }
    guard rest.count >= 2 else { usageError() }
    commandSet(namespace: rest[0], variables: Array(rest[1...]), force: force)
case "--unset":
    guard arguments.count >= 3 else { usageError() }
    commandUnset(namespace: arguments[1], variables: Array(arguments[2...]))
case "--move":
    guard arguments.count >= 4 else { usageError() }
    commandMove(from: arguments[1], to: arguments[2], variables: Array(arguments[3...]))
case "--list":
    guard arguments.count <= 2 else { usageError() }
    commandList(namespace: arguments.count == 2 ? arguments[1] : nil)
case "--export":
    guard arguments.count == 2, !arguments[1].hasPrefix("-") else { usageError() }
    commandExport(path: arguments[1])
case "--import":
    var rest = Array(arguments.dropFirst())
    let force = rest.first == "--force"
    if force { rest.removeFirst() }
    guard rest.count == 1, !rest[0].hasPrefix("-") else { usageError() }
    commandImport(path: rest[0], force: force)
case let option where option.hasPrefix("-"):
    fail("unknown option '\(option)'", status: 2)
default:
    guard arguments.count >= 2 else { usageError() }
    commandRun(namespaceList: arguments[0], command: Array(arguments[1...]))
}
