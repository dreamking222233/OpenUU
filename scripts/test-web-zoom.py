"""Offline regression checks. Install Playwright for Python and its WebKit/Chromium browsers."""
import os
from pathlib import Path
from urllib.parse import urlsplit

from playwright.sync_api import sync_playwright

if not __debug__:
    raise SystemExit("Tests require Python assertions. Disable -O or PYTHONOPTIMIZE.")

WEB = Path(os.environ.get("WEB_DIR", Path(__file__).resolve().parents[1] / "deploy/cloudflare-worker/public/web"))
ORIGIN = "http://127.0.0.1:8123/web/"
# Appended only to the intercepted module in a fresh browser context.
FIXTURE = """
const sent = [];
window.fixture = { state, sent, selectActiveWindow, layoutStageSubwindows, teardownSessionUI, syncStageWindowControls };
state.client = {sendControl: msg => sent.push(msg), close() {}};
el.connectScreen.hidden = true;
el.workbench.hidden = el.sessionTopActions.hidden = el.sessionTelemetryBar.hidden = false;
syncStageWindowControls();
for (const id of [FULL_DESKTOP_WINDOW_ID, 42]) {
  state.windows.set(id, {window_id:id, width:1920, height:1080, kind:0, title:"Demo"});
  state.openMainWindows.add(id);
}
selectActiveWindow(FULL_DESKTOP_WINDOW_ID);
el.stageCanvas.width = 1920;
el.stageCanvas.height = 1080;
fitStageCanvas();
renderTouchFitButton();
stageCtx.fillStyle = "#264875";
stageCtx.fillRect(0, 0, 1920, 1080);
stageCtx.fillStyle = "#fff";
stageCtx.font = "46px system-ui";
stageCtx.fillText("OpenUU", 865, 550);
"""


def serve(route, fixture=True):
    if not route.request.url.startswith(ORIGIN):
        return route.abort()
    name = urlsplit(route.request.url).path[5:] or "index.html"
    if "/" in name or name not in ("index.html", "styles.css") and not name.endswith(".js"):
        return route.abort()
    path = WEB / name
    if not path.is_file():
        return route.abort()
    body = path.read_text() + (FIXTURE if fixture and name == "app.js" else "")
    route.fulfill(body=body, content_type={".html": "text/html", ".css": "text/css",
                                          ".js": "application/javascript"}[path.suffix] + "; charset=utf-8")


def test_profiles(browser):
    context = browser.new_context(is_mobile=True, has_touch=True, locale="zh-CN",
                                  viewport={"width": 390, "height": 844}, service_workers="block")
    context.route("**/*", lambda route: serve(route, False))
    page = context.new_page()
    page.set_default_timeout(5000)
    errors = []
    page.on("pageerror", lambda e: errors.append(str(e)))
    page.on("dialog", lambda d: d.accept())

    def ready():
        page.wait_for_selector("#remember-connection:enabled")

    def fill(code, suffix):
        page.fill("#input-code", code)
        assert not page.input_value("#input-pin")
        page.fill("#input-pin", "test-pin-" + suffix)
        page.evaluate("document.querySelector('.advanced-box').open = true")
        page.fill("#input-relay-token", "test-relay-" + suffix)
        page.click("#remember-connection")
        ready()

    def check(code, suffix):
        assert page.input_value("#input-code").replace(" ", "") == code
        assert page.input_value("#input-pin") == "test-pin-" + suffix
        assert page.input_value("#input-relay-token") == "test-relay-" + suffix

    page.goto(ORIGIN)
    ready()
    assert page.locator("#input-relay-token").get_attribute("type") == "password"
    fill("123456789", "a")
    assert page.locator(".recent-item").count() == 1, page.inner_text(".connection-memory small")
    page.reload()
    ready()
    check("123456789", "a")
    fill("987654321", "b")
    assert page.locator(".recent-item").count() == 2
    page.reload()
    ready()
    check("987654321", "b")
    page.locator(".recent-item").last.click()
    check("123456789", "a")
    page.reload()
    ready()
    check("123456789", "a")
    assert page.evaluate("!JSON.stringify(localStorage).includes('test-')")
    page.evaluate("document.querySelector('.advanced-box').open = true")
    page.fill("#input-relay-url", "https://example.invalid/")
    assert not page.input_value("#input-relay-token")
    page.goto(ORIGIN + "?code=111222333")
    ready()
    assert not page.input_value("#input-pin")
    assert not page.input_value("#input-relay-token").startswith("test-")
    page.locator(".recent-remove").last.click()
    ready()
    page.goto(ORIGIN)
    ready()
    assert page.locator(".recent-item").count() == 1
    check("987654321", "b")
    page.click("#forget-connections")
    ready()
    page.reload()
    ready()
    assert not page.input_value("#input-code") and not page.input_value("#input-pin")
    assert not page.input_value("#input-relay-token").startswith("test-")
    assert not page.locator(".recent-item").count()
    assert not errors, errors
    context.close()


