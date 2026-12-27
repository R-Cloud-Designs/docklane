import AppKit
import CoreMedia
import DocklaneCore
import os
@preconcurrency import ScreenCaptureKit
import SwiftUI

private let pictureLog = Logger(subsystem: "io.github.mertdurukan.docklane", category: "livepicture")

/// A whole window, only smaller, in real time: ScreenCaptureKit streams it, on any desktop. It also
/// sends frames of a window that stands still; those are left out (see `FrameNews`). Until the first
/// frame, and for windows it does not stream (minimized), a still image is taken every second.
/// Meanwhile the window's tile stands still.
@MainActor
final class LivePicture: NSView {
    private let subject: DockWindow
    private let framesPerSecond: Int32
    private let blurRadius: Double
    /// The window has another shape than before; its new size in points.
    private let onShape: (CGSize) -> Void
    private let picture = CALayer()
    private let capturer = WindowCapturer()
    private var pixels: CGSize
    private var shape: CGSize
    private var work: Task<Void, Never>?
    private var stream: SCStream?
    private var receiver: FrameReceiver?
    private let queue = DispatchQueue(label: "io.github.mertdurukan.docklane.livepicture", qos: .userInteractive)
    private var hasFrames = false

    init(of window: DockWindow, pixels: CGSize, framesPerSecond: Int32, cornerRadius: CGFloat, blurRadius: Double,
         onShape: @escaping (CGSize) -> Void) {
        subject = window
        self.pixels = pixels
        self.framesPerSecond = framesPerSecond
        self.blurRadius = blurRadius
        self.onShape = onShape
        shape = window.bounds.size
        super.init(frame: .zero)
        let host = CALayer()
        host.cornerRadius = cornerRadius
        host.cornerCurve = .continuous
        host.masksToBounds = true
        picture.contentsGravity = .resizeAspect
        picture.contents = WindowEngine.shared.thumbnails[window.id]
        host.addSublayer(picture)
        layer = host
        wantsLayer = true
        clipsToBounds = true
        layerUsesCoreImageFilters = true
        applyPrivacy()
        NotificationCenter.default.addObserver(self, selector: #selector(powerChanged), name: .NSProcessInfoPowerStateDidChange, object: nil)
    }

    /// May come on any thread.
    @objc private nonisolated func powerChanged() {
        Task { @MainActor in
            if let stream { try? await stream.updateConfiguration(configuration()) }
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        withoutAnimation { picture.frame = bounds }
    }

    func start() {
        // Without the permission macOS would ask for it at every try.
        guard work == nil, Permissions.screenRecording else { return }
        WindowEngine.shared.holdTile(of: subject.id)
        hasFrames = false
        work = Task {
            await takeStill()
            var seconds = 0
            while !Task.isCancelled {
                // Again when it failed or macOS ended it (sleep, another display).
                if stream == nil, seconds % 5 == 0 { await openStream() }
                try? await Task.sleep(for: .seconds(1))
                await takeStill()
                seconds += 1
            }
        }
    }

    func stop() {
        guard let work else { return }
        work.cancel()
        self.work = nil
        if let stream { Task { try? await stream.stopCapture() } }
        stream = nil
        receiver = nil
        WindowEngine.shared.releaseTile(of: subject.id)
    }

    /// The picture is shown at another size now.
    func resize(to pixels: CGSize) {
        guard pixels != self.pixels else { return }
        self.pixels = pixels
        if let stream { Task { try? await stream.updateConfiguration(configuration()) } }
    }

    /// Blurred apps stay blurred here too; follows the setting live.
    private func applyPrivacy() {
        let isPrivate = withObservationTracking {
            AppSettings.shared.isPrivate(subject.bundleID)
        } onChange: { [weak self] in
            Task { @MainActor in self?.applyPrivacy() }
        }
        picture.filters = isPrivate ? [CIFilter(name: "CIGaussianBlur", parameters: [kCIInputRadiusKey: blurRadius])].compactMap { $0 } : nil
    }

    // MARK: - Frames

    private func takeStill() async {
        guard !hasFrames, !Task.isCancelled, let image = await capturer.capture(subject, within: pixels),
              !hasFrames, !Task.isCancelled else { return }
        let width = subject.bounds.width
        show(image.cgImage, part: CGRect(x: 0, y: 0, width: 1, height: 1),
             size: CGSize(width: width, height: width * image.size.height / image.size.width))
    }

    private func openStream() async {
        let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard !Task.isCancelled, let source = content?.windows.first(where: { $0.windowID == subject.id }) else { return }
        let receiver = FrameReceiver { [weak self] frame in
            Task { @MainActor in
                guard let self, self.work != nil else { return }
                self.hasFrames = true
                self.show(frame.surface, part: frame.part, size: frame.windowSize)
            }
        } onStop: { [weak self] stream in
            Task { @MainActor in self?.streamEnded(stream) }
        }
        let stream = SCStream(filter: SCContentFilter(desktopIndependentWindow: source), configuration: configuration(), delegate: receiver)
        self.stream = stream
        self.receiver = receiver
        do {
            try stream.addStreamOutput(receiver, type: .screen, sampleHandlerQueue: queue)
            try await stream.startCapture()
        } catch {
            streamEnded(stream)
            pictureLog.error("stream for window \(self.subject.id, privacy: .public) failed, using stills: \(error.localizedDescription, privacy: .public)")
            return
        }
        if Task.isCancelled { try? await stream.stopCapture() }
    }

    /// An earlier stream may still report its end after a new one was opened.
    private func streamEnded(_ ended: SCStream) {
        guard ended === stream else { return }
        stream = nil
        receiver = nil
        hasFrames = false
    }

    private func configuration() -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        configuration.width = max(1, Int(pixels.width))
        configuration.height = max(1, Int(pixels.height))
        configuration.scalesToFit = true
        configuration.ignoreShadowsSingleWindow = true
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: ProcessInfo.processInfo.isLowPowerModeEnabled ? min(framesPerSecond, 15) : framesPerSecond)
        configuration.queueDepth = 3
        configuration.showsCursor = false
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        return configuration
    }

