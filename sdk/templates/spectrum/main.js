// @ts-check
/// <reference path="dy.d.ts" />
// Audio spectrum. Needs an audio source: Dynawall Settings > Audio.
// A script mod sets dy.render; it is called every tick (see "tick" in manifest.json) and returns a scene node.

/** @type {number[]} */
const eased = [];

dy.render = function () {
  const o = dy.options;
  const n = Math.round(o.bars);
  const bands = dy.audio ? dy.audio.bands : [];
  const values = [];
  for (let i = 0; i < n; i++) {
    const from = Math.floor((i * 64) / n);
    const to = Math.max(from + 1, Math.floor(((i + 1) * 64) / n));
    let sum = 0;
    for (let k = from; k < to; k++) sum += bands[k] || 0;
    const v = sum / (to - from);
    eased[i] = eased[i] === undefined ? v : eased[i] + (v - eased[i]) * o.smooth;   // easing between frames
    values.push(Math.round(eased[i] * 1000) / 1000);
  }
  return { type: "bars", values, color: o.color, gap: 3, radius: 3, mode: o.mode, w: dy.size.width, h: dy.size.height };
};
