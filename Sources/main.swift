import AppKit
import AVFoundation
import ScreenCaptureKit
import SwiftUI

@main struct PippinApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            PippinMenu(delegate: delegate)
        } label: {
            Image(systemName: "pip")
        }
        .menuBarExtraStyle(.window)
    }
}

struct PippinMenu: View {
    @ObservedObject var delegate: AppDelegate
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Pippin").font(.system(size: 16, weight: .semibold))
                Spacer()
                Button("Quit") { delegate.quit() }
                    .buttonStyle(.plain)
                    .controlSize(.small)
                    .keyboardShortcut("q")
            }
            Text(delegate.status).font(.system(size: 12)).foregroundStyle(.secondary)
                .padding(.top, 4)
            HStack(spacing: 8) {
                Button("Choose Window…") {
                    dismiss()
                    delegate.chooseWindow()
                }
                .keyboardShortcut(.defaultAction)
                .frame(maxWidth: .infinity)
                Button("Stop Viewing") { delegate.stopViewing() }
                    .disabled(!delegate.canStop)
                    .frame(maxWidth: .infinity)
            }
            .padding(.top, 12)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .frame(width: 300)
    }
}

final class PreviewView: NSView {
    let videoLayer = AVSampleBufferDisplayLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        videoLayer.videoGravity = .resizeAspect
        layer?.addSublayer(videoLayer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        videoLayer.frame = bounds
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, ObservableObject, SCContentSharingPickerObserver, SCStreamOutput, SCStreamDelegate {
    private let picker = SCContentSharingPicker.shared
    private let preview = PreviewView(frame: .zero)
    private let outputQueue = DispatchQueue(label: "Pippin.capture")
    private var viewer: NSPanel!
    private var stream: SCStream?
    private var generation = 0
    @Published private(set) var status = "No window selected"
    @Published private(set) var canStop = false
    private var sourceAspect: CGFloat = 0
    private var captureConfiguration: SCStreamConfiguration?
    private var updatingConfiguration = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        makeViewer()
        var configuration = SCContentSharingPickerConfiguration()
        configuration.allowedPickerModes = [.singleWindow]
        configuration.excludedBundleIDs = [Bundle.main.bundleIdentifier].compactMap { $0 }
        picker.defaultConfiguration = configuration
        picker.add(self)
        picker.isActive = true
    }

    private func makeViewer() {
        viewer = NSPanel(contentRect: NSRect(x: 100, y: 100, width: 240, height: 150),
                         styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        viewer.title = "Pippin"
        viewer.contentView = preview
        viewer.minSize = NSSize(width: 80, height: 60)
        viewer.level = .floating
        viewer.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        viewer.isReleasedWhenClosed = false
        viewer.hidesOnDeactivate = false
        viewer.isOpaque = true
        viewer.backgroundColor = .black
        viewer.titleVisibility = .hidden
        viewer.titlebarAppearsTransparent = true
        viewer.isMovableByWindowBackground = true
    }

    func chooseWindow() {
        picker.present(using: .window)
    }

    func stopViewing() {
        generation += 1
        let old = stream
        stream = nil
        viewer.orderOut(nil)
        preview.videoLayer.flushAndRemoveImage()
        canStop = false
        status = "No window selected"
        sourceAspect = 0
        captureConfiguration = nil
        updatingConfiguration = false
        if let old { Task { try? await old.stopCapture() } }
    }

    func quit() {
        stopViewing()
        NSApp.terminate(nil)
    }

    func applicationWillTerminate(_ notification: Notification) {
        picker.remove(self)
        picker.isActive = false
    }

    func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {}

    func contentSharingPickerStartDidFailWithError(_ error: Error) {
        DispatchQueue.main.async { self.showError(error) }
    }

    func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for selectedStream: SCStream?) {
        DispatchQueue.main.async { self.startCapture(filter) }
    }

    private func startCapture(_ filter: SCContentFilter) {
        stopViewing()
        let currentGeneration = generation
        let config = SCStreamConfiguration()
        let size = filter.contentRect.size
        setPreviewAspect(size, initial: true)
        status = "Connecting…"
        let scale = CGFloat(filter.pointPixelScale)
        // A modest capture size keeps the small viewer efficient while preserving aspect ratio.
        let maxDimension: CGFloat = 1920
        let factor = min(1, maxDimension / max(size.width * scale, size.height * scale, 1))
        config.width = max(2, Int(size.width * scale * factor))
        config.height = max(2, Int(size.height * scale * factor))
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        config.queueDepth = 3
        config.showsCursor = false
        captureConfiguration = config
        let newStream = SCStream(filter: filter, configuration: config, delegate: self)
        do {
            try newStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: outputQueue)
            stream = newStream
            Task { @MainActor in
                do {
                    try await newStream.startCapture()
                    guard self.generation == currentGeneration, self.stream === newStream else {
                        try? await newStream.stopCapture()
                        return
                    }
                    self.canStop = true
                    self.status = "Viewing window"
                    self.viewer.orderFrontRegardless()
                } catch {
                    guard self.generation == currentGeneration else { return }
                    self.stopViewing()
                    self.showError(error)
                }
            }
        } catch { stopViewing(); showError(error) }
    }

    private func setPreviewAspect(_ size: CGSize, initial: Bool = false) {
        guard size.width > 0, size.height > 0 else { return }
        let aspect = size.width / size.height
        guard initial || abs(aspect - sourceAspect) > 0.01 else { return }
        sourceAspect = aspect
        viewer.contentAspectRatio = NSSize(width: size.width, height: size.height)
        let width = initial ? 320.0 : viewer.contentLayoutRect.width
        let maxHeight: CGFloat = 360
        let adjustedWidth = min(width, maxHeight * aspect)
        viewer.setContentSize(NSSize(width: adjustedWidth, height: adjustedWidth / aspect))
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid, CMSampleBufferDataIsReady(sampleBuffer) else { return }
        DispatchQueue.main.async {
            guard self.stream === stream else { return }
            if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
               let rectData = attachments.first?[.contentRect] as? NSDictionary,
               let rectValue = CGRect(dictionaryRepresentation: rectData as CFDictionary) {
                let aspect = rectValue.width / max(rectValue.height, 1)
                if abs(aspect - self.sourceAspect) > 0.01, !self.updatingConfiguration,
                   let config = self.captureConfiguration {
                    self.setPreviewAspect(rectValue.size)
                    let longest = CGFloat(max(config.width, config.height))
                    config.width = max(2, Int(aspect >= 1 ? longest : longest * aspect))
                    config.height = max(2, Int(aspect >= 1 ? longest / aspect : longest))
                    self.updatingConfiguration = true
                    Task { @MainActor in
                        try? await stream.updateConfiguration(config)
                        if self.stream === stream { self.updatingConfiguration = false }
                    }
                }
            }
            if self.preview.videoLayer.status == .failed { self.preview.videoLayer.flush() }
            if self.preview.videoLayer.isReadyForMoreMediaData {
                self.preview.videoLayer.enqueue(sampleBuffer)
            }
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async {
            guard self.stream === stream else { return }
            self.stopViewing()
            self.showError(error)
        }
    }

    private func showError(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = "Pippin couldn’t show the window"
        alert.informativeText = error.localizedDescription
        alert.alertStyle = .warning
        alert.runModal()
    }
}
