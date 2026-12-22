import AVFoundation
import Foundation

/// Local Kokoro replies. Requests stay in memory and never appear in process arguments.
final class BilingualVoice: NSObject, AVAudioPlayerDelegate, @unchecked Sendable {
    static let directory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Opportunity Desk/Voices")
    static var installed: Bool {
        FileManager.default.isExecutableFile(atPath: directory.appendingPathComponent("env/bin/python").path)
        && FileManager.default.fileExists(atPath: directory.appendingPathComponent("speak.py").path)
    }

    private var process: Process?
    private var player: AVAudioPlayer?
    private var pending: [() -> Void] = []
    private var finished: ((Bool) -> Void)?
    private var generation = UUID()

    func speak(_ text: String, started: @escaping () -> Void = {}, done: @escaping (Bool) -> Void) {
        let enqueue = { [weak self] in
            guard let self else { return }
            self.pending.append { [weak self] in self?.render(text, started: started, done: done) }
            self.next()
        }
        if Thread.isMainThread { enqueue() } else { DispatchQueue.main.async(execute: enqueue) }
    }

    private func next() {
        if finished == nil && !pending.isEmpty { pending.removeFirst()() }
    }

    private func render(_ text: String, started: @escaping () -> Void, done: @escaping (Bool) -> Void) {
        guard Self.installed, !text.isEmpty, text.utf8.count <= 12000 else { done(false); next(); return }
        let id = UUID()
        generation = id
        finished = done
        let task = Process(), input = Pipe(), output = Pipe()
        task.executableURL = Self.directory.appendingPathComponent("env/bin/python")
        task.arguments = ["-I", Self.directory.appendingPathComponent("speak.py").path]
        task.standardInput = input
        task.standardOutput = output
        task.standardError = FileHandle.nullDevice
        process = task
        do { try task.run() } catch { finish(false); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 35) { [weak self] in
            if self?.generation == id && task.isRunning { task.terminate() }
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            try? input.fileHandleForWriting.write(contentsOf: Data(text.utf8))
            try? input.fileHandleForWriting.close()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == id else { return }
                self.process = nil
                guard task.terminationStatus == 0, let sound = try? AVAudioPlayer(data: data) else {
                    self.finish(false); return
                }
                self.player = sound
                sound.delegate = self
                guard sound.play() else { self.finish(false); return }
                started()
            }
        }
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully ok: Bool) {
        if player === self.player { finish(ok) }
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        if player === self.player { finish(false) }
    }

    private func finish(_ ok: Bool) {
        player = nil
        process = nil
        let callback = finished
        finished = nil
        callback?(ok)
        next()
    }

    func stop() {
        let cancel = { [weak self] in
            guard let self else { return }
            self.generation = UUID()
            self.pending.removeAll()
            self.finished = nil
            self.player?.stop()
            self.player = nil
            if self.process?.isRunning == true { self.process?.terminate() }
            self.process = nil
        }
        if Thread.isMainThread { cancel() } else { DispatchQueue.main.async(execute: cancel) }
    }
}
