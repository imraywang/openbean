// SPDX-License-Identifier: Apache-2.0

@testable import OpenBeanVoice
import XCTest

/// 识别和声纹测试的共用件：本机模型目录，系统 TTS 现场合成 16 kHz 语音
enum TTS {
    static let models = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("openbean/models")

    /// 每次合成写一个新的临时文件：--parallel 时几个测试进程同时合成，共用文件名会把两句话混在一起
    static func say(_ voice: String, _ text: String) throws -> [Float] {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ob-tts-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        p.arguments = ["-v", voice, "--data-format=LEF32@16000", "-o", url.path, text]
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw XCTSkip("没有语音 \(voice)") }
        return try AudioFile16k.samples(url)
    }
}
