import AppKit
import Foundation

@MainActor
final class PermissionDragCardView: NSVisualEffectView, NSDraggingSource {
    enum CardPhase: Equatable {
        case idle
        case checking
        case waiting
        case added
        case dragFailed
        case fallback
    }

    private let bundleURL: URL
    private let copy: PermissionDragHelperCopy
    private let onClose: () -> Void
    private let onDragStarted: () -> Void
    private let onDragEnded: (Bool) -> Void
    private let onReopen: () -> Void

    private let fileSlotView = PermissionDragFileSlotView()
    private let iconView = NSImageView()
    private let filenameLabel = NSTextField(labelWithString: "")
    private let productLabel = NSTextField(labelWithString: "")
    private let gripLabel = NSTextField(labelWithString: "⠿")
    let hintLabel = NSTextField(labelWithString: "")
    let closeButton = PermissionDragFirstMouseButton()
    private let statusDot = NSView()
    private let statusLabel = NSTextField(labelWithString: "")
    let reopenButton = PermissionDragFirstMouseButton()

    private var statusLabelLeadingWithDot: NSLayoutConstraint?
    private var statusLabelLeadingWithoutDot: NSLayoutConstraint?

    private var dragStartPoint: NSPoint?
    private var dragStarted = false
    private(set) var phase: CardPhase = .idle

    init(
        bundleURL: URL,
        copy: PermissionDragHelperCopy,
        onClose: @escaping () -> Void,
        onDragStarted: @escaping () -> Void,
        onDragEnded: @escaping (Bool) -> Void,
        onReopen: @escaping () -> Void
    ) {
        self.bundleURL = bundleURL
        self.copy = copy
        self.onClose = onClose
        self.onDragStarted = onDragStarted
        self.onDragEnded = onDragEnded
        self.onReopen = onReopen
        super.init(frame: NSRect(origin: .zero, size: PermissionDragHelperGeometry.cardSize))
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isOpaque: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let border = NSBezierPath(
            roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
            xRadius: 14,
            yRadius: 14
        )
        border.lineWidth = 1
        NSColor.separatorColor.withAlphaComponent(0.45).setStroke()
        border.stroke()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        closeButton.contentTintColor = .secondaryLabelColor
        reopenButton.contentTintColor = .controlAccentColor
        gripLabel.textColor = NSColor.controlAccentColor.withAlphaComponent(0.85)
        fileSlotView.needsDisplay = true
        updateStatusAppearance()
        needsDisplay = true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let localPoint = convert(point, from: superview)
        guard bounds.contains(localPoint) else { return nil }
        if !closeButton.isHidden, closeButton.frame.contains(localPoint) {
            return closeButton
        }
        if !reopenButton.isHidden, reopenButton.frame.contains(localPoint) {
            return reopenButton
        }
        return self
    }

