import AppKit
import SwiftUI

struct TerminalTextView: NSViewRepresentable {
    let attributedText: NSAttributedString
    let selectedRange: NSRange
    let cursor: TerminalCursorSnapshot
    let applicationCursorKeys: Bool
    let isCursorVisible: Bool
    let inputEnabled: Bool
    let inputConfiguration: TerminalInputConfiguration
    let onInput: (Data) -> Void
    @Binding var scrollState: TerminalScrollState
    let scrollRevision: Int

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = TerminalTheme.background
        scrollView.borderType = .noBorder

        let textView = TerminalCanvasTextView()
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = true
        textView.importsGraphics = false
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 18, height: 16)
        textView.isHorizontallyResizable = true
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.containerSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.textContainer?.lineFragmentPadding = 0
        textView.textStorage?.setAttributedString(attributedText)
        textView.configure(
            cursor: cursor,
            applicationCursorKeys: applicationCursorKeys,
            remoteCursorVisible: isCursorVisible,
            inputEnabled: inputEnabled,
            inputConfiguration: inputConfiguration,
            onInput: onInput
        )
        scrollView.documentView = textView

        scrollView.contentView.postsBoundsChangedNotifications = true
        context.coordinator.attach(
            scrollView: scrollView,
            textView: textView,
            scrollState: $scrollState
        )
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? TerminalCanvasTextView else { return }
        let coordinator = context.coordinator
        coordinator.scrollStateBinding = $scrollState

        let becameInputEnabled = inputEnabled && !coordinator.lastInputEnabled
        coordinator.lastInputEnabled = inputEnabled
        textView.configure(
            cursor: cursor,
            applicationCursorKeys: applicationCursorKeys,
            remoteCursorVisible: isCursorVisible,
            inputEnabled: inputEnabled,
            inputConfiguration: inputConfiguration,
            onInput: onInput
        )

        let previousOrigin = scrollView.contentView.bounds.origin
        let textChanged = textView.textStorage?.isEqual(to: attributedText) != true
        let stateChanged = coordinator.lastObservedScrollState != scrollState
        let revisionChanged = coordinator.lastRevision != scrollRevision
        let shouldFollowBottom = scrollState == .following && (textChanged || stateChanged)
        let shouldRestoreViewport = textChanged && scrollState != .following

        if textChanged {
            coordinator.ignoreBoundsChanges = true
            textView.textStorage?.setAttributedString(attributedText)
            if selectedRange.location != NSNotFound,
               selectedRange.location + selectedRange.length <= attributedText.length {
                textView.setSelectedRange(selectedRange)
            }
            coordinator.lastLength = attributedText.length
            textView.needsDisplay = true
        }

        if selectedRange.location != NSNotFound,
           selectedRange.location + selectedRange.length <= attributedText.length,
           textView.selectedRange() != selectedRange {
            textView.setSelectedRange(selectedRange)
        }

        coordinator.lastRevision = scrollRevision
        coordinator.lastObservedScrollState = scrollState

        if becameInputEnabled {
            DispatchQueue.main.async { [weak textView] in
                guard let textView, textView.isInputEnabled, let window = textView.window else { return }
                window.makeFirstResponder(textView)
            }
        }

        if shouldFollowBottom {
            coordinator.ignoreBoundsChanges = true
            DispatchQueue.main.async { [weak coordinator, weak scrollView] in
                guard let coordinator, let scrollView else { return }
                guard coordinator.scrollStateBinding?.wrappedValue == .following else {
                    coordinator.ignoreBoundsChanges = false
                    return
                }
                coordinator.scrollToBottom(scrollView)
                DispatchQueue.main.async {
                    coordinator.ignoreBoundsChanges = false
                }
            }
        } else if shouldRestoreViewport {
            coordinator.ignoreBoundsChanges = true
            DispatchQueue.main.async { [weak coordinator, weak scrollView] in
                guard let coordinator, let scrollView else { return }
                scrollView.layoutSubtreeIfNeeded()
                scrollView.contentView.scroll(to: previousOrigin)
                scrollView.reflectScrolledClipView(scrollView.contentView)
                DispatchQueue.main.async {
                    coordinator.ignoreBoundsChanges = false
                }
            }
        } else if revisionChanged, selectedRange.length > 0 {
            DispatchQueue.main.async { [weak textView, weak scrollView] in
                guard let textView, let scrollView else { return }
                scrollView.layoutSubtreeIfNeeded()
                textView.scrollRangeToVisible(selectedRange)
            }
        }
    }

    final class Coordinator {
        weak var scrollView: NSScrollView?
        weak var textView: TerminalCanvasTextView?
        var scrollStateBinding: Binding<TerminalScrollState>?
        var boundsObserver: NSObjectProtocol?
        var ignoreBoundsChanges = false
        var lastObservedScrollState: TerminalScrollState = .following
        var lastInputEnabled = false
        var lastLength = -1
        var lastRevision = -1

        func attach(
            scrollView: NSScrollView,
            textView: TerminalCanvasTextView,
            scrollState: Binding<TerminalScrollState>
        ) {
            self.scrollView = scrollView
            self.textView = textView
            self.scrollStateBinding = scrollState
            self.lastObservedScrollState = scrollState.wrappedValue
            boundsObserver = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: scrollView.contentView,
                queue: .main
            ) { [weak self] _ in
                self?.contentBoundsDidChange()
            }
        }

        deinit {
            if let boundsObserver {
                NotificationCenter.default.removeObserver(boundsObserver)
            }
        }

        private func contentBoundsDidChange() {
            guard !ignoreBoundsChanges,
                  let scrollView,
                  let binding = scrollStateBinding else {
                return
            }
            let atBottom = isAtBottom(scrollView)
            switch binding.wrappedValue {
            case .following where !atBottom:
                binding.wrappedValue = .detached
            case .detached where atBottom:
                binding.wrappedValue = .following
            default:
                break
            }
        }

        func scrollToBottom(_ scrollView: NSScrollView) {
            scrollView.layoutSubtreeIfNeeded()
            if let textView = scrollView.documentView as? NSTextView,
               let container = textView.textContainer {
                textView.layoutManager?.ensureLayout(for: container)
            }
            guard let documentView = scrollView.documentView else { return }
            let clipView = scrollView.contentView
            let targetY = max(0, documentView.frame.height - clipView.bounds.height)
            clipView.scroll(to: CGPoint(x: clipView.bounds.origin.x, y: targetY))
            scrollView.reflectScrolledClipView(clipView)
        }

        private func isAtBottom(_ scrollView: NSScrollView) -> Bool {
            guard let documentView = scrollView.documentView else { return true }
            let visibleRect = scrollView.documentVisibleRect
            return visibleRect.maxY >= documentView.frame.height - 4
        }
    }
}

