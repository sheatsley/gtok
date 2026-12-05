// Hidden token entry from the controlling terminal.

import AppKit
import Darwin

let maxTokenBytes = 8192

// True once a token prompt has been shown and until the clipboard is cleared.
// fail() checks it, so the clipboard is cleared on every exit after a prompt.
var clipboardPending = false

/// Clear the general pasteboard, in case a token was pasted. Takes nothing.
/// This only writes to the pasteboard; it never reads it.
func clearClipboard() {
    NSPasteboard.general.clearContents()
    clipboardPending = false
}

/// Read one line from the controlling terminal with echo turned off. Takes the
/// prompt to show and returns the bytes entered, without the newline.
/// RPP_REQUIRE_TTY makes this fail instead of falling back to stdin, so piped
/// or redirected input is impossible.
func readHidden(prompt: String) -> [UInt8] {
    // Read into a fixed buffer from /dev/tty with echo disabled
    var buffer = [CChar](repeating: 0, count: maxTokenBytes + 2)
    clipboardPending = true
    guard readpassphrase(prompt, &buffer, buffer.count, RPP_REQUIRE_TTY) != nil else {
        fail("a terminal is required to enter a token")
    }

    // Copy the typed bytes out and wipe the C buffer
    let length = strlen(buffer)
    let bytes = buffer[0..<length].map { UInt8(bitPattern: $0) }
    wipe(&buffer)

    // Reject empty input and input that may have been silently truncated
    guard !bytes.isEmpty else { fail("empty token") }
    guard bytes.count <= maxTokenBytes else { fail("token longer than \(maxTokenBytes) bytes") }
    return bytes
}

/// Read a token twice and require both entries to match, allowing three
/// attempts, then clear the clipboard. Takes the label shown in the prompt
/// (e.g. "github/GITHUB_TOKEN") and returns the token's bytes. The clipboard
/// is left alone between attempts so a pasted token can be pasted again.
func readConfirmedToken(label: String) -> [UInt8] {
    for attempt in 1...3 {
        // Read both entries and keep the token only if they match
        var first = readHidden(prompt: "\(label): ")
        var second = readHidden(prompt: "\(label) (again): ")
        let matched = first == second
        let token = matched ? first : []
        wipe(&first)
        wipe(&second)
        if matched {
            clearClipboard()
            return token
        }
        note("entries did not match\(attempt < 3 ? ", try again" : "")")
    }
    fail("entries did not match")
}
