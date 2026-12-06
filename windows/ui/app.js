"use strict";
const $ = (q) => document.querySelector(q),
  $$ = (q) => [...document.querySelectorAll(q)];
const bridge = window.chrome?.webview;
const post = (message) => bridge?.postMessage(message);
let timer = new Session(),
  drawer = false,
  previewing = false,
  baseHeight = 366,
  loaded = false,
  skipAnimation = 0,
  skipSequence = 0,
  shownEditor = "",
  lastTray = "",
  lastSecond = -1;
let availableTones = ["Windows Notify", "Windows Ding", "Windows Ringin"];
function glyph(name) {
  const ns = "http://www.w3.org/2000/svg";
  const icon = document.createElementNS(ns, "svg"),
    use = document.createElementNS(ns, "use");
  icon.classList.add("glyph");
  icon.setAttribute("aria-hidden", "true");
  use.setAttribute("href", "#glyph-" + name);
  icon.append(use);
  return icon;
}
const darkMedia = matchMedia("(prefers-color-scheme:dark)"),
  motion = matchMedia("(prefers-reduced-motion:reduce)");
function save() {
  if (!loaded) return;
  let json = JSON.stringify(timer.s);
  if (bridge) post("store:" + json);
  else localStorage.setItem("interval", json);
  post("alarm:" + timer.s.until);
}
function changed() {
  save();
  render();
}
function completion() {
  let p = timer.p;
  if (p.sound) post("sound:" + p.tone + ":" + p.volume);
  if (p.show) post("show");
}
function checkDue() {
  if (timer.due()) {
    completion();
    changed();
    return true;
  }
  return false;
}
function capColor(hex) {
  let c = hex
    .slice(1)
    .match(/../g)
    .map((x) => parseInt(x, 16) / 255)
    .map((x) => (x <= 0.04045 ? x / 12.92 : ((x + 0.055) / 1.055) ** 2.4));
  return c[0] * 0.2126 + c[1] * 0.7152 + c[2] * 0.0722 > 0.68
    ? "#171717"
    : "white";
}
function appearance() {
  const p = timer.p,
    r = document.documentElement,
    dark =
      p.appearance === "Dark" ||
      (p.appearance === "System" && darkMedia.matches);
  r.classList.toggle("dark", dark);
  r.classList.toggle("solid", !p.glass);
  r.style.setProperty("--accent", p.color);
  r.style.setProperty("--on-accent", capColor(p.color));
  // The tinted primary control is more saturated than the matching dial stroke.
  const rgb = p.color
    .slice(1)
    .match(/../g)
    .map((c) => parseInt(c, 16));
  const floor = Math.min(...rgb),
    ceil = Math.max(...rgb);
  r.style.setProperty(
    "--action",
    p.color.toLowerCase() === defaults.color
      ? dark
        ? "#ff8f00"
        : "#ff8700"
      : floor === ceil
        ? p.color
        : "rgb(" +
          rgb
            .map((c) =>
              Math.round(
                (((c - floor) * ceil) / (ceil - floor)) * 0.76 + c * 0.24,
              ),
            )
            .join(" ") +
          ")",
  );
  post("material:" + Number(dark) + ":" + Number(p.glass));
}
function geometry(height) {
  baseHeight = height;
  document.documentElement.style.setProperty("--base", height + "px");
  const margin = document.documentElement.classList.contains("compact") ? 9 : 0;
  const compact =
    height <= 224 + margin ||
    (innerWidth <= 202 + margin && height <= 237 + margin);
  document.documentElement.classList.toggle("compact", compact);
  requestAnimationFrame(() => {
    layoutFace();
    alignSegments();
  });
}
function layoutFace() {
  const face = $("#face"),
    dial = $("#dial");
  const compact = document.documentElement.classList.contains("compact");
  const btnSize = compact ? 25 : bound(26 + (baseHeight - 240) / 6, 26, 38);
  face.style.setProperty("--control-size", btnSize + "px");
  face.style.setProperty("--control-font", btnSize < 33 ? "11px" : "13px");
  if (dial.hidden) return;
  const { width, height } = dial.getBoundingClientRect();
  const radius = Math.max(0, Math.min(width / 2 - 12, (height - 9) / 2));
  const size = compact
    ? Math.min(52, 32 + Math.max(0, height - 66) * 0.19)
    : Math.min(67, radius * 0.61);
  dial.style.setProperty("--diameter", 2 * radius + "px");
  dial.style.setProperty("--clock-box", size * 0.92 + "px");
  const count = $("#clock span").textContent.length;
  const available = compact ? width - 48 : radius * 1.8 - 30;
  const target = Math.min(
    size * 0.775,
    available / ((count - 1) * 0.605 + 0.24 - count * 0.055),
  );
  dial.style.setProperty("--clock-font", Math.max(13, target) + "px");
  dial.style.setProperty(
    "--caption",
    (compact ? 10.5 : bound(radius * 0.12, 11, 13)) + "px",
  );
  dial.style.setProperty(
    "--bar-y",
    Math.max(4, height / 2 - size * 0.62 - 15) - 1.75 + "px",
  );
}
new ResizeObserver(layoutFace).observe($("#dial"));

