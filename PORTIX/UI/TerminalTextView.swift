import AppKit
import SwiftUI

struct TerminalTextView: NSViewRepresentable {
    let attributedText: NSAttributedString
    let selectedRange: NSRange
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

        let textView = NSTextView()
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
        guard let textView = scrollView.documentView as? NSTextView else { return }
        let coordinator = context.coordinator
        coordinator.scrollStateBinding = $scrollState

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
        }

        if selectedRange.location != NSNotFound,
           selectedRange.location + selectedRange.length <= attributedText.length,
           textView.selectedRange() != selectedRange {
            textView.setSelectedRange(selectedRange)
        }

        coordinator.lastRevision = scrollRevision
        coordinator.lastObservedScrollState = scrollState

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
        weak var textView: NSTextView?
        var scrollStateBinding: Binding<TerminalScrollState>?
        var boundsObserver: NSObjectProtocol?
        var ignoreBoundsChanges = false
        var lastObservedScrollState: TerminalScrollState = .following
        var lastLength = -1
        var lastRevision = -1

        func attach(
            scrollView: NSScrollView,
            textView: NSTextView,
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
