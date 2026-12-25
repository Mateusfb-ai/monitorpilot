import SwiftUI
import AppKit

/// iOS-style slider on the right edge, showing the level actually sent to the monitor.
@MainActor
enum OSD {
    private static let size = NSSize(width: 44, height: 150)
    private static let margin: CGFloat = 12
    private static var panel: NSPanel?
    private static var hideTask: Task<Void, Never>?

    static func show(icon: String, value: Float, on display: CGDirectDisplayID) {
        let hosting = NSHostingView(rootView: OSDView(icon: icon, value: value))
        hosting.frame = NSRect(origin: .zero, size: size)

        let panel = self.panel ?? {
            let p = NSPanel(
                contentRect: hosting.frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered, defer: false
            )
            p.level = .screenSaver
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.ignoresMouseEvents = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            self.panel = p
            return p
        }()

        panel.contentView = hosting
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        let screen = NSScreen.screens.first { ($0.deviceDescription[key] as? NSNumber)?.uint32Value == display }
        if let f = (screen ?? NSScreen.main)?.frame {
            panel.setFrameOrigin(NSPoint(x: f.maxX - size.width - margin, y: f.midY - size.height / 2))
        }
        panel.orderFrontRegardless()

        hideTask?.cancel()
        hideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.4))
            guard !Task.isCancelled else { return }
            panel.orderOut(nil)
        }
    }
}

private struct OSDView: View {
    let icon: String
    let value: Float

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                Color(white: 0.2)
                Color.white.frame(height: geo.size.height * CGFloat(min(max(value, 0), 1)))
                Image(systemName: icon)
                    .font(.system(size: 18))
                    .foregroundStyle(.gray)
                    .padding(.bottom, 14)
            }
        }
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
    }
}
