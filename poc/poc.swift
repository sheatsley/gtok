// gtok v0.1 proof of concept.
//
// Validates three things and nothing else:
//   1. set:  read a token from a hidden terminal prompt, encrypt it with gpg,
//            store only the ciphertext in the login Keychain.
//   2. run:  read the ciphertext back, decrypt it with gpg through pipes.
//   3. run:  put the plaintext into one environment variable and exec the
//            target command, so this process is replaced by it.
//
// Usage:
//   gtok-poc set NAME
//   gtok-poc run NAME VAR -- command [args...]
//   gtok-poc delete NAME
//
// Security invariants: plaintext never appears in argv, files, logs, or stdout;
// input comes only from the terminal; gtok-poc implements no cryptography.

import Darwin
import Foundation
import Security

// Fixed locations and formats. gpg is called by absolute path so a PATH entry
// cannot substitute a different binary.
let keychainService = "gtok-poc"
let gpgPath = "/opt/homebrew/bin/gpg"
let recordPrefix = Array("gtok1:".utf8)
let maxSecretBytes = 8192

// Lets checks.sh build a second binary that differs only in this string, to
// confirm the Keychain prompts when the executable's code changes.
#if GTOK_VARIANT
let buildVariant = "variant"
#else
let buildVariant = "standard"
#endif

/// Print an error message to stderr and exit with status 1. Takes the message
/// to show; never returns. Messages must never contain secret material.
func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("gtok-poc: \(message)\n".utf8))
    exit(1)
}

/// Overwrite a byte array with zeros. Takes the array to wipe in place. Best
/// effort only: copies made earlier by Swift or Foundation are not reachable.
func wipe(_ bytes: inout [UInt8]) {
    _ = bytes.withUnsafeMutableBytes { memset_s($0.baseAddress, $0.count, 0, $0.count) }
}

/// Turn a Security framework status code into a readable message. Takes an
/// OSStatus and returns Apple's description of it, or the raw number.
func describe(_ status: OSStatus) -> String {
    let text = SecCopyErrorMessageString(status, nil) as String?
    return "\(text ?? "unknown error") (\(status))"
}

/// Read a secret from the controlling terminal with echo turned off. Takes the
/// prompt to display and returns the bytes typed, without the trailing newline.
/// RPP_REQUIRE_TTY makes this fail rather than fall back to stdin, so piped or
/// redirected input is impossible by construction.
func readSecret(prompt: String) -> [UInt8] {
    // Read into a fixed buffer from /dev/tty with echo disabled
    var buffer = [CChar](repeating: 0, count: maxSecretBytes + 2)
    guard readpassphrase(prompt, &buffer, buffer.count, RPP_REQUIRE_TTY) != nil else {
        fail("a terminal is required to enter a secret")
    }

    // Copy the typed bytes out and wipe the C buffer
    let length = strlen(buffer)
    let secret = buffer[0..<length].map { UInt8(bitPattern: $0) }
    memset_s(&buffer, buffer.count, 0, buffer.count)

    // Reject empty input and input that may have been silently truncated
    guard !secret.isEmpty else { fail("empty secret") }
    guard secret.count <= maxSecretBytes else { fail("secret longer than \(maxSecretBytes) bytes") }
    return secret
}

/// Run gpg with the given arguments, feeding it input on stdin and collecting
/// stdout. Takes the argument list and the input bytes; returns gpg's stdout
/// bytes. stderr is passed through so pinentry and gpg errors stay visible
/// (gpg never writes plaintext there). Nothing touches the filesystem.
func runGPG(_ arguments: [String], input: [UInt8]) -> [UInt8] {
    // Make sure the expected gpg binary exists before starting it
    guard FileManager.default.isExecutableFile(atPath: gpgPath) else {
        fail("gpg not found at \(gpgPath)")
    }

    // Wire gpg up to pipes for stdin and stdout, and our stderr
    let process = Process()
    process.executableURL = URL(fileURLWithPath: gpgPath)
    process.arguments = arguments
    let stdinPipe = Pipe()
    let stdoutPipe = Pipe()
    process.standardInput = stdinPipe
    process.standardOutput = stdoutPipe
    process.standardError = FileHandle.standardError
    do { try process.run() } catch { fail("could not start gpg: \(error.localizedDescription)") }

    // Send the input, close stdin so gpg sees EOF, then collect the output.
    // SIGPIPE is ignored only for this write, so an early gpg exit becomes an
    // error here instead of silently killing us; it is restored right after.
    signal(SIGPIPE, SIG_IGN)
    do {
        try stdinPipe.fileHandleForWriting.write(contentsOf: Data(input))
        try stdinPipe.fileHandleForWriting.close()
    } catch {
        fail("could not send data to gpg")
    }
    signal(SIGPIPE, SIG_DFL)
    let output = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()

    // Treat any nonzero exit as failure without echoing what was processed
    guard process.terminationStatus == 0 else {
        fail("gpg exited with status \(process.terminationStatus)")
    }
    return [UInt8](output)
}

