import AppKit
import XCTest
@testable import OpenUUApp

@MainActor
final class FullDesktopWindowTests: XCTestCase {
    private func makeController(windowID: UInt32) -> ProxyWindowController {
        _ = NSApplication.shared
        let controller = ProxyWindowController(bridge: RecordingInputSink())
        // Exercise frame reception without showing a window, networking or reading real device data.
        controller.hasKnownTopologySpec = false
        controller.syncRemoteFrameSize(windowID: windowID, width: 3840, height: 2160)
        return controller
    }

    func testFullDesktopHasNativeControlsAndSeparateTitlebar() throws {
        let controller = makeController(windowID: MultiWindowCaptureManager.fullDesktopWindowID)
        defer { controller.closeProgrammatically() }
        let window = try XCTUnwrap(controller.window)
        XCTAssertFalse(window.styleMask.contains(.fullSizeContentView))
        XCTAssertTrue(window.collectionBehavior.contains(.fullScreenPrimary))
        XCTAssertEqual(window.titleVisibility, .visible)
        XCTAssertFalse(window.titlebarAppearsTransparent)
        for kind: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
            let button = try XCTUnwrap(window.standardWindowButton(kind))
            XCTAssertFalse(button.isHidden)
            XCTAssertTrue(button.isEnabled)
        }
        let green = try XCTUnwrap(window.standardWindowButton(.zoomButton))
        XCTAssertTrue(green.target as? NSWindow === window)
        XCTAssertEqual(green.action, #selector(NSWindow.toggleFullScreen(_:)))
        window.contentView?.layoutSubtreeIfNeeded()
        XCTAssertLessThan(window.contentLayoutRect.height, window.frame.height)
    }

    func testGreenButtonDispatchesNativeFullScreenAction() throws {
        _ = NSApplication.shared
        let window = FullScreenActionWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let presentation = FullDesktopWindowPresentation()
        let originalTarget = window.standardWindowButton(.zoomButton)?.target
        let originalAction = window.standardWindowButton(.zoomButton)?.action
        presentation.configure(window, enabled: true)
        let green = try XCTUnwrap(window.standardWindowButton(.zoomButton))
        green.performClick(nil)
        XCTAssertEqual(window.toggleCount, 1)
        presentation.configure(window, enabled: false)
        XCTAssertTrue(green.target === originalTarget)
        XCTAssertEqual(green.action, originalAction)
    }

    func testSingleAppAndFloatingPopoverKeepTheirPresentation() throws {
        let controller = makeController(windowID: 123)
        defer { controller.closeProgrammatically() }
        let window = try XCTUnwrap(controller.window)
        XCTAssertTrue(window.styleMask.contains(.fullSizeContentView))
        XCTAssertTrue(window.standardWindowButton(.closeButton)?.isHidden == true)
        XCTAssertFalse(window.collectionBehavior.contains(.fullScreenPrimary))

        let desktop = makeController(windowID: MultiWindowCaptureManager.fullDesktopWindowID)
        defer { desktop.closeProgrammatically() }
        desktop.configureFloatingPopover(isFloating: true, isOverlayPreview: true)
        XCTAssertTrue(desktop.window?.standardWindowButton(.zoomButton)?.isHidden == true)
        XCTAssertEqual(desktop.window?.level, .popUpMenu)
        desktop.configureFloatingPopover(isFloating: false, isOverlayPreview: false)
        XCTAssertTrue(desktop.window?.standardWindowButton(.zoomButton)?.isHidden == false)
    }

    func testFittedFrameIncludesTitlebarAndFitsScreen() throws {
        let controller = makeController(windowID: MultiWindowCaptureManager.fullDesktopWindowID)
        defer { controller.closeProgrammatically() }
        let window = try XCTUnwrap(controller.window)
        let screen = NSRect(x: -1440, y: 35, width: 1440, height: 865)
        let frame = FullDesktopWindowPresentation.fittedFrame(
            for: window, contentSize: CGSize(width: 1920, height: 1080), visibleFrame: screen
        )
        XCTAssertTrue(screen.contains(frame))
        let content = window.contentRect(forFrameRect: frame)
        XCTAssertEqual(content.width / content.height, 16.0 / 9.0, accuracy: 0.003)
        XCTAssertGreaterThan(frame.height, content.height)
    }

