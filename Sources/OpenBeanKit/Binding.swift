// SPDX-License-Identifier: Apache-2.0

import CryptoKit
import Foundation
import Security

/// Binding-key authentication of the 03.5x / 03.6x firmware line (docs/PROTOCOL.md §8a).
///
/// On that firmware the recorder answers the file list, file transfer and time sync with a single `FF`
/// until the host proves, on every connection, that it holds the key agreed when the recorder was bound.
/// Firmware 04.82 does not ask for it.
public struct BindingCredentials: Equatable, Sendable {
    /// 40 ASCII characters; the official app sends a hex string. Chosen by the host at bind time.
    public let accountId: String
    /// 32 bytes: HKDF-SHA256 of the ECDH secret from the bind exchange.
    public let key: [UInt8]

    public init(accountId: String, key: [UInt8]) {
        self.accountId = accountId
        self.key = key
    }

    /// `~/Library/Application Support/openbean/d3200-auth.json`. One recorder has one binding,
    /// so the release and the development app share the file.
    public static var defaultURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("openbean/d3200-auth.json")
    }

    /// `{"accountId": "…", "bindingKeyHex": "…64 hex characters…"}`; nil when the file is missing or malformed.
    public static func load(from url: URL = defaultURL) -> BindingCredentials? {
        guard let d = try? Data(contentsOf: url),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let acc = j["accountId"] as? String, !acc.isEmpty, acc.utf8.count <= 250,
              let hex = j["bindingKeyHex"] as? String, hex.utf8.count == 64 else { return nil }
        var key: [UInt8] = []
        var i = hex.startIndex
        while i < hex.endIndex {
            let n = hex.index(i, offsetBy: 2)
            guard let b = UInt8(hex[i..<n], radix: 16) else { return nil }
            key.append(b)
            i = n
        }
        return BindingCredentials(accountId: acc, key: key)
    }

    /// Writes the file readable by the owner only. Refuses to replace an existing key: the old one is what the
    /// recorder accepts until it is bound again.
    public func save(to url: URL = defaultURL) throws {
        guard !FileManager.default.fileExists(atPath: url.path) else {
            throw LinkError.missing("\(url.path) already exists")
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let json = try JSONSerialization.data(withJSONObject: ["accountId": accountId, "bindingKeyHex": Binding.compactHex(key)])
        guard FileManager.default.createFile(atPath: url.path, contents: json, attributes: [.posixPermissions: 0o600]) else {
            throw LinkError.missing("could not write \(url.path)")
        }
    }
}

public enum Binding {
    /// Result byte of `0B/8B`.
    public enum AuthResult: Equatable, Sendable {
        case ok              // 00
        case rejected        // FF: wrong key, or the timestamp is too far from the recorder's clock
        case noKeyOnDevice   // FD: the recorder is not bound with a key
        case other(UInt8)    // FE and anything else

        public init(code: UInt8) {
            switch code {
            case 0x00: self = .ok
            case 0xFF: self = .rejected
            case 0xFD: self = .noKeyOnDevice
            default: self = .other(code)
            }
        }
    }

    static func compactHex(_ b: [UInt8]) -> String { b.map { String(format: "%02x", $0) }.joined() }

    public static func randomAccountId() -> String {
        var b = [UInt8](repeating: 0, count: 20)
        _ = SecRandomCopyBytes(kSecRandomDefault, b.count, &b)
        return compactHex(b)
    }

    /// `0B/87` key bind: `01 | len | accountId | timestamp u32 LE | 41 | P-256 public key (65, uncompressed)`.
    public static func bindPayload(accountId: String, timestamp: UInt32, publicKey: [UInt8]) -> [UInt8] {
        let id = Array(accountId.utf8)
        return [0x01, UInt8(id.count)] + id + u32le(timestamp) + [UInt8(publicKey.count)] + publicKey
    }

