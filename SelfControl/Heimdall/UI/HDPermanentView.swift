//
//  HDPermanentView.swift
//  Heimdall
//
//  The Permanent Block window and the buried Exceptions window
//  (Documentation/PermanentBlockDesign.md sections 3-7). Turning it on needs a typed
//  sentence; adding to it is instant; anything that weakens it (Exceptions, turning the
//  Private Relay option off) goes through SCChallengeSheet. No domain is shown unless the
//  user asks (Show), and never the subscribed lists' contents.
//

import SwiftUI
import AppKit

private let confirmPhrase = "I understand this block is permanent"

final class HDPermanentModel: ObservableObject {
    @Published var status: [String: Any] = [:]
    @Published var myDomains: [[String: Any]]? = nil   // [{domain, trialEndsAt?}]; nil = hidden
    @Published var checkResult = ""
    @Published var message = ""
    @Published var busy = false
    weak var window: NSWindow?

    var enabled: Bool { status["enabled"] as? Bool ?? false }
    /// The helper answered but was busy (right after a restart it can take ~20 s to start).
    var helperBusy: Bool { status["busy"] as? Bool ?? false }
    private var busyRetries = 0
    var sources: [[String: Any]] { status["sources"] as? [[String: Any]] ?? [] }
    func count(_ key: String) -> Int { (status[key] as? NSNumber)?.intValue ?? 0 }
    var blocksPrivateRelay: Bool { status["blockPrivateRelay"] as? Bool ?? false }

    func refresh() {
        SCPermanentClient.shared().fetchStatus { [weak self] status in
            guard let self else { return }
            self.status = (status as? [String: Any]) ?? [:]
            if self.helperBusy {
                // keep asking for about a minute, then leave it to the user
                self.busyRetries += 1
                if self.busyRetries <= 20 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.refresh() }
                }
                return
            }
            self.busyRetries = 0
            if self.myDomains != nil { self.loadMyDomains() }
        }
    }

    func loadMyDomains() {
        SCPermanentClient.shared().fetchManualDomainEntries { [weak self] entries in
            guard let self else { return }
            if let entries {
                self.myDomains = entries as? [[String: Any]] ?? []
                return
            }
            // an older helper (before trials): plain domains, none on trial
            SCPermanentClient.shared().fetchManualDomains { [weak self] domains in
                guard let self else { return }
                if let domains {
                    self.myDomains = domains.map { ["domain": $0] }
                } else {
                    self.myDomains = []
                    self.message = NSLocalizedString("Couldn't load your domains. The helper may be from an older version: restart the Mac and try again.", comment: "")
                }
            }
        }
    }

    /// Asks the helper whether one name is blocked; shows only the verdict and which list.
    func check(_ input: String) {
        var host = input.trimmingCharacters(in: .whitespaces)
        if let r = host.range(of: "://") { host = String(host[r.upperBound...]) }
        if let r = host.firstIndex(where: { $0 == "/" || $0 == ":" }) { host = String(host[..<r]) }
        guard let d = SCBlocklistParser.normalizedDomain(host) else {
            checkResult = NSLocalizedString("That isn't a valid domain name.", comment: ""); return
        }
        checkResult = NSLocalizedString("Checking\u{2026}", comment: "")
        SCPermanentClient.shared().checkHostname(d) { [weak self] result in
            guard let self else { return }
            let verdict = result?["verdict"] as? String
            let by = result?["by"] as? String ?? ""
            switch verdict {
            case "blocked":
                self.checkResult = by == "your domains"
                    ? String(format: NSLocalizedString("%@ is blocked by your own domains.", comment: ""), d)
                    : String(format: NSLocalizedString("%@ is blocked by the list %@.", comment: ""), d, by)
            case "allowed":
                self.checkResult = by == "removed"
                    ? String(format: NSLocalizedString("%@ is allowed: you unblocked it.", comment: ""), d)
                    : String(format: NSLocalizedString("%@ is allowed: it's protected.", comment: ""), d)
            case "notBlocked":
                self.checkResult = String(format: NSLocalizedString("%@ isn't blocked by the permanent block.", comment: ""), d)
            case "busy":
                self.checkResult = NSLocalizedString("The helper is busy updating. Try again in a moment.", comment: "")
            default:
                self.checkResult = NSLocalizedString("Couldn't check. The helper may be from an older version: restart the Mac and try again.", comment: "")
            }
        }
    }

    func apply(_ changes: [String: Any], doing: String, done: (() -> Void)? = nil) {
        busy = true
        message = doing
        SCPermanentClient.shared().applyChanges(changes) { [weak self] error in
            guard let self else { return }
            self.busy = false
            if let error = error as NSError? {
                self.message = ""
                if error.code != 1, let window = self.window {   // 1 = password prompt cancelled
                    NSAlert(error: SCUIUtilities.localizedError(error)).beginSheetModal(for: window)
                }
            } else {
                self.message = NSLocalizedString("Done.", comment: "")
                done?()
            }
            self.refresh()
        }
    }

    /// Runs the waiting-and-typing challenge first; `then` only if it was passed.
    func challenge(_ action: String, then: @escaping () -> Void) {
        guard let window else { return }
        SCChallengeSheet.run(on: window, action: action) { passed in if passed { then() } }
    }

    /// The current blocklist, reduced to plain domains (IPs and ports stay with timed blocks).
    func currentBlocklistDomains() -> [String] {
        var out: [String] = []
        for case let entry as String in UserDefaults.standard.array(forKey: "Blocklist") ?? [] {
            var host = entry
            if let r = host.range(of: "://") { host = String(host[r.upperBound...]) }
            if let r = host.firstIndex(of: "/") { host = String(host[..<r]) }
            if let r = host.firstIndex(of: ":") { host = String(host[..<r]) }
            if let d = SCBlocklistParser.normalizedDomain(host), !out.contains(d) { out.append(d) }
        }
        return out
    }
}

