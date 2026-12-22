import CryptoKit
import Foundation

enum MemoryFolder {
    static let builtIn = ["Personality", "Plans", "Schedule", "Notes"]

    enum Request: Equatable {
        case open(String)
        case save(String, String)
    }

    static func name(_ input: String) -> String? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"(?i)^my\s+|\s+folder$"#, with: "", options: .regularExpression)
        if let standard = builtIn.first(where: { $0.caseInsensitiveCompare(value) == .orderedSame }) { return standard }
        let prefix = value.range(of: #"(?i)^(?:plans\s*/\s*|(?:the\s+)?plan\s+|plans\s+for\s+)"#, options: .regularExpression)
        let label = (prefix.map { String(value[$0.upperBound...]) } ?? value).trimmingCharacters(in: .whitespaces)
        guard !label.isEmpty, label.utf16.count <= 70,
              label.rangeOfCharacter(from: .controlCharacters.union(CharacterSet(charactersIn: "/\\:"))) == nil else { return nil }
        return prefix == nil ? label : "Plans/" + label
    }

    static func request(_ words: String) -> Request? {
        let text = DeskCommand.withoutGreeting(words)
        if let prefix = text.range(of: #"(?i)^(?:(?:remember|save|file)(?: this)? (?:in|under)|add to)\s+"#,
                                   options: .regularExpression),
           let separator = text[prefix.upperBound...].firstIndex(of: ":"),
           let folder = name(String(text[prefix.upperBound..<separator])) {
            let note = text[text.index(after: separator)...].trimmingCharacters(in: .whitespacesAndNewlines)
            let planOnly = text[prefix].lowercased().hasPrefix("add to")
            if !note.isEmpty && (!planOnly || folder == "Plans" || folder.hasPrefix("Plans/")) {
                return .save(folder, note)
            }
        }
        let personal = text.replacingOccurrences(of: #"(?i)^remember that\s+"#, with: "", options: .regularExpression)
        if personal.range(of: #"(?i)^(?:i (?:prefer|dislike|work best|study best)\b|my (?:name|preferred name) is\b)"#,
                          options: .regularExpression) != nil,
           !personal.hasSuffix("?") {
            return .save("Personality", personal)
        }
        let bare = text.trimmingCharacters(in: CharacterSet(charactersIn: ".!?।"))
        if let prefix = bare.range(of: #"(?i)^(?:open|show)(?: me)?\s+(?:my\s+)?"#, options: .regularExpression) {
            let target = String(bare[prefix.upperBound...])
            if target.range(of: #"(?i)^(?:personality|plans(?:\s*/.+)?|plan .+|schedule)(?: folder)?$|\s+folder$"#,
                            options: .regularExpression) != nil, let folder = name(target) {
                return .open(folder)
            }
        }
        return nil
    }

    static func includes(_ folder: String, note: VoiceNote) -> Bool {
        let actual = note.folder ?? "Notes"
        return (folder == "Plans" && actual.lowercased().hasPrefix("plans/")) ||
            actual.caseInsensitiveCompare(folder) == .orderedSame
    }

    static func folders(in notes: [VoiceNote]) -> [String] {
        var seen = Set(builtIn.map { $0.lowercased() })
        return builtIn + notes.compactMap(\.folder).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .filter { seen.insert($0.lowercased()).inserted }
    }

    static func title(_ folder: String) -> String { folder.replacingOccurrences(of: "/", with: " / ") }
}

struct VoiceNote: Codable, Equatable {
    let id: String
    let text: String
    let updatedAt: Int64
    var deleted: Bool? = nil
    var folder: String? = nil

    init(_ text: String, at time: Int64 = Int64(Date().timeIntervalSince1970 * 1000), folder: String? = nil) {
        self.id = UUID().uuidString.lowercased()
        self.text = text
        self.updatedAt = time
        self.folder = folder
    }

    static func merge(_ first: [Self], _ second: [Self]) -> [Self] {
        var notes: [String: Self] = [:]
        for note in first + second {
            if let previous = notes[note.id] {
                if previous.updatedAt > note.updatedAt { continue }
                if previous.updatedAt == note.updatedAt {
                    if previous.deleted == true, note.deleted != true { continue }
                    if (previous.deleted == true) == (note.deleted == true) {
                        if previous.text != note.text {
                            if !previous.text.utf16.lexicographicallyPrecedes(note.text.utf16) { continue }
                        } else if !(previous.folder ?? "").utf16.lexicographicallyPrecedes((note.folder ?? "").utf16) {
                            continue
                        }
                    }
                }
            }
            notes[note.id] = note
        }
        return notes.values.sorted {
            $0.updatedAt == $1.updatedAt ? $0.id < $1.id : $0.updatedAt > $1.updatedAt
        }
    }
}

enum VoiceNotes {
    private static let queue = DispatchQueue(label: "app.opportunitydesk.voice-notes")
    private static let maximumBytes = 4 * 1024 * 1024