    /// `0B/88` payload: `01 | 41 | device public key (65) | 20 | ECDH secret (32)`.
    public static func parseBindConfirm(_ p: [UInt8]) -> (devicePublicKey: [UInt8], shared: [UInt8])? {
        guard p.count >= 100, p[1] == 0x41, p[67] == 0x20 else { return nil }
        return (Array(p[2..<67]), Array(p[68..<100]))
    }

    /// Same HKDF parameters as the session key of `2E/01`.
    public static func deriveKey(shared: [UInt8]) -> [UInt8] {
        SessionCrypto.hkdf(shared, salt: [1, 2, 3], info: [1, 2, 3], length: 32)
    }

    /// `0B/8B`: `len | AES-256-CTR(key, nonce, accountId ‖ timestamp u32 LE) | 10 | nonce (16)`;
    /// 62 bytes for a 40-character account id.
    public static func authPayload(_ c: BindingCredentials, timestamp: UInt32, nonce: [UInt8]) throws -> [UInt8] {
        let ct = try AESCTR.apply(key: c.key, iv: nonce, data: Array(c.accountId.utf8) + u32le(timestamp))
        return [UInt8(ct.count)] + ct + [UInt8(nonce.count)] + nonce
    }
}

extension D3200Session {
    /// Sends `0B/8B` when a credentials file exists; a no-op otherwise (firmware 04.82 needs none).
    /// Needed once per connection. Leaves the outcome in `authResult`.
    @discardableResult
    public func authenticateIfConfigured(credentials: BindingCredentials? = BindingCredentials.load()) async -> Binding.AuthResult? {
        authResult = nil
        guard let c = credentials else { return nil }
        var nonce = [UInt8](repeating: 0, count: 16)
        guard SecRandomCopyBytes(kSecRandomDefault, nonce.count, &nonce) == errSecSuccess,
              let payload = try? Binding.authPayload(c, timestamp: UInt32(Date().timeIntervalSince1970), nonce: nonce),
              let r = try? await link.request(Frame.encode(type: 0x0B, id: 0x8B, payload: payload), label: "0B/8B", match: {
                  $0.type == 0x0B && $0.id == 0x8B
              }), let code = r.payload.first else { return nil }
        authResult = Binding.AuthResult(code: code)
        return authResult
    }

    /// Binds an **unbound** recorder to this host and returns the credentials (firmware 03.5x / 03.6x).
    ///
    /// The recorder acknowledges `0B/87` at once, then waits for a press of the case button before it sends
    /// `0B/88`, so `timeout` has to leave time for that. A recorder bound to the vendor app refuses; unbinding it
    /// there erases its recordings. Binding it to the vendor app again later invalidates the key returned here.
    public func bind(accountId: String = Binding.randomAccountId(), timeout: Double = 60) async throws -> BindingCredentials {
        let priv = P256.KeyAgreement.PrivateKey()
        let payload = Binding.bindPayload(accountId: accountId, timestamp: UInt32(Date().timeIntervalSince1970),
                                          publicKey: Array(priv.publicKey.x963Representation))
        let r = try await link.request(Frame.encode(type: 0x0B, id: 0x87, payload: payload), timeout: timeout, label: "0B/87 → 0B/88") {
            $0.type == 0x0B && ($0.id == 0x88 || ($0.id == 0x87 && !$0.isSuccess))
        }
        guard r.id == 0x88, let c = Binding.parseBindConfirm(Array(r.payload)) else {
            throw LinkError.missing("0B/88 (bind refused or unexpected reply: \(r))")
        }
        let peer = try P256.KeyAgreement.PublicKey(x963Representation: c.devicePublicKey)
        let mine = try priv.sharedSecretFromKeyAgreement(with: peer).withUnsafeBytes { Array($0) }
        guard mine == c.shared else { throw LinkError.missing("matching ECDH secret in 0B/88") }
        return BindingCredentials(accountId: accountId, key: Binding.deriveKey(shared: c.shared))
    }
}