/// List the key IDs a ciphertext is encrypted to, without decrypting it. Takes
/// the ciphertext and returns the 16-hex-digit key IDs gpg reports (all zeros
/// if gpg.conf sets throw-keyids). Uses --list-only so no secret key is needed.
func recipientKeyIDs(_ ciphertext: [UInt8]) -> [String] {
    // Ask gpg to describe the packets, then pull the key ID off each recipient line
    let listing = String(decoding: runGPG(["--batch", "--list-only", "--list-packets"], input: ciphertext), as: UTF8.self)
    return listing.split(separator: "\n").compactMap { line in
        guard line.contains("pubkey enc packet"), let range = line.range(of: "keyid ") else { return nil }
        return line[range.upperBound...].trimmingCharacters(in: .whitespaces).uppercased()
    }
}

/// Build the base Keychain query identifying one record. Takes the record name
/// and returns a generic-password query in the gtok-poc service. No
/// data-protection flag is set, so this targets the file-based login keychain.
func baseQuery(name: String) -> [String: Any] {
    return [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: keychainService,
        kSecAttrAccount as String: name,
    ]
}

/// Store a record in the Keychain, replacing any existing one with that name.
/// Takes the record name and the bytes to store (prefix plus ciphertext).
/// No access object is passed, so the item's default ACL trusts this binary.
func keychainStore(name: String, record: [UInt8]) {
    // Try to add a new item first
    var addQuery = baseQuery(name: name)
    addQuery[kSecValueData as String] = Data(record)
    let status = SecItemAdd(addQuery as CFDictionary, nil)
    if status == errSecSuccess { return }

    // If it already exists, update its data in place (keeps its ACL)
    guard status == errSecDuplicateItem else { fail("keychain add failed: \(describe(status))") }
    let update = [kSecValueData as String: Data(record)]
    let updateStatus = SecItemUpdate(baseQuery(name: name) as CFDictionary, update as CFDictionary)
    guard updateStatus == errSecSuccess else { fail("keychain update failed: \(describe(updateStatus))") }
}

/// Load a record's bytes from the Keychain. Takes the record name and returns
/// the stored bytes, failing if the record is missing or not a gtok1 record.
func keychainLoad(name: String) -> [UInt8] {
    // Ask for exactly one item's data
    var query = baseQuery(name: name)
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var result: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &result)
    guard status == errSecSuccess, let data = result as? Data else {
        fail("keychain read failed for '\(name)': \(describe(status))")
    }

    // Check the format marker before handing anything to gpg
    let record = [UInt8](data)
    guard record.starts(with: recordPrefix) else { fail("'\(name)' is not a gtok1 record") }
    return record
}

/// Remove a record from the Keychain. Takes the record name; fails if the
/// record does not exist.
func keychainDelete(name: String) {
    let status = SecItemDelete(baseQuery(name: name) as CFDictionary)
    guard status == errSecSuccess else { fail("keychain delete failed: \(describe(status))") }
}

/// Check that a string is a valid environment variable name. Takes the name
/// and returns true for [A-Za-z_][A-Za-z0-9_]*.
func isValidVariableName(_ name: String) -> Bool {
    guard let first = name.unicodeScalars.first, first == "_" || (first.isASCII && CharacterSet.letters.contains(first)) else {
        return false
    }
    return name.unicodeScalars.allSatisfy { $0 == "_" || ($0.isASCII && CharacterSet.alphanumerics.contains($0)) }
}

