import AppKit
import ApplicationServices

enum BrightnessKeyPolicy {
    enum Source { case media, keyCode }

    static func direction(systemData1: Int) -> Int? {
        guard (systemData1 >> 8) & 0xFF == 0x0A else { return nil }
        return switch (systemData1 >> 16) & 0xFFFF {
        case 2: 1
        case 3: -1
        default: nil
        }
    }

    static func isBrightnessKey(systemData1: Int) -> Bool {
        [2, 3].contains((systemData1 >> 16) & 0xFFFF)
    }

    static func direction(keyCode: Int64) -> Int? {
        switch keyCode {
        case 144: 1
        case 145: -1
        default: nil
        }
    }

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
    private static var last: (source: BrightnessKeyPolicy.Source, time: TimeInterval)?
    private static let systemDefined: UInt32 = 14

    static func start() {
        guard tap == nil, permissionTimer == nil else { return }
        let prompt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if AXIsProcessTrustedWithOptions(prompt), installTap() { return }
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard AXIsProcessTrusted(), installTap() else { return }
                permissionTimer?.invalidate()
                permissionTimer = nil
            }
        }
    }

    private static func installTap() -> Bool {
        let mask = CGEventMask(1 << systemDefined)
            | CGEventMask(1 << CGEventType.keyDown.rawValue)
            | CGEventMask(1 << CGEventType.keyUp.rawValue)
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, _ in
                let consumed = MainActor.assumeIsolated { MediaKeyService.handle(type, event) }
                return consumed ? nil : Unmanaged.passUnretained(event)
            }, userInfo: nil) else { return false }
        tap = port
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        NSLog("[teclas] teclas de brilho ativas")
        return true
    }

    private static func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        let source: BrightnessKeyPolicy.Source
        let direction: Int?
        if type.rawValue == systemDefined {
            guard let e = NSEvent(cgEvent: event), e.subtype.rawValue == 8,
                  BrightnessKeyPolicy.isBrightnessKey(systemData1: e.data1) else { return false }
            source = .media
            direction = BrightnessKeyPolicy.direction(systemData1: e.data1)
        } else {
            guard let d = BrightnessKeyPolicy.direction(
                keyCode: event.getIntegerValueField(.keyboardEventKeycode)) else { return false }
            source = .keyCode
            direction = type == .keyDown ? d : nil
        }
        guard event.flags.isDisjoint(with: [.maskCommand, .maskControl, .maskAlternate]),
              let display = BrightnessKeyPolicy.target(
                DisplayManager.onlineDisplays(),
                isVirtual: { VirtualDisplayService.shared.isVirtual($0) },
                isNative: { BrightnessService.canChangeHardware($0) }) else { return false }
        guard let direction else { return true }

        let now = ProcessInfo.processInfo.systemUptime
        if let last, last.source != source, now - last.time < 0.025 { return true }
        last = (source, now)
        Task { @MainActor in HotkeyService.step(display, by: Float(direction) * HotkeyService.defaultStep) }
        return true
    }
}