function segmentGroup(el, options, selected, click) {
  el.replaceChildren();
  for (const opt of options) {
    const button = document.createElement("button");
    button.textContent = opt.label;
    button.type = "button";
    button.setAttribute("aria-pressed", String(selected === opt.value));
    button.onclick = () => click(opt.value);
    el.append(button);
  }
  const buttons = [...el.children];
  let drag = null;
  function centers() {
    return buttons.map((b) => b.offsetLeft + b.offsetWidth / 2);
  }
  function position(clientX) {
    const x = clientX - el.getBoundingClientRect().left,
      stops = centers();
    let right = stops.findIndex((c) => c >= x);
    if (right < 0) right = stops.length - 1;
    const left = Math.max(0, right - 1);
    const t =
      left === right
        ? 0
        : bound((x - stops[left]) / (stops[right] - stops[left]), 0, 1);
    const a = buttons[left],
      b = buttons[right];
    el.style.setProperty(
      "--x",
      a.offsetLeft + (b.offsetLeft - a.offsetLeft) * t + "px",
    );
    el.style.setProperty(
      "--w",
      a.offsetWidth + (b.offsetWidth - a.offsetWidth) * t + "px",
    );
    return t < 0.5 ? left : right;
  }
  el.onpointerdown = (e) => {
    if (e.button !== 0) return;
    drag = { id: e.pointerId, x: e.clientX, moved: false };
  };
  el.onpointermove = (e) => {
    if (!drag || e.pointerId !== drag.id || !(e.buttons & 1)) return;
    if (!drag.moved && Math.abs(e.clientX - drag.x) < 3) return;
    drag.moved = true;
    el.setPointerCapture(e.pointerId);
    el.classList.add("sliding");
    position(e.clientX);
  };
  el.onpointerup = (e) => {
    if (drag?.moved) {
      const index = position(e.clientX);
      click(options[index].value);
    }
    drag = null;
    el.classList.remove("sliding");
    alignSegment(el);
  };
  el.onpointercancel = () => {
    drag = null;
    el.classList.remove("sliding");
    alignSegment(el);
  };
  el.onkeydown = (e) => {
    const offset = e.key === "ArrowLeft" ? -1 : e.key === "ArrowRight" ? 1 : 0;
    if (!offset) return;
    e.preventDefault();
    const index = bound(
      buttons.indexOf(e.target) + offset,
      0,
      buttons.length - 1,
    );
    buttons[index].focus();
    buttons[index].click();
  };
  alignSegment(el);
}
const segmentMeasure = document.createElement("canvas").getContext("2d");
function fitSegments(el, buttons) {
  const width = el.clientWidth;
  const labels = buttons.map((b) => b.textContent);
  const key = width + ":" + labels.join("|");
  if (el.dataset.fit === key) return;
  el.dataset.fit = key;
  const family = getComputedStyle(el).fontFamily;
  function measure(size) {
    segmentMeasure.font = "440 " + size + "px " + family;
    return labels.map((text) =>
      Math.ceil(segmentMeasure.measureText(text).width),
    );
  }
  const natural = measure(11).reduce((a, b) => a + b, 0);
  const fontSize = bound((11 * (width - 36)) / natural, 8, 11);
  const lengths = measure(fontSize),
    total = lengths.reduce((a, b) => a + b, 0);
  const pad = Math.max(0, width - total) / buttons.length;
  let used = 0;
  buttons.forEach((button, i) => {
    const w =
      i === buttons.length - 1
        ? width - used
        : Math.floor(lengths[i] * Math.min(1, width / total) + pad);
    button.style.flex = "0 0 " + w + "px";
    button.style.fontSize = fontSize + "px";
    used += w;
  });
}
document.fonts.ready.then(() => {
  for (const el of $$(".segments")) delete el.dataset.fit;
  alignSegments();
});
function alignSegment(el) {
  if (!el.offsetWidth || el.classList.contains("sliding")) return;
  const buttons = [...el.children];
  if (!buttons.length) return;
  fitSegments(el, buttons);
  for (const b of buttons)
    b.classList.toggle(
      "divider",
      b.previousElementSibling?.getAttribute("aria-pressed") === "false" &&
        b.getAttribute("aria-pressed") === "false",
    );
  let b = el.querySelector('[aria-pressed="true"]');
  if (b) {
    el.style.setProperty("--x", b.offsetLeft + "px");
    el.style.setProperty("--w", b.offsetWidth + "px");
  }
}
function alignSegments() {
  $$(".segments").forEach(alignSegment);
}
function draw(fraction) {
  let f = bound(fraction, 0, 1);
  const angle = f * 2 * Math.PI;
  const arc =
    f >= 1
      ? "M50 0 A50 50 0 1 1 50 100 A50 50 0 1 1 50 0"
      : "M50 0 A50 50 0 " +
        (f > 0.5 ? 1 : 0) +
        " 1 " +
        (50 + 50 * Math.sin(angle)) +
        " " +
        (50 - 50 * Math.cos(angle));
  $("#ring").setAttribute("d", arc);
  $("#ring").style.opacity = f > 0 ? 1 : 0;
  $("#flat b").style.transform = "scaleX(" + f + ")";
}
function animateRing(from, to, ms, token, finished) {
  let t0 = performance.now();
  function frame(t) {
    if (token !== skipAnimation) return;
    let k = bound((t - t0) / ms, 0, 1);
    draw(from + (to - from) * (k * k * (3 - 2 * k)));
    if (k < 1) requestAnimationFrame(frame);
    else finished();
  }
  requestAnimationFrame(frame);
}
function skip() {
  if (timer.planning || timer.s.edit || skipAnimation) return;
  const token = (skipAnimation = ++skipSequence),
    advance = () => {
      timer.advance();
      changed();
      animateRing(1, 0, 240, token, () =>
        animateRing(0, timer.left / timer.s.total, 160, token, () => {
          skipAnimation = 0;
        }),
      );
    };
  if (motion.matches || document.hidden) {
    timer.advance();
    skipAnimation = 0;
    changed();
    return;
  }
  animateRing(timer.left / timer.s.total, 1, 220, token, advance);
}
function setDrawer(open) {
  drawer = open;
  if (!open) {
    if (previewing) post("preview:stop");
    $("#panel").classList.remove("drawer-overflow");
    $("#panel").scrollTop = 0;
  }
  $("#drawer").hidden = !open;
  $("#gear").setAttribute("aria-expanded", String(open));
  if (open) settings();
  post("drawer:" + Number(open));
}
function option(k, v) {
  if (previewing && (k === "tone" || (k === "sound" && !v)))
    post("preview:stop");
  if (previewing && k === "volume") post("previewVolume:" + v);
  if (timer.set(k, v)) completion();
  save();
  render();
  if (k === "appearance" || k === "glass" || k === "color") appearance();
}
function render() {
  let s = timer.s,
    p = timer.p,
    e = timer.planning || !!s.edit;
  const options = timer.available();
  let phaseEl = $("#phases");
  const key = options.join("|");
  if (phaseEl.dataset.options !== key) {
    phaseEl.dataset.options = key;
    segmentGroup(
      phaseEl,
      options.map((v) => ({ label: titles[v], value: v })),
      s.phase,
      (v) => {
        if (timer.s.phase === v) return;
        skipAnimation = 0;
        timer.select(v);
        changed();
      },
    );
  } else
    [...phaseEl.children].forEach((b, i) =>
      b.setAttribute("aria-pressed", String(options[i] === s.phase)),
    );
  phaseEl.hidden = options.length < 2 || e;
  $("#face").classList.toggle("editing", e);
  $("#dial").hidden = e;
  $("#controls").hidden = e;
  $("#editor").hidden = !e;
  if (e && drawer) setDrawer(false);
  if (e) renderEditor();
  else shownEditor = "";
  const compact = document.documentElement.classList.contains("compact");
  let title = s.until ? "Pause" : timer.left === s.total ? "Start" : "Resume";
  buttonLabel($("#play"), title, timer.s.until ? "pause" : "play", compact);
  buttonLabel($("#reset"), "Cancel", "reset", compact);
  $("#reset").disabled = !s.until && s.left === s.total;
  $("#period").textContent =
    s.phase === "focus" ? "Period " + s.round + " of " + timer.count : "Break";
  $("#until").classList.toggle("live", !!s.until);
  if (s.until) {
    $("#until").replaceChildren();
    let icon = glyph("notifications");
    $("#until").append(
      icon,
      " " +
        new Date(s.until).toLocaleTimeString([], {
          hour: "numeric",
          minute: "2-digit",
        }),
    );
  }
  const headerFinish = $("#headerFinish");
  $("#dial").classList.toggle("running", !!s.until);
  headerFinish.replaceChildren(
    ...[...$("#until").childNodes].map((n) => n.cloneNode(true)),
  );
  headerFinish.hidden = !s.until;
  lastSecond = -1;
  tick();
  scheduleTick();
  requestAnimationFrame(() => {
    layoutFace();
    alignSegments();
  });
}
function buttonLabel(btn, title, symbol, small) {
  btn.setAttribute("aria-label", title);
  if (small) {
    btn.replaceChildren(glyph(symbol === "reset" ? "refresh-outline" : symbol));
  } else btn.textContent = title;
}
function tick() {
  if (!loaded) return;
  if (checkDue()) return;
  const s = timer.s,
    n = Math.ceil(timer.left);
  if (!skipAnimation) draw(timer.left / s.total);
  if (lastSecond !== n) {
    lastSecond = n;
    const clock = $("#clock span"),
      display = stamp(n);
    const lengthChanged = clock.textContent.length !== display.length;
    clock.textContent = display;
    if (lengthChanged) layoutFace();
    let text = timer.planning
      ? "Plan your next session"
      : stamp(n) + "  " + titles[s.phase];
    const status = [
      Number(!!s.until),
      Number(!timer.planning && !s.edit),
      Number(timer.p.trayTime),
      text,
      s.until ? "Pause" : n === s.total ? "Start" : "Resume",
    ].join("|");
    if (status !== lastTray) {
      post("status:" + status);
      lastTray = status;
    }
  }
}
let animationFrame = 0;
function scheduleTick() {
  if (!animationFrame && timer.s.until && !document.hidden)
    animationFrame = requestAnimationFrame(() => {
      animationFrame = 0;
      tick();
      scheduleTick();
    });
}
function button(text, fn, type = "pill", label) {
  let b = document.createElement("button");
  b.className = type;
  b.textContent = text;
  b.onclick = fn;
  if (label) b.setAttribute("aria-label", label);
  return b;
}
function units(block, total, update, submit) {
  const values = [
      Math.floor(total / 3600),
      Math.floor(total / 60) % 60,
      total % 60,
    ],
    names = ["Hours", "Minutes", "Seconds"];
  block.className = "unitBlock";
  let fields = document.createElement("div");
  {
    const labels = document.createElement("div");
    labels.className = "unitLabels";
    ["hr", "", "min", "", "sec"].forEach((t) => {
      let a = document.createElement("span");
      a.textContent = t;
      labels.append(a);
    });
    fields.className = "units";
    block.append(labels, fields);
  }
  const inputs = [];
  let typing = false;
  function commit() {
    let ns = inputs.map((i) => Number(i.value) || 0);
    let time = ns[0] * 3600 + ns[1] * 60 + ns[2];
    update(time);
    return time;
  }
  values.forEach((v, j) => {
    if (j) {
      let colon = document.createElement("b");
      colon.textContent = ":";
      fields.append(colon);
    }
    let i = document.createElement("input");
    i.type = "text";
    i.inputMode = "numeric";
    i.autocomplete = "off";
    i.spellcheck = false;
    i.setAttribute("aria-label", names[j]);
    let max = j === 0 ? 99 : 59;
    i.maxLength = String(max).length;
    i.value = String(v).padStart(2, "0");
    inputs.push(i);
    fields.append(i);
    i.onfocus = () => {
      typing = true;
      i.select();
    };
    i.onpointerup = (ev) => {
      if (typing) {
        i.select();
        typing = false;
      }
    };
    i.onkeydown = (ev) => {
      if (ev.key === "Enter") {
        ev.preventDefault();
        commit();
        submit?.();
      } else if (ev.key === "ArrowLeft" && i.selectionStart === 0 && j) {
        ev.preventDefault();
        inputs[j - 1].focus();
      } else if (
        ev.key === "ArrowRight" &&
        i.selectionEnd === i.value.length &&
        j < inputs.length - 1
      ) {
        ev.preventDefault();
        inputs[j + 1].focus();
      } else if (ev.key === "ArrowUp" || ev.key === "ArrowDown") {
        ev.preventDefault();
        i.value = String(
          bound(
            (Number(i.value) || 0) + (ev.key === "ArrowUp" ? 1 : -1),
            0,
            max,
          ),
        ).padStart(2, "0");
        commit();
        i.select();
      }
    };
    i.oninput = () => {
      i.value = i.value.replace(/[^0-9]/g, "").slice(0, i.maxLength);
      if (+i.value > max) i.value = String(max);
      commit();
      if (i.value.length >= 2 && j < inputs.length - 1) inputs[j + 1].focus();
    };
    i.onblur = () => {
      i.value = String(Number(i.value) || 0).padStart(2, "0");
    };
  });
}
function renderEditor() {
  let s = timer.s,
    d = timer.planning ? s.draft : null,
    key = d?.step ?? "edit",
    el = $("#editor");
  const compact = document.documentElement.classList.contains("compact"),
    layoutKey = key + compact;
  if (shownEditor === layoutKey) return;
  shownEditor = layoutKey;
  el.replaceChildren();
  let body = document.createElement("div");
  body.className = "editBody";
  let h = document.createElement("h1");
  h.textContent = {
    goal: "How long do you want to study?",
    interval: "How often do you want a break?",
    rest: "How long should each break be?",
    review: "Your plan",
    edit: "Edit time",
  }[key];
  body.append(h);
  let foot = document.createElement("footer");
  el.append(body, foot);
  const next = () => {
    if (d) timer.next();
    else timer.endEdit(true);
    changed();
  };
  let primary = button(
    key === "edit" ? "Save" : key === "review" ? "Start" : "Next",
    next,
    "pill accent",
  );
  if (key !== "review") {
    let field = {
        goal: "total",
        interval: "every",
        rest: "rest",
        edit: "value",
      }[key],
      obj = d ?? s.edit,
      holder = document.createElement("div");
    body.append(holder);
    units(
      holder,
      obj[field],
      (v) => {
        obj[field] = v;
        primary.disabled = !v;
        save();
      },
      next,
    );
    primary.disabled = !obj[field];
  } else {
    let count = d.breaks ? Math.ceil(d.total / d.every) : 1,
      rows = document.createElement("div");
    rows.className = "review";
    let full = Math.floor(d.total / d.every),
      last = d.total % d.every;
    let focus =
      count > 1
        ? (full > 1 ? full + " × " : "") +
          words(d.every) +
          (last ? " + " + words(last) : "")
        : words(d.total);
    for (const [k, v] of [
      ["Focus", focus],
      [
        "Breaks",
        count === 1
          ? "None"
          : (count > 2 ? count - 1 + " × " : "") + words(d.rest),
      ],
      ["Total", words(d.total + (count - 1) * d.rest)],
    ]) {
      let a = document.createElement("span"),
        b = document.createElement("strong");
      a.textContent = k;
      b.textContent = v;
      rows.append(a, b);
    }
    body.append(rows);
  }
  const act = (fn) => () => {
    fn();
    changed();
  };
  if (key === "edit") {
    foot.append(
      button(
        "Cancel",
        act(() => timer.endEdit(false)),
      ),
    );
    const newSession = button(
      "New session",
      act(() => {
        s.draft = timer.newDraft(null);
      }),
    );
    if (compact) {
      newSession.setAttribute("aria-label", "New session");
      newSession.replaceChildren(glyph("calendar-outline"));
      newSession.className = "circle";
    }
    (compact ? foot : body).append(newSession);
  } else if (key !== "goal" || s.edit) {
    let b = button(
      key === "interval" && compact ? "‹" : "Back",
      act(() => timer.back()),
      key === "interval" && compact ? "circle" : "pill",
      "Back",
    );
    if (key === "interval" && compact)
      b.replaceChildren(glyph("chevron-back-outline"));
    foot.append(b);
  } else if (d.recovery)
    foot.append(
      button(
        "Take break",
        act(() => timer.recovery()),
      ),
    );
  if (key === "interval")
    (compact ? foot : body).append(
      button(
        "No breaks",
        act(() => timer.noBreaks()),
        "pill noBreaks",
      ),
    );
  foot.append(primary);
}
function durationInput(seconds, label, change) {
  const field = document.createElement("input");
  field.className = "duration-field";
  field.type = "text";
  field.inputMode = "numeric";
  field.setAttribute("aria-label", label + " duration");
  field.autocomplete = "off";
  field.spellcheck = false;
  let last = seconds,
    minuteBuffer = "",
    originalSeconds = seconds % 60;
  const format = (n) =>
    String(Math.floor(n / 60)).padStart(2, "0") +
    ":" +
    String(n % 60).padStart(2, "0");
  field.value = stamp(last);
  function select(i) {
    const colon = field.value.indexOf(":");
    i = bound(i, 0, field.value.length - 1);
    if (i === colon) i++;
    field.setSelectionRange(i, i + 1);
  }
  function assign(m, s) {
    if (m > 999 || s > 59) return false;
    last = Math.max(1, m * 60 + s);
    field.value = format(last);
    change(last);
    return true;
  }
  function forward() {
    const fields = $$(".duration-field"),
      next = fields[fields.indexOf(field) + 1];
    if (next) next.focus();
    else select(field.value.length - 1);
  }
  function type(digit) {
    let text = field.value,
      i = field.selectionStart,
      col = text.indexOf(":");
    if (i === col) i++;
    if (i === 0) {
      minuteBuffer = digit;
      originalSeconds = last % 60;
    } else if (minuteBuffer.length)
      minuteBuffer = (minuteBuffer + digit).slice(0, 3);
    if (i === col + 1 && +digit > 5) return;
    text = text.slice(0, i) + digit + text.slice(i + 1);
    let [m, s] = text.split(":").map(Number);
    if (!assign(m, s)) return;
    if (i === text.length - 1) forward();
    else if (field.value.length < text.length) select(0);
    else select(i + 1);
  }
  field.onfocus = () => {
    field.value = format(last);
    minuteBuffer = "";
    select(0);
  };
  field.onpointerup = () => select(field.selectionStart);
  field.onbeforeinput = (e) => {
    e.preventDefault();
    if (e.inputType === "insertText" && /^\d$/.test(e.data)) type(e.data);
  };
  field.onkeydown = (e) => {
    const col = field.value.indexOf(":");
    let i = field.selectionStart;
    if (e.key === "ArrowLeft" || e.key === "ArrowRight") {
      e.preventDefault();
      minuteBuffer = "";
      const step = e.key === "ArrowLeft" ? -1 : 1;
      i += step;
      if (i === col) i += step;
      select(i);
    } else if (e.key === "Home" || e.key === "End") {
      e.preventDefault();
      select(e.key === "Home" ? 0 : field.value.length - 1);
    } else if (e.key === "Backspace" || e.key === "Delete") {
      e.preventDefault();
      minuteBuffer = "";
      if (field.selectionEnd - i === field.value.length) {
        assign(0, 1);
        select(0);
        return;
      }
      if (e.key === "Backspace") {
        i = Math.max(0, i - 1);
        if (i === col) i--;
      }
      let t = field.value.split("");
      t[i] = "0";
      let [m, s] = t.join("").split(":").map(Number);
      assign(m, s);
      select(i);
    } else if (e.key === ":") {
      e.preventDefault();
      if (minuteBuffer) assign(+minuteBuffer, originalSeconds);
      minuteBuffer = "";
      select(field.value.indexOf(":") + 1);
    } else if (e.key === "Enter") {
      e.preventDefault();
      forward();
    }
  };
  field.onpaste = (e) => {
    e.preventDefault();
    let text = e.clipboardData.getData("text").trim();
    if (/^\d{1,5}$/.test(text)) {
      text = text.padStart(3, "0");
      text = text.slice(0, -2) + ":" + text.slice(-2);
    }
    let a = /^(\d{1,3}):(\d{2})$/.exec(text);
    if (a && assign(+a[1], +a[2])) forward();
  };
  field.onblur = () => (field.value = stamp(last));
  return field;
}

