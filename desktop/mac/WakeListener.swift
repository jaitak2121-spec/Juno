import AVFoundation
import Foundation
import Speech

@MainActor
final class WakeListener {
    private var audio: AVAudioEngine?
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var cycle: DispatchWorkItem?
    private var listeningID: UUID?
    private var armed = false
    private let interruptOnly: Bool
    private let onWake: () -> Void
    private let onStatus: (String) -> Void

    init(interruptOnly: Bool = false, onWake: @escaping () -> Void, onStatus: @escaping (String) -> Void) {
        self.interruptOnly = interruptOnly
        self.onWake = onWake
        self.onStatus = onStatus
    }

    nonisolated static func matches(_ text: String) -> Bool {
        let name = #"(?:juno|juneau|जूनो|जुनो|जूनौ)"#
        let bare = #"(?i)^\s*"# + name + #"[\s,.!?।]*$"#
        let greeting = #"(?i)(?<![\p{L}\p{N}])(?:hey|he|हे)[,\s]+"# + name + #"(?![\p{L}\p{N}])"#
        return text.range(of: bare, options: .regularExpression) != nil ||
            text.range(of: greeting, options: .regularExpression) != nil
    }

    nonisolated static func interruptMatches(_ text: String) -> Bool {
        text.range(of: #"(?i)^\s*(?:juno|juneau|जूनो|जुनो|जूनौ|wait)[\s,.!?।]*$"#, options: .regularExpression) != nil
    }

    private static func matches(_ transcript: SFTranscription) -> Bool {
        if matches(transcript.formattedString) { return true }
        let segments = transcript.segments
        guard segments.count >= 2, let last = segments.last else { return false }
        let former = segments[segments.count - 2]
        return last.timestamp - former.timestamp - former.duration >= 0.65 && matches(last.substring)
    }

    func arm() {
        guard !armed else { return }
        armed = true
        begin()
    }

    func disarm() {
        armed = false
        cycle?.cancel()
        cycle = nil
        endCapture()
    }

    private func begin() {
        guard armed else { return }
        guard SFSpeechRecognizer.authorizationStatus() == .authorized,
              AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            disarm()
            onStatus("Wake phrase needs microphone and speech permissions · use Start listening to check")
            return
        }
        guard let recognizer = ["en-IN", "en-US"].compactMap({ SFSpeechRecognizer(locale: Locale(identifier: $0)) })
            .first(where: { $0.isAvailable && $0.supportsOnDeviceRecognition }) else {
            onStatus("On-device wake recognition unavailable · retrying")
            restart(after: 10)
            return
        }
        let audio = AVAudioEngine()
        let input = audio.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            onStatus("Wake microphone unavailable · retrying")
            restart(after: 10)
            return
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.contextualStrings = interruptOnly ? ["Juno", "Wait"] : ["Juno", "Hey Juno", "जूनो", "जुनो"]
        let id = UUID()
        guard JunoInstallTap(input, 2048, { buffer, _ in request.append(buffer) }) else {
            onStatus("Wake microphone changed · retrying")
            restart(after: 5)
            return
        }
        self.audio = audio
        self.recognizer = recognizer
        self.request = request
        listeningID = id
        audio.prepare()
        do {
            try audio.start()
        } catch {
            onStatus("Wake microphone unavailable · retrying")
            restart(after: 5)
            return
        }
        onStatus("Waiting for “Juno” · on device")
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, self.listeningID == id else { return }
                if let result, self.interruptOnly ? Self.interruptMatches(result.bestTranscription.formattedString)
                                                   : Self.matches(result.bestTranscription) {
                    self.disarm()
                    self.onWake()
                } else if error != nil {
                    self.restart(after: 1)
                } else if result?.isFinal == true {
                    self.restart(after: 0.15)
                }
            }
        }
        schedule(after: 45) { [weak self] in self?.restart(after: 0.15) }
    }

    private func restart(after delay: TimeInterval) {
        endCapture()
        schedule(after: delay) { [weak self] in self?.begin() }
    }

    private func schedule(after delay: TimeInterval, action: @escaping () -> Void) {
        cycle?.cancel()
        let work = DispatchWorkItem(block: action)
        cycle = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func endCapture() {
        listeningID = nil
        if let audio, audio.isRunning { audio.stop() }
        if let request {
            audio?.inputNode.removeTap(onBus: 0)
            request.endAudio()
        }
        audio = nil
        request = nil
        task?.cancel()
        task = nil
        recognizer = nil
    }
}
