// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit

/// The image, toolbar and menu belong to one window. Navigation changes the image in place.
@MainActor
final class ScreenshotViewer: NSWindow {
    private let canvas = ScreenshotCanvas()
    private let previousButton = NSButton()
    private let nextButton = NSButton()
    private let position = NSTextField(labelWithString: "")
    private let unavailable = NSTextField(labelWithString: L10n.string("screenshots.unavailable"))
    let copyButton = NSButton()
    private let saveButton = NSButton()
    let pasteboard: NSPasteboard
    private var paging = ScreenshotPaging()
    private var urls: [URL] = []
    private var index = 0
    var currentURL: URL? { urls.indices.contains(index) ? urls[index] : nil }
    var imageView: NSImageView { canvas.picture }

    init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
        super.init(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 720),
            styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        collectionBehavior = .fullScreenPrimary
        let bar = NSStackView()
        bar.spacing = 8
        bar.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        func add(_ button: NSButton, _ symbol: String, _ label: String, _ action: Selector, text: Bool = false) {
            button.bezelStyle = .rounded
            button.title = text ? label : ""
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            button.imagePosition = text ? .imageLeading : .imageOnly
            button.toolTip = label
            button.setAccessibilityLabel(label)
            button.target = self
            button.action = action
            bar.addArrangedSubview(button)
        }
        add(previousButton, "chevron.left", L10n.string("screenshots.previous"), #selector(previous))
        position.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        position.alignment = .center
        position.widthAnchor.constraint(greaterThanOrEqualToConstant: 70).isActive = true
        bar.addArrangedSubview(position)
        add(nextButton, "chevron.right", L10n.string("screenshots.next"), #selector(next))
        let space = NSView()
        bar.addArrangedSubview(space)
        add(NSButton(), "minus.magnifyingglass", L10n.string("screenshots.zoomOut"), #selector(zoomOut))
        add(NSButton(), "arrow.down.right.and.arrow.up.left", L10n.string("screenshots.fit"), #selector(fit))
        add(NSButton(), "plus.magnifyingglass", L10n.string("screenshots.zoomIn"), #selector(zoomIn))
        let gap = NSView()
        bar.addArrangedSubview(gap)
        gap.widthAnchor.constraint(equalTo: space.widthAnchor).isActive = true
        add(copyButton, "doc.on.doc", L10n.string("screenshots.copyImage"), #selector(copyImage), text: true)
        add(saveButton, "square.and.arrow.down", L10n.string("screenshots.saveAs"), #selector(saveImage), text: true)

        let host = NSView()
        contentView = host
        for view in [bar, canvas, unavailable] {
            view.translatesAutoresizingMaskIntoConstraints = false
            host.addSubview(view)
        }
        unavailable.textColor = .white
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: host.topAnchor),
            bar.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            canvas.topAnchor.constraint(equalTo: bar.bottomAnchor),
            canvas.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            canvas.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            unavailable.centerXAnchor.constraint(equalTo: canvas.centerXAnchor),
            unavailable.centerYAnchor.constraint(equalTo: canvas.centerYAnchor),
        ])
        contentMinSize = NSSize(width: 720, height: 360)
        imageView.menu = makePreviewMenu()
        copyButton.widthAnchor.constraint(greaterThanOrEqualToConstant: copyButton.fittingSize.width).isActive = true
        center()
    }

    func display(_ url: URL, in files: [URL]) {
        guard let selected = files.firstIndex(of: url) else { return }
        urls = files
        index = selected
        updatePicture()
    }

    func updateFiles(_ files: [URL]) {
        guard isVisible, let url = currentURL else { return }
        guard files.contains(url) else { close(); return }
        display(url, in: files)
    }

    override func close() {
        super.close()
        imageView.image = nil
        urls = []
    }

    @objc private func previous() { move(by: -1) }
    @objc private func next() { move(by: 1) }
    @objc private func zoomOut() { canvas.magnification = max(1, canvas.magnification / 1.5) }
    @objc private func zoomIn() { canvas.magnification = min(canvas.maxMagnification, canvas.magnification * 1.5) }
    @objc private func fit() { canvas.magnification = 1 }

    func move(by offset: Int) {
        guard urls.indices.contains(index + offset) else { return }
        index += offset
        updatePicture()
    }

    private func updatePicture() {
        guard let currentURL else { return }
        title = currentURL.lastPathComponent
        position.stringValue = "\(index + 1) / \(urls.count)"
        previousButton.isEnabled = index > 0
        nextButton.isEnabled = index + 1 < urls.count
        fit()
        let image = NSImage(contentsOf: currentURL)
        imageView.image = image?.isValid == true ? image : nil
        imageView.setAccessibilityLabel(title)
        unavailable.isHidden = imageView.image != nil
        copyButton.isEnabled = imageView.image != nil
        saveButton.isEnabled = imageView.image != nil
        copyButton.title = L10n.string("screenshots.copyImage")
    }

    // A fitted scroll view has no scrollable range. Catch horizontal gestures before AppKit
    // routes them to the image, and leave all scrolling to the canvas when zoomed in.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .scrollWheel, attachedSheet == nil, canvas.magnification == 1,
            canvas.frame.contains(event.locationInWindow) {
            let offset = paging.step(x: event.scrollingDeltaX, y: event.scrollingDeltaY, phase: event.phase,
                momentum: event.momentumPhase, precise: event.hasPreciseScrollingDeltas, time: event.timestamp)
            if offset != 0 { move(by: offset) }
            return
        }
        super.sendEvent(event)
    }

    override func swipe(with event: NSEvent) {
        guard canvas.magnification == 1, event.deltaX != 0 else { super.swipe(with: event); return }
        move(by: event.deltaX < 0 ? 1 : -1)
    }

    // Handle the library's playback shortcuts before the main menu can seek the recording.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isKeyWindow, attachedSheet == nil else { return super.performKeyEquivalent(with: event) }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if modifiers.isEmpty {
            switch event.keyCode {
            case 123: previous()
            case 124: next()
            case 49, 53: performClose(nil)
            default: return super.performKeyEquivalent(with: event)
            }
            return true
        }
        if modifiers == .command {
            switch event.charactersIgnoringModifiers {
            case "c": copyImage()
            case "s": saveImage()
            case "0": fit()
            case "=", "+": zoomIn()
            case "-": zoomOut()
            default: return super.performKeyEquivalent(with: event)
            }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// At fit size a horizontal gesture pages once. When zoomed, scrolling pans the image instead.
private final class ScreenshotCanvas: NSScrollView {
    let picture = NSImageView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        backgroundColor = .black
        allowsMagnification = true
        minMagnification = 1
        maxMagnification = 8
        picture.imageScaling = .scaleProportionallyUpOrDown
        documentView = picture
    }

    required init?(coder: NSCoder) { fatalError("Programmatic views only") }

    override func layout() {
        super.layout()
        if picture.frame.size != contentView.frame.size { picture.setFrameSize(contentView.frame.size) }
    }
}

/// One page per swipe, including devices that send a stream of deltas without gesture phases.
struct ScreenshotPaging {
    private var distance: CGFloat = 0
    private var didStep = false
    private var lastTime: TimeInterval = 0

    mutating func step(x: CGFloat, y: CGFloat, phase: NSEvent.Phase, momentum: NSEvent.Phase, precise: Bool, time: TimeInterval) -> Int {
        guard momentum.isEmpty else { return 0 }
        if phase.contains(.began) || (phase.isEmpty && (!precise || time - lastTime > 0.2)) {
            distance = 0
            didStep = false
        }
        lastTime = time
        guard !didStep, abs(x) > abs(y) else { return 0 }
        distance += x
        guard abs(distance) >= (precise ? 40 : 1) else { return 0 }
        didStep = true
        return distance < 0 ? 1 : -1
    }
}
