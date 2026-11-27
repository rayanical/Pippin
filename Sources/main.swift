import AppKit
import AVFoundation
import ScreenCaptureKit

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

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, SCContentSharingPickerObserver, SCStreamOutput, SCStreamDelegate {
    private let picker = SCContentSharingPicker.shared
    private let preview = PreviewView(frame: .zero)
    private let outputQueue = DispatchQueue(label: "Pippin.capture")
    private var statusItem: NSStatusItem!
    private var viewer: NSPanel!
    private var stream: SCStream?
    private var generation = 0
    private let popover = NSPopover()
    private var outsideClickMonitor: Any?
    private var statusLabel: NSTextField!
    private var stopButton: NSButton!
    private var sourceAspect: CGFloat = 0
    private var captureConfiguration: SCStreamConfiguration?
    private var updatingConfiguration = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        makeViewer()
        makeMenu()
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

    private func makeMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "pip", accessibilityDescription: "Pippin")
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePopover)

        let controller = NSViewController()
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 112))
        let title = NSTextField(labelWithString: "Pippin")
        title.font = .systemFont(ofSize: 16, weight: .semibold)
        statusLabel = NSTextField(labelWithString: "No window selected")
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.font = .systemFont(ofSize: 12)
        let choose = NSButton(title: "Choose Window…", target: self, action: #selector(chooseWindow))
        choose.bezelStyle = .rounded
        choose.keyEquivalent = "\r"
        stopButton = NSButton(title: "Stop Viewing", target: self, action: #selector(stopViewing))
        stopButton.bezelStyle = .rounded
        stopButton.isEnabled = false
        let quit = NSButton(title: "Quit", target: self, action: #selector(quit))
        quit.bezelStyle = .inline
        quit.controlSize = .small
        quit.keyEquivalent = "q"
        for view in [title, statusLabel!, choose, stopButton!, quit] {
            view.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(view)
        }
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: container.topAnchor, constant: 16),
            title.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 18),
            quit.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            quit.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -18),
            statusLabel.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 4),
            statusLabel.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -18),
            choose.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 12),
            choose.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            stopButton.leadingAnchor.constraint(equalTo: choose.trailingAnchor, constant: 8),
            stopButton.topAnchor.constraint(equalTo: choose.topAnchor),
            stopButton.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -18),
            stopButton.widthAnchor.constraint(equalTo: choose.widthAnchor),
            choose.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -16)
        ])
        controller.view = container
        popover.contentViewController = controller
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
    }

    @objc private func togglePopover() {
        guard let button = statusItem.button else { return }
        if popover.isShown { popover.performClose(nil) }
        else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
                self?.popover.performClose(nil)
            }
        }
    }

    func popoverDidClose(_ notification: Notification) {
        if let monitor = outsideClickMonitor {
            NSEvent.removeMonitor(monitor)
            outsideClickMonitor = nil
        }
    }

    func applicationDidResignActive(_ notification: Notification) {
        popover.performClose(nil)
    }

    @objc private func chooseWindow() {
        popover.performClose(nil)
        picker.present(using: .window)
    }

    @objc private func stopViewing() {
        generation += 1
        let old = stream
        stream = nil
        viewer.orderOut(nil)
        preview.videoLayer.flushAndRemoveImage()
        stopButton.isEnabled = false
        statusLabel.stringValue = "No window selected"
        sourceAspect = 0
        captureConfiguration = nil
        updatingConfiguration = false
        if let old { Task { try? await old.stopCapture() } }
    }

    @objc private func quit() {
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
        statusLabel.stringValue = "Connecting…"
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
                    self.stopButton.isEnabled = true
                    self.statusLabel.stringValue = "Viewing window"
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

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
