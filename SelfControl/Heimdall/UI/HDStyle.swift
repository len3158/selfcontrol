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
/// the content changes (a hosting *controller* with preferredContentSize does that; a bare
/// hosting view would keep the window's old size and clip the content).
func hdHost<V: View>(_ view: V, in window: NSWindow) {
    let controller = NSHostingController(rootView: view)
    // a fixed window exactly the content's size, following it when the content changes
    controller.sizingOptions = [.preferredContentSize]
    window.styleMask.remove(.resizable)
    // the old windows reserved a bottom bar ("content border") that would cover the
    // bottom of the new content
    window.setAutorecalculatesContentBorderThickness(false, for: .minY)
    window.setContentBorderThickness(0, for: .minY)
    window.contentViewController = controller
    window.setContentSize(controller.view.fittingSize)
    window.titlebarAppearsTransparent = true
    window.isMovableByWindowBackground = true
}
