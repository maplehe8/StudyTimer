"use strict";
const defaults = {
  focus: 1500,
  short: 300,
  long: 900,
  periods: 4,
  shortEnabled: true,
  longEnabled: true,
  autoFocus: false,
  autoBreak: false,
  pauseLong: false,
  show: true,
  sound: true,
  tone: "Windows Notify",
  volume: 100,
  appearance: "System",
  glass: true,
  color: "#ff9230",
  paletteVersion: 3,
  trayTime: true,
};
const titles = { focus: "Focus", short: "Break", long: "Long Break" };
const bound = (v, lo, hi) => Math.min(hi, Math.max(lo, v));
const stamp = (s) =>
  Math.floor(Math.ceil(s) / 60) +
  ":" +
  String(Math.ceil(s) % 60).padStart(2, "0");
const words = (s) =>
  [
    [Math.floor(s / 3600), "h"],
    [Math.floor(s / 60) % 60, "m"],
    [s % 60, "s"],
  ]
    .filter((x) => x[0])
    .map((x) => x.join(""))
    .join(" ");
const fresh = () => ({
  settings: { ...defaults },
  phase: "focus",
  round: 1,
  left: 1500,
  total: 1500,
  until: 0,
  plan: null,
  draft: null,
  edit: null,
});
class Session {
  constructor(saved, now = () => Date.now()) {
    this.now = now;
    this.s =
      saved &&
      saved.settings &&
      Object.hasOwn(titles, saved.phase) &&
      saved.total > 0 &&
      Number.isFinite(saved.left)
        ? saved
        : fresh();
    if (
      !this.s.settings.paletteVersion &&
      this.s.settings.color?.toLowerCase() === "#ff9500"
    )
      this.s.settings.color = defaults.color;
    if (
      this.s.settings.paletteVersion === 2 &&
      this.s.settings.color === "#ff922f"
    )
      this.s.settings.color = defaults.color;
    this.s.settings = {
      ...defaults,
      ...this.s.settings,
      paletteVersion: defaults.paletteVersion,
    };
  }
  get p() {
    return this.s.settings;
  }
  get count() {
    let p = this.s.plan;
    return p ? (p.breaks ? Math.ceil(p.total / p.every) : 1) : this.p.periods;
  }
  get left() {
    return this.s.until
      ? bound((this.s.until - this.now()) / 1000, 0, this.s.total)
      : this.s.left;
  }
  available() {
    let { draft, plan, round } = this.s;
    if (draft) return [];
    return plan
      ? [
          "focus",
          ...(this.plannedBreaks() && round < this.count ? ["short"] : []),
        ]
      : [
          "focus",
          ...(this.p.shortEnabled ? ["short"] : []),
          ...(this.p.longEnabled ? ["long"] : []),
        ];
  }
  plannedBreaks() {
    return this.s.plan?.enabled ?? this.s.plan?.breaks;
  }
  length(phase = this.s.phase) {
    let { plan, round } = this.s;
    if (!plan) return this.p[phase];
    if (phase === "short") return plan.rest;
    return (
      plan.override ??
      (plan.breaks
        ? Math.min(plan.every, plan.total - (round - 1) * plan.every)
        : plan.total)
    );
  }
  reset() {
    this.s.until = 0;
    this.s.total = this.s.left = this.length();
  }
  toggle() {
    if (this.planning || this.s.edit) return;
    if (this.s.until) {
      this.s.left = this.left;
      this.s.until = 0;
    } else this.s.until = this.now() + this.s.left * 1000;
  }
  select(phase) {
    let s = this.s;
    if (!this.available().includes(phase) || s.edit) return;
    if (s.plan && s.phase === "short" && phase === "focus") s.round++;
    if (!s.plan) {
      if (phase === "long") s.round = this.count;
      if (phase === "short" && s.round === this.count) s.round = 1;
    }
    s.phase = phase;
    this.reset();
  }
  get planning() {
    return !!this.s.draft && this.s.draft.step !== "recovery";
  }
  newDraft(recovery) {
    let { plan } = this.s;
    return {
      step: "goal",
      total: plan
        ? plan.override
          ? Math.min(359999, this.count * plan.override)
          : plan.total
        : Math.min(359999, this.p.focus * this.p.periods),
      every: plan ? (plan.override ?? plan.every) : this.p.focus,
      rest: plan?.rest ?? this.p.short,
      breaks: plan ? this.plannedBreaks() : this.p.shortEnabled,
      recovery,
    };
  }
  nextFocus() {
    this.s.round = (this.s.round % this.count) + 1;
    this.s.phase = "focus";
    this.reset();
  }
  finishPlan() {
    this.s.draft = this.newDraft(
      this.p.longEnabled ? "long" : this.p.shortEnabled ? "short" : null,
    );
    this.s.plan = null;
    this.s.round = 1;
    this.s.phase = "focus";
    this.reset();
  }
  advance(natural = false) {
    const s = this.s;
    if (this.planning || s.edit) return;
    if (s.draft?.step === "recovery") {
      s.draft.step = "goal";
      s.draft.recovery = null;
      s.phase = "focus";
      s.round = 1;
      this.reset();
      return;
    }
    if (s.phase === "focus" && s.round === this.count && (natural || s.plan)) {
      this.finishPlan();
      return;
    }
    const stop = s.phase === "long" && this.p.pauseLong;
    if (s.plan) {
      if (s.phase === "focus" && this.plannedBreaks()) s.phase = "short";
      else {
        s.round++;
        s.phase = "focus";
      }
      this.reset();
    } else if (
      s.phase === "focus" &&
      s.round === this.count &&
      this.p.longEnabled
    )
      this.select("long");
    else if (s.phase === "focus" && this.p.shortEnabled) {
      s.phase = "short";
      this.reset();
    } else this.nextFocus();
    if (
      natural &&
      !stop &&
      (s.phase === "focus" ? this.p.autoFocus : this.p.autoBreak)
    )
      this.toggle();
  }
  due() {
    if (this.s.until && this.now() >= this.s.until) {
      this.advance(true);
      return true;
    }
    return false;
  }
  set(key, value) {
    let s = this.s,
      p = this.p,
      elapsed = s.total - this.left,
      running = !!s.until;
    p[key] = value;
    if (s.plan && key === "focus") s.plan.override = value;
    if (s.plan && key === "short") s.plan.rest = value;
    if (s.plan && key === "shortEnabled") s.plan.enabled = value;
    if (!s.plan && key === "periods")
      s.round = s.phase === "long" ? value : Math.min(s.round, value);
    if (s.draft?.recovery && !p[s.draft.recovery + "Enabled"]) {
      if (s.draft.step === "recovery") this.advance();
      s.draft.recovery = null;
    }
    if (
      !this.planning &&
      !s.edit &&
      key.endsWith("Enabled") &&
      s.phase !== "focus" &&
      key === s.phase + "Enabled" &&
      !value
    ) {
      this.nextFocus();
      return false;
    }
    if (key !== s.phase || s.edit || this.planning) return false;
    s.total = this.length();
    s.left = Math.max(0, s.total - elapsed);
    if (!s.left) {
      this.advance(true);
      return true;
    }
    s.until = running ? this.now() + s.left * 1000 : 0;
    return false;
  }
  beginEdit() {
    let s = this.s;
    if (this.planning || s.edit) return;
    const resume = !!s.until;
    if (resume) this.toggle();
    s.edit = { value: Math.ceil(s.left), resume };
  }
  endEdit(save) {
    let s = this.s,
      e = s.edit;
    if (!e || (save && !e.value)) return;
    if (save && e.value !== Math.ceil(s.left)) {
      s.total = s.total - s.left + e.value;
      s.left = e.value;
    }
    s.edit = null;
    if (e.resume) this.toggle();
  }
  next() {
    let s = this.s,
      d = s.draft;
    if (!d) return;
    if (d.step === "goal" && d.total) {
      d.every = Math.min(d.total, d.every);
      d.step = "interval";
    } else if (d.step === "interval" && d.every) {
      d.every = Math.min(d.every, d.total);
      d.breaks = true;
      d.step = d.every < d.total ? "rest" : "review";
    } else if (d.step === "rest" && d.rest) d.step = "review";
    else if (d.step === "review") {
      s.plan = {
        total: d.total,
        every: d.every,
        rest: d.rest,
        breaks: d.breaks,
      };
      s.draft = null;
      s.edit = null;
      s.phase = "focus";
      s.round = 1;
      this.reset();
      this.toggle();
    }
  }
  back() {
    let s = this.s,
      d = s.draft;
    if (d.step === "goal" && s.edit) {
      s.draft = null;
      return;
    }
    d.step =
      {
        interval: "goal",
        rest: "interval",
        review: d.breaks && d.every < d.total ? "rest" : "interval",
      }[d.step] ?? d.step;
  }
  noBreaks() {
    let d = this.s.draft;
    d.breaks = false;
    d.every = Math.max(1, Math.min(d.every, d.total));
    d.step = "review";
  }
  recovery() {
    let d = this.s.draft;
    if (d?.recovery) {
      d.step = "recovery";
      this.s.phase = d.recovery;
      this.reset();
      this.toggle();
    }
  }
}
