import AVFoundation
import CoreImage
import Foundation

// A single, explicitly requested still. No ongoing camera stream during conversation.
final class FaceSample: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let ready = DispatchSemaphore(value: 0)
    private var frames = 0
    private var jpeg: Data?

    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        frames += 1
        guard frames == 9, let pixels = CMSampleBufferGetImageBuffer(buffer) else { return }
        jpeg = CIContext().jpegRepresentation(of: CIImage(cvPixelBuffer: pixels), colorSpace: CGColorSpaceCreateDeviceRGB())
        ready.signal()
    }

    private func still() -> Data? {
        let session = AVCaptureSession()
        guard let camera = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input) else { return nil }
        session.addInput(input)
        if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
        let output = AVCaptureVideoDataOutput()
        guard session.canAddOutput(output) else { return nil }
        session.addOutput(output)
        output.setSampleBufferDelegate(self, queue: DispatchQueue(label: "orion.face"))
        session.startRunning()
        defer { session.stopRunning() }
        guard ready.wait(timeout: .now() + 5) == .success else { return nil }
        return jpeg
    }

    static func read() async -> [Double]? {
        guard await AVCaptureDevice.requestAccess(for: .video) else { return nil }
        return await Task.detached(priority: .userInitiated) { () -> [Double]? in
            let root = OwnerVoice.directory
            guard let script = Bundle.main.url(forResource: "face_embedding", withExtension: "py"),
                  let image = FaceSample().still() else { return nil }
            let process = Process(), input = Pipe(), output = Pipe()
            process.executableURL = root.appendingPathComponent("runtime/bin/python")
            process.arguments = ["-I", script.path, root.path]
            process.standardInput = input
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
                try input.fileHandleForWriting.write(contentsOf: image)
                try input.fileHandleForWriting.close()
                let data = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                guard process.terminationStatus == 0, let vector = try? JSONDecoder().decode([Double].self, from: data),
                      vector.count == 128, OwnerVoice.score(vector, vector) > 0 else { return nil }
                return vector
            } catch {
                try? input.fileHandleForWriting.close()
                if process.isRunning { process.terminate() }
                return nil
            }
        }.value
    }
}
