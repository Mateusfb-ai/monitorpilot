import AppKit
import Carbon.HIToolbox

enum BrightnessKeyPolicy {
    static func direction(systemData1: Int) -> Int? {
        guard (systemData1 >> 8) & 0xFF == 0x0A else { return nil }
        return switch (systemData1 >> 16) & 0xFFFF {
        case 2: 1
        case 3: -1
        default: nil
        }
    }

    /// Logitech Options+ (and other non-Apple keyboards) send brightness as F14/F15.
    static let functionKeys: [(keyCode: Int, direction: Int)] = [(kVK_F14, -1), (kVK_F15, 1)]

    static func next(_ current: Float, delta: Float, max ceiling: Float = 1) -> Float {
        min(Swift.max(current + delta, abs(delta)), ceiling)
    }

    static func target(_ displays: [DisplayInfo], isVirtual: (CGDirectDisplayID) -> Bool,
                       isNative: (CGDirectDisplayID) -> Bool) -> DisplayInfo? {
        guard !displays.contains(where: \.isBuiltin) else { return nil }
        let physical = displays.filter { !isVirtual($0.id) }
        guard let d = physical.first(where: \.isMain) ?? physical.first, !isNative(d.id) else { return nil }
        return d
    }
}

@MainActor
enum MediaKeyService {
    private static var tap: CFMachPort?
    private static var permissionTimer: Timer?
    private static var functionKeyIDs: [UInt32] = []
    private static var observers: [NSObjectProtocol] = []

    /// Listen-only tap restricted to system-defined (media) events: keystrokes never reach it.
    /// macOS delivers nothing without Input Monitoring, so wait for the user to grant it.
    static func start() {
        guard observers.isEmpty else { return }
        refreshFunctionKeys()
        observers = [
            (NotificationCenter.default, NSApplication.didChangeScreenParametersNotification),
            (NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification),
        ].map { center, name in
            center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { refreshFunctionKeys() }
            }
        }
        if CGPreflightListenEventAccess() { return install() }
        CGRequestListenEventAccess()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard CGPreflightListenEventAccess() else { return }
                permissionTimer?.invalidate()
                permissionTimer = nil
                install()
            }
        }
    }

    /// Hotkeys need no permission, but they swallow the key: hold them only while there is a
    /// monitor to drive, so macOS keeps F14/F15 when the built-in display is on.
    private static func refreshFunctionKeys() {
        guard currentTarget() != nil else {
            functionKeyIDs.forEach(HotkeyService.unregister)
            functionKeyIDs = []
            return
        }
        guard functionKeyIDs.isEmpty else { return }
        functionKeyIDs = BrightnessKeyPolicy.functionKeys.compactMap { key in
            HotkeyService.register(keyCode: UInt32(key.keyCode), modifiers: 0) { step(key.direction) }
        }
    }

    private static func currentTarget() -> DisplayInfo? {
        BrightnessKeyPolicy.target(
            DisplayManager.onlineDisplays(),
            isVirtual: { VirtualDisplayService.shared.isVirtual($0) },
            isNative: { BrightnessService.canChangeHardware($0) })
    }

    private static func step(_ direction: Int) {
        guard let display = currentTarget() else { return }
        HotkeyService.step(display, by: Float(direction) * HotkeyService.defaultStep)
    }

    private static func install() {
        let systemDefined = CGEventMask(1) << CGEventMask(NSEvent.EventType.systemDefined.rawValue)
        tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
            eventsOfInterest: systemDefined,
            callback: { _, type, event, _ in
                MainActor.assumeIsolated { MediaKeyService.receive(type, event) }
                return Unmanaged.passUnretained(event)
            }, userInfo: nil)
        guard let tap else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
    }

    private static func receive(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        if let event = NSEvent(cgEvent: event) { handle(event) }
    }

    private static func handle(_ event: NSEvent) {
        guard event.type == .systemDefined, event.subtype.rawValue == 8,
              let direction = BrightnessKeyPolicy.direction(systemData1: event.data1),
              event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return }
        step(direction)
    }
}