function settings() {
  let el = $("#drawer"),
    scroll = el.scrollTop;
  el.replaceChildren();
  let p = timer.p;
  const group = (name) => {
    let g = document.createElement("fieldset"),
      l = document.createElement("legend");
    l.textContent = name;
    g.append(l);
    el.append(g);
    return g;
  };
  function row(g, title, input) {
    let label = document.createElement("label");
    label.className = "row";
    let span = document.createElement("span");
    span.textContent = title;
    label.append(span, input);
    g.append(label);
  }
  function check(g, title, k, reload = false) {
    let i = document.createElement("input");
    i.type = "checkbox";
    i.checked = p[k];
    i.onchange = () => {
      option(k, i.checked);
      if (reload) settings();
    };
    row(g, title, i);
  }
  let a = group("Appearance"),
    themes = document.createElement("div");
  themes.className = "segments";
  themes.setAttribute("aria-label", "Appearance");
  row(a, "Appearance", themes);
  segmentGroup(
    themes,
    ["System", "Light", "Dark"].map((v) => ({ label: v, value: v })),
    p.appearance,
    (v) => {
      option("appearance", v);
      [...themes.children].forEach((b) =>
        b.setAttribute("aria-pressed", String(b.textContent === v)),
      );
      alignSegment(themes);
    },
  );
  check(a, "Liquid Glass", "glass");
  let color = button("", "", "colorWell", "Secondary color");
  color.style.background = p.color;

  row(a, "Secondary color", color);
  color.parentNode.classList.add("colorRow");
  let palette = document.createElement("div");
  palette.className = "palette";
  palette.hidden = true;
  palette.setAttribute("aria-label", "Secondary colors");
  a.append(palette);
  for (const hex of [
    defaults.color,
    "#ed655b",
    "#d95d95",
    "#936be7",
    "#5288e8",
    "#29a4a4",
    "#58a369",
  ]) {
    let swatch = button(
      "",
      () => {
        option("color", hex);
        color.style.background = hex;
        palette.hidden = true;
      },
      "swatch",
      hex,
    );
    swatch.style.background = hex;
    palette.append(swatch);
  }
  palette.append(
    button(
      "More colors",
      () => {
        palette.hidden = true;
        post("color:" + p.color);
      },
      "more",
    ),
  );
  color.onclick = () => {
    palette.hidden = !palette.hidden;
    color.setAttribute("aria-expanded", String(!palette.hidden));
  };
  let durations = group("Durations");
  for (let phase of [
    "focus",
    ...(p.shortEnabled ? ["short"] : []),
    ...(p.longEnabled ? ["long"] : []),
  ]) {
    const current = timer.s.plan ? timer.length(phase) : p[phase];
    row(
      durations,
      titles[phase],
      durationInput(current, titles[phase], (v) => option(phase, v)),
    );
  }
  let bs = group("Break schedule");
  check(bs, "Breaks", "shortEnabled", true);
  check(bs, "Long breaks", "longEnabled", true);
  let stepper = document.createElement("div"),
    count = document.createElement("span"),
    arrows = document.createElement("div");
  stepper.className = "stepper";
  arrows.className = "stepArrows";
  function refreshCount() {
    count.textContent =
      p.periods + (p.periods === 1 ? " session" : " sessions");
    up.disabled = p.periods >= 24;
    down.disabled = p.periods <= 1;
  }
  function step(delta) {
    option("periods", bound(p.periods + delta, 1, 24));
    refreshCount();
  }
  const up = button("", () => step(1), "", "Increase sessions"),
    down = button("", () => step(-1), "", "Decrease sessions");
  for (const control of [up, down]) {
    control.append(glyph("chevron-back-outline"));
    arrows.append(control);
  }
  stepper.append(count, arrows);
  refreshCount();
  row(bs, p.longEnabled ? "Long break after" : "Sessions per cycle", stepper);
  let auto = group("Start automatically");
  if (p.shortEnabled || p.longEnabled) check(auto, "Breaks", "autoBreak");
  check(auto, "Focus sessions", "autoFocus", true);
  if (p.autoFocus && p.longEnabled)
    check(auto, "Pause after long breaks", "pauseLong");
  let end = group("When a session ends");
  check(end, "Show timer", "show");
  check(end, "Play sound", "sound", true);
  if (p.sound) {
    let wrap = document.createElement("div"),
      s = document.createElement("select");
    s.setAttribute("aria-label", "Completion sound");
    for (const t of availableTones) {
      let o = new Option(t.replace("Windows ", ""), t);
      s.add(o);
    }
    s.value = p.tone;
    s.onchange = () => option("tone", s.value);
    let b = button(
      "",
      () =>
        post(
          previewing ? "preview:stop" : "preview:" + p.tone + ":" + p.volume,
        ),
      "icon",
      "Preview sound",
    );
    wrap.style.cssText = "display:flex;align-items:center";
    b.id = "soundPreview";
    previewIcon(b);
    wrap.append(s, b);
    row(end, "Sound", wrap);
    let vol = document.createElement("input");
    vol.type = "range";
    vol.min = 0;
    vol.max = 100;
    vol.value = p.volume;
    vol.oninput = () => option("volume", +vol.value);
    row(end, "Volume", vol);
  }
  el.scrollTop = scroll;
}
function previewIcon(b) {
  b.replaceChildren(glyph(previewing ? "stop" : "volume-high-outline"));
  b.setAttribute("aria-label", previewing ? "Stop preview" : "Preview sound");
}
function restore(data) {
  if (loaded) return;
  try {
    timer = new Session(data ? JSON.parse(data) : null);
  } catch {
    timer = new Session();
  }
  loaded = true;
  appearance();
  checkDue();
  render();
  save();
  scheduleTick();
}
function nativeMessage(msg) {
  if (msg.startsWith("init:")) restore(msg.slice(5));
  else if (msg.startsWith("previewing:")) {
    previewing = msg.endsWith(":1");
    const b = $("#soundPreview");
    if (b) previewIcon(b);
  } else if (msg.startsWith("drawerFit:")) {
    const small = drawer && msg === "drawerFit:small";
    $("#panel").classList.toggle("drawer-overflow", small);
    if (small)
      setTimeout(() => {
        if (drawer)
          $("#panel").scrollTo({
            top: Math.max(0, baseHeight - 38),
            behavior: motion.matches ? "instant" : "smooth",
          });
      }, 145);
  } else if (msg.startsWith("tones:")) {
    availableTones = msg.slice(6).split("\n").filter(Boolean);
    if (availableTones.length && !availableTones.includes(timer.p.tone)) {
      timer.p.tone = availableTones[0];
      save();
    }
    if (drawer) settings();
  } else if (msg.startsWith("height:")) {
    geometry(Number(msg.slice(7)));
    if (loaded) render();
  } else if (msg === "toggle") {
    $("#play").click();
  } else if (msg === "skip") skip();
  else if (msg === "due") tick();
  else if (msg === "traytime") option("trayTime", !timer.p.trayTime);
  else if (msg.startsWith("color:")) {
    option("color", msg.slice(6));
    if (drawer) settings();
  }
}
$("#play").onclick = () => {
  if (!checkDue()) timer.toggle();
  changed();
};
$("#reset").onclick = () => {
  timer.reset();
  changed();
};
$("#skip").onclick = skip;
$("#clock").onclick = () => {
  timer.beginEdit();
  changed();
};
$("#minimize").onclick = () => post("hide");
$("#gear").onclick = () => setDrawer(!drawer);
document.addEventListener("pointerdown", (e) => {
  if (
    e.button !== 0 ||
    e.target.closest("button,input,select,label,#drawer,#editor")
  )
    return;
  if (e.target.closest("#face")) {
    post("drag");
  }
});
document.addEventListener("keydown", (e) => {
  if (e.target.closest("input,select")) return;
  if (
    e.code === "Space" &&
    !e.target.closest("button") &&
    !timer.planning &&
    !timer.s.edit
  ) {
    e.preventDefault();
    $("#play").click();
  }
  if (e.key === "Escape") {
    if (drawer) setDrawer(false);
    else post("hide");
  }
});
darkMedia.addEventListener("change", appearance);
new ResizeObserver(alignSegments).observe($("#panel"));
document.addEventListener("visibilitychange", () => {
  if (!document.hidden) {
    tick();
    scheduleTick();
  }
});
if (bridge) {
  bridge.addEventListener("message", (e) => nativeMessage(String(e.data)));
  post("ready");
} else {
  geometry(innerHeight);
  addEventListener("resize", () => {
    if (!drawer) {
      geometry(innerHeight);
      render();
    }
  });
  restore(localStorage.getItem("interval"));
}
// The WebView owns the client area, so forward edge drags to the native window.
const edgeCursor = {
  10: "ew-resize",
  11: "ew-resize",
  12: "ns-resize",
  13: "nwse-resize",
  14: "nesw-resize",
  15: "ns-resize",
  16: "nesw-resize",
  17: "nwse-resize",
};
function edgeAt(x, y) {
  let l = x < 5,
    r = x >= innerWidth - 5,
    t = y < 5,
    b = y >= innerHeight - 5;
  return t
    ? l
      ? 13
      : r
        ? 14
        : 12
    : b
      ? l
        ? 16
        : r
          ? 17
          : 15
      : l
        ? 10
        : r
          ? 11
          : 0;
}
document.addEventListener("pointermove", (e) => {
  document.body.style.cursor = edgeCursor[edgeAt(e.clientX, e.clientY)] || "";
});
document.addEventListener(
  "pointerdown",
  (e) => {
    let edge = edgeAt(e.clientX, e.clientY);
    if (!edge || e.button !== 0) return;
    e.stopImmediatePropagation();
    e.preventDefault();
    post("resize:" + edge);
  },
  true,
);
