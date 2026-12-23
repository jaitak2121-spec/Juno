import Foundation

enum DeskCommand: Equatable {
    case stop, help, time, date, morning, today, week, sharedPlan, progress, notes, workload, nextTask, dictatePlan, screenPlan, voiceControl, confirmShortcut, cancel
    case savePlan(share: Bool), reviewPlan, ready
    case saveCalendarEvent, saveReminder, planBeforeEvent, quickControls
    case linkedInSaved, readLinkedInPost
    case bookHackathonPrep
    case completeTask(String), confirmTaskCompletion, undoTaskCompletion
    case pressButton(String), confirmButtonPress
    case scheduledJobs
    case playDhun(String), browserSearch(String), quietMode(Bool), scroll(up: Bool, inJuno: Bool)

    var availableToGuest: Bool {
        switch self {
        case .playDhun, .time, .date, .help, .stop, .ready: return true
        default: return false
        }
    }
    case focus(Bool), finishFocus, confirmFocus, retryLog, resume(String), openProject
    case closeApp(String), confirmClose
    case openApp(String), folder(String), web(String), remember(String), findNotes(String), readNotes(String), timer(Int), shortcut(String), unknown

    static func withoutGreeting(_ words: String) -> String {
        words.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"(?i)^(?:hey|हे)[, ]+(?:bro|juno|juneau|जूनो|जुनो|जूनौ)(?:[,.:!? ]+|$)"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)^(?:juno|juneau|जूनो|जुनो|जूनौ)(?:[,.:!?]\s*|\s+)"#,
                                  with: "", options: .regularExpression)
    }

    static func casualHindi(_ words: String) -> Self? {
        let phrase = withoutGreeting(words).lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: ".!?।"))
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"^(?:अच्छा|यार|भाई|acha|achha|yaar|bhai)[, ]+|[, ]+(?:यार|भाई|yaar|bhai|bro)$"#,
                                  with: "", options: .regularExpression)
        switch phrase {
        case "आज क्या करना है", "आज का प्लान बताओ", "आज का शेड्यूल बताओ", "आज का plan बताओ", "आज का schedule बताओ",
             "aaj kya karna hai", "aaj ka plan batao", "aaj ka schedule batao": return .today
        case "इस हफ्ते क्या करना है", "इस हफ़्ते क्या करना है", "हफ्ते का प्लान बताओ", "हफ़्ते का प्लान बताओ",
             "is hafte kya karna hai", "hafte ka plan batao", "week ka plan batao": return .week
        case "फोकस शुरू करो", "फोकस चालू करो", "focus शुरू करो", "focus shuru karo", "focus chalu karo", "focus start karo": return .focus(false)
        case "हाँ फोकस शुरू करो", "हां फोकस शुरू करो", "हाँ, फोकस शुरू करो", "हां, फोकस शुरू करो",
             "haan focus shuru karo", "haan, focus shuru karo": return .confirmFocus
        case "सुनना बंद करो", "sunna band karo": return .stop
        default: return nil
        }
    }

    static func showTasks(_ words: String) -> Bool {
        let stripped = withoutGreeting(words).lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: ".!?।"))
        return ["show my tasks", "show my work list", "मेरे काम दिखाओ", "मेरी लिस्ट दिखाओ", "मेरी लिस्ट खोलो",
                "meri list dikhao", "meri list kholo", "mere kaam dikhao"].contains(stripped)
    }

    static func hindiNote(_ words: String) -> Bool {
        withoutGreeting(words).range(of: #"(?i)^(?:नोट |मेरे नोट |note (?:kar lo|dhundo|dhoondo|padho)|mere notes dikhao)"#,
                                    options: .regularExpression) != nil
    }

    static func noteMatches(_ text: String, query: String) -> Bool {
        query.split(whereSeparator: \.isWhitespace).allSatisfy {
            text.range(of: String($0), options: .caseInsensitive) != nil
        }
    }

    static func taskDraft(_ words: String) -> String {
        var text = withoutGreeting(words)
        let prefix = #"(?i)^(?:write down my tasks|add(?: to)? my work list|मेरे काम लिखो|मेरी लिस्ट में जोड़ो|(?:ये|यह) लिस्ट में डाल दो|(?:ye|yeh) list (?:mein|me) daal do|mere kaam likho|आज मुझे|aaj mujhe)(?:\s*[:;,।-]\s*|\s+)"#
        let suffix = #"(?i)[,।]?\s+(?:(?:ये|यह|इसे) लिस्ट में डाल दो|(?:ye|yeh|ise) list (?:mein|me) daal do)[.!?।]*$"#
        let ending = text.range(of: suffix, options: .regularExpression)
        if let ending { text.removeSubrange(ending) }
        if let range = text.range(of: prefix, options: .regularExpression) {
            text.removeSubrange(range)
        } else if ending == nil { return "" }
        return text
            .replacingOccurrences(of: #"(?i)[\n,;।]+|\s+(?:और फिर|और|फिर|aur phir|aur|phir|and then|then)\s+"#, with: "\n", options: .regularExpression)
            .split(separator: "\n").map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: ".!?।"))
            }.filter { !$0.isEmpty }.prefix(30).joined(separator: "\n")
    }

    static func planDraft(_ words: String, continuing: Bool = false) -> String {
        var text = withoutGreeting(words)
        let prefix = #"(?i)^(?:plan this|turn this into a plan|update my plan|add to my plan|ये प्लान बना दो|ye plan bana do)(?:\s*[:;,।-]\s*|\s+)"#
        if let range = text.range(of: prefix, options: .regularExpression) { text.removeSubrange(range) }
        else if !continuing { return "" }
        let separators = #"(?i)[\n;।]+|(?<=[.!?])\s+(?:(?:and then|then|after that|aur phir|phir)\s+)?|[, ]+\b(?:and then|then|after that|aur phir|phir)\s+|\s+(?:और फिर|फिर)\s+"#
        return text.replacingOccurrences(of: separators, with: "\n", options: .regularExpression)
            .split(separator: "\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ",.!?:"))) }
            .filter { !$0.isEmpty }.prefix(30).joined(separator: "\n")
    }

    static func parse(_ input: String) -> Self {
        if let hindi = casualHindi(input) { return hindi }
        let text = withoutGreeting(input)
        let lower = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: ".!?।"))
        if ["confirm close", "yes close it", "yes, close it", "confirm quit"].contains(lower) {
            return .confirmClose
        }
        let closing = #"^(?:(?:can|could|would) you )?(?:please )?(?:close|quit)\s+"#
        if let prefix = lower.range(of: closing, options: .regularExpression) {
            let name = String(lower[prefix.upperBound...])
                .replacingOccurrences(of: #",?\s+please$"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"^(?:the )?(?:application |app )?|\s+(?:app|application)$"#,
                                      with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return .closeApp(name)
        }
        let captureRequested = lower.range(of: #"\b(?:read|see|look at|check|scan|capture)\b"#, options: .regularExpression) != nil
        let negative = lower.range(of: #"\b(?:don['’]t|do not|never|without)\b"#, options: .regularExpression) != nil
        if captureRequested && !negative &&
            (lower.range(of: #"\b(?:this|the open|the current|the visible)\s+(?:linkedin\s+)?post\b"#, options: .regularExpression) != nil ||
             (lower.contains("linkedin") && lower.contains("post") && !lower.contains("saved"))) {
            return .readLinkedInPost
        }
        if lower.contains("linkedin"), lower.contains("saved"), lower.contains("post"),
           lower.range(of: #"(?i)\b(?:see|read|open|check|look|find|use|show)\b"#, options: .regularExpression) != nil {
            return .linkedInSaved
        }
        if lower.range(of: #"(?i)\b(?:read|see|look at|check|scan|capture)\s+(?:what(?:'s| is)\s+on\s+)?(?:(?:my|the|this)\s+)?screen\b"#,
                       options: .regularExpression) != nil,
           lower.range(of: #"(?i)\b(?:don't|do not|never|without)\b"#, options: .regularExpression) == nil {
            return .screenPlan
        }
        func rest(_ prefix: String) -> String {
            String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        switch lower {
        case "stop", "stop listening", "go to sleep", "goodbye", "good bye", "bye", "end voice session": return .stop
        case "", "जुनो", "जूनौ", "juno", "juneau", "जूनो": return .ready
        case "help", "what can you do", "show commands": return .help
        case "what time is it", "tell me the time", "time": return .time
        case "what is today", "what's the date", "what is the date", "date": return .date
        case "manage my work", "show my workload", "what should i tackle next", "what's my plan", "what’s my plan",
             "whats my plan", "what is my plan", "show me my plan", "काम का प्लान दिखाओ", "kaam ka plan dikhao": return .workload
        case "start my next task", "start next task": return .nextTask
        case "done", "task done", "this task is done", "i completed this task", "i completed the task",
             "i finished this task", "i finished the task", "i'm done with this task", "mark this task done",
             "mark this task as done", "ye kaam ho gaya", "ये काम हो गया": return .completeTask("")
        case "confirm completion", "yes mark it done", "yes, mark it done", "yes mark that task as complete",
             "yes, mark that task as complete": return .confirmTaskCompletion
        case "undo completion", "undo task completion", "undo mark done": return .undoTaskCompletion
        case "confirm button press", "yes press that button", "yes, press that button": return .confirmButtonPress
        case "schedule a job", "schedule a task for later", "scheduled jobs", "show my scheduled jobs": return .scheduledJobs
        case "show sidebar", "show the sidebar", "show the sidebar button", "show the side bar",
             "show the side bar button", "click the show side bar button": return .pressButton("Show Sidebar")
        case "hide sidebar", "hide the sidebar", "hide the sidebar button", "hide the side bar",
             "hide the side bar button", "click the hide side bar button": return .pressButton("Hide Sidebar")
        case "plan this", "turn this into a plan", "update my plan", "add to my plan", "ये प्लान बना दो", "ye plan bana do": return .dictatePlan
        case "save plan", "confirm plan", "प्लान सेव करो", "plan save karo": return .savePlan(share: false)
        case "save and share plan", "save and share", "प्लान शेयर करो", "plan share karo": return .savePlan(share: true)
        case "review plan", "show plan draft": return .reviewPlan
        case "quiet mode", "turn on quiet mode", "mute replies", "stop speaking": return .quietMode(true)
        case "exit quiet mode", "turn off quiet mode", "unmute replies", "speak again": return .quietMode(false)
        case "scroll up", "page up", "scroll up in this app": return .scroll(up: true, inJuno: false)
        case "scroll down", "page down", "scroll down in this app": return .scroll(up: false, inJuno: false)
        case "scroll up in juno": return .scroll(up: true, inJuno: true)
        case "scroll down in juno": return .scroll(up: false, inJuno: true)
        case "quick controls", "open quick controls", "show quick controls": return .quickControls
        case "desktop voice control", "open desktop voice control", "start desktop voice control":
            return .openApp("freefall")
        case "plan before an event", "fit work before a meeting", "find time before a meeting": return .planBeforeEvent
        case "save the event", "add the event", "confirm event": return .saveCalendarEvent
        case "save the reminder", "save reminder", "confirm reminder": return .saveReminder
        case "book the prep slot", "book that prep slot", "reserve the prep slot", "put that prep on my calendar": return .bookHackathonPrep
        case "plan from screen", "capture my screen": return .screenPlan
        case "open voice control settings", "show voice control settings": return .voiceControl
        case "start my day", "morning brief", "morning briefing": return .morning
        case "start focus", "start focus session", "start focus mode": return .focus(false)
        case "start hackathon mode": return .focus(true)
        case "confirm focus", "start that focus session": return .confirmFocus
        case "finish focus", "end focus", "finish focus session": return .finishFocus
        case "retry focus log": return .retryLog
        case "open project link": return .openProject
        case _ where lower.hasPrefix("i completed "): return .completeTask(rest("i completed ").trimmingCharacters(in: CharacterSet(charactersIn: ".!?।")))
        case _ where lower.hasPrefix("i finished "): return .completeTask(rest("i finished ").trimmingCharacters(in: CharacterSet(charactersIn: ".!?।")))
        case _ where lower.hasPrefix("mark ") && (lower.hasSuffix(" done") || lower.hasSuffix(" as done")):
            let suffix = lower.hasSuffix(" as done") ? " as done" : " done"
            return .completeTask(String(lower.dropFirst("mark ".count).dropLast(suffix.count)).trimmingCharacters(in: .whitespaces))
        case "plan my day", "plan today", "what should i do today", "daily brief", "daily briefing",
             "what's on my schedule today", "what is on my schedule today", "what's on my calendar today",
             "find time to focus": return .today
        case "plan my week", "what's on my schedule this week", "what is on my schedule this week",
             "what's on my calendar this week": return .week
        case "show my prep plan", "read my shared plan", "show my goals": return .sharedPlan
        case "review my progress", "show my targets", "how am i doing": return .progress
        case "read my notes": return .notes
        case "open my notes", "show my notes", "show voice notes", "search my notes", "search notes",
             "मेरे नोट दिखाओ", "mere notes dikhao": return .findNotes("")
        case "confirm shortcut": return .confirmShortcut
        case "cancel", "cancel plan", "प्लान रद्द करो", "plan cancel karo", "cancel shortcut", "never mind": return .cancel
        default: break
        }
        if let range = text.range(of: #"(?i)^(?:click|press)\s+(?:the\s+)?(?:button\s+)?"#, options: .regularExpression) {
            let name = text[range.upperBound...]
                .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".!?“”\"")))
                .replacingOccurrences(of: #"(?i)\s+button$"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: CharacterSet(charactersIn: "“”\""))
            if !name.isEmpty, name.utf16.count <= 120 { return .pressButton(name) }
        }
        if let match = text.range(of: #"(?i)\s+(?:on|in)\s+(?:dhun|dhoon|धुन)[.!?।]*$"#, options: .regularExpression),
           lower.hasPrefix("play "), let start = text.index(text.startIndex, offsetBy: 5, limitedBy: match.lowerBound) {
            let song = text[start..<match.lowerBound]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !song.isEmpty { return .playDhun(song) }
        }
        for prefix in ["continue my ", "continue "] where lower.hasPrefix(prefix) {
            let name = String(lower.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            if !name.isEmpty { return .resume(name) }
        }
        let notePrefix = #"(?i)^(?:remember this|remember that|save a note|take a note|नोट कर लो|note kar lo)(?:\s*[:;,]\s*|\s+)"#
        if let range = text.range(of: notePrefix, options: .regularExpression) {
            let note = String(text[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !note.isEmpty { return .remember(note) }
        }
        let readPrefix = #"(?i)^(?:read (?:my )?notes (?:about|for)|what do you remember about|नोट पढ़ो|note padho)(?:\s*[:;,]\s*|\s+)"#
        if let range = text.range(of: readPrefix, options: .regularExpression) {
            let query = String(text[range.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: ".!?।")
                .union(.whitespacesAndNewlines))
            if !query.isEmpty { return .readNotes(query) }
        }
        let searchPrefix = #"(?i)^(?:find (?:my )?notes (?:about|for)|(?:search|look up) (?:my )?notes(?: (?:for|about))?|नोट ढूँढो|नोट ढूंढो|note (?:dhundo|dhoondo))(?:\s*[:;,]\s*|\s+|(?=[.!?।]*$))"#
        if let range = text.range(of: searchPrefix, options: .regularExpression) {
            let query = String(text[range.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: ".!?।")
                .union(.whitespacesAndNewlines))
            return .findNotes(query)
        }
        let browserPrefix = "open browser search "
        if lower.hasPrefix(browserPrefix) { return .browserSearch(rest(browserPrefix)) }
        let webPrefix = #"(?i)^(?:(?:can|could|would) you\s+|please\s+)?(?:search(?: the web)?(?: for)?|look up|research|browse(?: the web)?(?: for)?|find online)\s+"#
        if let range = text.range(of: webPrefix, options: .regularExpression) {
            let query = String(text[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if query.range(of: #"(?i)^my\s+(?:calendar|schedule)(?:\s+(?:this week|for the week))?[.!?]*$"#,
                           options: .regularExpression) != nil { return .week }
            if query.range(of: #"(?i)^my\s+(?:work list|tasks|plans?|goals)[.!?]*$"#,
                           options: .regularExpression) != nil { return .workload }
            if !query.isEmpty { return .web(query) }
        }
        if lower.hasPrefix("run shortcut ") { return .shortcut(rest("run shortcut ").trimmingCharacters(in: CharacterSet(charactersIn: ".!?"))) }
        if lower.hasPrefix("show ") {
            let name = String(lower.dropFirst(5))
            if ["downloads", "documents", "desktop", "home"].contains(name) { return .folder(name) }
        }
        if let opening = lower.range(of: #"^(?:(?:(?:can|could|would) you|please)\s+)?(?:open|launch)\b\s*"#,
                                     options: .regularExpression) {
            let requested = String(lower[opening.upperBound...])
            let name = requested
                .replacingOccurrences(of: #"^(?:the\s+)?(?:app(?:lication)?\s+)?|\s+app(?:lication)?$"#,
                                      with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"“”")))
            if ["downloads", "documents", "desktop", "home"].contains(name) { return .folder(name) }
            return .openApp(["app", "application", "the app", "the application"].contains(name) ? "" : name)
        }
        if ["set a timer", "set timer", "start a timer", "start timer", "timer for"].contains(where: { lower.hasPrefix($0 + " ") }),
           let duration = timerSeconds(lower) { return .timer(duration) }
        return .unknown
    }

    static func dhunPlaybackURL(song: String) -> URL? {
        guard !song.isEmpty, song.utf16.count <= 160, !song.contains("://"),
              song.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        var url = URLComponents()
        url.scheme = "dhun-music"
        url.host = "play"
        url.queryItems = [URLQueryItem(name: "song", value: song)]
        url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return url.url
    }

    private static func timerSeconds(_ text: String) -> Int? {
        let tokens = text.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let names = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8,
                     "nine": 9, "ten": 10, "fifteen": 15, "twenty": 20, "thirty": 30, "sixty": 60]
        for (index, word) in tokens.enumerated() where index > 0 {
            guard let value = Int(tokens[index - 1]) ?? names[tokens[index - 1]], (1...3600).contains(value) else { continue }
            let scale: Int
            switch word {
            case "second", "seconds": scale = 1
            case "minute", "minutes": scale = 60
            case "hour", "hours": scale = 3600
            default: continue
            }
            let seconds = value * scale
            if seconds <= 14400 { return seconds }
        }
        return nil
    }

    static let appIDs: [String: String] = [
        "finder": "com.apple.finder", "safari": "com.apple.Safari", "mail": "com.apple.mail",
        "notes": "com.apple.Notes", "calendar": "com.apple.iCal", "reminders": "com.apple.reminders",
        "music": "com.apple.Music", "photos": "com.apple.Photos", "messages": "com.apple.iChat",
        "calculator": "com.apple.calculator", "settings": "com.apple.systempreferences",
        "system settings": "com.apple.systempreferences", "shortcuts": "com.apple.shortcuts",
        "chrome": "com.google.Chrome", "google chrome": "com.google.Chrome", "firefox": "org.mozilla.firefox",
        "juno": "app.opportunitydesk.voice", "juno desktop": "app.opportunitydesk.voice", "code": "com.microsoft.VSCode",
        "freefall": "ai.freefall.app",
        "visual studio code": "com.microsoft.VSCode", "rustdesk": "com.carriez.RustDesk"
    ]

    static func allowedShortcut(_ spoken: String, configured: String) -> String? {
        guard !spoken.isEmpty else { return nil }
        return configured.split(whereSeparator: { $0 == "," || $0.isNewline }).map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }.first { !$0.hasPrefix("-") && $0.caseInsensitiveCompare(spoken) == .orderedSame }
    }

    static func isVoiceURL(_ url: URL) -> Bool {
        (url.scheme == "juno-mac" || url.scheme == "orion-mac" || url.scheme == "opportunitydesk-mac") && url.host == "listen"
            && (url.path.isEmpty || url.path == "/") && url.query == nil && url.fragment == nil && url.user == nil
    }

    static func focusStart(now: Date, day: Date, busy: [DateInterval], calendar: Calendar,
                           minutes: Int = 30, before: Date? = nil) -> Date? {
        guard (5...720).contains(minutes) else { return nil }
        guard let open = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day),
              let close = calendar.date(bySettingHour: 21, minute: 0, second: 0, of: day) else { return nil }
        let duration = TimeInterval(minutes * 60)
        let cutoff = min(close, before ?? close)
        var start = open
        while start.addingTimeInterval(duration) <= cutoff {
            let end = start.addingTimeInterval(duration)
            if start >= now && !busy.contains(where: { $0.start < end && $0.end > start }) { return start }
            start = start.addingTimeInterval(15 * 60)
        }
        return nil
    }
}
