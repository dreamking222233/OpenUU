// Local viewport only. Video frames and remote window sizes stay in host coordinates.
const limit = (n, min, max) => Math.max(min, Math.min(max, n));

export function createStageZoom(viewport, host, actions, touchCapable) {
  const controls = document.createElement("div");
  controls.className = "stage-zoom";
  controls.hidden = !touchCapable;
  const buttons = ["−", "100%", "+"].map((text) => {
    const button = document.createElement("button");
    button.type = "button";
    button.textContent = text;
    controls.appendChild(button);
    return button;
  });
  actions.prepend(controls);

  const fingers = new Map();
  const cancelInput = new WeakMap();
  let scale = 1, x = 0, y = 0;
  let local = false;
  let start = null;

  function draw(next, dx, dy) {
    scale = limit(next, 1, 5);
    const maxX = Math.max(0, (host.offsetWidth * scale - viewport.clientWidth) / 2);
    const maxY = Math.max(0, (host.offsetHeight * scale - viewport.clientHeight) / 2);
    x = scale === 1 ? 0 : limit(dx, -maxX, maxX);
    y = scale === 1 ? 0 : limit(dy, -maxY, maxY);
    host.style.transform = scale === 1 ? "" : `translate3d(${x}px, ${y}px, 0) scale(${scale})`;
    buttons[0].disabled = scale <= 1;
    buttons[1].textContent = Math.round(scale * 100) + "%";
    buttons[2].disabled = scale >= 5;
  }

  function measure() {
    const [a, b] = fingers.values();
    const rect = viewport.getBoundingClientRect();
    return {
      cx: (a.clientX + b.clientX - rect.width) / 2 - rect.left,
      cy: (a.clientY + b.clientY - rect.height) / 2 - rect.top,
      distance: Math.max(1, Math.hypot(a.clientX - b.clientX, a.clientY - b.clientY)),
      scale, x, y,
    };
  }

  function rebase() {
    start = fingers.size === 2 ? measure() : null;
  }

  // Cancel the pending tap or finish an existing remote drag before taking over.
  function cancelSingle() {
    if (local || !fingers.size) return;
    const first = fingers.values().next().value;
    cancelInput.get(first.target)?.(first);
  }

  function consume(e) {
    if (e.cancelable) e.preventDefault();
    e.stopImmediatePropagation();
  }

  viewport.addEventListener("pointerdown", (e) => {
    if (e.pointerType !== "touch" || host.hidden) return;
    if (e.target.closest && e.target.closest(".stage-window-controls")) return;
    if (fingers.size) {
      cancelSingle();
      local = true;
    }
    fingers.set(e.pointerId, e);
    if (local || !cancelInput.has(e.target)) {
      viewport.setPointerCapture(e.pointerId);
      consume(e);
    }
    rebase();
  }, true);

  viewport.addEventListener("pointermove", (e) => {
    if (e.pointerType !== "touch") return;
    if (!fingers.has(e.pointerId)) return consume(e);
    fingers.set(e.pointerId, e);
    if (!local) return;
    consume(e);
    if (!start) return;
    const now = measure();
    const next = limit(start.scale * now.distance / start.distance, 1, 5);
    // Keep the same remote point under the fingers as their midpoint moves.
    const ratio = next / start.scale;
    draw(next, now.cx - (start.cx - start.x) * ratio, now.cy - (start.cy - start.y) * ratio);
  }, true);

  function finish(e) {
    if (e.pointerType !== "touch") return;
    if (e.type === "lostpointercapture" && !fingers.has(e.pointerId)) return;
    if (e.type === "lostpointercapture" && !local) cancelSingle();
    if (local || !fingers.has(e.pointerId)) consume(e);
    fingers.delete(e.pointerId);
    // Keep swallowing the last finger after a pinch so it cannot tap the host.
    if (!fingers.size) local = false;
    rebase();
  }
  for (const name of ["pointerup", "pointercancel", "lostpointercapture"]) {
    viewport.addEventListener(name, finish, true);
  }
  for (const name of ["gesturestart", "gesturechange", "gestureend"]) {
    viewport.addEventListener(name, (e) => e.preventDefault(), { passive: false });
  }

  function clearTouches() {
    cancelSingle();
    fingers.clear();
    local = false;
    start = null;
  }
  window.addEventListener("blur", clearTouches);
  window.addEventListener("pagehide", clearTouches);
  buttons.forEach((button, i) => {
    button.addEventListener("click", () => {
      if (fingers.size) return;
      const next = i === 1 ? 1 : limit(scale + (i - 1) * 0.5, 1, 5);
      draw(next, x * next / scale, y * next / scale);
    });
  });
  draw(1, 0, 0);

  return {
    bind(canvas, cancel) {
      if (host.contains(canvas)) cancelInput.set(canvas, cancel);
    },
    setLanguage(lang) {
      const labels = lang === "zh-CN"
        ? ["缩小画面", "恢复完整画面", "放大画面"]
        : ["Zoom out", "Fit to view", "Zoom in"];
      buttons.forEach((button, i) => {
        button.title = labels[i];
        button.setAttribute("aria-label", labels[i]);
      });
    },
    refit() {
      draw(scale, x, y);
      rebase();
    },
    reset() {
      clearTouches();
      draw(1, 0, 0);
    },
  };
}
