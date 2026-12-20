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

    static func cipher(allowCreation: Bool) throws -> HistoryEncryption {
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
