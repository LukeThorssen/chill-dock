// Chill Dock: keeps the macOS Dock on the screen you choose.
//
// How it works: the Dock jumps to another screen when your cursor hits that
// screen's bottom edge. Chill Dock watches mouse movement and keeps the cursor
// one pixel short of the Dock edge on every screen except the locked one.
// Nothing polls, nothing redraws. When the lock is off, or only one screen is
// connected, the mouse hook is switched off entirely.

import Cocoa
import ServiceManagement

// MARK: - State read by the mouse hook (kept tiny so each event costs ~nothing)

enum DockEdge { case bottom, left, right }

var guardedRects: [CGRect] = []   // screens the Dock is NOT allowed to move to
var allRects: [CGRect] = []       // every connected screen
var dockEdge: DockEdge = .bottom
var eventTap: CFMachPort?
var tapWanted = false             // single source of truth for "should we be blocking right now"

@inline(__always) func onScreen(_ r: CGRect, _ p: CGPoint) -> Bool {
    p.x >= r.minX && p.x < r.maxX && p.y >= r.minY && p.y <= r.maxY
}

/// Returns a corrected cursor position if `p` is touching the Dock edge of a guarded screen.
@inline(__always) func clamped(_ p: CGPoint) -> CGPoint? {
    for r in guardedRects where onScreen(r, p) {
        var beyond = p, fixed = p
        switch dockEdge {
        case .bottom:
            guard p.y >= r.maxY - 1 else { return nil }
            beyond.y = r.maxY + 1; fixed.y = r.maxY - 2
        case .left:
            guard p.x <= r.minX + 1 else { return nil }
            beyond.x = r.minX - 1; fixed.x = r.minX + 2
        case .right:
            guard p.x >= r.maxX - 1 else { return nil }
            beyond.x = r.maxX + 1; fixed.x = r.maxX - 2
        }
        // Another screen sits past this edge, so the cursor has to be free to cross.
        if allRects.contains(where: { $0.contains(beyond) }) { return nil }
        return fixed
    }
    return nil
}

func tapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                 refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        // Only revive the hook if the lock is meant to be on. macOS also sends
        // this when we switch the hook off ourselves, and blindly re-enabling
        // here is what kept the lock on after unticking "Lock Dock".
        if tapWanted, let tap = eventTap { CGEvent.tapEnable(tap: tap, enable: true) }
        return Unmanaged.passUnretained(event)
    }
    guard tapWanted else { return Unmanaged.passUnretained(event) }
    if let fixed = clamped(event.location) {
        event.location = fixed
        if dockEdge == .bottom {
            event.setIntegerValueField(.mouseEventDeltaY, value: 0)
        } else {
            event.setIntegerValueField(.mouseEventDeltaX, value: 0)
        }
        // No CGWarpMouseCursorPosition here: warping freezes the mouse briefly
        // after every call, which made the edge feel sticky.
    }
    return Unmanaged.passUnretained(event)
}

// MARK: - Menu bar app

