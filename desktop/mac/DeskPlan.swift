import CryptoKit
import Foundation

struct DeskPlan: Decodable {
    struct Opportunity: Decodable {
        let title: String
        let state: String?
        let type: String?
        let deadline: String?
        let deadlineTime: String?
        let deadlineZone: String?
        let submission: String?
        let submissionTime: String?
        let submissionZone: String?
        let event: String?
        let eventTime: String?
        let eventZone: String?
        let completed: Int?
        let link: String?
        let resumeStep: String?
        let resumeLink: String?
    }

    struct Goal: Decodable {
        let title: String
        let week: String?
        let done: Bool?
        let resumeStep: String?
        let resumeLink: String?
    }

    struct Focus: Decodable {
        let title: String
        let step: String
        let start: Int64
        let end: Int64
        let doneAt: Int64?

        var interval: DateInterval? {
            guard start > 0, end > start else { return nil }
            return DateInterval(start: Date(timeIntervalSince1970: Double(start) / 1000),
                                end: Date(timeIntervalSince1970: Double(end) / 1000))
        }
    }

    struct Target: Decodable {
        let id: String
        let date: String
        let zone: String
        let minutes: Int
    }

    struct Session: Decodable {
        let endedAt: Int64?
        let seconds: Int?
        let completed: Bool?
    }

    let format: String
    let version: Int
    let opportunities: [Opportunity]?
    let goals: [Goal]?
    let sessions: [Session]?
    let focus: [Focus]?
    let targets: [Target]?
    let checklists: [String: [String]]?
    let workLists: [String: String]?
    let encryptedProfileV1: String?

    static func read(_ url: URL) throws -> Self {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let limit = 4 * 1024 * 1024
        guard let data = try file.read(upToCount: limit + 1), data.count <= limit else {
            throw CocoaError(.fileReadTooLarge)
        }
        let plan = try JSONDecoder().decode(Self.self, from: data)
        guard plan.format == "opportunity-desk", plan.version == 1 else { throw CocoaError(.fileReadCorruptFile) }
        return plan
    }

    var openFocus: [Focus] { (focus ?? []).filter { ($0.doneAt ?? 0) == 0 } }

    struct Project {
        let title: String
        let step: String
        let link: URL?
        var cutoff: Date? = nil
        var detail: String? = nil
        var workListSource: String? = nil

        var instruction: String { step.isEmpty ? title : "\(title) · \(step)" }
        var completionID: String {
            let identity = workListSource.map { ["work list", $0] } ?? ["plan step", title, step]
            let key = identity.map { "\($0.utf8.count):\($0)" }.joined()
            return SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        }
    }

    struct Workload {
        var ready: [Project] = []
        var review: [String] = []
        var milestones: [String] = []
        var references: [(name: String, url: URL)] = []

        var brief: String {
            guard let next = ready.first else { return "There are no ready tasks in your workload." }
            let following = ready.dropFirst().prefix(2).map(\.title)
            return "Start with \(next.instruction)." +
                (following.isEmpty ? "" : "\nNext up: " + following.joined(separator: ", ") + ".")
        }

