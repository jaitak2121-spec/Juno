import AVFoundation
import CryptoKit
import Foundation

final class VoiceCapture: @unchecked Sendable {
    let sampleRate: Int
    private let lock = NSLock()
    private var data = Data()

    init(rate: Double) { sampleRate = Int(rate) }

    func append(_ buffer: AVAudioPCMBuffer) {
        guard let input = buffer.floatChannelData?[0] else { return }
        lock.lock()
        defer { lock.unlock() }
        data.append(UnsafeBufferPointer(start: input, count: Int(buffer.frameLength)))
        let window = sampleRate * 12 * MemoryLayout<Float>.size
        // Compact in batches so a late command is retained without copying on every audio callback.
        if data.count > window * 2 { data = Data(data.suffix(window)) }
    }

    func samples() -> Data {
        lock.lock()
        defer { lock.unlock() }
        return Data(data.suffix(sampleRate * 12 * MemoryLayout<Float>.size))
    }
}

enum OwnerVoice {
    // ponytail: a fixed CAM++ score is a convenience filter. Device authentication protects sensitive actions.
    static let threshold = 0.53
    private static let manager = FileManager.default
    static var directory: URL {
        manager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Opportunity Desk/Voice", isDirectory: true)
    }
    private static var profileURL: URL { directory.appendingPathComponent("profile-v1.json") }
    private static var guestURL: URL { directory.appendingPathComponent("guest-profiles-v1.json") }
    private static var python: URL { directory.appendingPathComponent("runtime/bin/python") }
    private static var model: URL { directory.appendingPathComponent("model.onnx") }

    static var enabled: Bool { manager.fileExists(atPath: profileURL.path) }
    static var hasGuestProfiles: Bool { manager.fileExists(atPath: guestURL.path) }
    static var installed: Bool { manager.isExecutableFile(atPath: python.path) && manager.fileExists(atPath: model.path) }

    static func load() throws -> [[Double]] {
        try owner().embeddings
    }

    static func owner() throws -> Guest {
        let data = try Data(contentsOf: profileURL)
        if let profile = try? JSONDecoder().decode(Guest.self, from: data) { return profile }
        return Guest(name: "", embeddings: try JSONDecoder().decode([[Double]].self, from: data))
    }

    static func people() throws -> [Guest] {
        let others = try guests()
        return enabled ? [try owner()] + others : others
    }

    static func store(_ embeddings: [[Double]], name: String = "", face: [Double]? = nil) throws {
        try manager.createDirectory(at: directory, withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        let data = try JSONEncoder().encode(Guest(name: name, embeddings: embeddings, face: face))
        try data.write(to: profileURL, options: .atomic)
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: profileURL.path)
    }

    static func remove() throws { try manager.removeItem(at: profileURL) }

    struct Guest: Codable {
        let name: String
        let embeddings: [[Double]]
        var face: [Double]? = nil
    }

    static func recognizedName(voice: [Double], face: [Double], guests: [Guest]) -> String? {
        // Require a unique match for each modality and agreement on the same person.
        let voices = guests.indices.filter { matches(voice, profile: guests[$0].embeddings) }
        let faces = guests.indices.filter { score(face, guests[$0].face ?? []) >= 0.5 }
        guard voices.count == 1, voices == faces else { return nil }
        return guests[voices[0]].name
    }

    static func guests() throws -> [Guest] {
        guard hasGuestProfiles else { return [] }
        return try JSONDecoder().decode([Guest].self, from: Data(contentsOf: guestURL))
    }

    static func storeGuests(_ guests: [Guest]) throws {
        if guests.isEmpty {
            if hasGuestProfiles { try manager.removeItem(at: guestURL) }
            return
        }
        try manager.createDirectory(at: directory, withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(guests).write(to: guestURL, options: .atomic)
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: guestURL.path)
    }

    enum Speaker: Equatable { case owner, guest, unknown }

    static func identify(_ sample: [Double], owner: [[Double]], guests: [Guest]) -> Speaker {
        if guests.contains(where: { matches(sample, profile: $0.embeddings) }) { return .guest }
        return matches(sample, profile: owner) ? .owner : .unknown
    }