// MARK: - Permanent Block window

struct HDPermanentView: View {
    @ObservedObject var model: HDPermanentModel
    @State private var includeCurrent = true
    @State private var typed = ""
    @State private var listURL = ""
    @State private var newDomain = ""
    @State private var confirmRelay = false
    @State private var checkDomain = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                HDIcon(guarding: model.enabled).frame(width: 52, height: 52).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Permanent block").font(.title2.weight(.semibold))
                    Text(model.helperBusy ? NSLocalizedString("Heimdall is starting\u{2026}", comment: "")
                         : model.enabled ? onSummary : NSLocalizedString("Off", comment: ""))
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            if model.helperBusy {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Heimdall's helper is still starting up (this can take a little while after a restart). This window updates by itself.")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if model.enabled { onView } else { offView }
            if !model.message.isEmpty || model.busy {
                HStack(spacing: 8) {
                    if model.busy { ProgressView().controlSize(.small) }
                    Text(model.message).font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .padding(28)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        .alert("Stop iCloud Private Relay from bypassing the block?", isPresented: $confirmRelay) {
            Button("Turn On") { model.apply([SC_PERMANENT_CHANGE_BLOCK_PRIVATE_RELAY: true], doing: NSLocalizedString("Saving\u{2026}", comment: "")) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(relayExplanation)
        }
    }

    private var onSummary: String {
        let since = (model.status["enabledAt"] as? Date).map { DateFormatter.localizedString(from: $0, dateStyle: .medium, timeStyle: .none) } ?? ""
        let entries = model.count("blockedCount"), lists = model.sources.count
        return String(format: NSLocalizedString("On since %@ \u{2014} %d %@ blocked, from %d %@ and your own domains", comment: ""),
                      since, entries, entries == 1 ? "entry" : "entries", lists, lists == 1 ? "list" : "lists")
    }

    private var relayExplanation: String {
        NSLocalizedString("iCloud Private Relay is an Apple privacy feature for Safari. It sends your browsing through Apple's servers, which can also let Safari slip past the block.\n\nWith this option on, Safari can't use Private Relay while a block is active.\n\u{2022} What you give up: websites can see your internet address, and your internet provider can see which sites you visit, as on most networks.\n\u{2022} What stays the same: the pages themselves are still encrypted.\n\nYou can turn it off later, after the usual waiting period.", comment: "")
    }

    // turning it on
    private var offView: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("A permanent block has no end date and no stop button. It blocks the domains you choose and the blocklists you subscribe to, including every subdomain, and it stays on through restarts. You can add to it at any time; removing anything is possible but deliberately slow, and Heimdall Killer remains the emergency exit.")
                .fixedSize(horizontal: false, vertical: true)
            Toggle("Include the sites in my current blocklist", isOn: $includeCurrent)
            VStack(alignment: .leading, spacing: 6) {
                Text("To turn it on, type: \(confirmPhrase)").font(.callout).foregroundStyle(.secondary)
                TextField("Type the sentence above", text: $typed).textFieldStyle(.roundedBorder)
            }
            Button {
                var changes: [String: Any] = [SC_PERMANENT_CHANGE_ENABLE: true]
                if includeCurrent {
                    let domains = model.currentBlocklistDomains()
                    if !domains.isEmpty { changes[SC_PERMANENT_CHANGE_ADD_DOMAINS] = domains }
                }
                model.apply(changes, doing: NSLocalizedString("Turning on the permanent block\u{2026}", comment: "")) { typed = "" }
            } label: {
                Text("Turn On Permanent Block").frame(maxWidth: .infinity)
            }
            .hdPrimaryButton()
            .disabled(typed.trimmingCharacters(in: .whitespaces) != confirmPhrase || model.busy)
        }
    }

    // while it's on: only things that make it stronger
    private var onView: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Blocklists").font(.headline)
                Text("Updated daily. Paste a link to a hosts, domain or AdBlock list. A new list is on trial for 24 hours: you can remove it without waiting if it blocks too much.").font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if model.sources.isEmpty {
                    Text("No lists yet.").font(.callout).foregroundStyle(.secondary)
                }
                ForEach(Array(model.sources.enumerated()), id: \.offset) { _, source in
                    let url = source["url"] as? String ?? ""
                    VStack(alignment: .leading, spacing: 4) {
                        Text(url).font(.callout).lineLimit(1).truncationMode(.middle)
                        Text(sourceDetail(source)).font(.caption).foregroundStyle(.secondary)
                        if let end = source["trialEndsAt"] as? Date {
                            trialRow(until: end,
                                     remove: { model.apply([SC_PERMANENT_CHANGE_TRIAL_REMOVE_SOURCES: [url]], doing: NSLocalizedString("Removing the list\u{2026}", comment: "")) },
                                     commit: { model.apply([SC_PERMANENT_CHANGE_COMMIT_SOURCES: [url]], doing: NSLocalizedString("Saving\u{2026}", comment: "")) })
                        }
                    }
                }
                HStack {
                    TextField("https://\u{2026} or file:///\u{2026}", text: $listURL).textFieldStyle(.roundedBorder)
                    Button("Subscribe") {
                        let url = listURL.trimmingCharacters(in: .whitespaces)
                        guard !url.isEmpty else { return }
                        model.apply([SC_PERMANENT_CHANGE_ADD_SOURCES: [url]], doing: NSLocalizedString("Downloading the list\u{2026}", comment: "")) { listURL = "" }
                    }
                }
                Button("Update all lists now") {
                    model.apply([SC_PERMANENT_CHANGE_UPDATE_NOW: true], doing: NSLocalizedString("Updating all lists\u{2026}", comment: ""))
                }
                .buttonStyle(.link)
                .disabled(model.sources.isEmpty)
            }
            .hdCard()