    override func mouseDown(with event: NSEvent) {
        dragStartPoint = convert(event.locationInWindow, from: nil)
        dragStarted = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard !dragStarted, let dragStartPoint else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard hypot(point.x - dragStartPoint.x, point.y - dragStartPoint.y) >= 4 else {
            return
        }
        dragStarted = true
        onDragStarted()
        startDrag(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        dragStartPoint = nil
        dragStarted = false
    }

    func setState(_ newState: CardPhase) {
        guard phase != newState else { return }
        phase = newState
        switch newState {
        case .idle:
            hintLabel.isHidden = false
            statusLabel.isHidden = true
            statusDot.isHidden = true
            reopenButton.isHidden = true
        case .checking:
            hintLabel.isHidden = true
            statusLabel.stringValue = copy.checking
            statusLabel.isHidden = false
            statusDot.isHidden = false
            reopenButton.isHidden = true
        case .waiting:
            hintLabel.isHidden = true
            statusLabel.stringValue = copy.waiting
            statusLabel.isHidden = false
            statusDot.isHidden = true
            reopenButton.isHidden = true
        case .added:
            hintLabel.isHidden = true
            statusLabel.stringValue = copy.added
            statusLabel.isHidden = false
            statusDot.isHidden = false
            reopenButton.isHidden = true
        case .dragFailed:
            hintLabel.isHidden = true
            statusLabel.stringValue = copy.dragFailed
            statusLabel.isHidden = false
            statusDot.isHidden = false
            reopenButton.isHidden = true
        case .fallback:
            hintLabel.isHidden = true
            statusLabel.isHidden = true
            statusDot.isHidden = true
            reopenButton.isHidden = false
        }
        statusLabelLeadingWithDot?.isActive = !statusDot.isHidden
        statusLabelLeadingWithoutDot?.isActive = statusDot.isHidden
        updateStatusAppearance()
        needsLayout = true
    }

    private func setup() {
        material = .popover
        blendingMode = .behindWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor.clear.cgColor

        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(copy.accessibilityLabel)
        setAccessibilityHelp(copy.hint)

        iconView.image = NSWorkspace.shared.icon(forFile: bundleURL.path)
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.wantsLayer = true
        iconView.layer?.cornerRadius = 9
        iconView.layer?.masksToBounds = true
        iconView.setAccessibilityElement(false)

        filenameLabel.stringValue = bundleURL.lastPathComponent
        filenameLabel.font = .systemFont(ofSize: 13.5, weight: .semibold)
        filenameLabel.textColor = .labelColor
        filenameLabel.lineBreakMode = .byTruncatingMiddle
        filenameLabel.maximumNumberOfLines = 1
        filenameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        filenameLabel.setAccessibilityElement(false)

        productLabel.stringValue = copy.product
        productLabel.font = .systemFont(ofSize: 11)
        productLabel.textColor = .secondaryLabelColor
        productLabel.lineBreakMode = .byTruncatingTail
        productLabel.maximumNumberOfLines = 1
        productLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        productLabel.setAccessibilityElement(false)

        gripLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        gripLabel.textColor = NSColor.controlAccentColor.withAlphaComponent(0.85)
        gripLabel.setContentHuggingPriority(.required, for: .horizontal)
        gripLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        gripLabel.setAccessibilityElement(false)

        hintLabel.stringValue = copy.hint
        hintLabel.font = .systemFont(ofSize: 12)
        hintLabel.textColor = .secondaryLabelColor
        hintLabel.lineBreakMode = .byTruncatingTail
        hintLabel.maximumNumberOfLines = 1
        hintLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        hintLabel.setAccessibilityElement(false)

        statusDot.wantsLayer = true
        statusDot.layer?.cornerRadius = 3
        statusDot.isHidden = true

        statusLabel.font = .systemFont(ofSize: 12, weight: .medium)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.maximumNumberOfLines = 1
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        statusLabel.setAccessibilityElement(false)
        statusLabel.isHidden = true

        configureCloseButton()
        configureReopenButton()

        let textStack = NSStackView(views: [filenameLabel, productLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 1
        textStack.translatesAutoresizingMaskIntoConstraints = false

        for view in [iconView, textStack, gripLabel] {
            view.translatesAutoresizingMaskIntoConstraints = false
            fileSlotView.addSubview(view)
        }

        for view in [fileSlotView, closeButton, hintLabel, statusDot, statusLabel, reopenButton] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        reopenButton.isHidden = true

        let leadingWithDot = statusLabel.leadingAnchor.constraint(
            equalTo: statusDot.trailingAnchor,
            constant: 6
        )
        let leadingWithoutDot = statusLabel.leadingAnchor.constraint(
            equalTo: leadingAnchor,
            constant: 12
        )
        statusLabelLeadingWithDot = leadingWithDot
        statusLabelLeadingWithoutDot = leadingWithoutDot

        NSLayoutConstraint.activate([
            closeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            closeButton.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            closeButton.widthAnchor.constraint(equalToConstant: 22),
            closeButton.heightAnchor.constraint(equalToConstant: 22),

            fileSlotView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            fileSlotView.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -8),
            fileSlotView.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            fileSlotView.heightAnchor.constraint(equalToConstant: 54),

            iconView.leadingAnchor.constraint(equalTo: fileSlotView.leadingAnchor, constant: 8),
            iconView.centerYAnchor.constraint(equalTo: fileSlotView.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 38),
            iconView.heightAnchor.constraint(equalToConstant: 38),

            gripLabel.trailingAnchor.constraint(equalTo: fileSlotView.trailingAnchor, constant: -10),
            gripLabel.centerYAnchor.constraint(equalTo: fileSlotView.centerYAnchor),

            textStack.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: gripLabel.leadingAnchor, constant: -8),
            textStack.centerYAnchor.constraint(equalTo: fileSlotView.centerYAnchor),

            hintLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            hintLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            hintLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),

            statusDot.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            statusDot.centerYAnchor.constraint(equalTo: hintLabel.centerYAnchor),
            statusDot.widthAnchor.constraint(equalToConstant: 6),
            statusDot.heightAnchor.constraint(equalToConstant: 6),

            leadingWithoutDot,
            statusLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            statusLabel.centerYAnchor.constraint(equalTo: hintLabel.centerYAnchor),

            reopenButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            reopenButton.centerYAnchor.constraint(equalTo: hintLabel.centerYAnchor),
            reopenButton.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 12),
        ])
    }

    private func configureCloseButton() {
        closeButton.isBordered = false
        closeButton.bezelStyle = .regularSquare
        closeButton.imagePosition = .imageOnly
        closeButton.image = NSImage(
            systemSymbolName: "xmark",
            accessibilityDescription: copy.close
        )
        closeButton.symbolConfiguration = NSImage.SymbolConfiguration(
            pointSize: 11,
            weight: .semibold
        )
        closeButton.contentTintColor = .secondaryLabelColor
        closeButton.target = self
        closeButton.action = #selector(closeTapped)
        closeButton.toolTip = copy.close
        closeButton.setAccessibilityLabel(copy.close)
    }

    private func configureReopenButton() {
        reopenButton.isBordered = false
        reopenButton.bezelStyle = .regularSquare
        reopenButton.title = copy.reopen
        reopenButton.font = .systemFont(ofSize: 12, weight: .medium)
        reopenButton.contentTintColor = .controlAccentColor
        reopenButton.target = self
        reopenButton.action = #selector(reopenTapped)
        reopenButton.toolTip = copy.reopen
        reopenButton.setAccessibilityLabel(copy.reopen)
    }

    private func updateStatusAppearance() {
        let color: NSColor
        switch phase {
        case .checking:
            color = .controlAccentColor
        case .added:
            color = .systemGreen
        case .dragFailed:
            color = .systemRed
        case .idle, .waiting, .fallback:
            color = .secondaryLabelColor
        }
        statusLabel.textColor = color
        effectiveAppearance.performAsCurrentDrawingAppearance {
            statusDot.layer?.backgroundColor = color.cgColor
        }
    }

    private func startDrag(with event: NSEvent) {
        let item = NSDraggingItem(pasteboardWriter: bundleURL as NSURL)
        let image = dragImage()
        let point = convert(event.locationInWindow, from: nil)
        let frame = NSRect(
            x: point.x - 20,
            y: point.y - 24,
            width: image.size.width,
            height: image.size.height
        )
        item.setDraggingFrame(frame, contents: image)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    private func dragImage() -> NSImage {
        let filename = bundleURL.lastPathComponent
        let font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        let measured = (filename as NSString).size(withAttributes: [.font: font]).width
        let textWidth = min(160, ceil(measured))
        let size = NSSize(width: 40 + 8 + textWidth + 10, height: 48)
        return NSImage(size: size, flipped: false) { [bundleURL] rect in
            let background = NSBezierPath(
                roundedRect: rect.insetBy(dx: 0.5, dy: 0.5),
                xRadius: 10,
                yRadius: 10
            )
            NSColor.windowBackgroundColor.setFill()
            background.fill()
            NSColor.separatorColor.setStroke()
            background.lineWidth = 1
            background.stroke()

            let icon = NSWorkspace.shared.icon(forFile: bundleURL.path)
            icon.draw(
                in: NSRect(x: 4, y: 4, width: 40, height: 40),
                from: .zero,
                operation: .sourceOver,
                fraction: 1
            )
            let textRect = NSRect(
                x: 52,
                y: (size.height - 16) / 2,
                width: size.width - 52 - 8,
                height: 16
            )
            (filename as NSString).draw(
                in: textRect,
                withAttributes: [
                    .font: font,
                    .foregroundColor: NSColor.labelColor,
                ]
            )
            return true
        }
    }

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        .copy
    }

    func draggingSession(
        _ session: NSDraggingSession,
        endedAt screenPoint: NSPoint,
        operation: NSDragOperation
    ) {
        onDragEnded(operation.contains(.copy))
    }

    @objc private func closeTapped() {
        onClose()
    }

    @objc private func reopenTapped() {
        onReopen()
    }
}

@MainActor
final class PermissionDragFileSlotView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let path = NSBezierPath(
            roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
            xRadius: 10,
            yRadius: 10
        )
        NSColor.controlBackgroundColor.withAlphaComponent(0.75).setFill()
        path.fill()
        NSColor.controlAccentColor.withAlphaComponent(0.35).setStroke()
        path.lineWidth = 1
        path.setLineDash([3, 2], count: 2, phase: 0)
        path.stroke()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

@MainActor
final class PermissionDragFirstMouseButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
}