    func testVideoAndInputShareAspectFitGeometry() {
        let remote = CGSize(width: 1920, height: 1080)
        let bounds = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let video = FullDesktopWindowPresentation.videoRect(in: bounds, remoteSize: remote)
        XCTAssertEqual(video, NSRect(x: 0, y: 45, width: 1440, height: 810))
        let center = FullDesktopWindowPresentation.remotePoint(
            local: NSPoint(x: 720, y: 450), videoRect: video, remoteSize: remote
        )
        XCTAssertEqual(center.0, 960)
        XCTAssertEqual(center.1, 540)
        let topLeft = FullDesktopWindowPresentation.remotePoint(
            local: NSPoint(x: video.minX, y: video.maxY), videoRect: video, remoteSize: remote
        )
        XCTAssertEqual(topLeft.0, 0)
        XCTAssertEqual(topLeft.1, 0)
        let outside = FullDesktopWindowPresentation.remotePoint(
            local: NSPoint(x: -50, y: -50), videoRect: video, remoteSize: remote
        )
        XCTAssertEqual(outside.0, 0)
        XCTAssertEqual(outside.1, 1079)
        let bottomRight = FullDesktopWindowPresentation.remotePoint(
            local: NSPoint(x: video.maxX + 50, y: video.minY - 50), videoRect: video, remoteSize: remote
        )
        XCTAssertEqual(bottomRight.0, 1919)
        XCTAssertEqual(bottomRight.1, 1079)
        let portrait = FullDesktopWindowPresentation.videoRect(
            in: NSRect(x: 10, y: 20, width: 600, height: 900), remoteSize: remote
        )
        XCTAssertEqual(portrait.width / portrait.height, 16.0 / 9.0, accuracy: 0.0001)
        XCTAssertEqual(portrait.midX, 310)
        XCTAssertEqual(portrait.midY, 470)
        XCTAssertEqual(FullDesktopWindowPresentation.videoRect(in: .zero, remoteSize: remote), .zero)
    }

    func testFrameReceptionPreservesDesktopWindowSizeDuringAndAfterFullScreen() throws {
        let controller = makeController(windowID: MultiWindowCaptureManager.fullDesktopWindowID)
        defer { controller.closeProgrammatically() }
        let window = try XCTUnwrap(controller.window)
        controller.hasKnownTopologySpec = true
        controller.shouldSuppressFocusSteal = { true }
        controller.syncRemoteFrameSize(windowID: MultiWindowCaptureManager.fullDesktopWindowID, width: 3840, height: 2160)
        let frame = NSRect(x: 100, y: 100, width: 1000, height: 700)
        window.setFrame(frame, display: false)
        let notification = Notification(name: NSWindow.willEnterFullScreenNotification, object: window)
        controller.windowWillEnterFullScreen(notification)
        controller.syncRemoteFrameSize(windowID: MultiWindowCaptureManager.fullDesktopWindowID, width: 2560, height: 1440)
        XCTAssertEqual(window.frame, frame)
        controller.windowDidEnterFullScreen(notification)
        controller.windowWillExitFullScreen(notification)
        controller.syncRemoteFrameSize(windowID: MultiWindowCaptureManager.fullDesktopWindowID, width: 1920, height: 1080)
        XCTAssertEqual(window.frame, frame)
        controller.windowDidExitFullScreen(notification)
        controller.syncRemoteFrameSize(windowID: MultiWindowCaptureManager.fullDesktopWindowID, width: 3840, height: 2160)
        XCTAssertEqual(window.frame, frame)
        // These delegate tests cover resize protection. They do not exercise a real Space animation.
    }

    func testRedButtonClosesLocalViewerAndReportsDesktopID() throws {
        let controller = makeController(windowID: MultiWindowCaptureManager.fullDesktopWindowID)
        let window = try XCTUnwrap(controller.window)
        var closedID: UInt32?
        controller.onWindowClosedByUser = { closedID = $0 }
        window.performClose(nil)
        XCTAssertEqual(closedID, MultiWindowCaptureManager.fullDesktopWindowID)
    }