    struct Result {
        var entries: [VoiceNote]
        var notes: [String] { entries.map(\.text) }
        var saved: Bool
        var synced: Bool
    }

    static func update(folder: URL?, device: String, adding text: String? = nil, filing destination: String? = nil) async -> Result {
        await withCheckedContinuation { continuation in
            queue.async {
                let base = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                        appropriateFor: nil, create: true)
                let directory = base?.appendingPathComponent("Opportunity Desk", isDirectory: true)
                continuation.resume(returning: load(directory: directory, folder: folder, device: device, adding: text, filing: destination))
            }
        }
    }

    static func load(directory: URL?, folder: URL?, device: String, adding text: String?, filing destination: String? = nil) -> Result {
        var owned: [VoiceNote] = []
        var shared: [VoiceNote] = []
        var saved = text == nil
        var synced = false
        do {
            guard let directory else { throw CocoaError(.fileNoSuchFile) }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let local = directory.appendingPathComponent("voice-notes.json")
            if FileManager.default.fileExists(atPath: local.path) {
                let data = try readBytes(local)
                if let legacy = try? JSONDecoder().decode([String].self, from: data) {
                    owned = legacy.enumerated().map { VoiceNote($0.element, at: Int64($0.offset)) }
                    try write(owned, to: local)
                } else {
                    owned = try decode(data)
                }
            }
            if let text {
                // Keep both Android's UTF-16 limit and the Mac's previous 4,000-character limit.
                let shortened = String(decoding: String(text.prefix(4000)).utf16.prefix(16_000), as: UTF16.self)
                owned = VoiceNote.merge(owned, [VoiceNote(shortened, folder: destination)])
                try write(owned, to: local)
                saved = true
            }
            if let folder {
                let key = SHA256.hash(data: Data(folder.path.utf8)).map { String(format: "%02x", $0) }.joined()
                let cache = directory.appendingPathComponent("voice-notes-cache-" + key + ".json")
                shared = (try? decode(readBytes(cache))) ?? []
                let name = "opportunity-desk-notes-" + device + ".json"
                let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey])
                var complete = true
                for file in files where file.lastPathComponent != name && file.lastPathComponent.range(
                    of: #"^opportunity-desk-notes-[0-9a-fA-F-]{36}\.json$"#, options: .regularExpression) != nil {
                    do {
                        let regular = try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
                        guard regular else { continue }
                        shared = VoiceNote.merge(shared, try decode(readBytes(file)))
                    } catch { complete = false }
                }
                if !shared.isEmpty { try write(shared, to: cache) }
                let published = folder.appendingPathComponent(name)
                if !owned.isEmpty, (try? decode(readBytes(published))) != owned {
                    try write(owned, to: published)
                }
                synced = complete
            } else {
                synced = true
            }
        } catch {
            // Leave the existing local file and cache available for a later retry.
        }
        let notes = VoiceNote.merge(owned, shared).filter { $0.deleted != true }
        return Result(entries: notes, saved: saved, synced: synced)
    }

    private static func readBytes(_ url: URL) throws -> Data {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let bytes = try file.read(upToCount: maximumBytes + 1) ?? Data()
        guard bytes.count <= maximumBytes else { throw CocoaError(.fileReadTooLarge) }
        return bytes
    }

    private static func decode(_ bytes: Data) throws -> [VoiceNote] {
        let notes = try JSONDecoder().decode([VoiceNote].self, from: bytes)
        guard notes.allSatisfy({ UUID(uuidString: $0.id) != nil && $0.text.utf16.count <= 16_000 && $0.updatedAt >= 0 }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return notes
    }

    private static func write(_ notes: [VoiceNote], to url: URL) throws {
        let bytes = try JSONEncoder().encode(notes)
        guard bytes.count <= maximumBytes else { throw CocoaError(.fileWriteOutOfSpace) }
        try bytes.write(to: url, options: .atomic)
    }
}
