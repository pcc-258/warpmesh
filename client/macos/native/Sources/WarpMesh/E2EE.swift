import Foundation
import CryptoKit

/// Ephemeral X25519 + AES-256-GCM payload encryption for relayed sessions.
/// The relay sees only public keys, nonces and ciphertext envelopes.
final class E2EE {
    let publicKey: String
    private let symmetric: SymmetricKey

    init?(devicePublicKeyBase64: String) {
        guard let peerData = Data(base64Encoded: devicePublicKeyBase64), peerData.count == 32,
              let peerKey = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: peerData) else { return nil }
        let privateKey = Curve25519.KeyAgreement.PrivateKey()
        guard let shared = try? privateKey.sharedSecretFromKeyAgreement(with: peerKey) else { return nil }
        symmetric = shared.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: Data("warpmesh-e2ee-v1".utf8),
            sharedInfo: Data("warpmesh-payload-aes256gcm".utf8),
            outputByteCount: 32
        )
        publicKey = privateKey.publicKey.rawRepresentation.base64EncodedString()
    }

    func encrypt(_ plaintext: Data) -> String? {
        guard let sealed = try? AES.GCM.seal(plaintext, using: symmetric),
              let combined = sealed.combined else { return nil }
        return combined.base64EncodedString()
    }

    func encryptData(_ plaintext: Data) -> Data? {
        guard let sealed = try? AES.GCM.seal(plaintext, using: symmetric) else { return nil }
        return sealed.combined
    }

    func decrypt(data: Data) -> Data? {
        guard let box = try? AES.GCM.SealedBox(combined: data),
              let plain = try? AES.GCM.open(box, using: symmetric) else { return nil }
        return plain
    }

    func decrypt(base64: String) -> Data? {
        guard let data = Data(base64Encoded: base64),
              let box = try? AES.GCM.SealedBox(combined: data),
              let plain = try? AES.GCM.open(box, using: symmetric) else { return nil }
        return plain
    }

    /// Builds the fields for a client->node message. If encryption is available
    /// the payload is sealed; otherwise plaintext is sent for compatibility.
    func payloadFields(_ plaintext: String) -> [String: Any] {
        var fields: [String: Any] = ["e2eePub": publicKey]
        if let enc = encrypt(Data(plaintext.utf8)) {
            fields["data"] = enc
            fields["encrypted"] = true
        } else {
            fields["data"] = plaintext
        }
        return fields
    }

    func open(_ obj: [String: Any]) -> Data? {
        guard let raw = obj["data"] as? String else { return nil }
        if (obj["encrypted"] as? Bool) == true {
            return decrypt(base64: raw)
        }
        return Data(base64Encoded: raw)
    }
}

func openSessionData(_ e2ee: E2EE?, _ obj: [String: Any]) -> Data? {
    if let data = e2ee?.open(obj) { return data }
    if (obj["encrypted"] as? Bool) == true { return nil }
    if let raw = obj["data"] as? String { return Data(base64Encoded: raw) }
    return nil
}
