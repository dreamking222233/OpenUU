import AppKit

/// Offline AppKit smoke test. Shows synthetic content, then restores the previous frontmost app.
@MainActor
private final class FullScreenSmokeTest: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var window: NSWindow?
    private var originalFrame = NSRect.zero
    private var phase = "launch"
    private(set) var failed = false
    private let previousApp = NSWorkspace.shared.frontmostApplication
    private let presentation = FullDesktopWindowPresentation()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        NSApp.mainMenu = mainMenu
        let window = NSWindow(contentRect: NSRect(x: 120, y: 120, width: 900, height: 560),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "OpenUU — Offline Window Test"
        window.delegate = self
        presentation.configure(window, enabled: true)
        let label = NSTextField(labelWithString: "OpenUU native full-screen test\nNo device connection or credentials")
        label.font = .systemFont(ofSize: 24)
        label.alignment = .center
        label.frame = NSRect(x: 50, y: 220, width: 800, height: 100)
        label.autoresizingMask = [.width, .minYMargin, .maxYMargin]
        window.contentView?.addSubview(label)
        self.window = window
        window.center()
        originalFrame = window.frame
        window.makeKeyAndOrderFront(nil)
        if let previousApp {
            _ = NSRunningApplication.current.activate(from: previousApp, options: [.activateAllWindows])
        }
        NSApp.activate()
        phase = "activate"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.startWhenActive() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { [weak self] in
            self?.fail("Timed out during \(self?.phase ?? "unknown")")
        }
    }

    private func startWhenActive() {
        guard phase == "activate", let window else { return }
        guard NSApp.isActive, window.isKeyWindow else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.startWhenActive() }
            return
        }
        phase = "enter"
        print("Invoking green button in the active test window")
        window.standardWindowButton(.zoomButton)?.performClick(nil)
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        print("Entering full-screen transition")
    }

    func windowDidFailToEnterFullScreen(_ window: NSWindow) {
        fail("AppKit rejected entering full screen")
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        guard let window, window.styleMask.contains(.fullScreen) else {
            fail("Green button did not enter full screen")
            return
        }
        guard let screen = window.screen else {
            fail("Full-screen window has no local display")
            return
        }
        print("Full-screen frame=\(window.frame), screen=\(screen.frame), visible=\(screen.visibleFrame), safeArea=\(screen.safeAreaInsets)")
        // A notched Mac display can reserve its camera/menu area in a native full-screen Space.
        guard abs(window.frame.width - screen.frame.width) < 2,
              window.frame.height >= screen.frame.height * 0.95 else {
            fail("Full-screen window does not fill its local display")
            return
        }
        print("PASS green button entered the native full-screen Space")
        phase = "exit"
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            window.toggleFullScreen(nil)
        }
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        guard let window, !window.styleMask.contains(.fullScreen),
              abs(window.frame.width - originalFrame.width) < 2,
              abs(window.frame.height - originalFrame.height) < 2 else {
            fail("Exiting full screen did not restore the original window size")
            return
        }
        print("PASS exited full screen and restored the original window size")
        phase = "minimize"
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.minimizeWhenReady() }
    }

    private func minimizeWhenReady() {
        guard phase == "minimize", let window else { return }
        let button = window.standardWindowButton(.miniaturizeButton)
        guard NSApp.isActive, window.isKeyWindow, button?.isEnabled == true else {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.minimizeWhenReady() }
            return
        }
        print("Invoking yellow button, style=\(window.styleMask.rawValue), active=\(NSApp.isActive), key=\(window.isKeyWindow)")
        button?.performClick(nil)
    }

    func windowDidMiniaturize(_ notification: Notification) {
        guard phase == "minimize", let window, window.isMiniaturized else {
            fail("Yellow button did not minimize the window")
            return
        }
        print("PASS yellow button minimized the window")
        phase = "restore"
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { window.deminiaturize(nil) }
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        guard phase == "restore", let window else { return }
        phase = "close"
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            window.standardWindowButton(.closeButton)?.performClick(nil)
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard phase == "close" else { return }
        print("PASS red button closed the local window")
        finish()
    }

    private func fail(_ message: String) {
        guard phase != "done" else { return }
        failed = true
        print("FAIL \(message)")
        window?.orderOut(nil)
        finish()
    }

    private func finish() {
        phase = "done"
        previousApp?.activate()
        NSApp.stop(nil)
        // Wake the event loop so stop takes effect even when no more user events arrive.
        if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero,
            modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            subtype: 0, data1: 0, data2: 0) {
            NSApp.postEvent(event, atStart: true)
        }
    }
}

@main
private struct FullScreenSmokeTestMain {
    @MainActor
    static func main() {
        setbuf(stdout, nil)
        let application = NSApplication.shared
        let test = FullScreenSmokeTest()
        application.setActivationPolicy(.regular)
        application.delegate = test
        application.run()
        exit(test.failed ? 1 : 0)
    }
}