            VStack(alignment: .leading, spacing: 10) {
                Text("Your own domains").font(.headline)
                HStack {
                    TextField("domain.example (subdomains too; 24-hour trial)", text: $newDomain).textFieldStyle(.roundedBorder)
                    Button("Block") {
                        guard let d = SCBlocklistParser.normalizedDomain(newDomain) else {
                            model.message = NSLocalizedString("That isn't a valid domain name.", comment: ""); return
                        }
                        model.apply([SC_PERMANENT_CHANGE_ADD_DOMAINS: [d]], doing: NSLocalizedString("Blocking\u{2026}", comment: "")) { newDomain = "" }
                    }
                }
                HStack {
                    Text(domainCountText).font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button(model.myDomains == nil ? "Show" : "Hide") {
                        if model.myDomains == nil { model.loadMyDomains() } else { model.myDomains = nil }
                    }
                    .buttonStyle(.link)
                    .disabled(model.count("manualCount") == 0)
                }
                if let domains = model.myDomains {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(domains.enumerated()), id: \.offset) { _, entry in
                            let d = entry["domain"] as? String ?? ""
                            VStack(alignment: .leading, spacing: 2) {
                                Text(d).font(.callout.monospaced()).textSelection(.enabled)
                                if let end = entry["trialEndsAt"] as? Date {
                                    trialRow(until: end,
                                             remove: { model.apply([SC_PERMANENT_CHANGE_TRIAL_REMOVE_DOMAINS: [d]], doing: NSLocalizedString("Removing\u{2026}", comment: "")) },
                                             commit: { model.apply([SC_PERMANENT_CHANGE_COMMIT_DOMAINS: [d]], doing: NSLocalizedString("Saving\u{2026}", comment: "")) })
                                }
                            }
                        }
                    }
                }
            }
            .hdCard()

            VStack(alignment: .leading, spacing: 10) {
                Text("Check a site").font(.headline)
                Text("See whether a site is blocked, and by which list. Nothing from the lists is shown.").font(.callout).foregroundStyle(.secondary)
                HStack {
                    TextField("domain.example", text: $checkDomain).textFieldStyle(.roundedBorder)
                        .onSubmit { model.check(checkDomain) }
                    Button("Check") { model.check(checkDomain) }
                        .disabled(checkDomain.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if !model.checkResult.isEmpty {
                    Text(model.checkResult).font(.callout).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
            }
            .hdCard()

            VStack(alignment: .leading, spacing: 6) {
                Toggle("Stop iCloud Private Relay from bypassing the block", isOn: Binding(
                    get: { model.blocksPrivateRelay },
                    set: { on in
                        if on { confirmRelay = true }
                        else {
                            model.challenge(NSLocalizedString("let iCloud Private Relay bypass the block again", comment: "")) {
                                model.apply([SC_PERMANENT_CHANGE_BLOCK_PRIVATE_RELAY: false], doing: NSLocalizedString("Saving\u{2026}", comment: ""))
                            }
                        }
                    }))
                Text("Off by default. You'll see what it changes before it turns on.").font(.caption).foregroundStyle(.secondary)
            }
            .hdCard()
        }
    }

    private var domainCountText: String {
        let n = model.count("manualCount"), trial = model.count("manualOnTrialCount")
        var text = n == 1 ? NSLocalizedString("1 domain added by you", comment: "") : String(format: NSLocalizedString("%d domains added by you", comment: ""), n)
        if trial > 0 { text += String(format: NSLocalizedString(" \u{00B7} %d on trial", comment: ""), trial) }
        return text
    }

    /// "On trial until …" with the two ways out of the trial.
    private func trialRow(until end: Date, remove: @escaping () -> Void, commit: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Text(String(format: NSLocalizedString("On trial until %@", comment: ""),
                        DateFormatter.localizedString(from: end, dateStyle: .short, timeStyle: .short)))
                .font(.caption).foregroundStyle(.secondary)
            Spacer()
            Button("Remove", role: .destructive, action: remove).buttonStyle(.link).disabled(model.busy)
            Button("Commit now", action: commit).buttonStyle(.link).disabled(model.busy)
        }
    }

    private func sourceDetail(_ s: [String: Any]) -> String {
        var parts: [String] = []
        if let n = s["count"] as? NSNumber { parts.append("\(n.intValue) entries") }
        if let d = s["lastSuccess"] as? Date { parts.append("updated " + DateFormatter.localizedString(from: d, dateStyle: .short, timeStyle: .short)) }
        else { parts.append("not downloaded yet") }
        if let e = s["lastError"] as? String { parts.append("last problem: " + e) }
        return parts.joined(separator: " \u{00B7} ")
    }
}