    enum EmbeddingFailure: Error {
        case insufficientSpeech, runtimeUnavailable
    }

    static func embedding(_ audio: VoiceCapture) -> Result<[Double], EmbeddingFailure> {
        let samples = audio.samples()
        guard samples.count >= audio.sampleRate * MemoryLayout<Float>.size * 3 / 5 else {
            return .failure(.insufficientSpeech)
        }
        guard installed, let helper = Bundle.main.url(forResource: "speaker_embedding", withExtension: "py") else {
            return .failure(.runtimeUnavailable)
        }
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        process.executableURL = python
        process.arguments = ["-I", helper.path, model.path, String(audio.sampleRate)]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            try input.fileHandleForWriting.write(contentsOf: samples)
            try input.fileHandleForWriting.close()
            let reply = try output.fileHandleForReading.readToEnd() ?? Data()
            process.waitUntilExit()
            if process.terminationStatus == 2 { return .failure(.insufficientSpeech) }
            guard process.terminationStatus == 0, reply.count <= 16_384 else { return .failure(.runtimeUnavailable) }
            let embedding = try JSONDecoder().decode([Double].self, from: reply)
            guard embedding.count == 192, score(embedding, embedding) > 0 else { return .failure(.runtimeUnavailable) }
            return .success(embedding)
        } catch {
            try? input.fileHandleForWriting.close()
            if process.isRunning { process.terminate() }
            return .failure(.runtimeUnavailable)
        }
    }

    static func score(_ left: [Double], _ right: [Double]) -> Double {
        guard !left.isEmpty, left.count == right.count else { return 0 }
        let norm = sqrt(left.reduce(0) { $0 + $1 * $1 } * right.reduce(0) { $0 + $1 * $1 })
        guard norm > 0 && norm.isFinite else { return 0 }
        return zip(left, right).reduce(0) { $0 + $1.0 * $1.1 } / norm
    }

    static func matches(_ sample: [Double], profile: [[Double]]) -> Bool {
        profile.count == 3 && profile.filter { score($0, sample) >= threshold }.count >= 2
    }
}

struct SharedProfile: Codable {
    static let field = "encryptedProfileV1"
    private static let modelID = "campplus-53cab20b"
    private let model: String
    let name: String
    let embeddings: [[Double]]

    init(name: String, embeddings: [[Double]]) {
        model = Self.modelID
        self.name = name
        self.embeddings = embeddings
    }

    func seal() throws -> (encoded: String, code: String) {
        try validate()
        let key = SymmetricKey(size: .bits128)
        let code = key.withUnsafeBytes { Data($0).base64EncodedString() }
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let box = try AES.GCM.seal(JSONEncoder().encode(self), using: key)
        guard let combined = box.combined else { throw CocoaError(.fileWriteUnknown) }
        return (combined.base64EncodedString(), code)
    }

    static func open(_ encoded: String, code: String) throws -> Self {
        let input = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard input.range(of: #"^[A-Za-z0-9_-]{22}$"#, options: .regularExpression) != nil,
              let key = Data(base64Encoded: input.replacingOccurrences(of: "-", with: "+")
                .replacingOccurrences(of: "_", with: "/") + "=="), key.count == 16,
              encoded.utf8.count <= 32_768, let data = Data(base64Encoded: encoded) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let payload = try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: SymmetricKey(data: key))
        let profile = try JSONDecoder().decode(Self.self, from: payload)
        try profile.validate()
        return profile
    }

    private func validate() throws {
        guard model == Self.modelID, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              name.utf16.count <= 60, embeddings.count == 3, embeddings.allSatisfy({ row in
                  guard row.count == 192 else { return false }
                  let norm = row.reduce(0.0) { sum, value in
                      let compatible = Double(Float(value))
                      return sum + compatible * compatible
                  }
                  return norm.isFinite && norm > 0
              }) else { throw CocoaError(.fileReadCorruptFile) }
    }
}