struct Screen { let id: CGDirectDisplayID; let uuid: String; let name: String; let builtin: Bool }

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private let defaults = UserDefaults.standard
    private var retryTimer: Timer?
    private var screens: [Screen] = []

    private var lockOn: Bool {
        get { defaults.object(forKey: "lockOn") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "lockOn") }
    }
    private var storedUUID: String? {
        get { defaults.string(forKey: "lockedDisplay") }
        set { defaults.set(newValue, forKey: "lockedDisplay") }
    }
    /// The screen the Dock belongs on: your pick, or the laptop screen by default.
    private var targetUUID: String? {
        storedUUID ?? screens.first(where: { $0.builtin })?.uuid ?? screens.first?.uuid
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "dock.rectangle", accessibilityDescription: "Chill Dock")
            button.image?.isTemplate = true
        }
        menu.delegate = self
        statusItem.menu = menu

        if !defaults.bool(forKey: "didFirstRun") {
            defaults.set(true, forKey: "didFirstRun")
            try? SMAppService.mainApp.register() // open at login by default; untick in the menu
        }

        NotificationCenter.default.addObserver(self, selector: #selector(refresh),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(refresh),
            name: NSNotification.Name("com.apple.dock.prefchanged"), object: nil)

        refresh()
        startTap(prompt: true)
    }

    // MARK: Screens

    @objc private func refresh() {
        screens = NSScreen.screens.compactMap { s in
            guard let num = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            else { return nil }
            let id = CGDirectDisplayID(num.uint32Value)
            guard let cfUUID = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
            let uuid = CFUUIDCreateString(nil, cfUUID) as String
            return Screen(id: id, uuid: uuid, name: s.localizedName, builtin: CGDisplayIsBuiltin(id) != 0)
        }
        allRects = screens.map { CGDisplayBounds($0.id) }
        if let target = targetUUID, screens.contains(where: { $0.uuid == target }) {
            guardedRects = screens.filter { $0.uuid != target }.map { CGDisplayBounds($0.id) }
        } else {
            guardedRects = [] // locked screen isn't plugged in: stand down
        }
        dockEdge = readDockEdge()
        applyTapState()
    }

    private func readDockEdge() -> DockEdge {
        CFPreferencesAppSynchronize("com.apple.dock" as CFString)
        switch CFPreferencesCopyAppValue("orientation" as CFString, "com.apple.dock" as CFString) as? String {
        case "left": return .left
        case "right": return .right
        default: return .bottom
        }
    }

    // MARK: Mouse hook

    private func startTap(prompt: Bool) {
        let opts = ["AXTrustedCheckOptionPrompt": prompt] as CFDictionary
        guard AXIsProcessTrustedWithOptions(opts) else { scheduleRetry(); return }

        let mask = [CGEventType.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
            .reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        guard let tap = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap,
                                          options: .defaultTap, eventsOfInterest: mask,
                                          callback: tapCallback, userInfo: nil)
        else { scheduleRetry(); return }

        eventTap = tap
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0), .commonModes)
        retryTimer?.invalidate(); retryTimer = nil
        applyTapState()
    }

    /// Only runs while waiting for Accessibility permission, then stops for good.
    private func scheduleRetry() {
        guard retryTimer == nil else { return }
        retryTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            self?.startTap(prompt: false)
        }
        retryTimer?.tolerance = 1
        updateIcon()
    }

    private func applyTapState() {
        tapWanted = lockOn && !guardedRects.isEmpty
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: tapWanted)
        }
        updateIcon()
    }

    private func updateIcon() {
        statusItem.button?.appearsDisabled = !(lockOn && eventTap != nil)
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        refresh()
        menu.removeAllItems()

        let header = NSMenuItem(title: "Keep Dock On", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)

        let target = targetUUID
        var seen: [String: Int] = [:]
        for s in screens {
            seen[s.name, default: 0] += 1
            let title = seen[s.name]! > 1 ? "\(s.name) (\(seen[s.name]!))" : s.name
            let item = NSMenuItem(title: title, action: #selector(pickScreen(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = s.uuid
            item.state = s.uuid == target ? .on : .off
            menu.addItem(item)
        }
        if let stored = storedUUID, !screens.contains(where: { $0.uuid == stored }) {
            let note = NSMenuItem(title: "Locked screen isn't connected", action: nil, keyEquivalent: "")
            note.isEnabled = false
            menu.addItem(note)
        }

        menu.addItem(.separator())
        let toggle = NSMenuItem(title: "Lock Dock", action: #selector(toggleLock), keyEquivalent: "")
        toggle.target = self
        toggle.state = lockOn ? .on : .off
        menu.addItem(toggle)

        if eventTap == nil {
            let fix = NSMenuItem(title: "Allow Accessibility Access…", action: #selector(openAccessibility), keyEquivalent: "")
            fix.target = self
            menu.addItem(fix)
        }

        let login = NSMenuItem(title: "Open at Login", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Chill Dock", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    @objc private func pickScreen(_ sender: NSMenuItem) {
        storedUUID = sender.representedObject as? String
        refresh()
    }

    @objc private func toggleLock() {
        lockOn.toggle()
        applyTapState()
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch { NSSound.beep() }
    }

    @objc private func openAccessibility() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory) // no Dock icon, no app switcher entry
app.run()
