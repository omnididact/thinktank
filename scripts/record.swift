// Records one app's window to a movie, whatever is in front of it. Usage: swift scripts/record.swift PID SECONDS OUT.mov
import AppKit
import AVFoundation
import ScreenCaptureKit

_ = NSApplication.shared   // ScreenCaptureKit needs a window-server connection
let args = CommandLine.arguments
guard args.count == 4, let pid = Int32(args[1]), let seconds = Double(args[2]) else { fatalError("usage: record.swift PID SECONDS OUT.mov") }

final class Writer: NSObject, SCStreamOutput {
    let writer: AVAssetWriter, input: AVAssetWriterInput
    init(_ url: URL, _ w: Int, _ h: Int) throws {
        try? FileManager.default.removeItem(at: url)
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.proRes422, AVVideoWidthKey: w, AVVideoHeightKey: h])
        input.expectsMediaDataInRealTime = true
        writer.add(input); writer.startWriting()
    }
    private var started = false
    func stream(_ s: SCStream, didOutputSampleBuffer b: CMSampleBuffer, of type: SCStreamOutputType) {
        guard b.isValid, b.imageBuffer != nil else { return }   // idle frames carry no picture
        if !started { started = true; writer.startSession(atSourceTime: b.presentationTimeStamp) }
        if input.isReadyForMoreMediaData { input.append(b) }
    }
}

let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
guard let window = content.windows.filter({ $0.owningApplication?.processID == pid && $0.windowLayer == 0 })
    .max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) else { fatalError("no window for \(pid)") }
let filter = SCContentFilter(desktopIndependentWindow: window)
let config = SCStreamConfiguration()
config.width = Int(window.frame.width) * 2; config.height = Int(window.frame.height) * 2
config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
config.showsCursor = false; config.ignoreShadowsSingleWindow = true
let out = try Writer(URL(fileURLWithPath: args[3]), config.width, config.height)
let stream = SCStream(filter: filter, configuration: config, delegate: nil)
try stream.addStreamOutput(out, type: .screen, sampleHandlerQueue: DispatchQueue(label: "frames"))
try await stream.startCapture()
try await Task.sleep(for: .seconds(seconds))
try await stream.stopCapture()
out.input.markAsFinished()
await out.writer.finishWriting()
print(window.frame)
