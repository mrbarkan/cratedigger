import AppKit
import SwiftUI

extension View {
    /// Reached with Tab while Keyboard navigation is on in System Settings,
    /// and pressed with Return: Space plays and pauses everywhere in the app.
    /// SwiftUI gives a button with a style of its own no focus.
    ///
    /// `inRows` for the rows of a long list, which are made as they come into
    /// view: Tab takes them from the top down, all columns together.
    func deviceKeyFocus(inRows: Bool = false, _ press: @escaping () -> Void) -> some View {
        modifier(DeviceKeyFocus(inRows: inRows, press: press))
    }
}

private struct DeviceKeyFocus: ViewModifier {
    @Environment(\.carbon) private var theme
    @Environment(\.isEnabled) private var isEnabled
    @State private var isFocused = false
    let inRows: Bool
    let press: () -> Void

    func body(content: Content) -> some View {
        // Nothing is added for everybody else: a page can have thousands of ticks.
        let isReached = NSApp.isFullKeyboardAccessEnabled && isEnabled
        content
            // A key that goes off while it has the focus is taken away
            // without being told.
            .onChange(of: isReached) { if !$0 { isFocused = false } }
            .background { if isReached { DeviceKeyFocusArea(isFocused: $isFocused, inRows: inRows, press: press) } }
            .overlay {
                if isReached, isFocused {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(theme.pageInks.accent, lineWidth: 2)
                        .padding(-3)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }
}

private struct DeviceKeyFocusArea: NSViewRepresentable {
    @Binding var isFocused: Bool
    let inRows: Bool
    let press: () -> Void

    func makeNSView(context: Context) -> DeviceKeyFocusView { DeviceKeyFocusView() }

    func updateNSView(_ view: DeviceKeyFocusView, context: Context) {
        view.isInRows = inRows
        view.press = press
        view.focusChanged = { isFocused = $0 }
    }
}

/// Takes Tab from one control of a device to the next, over the area it lies
/// behind. SwiftUI leaves views like `DeviceKeyFocusView` out of the window's
/// own order, so the order is read from the area when Tab is pressed.
struct DevicePageTabStops: NSViewRepresentable {
    func makeNSView(context: Context) -> DevicePageTabArea { DevicePageTabArea() }
    func updateNSView(_ view: DevicePageTabArea, context: Context) {}
}

final class DevicePageTabArea: NSView {
    private var monitor: Any?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = window == nil ? nil : NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.takes(event) == true ? nil : event
        }
    }

    private func takes(_ event: NSEvent) -> Bool {
        guard event.keyCode == 48, NSApp.isFullKeyboardAccessEnabled,
              event.modifierFlags.isDisjoint(with: [.command, .control, .option]),
              let window, window.isKeyWindow, let content = window.contentView else { return false }
        let stops = stops(in: content)
        guard !stops.isEmpty else { return false }
        let isBack = event.modifierFlags.contains(.shift)
        // A field that is edited hands the focus to the window's editor.
        let focused = (window.firstResponder as? NSTextView)?.delegate as? NSView ?? window.firstResponder as? NSView
        let next: Int
        if let at = stops.firstIndex(where: { $0 === focused }) {
            next = (at + (isBack ? stops.count - 1 : 1)) % stops.count
        } else if (window.firstResponder as? NSText)?.isEditable == true {
            // A field elsewhere in the window keeps its own order.
            return false
        } else {
            next = isBack ? stops.count - 1 : 0
        }
        return window.makeFirstResponder(stops[next])
    }

    /// Everything here that takes the focus, in the order the pages are written
    /// in: SwiftUI keeps its views in the order it draws them.
    private func stops(in view: NSView) -> [NSView] {
        guard !view.isHidden else { return [] }
        if view is DeviceKeyFocusView || (view as? NSTextField)?.isEditable == true {
            let area = convert(bounds, to: nil), place = view.convert(view.bounds, to: nil)
            let isAcross = place.minX >= area.minX && place.maxX <= area.maxX
            return view.acceptsFirstResponder && isAcross ? [view] : []
        }
        let found = view.subviews.flatMap(stops)
        guard view is NSScrollView, found.allSatisfy({ ($0 as? DeviceKeyFocusView)?.isInRows == true }) else { return found }
        func place(_ stop: NSView) -> NSRect { stop.convert(stop.bounds, to: nil) }
        return found.sorted {
            let one = place($0), other = place($1)
            return abs(one.midY - other.midY) > 6 ? one.midY > other.midY : one.minX < other.minX
        }
    }
}

/// Holds the focus of the key drawn over it. Clicks go to that key.
final class DeviceKeyFocusView: NSView {
    var isInRows = false
    var press: () -> Void = {}
    var focusChanged: (Bool) -> Void = { _ in }

    override var acceptsFirstResponder: Bool { NSApp.isFullKeyboardAccessEnabled }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { false }

    override func becomeFirstResponder() -> Bool {
        focusChanged(true)
        // With the rows after it, which are made when they come into view.
        scrollToVisible(bounds.insetBy(dx: 0, dy: -80))
        return true
    }

    override func resignFirstResponder() -> Bool {
        focusChanged(false)
        return true
    }

    override func keyDown(with event: NSEvent) {
        let isReturn = event.keyCode == 36 || event.keyCode == 76
        if isReturn, !event.isARepeat { press() } else { super.keyDown(with: event) }
    }
}
