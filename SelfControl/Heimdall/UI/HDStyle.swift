//
//  HDStyle.swift
//  Heimdall
//
//  The shared look: calm and minimal, one night-blue accent, Liquid Glass on macOS 26
//  (standard materials and bordered controls on macOS 14-15).
//

import SwiftUI
import AppKit

enum HD {
    static let accent = Color(red: 0x2F / 255, green: 0x4A / 255, blue: 0x66 / 255)
    static let windowWidth: CGFloat = 460
}

extension View {
    /// A grouped area: a glass panel on macOS 26, a soft filled panel before.
    @ViewBuilder func hdCard(cornerRadius: CGFloat = 16) -> some View {
        if #available(macOS 26.0, *) {
            self.padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
        } else {
            self.padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: cornerRadius))
        }
    }

    /// The one main action of a screen.
    @ViewBuilder func hdPrimaryButton() -> some View {
        if #available(macOS 26.0, *) {
            self.buttonStyle(.glassProminent).tint(HD.accent).controlSize(.large)
        } else {
            self.buttonStyle(.borderedProminent).tint(HD.accent).controlSize(.large)
        }
    }

    /// Everything else.
    @ViewBuilder func hdSecondaryButton() -> some View {
        if #available(macOS 26.0, *) {
            self.buttonStyle(.glass).controlSize(.large)
        } else {
            self.buttonStyle(.bordered).controlSize(.large)
        }
    }
}

/// The Heimdall mark (Core Animation, so it can transform). `guarding` animates the change.
struct HDIcon: NSViewRepresentable {
    var guarding: Bool

    func makeNSView(context: Context) -> SCHeimdallIconView {
        let view = SCHeimdallIconView(frame: .zero)
        view.setGuarding(false, animated: false)
        return view
    }

    func updateNSView(_ view: SCHeimdallIconView, context: Context) {
        if view.guarding != guarding { view.setGuarding(guarding, animated: true) }
    }
}

/// The countdown whose digits roll when they change.
struct HDRollingTime: NSViewRepresentable {
    var text: String

    func makeNSView(context: Context) -> SCRollingTimeView {
        let view = SCRollingTimeView(frame: .zero)
        view.font = NSFont.monospacedDigitSystemFont(ofSize: 56, weight: .medium)
        return view
    }

    func updateNSView(_ view: SCRollingTimeView, context: Context) {
        if view.text != text { view.setText(text, animated: true) }
    }
}

/// "2 hours 30 minutes"-style text for a number of minutes.
func hdDurationText(minutes: Int) -> String {
    if minutes <= 0 { return NSLocalizedString("Off", comment: "no block duration") }
    let f = DateComponentsFormatter()
    f.allowedUnits = minutes >= 60 ? [.day, .hour, .minute] : [.minute]
    f.unitsStyle = .full
    f.zeroFormattingBehavior = .dropAll
    return f.string(from: TimeInterval(minutes * 60)) ?? "\(minutes) min"
}

/// Hosts a SwiftUI view in a window. The window takes the view's size and follows it when
/// the content changes.
///
/// Not through the hosting controller's sizingOptions: letting Auto Layout drive the window
/// frame from SwiftUI's size can loop on macOS 26 (the frame change invalidates the hosting
/// view's safe-area corner insets, which asks for another constraints pass, until AppKit
/// throws: a crash seen with two Heimdall windows open during a block). Instead the content
/// reports its size changes, and the window is resized once, after the layout pass.
/// Windows only change size when their content does (new rows, a message).
func hdHost<V: View>(_ view: V, in window: NSWindow) {
    let resizer = HDWindowResizer(window: window)
    // In a scroll view so a window clamped to a small screen can still show everything.
    let controller = NSHostingController(rootView: AnyView(ScrollView(.vertical) {
        view.background(GeometryReader { g in
            Color.clear
                .onAppear { resizer.contentChanged(g.size) }
                .onChange(of: g.size) { _, size in resizer.contentChanged(size) }
        })
    }.scrollBounceBehavior(.basedOnSize)))
    controller.sizingOptions = []
    resizer.hostingView = controller.view
    window.styleMask.remove(.resizable)
    // the old windows reserved a bottom bar ("content border") that would cover the
    // bottom of the new content
    window.setAutorecalculatesContentBorderThickness(false, for: .minY)
    window.setContentBorderThickness(0, for: .minY)
    window.contentViewController = controller
    window.titlebarAppearsTransparent = true
    window.isMovableByWindowBackground = true
    resizer.contentChanged(view.hdIdealSize())
    resizer.apply()
    objc_setAssociatedObject(window, &HDWindowResizer.key, resizer, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
}

private extension View {
    /// The view's own size, measured outside any window (for the first sizing).
    func hdIdealSize() -> CGSize { NSHostingView(rootView: self).fittingSize }
}

/// Keeps a window its SwiftUI content's size (never taller than the screen), top edge
/// fixed, resizing outside layout passes.
final class HDWindowResizer {
    static var key: UInt8 = 0
    weak var window: NSWindow?
    weak var hostingView: NSView?
    private var contentSize = CGSize.zero
    private var pending = false

    init(window: NSWindow) { self.window = window }

    func contentChanged(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        contentSize = size
        guard !pending else { return }
        pending = true
        DispatchQueue.main.async { [weak self] in
            self?.pending = false
            self?.apply()
        }
    }

    func apply() {
        guard let window, contentSize.width > 0 else { return }
        // the content sits below the transparent title bar
        let top = hostingView?.safeAreaInsets.top ?? 0
        let wanted = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: contentSize.width, height: contentSize.height + top)).size
        let maxHeight = (window.screen ?? NSScreen.main)?.visibleFrame.height ?? .greatestFiniteMagnitude
        let target = NSSize(width: wanted.width, height: min(wanted.height, maxHeight))
        var frame = window.frame
        guard abs(frame.width - target.width) > 0.5 || abs(frame.height - target.height) > 0.5 else { return }
        frame.origin.y += frame.height - target.height   // keep the top edge where it is
        frame.size = target
        window.setFrame(frame, display: true, animate: false)
    }
}