        mutating func includeWorkLists(_ lists: [String], now: Date, calendar: Calendar, completed: Set<String> = []) {
            var seen = Set<String>()
            for raw in lists.joined(separator: "\n").split(whereSeparator: \.isNewline) {
                let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !line.isEmpty, seen.insert(line).inserted else { continue }
                let parts = line.components(separatedBy: " — ")
                let name = parts.count > 1 ? parts[0] : ""
                let body = parts.dropFirst().isEmpty ? line : parts.dropFirst().joined(separator: " — ")
                if body.range(of: #"(?i)^(?:official details|reference|source|link)\s*:"#,
                              options: .regularExpression) != nil ||
                    body.range(of: #"^https?://"#, options: .regularExpression) != nil {
                    if let range = body.range(of: #"https?://[^\s]+"#, options: .regularExpression),
                       let url = URL(string: String(body[range])), url.host != nil, url.user == nil, url.password == nil,
                       !references.contains(where: { $0.url == url }) {
                        references.append((name.isEmpty ? "Reference" : name, url))
                    }
                    continue
                }
                if body.range(of: #"(?i)^(?:(?:check|watch for) .{0,100}results\b|(?:demo day|final results)\b)"#,
                              options: .regularExpression) != nil {
                    milestones.append(line)
                    continue
                }
                let deadline = body.range(of: #"(?i)\s+by\s+(?=\d{1,2}\s+[A-Z]|[A-Z]{3,9}\s+\d{1,2}|\d{4}-)"#,
                                          options: .regularExpression)
                let action = (deadline.map { String(body[..<$0.lowerBound]) } ?? body)
                let cutoff = deadline.flatMap {
                    VoiceIntent.hackathonCutoff(String(body[$0.upperBound...]), spoken: false,
                                               now: now, localZone: calendar.timeZone)
                }
                let title = name.isEmpty ? action : name + " — " + action
                var step = ""
                if action.range(of: #"(?i)^submit\b"#, options: .regularExpression) != nil,
                   body.localizedCaseInsensitiveContains("PPT template") {
                    step = "Open the organizer’s PPT template and draft the slides."
                }
                // Keep the full source text accessible when splitting out a dated action.
                let task = Project(title: cutoff != nil ? title : line, step: step, link: nil,
                                   cutoff: cutoff, detail: cutoff != nil ? body : nil, workListSource: line)
                guard completed.isEmpty || !completed.contains(task.completionID) else { continue }
                if let cutoff, cutoff <= now {
                    review.append(title + " · cutoff passed")
                    continue
                }
                ready.append(task)
            }
            ready = ready.enumerated().sorted { first, second in
                let a = first.element.cutoff ?? .distantFuture
                let b = second.element.cutoff ?? .distantFuture
                return a == b ? first.offset < second.offset : a < b
            }.map(\.element)
        }
    }

    func workload(now: Date, calendar: Calendar) -> Workload {
        var workload = Workload()
        var candidates: [(project: Project, cutoff: Date?)] = []
        for item in opportunities ?? [] {
            guard item.state == "Committed" || item.state == "Considering" else { continue }
            if item.state == "Considering" {
                workload.review.append(item.title + " · considering")
                continue
            }
            let dates = [(item.deadline, item.deadlineTime, item.deadlineZone),
                         (item.submission, item.submissionTime, item.submissionZone),
                         (item.event, item.eventTime, item.eventZone)]
            let deadlines = dates.compactMap { day, time, zone -> Date? in
                guard let day, !day.isEmpty else { return nil }
                let parser = DateFormatter()
                parser.calendar = Calendar(identifier: .gregorian)
                parser.locale = Locale(identifier: "en_US_POSIX")
                parser.timeZone = zone.flatMap(TimeZone.init(identifier:)) ?? calendar.timeZone
                parser.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
                let clock = (nonempty(time) ?? "00:00").split(separator: ":").prefix(2).joined(separator: ":")
                return parser.date(from: day + "T" + clock + ":00")
            }
            let cutoff = deadlines.filter { $0 > now }.min()
            if cutoff == nil && !deadlines.isEmpty {
                workload.review.append(item.title + " · check cutoff")
                continue
            }
            let checklist = checklists?[item.type ?? "Other"] ?? []
            let index = item.completed ?? 0
            if !checklist.isEmpty && index >= checklist.count { continue }
            let next = nonempty(item.resumeStep) ?? (checklist.indices.contains(index) ? checklist[index] : "Review the prep checklist.")
            candidates.append((Project(title: item.title, step: next,
                                       link: projectLink(nonempty(item.resumeLink) ?? item.link), cutoff: cutoff), cutoff))
        }
        workload.ready = candidates.sorted {
            ($0.cutoff ?? .distantFuture) < ($1.cutoff ?? .distantFuture)
        }.map(\.project)
        workload.ready += (goals ?? []).filter { $0.done != true }.compactMap { goal in
            guard let step = nonempty(goal.resumeStep) ?? nonempty(goal.week) else { return nil }
            return Project(title: goal.title, step: step, link: projectLink(goal.resumeLink))
        }
        return workload
    }

    func project(named name: String, hackathon: Bool = false) -> Project? {
        let saved = (opportunities ?? []).filter { $0.state != "Passed" && $0.state != "Finished" }
        let opportunityProjects = saved.map { item in
            let checklist = checklists?[item.type ?? "Other"] ?? []
            let index = item.completed ?? 0
            let next = checklist.indices.contains(index) ? checklist[index] : "Review the prep checklist."
            return Project(title: item.title, step: nonempty(item.resumeStep) ?? next,
                           link: projectLink(nonempty(item.resumeLink) ?? item.link))
        }
        if hackathon {
            return opportunityProjects.enumerated().filter { saved[$0.offset].type == "Hackathon" }
                .min(by: { (saved[$0.offset].deadline ?? "9999") < (saved[$1.offset].deadline ?? "9999") })?.element
        }
        let projects = opportunityProjects + (goals ?? []).map { item in
            Project(title: item.title, step: nonempty(item.resumeStep) ?? item.week ?? "Review your goal.",
                    link: projectLink(item.resumeLink))
        }
        if name.isEmpty { return projects.first }
        let exact = projects.filter { $0.title.caseInsensitiveCompare(name) == .orderedSame }
        if !exact.isEmpty { return exact.count == 1 ? exact[0] : nil }
        let partial = projects.filter { $0.title.localizedCaseInsensitiveContains(name) }
        return partial.count == 1 ? partial[0] : nil
    }

    private func nonempty(_ text: String?) -> String? { text?.isEmpty == false ? text : nil }

    private func projectLink(_ text: String?) -> URL? {
        guard let text, let parts = URLComponents(string: text),
              let scheme = parts.scheme?.lowercased(), ["https", "http"].contains(scheme),
              parts.host != nil, parts.user == nil, parts.password == nil else { return nil }
        return parts.url
    }

    struct FocusLog: Codable {
        let file: URL
        let id: String
        let title: String
        let step: String
        let start: Date
        let end: Date

        func write() throws {
            try DeskPlan.update(file) { snapshot in
                guard snapshot["sessions"] == nil || snapshot["sessions"] is [[String: Any]] else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                var rows = snapshot["sessions"] as? [[String: Any]] ?? []
                guard !rows.contains(where: { $0["id"] as? String == id }) else { return false }
                let stamp = Int64(end.timeIntervalSince1970 * 1000)
                rows.append(["id": id, "title": title, "step": step, "startedAt": Int64(start.timeIntervalSince1970 * 1000),
                             "endedAt": stamp, "updatedAt": stamp, "seconds": max(0, Int(end.timeIntervalSince(start))),
                             "completed": false, "goal": false, "type": "Mac focus"])
                snapshot["sessions"] = rows
                return true
            }
        }
    }

    static func publishWorkList(_ text: String, to file: URL) throws {
        guard text.utf16.count <= 20_000 else { throw CocoaError(.fileWriteOutOfSpace) }
        try update(file) { snapshot in
            guard snapshot["workLists"] == nil || snapshot["workLists"] is [String: String] else {
                throw CocoaError(.fileReadCorruptFile)
            }
            var lists = snapshot["workLists"] as? [String: String] ?? [:]
            guard lists["mac"] != text else { return false }
            lists["mac"] = text
            snapshot["workLists"] = lists
            return true
        }
    }

    static func publishProfile(_ encoded: String, to file: URL) throws {
        try update(file) { snapshot in
            snapshot[SharedProfile.field] = encoded
            return true
        }
    }

    private static func update(_ file: URL, change: (inout [String: Any]) throws -> Bool) throws {
        var coordinationError: NSError?
        var writeError: Error?
        NSFileCoordinator().coordinate(writingItemAt: file, options: .forReplacing, error: &coordinationError) { url in
            do {
                let source = try FileHandle(forReadingFrom: url)
                defer { try? source.close() }
                let limit = 4 * 1024 * 1024
                guard let before = try source.read(upToCount: limit + 1), before.count <= limit,
                      var snapshot = try JSONSerialization.jsonObject(with: before) as? [String: Any],
                      snapshot["format"] as? String == "opportunity-desk", snapshot["version"] as? Int == 1 else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                guard try change(&snapshot) else { return }
                let data = try JSONSerialization.data(withJSONObject: snapshot, options: [.sortedKeys])
                guard data.count <= limit else { throw CocoaError(.fileWriteOutOfSpace) }
                guard try Data(contentsOf: url, options: .mappedIfSafe) == before else {
                    throw CocoaError(.fileWriteFileExists)
                }
                try data.write(to: url, options: .atomic)
            } catch { writeError = error }
        }
        if let failure = writeError ?? coordinationError { throw failure }
    }

    func nextAction(now: Date, calendar: Calendar) -> String? {
        let nextBlock = openFocus.filter { ($0.interval?.end ?? .distantPast) > now }
            .min(by: { $0.start < $1.start })
        if let block = nextBlock, let start = block.interval?.start {
            let slot = DateFormatter.localizedString(from: start, dateStyle: .medium, timeStyle: .short)
            return "\(block.title). \(block.step), \(slot)."
        }
        let today = dayString(now, calendar: calendar)
        let dated = (opportunities ?? []).filter { $0.state == "Committed" || $0.state == "Considering" }
            .flatMap { item in [item.deadline, item.submission, item.event].compactMap { $0 }
                .filter { $0 >= today }.map { (date: $0, item: item) } }
        if let nearest = dated.min(by: { $0.date < $1.date }) {
            let type = nearest.item.type ?? "Other"
            let checklist = checklists?[type] ?? []
            let count = nearest.item.completed ?? 0
            let step = checklist.indices.contains(count) ? " Next prep step: \(checklist[count])." : ""
            return "\(nearest.item.title) has a saved date on \(nearest.date)." + step
        }
        if let goal = goals?.first(where: { $0.done != true && !($0.week ?? "").isEmpty }), let week = goal.week {
            return "Weekly goal: \(week)."
        }
        return nil
    }

    func progress(now: Date, calendar: Calendar, weekly: Bool) -> String {
        var monday = calendar
        monday.firstWeekday = 2
        let start = weekly ? monday.dateInterval(of: .weekOfYear, for: now)?.start ?? now : calendar.startOfDay(for: now)
        let id = (weekly ? "week-" : "day-") + dayString(start, calendar: calendar)
        let target = targets?.first { $0.id == id && $0.minutes > 0 && $0.minutes <= (weekly ? 10080 : 1440) }
        var measurement = calendar
        var from = start
        if let target, let zone = TimeZone(identifier: target.zone) {
            measurement.timeZone = zone
            let parser = DateFormatter()
            parser.calendar = measurement
            parser.locale = Locale(identifier: "en_US_POSIX")
            parser.timeZone = zone
            parser.dateFormat = "yyyy-MM-dd"
            from = parser.date(from: target.date) ?? start
        }
        guard let until = measurement.date(byAdding: .day, value: weekly ? 7 : 1, to: from) else { return "Progress is unavailable." }
        func includes(_ stamp: Int64?) -> Bool {
            guard let stamp else { return false }
            let date = Date(timeIntervalSince1970: Double(stamp) / 1000)
            return date >= from && date < until
        }
        let logged = (sessions ?? []).filter { includes($0.endedAt) }
        let seconds = logged.reduce(0.0) { $0 + Double(max(0, $1.seconds ?? 0)) }
        let minutes = Int(min(Double(Int32.max), (seconds / 60).rounded()))
        let steps = logged.filter { $0.completed == true }.count
        let blocks = (focus ?? []).filter { includes($0.doneAt) }.count
        let total: String
        if let target {
            let percent = Int(min(9999, (100 * seconds / (60 * Double(target.minutes))).rounded()))
            total = "\(minutes) of \(target.minutes) focus minutes logged, \(percent) percent."
        } else { total = "\(minutes) focus minutes logged. No target set." }
        return "\(weekly ? "This week" : "Today"), \(total) \(steps) steps completed, \(blocks) blocks marked done."
    }

    private func dayString(_ date: Date, calendar: Calendar) -> String {
        var iso = Calendar(identifier: .gregorian)
        iso.timeZone = calendar.timeZone
        let parts = iso.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

@MainActor
final class PrivateSyncHost {
    let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Opportunity Desk/Private Sync", isDirectory: true)
    private var process: Process?

    var running: Bool { process?.isRunning == true }
    var macFile: URL { directory.appendingPathComponent("mac.json") }

    func start(away: Bool = false) throws {
        guard !running else { return }
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if !files.fileExists(atPath: macFile.path) {
            try Data(#"{"format":"opportunity-desk","version":1}"#.utf8).write(to: macFile, options: .atomic)
        }
        try? files.removeItem(at: directory.appendingPathComponent("pairing.json"))
        guard let script = Bundle.main.url(forResource: "account_sync", withExtension: "py"),
              let executable = Bundle.main.executableURL else {
            throw CocoaError(.fileNoSuchFile)
        }
        let command = Process()
        command.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        command.arguments = ["python3", script.path, directory.path, "--planner", executable.path]
        if away { command.arguments?.append("--away") }
        command.environment = ["PATH": "/opt/homebrew/bin:/usr/local/bin:/Library/Frameworks/Python.framework/Versions/Current/bin:/usr/bin:/bin",
                               "PYTHONDONTWRITEBYTECODE": "1"]
        command.standardOutput = FileHandle.nullDevice
        command.standardError = FileHandle.nullDevice
        try command.run()
        process = command
    }

    func stop() {
        if let process, process.isRunning { process.terminate() }
        process = nil
    }

    func code() -> String? {
        guard running,
              let data = try? Data(contentsOf: directory.appendingPathComponent("pairing.json")),
              let result = try? JSONDecoder().decode([String: String].self, from: data) else { return nil }
        return result["code"]
    }

    func plan() -> DeskPlan? {
        let android = directory.appendingPathComponent("android.json")
        guard let mac = try? DeskPlan.read(macFile) else { return nil }
        let phone = try? DeskPlan.read(android)
        let plan = DeskPlan(format: "opportunity-desk", version: 1,
            opportunities: phone?.opportunities, goals: phone?.goals,
            sessions: (phone?.sessions ?? []) + (mac.sessions ?? []),
            focus: phone?.focus, targets: phone?.targets, checklists: phone?.checklists,
            workLists: (phone?.workLists ?? [:]).merging(mac.workLists ?? [:]) { _, local in local },
            encryptedProfileV1: nil)
        return plan
    }
}
