// SPDX-License-Identifier: Apache-2.0

import CryptoKit
@testable import OpenBeanKit
import XCTest

final class BindingTests: XCTestCase {
    private let account = String(repeating: "ab", count: 20)

    func testAuthPayloadLayoutAndRoundTrip() throws {
        let c = BindingCredentials(accountId: account, key: (0..<32).map { UInt8($0) })
        let nonce = (0..<16).map { UInt8(0xA0 + $0) }
        let p = try Binding.authPayload(c, timestamp: 0x6B13_30C7, nonce: nonce)
        XCTAssertEqual(p.count, 62)
        XCTAssertEqual(p[0], 0x2C)
        XCTAssertEqual(p[45], 0x10)
        XCTAssertEqual(Array(p[46...]), nonce)
        // CTR 是对称的：用同一把密钥、同一个 nonce 再过一遍就是明文
        let plain = try AESCTR.apply(key: c.key, iv: nonce, data: Array(p[1..<45]))
        XCTAssertEqual(Array(plain[..<40]), Array(account.utf8))
        XCTAssertEqual(Array(plain[40...]), [0xC7, 0x30, 0x13, 0x6B])
    }

    func testBindPayloadAndConfirm() throws {
        let host = P256.KeyAgreement.PrivateKey(), device = P256.KeyAgreement.PrivateKey()
        let pub = Array(host.publicKey.x963Representation)
        let p = Binding.bindPayload(accountId: account, timestamp: 1, publicKey: pub)
        XCTAssertEqual(p.count, 112)
        XCTAssertEqual(Array(p[..<2]), [0x01, 40])
        XCTAssertEqual(Array(p[42..<47]), [1, 0, 0, 0, 0x41])
        XCTAssertEqual(Array(p[47...]), pub)

        let shared = try device.sharedSecretFromKeyAgreement(with: host.publicKey).withUnsafeBytes { Array($0) }
        let confirm: [UInt8] = [0x01, 0x41] + Array(device.publicKey.x963Representation) + [0x20] + shared
        let c = try XCTUnwrap(Binding.parseBindConfirm(confirm))
        XCTAssertEqual(c.shared, shared)
        let mine = try host.sharedSecretFromKeyAgreement(with: P256.KeyAgreement.PublicKey(x963Representation: c.devicePublicKey))
            .withUnsafeBytes { Array($0) }
        XCTAssertEqual(mine, shared)
        XCTAssertEqual(Binding.deriveKey(shared: shared).count, 32)
        XCTAssertNil(Binding.parseBindConfirm(Array(confirm.dropLast())))
    }

    func testAuthResultCodes() {
        XCTAssertEqual(Binding.AuthResult(code: 0x00), .ok)
        XCTAssertEqual(Binding.AuthResult(code: 0xFF), .rejected)
        XCTAssertEqual(Binding.AuthResult(code: 0xFD), .noKeyOnDevice)
        XCTAssertEqual(Binding.AuthResult(code: 0xFE), .other(0xFE))
    }

    func testCredentialsFileRoundTripAndNoOverwrite() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("openbean-binding-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("d3200-auth.json")
        XCTAssertNil(BindingCredentials.load(from: url))
        let c = BindingCredentials(accountId: account, key: (0..<32).map { UInt8(255 - $0) })
        try c.save(to: url)
        XCTAssertEqual(BindingCredentials.load(from: url), c)
        let perms = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        XCTAssertEqual(perms, 0o600)
        XCTAssertThrowsError(try c.save(to: url))
        try Data(#"{"accountId":"x","bindingKeyHex":"zz"}"#.utf8).write(to: url)
        XCTAssertNil(BindingCredentials.load(from: url))
    }

    /// 固件 03.68 的 1A/0E：条数、每条 8 字节（文件号、时长毫秒）、最后 8 个字节
    func testFileListWithoutEndTime() {
        let payload: [UInt8] = [0x01, 0x00, 0xC7, 0x30, 0x13, 0x6B, 0x60, 0x31, 0x00, 0x00] + [UInt8](repeating: 0, count: 8)
        let page = FileListPage(payload: payload, withEndTime: false)
        XCTAssertEqual(page.declaredCount, 1)
        XCTAssertEqual(page.files.map(\.id), [1_796_419_783])
        XCTAssertEqual(page.files.first?.durationMs, 12640)
        XCTAssertEqual(Array(Cmd.listFiles(page: 0, withEndTime: false)[5...6]), [0x1A, 0x0E])
        XCTAssertEqual(Array(Cmd.listFiles(page: 0)[5...6]), [0x1B, 0x0E])
    }
}