// MARK: - Exceptions window (reachable only from Settings > Advanced)

struct HDExceptionsView: View {
    @ObservedObject var model: HDPermanentModel
    @State private var unblock = ""
    @State private var protect = ""
    @State private var selectedList = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Permanent block exceptions").font(.title2.weight(.semibold))
            Text("Each change here weakens your permanent block, so each one asks you to wait and then type a code. If you're here on an impulse, close this window: the feeling will pass.")
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(.secondary)

            group("Unblock a domain", hint: "It stays unblocked even if a list contains it.") {
                HStack {
                    TextField("domain.example", text: $unblock).textFieldStyle(.roundedBorder)
                    Button("Unblock\u{2026}") {
                        guard let d = SCBlocklistParser.normalizedDomain(unblock) else { NSSound.beep(); return }
                        model.challenge(NSLocalizedString("unblock a domain", comment: "")) {
                            model.apply([SC_PERMANENT_CHANGE_REMOVE_DOMAINS: [d]], doing: NSLocalizedString("Saving\u{2026}", comment: "")) { unblock = "" }
                        }
                    }
                }
            }

            group("Unsubscribe from a list", hint: nil) {
                HStack {
                    Picker("", selection: $selectedList) {
                        ForEach(model.sources.compactMap { $0["url"] as? String }, id: \.self) { Text($0).lineLimit(1).truncationMode(.middle).tag($0) }
                    }
                    .labelsHidden()
                    Button("Unsubscribe\u{2026}") {
                        guard !selectedList.isEmpty else { NSSound.beep(); return }
                        let url = selectedList
                        model.challenge(NSLocalizedString("unsubscribe from a blocklist", comment: "")) {
                            model.apply([SC_PERMANENT_CHANGE_REMOVE_SOURCES: [url]], doing: NSLocalizedString("Saving\u{2026}", comment: ""))
                        }
                    }
                }
                .disabled(model.sources.isEmpty)
            }

