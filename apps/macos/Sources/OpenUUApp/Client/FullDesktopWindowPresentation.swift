import AppKit

/// AppKit presentation and shared video/input geometry for a full-desktop viewer.
@MainActor
final class FullDesktopWindowPresentation {
    private weak var configuredWindow: NSWindow?
    private weak var originalGreenTarget: AnyObject?
    private var originalGreenAction: Selector?

    func configure(_ window: NSWindow, enabled: Bool) {
        if enabled, configuredWindow !== window {
            configuredWindow = window
            originalGreenTarget = window.standardWindowButton(.zoomButton)?.target
            originalGreenAction = window.standardWindowButton(.zoomButton)?.action
        }
        if enabled {
            window.styleMask.remove(.fullSizeContentView)
            window.titleVisibility = .visible
            window.titlebarAppearsTransparent = false
            window.collectionBehavior.insert(.fullScreenPrimary)
        } else {
            window.styleMask.insert(.fullSizeContentView)
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.collectionBehavior.remove(.fullScreenPrimary)
        }
        for kind: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
            window.standardWindowButton(kind)?.isHidden = !enabled
        }
        // Explicitly retain the native green-button full-screen action.
        if enabled, let green = window.standardWindowButton(.zoomButton) {
            green.target = window
            green.action = #selector(NSWindow.toggleFullScreen(_:))
        } else if configuredWindow === window {
            window.standardWindowButton(.zoomButton)?.target = originalGreenTarget
            window.standardWindowButton(.zoomButton)?.action = originalGreenAction
            configuredWindow = nil
            originalGreenTarget = nil
            originalGreenAction = nil
        }
    }

    static func fittedFrame(for window: NSWindow, contentSize: CGSize, visibleFrame: NSRect) -> NSRect {
        let decoration = window.frameRect(forContentRect: .zero).size
        let maxWidth = max(1, visibleFrame.width - 40 - decoration.width)
        let maxHeight = max(1, visibleFrame.height - 40 - decoration.height)
        let scale = min(1, maxWidth / max(1, contentSize.width), maxHeight / max(1, contentSize.height))
        let content = NSRect(origin: .zero, size: CGSize(
            width: floor(contentSize.width * scale),
            height: floor(contentSize.height * scale)
        ))
        let frameSize = window.frameRect(forContentRect: content).size
        let x = min(max(window.frame.minX, visibleFrame.minX + 16), visibleFrame.maxX - frameSize.width - 16)
        let y = min(max(window.frame.minY, visibleFrame.minY + 16), visibleFrame.maxY - frameSize.height - 16)
        return NSRect(origin: NSPoint(x: x, y: y), size: frameSize)
    }

    static func videoRect(in bounds: NSRect, remoteSize: CGSize) -> NSRect {
        guard bounds.width > 0, bounds.height > 0, remoteSize.width > 0, remoteSize.height > 0 else {
            return .zero
        }
        let scale = min(bounds.width / remoteSize.width, bounds.height / remoteSize.height)
        let size = CGSize(width: remoteSize.width * scale, height: remoteSize.height * scale)
        return NSRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                      width: size.width, height: size.height)
    }

    static func remotePoint(local: NSPoint, videoRect: NSRect, remoteSize: CGSize) -> (Float, Float) {
        guard videoRect.width > 0, videoRect.height > 0 else { return (0, 0) }
        // AppKit uses a bottom-left origin. Remote input uses a top-left origin.
        let x = min(max((local.x - videoRect.minX) / videoRect.width, 0), 1)
        let y = min(max(1 - (local.y - videoRect.minY) / videoRect.height, 0), 1)
        return (Float(min(x * remoteSize.width, max(0, remoteSize.width - 1))),
                Float(min(y * remoteSize.height, max(0, remoteSize.height - 1))))
    }
}
