//
//  HDMainView.swift
//  Heimdall
//
//  The main window: how long to block, what's on the list, start. Actions go to the
//  existing AppController (addBlock:, showDomainList:, showPermanentBlock:); the duration
//  is the same "BlockDuration" setting (minutes) the block reads.
//

import SwiftUI
import AppKit

final class HDMainModel: ObservableObject {
    @Published var minutes: Int = 60
    @Published var maxMinutes: Int = 1440
    @Published var siteCount: Int = 0
    private var observer: NSObjectProtocol?

    init() {
        reload()
        observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.reload()
        }
    }

    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    func reload() {
        let d = UserDefaults.standard
        let max = d.integer(forKey: "MaxBlockLength")
        if maxMinutes != (max > 0 ? max : 1440) { maxMinutes = max > 0 ? max : 1440 }
        let m = d.integer(forKey: "BlockDuration")
        if minutes != m { minutes = m }
        let count = d.array(forKey: "Blocklist")?.count ?? 0
        if siteCount != count { siteCount = count }
    }

    func setMinutes(_ m: Int) {
        minutes = m
        UserDefaults.standard.set(m, forKey: "BlockDuration")
    }

    // A gentle curve from 1 minute: fine steps for short blocks, quick to reach the maximum.
    static let minimum = 1

    func position(for minutes: Int) -> Double {
        guard maxMinutes > Self.minimum else { return 0 }
        return sqrt(Double(max(0, minutes - Self.minimum)) / Double(maxMinutes - Self.minimum))
    }

    func minutes(at position: Double) -> Int {
        let raw = Double(Self.minimum) + Double(maxMinutes - Self.minimum) * position * position
        let step: Double = raw < 10 ? 1 : (raw < 60 ? 5 : (raw < 240 ? 15 : 30))
        return min(maxMinutes, max(Self.minimum, Int((raw / step).rounded() * step)))
    }
}

struct HDMainView: View {
    @ObservedObject var model: HDMainModel
    weak var actions: NSObject?

    private func send(_ selector: String) {
        actions?.perform(NSSelectorFromString(selector), with: nil)
    }

    var body: some View {
        VStack(spacing: 24) {
            HDIcon(guarding: false)
                .frame(width: 88, height: 88)
                .accessibilityHidden(true)

            VStack(spacing: 10) {
                Text("Block for")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.secondary)
                Text(hdDurationText(minutes: model.minutes))
                    .font(.system(size: 36, weight: .semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(.snappy, value: model.minutes)
                Slider(value: Binding(get: { model.position(for: model.minutes) },
                                      set: { model.setMinutes(model.minutes(at: $0)) }),
                       in: 0...1)
                    .tint(HD.accent)
                    .accessibilityLabel(Text("Block duration"))
                    .accessibilityValue(Text(hdDurationText(minutes: model.minutes)))
                HStack {
                    Text(hdDurationText(minutes: HDMainModel.minimum))
                    Spacer()
                    Text(hdDurationText(minutes: model.maxMinutes))
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            HStack {
                // count only: never a domain on screen
                Text(model.siteCount == 1 ? "Blocking 1 site" : "Blocking \(model.siteCount) sites")
                Spacer()
                Button("Edit list") { send("showDomainList:") }
                    .buttonStyle(.link)
            }
            .hdCard(cornerRadius: 14)

            VStack(spacing: 10) {
                Button {
                    send("addBlock:")
                } label: {
                    Text("Start Block").frame(maxWidth: .infinity)
                }
                .hdPrimaryButton()
                .keyboardShortcut(.defaultAction)
                .disabled(model.minutes <= 0 || model.siteCount == 0)

                Button("Make it permanent\u{2026}") { send("showPermanentBlock:") }
                    .buttonStyle(.plain)
                    .foregroundStyle(HD.accent)
                    .padding(.vertical, 6)
            }
        }
        .padding(.horizontal, 36)
        .padding(.top, 20)
        .padding(.bottom, 28)
        .frame(width: HD.windowWidth)
        .fixedSize(horizontal: false, vertical: true)
    }
}

@objc final class HDMainWindow: NSObject {
    private static var model = HDMainModel()

    /// Replaces the main window's old controls with the SwiftUI interface.
    @objc static func install(in window: NSWindow, actions: NSObject) {
        hdHost(HDMainView(model: model, actions: actions), in: window)
        window.title = "Heimdall"
        model.reload()
    }
}