    func testFullScreenBeforeTopologyDoesNotOverrideRestoreFrame() throws {
        let controller = makeController(windowID: MultiWindowCaptureManager.fullDesktopWindowID)
        defer { controller.closeProgrammatically() }
        let window = try XCTUnwrap(controller.window)
        let frame = NSRect(x: 100, y: 100, width: 1000, height: 700)
        window.setFrame(frame, display: false)
        let notification = Notification(name: NSWindow.willEnterFullScreenNotification, object: window)
        controller.windowWillEnterFullScreen(notification)
        controller.hasKnownTopologySpec = true
        controller.syncRemoteFrameSize(windowID: MultiWindowCaptureManager.fullDesktopWindowID, width: 2560, height: 1440)
        XCTAssertEqual(window.frame, frame)
        controller.windowDidEnterFullScreen(notification)
        controller.windowWillExitFullScreen(notification)
        controller.windowDidExitFullScreen(notification)
        controller.completeDeferredAutoSizeIfNeeded()
        controller.syncRemoteFrameSize(windowID: MultiWindowCaptureManager.fullDesktopWindowID, width: 1920, height: 1080)
        XCTAssertEqual(window.frame, frame)
    }

    func testDesktopLiveResizeStaysLocalAndSingleAppResizeStillSends() throws {
        for windowID: UInt32 in [MultiWindowCaptureManager.fullDesktopWindowID, 123] {
            let sink = RecordingInputSink()
            let controller = ProxyWindowController(bridge: sink)
            defer { controller.closeProgrammatically() }
            controller.hasKnownTopologySpec = false
            controller.syncRemoteFrameSize(windowID: windowID, width: 1920, height: 1080)
            let window = try XCTUnwrap(controller.window)
            let notification = Notification(name: NSWindow.didResizeNotification, object: window)
            controller.windowWillStartLiveResize(notification)
            controller.windowDidResize(notification)
            controller.windowDidEndLiveResize(notification)
            if windowID == MultiWindowCaptureManager.fullDesktopWindowID {
                XCTAssertTrue(sink.resizeWindowIDs.isEmpty)
            } else {
                XCTAssertEqual(sink.resizeWindowIDs, [windowID, windowID])
            }
        }
    }

    func testLetterboxClicksAreIgnoredAndDragReleaseIsClamped() throws {
        let sink = RecordingInputSink()
        let view = ProxyInteractiveView(bridge: sink, renderer: VideoDisplayRenderer(), onDebugLog: nil)
        view.remoteWindowID = MultiWindowCaptureManager.fullDesktopWindowID
        view.remoteLogicalSize = CGSize(width: 1920, height: 1080)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 1000),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.frame = NSRect(x: 0, y: 0, width: 1000, height: 1000)
        defer { window.close() }
        func event(_ type: NSEvent.EventType, x: CGFloat, y: CGFloat) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: y),
                modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
        }
        view.mouseDown(with: try event(.leftMouseDown, x: 500, y: 10))
        view.mouseUp(with: try event(.leftMouseUp, x: 500, y: 10))
        XCTAssertTrue(sink.mouseEvents.isEmpty)
        view.mouseDown(with: try event(.leftMouseDown, x: 500, y: 500))
        view.mouseUp(with: try event(.leftMouseUp, x: 500, y: 10))
        XCTAssertEqual(sink.mouseEvents.count, 2)
        XCTAssertEqual(sink.mouseEvents.first?.x, 960)
        XCTAssertEqual(sink.mouseEvents.first?.y, 540)
        XCTAssertEqual(sink.mouseEvents.last?.y, 1079)
    }
}

private final class RecordingInputSink: ProxyInputSink {
    struct MouseEvent { let x: Float; let y: Float; let type: UInt8 }
    var mouseEvents: [MouseEvent] = []
    var resizeWindowIDs: [UInt32] = []
    func sendMouse(windowID: UInt32, x: Float, y: Float, type: UInt8, button: UInt32, clickCount: UInt32, modifiers: UInt32) {
        mouseEvents.append(MouseEvent(x: x, y: y, type: type))
    }
    func sendScroll(windowID: UInt32, x: Float, y: Float, deltaX: Float, deltaY: Float, isContinuous: Bool, modifiers: UInt32) {}
    func sendKey(windowID: UInt32, keyCode: UInt32, isDown: Bool, isRepeat: Bool, modifiers: UInt32) {}
    func sendTextCommit(windowID: UInt32, text: String) {}
    func sendResizeWindow(windowID: UInt32, width: Float, height: Float) {
        resizeWindowIDs.append(windowID)
    }
    func sendFileBlob(windowID: UInt32, x: Float, y: Float, fileURL: URL) {}
    func requestKeyframe(windowID: UInt32) {}
}

@MainActor
private final class FullScreenActionWindow: NSWindow {
    var toggleCount = 0
    override func toggleFullScreen(_ sender: Any?) { toggleCount += 1 }
}
