// Encryption and decryption by running gpg over pipes. gtok implements no
// cryptography; gpg, gpg-agent, and pinentry handle keys and authentication.

import Darwin
import Foundation

// gpg is called by absolute path so a PATH entry cannot substitute another binary
let gpgPath = "/opt/homebrew/bin/gpg"

/// Run gpg with the given arguments, feeding it input on stdin and collecting
/// stdout. Takes the argument list and the input bytes; returns gpg's stdout.
/// stderr is passed through so pinentry and gpg errors stay visible (gpg never
/// writes plaintext there). Nothing touches the filesystem.
func runGPG(_ arguments: [String], input: [UInt8]) -> [UInt8] {
    // Make sure the expected gpg binary exists before starting it
    guard FileManager.default.isExecutableFile(atPath: gpgPath) else {
        fail("gpg not found at \(gpgPath)")
    }

    // Connect gpg's stdin and stdout to pipes and its stderr to ours
    let process = Process()
    process.executableURL = URL(fileURLWithPath: gpgPath)
    process.arguments = arguments
    let stdinPipe = Pipe()
    let stdoutPipe = Pipe()
    process.standardInput = stdinPipe
    process.standardOutput = stdoutPipe
    process.standardError = FileHandle.standardError
    do { try process.run() } catch { fail("could not start gpg: \(error.localizedDescription)") }

    // Send the input and close stdin. SIGPIPE is ignored only for this write,
    // so an early gpg exit becomes an error instead of killing gtok silently.
    signal(SIGPIPE, SIG_IGN)
    do {
        try stdinPipe.fileHandleForWriting.write(contentsOf: Data(input))
        try stdinPipe.fileHandleForWriting.close()
    } catch {
        fail("could not send data to gpg")
    }
    signal(SIGPIPE, SIG_DFL)

    // Collect the output and treat any nonzero exit (including a cancelled pinentry) as failure
    let output = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { fail("gpg exited with status \(process.terminationStatus)") }
    return [UInt8](output)
}

/// Encrypt a token to gpg's default key. Takes the plaintext bytes and returns
/// the binary OpenPGP ciphertext.
func gpgEncrypt(_ plaintext: [UInt8]) -> [UInt8] {
    let ciphertext = runGPG(["--batch", "--quiet", "--encrypt", "--default-recipient-self"], input: plaintext)
    guard !ciphertext.isEmpty else { fail("gpg produced no output") }
    return ciphertext
}

/// Decrypt a ciphertext. Takes the OpenPGP ciphertext and returns the
/// plaintext; gpg-agent prompts for a PIN or touch as configured.
func gpgDecrypt(_ ciphertext: [UInt8]) -> [UInt8] {
    return runGPG(["--batch", "--quiet", "--decrypt"], input: ciphertext)
}

/// List the key IDs a ciphertext is encrypted to, without decrypting it. Takes
/// the ciphertext and returns 16-hex-digit key IDs (all zeros if gpg.conf
/// sets throw-keyids). Uses --list-only, so no secret key is needed.
func recipientKeyIDs(_ ciphertext: [UInt8]) -> [String] {
    let listing = String(decoding: runGPG(["--batch", "--list-only", "--list-packets"], input: ciphertext), as: UTF8.self)
    return listing.split(separator: "\n").compactMap { line in
        guard line.contains("pubkey enc packet"), let range = line.range(of: "keyid ") else { return nil }
        return line[range.upperBound...].trimmingCharacters(in: .whitespaces).uppercased()
    }
}
