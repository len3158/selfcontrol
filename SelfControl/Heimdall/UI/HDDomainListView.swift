//
//  HDDomainListView.swift
//  Heimdall
//
//  The list of sites a timed block blocks (or, as an allowlist, the only ones it allows).
//  The list is the same "Blocklist" setting as before; DomainListWindowController keeps the
//  allowlist warning and the importers, and tells the view when a block makes it read-only
//  (during a block, sites can only be added from the timer window).
//

import SwiftUI
import AppKit

@objc final class HDDomainListModel: NSObject, ObservableObject {
    @Published var entries: [String] = []
    @Published var allowlist = false
    @objc var readOnly: Bool = false { willSet { objectWillChange.send() } }
    private var observer: NSObjectProtocol?

    override init() {
        super.init()
        reload()
        observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.reload()
        }
    }

    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    @objc func reload() {
        let d = UserDefaults.standard
        let list = (d.array(forKey: "Blocklist") as? [String] ?? []).filter { !$0.isEmpty }
        if entries != list { entries = list }
        let allow = d.bool(forKey: "BlockAsWhitelist")
        if allowlist != allow { allowlist = allow }
    }

    private func save(_ list: [String]) {
        entries = list
        UserDefaults.standard.set(list, forKey: "Blocklist")
        NotificationCenter.default.post(name: Notification.Name("SCConfigurationChangedNotification"), object: self)
    }

    /// Adds what was typed (a URL is reduced to its host; several entries at once are fine).
    /// Returns false when nothing usable was typed.
    @discardableResult func add(_ raw: String) -> Bool {
        let cleaned = SCMiscUtilities.cleanBlocklistEntry(raw).filter { !$0.isEmpty }
        guard !cleaned.isEmpty else { return false }
        var list = entries
        for e in cleaned where !list.contains(e) { list.append(e) }
        save(list)
        return true
    }

    func replace(at index: Int, with raw: String) {
        guard entries.indices.contains(index) else { return }
        var list = entries
        let cleaned = SCMiscUtilities.cleanBlocklistEntry(raw).filter { !$0.isEmpty && !list.contains($0) }
        list.remove(at: index)
        list.insert(contentsOf: cleaned, at: index)
        save(list)
    }

    func remove(_ entry: String) {
        save(entries.filter { $0 != entry })
    }

    /// Whether the block can act on this entry: a domain, or an IPv4 address (with an
    /// optional /mask), each with an optional :port.
    static func isValid(_ entry: String) -> Bool {
        var host = entry.lowercased()
        var hasMask = false
        if let slash = host.firstIndex(of: "/") { hasMask = true; host = String(host[..<slash]) }
        if let colon = host.firstIndex(of: ":") { host = String(host[..<colon]) }
        if host == "*" { return entry.contains(":") }   // "*:port" blocks a port everywhere
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        let isIP = parts.count == 4 && parts.allSatisfy { p in Int(p).map { (0...255).contains($0) && String($0) == p } ?? false }
        if isIP { return true }
        return !hasMask && SCBlocklistParser.normalizedDomain(host) != nil
    }
}

struct HDDomainListView: View {
    @ObservedObject var model: HDDomainListModel
    weak var controller: NSObject?
    @State private var newEntry = ""
    @State private var filter = ""
    @State private var editing: Int? = nil
    @State private var editText = ""
    @FocusState private var addFocused: Bool

    private func send(_ selector: String, _ arg: Any? = nil) {
        controller?.perform(NSSelectorFromString(selector), with: arg)
    }

    private var shown: [(Int, String)] {
        let all = Array(model.entries.enumerated())
        let f = filter.trimmingCharacters(in: .whitespaces).lowercased()
        return f.isEmpty ? all : all.filter { $0.1.lowercased().contains(f) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.allowlist ? "Allowlist" : "Blocklist").font(.title2.weight(.semibold))
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
            }