def test(browser, mobile):
    context = browser.new_context(is_mobile=mobile, has_touch=mobile, locale="zh-CN",
                                  viewport={"width": 390, "height": 844} if mobile else
                                  {"width": 1280, "height": 800}, service_workers="block")
    context.route("**/*", serve)
    page = context.new_page()
    errors = []
    page.on("pageerror", lambda e: errors.append(str(e)))
    page.goto(ORIGIN)
    js = page.evaluate
    assert js("!!window.fixture"), errors
    page.wait_for_timeout(120)
    canvas = page.locator("#stage-canvas")
    controls = page.locator("#stage-window-controls")
    assert controls.is_visible()
    assert page.locator("#btn-stage-close").get_attribute("aria-label") == "断开远程连接"
    page.click("#btn-stage-collapse")
    assert js("document.querySelector('#viewport-wrap').classList.contains('stage-collapsed')")
    assert not canvas.is_visible()
    page.click("#btn-stage-collapse")
    assert not js("document.querySelector('#viewport-wrap').classList.contains('stage-collapsed')")
    assert canvas.is_visible()
    buttons = page.locator(".stage-zoom button")
    assert buttons.first.is_visible() == mobile
    box = canvas.bounding_box()
    x, y = box["x"] + box["width"] / 2, box["y"] + box["height"] / 2
    js("fixture.sent.length = 0")
    if not mobile:
        page.mouse.click(x, y)
        assert js("fixture.sent.filter(m => m.type === 'mouse' && m.event_type).map(m=>m.event_type)") == [1, 2]
        assert not errors, errors
        page.click("#btn-stage-close")
        assert not controls.is_visible()
        context.close()
        return

    def percent():
        return buttons.nth(1).inner_text()

    assert percent() == "100%"
    assert buttons.last.bounding_box()["x"] + 34 <= 390
    if browser.browser_type.name == "chromium":
        cdp = context.new_cdp_session(page)

        def touch(kind, *points):
            cdp.send("Input.dispatchTouchEvent", {"type": "touch" + kind, "touchPoints": [
                {"id": i + 1, "x": x + dx, "y": y + dy} for i, (dx, dy) in enumerate(points)]})

        touch("Start", (-40, 0), (40, 0))
        touch("Move", (-80, 0), (80, 0))
        touch("Move", (-50, 0), (110, 0))
        touch("End")
        assert percent() == "200%", percent()
        assert abs(canvas.bounding_box()["x"] - (x - box["width"] + 30)) < 1
        assert not js("fixture.sent.some(m=>['scroll','mouse','mobile_viewport'].includes(m.type))")
        page.touchscreen.tap(x + 30, y)
        click = js("fixture.sent.find(m=>m.event_type === 1)")
        assert abs(click["x"] - 960) < 4 and abs(click["y"] - 540) < 4, click
        buttons.nth(1).tap()
        js("fixture.sent.length = 0")
        touch("Start", (-35, 0), (35, 0))
        touch("Move", (-35, -185), (35, -185))
        touch("End")
        assert not js("fixture.sent.some(m=>['scroll','mouse'].includes(m.type))")
        buttons.nth(1).tap()
        page.touchscreen.tap(x, y)
        assert js("fixture.sent.filter(m=>m.event_type===1).length") == 1

    # Untrusted PointerEvents cannot capture a real hardware pointer.
    js("""() => {
      Element.prototype.setPointerCapture = () => {};
      window.finger = (kind, id, dx, dy, target = "#stage-canvas") => {
        const rect = document.querySelector("#viewport-wrap").getBoundingClientRect();
        document.querySelector(target).dispatchEvent(new PointerEvent("pointer" + kind, {
          bubbles:true, cancelable:true, pointerType:"touch", pointerId:id,
          clientX:rect.x + rect.width / 2 + dx, clientY:rect.y + rect.height / 2 + dy,
        }));
      };
    }""")
    for fit in [True, False]:
        js("(fit) => {fixture.state.touchFitMode = fit; fixture.sent.length = 0}", fit)
        js("""() => {
          finger("down",1,-30,0); finger("down",2,30,0);
          finger("move",1,-90,0); finger("move",2,90,0);
          finger("up",1,-90,0); finger("move",2,95,0); finger("up",2,95,0);
        }""")
        assert percent() == "300%", percent()
        assert not js("fixture.sent.some(m=>['scroll','mouse','mobile_viewport'].includes(m.type))")
        js("fixture.sent.length = 0; finger('down',3,0,0); finger('up',3,0,0)")
        assert js("fixture.sent.filter(m => m.type === 'mouse' && m.event_type).map(m=>m.event_type)") == [1, 2]
        buttons.nth(1).click()
    js("fixture.sent.length = 0; finger('down',1,-30,0); finger('move',1,-22,0)")
    page.wait_for_timeout(350)
    js("""() => {
      finger("down",2,30,0); finger("move",2,82,0);
      finger("up",1,-22,0); finger("up",2,82,0);
    }""")
    assert percent() == "200%"
    assert not js("fixture.sent.some(m=>['scroll','mouse'].includes(m.type))")
    buttons.nth(1).click()
    js("""() => {
      finger("down",1,0,0); finger("move",1,30,0); finger("down",2,70,0);
      finger("up",1,30,0); finger("up",2,70,0);
    }""")
    assert js("fixture.sent.filter(m=>m.type==='mouse').map(m=>m.event_type)") == [1, 3, 2]
    js("""() => {
      fixture.state.touchFitMode = true;
      fixture.sent.length = 0;
      finger("down",1,-30,0); finger("move",1,-30,20); finger("down",2,30,20);
      finger("cancel",1,0,0); finger("cancel",2,0,0);
    }""")
    assert js("fixture.sent.filter(m=>m.type==='scroll').map(m=>m.scroll_phase)") == [1, 4]
    buttons.last.click()
    assert percent() == "150%"
    buttons.first.click()
    assert percent() == "100%"
    js("""() => {
      finger("down",1,0,-10); finger("down",2,0,10);
      finger("move",1,0,-150,"#viewport-wrap"); finger("move",2,0,150,"#viewport-wrap");
      finger("up",1,0,-150); finger("up",2,0,150);
      fixture.state.windows.set(44, {window_id:44, parent_window_id:fixture.state.activeWindowId,
         kind:2, width:192, height:108, rel_x:864, rel_y:486});
      fixture.layoutStageSubwindows();
    }""")
    assert percent() == "500%" and buttons.last.is_disabled()
    assert abs(page.locator(".subwindow-canvas").bounding_box()["width"] - box["width"] / 2) < 3
    page.set_viewport_size({"width": 844, "height": 390})
    page.wait_for_timeout(150)
    assert percent() == "500%"
    js("fixture.selectActiveWindow(42)")
    assert percent() == "100%" and buttons.first.is_disabled()
    buttons.last.click()
    page.click("#btn-stage-close")
    assert not controls.is_visible()
    assert not js("document.querySelector('#canvas-host').style.transform")
    assert not errors, errors
    context.close()


if __name__ == "__main__":
    with sync_playwright() as pw:
        for engine in [pw.chromium, pw.webkit]:
            browser = engine.launch(executable_path=os.getenv(engine.name.upper() + "_PATH"))
            test_profiles(browser)
            print(engine.name, "profiles OK", flush=True)
            for mobile in [True, False]:
                test(browser, mobile)
                print(engine.name, "touch" if mobile else "mouse", "OK", flush=True)
            browser.close()
