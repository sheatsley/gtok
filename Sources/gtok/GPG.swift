// Encryption and decryption by running gpg over pipes. gtok implements no
// cryptography; gpg, gpg-agent, and pinentry handle keys and authentication.

import Darwin
import Foundation

// gpg is called by absolute path so a PATH entry cannot substitute another binary
let gpgPath = "/opt/homebrew/bin/gpg"

/// Run gpg with the given arguments, feeding it input on stdin and collecting
/// stdout. Takes the argument list and the input bytes; returns gpg's stdout.
/// stderr is passed through so pinentry and gpg errors stay visible (gpg never
/// writes plaintext there), unless a pipe is given to receive it instead.
/// Nothing touches the filesystem.
func runGPG(_ arguments: [String], input: [UInt8], stderrPipe: Pipe? = nil) -> [UInt8] {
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
    process.standardError = stderrPipe ?? FileHandle.standardError
    do { try process.run() } catch { fail("could not start gpg: \(error.localizedDescription)") }

    // Send the input and close stdin, in the background so that gpg can't block
    // on a full stdout pipe meanwhile. SIGPIPE is ignored only for this write,
    // so an early gpg exit becomes an error instead of killing gtok silently.
    signal(SIGPIPE, SIG_IGN)
    let writer = DispatchWorkItem {
        do {
            try stdinPipe.fileHandleForWriting.write(contentsOf: Data(input))
            try stdinPipe.fileHandleForWriting.close()
        } catch {
            fail("could not send data to gpg")
        }
    }
    DispatchQueue.global().async(execute: writer)

    // Collect the output and treat any nonzero exit (including a cancelled pinentry) as failure
    let output = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    writer.wait()
    signal(SIGPIPE, SIG_DFL)
    guard process.terminationStatus == 0 else {
        let hint = stderrPipe == nil ? "" : " (run 'gpg --decrypt FILE >/dev/null' to see why)"
        fail("gpg exited with status \(process.terminationStatus)\(hint)")
    }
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

/// Find the user's own key: gpg's default key, which every token is encrypted
/// to. Takes nothing and returns its primary key's fingerprint. Requires the
/// secret key (or its smartcard stub), but does not use it.
func ownKeyFingerprint() -> String {
    // Let gpg choose the key, exactly as gpgEncrypt does, by encrypting nothing to it
    let probe = runGPG(["--batch", "--quiet", "--encrypt", "--default-recipient-self", "--no-encrypt-to",
                        "--no-throw-keyids"], input: [])
    let keyIDs = recipientKeyIDs(probe)
    guard keyIDs.count == 1 else { fail("could not determine your default GPG key") }

    // Look up the primary key that the encryption key belongs to
    let listing = String(decoding: runGPG(["--batch", "--quiet", "--with-colons", "--list-secret-keys", keyIDs[0]], input: []),
                         as: UTF8.self)
    let records = listing.split(separator: "\n").map { $0.split(separator: ":", omittingEmptySubsequences: false) }
    guard records.filter({ $0[0] == "sec" }).count == 1,
          let fingerprint = records.first(where: { $0[0] == "fpr" }), fingerprint.count > 9 else {
        fail("could not determine your default GPG key")
    }
    return String(fingerprint[9])
}

/// Encrypt data to the user's own key and sign it with the same key. Takes the
/// bytes and returns one binary OpenPGP message with the signature inside.
func gpgSeal(_ contents: [UInt8]) -> [UInt8] {
    let sealed = runGPG(["--batch", "--quiet", "--encrypt", "--default-recipient-self",
                         "--sign", "--local-user", ownKeyFingerprint()], input: contents)
    guard !sealed.isEmpty else { fail("gpg produced no output") }
    return sealed
}

/// Decrypt a message made by gpgSeal and verify that the user's own key signed
/// it. Takes the message; returns its contents and when it was signed. gpg
/// exits successfully for unsigned data and for any key in the keyring, so the
/// signer is checked here, from gpg's machine-readable status lines. They get
/// stderr to themselves (no log messages), so nothing in the file can fake one.
func gpgOpenSealed(_ sealed: [UInt8]) -> (contents: [UInt8], signedAt: Date) {
    let ownKey = ownKeyFingerprint()
    let statusPipe = Pipe()
    let contents = runGPG(["--batch", "--quiet", "--logger-file", "/dev/null", "--status-fd", "2", "--decrypt"],
                          input: sealed, stderrPipe: statusPipe)
    let status = String(decoding: statusPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        .split(separator: "\n").map { $0.split(separator: " ") }.filter { $0.count > 1 && $0[0] == "[GNUPG:]" }

    // Require exactly one encrypted message holding one signed text. GOODSIG is
    // absent if the signature is bad or the key is unknown, expired, or revoked.
    for keyword in ["DECRYPTION_OKAY", "PLAINTEXT", "GOODSIG", "VALIDSIG"] {
        guard status.filter({ $0[1] == keyword }).count == 1 else {
            fail("refused: the file does not have one valid signature by your key")
        }
    }

    // VALIDSIG's fields: fingerprint, date, timestamp, ..., primary key fingerprint
    guard let signature = status.first(where: { $0[1] == "VALIDSIG" }), signature.count > 11,
          let timestamp = TimeInterval(signature[4]) else { fail("could not read the signature's details") }
    guard signature[11] == ownKey else {
        fail("refused: signed by key \(signature[11]), not by your default GPG key \(ownKey)")
    }
    return (contents, Date(timeIntervalSince1970: timestamp))
}
