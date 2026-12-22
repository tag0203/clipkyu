import ClipkyuCore
import CryptoKit
import Foundation
import Security

struct HistoryEncryption: HistoryCipher {
    private static let header = Data("Clipkyu.history.v1\0".utf8)
    let key: SymmetricKey

    func seal(_ data: Data) throws -> Data {
        let box = try AES.GCM.seal(data, using: key, authenticating: Self.header)
        guard let bytes = box.combined else { throw CryptoKitError.incorrectParameterSize }
        return Self.header + bytes
    }

    func open(_ data: Data) throws -> Data {
        guard data.starts(with: Self.header) else { throw CryptoKitError.authenticationFailure }
        let box = try AES.GCM.SealedBox(combined: data.dropFirst(Self.header.count))
        return try AES.GCM.open(box, using: key, authenticating: Self.header)
    }
}

enum HistoryKey {
    private enum Failure: Error { case unavailable, invalidKey, status(OSStatus) }

    static let publicBundleIdentifier = "app.clipkyu.Clipkyu.public"
    static var isPublicDistribution: Bool { Bundle.main.bundleIdentifier == publicBundleIdentifier }

    static var historyDirectory: URL {
        let directory = ClipboardFileStore.defaultDirectory
        guard isPublicDistribution else { return directory }
        return directory.deletingLastPathComponent().appendingPathComponent("Clipkyu Public", isDirectory: true)
    }

    static func cipher(allowCreation: Bool) throws -> HistoryEncryption {
        if isPublicDistribution { return try publicCipher(allowCreation: allowCreation) }
        // Never grant an ad-hoc build access to the installed app's login keychain item.
        var code: SecCode?
        var requirement: SecRequirement?
        let rule = "anchor apple generic and identifier \"app.clipkyu.Clipkyu\""
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess,
              let requirement, SecCodeCheckValidity(code, [], requirement) == errSecSuccess
        else { throw Failure.unavailable }

        let profiled = FileManager.default.fileExists(atPath: Bundle.main.bundleURL
                .appendingPathComponent("Contents/embedded.provisionprofile").path)
        return try load(profiled: profiled, allowCreation: allowCreation)
    }

    /// The public bundle uses its own local keychain item with the system's default
    /// creator access control. Never read the development key or reset an existing key.
    static func publicCipher(allowCreation: Bool, keychain supplied: SecKeychain? = nil) throws -> HistoryEncryption {
        var defaultKeychain = supplied
        if defaultKeychain == nil {
            let status = SecKeychainCopyDefault(&defaultKeychain)
            guard status == errSecSuccess else { throw Failure.status(status) }
        }
        guard let keychain = defaultKeychain else { throw Failure.unavailable }
        let item: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: publicBundleIdentifier + ".history.v1",
            kSecAttrAccount: "local",
        ]
        func read() throws -> Data? {
            var query = item
            query[kSecMatchSearchList] = [keychain]
            query[kSecReturnData] = true
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            if status == errSecItemNotFound { return nil }
            guard status == errSecSuccess else { throw Failure.status(status) }
            guard let data = result as? Data else { throw Failure.invalidKey }
            return data
        }

        if let bytes = try read() {
            guard bytes.count == 32 else { throw Failure.invalidKey }
            return HistoryEncryption(key: SymmetricKey(data: bytes))
        }
        guard allowCreation else { throw Failure.status(errSecItemNotFound) }
        let key = SymmetricKey(size: .bits256)
        var add = item
        add[kSecUseKeychain] = keychain
        add[kSecValueData] = key.withUnsafeBytes { Data($0) }
        let status = SecItemAdd(add as CFDictionary, nil)
        if status == errSecDuplicateItem {
            guard let bytes = try read(), bytes.count == 32 else { throw Failure.invalidKey }
            return HistoryEncryption(key: SymmetricKey(data: bytes))
        }
        guard status == errSecSuccess else { throw Failure.status(status) }
        return HistoryEncryption(key: key)
    }

    private static func load(profiled: Bool, allowCreation: Bool) throws -> HistoryEncryption {
        var query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "app.clipkyu.Clipkyu.history.v1",
            kSecAttrAccount: profiled ? "device" : "enclave",
        ]
        if profiled {
            query[kSecUseDataProtectionKeychain] = true
            query[kSecAttrSynchronizable] = false
        }
        var lookup = query
        lookup[kSecReturnData] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &result)
        let data: Data
        if status == errSecSuccess, let saved = result as? Data {
            data = saved
        } else if status == errSecItemNotFound && allowCreation {
            if profiled {
                data = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
                query[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            } else {
                data = try JSONEncoder().encode(DeviceKey())
            }
            query[kSecValueData] = data
            let added = SecItemAdd(query as CFDictionary, nil)
            guard added == errSecSuccess else { throw Failure.status(added) }
        } else {
            throw Failure.status(status)
        }

        if profiled {
            guard data.count == 32 else { throw Failure.invalidKey }
            return HistoryEncryption(key: SymmetricKey(data: data))
        }
        return try HistoryEncryption(key: JSONDecoder().decode(DeviceKey.self, from: data).derive())
    }

    // Unprofiled development builds use the login keychain's code-signing ACL.
    // Only the device-bound Secure Enclave representation and a public key are stored.
    private struct DeviceKey: Codable {
        let enclave: Data
        let peer: Data

        init() throws {
            guard let access = SecAccessControlCreateWithFlags(nil,
                kSecAttrAccessibleWhenUnlockedThisDeviceOnly, .privateKeyUsage, nil)
            else { throw Failure.unavailable }
            enclave = try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: access).dataRepresentation
            peer = P256.KeyAgreement.PrivateKey().publicKey.x963Representation
        }

        func derive() throws -> SymmetricKey {
            let device = try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: enclave)
            let publicKey = try P256.KeyAgreement.PublicKey(x963Representation: peer)
            let secret = try device.sharedSecretFromKeyAgreement(with: publicKey)
            return secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: peer,
                sharedInfo: Data("app.clipkyu.Clipkyu.history.v1".utf8), outputByteCount: 32)
        }
    }
}
