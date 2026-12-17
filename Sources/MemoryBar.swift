import AppKit
import SwiftUI

@MainActor
final class MenuBarController: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let model = MonitorModel()
    private let popover = NSPopover()
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let worker = DispatchQueue(label: "MemoryBar.sample", qos: .utility)
    private var timer: Timer?
    private var isSampling = false
    private var outsideClickMonitor: Any?
    private var localClickMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        popover.behavior = .transient
        popover.delegate = self
        popover.contentSize = MemoryPopover.size
        popover.contentViewController = NSHostingController(
            rootView: MemoryPopover(model: model) { NSApp.terminate(nil) }
        )
        if let button = statusItem.button {
            button.imagePosition = .imageLeading
            button.image = NSImage(systemSymbolName: "memorychip", accessibilityDescription: nil)
            button.image?.isTemplate = true
            button.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            button.title = " —"
            button.target = self
            button.action = #selector(togglePopover)
            button.setAccessibilityLabel(L10n.text("app.name"))
            button.toolTip = L10n.text("app.default_tooltip")
        }
        refresh()
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        removeClickMonitors()
        NSStatusBar.system.removeStatusItem(statusItem)
    }

    func applicationDidResignActive(_ notification: Notification) {
        if popover.isShown { popover.performClose(nil) }
    }

    func popoverDidShow(_ notification: Notification) {
        removeClickMonitors()
        let mouseDown: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: mouseDown) { [weak self] _ in
            MainActor.assumeIsolated { self?.popover.performClose(nil) }
        }
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: mouseDown.union(.keyDown)) { [weak self] event in
            let shouldPass = MainActor.assumeIsolated { self?.handlePopoverEvent(event) ?? true }
            return shouldPass ? event : nil
        }
    }

    func popoverWillClose(_ notification: Notification) {
        removeClickMonitors()
    }

    private func removeClickMonitors() {
        if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
        if let localClickMonitor { NSEvent.removeMonitor(localClickMonitor) }
        outsideClickMonitor = nil
        localClickMonitor = nil
    }

    private func handlePopoverEvent(_ event: NSEvent) -> Bool {
        guard popover.isShown else { return true }
        if event.type == .keyDown {
            guard event.keyCode == 53 else { return true } // Escape
            popover.performClose(nil)
            return false
        }
        let point = event.window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
        if let panel = popover.contentViewController?.view.window,
           event.window === panel || panel.frame.contains(point) {
            return true
        }
        if let button = statusItem.button, let window = button.window,
           window.convertToScreen(button.convert(button.bounds, to: nil)).contains(point) {
            return true
        }
        popover.performClose(nil)
        return true
    }

    @objc private func togglePopover() {
        if popover.isShown {
            popover.performClose(nil)
        } else if let button = statusItem.button {
            refresh()
            NSApp.activate()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    private func refresh() {
        guard !isSampling else { return }
        isSampling = true
        worker.async { [weak self] in
            let snapshot = MemorySampler.sample()
            Task { @MainActor in
                guard let self else { return }
                self.isSampling = false
                self.model.update(snapshot)
                self.renderStatus()
            }
        }
    }

    private func renderStatus() {
        guard let button = statusItem.button else { return }
        guard let snapshot = model.snapshot else { return }
        let size = MemoryFormat.gib(snapshot.appBytes)
        let activity = model.swapState
        let symbol: String
        switch activity {
        case .writing: symbol = "arrow.down.circle.fill"
        case .reading: symbol = "arrow.up.circle"
        case .stored: symbol = "internaldrive"
        default: symbol = "memorychip"
        }
        if snapshot.pressure == 2 || snapshot.pressure == 4 {
            button.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)
        } else {
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        }
        button.image?.isTemplate = true
        button.title = " " + size
        let swap = snapshot.swapUsed.map(MemoryFormat.size) ?? L10n.text("data.unavailable")
        let status = L10n.format("app.status", size, swap, activity.title)
        button.toolTip = status
        button.setAccessibilityLabel(status)
    }
}

@main
enum MemoryBar {
    @MainActor static func main() {
        if CommandLine.arguments.contains("--diagnose") {
            guard let snapshot = MemorySampler.sample() else {
                fputs("Unable to read macOS memory counters.\n", stderr)
                exit(1)
            }
            let memory = snapshot.physical
            print("RAM \(MemoryFormat.gib(memory.occupied)) / \(MemoryFormat.capacity(memory.capacity)), free \(MemoryFormat.size(memory.free))")
            print("File-backed \(MemoryFormat.size(memory.files)), wired \(MemoryFormat.size(memory.wired)), compressed \(MemoryFormat.size(memory.compressed))")
            let pressure = snapshot.pressure.map { String($0) } ?? "unknown"
            let swap = snapshot.swapUsed.map { MemoryFormat.size($0) } ?? "unknown"
            print("Pressure \(pressure), swap \(swap)")
            for project in snapshot.projects {
                print("Project \(project.name): \(MemoryFormat.size(project.bytes)) (\(project.processes)) — \(project.projectPath ?? "")")
                for role in ProjectRole.allCases where project.roles[role, default: 0] > 0 {
                    print("  \(role.rawValue): \(MemoryFormat.size(project.roles[role, default: 0]))")
                }
            }
            for app in snapshot.applications.prefix(12) {
                print("\(app.name) \(app.detail ?? ""): \(MemoryFormat.size(app.bytes)) (\(app.processes))")
            }
            return
        }
        #if MEMORYBAR_PREVIEW
        if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--preview" {
            NSApplication.shared.setActivationPolicy(.prohibited)
            let model = MonitorModel()
            model.update(MemorySampler.sample())
            let frame = NSRect(origin: .zero, size: MemoryPopover.size)
            let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
            let hosting = NSHostingView(rootView: MemoryPopover(model: model, quit: {}))
            window.contentView = hosting
            hosting.frame = frame
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            guard let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { exit(1) }
            withExtendedLifetime(window) { hosting.cacheDisplay(in: hosting.bounds, to: bitmap) }
            guard let png = bitmap.representation(using: .png, properties: [:]) else { exit(1) }
            do {
                try png.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
            } catch {
                fputs("\(error)\n", stderr)
                exit(1)
            }
            return
        }
        #endif
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        let controller = MenuBarController()
        application.delegate = controller
        withExtendedLifetime(controller) { application.run() }
    }
}