final class TerminalCanvasTextView: NSTextView {
    var isInputEnabled = false
    var readClipboardString: () -> String? = {
        NSPasteboard.general.string(forType: .string)
    }
    var writeClipboardString: (String) -> Void = { string in
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(string, forType: .string)
    }

    private var terminalCursor = TerminalCursorSnapshot.origin
    private var applicationCursorKeys = false
    private var remoteCursorVisible = true
    private var inputConfiguration: TerminalInputConfiguration = .console
    private var inputHandler: ((Data) -> Void)?

    private var blinkTimer: Timer?
    private var blinkOn = true
    private var windowObservers: [NSObjectProtocol] = []

    private enum KeyCode {
        static let returnKey: UInt16 = 36
        static let keypadEnter: UInt16 = 76
        static let tab: UInt16 = 48
        static let backspace: UInt16 = 51
        static let escape: UInt16 = 53
        static let left: UInt16 = 123
        static let right: UInt16 = 124
        static let down: UInt16 = 125
        static let up: UInt16 = 126
    }

    convenience init() {
        let storage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        let container = NSTextContainer(
            size: NSSize(
                width: CGFloat.greatestFiniteMagnitude,
                height: CGFloat.greatestFiniteMagnitude
            )
        )
        storage.addLayoutManager(layoutManager)
        layoutManager.addTextContainer(container)
        self.init(frame: .zero, textContainer: container)
    }