    /// `part`: where the window is in the image, 0 to 1.
    private func show(_ image: Any, part: CGRect, size: CGSize) {
        withoutAnimation {
            picture.contents = image
            if picture.contentsRect != part { picture.contentsRect = part }
        }
        guard size.width > 0, size.height > 0, abs(size.width / size.height - shape.width / shape.height) > 0.01 else { return }
        shape = size
        onShape(size)
    }

    private func withoutAnimation(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
}

/// A `LivePicture` in SwiftUI.
struct LivePictureView: NSViewRepresentable {
    let picture: LivePicture

    func makeNSView(context: Context) -> LivePicture { picture }
    func updateNSView(_ view: LivePicture, context: Context) {}
}

/// Tells which frames look different. Drawing the others costs as much as a moving window does, and the
/// stream's own `dirtyRects` name changes in them too.
struct FrameNews {
    /// Kept whole, so the stream does not write a next frame into it.
    private var last: CVPixelBuffer?

    mutating func isNew(_ frame: CVPixelBuffer) -> Bool {
        if let last, Self.isSame(last, frame) { return false }
        last = frame
        return true
    }

    /// Row by row; ends at the first difference, so a moving window costs little.
    private static func isSame(_ one: CVPixelBuffer, _ other: CVPixelBuffer) -> Bool {
        let height = CVPixelBufferGetHeight(one), length = CVPixelBufferGetWidth(one) * 4
        guard one !== other, height == CVPixelBufferGetHeight(other), length == CVPixelBufferGetWidth(other) * 4,
              CVPixelBufferLockBaseAddress(one, .readOnly) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(one, .readOnly) }
        guard CVPixelBufferLockBaseAddress(other, .readOnly) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(other, .readOnly) }
        guard let a = CVPixelBufferGetBaseAddress(one), let b = CVPixelBufferGetBaseAddress(other) else { return false }
        let stepA = CVPixelBufferGetBytesPerRow(one), stepB = CVPixelBufferGetBytesPerRow(other)
        return (0..<height).allSatisfy { memcmp(a + $0 * stepA, b + $0 * stepB, length) == 0 }
    }
}

/// A frame handed from the capture queue to the main thread (read-only there).
private struct Frame: @unchecked Sendable {
    let pixels: CVPixelBuffer
    let surface: IOSurface
    let part: CGRect
    /// In points.
    let windowSize: CGSize

    init?(_ buffer: CMSampleBuffer) {
        guard buffer.isValid, let pixels = buffer.imageBuffer,
              let surface = CVPixelBufferGetIOSurface(pixels)?.takeUnretainedValue(),
              let info = (CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              let dictionary = info[.contentRect] as? NSDictionary, let content = CGRect(dictionaryRepresentation: dictionary),
              let scale = info[.scaleFactor] as? CGFloat, let shrink = info[.contentScale] as? CGFloat, shrink > 0 else { return nil }
        self.pixels = pixels
        self.surface = surface
        let width = CGFloat(CVPixelBufferGetWidth(pixels)), height = CGFloat(CVPixelBufferGetHeight(pixels))
        // Layers count from the bottom, frames from the top.
        part = CGRect(x: content.minX * scale / width, y: 1 - content.maxY * scale / height,
                      width: content.width * scale / width, height: content.height * scale / height)
        windowSize = CGSize(width: content.width / shrink, height: content.height / shrink)
    }
}

private final class FrameReceiver: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let onFrame: @Sendable (Frame) -> Void
    private let onStop: @Sendable (SCStream) -> Void
    /// Only used on the queue of the frames.
    private var news = FrameNews()
    private var part = CGRect.null

    init(onFrame: @escaping @Sendable (Frame) -> Void, onStop: @escaping @Sendable (SCStream) -> Void) {
        self.onFrame = onFrame
        self.onStop = onStop
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let frame = Frame(sampleBuffer), news.isNew(frame.pixels) || frame.part != part else { return }
        part = frame.part
        onFrame(frame)
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) { onStop(stream) }
}
