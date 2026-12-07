// @ts-check
/// <reference path="dy.d.ts" />
// Showcase: a realtime graph, a gauge and app tiles in one mod. Delete what you do not need.
//  - graphs:  dy.system.history.cpu / .memory are filled by Dynawall (one value per second, already full when the mod
//             starts). dy.systemPhase (0..1) slides the line between two samples. For your own numbers use
//             dy.series("name", {size: 60, interval: 1000}).push(value), then .padded() and .phase().
//  - apps:    dy.apps.get("discord") -> {name, running, active, badge, unread, icon, nowPlaying}. Short names work for the
//             well-known apps (dy.apps.known()); any other app by its bundle id, e.g. "com.apple.Notes".
//             Dock badges (unread counts) need macOS Accessibility: Settings > Mods > "Allow unread badges".

/** @param {string} q @param {string} accent */
function appTile(q, accent) {
  const a = dy.apps.get(q);
  const dim = a.installed ? (a.running ? 1 : 0.45) : 0.2;
  return {
    type: "vstack", spacing: 4, align: "center", w: 64,
    children: [
      {
        type: "zstack", align: "topTrailing", w: 48, h: 48,
        children: [
          { type: "image", src: a.icon, fit: "fit", w: 44, h: 44, opacity: dim, radius: 10 },
          { type: "text", text: a.unread > 99 ? "99+" : String(a.unread), size: 10, weight: "bold", color: "#FFFFFF",
            padX: 5, padY: 1, bg: "#FF3B30", radius: 8, when: a.unread > 0 },
          { type: "shape", shape: "circle", fill: accent, w: 8, h: 8, x: 2, y: 38, when: a.active }
        ]
      },
      { type: "text", text: a.name || q, size: 10, color: "#FFFFFFCC", lines: 1, minScale: 0.7 }
    ]
  };
}

dy.render = function () {
  const o = dy.options;
  const hist = dy.system.history || { cpu: [], memory: [] };
  const cpu = dy.system.cpu || 0;
  const names = String(o.apps || "").split(",").map(s => s.trim()).filter(Boolean).slice(0, 6);
  return {
    type: "vstack", spacing: 12, pad: 16, radius: 22, glass: true,
    children: [
      {
        type: "hstack", spacing: 14,
        children: [
          {
            type: "zstack", w: 84, h: 84,
            children: [
              { type: "gauge", value: cpu / 100, color: o.accent, thickness: 9, w: 84, h: 84 },
              { type: "text", text: Math.round(cpu) + "%", size: 18, weight: "semibold", digits: true }
            ]
          },
          {
            type: "graph", w: 340, h: 84, style: o.style, smooth: o.smooth, grid: 2, dot: true,
            phase: dy.systemPhase, min: 0, max: 100, color: o.accent,
            glow: o.glow ? { preset: "soft", radius: 18, threshold: 0.2 } : false,
            series: [
              { values: hist.cpu || [], color: o.accent },
              { values: hist.memory || [], color: "#FF9F0A", style: "line" }
            ]
          }
        ]
      },
      { type: "hstack", spacing: 10, children: names.map(n => appTile(n, o.accent)) }
    ]
  };
};