    override init(frame frameRect: NSRect, textContainer container: NSTextContainer?) {
        super.init(frame: frameRect, textContainer: container)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    deinit {
        blinkTimer?.invalidate()
        for observer in windowObservers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    override var acceptsFirstResponder: Bool { true }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        updateCursorAnimation()
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        updateCursorAnimation()
        return resigned
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        for observer in windowObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        windowObservers.removeAll()

        if let window {
            let center = NotificationCenter.default
            windowObservers.append(
                center.addObserver(
                    forName: NSWindow.didBecomeKeyNotification,
                    object: window,
                    queue: .main
                ) { [weak self] _ in
                    self?.updateCursorAnimation()
                }
            )
            windowObservers.append(
                center.addObserver(
                    forName: NSWindow.didResignKeyNotification,
                    object: window,
                    queue: .main
                ) { [weak self] _ in
                    self?.updateCursorAnimation()
                }
            )
        }
        updateCursorAnimation()
    }

    override func mouseDown(with event: NSEvent) {
        if let window, window.firstResponder !== self {
            window.makeFirstResponder(self)
        }
        super.mouseDown(with: event)
    }

    func configure(
        cursor: TerminalCursorSnapshot,
        applicationCursorKeys: Bool,
        remoteCursorVisible: Bool,
        inputEnabled: Bool,
        inputConfiguration: TerminalInputConfiguration,
        onInput: @escaping (Data) -> Void
    ) {
        terminalCursor = cursor
        self.applicationCursorKeys = applicationCursorKeys
        self.remoteCursorVisible = remoteCursorVisible
        self.inputConfiguration = inputConfiguration
        inputHandler = onInput
        isInputEnabled = inputEnabled
        updateCursorAnimation()
    }

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            if handleClipboardKeyEquivalent(event) {
                return
            }
            super.keyDown(with: event)
            return
        }
        guard isInputEnabled else { return }

        if event.modifierFlags.contains(.control),
           let characters = event.charactersIgnoringModifiers,
           let first = characters.first,
           let code = TerminalInputEncoder.controlByte(for: first) {
            send(Data([code]))
            return
        }

        switch event.keyCode {
        case KeyCode.returnKey, KeyCode.keypadEnter:
            send(TerminalInputEncoder.bytes(
                for: .returnKey,
                configuration: inputConfiguration,
                applicationCursorKeys: applicationCursorKeys
            ))
            return
        case KeyCode.tab:
            send(TerminalInputEncoder.bytes(for: .tab, configuration: inputConfiguration))
            return
        case KeyCode.backspace:
            send(TerminalInputEncoder.bytes(for: .backspace, configuration: inputConfiguration))
            return
        case KeyCode.escape:
            send(TerminalInputEncoder.bytes(for: .escape, configuration: inputConfiguration))
            return
        case KeyCode.up:
            sendArrow(.up)
            return
        case KeyCode.down:
            sendArrow(.down)
            return
        case KeyCode.left:
            sendArrow(.left)
            return
        case KeyCode.right:
            sendArrow(.right)
            return
        default:
            break
        }

        if event.modifierFlags.contains(.control) {
            return
        }

