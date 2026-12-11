//
//  HDScreenshots.swift
//  Heimdall
//
//  Only with -HDScreenshots <dir>: renders the main windows with sample data (example domains only) to
//  PNG files for the README, then quits. It never talks to the helper and writes no settings.
//
//      Heimdall.app/Contents/MacOS/Heimdall -HDScreenshots /path/to/dir \
//          -Blocklist '("example.com","news.example","video.example")' -BlockDuration 90
//
//  (the -Blocklist / -BlockDuration arguments override the user's settings for this run only)
//

import SwiftUI
import AppKit

@objc final class HDScreenshots: NSObject, NSApplicationDelegate {
    private static var keep: HDScreenshots?
    private let dir: URL
    private var windows: [(String, NSWindow)] = []

    private init(dir: URL) { self.dir = dir }

    /// Returns true (and runs the app until done) when launched with -HDScreenshots <dir>.
    @objc static func runIfRequested() -> Bool {
        guard let path = UserDefaults.standard.string(forKey: "HDScreenshots") else { return false }
        let shots = HDScreenshots(dir: URL(fileURLWithPath: path, isDirectory: true))
        keep = shots
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.delegate = shots
        app.run()
        return true
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for dark in [true, false] {
            NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let suffix = dark ? "dark" : "light"
            add("main-\(suffix)", HDMainView(model: HDMainModel(), actions: nil))
            add("timer-\(suffix)", HDTimerView(model: Self.timerModel(), actions: nil))
            add("blocklist-\(suffix)", HDDomainListView(model: HDDomainListModel(), controller: nil))
            add("permanent-\(suffix)", HDPermanentView(model: Self.permanentModel()))
        }
        // let layout, the icon's transformation and the window sizing settle
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { self.captureAll() }
    }

    private func add<V: View>(_ name: String, _ view: V) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 300),
                              styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.appearance = NSApp.appearance
        hdHost(view, in: window)
        window.title = "Heimdall"
        window.setFrameOrigin(NSPoint(x: 40 + CGFloat(windows.count) * 12, y: 40))
        window.orderFront(nil)
        windows.append((name, window))
    }

    // CGWindowListCreateImage is unavailable in the current SDK but still works at runtime, and
    // an app may capture its own windows without Screen Recording permission. It captures the
    // real on-screen window, so Liquid Glass and the shadow come out as people see them.
    private typealias CreateImage = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?

    private func captureAll() {
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else {
            print("CGWindowListCreateImage not found"); exit(1)
        }
        let create = unsafeBitCast(sym, to: CreateImage.self)
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        var queue = windows
        func next() {
            guard !queue.isEmpty else { exit(0) }
            let (name, window) = queue.removeFirst()
            NSApp.appearance = window.appearance
            window.makeKeyAndOrderFront(nil)
            // capture once it has redrawn as the active (key) window
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                // kCGWindowListOptionIncludingWindow = 8, kCGWindowImageBestResolution = 8
                if let image = create(.null, 8, UInt32(window.windowNumber), 8)?.takeRetainedValue() {
                    let url = self.dir.appendingPathComponent("\(name).png")
                    try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
                    print("wrote \(url.path) \(image.width)x\(image.height)")
                } else {
                    print("couldn't capture \(name)")
                }
                window.orderOut(nil)
                next()
            }
        }
        next()
    }

    private static func timerModel() -> HDTimerModel {
        let m = HDTimerModel()
        m.timeText = "01:24:37"
        m.subtitle = "Until 4:30 PM"
        m.canAddOrExtend = true
        return m
    }

    private static func permanentModel() -> HDPermanentModel {
        let m = HDPermanentModel()
        let day: TimeInterval = 86400
        m.status = [
            "enabled": true,
            "enabledAt": Date().addingTimeInterval(-12 * day),
            "blockedCount": NSNumber(value: 250_000),
            "manualCount": NSNumber(value: 3),
            "manualOnTrialCount": NSNumber(value: 1),
            "sources": [
                ["url": "https://lists.example/adult/hosts.txt", "count": NSNumber(value: 248_312), "lastSuccess": Date().addingTimeInterval(-3 * 3600)],
                ["url": "https://lists.example/gambling/domains.txt", "count": NSNumber(value: 1_685), "lastSuccess": Date().addingTimeInterval(-3 * 3600),
                 "trialEndsAt": Date().addingTimeInterval(18 * 3600)],
            ],
        ]
        return m
    }
}