            if model.readOnly {
                Label("A block is running. You can add sites from the timer window, but nothing can be removed until it ends.", systemImage: "lock.fill")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .hdCard(cornerRadius: 12)
            } else {
                HStack(spacing: 10) {
                    TextField("Add a site, e.g. domain.example", text: $newEntry)
                        .textFieldStyle(.roundedBorder)
                        .focused($addFocused)
                        .onSubmit(addTyped)
                    Button("Add", action: addTyped)
                        .hdPrimaryButton()
                        .controlSize(.regular)
                        .disabled(newEntry.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }

            VStack(spacing: 0) {
                if model.entries.count > 12 {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("Filter", text: $filter).textFieldStyle(.plain)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    Divider()
                }
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if model.entries.isEmpty {
                            Text(model.allowlist ? "No sites allowed yet." : "No sites yet. Add one above, or import a starter list.")
                                .font(.callout).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity).padding(.vertical, 40)
                        }
                        ForEach(shown, id: \.1) { index, entry in
                            row(index: index, entry: entry)
                            Divider().padding(.leading, 14)
                        }
                    }
                }
                .frame(height: 260)
            }
            .modifier(HDListBackground())

            HStack {
                Menu("Import") {
                    Button("Common distracting sites") { send("importCommonDistractingWebsites:") }
                    Button("News & publications") { send("importNewsAndPublications:") }
                }
                .fixedSize()
                .disabled(model.readOnly)
                Spacer()
                Picker("", selection: Binding(get: { model.allowlist }, set: { send("setAllowlistFromUI:", NSNumber(value: $0)) })) {
                    Text("Blocklist").tag(false)
                    Text("Allowlist").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .disabled(model.readOnly)
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 16)
        .padding(.bottom, 24)
        .frame(width: HD.windowWidth)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { if model.entries.isEmpty && !model.readOnly { addFocused = true } }
    }

    private var subtitle: String {
        let n = model.entries.count
        let sites = n == 1 ? NSLocalizedString("1 site", comment: "") : String(format: NSLocalizedString("%d sites", comment: ""), n)
        return model.allowlist
            ? sites + NSLocalizedString(" \u{00B7} everything else is blocked during a block", comment: "")
            : sites + NSLocalizedString(" \u{00B7} subdomains are blocked too", comment: "")
    }

    private func addTyped() {
        if model.add(newEntry) { newEntry = "" } else { NSSound.beep() }
    }

    @ViewBuilder private func row(index: Int, entry: String) -> some View {
        HStack(spacing: 10) {
            if editing == index {
                TextField("", text: $editText)
                    .textFieldStyle(.plain)
                    .onSubmit {
                        let text = editText.trimmingCharacters(in: .whitespaces)
                        if text.isEmpty { model.remove(entry) } else if text != entry { model.replace(at: index, with: text) }
                        editing = nil
                    }
                    .onExitCommand { editing = nil }
            } else {
                Text(entry)
                    .lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(HDDomainListModel.isValid(entry) ? Color.primary : Color.red)
                    .help(HDDomainListModel.isValid(entry) ? "" : NSLocalizedString("Not a valid domain or IP address: it won't be blocked.", comment: ""))
                    .onTapGesture(count: 2) {
                        guard !model.readOnly else { return }
                        editText = entry; editing = index
                    }
            }
            Spacer(minLength: 8)
            if !model.readOnly {
                Button { model.remove(entry) } label: {
                    Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(NSLocalizedString("Remove", comment: ""))
                .accessibilityLabel(Text("Remove \(entry)"))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
    }
}

/// The list's panel: glass on macOS 26, a soft filled panel before.
private struct HDListBackground: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(.regular, in: .rect(cornerRadius: 14))
        } else {
            content.background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
        }
    }
}

@objc final class HDDomainListWindow: NSObject {
    @objc static func install(in window: NSWindow, model: HDDomainListModel, controller: NSObject) {
        hdHost(HDDomainListView(model: model, controller: controller), in: window)
    }
}