        guard let characters = event.characters, !characters.isEmpty else {
            super.keyDown(with: event)
            return
        }
        let printable = TerminalInputEncoder.printableText(from: characters)
        guard !printable.isEmpty else { return }
        send(Data(printable.utf8))
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if handleClipboardKeyEquivalent(event) {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func validateUserInterfaceItem(
        _ item: NSValidatedUserInterfaceItem
    ) -> Bool {
        switch item.action {
        case #selector(copy(_:)):
            return selectedRange().length > 0
        case #selector(paste(_:)):
            return isInputEnabled
                && readClipboardString()?.isEmpty == false
        default:
            return super.validateUserInterfaceItem(item)
        }
    }

    @objc override func copy(_ sender: Any?) {
        let range = selectedRange()
        guard range.length > 0,
              let string = textStorage?.attributedSubstring(from: range).string,
              !string.isEmpty else {
            return
        }
        writeClipboardString(string)
    }

    @objc override func paste(_ sender: Any?) {
        guard isInputEnabled,
              let string = readClipboardString(),
              !string.isEmpty else {
            return
        }
        send(TerminalInputEncoder.pastedBytes(from: string, configuration: inputConfiguration))
    }

    private func handleClipboardKeyEquivalent(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown else { return false }
        let modifiers = event.modifierFlags.intersection([
            .command, .option, .control, .shift
        ])
        guard modifiers == .command,
              let key = event.charactersIgnoringModifiers?.lowercased() else {
            return false
        }

        switch key {
        case "c":
            guard selectedRange().length > 0 else { return false }
            copy(nil)
            return true
        case "v":
            guard isInputEnabled,
                  readClipboardString()?.isEmpty == false else {
                return false
            }
            paste(nil)
            return true
        default:
            return false
        }
    }

    private func sendArrow(_ arrow: TerminalArrowKey) {
        send(TerminalInputEncoder.bytes(
            for: .arrow(arrow),
            configuration: inputConfiguration,
            applicationCursorKeys: applicationCursorKeys
        ))
    }

    private func send(_ data: Data) {
        guard isInputEnabled, !data.isEmpty else { return }
        inputHandler?(data)
    }

    private var isActivelyFocused: Bool {
        isInputEnabled
            && remoteCursorVisible
            && window?.firstResponder === self
            && window?.isKeyWindow == true
    }

    private func updateCursorAnimation() {
        if isActivelyFocused {
            if blinkTimer == nil {
                blinkOn = true
                let timer = Timer(timeInterval: 0.55, repeats: true) { [weak self] _ in
                    guard let self else { return }
                    self.blinkOn.toggle()
                    self.needsDisplay = true
                }
                RunLoop.main.add(timer, forMode: .common)
                blinkTimer = timer
            }
        } else {
            blinkTimer?.invalidate()
            blinkTimer = nil
            blinkOn = true
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard isInputEnabled,
              remoteCursorVisible,
              let geometry = cursorGeometry() else {
            return
        }

        if isActivelyFocused {
            guard blinkOn else { return }
            TerminalTheme.cursorFocused.setFill()
            NSBezierPath(rect: geometry.blockRect).fill()
            if let glyphRect = geometry.glyphRect, let offset = geometry.characterOffset {
                drawCursorGlyph(at: glyphRect, characterOffset: offset)
            }
        } else {
            TerminalTheme.cursorInactive.withAlphaComponent(0.42).setFill()
            NSBezierPath(rect: geometry.blockRect).fill()
        }
    }

    private struct CursorGeometry {
        let blockRect: NSRect
        let glyphRect: NSRect?
        let characterOffset: Int?
    }

    private func cursorGeometry() -> CursorGeometry? {
        guard let layoutManager, let textContainer, let textStorage else { return nil }
        layoutManager.ensureLayout(for: textContainer)

        let origin = textContainerOrigin
        let length = textStorage.length
        let string = textStorage.string as NSString
        let offset = min(max(0, terminalCursor.utf16Offset), length)
        let cellWidth = max(
            1,
            ("M" as NSString).size(withAttributes: [.font: TerminalTheme.regularFont]).width
        )
        let lineHeight = TerminalTheme.lineHeight

        func geometry(
            block: NSRect,
            glyph: NSRect?,
            characterOffset: Int?
        ) -> CursorGeometry {
            CursorGeometry(
                blockRect: block.offsetBy(dx: origin.x, dy: origin.y),
                glyphRect: glyph.map { $0.offsetBy(dx: origin.x, dy: origin.y) },
                characterOffset: characterOffset
            )
        }

        if length == 0 || layoutManager.numberOfGlyphs == 0 {
            let extra = layoutManager.extraLineFragmentRect
            let base = extra.height > 0
                ? extra
                : NSRect(
                    x: textContainer.lineFragmentPadding,
                    y: 0,
                    width: cellWidth,
                    height: lineHeight
                )
            return geometry(
                block: NSRect(x: base.minX, y: base.minY, width: cellWidth, height: lineHeight),
                glyph: nil,
                characterOffset: nil
            )
        }

        if offset < length {
            let unit = string.character(at: offset)
            if unit != 0x0A && unit != 0x0D {
                let glyphIndex = layoutManager.glyphIndexForCharacter(at: offset)
                let glyphRect = layoutManager.boundingRect(
                    forGlyphRange: NSRange(location: glyphIndex, length: 1),
                    in: textContainer
                )
                let lineRect = layoutManager.lineFragmentRect(
                    forGlyphAt: glyphIndex,
                    effectiveRange: nil
                )
                return geometry(
                    block: NSRect(
                        x: glyphRect.minX,
                        y: lineRect.minY,
                        width: max(glyphRect.width, cellWidth),
                        height: lineHeight
                    ),
                    glyph: glyphRect,
                    characterOffset: offset
                )
            }
        }

        if offset > 0 {
            let previous = offset - 1
            let unit = string.character(at: previous)
            if unit != 0x0A && unit != 0x0D {
                let glyphIndex = layoutManager.glyphIndexForCharacter(at: previous)
                let glyphRect = layoutManager.boundingRect(
                    forGlyphRange: NSRange(location: glyphIndex, length: 1),
                    in: textContainer
                )
                let lineRect = layoutManager.lineFragmentRect(
                    forGlyphAt: glyphIndex,
                    effectiveRange: nil
                )
                return geometry(
                    block: NSRect(
                        x: glyphRect.maxX,
                        y: lineRect.minY,
                        width: cellWidth,
                        height: lineHeight
                    ),
                    glyph: nil,
                    characterOffset: nil
                )
            }
        }

        if offset < length {
            let glyphIndex = layoutManager.glyphIndexForCharacter(at: offset)
            let lineRect = layoutManager.lineFragmentRect(
                forGlyphAt: glyphIndex,
                effectiveRange: nil
            )
            return geometry(
                block: NSRect(
                    x: lineRect.minX,
                    y: lineRect.minY,
                    width: cellWidth,
                    height: lineHeight
                ),
                glyph: nil,
                characterOffset: nil
            )
        }

        let extra = layoutManager.extraLineFragmentRect
        if extra.height > 0 {
            return geometry(
                block: NSRect(x: extra.minX, y: extra.minY, width: cellWidth, height: lineHeight),
                glyph: nil,
                characterOffset: nil
            )
        }
        return nil
    }

    private func drawCursorGlyph(at rect: NSRect, characterOffset: Int) {
        guard let textStorage, characterOffset < textStorage.length else { return }
        let string = (textStorage.string as NSString).substring(
            with: NSRange(location: characterOffset, length: 1)
        )
        guard let scalar = string.unicodeScalars.first,
              scalar.value > 0x20,
              scalar.value != 0x7F else {
            return
        }
        let font = textStorage.attribute(
            .font,
            at: characterOffset,
            effectiveRange: nil
        ) as? NSFont ?? TerminalTheme.regularFont
        (string as NSString).draw(
            at: rect.origin,
            withAttributes: [
                .font: font,
                .foregroundColor: TerminalTheme.cursorText
            ]
        )
    }
}