            group("Protect a domain", hint: "Never blocked by a list, e.g. your bank or work tools.") {
                HStack {
                    TextField("domain.example", text: $protect).textFieldStyle(.roundedBorder)
                    Button("Protect\u{2026}") {
                        guard let d = SCBlocklistParser.normalizedDomain(protect) else { NSSound.beep(); return }
                        model.challenge(NSLocalizedString("protect a domain from being blocked", comment: "")) {
                            model.apply([SC_PERMANENT_CHANGE_ADD_PROTECTED: [d]], doing: NSLocalizedString("Saving\u{2026}", comment: "")) { protect = "" }
                        }
                    }
                }
            }

            if !model.message.isEmpty {
                Text(model.message).font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(28)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: model.sources.count) { _, _ in selectedList = model.sources.first?["url"] as? String ?? "" }
    }

    private func group<C: View>(_ title: String, hint: String?, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            if let hint { Text(hint).font(.caption).foregroundStyle(.secondary) }
            content()
        }
        .hdCard()
    }
}

// MARK: - Window controllers (called from Objective-C)

@objc final class HDPermanentWindows: NSObject, NSWindowDelegate {
    @objc static let shared = HDPermanentWindows()
    private let model = HDPermanentModel()
    private var permanentWindow: NSWindow?
    private var exceptionsWindow: NSWindow?

    private func makeWindow(title: String) -> NSWindow {
        let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: true)
        w.title = title
        w.isReleasedWhenClosed = false
        w.delegate = self
        return w
    }

    @objc func showPermanentBlock() {
        if permanentWindow == nil {
            let w = makeWindow(title: NSLocalizedString("Permanent Block", comment: ""))
            hdHost(HDPermanentView(model: model), in: w)
            permanentWindow = w
        }
        model.window = permanentWindow
        permanentWindow?.center()
        permanentWindow?.makeKeyAndOrderFront(nil)
        model.message = ""
        model.refresh()
    }

    @objc func showExceptions() {
        if exceptionsWindow == nil {
            let w = makeWindow(title: NSLocalizedString("Permanent Block Exceptions", comment: ""))
            hdHost(HDExceptionsView(model: model), in: w)
            exceptionsWindow = w
        }
        model.window = exceptionsWindow
        exceptionsWindow?.center()
        exceptionsWindow?.makeKeyAndOrderFront(nil)
        model.message = ""
        model.refresh()
    }

    // your own domains are hidden again whenever a window closes
    func windowWillClose(_ notification: Notification) {
        model.myDomains = nil
    }
}
