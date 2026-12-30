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
        case helperDragFailed
        case fallback
    }

    private var items: [PermissionDragItem]
    private let copy: PermissionDragHelperCopy
    private let onClose: () -> Void
    private let onDragStarted: (Int) -> Void
    private let onDragEnded: (Int, Bool) -> Void
    private let onReopen: () -> Void
    private let onRevealHelper: ((URL) -> Void)?

    private var slotViews: [PermissionDragFileSlotView] = []
    private var gripLabels: [NSTextField] = []
    private var checkmarkViews: [NSImageView] = []
    let hintLabel = NSTextField(labelWithString: "")
    let closeButton = PermissionDragFirstMouseButton()
    private let statusDot = NSView()
    private let statusLabel = NSTextField(labelWithString: "")
    let reopenButton = PermissionDragFirstMouseButton()

    private var statusLabelLeadingWithDot: NSLayoutConstraint?
    private var statusLabelLeadingWithoutDot: NSLayoutConstraint?

    private var dragStartPoint: NSPoint?
    private var activeDragItemIndex: Int = 0
    private var dragStarted = false
    private(set) var phase: CardPhase = .idle

    var itemBundleURLs: [URL] { items.map(\.bundleURL) }
    var itemGrantedStates: [Bool] { items.map(\.isGranted) }

    init(
        items: [PermissionDragItem],
        copy: PermissionDragHelperCopy,
        onClose: @escaping () -> Void,
        onDragStarted: @escaping (Int) -> Void,
        onDragEnded: @escaping (Int, Bool) -> Void,
        onReopen: @escaping () -> Void,
        onRevealHelper: ((URL) -> Void)? = nil
    ) {
        self.items = items
        self.copy = copy
        self.onClose = onClose
        self.onDragStarted = onDragStarted
        self.onDragEnded = onDragEnded
        self.onReopen = onReopen
        self.onRevealHelper = onRevealHelper
        let size = PermissionDragHelperGeometry.cardSize(forItemCount: items.count)
        super.init(frame: NSRect(origin: .zero, size: size))
        setup()
    }

    convenience init(
        bundleURL: URL,
        copy: PermissionDragHelperCopy,
        onClose: @escaping () -> Void,
        onDragStarted: @escaping () -> Void,
        onDragEnded: @escaping (Bool) -> Void,
        onReopen: @escaping () -> Void
    ) {
        self.init(
            items: [
                PermissionDragItem(
                    id: "primary",
                    bundleURL: bundleURL,
                    subtitle: copy.product,
                    isGranted: false
                )
            ],
            copy: copy,
            onClose: onClose,
            onDragStarted: { _ in onDragStarted() },
            onDragEnded: { _, accepted in onDragEnded(accepted) },
            onReopen: onReopen
        )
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
        for gripLabel in gripLabels {
            gripLabel.textColor = NSColor.controlAccentColor.withAlphaComponent(0.85)
        }
        for slotView in slotViews {
            slotView.needsDisplay = true
        }
        updateStatusAppearance()
        needsDisplay = true
    }

    func slotIndex(at localPoint: NSPoint) -> Int {
        guard !slotViews.isEmpty else { return 0 }
        let frames = slotViews.map { $0.convert($0.bounds, to: self) }
        if let direct = frames.firstIndex(where: { $0.contains(localPoint) }) {
            return direct
        }
        return frames.indices.min {
            abs(frames[$0].midY - localPoint.y) < abs(frames[$1].midY - localPoint.y)
        } ?? 0
    }

    func updateItemGranted(at index: Int, granted: Bool) {
        guard items.indices.contains(index), items[index].isGranted != granted else { return }
        items[index].isGranted = granted
        gripLabels[index].isHidden = granted
        checkmarkViews[index].isHidden = !granted
        slotViews[index].isGranted = granted
        updateHint()
    }

    private func updateHint() {
        var hint = copy.hint
        if items.count == 2, items[0].id == "hid_helper", items[0].isGranted != items[1].isGranted {
            hint = items[0].isGranted ? copy.appOnly : copy.helperOnly
        }
        hintLabel.stringValue = hint
        setAccessibilityHelp(hint)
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
        let point = convert(event.locationInWindow, from: nil)
        dragStartPoint = point
        activeDragItemIndex = slotIndex(at: point)
        dragStarted = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard !dragStarted, let dragStartPoint, items.indices.contains(activeDragItemIndex) else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard hypot(point.x - dragStartPoint.x, point.y - dragStartPoint.y) >= 4 else {
            return
        }
        dragStarted = true
        onDragStarted(activeDragItemIndex)
        startDrag(with: event, itemIndex: activeDragItemIndex)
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
        case .helperDragFailed, .fallback:
            let title = newState == .helperDragFailed ? copy.showHelper : copy.reopen
            if reopenButton.title != title {
                reopenButton.title = title
            }
            if reopenButton.toolTip != title {
                reopenButton.toolTip = title
            }
            reopenButton.setAccessibilityLabel(title)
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
        updateHint()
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

        let slotsStack = NSStackView()
        slotsStack.orientation = .vertical
        slotsStack.alignment = .leading
        slotsStack.spacing = PermissionDragHelperGeometry.slotSpacing
        slotsStack.translatesAutoresizingMaskIntoConstraints = false

        var constraints: [NSLayoutConstraint] = []
        for item in items {
            let slotView = PermissionDragFileSlotView()
            slotView.isGranted = item.isGranted
            slotView.translatesAutoresizingMaskIntoConstraints = false

            let iconView = NSImageView()
            iconView.image = NSWorkspace.shared.icon(forFile: item.bundleURL.path)
            iconView.imageScaling = .scaleProportionallyUpOrDown
            iconView.wantsLayer = true
            iconView.layer?.cornerRadius = 9
            iconView.layer?.masksToBounds = true
            iconView.setAccessibilityElement(false)

            let filenameLabel = NSTextField(labelWithString: item.bundleURL.lastPathComponent)
            filenameLabel.font = .systemFont(ofSize: 13.5, weight: .semibold)
            filenameLabel.textColor = .labelColor
            filenameLabel.lineBreakMode = .byTruncatingMiddle
            filenameLabel.maximumNumberOfLines = 1
            filenameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            filenameLabel.setAccessibilityElement(false)

            let subtitleLabel = NSTextField(labelWithString: item.subtitle)
            subtitleLabel.font = .systemFont(ofSize: 11)
            subtitleLabel.textColor = .secondaryLabelColor
            subtitleLabel.lineBreakMode = .byTruncatingTail
            subtitleLabel.maximumNumberOfLines = 1
            subtitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            subtitleLabel.setAccessibilityElement(false)

            let gripLabel = NSTextField(labelWithString: "⠿")
            gripLabel.font = .systemFont(ofSize: 14, weight: .semibold)
            gripLabel.textColor = NSColor.controlAccentColor.withAlphaComponent(0.85)
            gripLabel.setContentHuggingPriority(.required, for: .horizontal)
            gripLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
            gripLabel.setAccessibilityElement(false)
            gripLabel.isHidden = item.isGranted

            let checkmarkView = NSImageView()
            checkmarkView.image = NSImage(
                systemSymbolName: "checkmark.circle.fill",
                accessibilityDescription: copy.added
            )
            checkmarkView.contentTintColor = .systemGreen
            checkmarkView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
            checkmarkView.setAccessibilityElement(false)
            checkmarkView.isHidden = !item.isGranted

            let textStack = NSStackView(views: [filenameLabel, subtitleLabel])
            textStack.orientation = .vertical
            textStack.alignment = .leading
            textStack.spacing = 1
            textStack.translatesAutoresizingMaskIntoConstraints = false

            for view in [iconView, textStack, gripLabel, checkmarkView] {
                view.translatesAutoresizingMaskIntoConstraints = false
                slotView.addSubview(view)
            }
            slotsStack.addArrangedSubview(slotView)
            slotViews.append(slotView)
            gripLabels.append(gripLabel)
            checkmarkViews.append(checkmarkView)

            constraints.append(contentsOf: [
                slotView.widthAnchor.constraint(equalTo: slotsStack.widthAnchor),
                slotView.heightAnchor.constraint(equalToConstant: PermissionDragHelperGeometry.slotHeight),

                iconView.leadingAnchor.constraint(equalTo: slotView.leadingAnchor, constant: 8),
                iconView.centerYAnchor.constraint(equalTo: slotView.centerYAnchor),
                iconView.widthAnchor.constraint(equalToConstant: 38),
                iconView.heightAnchor.constraint(equalToConstant: 38),

                gripLabel.trailingAnchor.constraint(equalTo: slotView.trailingAnchor, constant: -10),
                gripLabel.centerYAnchor.constraint(equalTo: slotView.centerYAnchor),

                checkmarkView.trailingAnchor.constraint(equalTo: slotView.trailingAnchor, constant: -10),
                checkmarkView.centerYAnchor.constraint(equalTo: slotView.centerYAnchor),
                checkmarkView.widthAnchor.constraint(equalToConstant: 18),
                checkmarkView.heightAnchor.constraint(equalToConstant: 18),

                textStack.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
                textStack.trailingAnchor.constraint(lessThanOrEqualTo: gripLabel.leadingAnchor, constant: -8),
                textStack.trailingAnchor.constraint(lessThanOrEqualTo: checkmarkView.leadingAnchor, constant: -8),
                textStack.centerYAnchor.constraint(equalTo: slotView.centerYAnchor),
            ])
        }

        for view in [slotsStack, closeButton, hintLabel, statusDot, statusLabel, reopenButton] {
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

        constraints.append(contentsOf: [
            closeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            closeButton.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            closeButton.widthAnchor.constraint(equalToConstant: 22),
            closeButton.heightAnchor.constraint(equalToConstant: 22),

            slotsStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            slotsStack.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -8),
            slotsStack.topAnchor.constraint(equalTo: topAnchor, constant: 10),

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
        NSLayoutConstraint.activate(constraints)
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
        case .idle, .waiting, .helperDragFailed, .fallback:
            color = .secondaryLabelColor
        }
        statusLabel.textColor = color
        effectiveAppearance.performAsCurrentDrawingAppearance {
            statusDot.layer?.backgroundColor = color.cgColor
        }
    }

    private func startDrag(with event: NSEvent, itemIndex: Int) {
        let bundleURL = items[itemIndex].bundleURL
        let item = NSDraggingItem(pasteboardWriter: bundleURL as NSURL)
        let image = dragImage(for: bundleURL)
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

    private func dragImage(for bundleURL: URL) -> NSImage {
        let filename = bundleURL.lastPathComponent
        let font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        let measured = (filename as NSString).size(withAttributes: [.font: font]).width
        let textWidth = min(240, ceil(measured) + 4)
        let size = NSSize(width: 40 + 8 + textWidth + 10, height: 48)
        return NSImage(size: size, flipped: false) { rect in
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
        onDragEnded(activeDragItemIndex, operation.contains(.copy))
    }

    @objc private func closeTapped() {
        onClose()
    }

    @objc private func reopenTapped() {
        if phase == .helperDragFailed, let helper = items.first, helper.id == "hid_helper" {
            if let onRevealHelper {
                onRevealHelper(helper.bundleURL)
            } else {
                NSWorkspace.shared.activateFileViewerSelecting([helper.bundleURL])
            }
        } else {
            onReopen()
        }
    }
}

@MainActor
final class PermissionDragFileSlotView: NSView {
    var isGranted = false {
        didSet {
            if oldValue != isGranted {
                needsDisplay = true
            }
        }
    }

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
        let strokeColor = isGranted
            ? NSColor.systemGreen.withAlphaComponent(0.55)
            : NSColor.controlAccentColor.withAlphaComponent(0.35)
        strokeColor.setStroke()
        path.lineWidth = 1
        if !isGranted {
            path.setLineDash([3, 2], count: 2, phase: 0)
        }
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
