import CryptoKit
import Foundation
import Security

/// Encrypts what the history writes to disk, with AES-GCM: database rows, images and formatting.
struct HistoryCipher {
    /// Starts every encrypted file, to tell it from one written before encryption.
    private static let fileMagic = Data("DMAC\u{1}".utf8)

    let key: SymmetricKey

    /// `context` (a row id, a file name) is authenticated with the data: a sealed value
    /// copied over another one does not open.
    func seal(_ data: Data, context: String) throws -> Data {
        // Never nil with the default nonce.
        try AES.GCM.seal(data, using: key, authenticating: Data(context.utf8)).combined!
    }

    func open(_ sealed: Data, context: String) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: sealed), using: key, authenticating: Data(context.utf8))
    }

    func write(_ data: Data, to url: URL) throws {
        let sealed = Self.fileMagic + (try seal(data, context: url.lastPathComponent))
        try sealed.write(to: url, options: .atomic)
    }

    func read(_ url: URL) throws -> Data {
        let data = try Data(contentsOf: url)
        guard data.starts(with: Self.fileMagic) else { throw CocoaError(.fileReadCorruptFile) }
        return try open(data.dropFirst(Self.fileMagic.count), context: url.lastPathComponent)
    }

    /// Replaces a file written before encryption by its sealed version; an encrypted one is left alone.
    func encryptInPlace(_ url: URL) throws {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard !data.starts(with: Self.fileMagic) else { return }
        try write(data, to: url)
    }
}

/// Where the key of the history comes from. The app and `dittomac` share one item of the login
/// keychain; macOS asks the user before letting `dittomac` read what the app created.
nonisolated struct HistoryKeySource {
    struct Failure: Error, CustomStringConvertible {
        let status: OSStatus

        var description: String {
            let message = SecCopyErrorMessageString(status, nil) as String? ?? "unknown error"
            return "keychain: \(message) (\(status))"
        }
    }

    /// Nil when there is no key yet; throws when there may be one that cannot be read.
    var read: () throws -> SymmetricKey?
    /// Makes and stores a key.
    var create: () throws -> SymmetricKey

    /// A key that lives as long as the process, for tests.
    static func fixed(_ key: SymmetricKey = SymmetricKey(size: .bits256)) -> HistoryKeySource {
        HistoryKeySource(read: { key }, create: { key })
    }

    static let keychain: HistoryKeySource = {
        let item: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "dev.terry.DittoMac",
            kSecAttrAccount: "history-key",
        ]
        @Sendable func read() throws -> SymmetricKey? {
            var query = item
            query[kSecReturnData] = true
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            if status == errSecItemNotFound { return nil }
            guard status == errSecSuccess, let data = result as? Data else { throw Failure(status: status) }
            guard data.count == SymmetricKeySize.bits256.bitCount / 8 else { throw Failure(status: errSecDecode) }
            return SymmetricKey(data: data)
        }
        return HistoryKeySource(read: read, create: {
            let key = SymmetricKey(size: .bits256)
            var attributes = item
            attributes[kSecAttrLabel] = "Ditto Mac — clé de l’historique"
            attributes[kSecValueData] = key.withUnsafeBytes { Data($0) }
            let status = SecItemAdd(attributes as CFDictionary, nil)
            // Another instance got there first: its key is the one to use.
            if status == errSecDuplicateItem, let existing = try read() { return existing }
            guard status == errSecSuccess else { throw Failure(status: status) }
            return key
        })
    }()
}
