// Storage of encrypted records in the file-based login keychain.
//
// Each token is one generic-password item: service "gtok:<namespace>",
// account "<VAR>", data "gtok1:" followed by the OpenPGP ciphertext. No
// data-protection flag is set, so items live in the login keychain, and no
// access object is passed, so each item's default ACL trusts the gtok binary
// that created it.

import Foundation
import Security

// checks.sh builds a variant with GTOK_CHECK_STORE defined, whose items are
// separate from real ones, to test --export and --import (which cover them all)
#if GTOK_CHECK_STORE
let servicePrefix = "gtok-check-store:"
#else
let servicePrefix = "gtok:"
#endif
let recordPrefix = Array("gtok1:".utf8)

/// One stored token's metadata (never its value).
struct Entry {
    let namespace: String
    let variable: String
    let created: Date?
}

/// Turn a Security framework status code into a readable message. Takes an
/// OSStatus and returns Apple's description of it with the number.
func describe(_ status: OSStatus) -> String {
    let text = SecCopyErrorMessageString(status, nil) as String?
    return "\(text ?? "unknown error") (\(status))"
}

/// Build the query identifying one item. Takes the namespace and variable and
/// returns a generic-password query for service "gtok:<namespace>".
func itemQuery(namespace: String, variable: String) -> [String: Any] {
    return [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: servicePrefix + namespace,
        kSecAttrAccount as String: variable,
    ]
}

/// Check whether a token exists. Takes the namespace and variable and returns
/// true if an item exists. Reads attributes only, which never prompts.
func keychainExists(namespace: String, variable: String) -> Bool {
    var query = itemQuery(namespace: namespace, variable: variable)
    query[kSecReturnAttributes as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var result: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &result)
    switch status {
    case errSecSuccess: return true
    case errSecItemNotFound: return false
    default: fail("keychain lookup failed: \(describe(status))")
    }
}

/// Add a new item. Takes the namespace, variable, and record bytes (prefix
/// plus ciphertext); fails if the item exists or cannot be written.
func keychainAdd(namespace: String, variable: String, record: [UInt8]) {
    var query = itemQuery(namespace: namespace, variable: variable)
    query[kSecValueData as String] = Data(record)
    let status = SecItemAdd(query as CFDictionary, nil)
    guard status == errSecSuccess else { fail("keychain write failed: \(describe(status))") }
}

/// Replace an existing item's data, keeping its ACL. Takes the namespace,
/// variable, and new record bytes.
func keychainUpdate(namespace: String, variable: String, record: [UInt8]) {
    let changes = [kSecValueData as String: Data(record)]
    let status = SecItemUpdate(itemQuery(namespace: namespace, variable: variable) as CFDictionary, changes as CFDictionary)
    guard status == errSecSuccess else { fail("keychain update failed: \(describe(status))") }
}

/// Read one item's ciphertext. Takes the namespace and variable and returns
/// the ciphertext with the record prefix removed. macOS may prompt here if
/// this binary is not on the item's ACL (for example, after an upgrade).
func keychainLoadCiphertext(namespace: String, variable: String) -> [UInt8] {
    // Ask for exactly one item's data
    var query = itemQuery(namespace: namespace, variable: variable)
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var result: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &result)
    guard status == errSecSuccess, let data = result as? Data else {
        fail("keychain read failed for \(namespace)/\(variable): \(describe(status))")
    }

    // Check the format marker before anything reaches gpg
    let record = [UInt8](data)
    guard record.starts(with: recordPrefix) else { fail("\(namespace)/\(variable) is not a gtok1 record") }
    return Array(record.dropFirst(recordPrefix.count))
}

/// Move an item to another namespace by changing its service attribute in
/// place. Takes the source namespace, variable, and destination namespace.
/// The item's data and ACL are untouched, so nothing is decrypted.
func keychainRename(namespace: String, variable: String, to destination: String) {
    let changes = [kSecAttrService as String: servicePrefix + destination]
    let status = SecItemUpdate(itemQuery(namespace: namespace, variable: variable) as CFDictionary, changes as CFDictionary)
    guard status == errSecSuccess else { fail("keychain move failed: \(describe(status))") }
}

/// Delete one item. Takes the namespace and variable.
func keychainDelete(namespace: String, variable: String) {
    let status = SecItemDelete(itemQuery(namespace: namespace, variable: variable) as CFDictionary)
    guard status == errSecSuccess else { fail("keychain delete failed: \(describe(status))") }
}

/// List stored tokens' metadata. Takes an optional namespace to restrict to;
/// returns entries sorted by namespace then variable. Reads attributes only,
/// which never prompts and never touches token data.
func keychainEntries(namespace: String?) -> [Entry] {
    // Query attributes of all generic passwords, or only one namespace's
    var query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecReturnAttributes as String: true,
        kSecMatchLimit as String: kSecMatchLimitAll,
    ]
    if let namespace { query[kSecAttrService as String] = servicePrefix + namespace }
    var result: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &result)
    if status == errSecItemNotFound { return [] }
    guard status == errSecSuccess, let items = result as? [[String: Any]] else {
        fail("keychain listing failed: \(describe(status))")
    }

    // Keep only gtok items and convert them to entries
    let entries: [Entry] = items.compactMap { item in
        guard let service = item[kSecAttrService as String] as? String, service.hasPrefix(servicePrefix),
              let account = item[kSecAttrAccount as String] as? String else { return nil }
        return Entry(namespace: String(service.dropFirst(servicePrefix.count)), variable: account,
                     created: item[kSecAttrCreationDate as String] as? Date)
    }
    return entries.sorted { ($0.namespace, $0.variable) < ($1.namespace, $1.variable) }
}
