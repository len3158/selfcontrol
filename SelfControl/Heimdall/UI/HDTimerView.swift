//
//  HDTimerView.swift
//  Heimdall
//
//  The window shown while a block runs: the mark turns from spade to triangle, the
//  countdown rolls, and the only actions add to the block. TimerWindowController keeps its
//  logic and feeds this view through HDTimerModel.
//

import SwiftUI
import AppKit

@objc final class HDTimerModel: NSObject, ObservableObject {
    @objc var timeText: String = "" { willSet { objectWillChange.send() } }
    @objc var subtitle: String = "" { willSet { objectWillChange.send() } }
    @objc var canAddOrExtend: Bool = true { willSet { objectWillChange.send() } }
    @objc var showStopManually: Bool = false { willSet { objectWillChange.send() } }
    @objc var notice: String = "" { willSet { objectWillChange.send() } }
}

struct HDTimerView: View {
    @ObservedObject var model: HDTimerModel
    weak var actions: NSObject?
    @State private var guarding = false

    private func send(_ selector: String) {
        actions?.perform(NSSelectorFromString(selector), with: nil)
    }

    var body: some View {
        VStack(spacing: 22) {
            HDIcon(guarding: guarding)
                .frame(width: 96, height: 96)
                .accessibilityHidden(true)
                .onAppear {
                    // the one transformation, once the window is on screen
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { guarding = true }
                }

            VStack(spacing: 6) {
                Text("On guard for another")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.secondary)
                HDRollingTime(text: model.timeText)
                    .frame(height: 76)
                    .accessibilityLabel(Text(model.timeText))
                Text(model.subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            if !model.notice.isEmpty {
                Text(model.notice)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .hdCard(cornerRadius: 12)
            }

            if model.canAddOrExtend {
                HStack(spacing: 12) {
                    Button { send("addToBlock:") } label: { Text("Add to list").frame(maxWidth: .infinity) }
                        .hdSecondaryButton()
                    Button { send("extendBlockTime:") } label: { Text("Extend\u{2026}").frame(maxWidth: .infinity) }
                        .hdSecondaryButton()
                }
            }

            if model.showStopManually {
                Button(role: .destructive) { send("killBlock:") } label: {
                    Text("Stop block manually").frame(maxWidth: .infinity)
                }
                .hdSecondaryButton()
            }

            // The permanent block can still grow (new lists, new domains) while a timed block runs.
            Button("Make it permanent\u{2026}") { HDPermanentWindows.shared.showPermanentBlock() }
                .buttonStyle(.plain)
                .foregroundStyle(HD.accent)
                .padding(.vertical, 2)
        }
        .padding(.horizontal, 36)
        .padding(.top, 20)
        .padding(.bottom, 28)
        .frame(width: HD.windowWidth)
        .fixedSize(horizontal: false, vertical: true)
    }
}

@objc final class HDTimerWindow: NSObject {
    @objc static func install(in window: NSWindow, model: HDTimerModel, actions: NSObject) {
        hdHost(HDTimerView(model: model, actions: actions), in: window)
        window.title = "Heimdall"
    }
}