/// Test 1: prompt for a token, encrypt it to gpg's default key, and store the
/// ciphertext. Takes the record name. The plaintext exists only in memory and
/// in the pipe to gpg.
func commandSet(name: String) {
    // Read the token twice from the terminal, allowing three attempts to match
    var token: [UInt8] = []
    for attempt in 1...3 {
        var first = readSecret(prompt: "\(name): ")
        var second = readSecret(prompt: "\(name) (again): ")
        let matched = first == second
        if matched { token = first }
        wipe(&first)
        wipe(&second)
        if matched { break }
        FileHandle.standardError.write(Data("gtok-poc: entries did not match\(attempt < 3 ? ", try again" : "")\n".utf8))
    }
    guard !token.isEmpty else { fail("entries did not match") }

    // Encrypt to gpg's default key and wipe our copy of the plaintext
    let ciphertext = runGPG(["--batch", "--quiet", "--encrypt", "--default-recipient-self"], input: token)
    wipe(&token)
    guard !ciphertext.isEmpty else { fail("gpg produced no output") }

    // Report which key(s) the ciphertext is encrypted to, so the recipient can be verified
    let keyIDs = recipientKeyIDs(ciphertext)
    guard !keyIDs.isEmpty else { fail("could not determine the ciphertext's recipient") }

    // Store the prefixed ciphertext; nothing secret is printed
    keychainStore(name: name, record: recordPrefix + ciphertext)
    FileHandle.standardError.write(Data("gtok-poc: encrypted to key ID(s): \(keyIDs.joined(separator: " "))\n".utf8))
    FileHandle.standardError.write(Data("gtok-poc: stored '\(name)' (\(ciphertext.count) bytes of ciphertext)\n".utf8))
}

/// Tests 2 and 3: decrypt a record and exec the command with it in one
/// environment variable. Takes the record name, the variable name, and the
/// command with its arguments. On success this function never returns: the
/// process image is replaced by the command.
func commandRun(name: String, variable: String, command: [String]) -> Never {
    // Validate the inputs before touching the Keychain
    guard isValidVariableName(variable) else { fail("invalid environment variable name '\(variable)'") }
    guard !command.isEmpty else { fail("no command given") }

    // Load the ciphertext and decrypt it through gpg (pinentry/touch as configured)
    let record = keychainLoad(name: name)
    var plaintext = runGPG(["--batch", "--quiet", "--decrypt"], input: Array(record.dropFirst(recordPrefix.count)))
    guard !plaintext.contains(0) else { fail("decrypted value contains a NUL byte") }

    // Copy the value into the environment (setenv makes its own copy), then wipe ours
    var cValue = plaintext.map { CChar(bitPattern: $0) } + [0]
    let setStatus = setenv(variable, &cValue, 1)
    _ = cValue.withUnsafeMutableBytes { memset_s($0.baseAddress, $0.count, 0, $0.count) }
    wipe(&plaintext)
    guard setStatus == 0 else { fail("setenv failed") }

    // Replace this process with the command; argv holds only the user's command
    let argv: [UnsafeMutablePointer<CChar>?] = command.map { strdup($0) } + [nil]
    execvp(command[0], argv)
    fail("could not exec '\(command[0])': \(String(cString: strerror(errno)))")
}

/// Parse argv and dispatch to a command. Takes nothing; reads
/// CommandLine.arguments and exits with a usage message on bad input.
func main() {
    let usage = """
        gtok-poc (\(buildVariant) build)
        usage: gtok-poc set NAME
               gtok-poc run NAME VAR -- command [args...]
               gtok-poc delete NAME
        """
    let args = Array(CommandLine.arguments.dropFirst())

    // Dispatch on the subcommand
    switch args.first ?? "" {
    case "set" where args.count == 2:
        commandSet(name: args[1])
    case "run" where args.count >= 5 && args[3] == "--":
        commandRun(name: args[1], variable: args[2], command: Array(args[4...]))
    case "delete" where args.count == 2:
        keychainDelete(name: args[1])
    default:
        fail(usage)
    }
}

main()
