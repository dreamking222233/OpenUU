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
window.fixture = { state, sent, selectActiveWindow, layoutStageSubwindows, teardownSessionUI };
state.client = {sendControl: msg => sent.push(msg), close() {}};
el.connectScreen.hidden = true;
el.workbench.hidden = el.sessionTopActions.hidden = el.sessionTelemetryBar.hidden = false;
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


def serve(route):
    if not route.request.url.startswith(ORIGIN):
        return route.abort()
    name = urlsplit(route.request.url).path[5:] or "index.html"
    if "/" in name or name not in ("index.html", "styles.css") and not name.endswith(".js"):
        return route.abort()
    path = WEB / name
    if not path.is_file():
        return route.abort()
    body = path.read_text() + (FIXTURE if name == "app.js" else "")
    route.fulfill(body=body, content_type={".html": "text/html", ".css": "text/css",
                                          ".js": "application/javascript"}[path.suffix] + "; charset=utf-8")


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
    buttons = page.locator(".stage-zoom button")
    assert buttons.first.is_visible() == mobile
    box = canvas.bounding_box()
    x, y = box["x"] + box["width"] / 2, box["y"] + box["height"] / 2
    js("fixture.sent.length = 0")
    if not mobile:
        page.mouse.click(x, y)
        assert js("fixture.sent.filter(m => m.type === 'mouse' && m.event_type).map(m=>m.event_type)") == [1, 2]
        assert not errors, errors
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
    js("fixture.teardownSessionUI()")
    assert not js("document.querySelector('#canvas-host').style.transform")
    assert not errors, errors
    context.close()


if __name__ == "__main__":
    with sync_playwright() as pw:
        for engine in [pw.chromium, pw.webkit]:
            browser = engine.launch(executable_path=os.getenv(engine.name.upper() + "_PATH"))
            for mobile in [True, False]:
                test(browser, mobile)
                print(engine.name, "touch" if mobile else "mouse", "OK", flush=True)
            browser.close()
